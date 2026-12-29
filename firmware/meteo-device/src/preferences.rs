use crate::{cloud::PROJECT, Result};
use esp_idf_svc::{
    handle::RawHandle,
    nvs::{EspDefaultNvs, EspDefaultNvsPartition},
    sys,
};
use meteo_core::{
    battery::{valid_full_reference, DEFAULT_FULL_VOLTS},
    cloud::Token,
    settings::Settings,
};
use std::ffi::CStr;

pub struct Preferences {
    partition: Option<EspDefaultNvsPartition>,
    pub full_volts: f32,
    pub config: Option<Settings>,
    pub dark: bool,
    pub token: Option<Token>,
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
        let token = nvs.as_ref().and_then(read_token);
        Self {
            token,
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

    pub fn disable(&mut self) -> Result<()> {
        self.writer()?.remove("cloud-token")?;
        self.token = None;
        Ok(())
    }

    pub fn pair(&mut self, token: Token) -> Result<()> {
        let nvs = self.writer()?;
        let value = std::ffi::CString::new(token.credential(PROJECT))?;
        // SAFETY: nvs and both C strings remain live through the synchronous update.
        // Avoid erasing a working credential before the replacement is stored.
        unsafe {
            sys::esp!(sys::nvs_set_str(
                nvs.handle(),
                c"cloud-token".as_ptr(),
                value.as_ptr()
            ))?;
            sys::esp!(sys::nvs_commit(nvs.handle()))?;
        }
        self.token = Some(token);
        Ok(())
    }
}

fn read_token(nvs: &EspDefaultNvs) -> Option<Token> {
    let mut buffer = [0u8; 192];
    let mut len = buffer.len();
    // SAFETY: len describes the writable buffer. Validate the returned bytes before
    // treating an Arduino string as UTF-8, even if NVS contents are damaged.
    unsafe {
        sys::esp!(sys::nvs_get_str(
            nvs.handle(),
            c"cloud-token".as_ptr(),
            buffer.as_mut_ptr().cast(),
            &mut len
        ))
        .ok()?;
    }
    let saved = CStr::from_bytes_with_nul(buffer.get(..len)?)
        .ok()?
        .to_str()
        .ok()?;
    Token::load(PROJECT, saved)
}
