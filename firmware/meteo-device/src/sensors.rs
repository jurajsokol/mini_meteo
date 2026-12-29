use crate::Result;
use bme280::{i2c::BME280, Configuration, Oversampling::Oversampling4X};
use embedded_hal::i2c::{ErrorType, I2c, Operation};
use esp_idf_svc::hal::{
    adc::{
        attenuation,
        oneshot::{
            config::{AdcChannelConfig, Calibration},
            AdcChannelDriver, AdcDriver,
        },
        ADC1,
    },
    delay::{Ets, TickType},
    gpio::Gpio9,
    i2c::{I2cDriver, I2cError},
};
use meteo_core::station::{battery_volts, IndoorReading};
use std::time::Duration;

pub fn voltage(adc: ADC1<'static>, pin: Gpio9<'static>) -> Result<f32> {
    let config = AdcChannelConfig {
        calibration: Calibration::Curve,
        attenuation: attenuation::DB_12,
        ..Default::default()
    };
    let mut channel = AdcChannelDriver::new(AdcDriver::new(adc)?, pin, &config)?;
    channel.read()?;
    let mut samples = [0; 18];
    for mv in &mut samples {
        Ets::delay_us(1000);
        *mv = channel.read()?;
    }
    Ok(battery_volts(&samples))
}

// The HAL's default embedded-hal implementation waits indefinitely.
struct Bus<'a>(I2cDriver<'a>);

impl ErrorType for Bus<'_> {
    type Error = I2cError;
}

impl I2c for Bus<'_> {
    fn transaction(
        &mut self,
        address: u8,
        ops: &mut [Operation<'_>],
    ) -> std::result::Result<(), I2cError> {
        if ops.is_empty() {
            return Ok(());
        }
        let timeout = TickType::from(Duration::from_millis(100));
        self.0
            .transaction(address, ops, timeout.ticks())
            .map_err(I2cError::other)
    }
}

// A one-tick FreeRTOS delay can finish before the BME280 has reloaded
// calibration after reset. Give reset at least 10 ms and use ESP-IDF's
// elapsed-time checked sleep for the conversion too.
struct SensorDelay;
impl embedded_hal::delay::DelayNs for SensorDelay {
    fn delay_ns(&mut self, ns: u32) {
        std::thread::sleep(Duration::from_nanos(u64::from(ns)).max(Duration::from_millis(10)));
    }
}

pub fn indoor(driver: I2cDriver<'_>) -> Result<IndoorReading> {
    let mut bus = Bus(driver);
    let mut delay = SensorDelay;
    for address in [0x76, 0x77] {
        // This driver also accepts BMP280, which lacks humidity.
        let mut id = [0];
        if bus.write_read(address, &[0xd0], &mut id).is_err() || id[0] != 0x60 {
            continue;
        }
        let mut bme = BME280::new(&mut bus, address);
        // Keep forced conversion within the driver's 40 ms measurement wait.
        let config = Configuration::default()
            .with_temperature_oversampling(Oversampling4X)
            .with_pressure_oversampling(Oversampling4X)
            .with_humidity_oversampling(Oversampling4X);
        let mut sample = || -> Result<IndoorReading> {
            bme.init_with_config(&mut delay, config)
                .map_err(|e| format!("BME280 init: {e:?}"))?;
            let data = bme
                .measure(&mut delay)
                .map_err(|e| format!("BME280 measure: {e:?}"))?;
            IndoorReading::new(data.temperature, data.humidity, data.pressure)
                .ok_or_else(|| "invalid BME280 data".into())
        };
        println!("stage4 BME280 address={address:#x}");
        return sample().or_else(|e| {
            println!("stage4 retrying sensor after {e}");
            sample()
        });
    }
    Err("BME280 missing at 0x76 and 0x77".into())
}
