//! Arduino-compatible pairing and bounded, pointer-free RTC measurement storage.
use crate::{display::Dashboard, station::PERIOD};
use chrono::{DateTime, SecondsFormat};
use serde::Deserialize;
use serde_json::{Value, json};

pub const EARLIEST: u64 = 1_704_067_200;
pub const CAPACITY: usize = 12;
const WIDTH: usize = 20;
pub const WORDS: usize = 3 + CAPACITY * WIDTH;
const VERSION: u32 = 0x4d430001;
const NONE: u32 = u32::MAX;

pub struct Token(String);
impl Token {
    fn parse(value: &str) -> Option<Self> {
        (value.len() == 64
            && value
                .bytes()
                .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()))
        .then(|| Self(value.to_owned()))
    }
    pub fn load(project: &str, saved: &str) -> Option<Self> {
        let (bound, secret) = saved.split_once('|')?;
        if project.is_empty() || bound != project {
            return None;
        }
        Self::parse(secret)
    }
    pub fn credential(&self, project: &str) -> String {
        format!("{project}|{}", self.0)
    }
    pub fn authorization(&self) -> String {
        format!("Bearer {}", self.0)
    }
}

pub fn pairing(body: &[u8]) -> Option<(String, Token)> {
    #[derive(Deserialize)]
    struct Reply {
        code: String,
        token: String,
    }
    let Reply { code, token } = serde_json::from_slice(body).ok()?;
    if code.len() != 10
        || !code
            .bytes()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_lowercase())
    {
        return None;
    }
    Some((code, Token::parse(&token)?))
}

pub fn registered(body: &[u8]) -> bool {
    #[derive(Deserialize)]
    struct Reply {
        registered: bool,
    }
    serde_json::from_slice::<Reply>(body).is_ok_and(|r| r.registered)
}

// One 80-byte record. Floats retain their exact bits. NONE is a NaN bit
// pattern, so it cannot collide with any of the validated measurements.
// The label occupies three little-endian words, padded with zeroes.
struct Record([u32; WIDTH]);

fn number(value: Option<f32>, min: f32, max: f32) -> u32 {
    value
        .filter(|v| (min..=max).contains(v))
        .map_or(NONE, f32::to_bits)
}

impl Record {
    fn new(at: u64, d: &Dashboard<'_>) -> Option<Self> {
        if at < EARLIEST || d.location.len() > 12 || d.location.contains('\0') {
            return None;
        }
        let mut label = [0; 12];
        label[..d.location.len()].copy_from_slice(d.location.as_bytes());
        let f = d
            .forecast
            .filter(|f| (-100.0..=100.0).contains(&f.temperature_c));
        let words = [
            u32::try_from(at).ok()?,
            u32::from(d.dark),
            u32::from_le_bytes(label[..4].try_into().ok()?),
            u32::from_le_bytes(label[4..8].try_into().ok()?),
            u32::from_le_bytes(label[8..].try_into().ok()?),
            number(d.indoor.map(|r| r.temperature_c()), -100., 100.),
            number(d.indoor.map(|r| r.humidity_pct()), 0., 100.),
            number(d.indoor.map(|r| r.pressure_hpa()), 0., 1200.),
            number(d.indoor.and_then(|r| r.dew_point_c()), -150., 100.),
            number(d.change_hpa, -1200., 1200.),
            number(d.voltage, 0., 6.),
            d.percent
                .filter(|p| (0.0..=100.0).contains(p))
                .map_or(NONE, |p| p.round() as u32),
            number(f.map(|f| f.temperature_c), -100., 100.),
            number(f.and_then(|f| f.minimum_c), -100., 100.),
            number(f.and_then(|f| f.maximum_c), -100., 100.),
            f.filter(|f| (0..=99).contains(&f.weather_code))
                .map_or(NONE, |f| f.weather_code as u32),
            f.and_then(|f| f.day).map_or(NONE, u32::from),
            number(f.and_then(|f| f.precipitation_pct), 0., 100.),
            number(f.and_then(|f| f.precipitation_mm), 0., 10000.),
            f.map_or(NONE, |f| f.age_minutes.min(i32::MAX as u32)),
        ];
        let record = Self(words);
        record.valid().then_some(record)
    }

