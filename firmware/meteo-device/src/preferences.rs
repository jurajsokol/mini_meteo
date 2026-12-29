use crate::Result;
use esp_idf_svc::{
    handle::RawHandle,
    nvs::{EspDefaultNvs, EspDefaultNvsPartition},
    sys,
};
use meteo_core::{
    battery::{valid_full_reference, DEFAULT_FULL_VOLTS},
    settings::Settings,
};
use std::ffi::CStr;

pub struct Preferences {
    partition: Option<EspDefaultNvsPartition>,
    pub full_volts: f32,
    pub config: Option<Settings>,
    pub dark: bool,
}

impl Preferences {
    pub fn load() -> Self {
        // Never allow automatic erasure on an NVS initialization error.
        let partition = EspDefaultNvsPartition::take_with(false).ok();
        let nvs = partition
            .as_ref()
            .and_then(|p| EspDefaultNvs::new(p.clone(), "mini-meteo", false).ok());
        let mut bytes = [0; 4];
        let full_volts = nvs
            .as_ref()
            .and_then(|n| n.get_blob("full-v", &mut bytes).ok().flatten())
            .and_then(|data| data.try_into().ok())
            .map(f32::from_le_bytes)
            .filter(|&v| valid_full_reference(v))
            .unwrap_or(DEFAULT_FULL_VOLTS);
        let mut record = [0; 120];
        let config = nvs
            .as_ref()
            .and_then(|n| n.get_blob("config-v1", &mut record).ok().flatten())
            .and_then(Settings::decode);
        let dark = nvs.as_ref().and_then(|n| n.get_u8("dark").ok().flatten()) == Some(1);
        Self {
            partition,
            full_volts,
            config,
            dark,
        }
    }

    fn writer(&self) -> Result<EspDefaultNvs> {
        let partition = self.partition.as_ref().ok_or("NVS unavailable")?;
        Ok(EspDefaultNvs::new(partition.clone(), "mini-meteo", true)?)
    }

    fn blob(&self, key: &CStr, bytes: &[u8]) -> Result<()> {
        let nvs = self.writer()?;
        // EspNvs::set_blob erases the previous value before attempting the update.
        // SAFETY: nvs owns an open handle and both inputs live through the synchronous calls.
        unsafe {
            sys::esp!(sys::nvs_set_blob(
                nvs.handle(),
                key.as_ptr(),
                bytes.as_ptr().cast(),
                bytes.len()
            ))?;
            sys::esp!(sys::nvs_commit(nvs.handle()))?;
        }
        Ok(())
    }

    pub fn save(&mut self, settings: Settings) -> Result<()> {
        self.blob(c"config-v1", &settings.encode())?;
        self.config = Some(settings);
        Ok(())
    }
    pub fn theme(&mut self, dark: bool) -> Result<()> {
        self.writer()?.set_u8("dark", dark.into())?;
        self.dark = dark;
        Ok(())
    }
    pub fn calibrate(&mut self, full: f32) -> Result<()> {
        if !valid_full_reference(full) {
            return Err("invalid reference".into());
        }
        self.blob(c"full-v", &full.to_le_bytes())?;
        self.full_volts = full;
        Ok(())
    }
}
