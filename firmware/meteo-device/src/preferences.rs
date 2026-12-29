use crate::Result;
use esp_idf_svc::nvs::{EspDefaultNvs, EspDefaultNvsPartition};
use meteo_core::battery::{valid_full_reference, DEFAULT_FULL_VOLTS};

pub struct Preferences {
    pub full_volts: f32,
    pub location: String,
    pub dark: bool,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            full_volts: DEFAULT_FULL_VOLTS,
            location: String::new(),
            dark: false,
        }
    }
}

pub fn load() -> Result<Preferences> {
    let partition = EspDefaultNvsPartition::take_with(false)?;
    let settings = EspDefaultNvs::new(partition, "mini-meteo", false)?;
    let mut bytes = [0; 4];
    // Arduino Preferences stores float values as four-byte blobs.
    let full = settings
        .get_blob("full-v", &mut bytes)
        .ok()
        .flatten()
        .and_then(|data| data.try_into().ok())
        .map(f32::from_le_bytes)
        .filter(|&v| valid_full_reference(v));
    let mut record = [0; 120];
    let location = settings
        .get_blob("config-v1", &mut record)
        .ok()
        .flatten()
        .and_then(meteo_core::settings::location)
        .unwrap_or_default()
        .to_owned();
    Ok(Preferences {
        full_volts: full.unwrap_or(DEFAULT_FULL_VOLTS),
        location,
        dark: settings.get_u8("dark").ok().flatten() == Some(1),
    })
}
