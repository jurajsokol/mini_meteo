mod network;
mod portal;
mod preferences;
mod sensors;

use esp_idf_svc::{
    hal::{
        gpio::{AnyInputPin, Output, PinDriver, Pull},
        i2c::I2cDriver,
        peripherals::Peripherals,
        reset::WakeupReason,
        spi::{Dma, SpiConfig, SpiDeviceDriver, SpiDriverConfig},
        units::Hertz,
    },
    sys,
};
use meteo_core::{
    battery::estimate_battery_percent,
    display::{Dashboard, Frame, FRAME_BYTES},
    panel::Panel,
    station,
};
use std::{
    sync::atomic::{AtomicU32, Ordering::Relaxed},
    thread::sleep,
    time::Duration,
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

#[link_section = ".rtc.data"]
static PRESSURE: AtomicU32 = AtomicU32::new(0);

fn period(_timer: bool) -> Duration {
    #[cfg(feature = "short-wakes")]
    {
        #[link_section = ".rtc.data"]
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let count = if _timer {
            COUNT.load(Relaxed).min(2)
        } else {
            0
        };
        COUNT.store((count + 1).min(2), Relaxed);
        if count < 2 {
            return Duration::from_secs(20);
        }
    }
    station::PERIOD
}

fn main() {
    sys::link_patches();
    let wake = WakeupReason::get();
    let timer = matches!(wake, WakeupReason::Timer);
    let interval = period(timer);
    let previous = station::previous_pressure(timer, PRESSURE.swap(0, Relaxed));
    if timer {
        sleep(Duration::from_secs(2));
    } // USB Serial/JTAG enumeration
    println!("stage5 wake={wake:?}");
    if let Err(e) = cycle(previous, timer) {
        println!("stage5 cycle error {e}");
    }
    sleep(Duration::from_millis(100)); // Drain USB logs before the final timing check.
    enter_sleep(interval);
}

fn cycle(previous: Option<f32>, timer: bool) -> Result<()> {
    let p = Peripherals::take()?;
    let mut requested = false;
    if !timer {
        if let Ok(button) = PinDriver::input(p.pins.gpio0, Pull::Up) {
            let start = std::time::Instant::now();
            while start.elapsed() < Duration::from_secs(3) {
                if button.is_low() {
                    sleep(Duration::from_millis(30));
                    if button.is_low() {
                        requested = true;
                        break;
                    }
                }
                sleep(Duration::from_millis(10));
            }
        }
    }
    let mut rail = PinDriver::output(p.pins.gpio47)?;
    let update = (|| -> Result<()> {
        rail.set_high()?;
        // SAFETY: We own GPIO47 and have set its output before releasing the sleep hold.
        unsafe {
            sys::esp!(sys::gpio_hold_dis(sys::gpio_num_t_GPIO_NUM_47))?;
            sys::gpio_deep_sleep_hold_dis();
        }
        sleep(Duration::from_millis(500));
        let mut settings = preferences::Preferences::load();
        let voltage = sensors::voltage(p.adc1, p.pins.gpio9)
            .inspect_err(|e| println!("stage5 battery error {e}"))
            .ok();
        let indoor = (|| {
            let bus = I2cDriver::new(p.i2c0, p.pins.gpio42, p.pins.gpio2, &Default::default())?;
            sensors::indoor(bus)
        })()
        .inspect_err(|e| println!("stage5 sensor error {e}"))
        .ok();
        let change_hpa = indoor.and_then(|data| data.pressure_change_hpa(previous));
        if let Some(data) = indoor {
            PRESSURE.store(data.pressure_hpa().to_bits(), Relaxed);
            println!("stage5 indoor sample ready");
        }
        let mut frame = Frame::allocate()?;
        // Match SPI.begin() defaults in the original driver: mode 0, MSB first, 1 MHz.
        let spi = SpiDeviceDriver::new_single(
            p.spi2,
            p.pins.gpio12,
            p.pins.gpio11,
            None::<AnyInputPin>,
            Some(p.pins.gpio10),
            &SpiDriverConfig::new().dma(Dma::Auto(FRAME_BYTES)),
            &SpiConfig::new().baudrate(Hertz(1_000_000)).write_only(true),
        )?;
        let mut panel = Panel {
            spi,
            dc: PinDriver::output(p.pins.gpio48)?,
            reset: PinDriver::output(p.pins.gpio45)?,
            busy: PinDriver::input(p.pins.gpio38, Pull::Floating)?,
        };
        let cache = network::update(
            p.modem,
            &mut settings,
            timer,
            requested,
            voltage,
            |ssid, password, host| {
                frame.render_setup(ssid, password, host);
                panel
                    .refresh(&frame)
                    .map_err(|e| format!("setup panel {e:?}").into())
            },
        );
        let percent = voltage
            .and_then(|v| estimate_battery_percent(v, settings.full_volts))
            .map(f32::round);
        frame.render(&Dashboard {
            location: settings.config.as_ref().map_or("", |s| s.location()),
            dark: settings.dark,
            voltage,
            percent,
            indoor,
            change_hpa,
            forecast: cache.forecast(),
        });

        println!("stage5 refresh start dark={}", settings.dark);
        let start = std::time::Instant::now();
        panel.refresh(&frame).map_err(|e| format!("panel {e:?}"))?;
        println!(
            "stage5 refresh complete in {} ms",
            start.elapsed().as_millis()
        );
        Ok(())
    })();

    // Drop both buses before releasing the signal pins, even after a timeout.
    let shutdown = power_off(&mut rail);
    if let Err(e) = update {
        println!("stage5 update error {e}");
    }
    shutdown?;
    // SAFETY: FreeRTOS accepts NULL for the current task. ESP-IDF returns bytes.
    let stack_min = unsafe { sys::uxTaskGetStackHighWaterMark(std::ptr::null_mut()) };
    println!("stage5 rail off, GPIO47 held, min_free_stack_bytes={stack_min}");

    Ok(())
}

fn power_off(rail: &mut PinDriver<'_, Output>) -> Result<()> {
    // SAFETY: The drivers have dropped and this cycle exclusively owns the bus pins.
    // Release I2C, SCK, MOSI, CS, DC, BUSY and RESET without pulls before rail shutdown.
    let pins = sys::gpio_config_t {
        pin_bit_mask: (1 << 42)
            | (1 << 2)
            | (1 << 12)
            | (1 << 11)
            | (1 << 10)
            | (1 << 48)
            | (1 << 38)
            | (1 << 45),
        mode: sys::gpio_mode_t_GPIO_MODE_INPUT,
        ..Default::default()
    };
    let release = unsafe { sys::esp!(sys::gpio_config(&pins)) };
    rail.set_low()?;
    // SAFETY: GPIO47 remains exclusively owned and low until the hold is latched.
    unsafe {
        sys::esp!(sys::gpio_hold_en(sys::gpio_num_t_GPIO_NUM_47))?;
        sys::gpio_deep_sleep_hold_en();
    }
    release?;
    Ok(())
}

fn enter_sleep(interval: Duration) -> ! {
    // SAFETY: ESP-IDF has initialized its monotonic timer. No pointers are passed.
    let awake = Duration::from_micros(unsafe { sys::esp_timer_get_time() } as u64);
    let delay = station::sleep_time(interval, awake);
    println!(
        "stage5 awake_ms={} sleep_ms={}",
        awake.as_millis(),
        delay.as_millis()
    );
    // SAFETY: All drivers have dropped. Both intervals fit in a u64 in microseconds.
    unsafe {
        if sys::esp_sleep_enable_timer_wakeup(delay.as_micros() as u64) == sys::ESP_OK {
            sys::esp_deep_sleep_start();
        }
        println!("stage5 timer error, restarting in 60s");
        sleep(Duration::from_secs(60));
        sys::esp_restart();
    }
}
