//! Bounded HTTP subset for the single-client phone setup page.
use crate::settings::{Credentials, Settings, printable};
use std::time::Duration;

pub enum Stage {
    Wifi,
    Testing(Credentials),
    Failed,
    Town(Credentials),
    Saved,
    Cancelled,
}

impl Stage {
    pub fn name(&self) -> &'static str {
        match self {
            Self::Wifi => "wifi",
            Self::Testing(_) => "testing",
            Self::Failed => "failed",
            Self::Town(_) => "town",
            Self::Saved => "saved",
            Self::Cancelled => "cancelled",
        }
    }

    pub fn finished(&self) -> bool {
        matches!(self, Self::Saved | Self::Cancelled)
    }
    pub fn timeout(&self) -> Duration {
        if self.finished() {
            Duration::from_millis(2500)
        } else {
            Duration::from_secs(300)
        }
    }

    pub fn candidate(&self, request: &Request<'_>) -> Option<Settings> {
        let Self::Town(wifi) = self else { return None };
        let (ssid, password) = wifi.fields();
        Settings::new(
            Credentials::new(ssid, password)?,
            &request.field("label")?,
            request.field("latitude")?.parse().ok()?,
            request.field("longitude")?.parse().ok()?,
        )
    }
}

pub struct Request<'a> {
    pub method: &'a str,
    pub path: &'a str,
    body: &'a str,
}

impl<'a> Request<'a> {
    /// None means that more bytes are needed. Never accept pipelined requests.
    pub fn parse(bytes: &'a [u8], host: &str) -> Result<Option<Self>, u16> {
        let Some(end) = bytes.windows(4).position(|w| w == b"\r\n\r\n") else {
            return Ok(None);
        };
        let mut lines = std::str::from_utf8(&bytes[..end])
            .map_err(|_| 400u16)?
            .split("\r\n");
        let mut first = lines.next().ok_or(400u16)?.split_ascii_whitespace();
        let method = first.next().ok_or(400u16)?;
        let path = first.next().ok_or(400u16)?;
        if !matches!(method, "GET" | "POST")
            || !matches!(first.next(), Some("HTTP/1.1" | "HTTP/1.0"))
            || first.next().is_some()
        {
            return Err(400);
        }
        let mut authority = None;
        let mut setup = None;
        let mut length = None;
        for line in lines {
            let (key, value) = line.split_once(':').ok_or(400u16)?;
            let slot = match key.to_ascii_lowercase().as_str() {
                "host" => &mut authority,
                "x-meteo-setup" => &mut setup,
                "content-length" => &mut length,
                "transfer-encoding" => return Err(400),
                _ => continue,
            };
            if slot.replace(value.trim()).is_some() {
                return Err(400);
            }
        }
        if !authority.is_some_and(|h| h == host || h.strip_suffix(":80") == Some(host))
            || (method == "POST" && setup != Some("1"))
        {
            return Err(403);
        }
        let len = length.unwrap_or("0").parse::<usize>().map_err(|_| 400u16)?;
        let body = &bytes[end + 4..];
        if len > 1024 || body.len() > len {
            return Err(400);
        }
        if body.len() < len {
            return Ok(None);
        }
        Ok(Some(Self {
            method,
            path,
            body: std::str::from_utf8(body).map_err(|_| 400u16)?,
        }))
    }

    pub fn field(&self, name: &str) -> Option<String> {
        let value = self
            .body
            .split('&')
            .filter_map(|s| s.split_once('='))
            .find(|(k, _)| *k == name)?
            .1;
        let mut bytes = value.bytes();
        let mut decoded = Vec::new();
        while let Some(b) = bytes.next() {
            decoded.push(match b {
                b'+' => b' ',
                b'%' => {
                    let hi = char::from(bytes.next()?).to_digit(16)?;
                    let lo = char::from(bytes.next()?).to_digit(16)?;
                    (hi * 16 + lo) as u8
                }
                _ => b,
            });
        }
        String::from_utf8(decoded).ok()
    }

    pub fn search_url(&self) -> Option<String> {
        use std::fmt::Write;
        let name = self.field("name")?;
        let name = name.trim();
        if name.len() < 2 || !printable(name, 80) {
            return None;
        }
        let mut url = String::from("https://geocoding-api.open-meteo.com/v1/search?count=6&name=");
        for b in name.bytes() {
            write!(url, "%{b:02X}").ok()?;
        }
        Some(url)
    }
}

/// Only send the phone the five geocoding fields it consumes.
pub fn towns(data: &[u8]) -> Option<String> {
    #[derive(serde::Deserialize, serde::Serialize)]
    struct Town {
        name: String,
        admin1: Option<String>,
        country: Option<String>,
        latitude: f32,
        longitude: f32,
    }
    #[derive(serde::Deserialize, serde::Serialize)]
    struct Matches {
        #[serde(default)]
        results: Vec<Town>,
    }
    let mut matches: Matches = serde_json::from_slice(data).ok()?;
    matches.results.truncate(6);
    matches.results.retain(|t| {
        !t.name.is_empty()
            && (-90.0..=90.0).contains(&t.latitude)
            && (-180.0..=180.0).contains(&t.longitude)
    });
    serde_json::to_string(&matches).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fragmented_form_and_origin() {
        let request=b"POST /wifi HTTP/1.1\r\nHost: example.test:80\r\nx-meteo-setup: 1\r\nContent-Length: 15\r\n\r\nssid=A+B%26C%2B";
        for i in 0..request.len() {
            assert!(
                Request::parse(&request[..i], "example.test")
                    .unwrap()
                    .is_none()
            );
        }
        let form = Request::parse(request, "example.test").unwrap().unwrap();
        assert_eq!(form.field("ssid").as_deref(), Some("A B&C+"));
        assert!(matches!(Request::parse(request, "other.test"), Err(403)));
        assert!(matches!(
            Request::parse(b"POST /cancel HTTP/1.1\r\nHost: x\r\n\r\n", "x"),
            Err(403)
        ));
    }
    #[test]
    fn save_requires_tested_wifi() {
        let r = Request {
            method: "POST",
            path: "/save",
            body: "label=Demo&latitude=1&longitude=-2",
        };
        let wifi = || Credentials::new("Example", "").unwrap();
        for stage in [
            Stage::Wifi,
            Stage::Testing(wifi()),
            Stage::Failed,
            Stage::Saved,
            Stage::Cancelled,
        ] {
            assert!(stage.candidate(&r).is_none());
        }
        let stage = Stage::Town(wifi());
        assert_eq!(stage.candidate(&r).unwrap().coordinates(), (1., -2.));
        assert_eq!(stage.timeout().as_secs(), 300);
        assert_eq!(Stage::Saved.timeout().as_millis(), 2500);
    }

    #[test]
    fn geocoding_is_encoded_and_filtered() {
        let r = Request {
            method: "POST",
            path: "/towns",
            body: "name=A%26B",
        };
        assert!(r.search_url().unwrap().ends_with("name=%41%26%42"));
        let data=br#"{"results":[{"name":"Demo","latitude":1,"longitude":2,"id":42},{"name":"Invalid","latitude":100,"longitude":1}]}"#;
        let reply = towns(data).unwrap();
        assert!(reply.contains("Demo"));
        assert!(!reply.contains("Invalid") && !reply.contains("42"));
        assert!(towns(b"not JSON").is_none());
        assert_eq!(towns(b"{}").unwrap(), r#"{"results":[]}"#);
    }
}
