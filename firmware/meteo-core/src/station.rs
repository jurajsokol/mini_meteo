use std::time::Duration;

pub const PERIOD: Duration = Duration::from_secs(15 * 60);

pub fn sleep_time(period: Duration, awake: Duration) -> Duration {
    period.saturating_sub(awake).max(Duration::from_millis(1))
}

/// ADC millivolts after discarding the initial priming conversion.
pub fn battery_volts(samples: &[u16; 18]) -> f32 {
    let mut sorted = *samples;
    sorted.sort_unstable();
    let sum: u32 = sorted[1..17].iter().copied().map(u32::from).sum();
    const DIVIDER: f32 = (1.0 + 1.3) / 1.3;
    sum as f32 * DIVIDER / 16_000.0
}

#[derive(Debug, Clone, Copy)]
pub struct IndoorReading {
    temperature_c: f32,
    humidity_pct: f32,
    pressure_hpa: f32,
}

impl IndoorReading {
    pub fn new(temperature_c: f32, humidity_pct: f32, pressure_pa: f32) -> Option<Self> {
        let pressure_hpa = pressure_pa / 100.0;
        if !(-40.0..=85.0).contains(&temperature_c)
            || !(0.0..=100.0).contains(&humidity_pct)
            || !valid_pressure(pressure_hpa)
        {
            return None;
        }
        Some(Self {
            temperature_c,
            humidity_pct,
            pressure_hpa,
        })
    }

    pub fn temperature_c(self) -> f32 {
        self.temperature_c
    }
    pub fn humidity_pct(self) -> f32 {
        self.humidity_pct
    }
    pub fn pressure_hpa(self) -> f32 {
        self.pressure_hpa
    }

    pub fn dew_point_c(self) -> Option<f32> {
        if self.humidity_pct <= 0.0 || self.temperature_c > 60.0 {
            return None;
        }
        let gamma = (self.humidity_pct / 100.0).ln()
            + 17.62 * self.temperature_c / (243.12 + self.temperature_c);
        let point = 243.12 * gamma / (17.62 - gamma);
        (point.is_finite() && point >= -45.0).then_some(point)
    }

    pub fn pressure_change_hpa(self, previous: Option<f32>) -> Option<f32> {
        let delta = self.pressure_hpa - previous?;
        Some(if delta.abs() < 0.05 { 0.0 } else { delta })
    }
}

fn valid_pressure(hpa: f32) -> bool {
    (300.0..=1100.0).contains(&hpa)
}

/// Zero represents an absent or failed sample in RTC memory.
pub fn previous_pressure(timer_wake: bool, bits: u32) -> Option<f32> {
    let hpa = f32::from_bits(bits);
    (timer_wake && valid_pressure(hpa)).then_some(hpa)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trims_one_outlier_at_each_end() {
        let mut samples = [2200; 18];
        samples[5] = 0;
        samples[11] = 4095;
        assert!((battery_volts(&samples) - 3.892308).abs() < 0.00001);
        samples[7] = 0;
        assert!((battery_volts(&samples) - 3.649038).abs() < 0.00001);
    }

    #[test]
    fn validates_readings_and_dew_point() {
        let sample = IndoorReading::new(20.0, 50.0, 101325.0).unwrap();
        assert_eq!(sample.pressure_hpa(), 1013.25);
        assert!((sample.dew_point_c().unwrap() - 9.255).abs() < 0.01);
        for (t, h) in [(12.0, 0.0), (61.0, 50.0), (-40.0, 1.0)] {
            assert_eq!(
                IndoorReading::new(t, h, 101325.0).unwrap().dew_point_c(),
                None
            );
        }
        assert!(IndoorReading::new(f32::NAN, 50.0, 101325.0).is_none());
        assert!(IndoorReading::new(20.0, 101.0, 101325.0).is_none());
        assert!(IndoorReading::new(20.0, 50.0, f32::INFINITY).is_none());
    }

    #[test]
    fn history_only_survives_valid_timer_wakes() {
        let sample = IndoorReading::new(20.0, 50.0, 100000.0).unwrap();
        let bits = sample.pressure_hpa().to_bits();
        assert_eq!(previous_pressure(true, bits), Some(1000.0));
        assert_eq!(previous_pressure(false, bits), None);
        for invalid in [0.0, f32::NAN, 1101.0] {
            assert_eq!(previous_pressure(true, invalid.to_bits()), None);
        }
        assert_eq!(sample.pressure_change_hpa(None), None);
        assert_eq!(sample.pressure_change_hpa(Some(999.96)), Some(0.0));
        assert_eq!(sample.pressure_change_hpa(Some(1000.04)), Some(0.0));
        assert_eq!(sample.pressure_change_hpa(Some(999.75)), Some(0.25));
        assert_eq!(sample.pressure_change_hpa(Some(1000.25)), Some(-0.25));
    }

    #[test]
    fn awake_time_is_included_even_on_overrun() {
        assert_eq!(
            sleep_time(PERIOD, Duration::from_secs(3)),
            Duration::from_secs(897)
        );
        for awake in [PERIOD, PERIOD + Duration::from_secs(1)] {
            assert_eq!(sleep_time(PERIOD, awake), Duration::from_millis(1));
        }
    }
}
