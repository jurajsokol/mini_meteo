//! One-day Open-Meteo responses and the pointer-free RTC record.
use crate::{display::Forecast, station::PERIOD};
use serde::Deserialize;

#[derive(Deserialize)]
struct Response {
    current: Current,
    daily: Daily,
}
#[derive(Deserialize)]
struct Current {
    temperature_2m: f32,
    weather_code: Option<i16>,
    is_day: Option<u8>,
}
#[derive(Deserialize)]
struct Daily {
    temperature_2m_min: [f32; 1],
    temperature_2m_max: [f32; 1],
    precipitation_probability_max: Option<[Option<f32>; 1]>,
    precipitation_sum: Option<[Option<f32>; 1]>,
}

pub fn forecast_url((lat, lon): (f32, f32)) -> String {
    format!(
        "https://api.open-meteo.com/v1/forecast?latitude={lat:.5}&longitude={lon:.5}&current=temperature_2m,weather_code,is_day&daily=temperature_2m_min,temperature_2m_max,precipitation_probability_max,precipitation_sum&timezone=auto&forecast_days=1"
    )
}

fn valid(f: &Forecast) -> bool {
    let Some((min, max)) = f.minimum_c.zip(f.maximum_c) else {
        return false;
    };
    [min, max, f.temperature_c].iter().all(|v| v.is_finite())
        && min <= max
        && (-1..=99).contains(&f.weather_code)
        && f.precipitation_pct
            .is_none_or(|v| (0.0..=100.0).contains(&v))
        && f.precipitation_mm.is_none_or(|v| v.is_finite() && v >= 0.)
}

fn parse(body: &[u8]) -> Option<Forecast> {
    let Response { current, daily } = serde_json::from_slice(body).ok()?;
    let f = Forecast {
        temperature_c: current.temperature_2m,
        minimum_c: Some(daily.temperature_2m_min[0]),
        maximum_c: Some(daily.temperature_2m_max[0]),
        weather_code: current.weather_code.unwrap_or(-1),
        day: match current.is_day {
            Some(0) => Some(false),
            Some(1) => Some(true),
            None => None,
            _ => return None,
        },
        precipitation_pct: daily.precipitation_probability_max.and_then(|v| v[0]),
        precipitation_mm: daily.precipitation_sum.and_then(|v| v[0]),
        age_minutes: 0,
    };
    valid(&f).then_some(f)
}

const STEP: u32 = PERIOD.as_secs() as u32 / 60;
const HOUR: u32 = 60;
pub const WORDS: usize = 13;
const VERSION: u32 = 0x4d570001;
const NONE: u32 = u32::MAX;

#[derive(Default)]
pub struct Cache {
    remaining: u32,
    forecast: Option<Forecast>,
}

fn checksum(words: &[u32; WORDS]) -> u32 {
    let mut hash = crc32fast::Hasher::new();
    for word in &words[..WORDS - 1] {
        hash.update(&word.to_le_bytes());
    }
    hash.finalize()
}

impl Cache {
    /// Write back the countdown on every timer wake, including radio-free cycles.
    pub fn cycle(
        timer: bool,
        site: (f32, f32),
        words: &mut [u32; WORDS],
        fetch: impl FnOnce() -> Option<Vec<u8>>,
    ) -> Self {
        let mut cache = Self::wake(timer, site, *words);
        if cache.due() {
            cache.refresh(fetch().as_deref());
        }
        *words = cache.encode(site);
        cache
    }

    fn wake(timer: bool, coordinates: (f32, f32), words: [u32; WORDS]) -> Self {
        if !timer {
            return Self::default();
        }
        let Some(mut cache) = Self::decode(coordinates, words) else {
            return Self::default();
        };
        cache.remaining = cache.remaining.saturating_sub(STEP);
        if let Some(f) = &mut cache.forecast {
            f.age_minutes = f.age_minutes.saturating_add(STEP);
        }
        cache
    }

    pub fn forecast(&self) -> Option<&Forecast> {
        self.forecast.as_ref()
    }
    fn due(&self) -> bool {
        self.remaining == 0
    }

    /// Every attempt starts another hour, even if the network was unavailable.
    fn refresh(&mut self, body: Option<&[u8]>) -> bool {
        self.remaining = HOUR;
        if let Some(f) = body.and_then(parse) {
            self.forecast = Some(f);
            true
        } else {
            false
        }
    }