    fn label(&self) -> Option<String> {
        let bytes: Vec<_> = self.0[2..5].iter().flat_map(|w| w.to_le_bytes()).collect();
        let s = std::str::from_utf8(&bytes).ok()?.trim_end_matches('\0');
        (!s.contains('\0')).then(|| s.to_owned())
    }

    fn valid(&self) -> bool {
        let [
            at,
            dark,
            _,
            _,
            _,
            temp,
            humidity,
            pressure,
            dew,
            change,
            volts,
            percent,
            outdoor,
            low,
            high,
            code,
            day,
            chance,
            rain,
            age,
        ] = self.0;
        let bounded = |v: u32, max: u32| v == NONE || v <= max;
        let float =
            |v: u32, min: f32, max: f32| v == NONE || (min..=max).contains(&f32::from_bits(v));
        u64::from(at) >= EARLIEST
            && dark <= 1
            && self.label().is_some()
            && [temp, humidity, pressure, volts, outdoor]
                .iter()
                .any(|&v| v != NONE)
            && float(temp, -100., 100.)
            && float(humidity, 0., 100.)
            && float(pressure, 0., 1200.)
            && float(dew, -150., 100.)
            && float(change, -1200., 1200.)
            && float(volts, 0., 6.)
            && bounded(percent, 100)
            && [outdoor, low, high]
                .into_iter()
                .all(|v| float(v, -100., 100.))
            && bounded(code, 99)
            && bounded(day, 1)
            && float(chance, 0., 100.)
            && float(rain, 0., 10000.)
            && bounded(age, i32::MAX as u32)
            && (outdoor == NONE) == (age == NONE)
    }

    fn row(&self) -> Option<Value> {
        let [
            at,
            dark,
            _,
            _,
            _,
            temp,
            humidity,
            pressure,
            dew,
            change,
            volts,
            percent,
            outdoor,
            low,
            high,
            code,
            day,
            chance,
            rain,
            age,
        ] = self.0;
        let n = |v: u32| (v != NONE).then(|| f32::from_bits(v));
        let time =
            DateTime::from_timestamp(at.into(), 0)?.to_rfc3339_opts(SecondsFormat::Secs, true);
        let mut row = json!({
            "measured_at": time,
            "dark_mode": dark!=0,
            "interval_minutes": PERIOD.as_secs()/60,
            "location_label": self.label()?,
            "temperature_c": n(temp),
            "humidity_pct": n(humidity),
            "pressure_hpa": n(pressure),
            "dew_point_c": n(dew),
            "pressure_change_hpa": n(change),
            "battery_v": n(volts),
            "battery_pct": (percent!=NONE).then_some(percent),
        });
        if outdoor != NONE {
            row["outdoor_c"] = json!(n(outdoor));
            row["low_c"] = json!(n(low));
            row["high_c"] = json!(n(high));
            if code != NONE {
                row["weather_code"] = json!(code);
            }
            if day != NONE {
                row["is_day"] = json!(day != 0);
            }
            row["precipitation_pct"] = json!(n(chance));
            row["precipitation_mm"] = json!(n(rain));
            row["forecast_age_minutes"] = json!(age);
        }
        Some(row)
    }
}

#[derive(Default)]
pub struct Queue(Vec<Record>);

fn checksum(words: &[u32]) -> u32 {
    let mut hash = crc32fast::Hasher::new();
    for word in words {
        hash.update(&word.to_le_bytes());
    }
    hash.finalize()
}

impl Queue {
    pub fn restore(timer: bool, words: &[u32; WORDS]) -> Self {
        let count = words[1] as usize;
        if !timer
            || words[0] != VERSION
            || count > CAPACITY
            || words[WORDS - 1] != checksum(&words[..WORDS - 1])
        {
            return Self::default();
        }
        let mut rows = Vec::with_capacity(CAPACITY);
        for chunk in words[2..].as_chunks::<WIDTH>().0.iter().take(count) {
            let row = Record(*chunk);
            if !row.valid() {
                return Self::default();
            }
            rows.push(row);
        }
        Self(rows)
    }

