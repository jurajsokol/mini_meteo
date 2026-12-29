//! Read and write the Arduino config-v1 record.

fn field(bytes: &[u8]) -> Option<&str> {
    let end = bytes.iter().position(|&b| b == 0)?;
    std::str::from_utf8(&bytes[..end]).ok()
}

/// Two little-endian floats, char arrays of 33, 65 and 13 bytes, one pad byte.
pub fn wifi_credentials(record: &[u8]) -> Option<(&str, &str)> {
    if record.len() != 120 {
        return None;
    }
    let latitude = f32::from_le_bytes(record[..4].try_into().ok()?);
    let longitude = f32::from_le_bytes(record[4..8].try_into().ok()?);
    let ssid = field(&record[8..41])?;
    if !(-90.0..=90.0).contains(&latitude)
        || !(-180.0..=180.0).contains(&longitude)
        || ssid.is_empty()
        || field(&record[106..119])?.is_empty()
    {
        return None;
    }
    Some((ssid, field(&record[41..106])?))
}

/// Only expose the label if the rest of the Arduino record is valid.
pub fn location(record: &[u8]) -> Option<&str> {
    wifi_credentials(record)?;
    field(&record[106..119])
}

pub struct Credentials {
    ssid: String,
    password: String,
}

pub fn printable(text: &str, max: usize) -> bool {
    text.len() <= max && !text.bytes().any(|b| b.is_ascii_control())
}

impl Credentials {
    pub fn new(ssid: &str, password: &str) -> Option<Self> {
        (printable(ssid, 32) && !ssid.is_empty() && printable(password, 64) && password.is_ascii())
            .then(|| Self {
                ssid: ssid.into(),
                password: password.into(),
            })
    }

    pub fn fields(&self) -> (&str, &str) {
        (&self.ssid, &self.password)
    }
}

pub struct Settings {
    wifi: Credentials,
    location: String,
    latitude: f32,
    longitude: f32,
}

impl Settings {
    pub fn new(wifi: Credentials, label: &str, latitude: f32, longitude: f32) -> Option<Self> {
        let location = label.trim();
        if location.is_empty()
            || !location.is_ascii()
            || !printable(location, 12)
            || !(-90.0..=90.0).contains(&latitude)
            || !(-180.0..=180.0).contains(&longitude)
        {
            return None;
        }
        Some(Self {
            wifi,
            location: location.into(),
            latitude,
            longitude,
        })
    }

    pub fn decode(record: &[u8]) -> Option<Self> {
        let (ssid, password) = wifi_credentials(record)?;
        Some(Self {
            wifi: Credentials {
                ssid: ssid.into(),
                password: password.into(),
            },
            location: field(&record[106..119])?.into(),
            latitude: f32::from_le_bytes(record[..4].try_into().ok()?),
            longitude: f32::from_le_bytes(record[4..8].try_into().ok()?),
        })
    }

    pub fn encode(&self) -> [u8; 120] {
        let mut bytes = [0; 120];
        bytes[..4].copy_from_slice(&self.latitude.to_le_bytes());
        bytes[4..8].copy_from_slice(&self.longitude.to_le_bytes());
        for (start, s) in [
            (8, &self.wifi.ssid),
            (41, &self.wifi.password),
            (106, &self.location),
        ] {
            bytes[start..start + s.len()].copy_from_slice(s.as_bytes());
        }
        bytes
    }

    pub fn wifi(&self) -> &Credentials {
        &self.wifi
    }
    pub fn location(&self) -> &str {
        &self.location
    }
    pub fn coordinates(&self) -> (f32, f32) {
        (self.latitude, self.longitude)
    }
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_c_layout_and_ignores_padding() {
        let mut bytes = [0; 120];
        bytes[8..40].fill(b'x');
        bytes[41..44].copy_from_slice(b"key");
        bytes[106] = b'A';
        bytes[119] = 255;
        assert_eq!(location(&bytes), Some("A"));
        assert_eq!(
            wifi_credentials(&bytes),
            Some(("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "key"))
        );
        assert_eq!(wifi_credentials(&bytes[..119]), None);
        bytes[41..106].fill(b'y');
        assert_eq!(wifi_credentials(&bytes), None);
        bytes[105] = 0;
        bytes[..4].copy_from_slice(&f32::NAN.to_le_bytes());
        assert_eq!(wifi_credentials(&bytes), None);
    }

    #[test]
    fn round_trip_and_limits() {
        let wifi = || Credentials::new("Example", "").unwrap();
        let config = Settings::new(wifi(), " Demo ", -90., 180.).unwrap();
        let bytes = config.encode();
        assert_eq!(&bytes[106..], b"Demo\0\0\0\0\0\0\0\0\0\0");
        assert_eq!(
            Settings::decode(&bytes).unwrap().coordinates(),
            (-90., 180.)
        );
        for (start, end) in [(8, 41), (41, 106), (106, 119)] {
            let mut broken = bytes;
            broken[start..end].fill(b'x');
            assert!(Settings::decode(&broken).is_none());
        }
        assert!(Settings::new(wifi(), "Demo", 0., 181.).is_none());
        assert!(Settings::new(wifi(), "Demo", f32::NAN, 0.).is_none());
        assert!(Settings::new(wifi(), "ü", 0., 0.).is_none());
        assert!(Credentials::new("bad\0", "").is_none());
        assert!(Credentials::new("demo", &"x".repeat(65)).is_none());
    }
}