    fn encode(&self, (lat, lon): (f32, f32)) -> [u32; WORDS] {
        let mut words = [0; WORDS];
        words[..4].copy_from_slice(&[VERSION, lat.to_bits(), lon.to_bits(), self.remaining]);
        words[4] = NONE;
        if let Some(f) = &self.forecast {
            words[4..12].copy_from_slice(&[
                f.temperature_c.to_bits(),
                f.minimum_c.map_or(NONE, f32::to_bits),
                f.maximum_c.map_or(NONE, f32::to_bits),
                f.weather_code as u32,
                f.day.map_or(NONE, u32::from),
                f.precipitation_pct.map_or(NONE, f32::to_bits),
                f.precipitation_mm.map_or(NONE, f32::to_bits),
                f.age_minutes,
            ]);
        }
        words[12] = checksum(&words);
        words
    }

    fn decode((lat, lon): (f32, f32), words: [u32; WORDS]) -> Option<Self> {
        let [
            version,
            x,
            y,
            remaining,
            temp,
            min,
            max,
            code,
            day,
            pct,
            mm,
            age,
            crc,
        ] = words;
        if version != VERSION
            || x != lat.to_bits()
            || y != lon.to_bits()
            || remaining > HOUR
            || !remaining.is_multiple_of(STEP)
            || checksum(&words) != crc
        {
            return None;
        }
        let optional = |v| (v != NONE).then(|| f32::from_bits(v));
        let forecast = if temp == NONE {
            None
        } else {
            let f = Forecast {
                temperature_c: f32::from_bits(temp),
                minimum_c: optional(min),
                maximum_c: optional(max),
                weather_code: i16::try_from(code as i32).ok()?,
                day: match day {
                    NONE => None,
                    0 => Some(false),
                    1 => Some(true),
                    _ => return None,
                },
                precipitation_pct: optional(pct),
                precipitation_mm: optional(mm),
                age_minutes: age,
            };
            Some(valid(&f).then_some(f)?)
        };
        Some(Self {
            remaining,
            forecast,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const SITE: (f32, f32) = (1., -2.);
    const SAMPLE: &str = r#"{"current":{"temperature_2m":10,"weather_code":1,"is_day":0},"daily":{"temperature_2m_min":[5],"temperature_2m_max":[15],"precipitation_probability_max":[null],"precipitation_sum":[1.25]}}"#;
    #[test]
    fn refresh_failure_and_recovery() {
        let mut c = Cache::default();
        assert!(c.due());
        assert!(c.refresh(Some(SAMPLE.as_bytes())));
        for step in 1..=8 {
            c = Cache::wake(true, SITE, c.encode(SITE));
            assert_eq!(c.due(), step % 4 == 0);
            if step == 4 {
                assert!(!c.refresh(None));
            }
            let f = c.forecast().unwrap();
            assert_eq!(f.age_minutes, 15 * step);
            assert_eq!(f.day, Some(false));
            assert_eq!(f.precipitation_mm, Some(1.25));
            assert_eq!(f.precipitation_pct, None);
        }
        assert!(c.refresh(Some(SAMPLE.as_bytes())));
        assert_eq!(c.forecast().unwrap().age_minutes, 0);
    }
    #[test]
    fn invalid_response_does_not_replace_cache() {
        let mut c = Cache::default();
        assert!(!c.refresh(None));
        assert!(!Cache::wake(true, SITE, c.encode(SITE)).due());
        assert!(c.refresh(Some(SAMPLE.as_bytes())));
        for bad in [
            "{}".into(),
            SAMPLE.replace("[5]", "[20]"),
            SAMPLE.replace("[15]", "[null]"),
            SAMPLE.replace("[null]", "[101]"),
            SAMPLE.replace("[5]", "[1e50]"),
        ] {
            assert!(!c.refresh(Some(bad.as_bytes())));
            assert!(c.forecast().is_some());
        }
    }
    #[test]
    fn reset_wrong_site_and_corruption() {
        let mut c = Cache::default();
        c.refresh(Some(SAMPLE.as_bytes()));
        let mut w = c.encode(SITE);
        assert!(Cache::wake(false, SITE, w).due());
        assert!(Cache::wake(true, (0., 0.), w).due());
        for i in 0..WORDS {
            w[i] ^= 1;
            assert!(Cache::wake(true, SITE, w).forecast().is_none());
            w[i] ^= 1;
        }
        w[4] = f32::NAN.to_bits();
        w[12] = checksum(&w);
        assert!(Cache::wake(true, SITE, w).due());
    }

    #[test]
    fn retained_cycle_only_calls_radio_on_hour_boundaries() {
        let mut words = [0; WORDS];
        let mut attempts = Vec::new();
        for step in 0..=8 {
            let cache = Cache::cycle(step != 0, SITE, &mut words, || {
                attempts.push(step);
                (step != 4).then(|| SAMPLE.as_bytes().to_vec())
            });
            assert_eq!(
                cache.forecast().unwrap().age_minutes,
                if step == 8 { 0 } else { step * 15 }
            );
        }
        assert_eq!(attempts, [0, 4, 8]);
    }
}