    pub fn store(&self, words: &mut [u32; WORDS]) {
        words.fill(0);
        words[0] = VERSION;
        words[1] = self.0.len() as u32;
        for (chunk, record) in words[2..]
            .as_chunks_mut::<WIDTH>()
            .0
            .iter_mut()
            .zip(&self.0)
        {
            chunk.copy_from_slice(&record.0);
        }
        words[WORDS - 1] = checksum(&words[..WORDS - 1]);
    }

    /// Keep the batch unless a successful HTTP response acknowledges every row.
    pub fn sync(
        &mut self,
        token: Option<&Token>,
        at: u64,
        data: &Dashboard<'_>,
        online: bool,
        post: impl FnOnce(&Token, &[u8]) -> Option<Vec<u8>>,
    ) {
        let Some(token) = token else {
            self.0.clear();
            return;
        };
        if at < EARLIEST {
            return;
        }
        if let Some(record) = Record::new(at, data) {
            if self.0.len() == CAPACITY {
                self.0.remove(0);
            }
            self.0.push(record);
        }
        if !online || self.0.is_empty() {
            return;
        }
        let mut body = b"{\"readings\":[".to_vec();
        for (i, record) in self.0.iter().enumerate() {
            if i > 0 {
                body.push(b',');
            }
            let Some(row) = record.row() else { return };
            if serde_json::to_writer(&mut body, &row).is_err() {
                return;
            }
        }
        body.extend_from_slice(b"]}");
        #[derive(Deserialize)]
        struct Ack {
            received: usize,
        }
        if post(token, &body)
            .and_then(|b| serde_json::from_slice::<Ack>(&b).ok())
            .is_some_and(|ack| ack.received == self.0.len())
        {
            self.0.clear();
        }
    }

    pub fn pending(&self) -> usize {
        self.0.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{display::Forecast, station::IndoorReading};

    fn token() -> Token {
        Token::parse(&"a".repeat(64)).unwrap()
    }
    fn battery() -> Dashboard<'static> {
        Dashboard {
            voltage: Some(4.),
            percent: Some(75.),
            location: "Example",
            dark: true,
            ..Default::default()
        }
    }

