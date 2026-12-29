//! Read the Wi-Fi fields and location of the Arduino config-v1 record.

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
}
