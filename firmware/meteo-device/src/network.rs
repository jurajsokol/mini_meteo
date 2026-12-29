use crate::{portal, preferences::Preferences, Result};
use esp_idf_svc::{
    eventloop::EspSystemEventLoop,
    hal::modem::Modem,
    handle::RawHandle,
    http::client::{Configuration as HttpConfig, EspHttpConnection, FollowRedirectsPolicy, Method},
    sntp::EspSntp,
    sys,
    wifi::{AccessPointConfiguration, AuthMethod, ClientConfiguration, Configuration, EspWifi},
};
use meteo_core::{
    settings::{Credentials, Settings},
    weather::{self, Cache},
};
use std::{
    sync::atomic::{AtomicU32, Ordering::Relaxed},
    thread::sleep,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

#[link_section = ".rtc.data"]
static WEATHER: [AtomicU32; weather::WORDS] = [const { AtomicU32::new(0) }; weather::WORDS];

pub fn update(
    modem: Modem<'static>,
    prefs: &mut Preferences,
    timer: bool,
    requested: bool,
    voltage: Option<f32>,
    show: impl FnOnce(&str, &str, &str) -> Result<()>,
) -> Cache {
    let setup = !timer && (requested || prefs.config.is_none());
    let mut words = std::array::from_fn(|i| WEATHER[i].load(Relaxed));
    // Setup can replace the active site. On cold boot it always precedes
    // the first fetch, so bind the new RTC record to the final coordinates.
    let mut radio = None;
    if setup {
        if let Ok(mut wifi) = start_radio(modem) {
            if portal::run(&mut wifi, prefs, voltage, show).is_err() {
                println!("setup unavailable");
            }
            if stop(&mut wifi).is_ok() {
                radio = Some(wifi);
            }
        }
        let Some(config) = &prefs.config else {
            return Cache::default();
        };
        return cycle(false, config, &mut words, || {
            radio.and_then(|mut wifi| fetch(&mut wifi, config))
        });
    }
    let Some(config) = &prefs.config else {
        return Cache::default();
    };
    cycle(timer, config, &mut words, || {
        let mut wifi = start_radio(modem).ok()?;
        fetch(&mut wifi, config)
    })
}

fn start_radio(modem: Modem<'static>) -> Result<EspWifi<'static>> {
    Ok(EspWifi::new(modem, EspSystemEventLoop::take()?, None)?)
}

fn cycle(
    timer: bool,
    config: &Settings,
    words: &mut [u32; weather::WORDS],
    fetch: impl FnOnce() -> Option<Vec<u8>>,
) -> Cache {
    let cache = Cache::cycle(timer, config.coordinates(), words, fetch);
    match cache.forecast() {
        Some(f) => println!("forecast age_min={}", f.age_minutes),
        None => println!("forecast unavailable"),
    }
    for (slot, value) in WEATHER.iter().zip(*words) {
        slot.store(value, Relaxed);
    }
    cache
}

fn fetch(wifi: &mut EspWifi<'_>, config: &Settings) -> Option<Vec<u8>> {
    let result = (|| -> Result<Vec<u8>> {
        connect(wifi, config.wifi(), None)?;
        #[cfg(feature = "network-probe")]
        println!(
            "HTTPS probe success={}",
            get("https://example.com/").is_ok()
        );
        get(&weather::forecast_url(config.coordinates()))
    })();
    if stop(wifi).is_err() {
        println!("Wi-Fi stop failed");
    }
    result.ok()
}

pub fn stop(wifi: &mut EspWifi<'_>) -> Result<()> {
    wifi.stop()?;
    wait_for(5, || {
        Ok(!wifi.driver().is_sta_started()? && !wifi.driver().is_ap_started()?)
    })?;
    println!("Wi-Fi stopped");
    Ok(())
}

pub fn wait_for(seconds: u64, ready: impl Fn() -> Result<bool>) -> Result<()> {
    let start = Instant::now();
    while !ready()? {
        if start.elapsed() >= Duration::from_secs(seconds) {
            return Err("timeout".into());
        }
        sleep(Duration::from_millis(100));
    }
    Ok(())
}

pub fn connect(
    wifi: &mut EspWifi<'_>,
    credentials: &Credentials,
    ap: Option<&AccessPointConfiguration>,
) -> Result<()> {
    let (ssid, password) = credentials.fields();
    let client = ClientConfiguration {
        ssid: ssid.try_into().map_err(|_| "invalid SSID length")?,
        password: password.try_into().map_err(|_| "invalid password length")?,
        auth_method: if password.is_empty() {
            AuthMethod::None
        } else {
            AuthMethod::WPA2Personal
        },
        ..Default::default()
    };
    if let Some(ap) = ap {
        if wifi.driver().is_sta_started()? {
            let _ = wifi.disconnect();
            wait_for(2, || Ok(!wifi.driver().is_sta_connected()?))?;
        }
        wifi.set_configuration(&Configuration::Mixed(client, ap.clone()))?;
    } else {
        wifi.set_configuration(&Configuration::Client(client))?;
        wifi.start()?;
    }
    wait_for(5, || Ok(wifi.is_started()?))?;
    wifi.connect()?;
    wait_for(8, || Ok(wifi.is_up()?))
}

pub fn get(url: &str) -> Result<Vec<u8>> {
    // ESP-IDF retains wall time across deep sleep. Require a real date for TLS.
    let clock_valid = || {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .is_ok_and(|d| d.as_secs() >= 1_704_067_200)
    };
    if !clock_valid() {
        let _clock = EspSntp::new_default()?;
        wait_for(5, || Ok(clock_valid()))?;
    }
    let mut http = EspHttpConnection::new(&HttpConfig {
        timeout: Some(Duration::from_secs(4)),
        crt_bundle_attach: Some(sys::esp_crt_bundle_attach),
        follow_redirects_policy: FollowRedirectsPolicy::FollowNone,
        ..Default::default()
    })?;
    let start = Instant::now();
    http.initiate_request(Method::Get, url, &[])?;
    http.initiate_response()?;
    if http.status() != 200 {
        return Err("HTTPS status".into());
    }
    let mut body = Vec::new();
    let mut chunk = [0; 512];
    while start.elapsed() < Duration::from_secs(15) {
        let size = http.read(&mut chunk)?;
        if size == 0 {
            // SAFETY: http owns the active response until this check returns.
            if unsafe { sys::esp_http_client_is_complete_data_received(http.handle()) } {
                return Ok(body);
            }
            return Err("incomplete HTTPS response".into());
        }
        if body.len() + size > 8192 {
            return Err("response too large".into());
        }
        body.extend_from_slice(&chunk[..size]);
    }
    Err("HTTPS timeout".into())
}