    #[test]
    fn only_accept_bound_credentials_and_confirmed_pairing() {
        let project = "https://example.test";
        let saved = token().credential(project);
        assert!(Token::load(project, &saved).is_some());
        assert!(Token::load("https://other.test", &saved).is_none());
        assert!(Token::load("", &saved).is_none());
        assert!(Token::load(project, &saved[..saved.len() - 1]).is_none());
        let reply = |code: &str, secret: &str| {
            serde_json::to_vec(&json!({"code":code,"token":secret})).unwrap()
        };
        let code = "A".repeat(10);
        let secret = "b".repeat(64);
        let (_, issued) = pairing(&reply(&code, &secret)).unwrap();
        assert!(issued.authorization() == format!("Bearer {secret}"));
        assert!(pairing(&reply("short", &secret)).is_none());
        assert!(pairing(&reply(&code, &"z".repeat(64))).is_none());
        assert!(!registered(br#"{"registered":"true"}"#));
        assert!(!registered(br#"{"registered":false}"#));
        assert!(registered(br#"{"registered":true}"#));
    }

    #[test]
    fn no_pairing_bad_clock_or_empty_sample_skips_upload() {
        let mut q = Queue::default();
        for (t, at, d) in [
            (None, EARLIEST, battery()),
            (Some(token()), 0, battery()),
            (Some(token()), EARLIEST, Dashboard::default()),
        ] {
            q.sync(t.as_ref(), at, &d, true, |_, _| panic!("ineligible sample"));
            assert_eq!(q.pending(), 0);
        }
    }

    #[test]
    fn payload_matches_nullable_and_optional_columns() {
        let mut q = Queue::default();
        let t = token();
        q.sync(Some(&t), EARLIEST, &battery(), true, |_, _| None);
        let f = Forecast {
            temperature_c: 10.,
            minimum_c: Some(5.),
            maximum_c: Some(15.),
            weather_code: 0,
            day: Some(false),
            precipitation_pct: None,
            precipitation_mm: Some(0.),
            age_minutes: 60,
        };
        let d = Dashboard {
            indoor: IndoorReading::new(20., 50., 100000.),
            forecast: Some(&f),
            ..Default::default()
        };
        q.sync(Some(&t), EARLIEST + 900, &d, true, |_, body| {
            let doc:Value=serde_json::from_slice(body).unwrap();
            let rows=doc["readings"].as_array().unwrap();
            assert_eq!(rows.len(),2);
            assert_eq!(rows[0],json!({
                "measured_at":"2024-01-01T00:00:00Z","dark_mode":true,"interval_minutes":15,"location_label":"Example",
                "temperature_c":null,"humidity_pct":null,"pressure_hpa":null,"dew_point_c":null,"pressure_change_hpa":null,
                "battery_v":4.0,"battery_pct":75
            }));
            assert_eq!(rows[1]["measured_at"],"2024-01-01T00:15:00Z");
            assert_eq!(rows[1]["pressure_hpa"],1000.);
            assert_eq!(rows[1]["is_day"],false);
            assert_eq!(rows[1]["weather_code"],0);
            assert_eq!(rows[1]["forecast_age_minutes"],60);
            assert_eq!(rows[1].get("precipitation_pct"),Some(&Value::Null));
            assert_eq!(rows[1]["outdoor_c"],10.);
            assert!(rows[1].get("device_id").is_none());
            Some(br#"{"received":2,"inserted":1}"#.to_vec())
        });
        assert_eq!(q.pending(), 0);
    }

    #[test]
    fn retained_queue_evicts_oldest_then_retries_on_partial_ack() {
        let mut words = [0; WORDS];
        let t = token();
        for i in 0..13 {
            let mut q = Queue::restore(i != 0, &words);
            q.sync(Some(&t), EARLIEST + 900 * i, &battery(), false, |_, _| {
                panic!("offline")
            });
            q.store(&mut words);
        }
        let mut q = Queue::restore(true, &words);
        assert_eq!(q.pending(), 12);
        for bad in [
            "{}",
            r#"{"received":11}"#,
            r#"{"received":13}"#,
            r#"{"received":"12"}"#,
            "bad",
        ] {
            q.sync(
                Some(&t),
                EARLIEST + 11700,
                &Dashboard::default(),
                true,
                |_, _| Some(bad.as_bytes().to_vec()),
            );
            assert_eq!(q.pending(), 12);
        }
        q.sync(Some(&t), EARLIEST + 11700, &battery(), true, |_, body| {
            let doc: Value = serde_json::from_slice(body).unwrap();
            let rows = doc["readings"].as_array().unwrap();
            assert_eq!(rows.len(), 12);
            assert_eq!(rows[0]["measured_at"], "2024-01-01T00:30:00Z");
            assert_eq!(rows[11]["measured_at"], "2024-01-01T03:15:00Z");
            Some(br#"{"received":12,"inserted":0}"#.to_vec())
        });
        assert_eq!(q.pending(), 0);
    }

    #[test]
    fn reset_disable_and_damaged_rtc_drop_old_rows() {
        let mut words = [0; WORDS];
        let mut q = Queue::default();
        q.sync(Some(&token()), EARLIEST, &battery(), true, |_, _| None);
        q.store(&mut words);
        assert_eq!(Queue::restore(false, &words).pending(), 0);
        words[2] ^= 1;
        assert_eq!(Queue::restore(true, &words).pending(), 0);
        words[2] = 0;
        words[WORDS - 1] = checksum(&words[..WORDS - 1]);
        assert_eq!(Queue::restore(true, &words).pending(), 0);
        q.sync(None, EARLIEST, &battery(), true, |_, _| panic!("disabled"));
        assert_eq!(q.pending(), 0);
    }
}
