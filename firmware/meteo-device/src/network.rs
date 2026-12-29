use crate::{cloud, portal, preferences::Preferences, Result};
use esp_idf_svc::{
    eventloop::EspSystemEventLoop,
    hal::modem::Modem,
    handle::RawHandle,
    http::client::{Configuration as HttpConfig, EspHttpConnection, FollowRedirectsPolicy, Method},
    sntp::EspSntp,
    sys,
    wifi::{
        AccessPointConfiguration, AuthMethod, ClientConfiguration, Configuration, EspWifi,
        ScanMethod,
    },
};
use meteo_core::{
    battery::estimate_battery_percent,
    display::Dashboard,
    settings::Credentials,
    weather::{self, Cache},
};
use std::{
    sync::atomic::{AtomicU32, Ordering::Relaxed},
    thread::sleep,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

#[link_section = ".rtc.data"]
static WEATHER: [AtomicU32; weather::WORDS] = [const { AtomicU32::new(0) }; weather::WORDS];

// Only retain a channel hint. ESP-IDF searches other channels if the AP moves.
#[link_section = ".rtc.data"]
static CHANNEL: AtomicU32 = AtomicU32::new(0);

pub enum Screen<'a> {
    Setup(&'a str, &'a str, &'a str),
    Pair(Option<&'a str>, &'a str),
}

pub fn update(
    modem: Modem<'static>,
    prefs: &mut Preferences,
    timer: bool,
    requested: bool,
    data: &mut Dashboard<'_>,
    mut show: impl FnMut(Screen<'_>) -> Result<()>,
) -> Cache {
    if !timer {
        CHANNEL.store(0, Relaxed);
    }
    let mut modem = Some(modem);
    let mut start = || EspWifi::new(modem.take()?, EspSystemEventLoop::take().ok()?, None).ok();
    let mut radio = None;
    let mut pair = false;
    if !timer && (requested || prefs.config.is_none()) {
        if let Some(mut wifi) = start() {
            match portal::run(&mut wifi, prefs, data.voltage, |ssid, password, host| {
                show(Screen::Setup(ssid, password, host))
            }) {
                Ok(requested) => pair = requested,
                Err(_) => println!("setup unavailable"),
            }
            if stop(&mut wifi).is_ok() {
                radio = Some(wifi)
            }
        }
    }

    data.percent = data
        .voltage
        .and_then(|v| estimate_battery_percent(v, prefs.full_volts))
        .map(f32::round);
    data.dark = prefs.dark;
    let Some(config) = &prefs.config else {
        cloud::sync(false, None, false, data);
        return Cache::default();
    };
    let site = config.coordinates();
    let mut words = std::array::from_fn(|i| WEATHER[i].load(Relaxed));
    let mut online = false;
    let mut join = || {
        if radio.is_none() {
            radio = start();
        }
        online = radio.as_mut().is_some_and(|wifi| {
            connect(wifi, config.wifi(), None).is_ok() && ensure_clock().is_ok()
        });
        online
    };
    // A paired station sends indoor samples on every wake. Weather-only
    // stations start the radio lazily, once per hour.
    let sync = pair || prefs.token.is_some();
    let connected = sync && join();
    let cache = Cache::cycle(timer, site, &mut words, || {
        if !(connected || (!sync && join())) {
            return None;
        }
        #[cfg(feature = "network-probe")]
        println!(
            "HTTPS probe success={}",
            get("https://example.com/").is_ok()
        );
        get(&weather::forecast_url(site)).ok()
    });
    for (slot, value) in WEATHER.iter().zip(words) {
        slot.store(value, Relaxed);
    }
    match cache.forecast() {
        Some(f) => println!("forecast age_min={}", f.age_minutes),
        None => println!("forecast unavailable"),
    }
    if pair {
        cloud::pair(radio.as_ref().filter(|_| online), prefs, &mut show);
    }
    let reading = Dashboard {
        location: prefs.config.as_ref().map_or("", |s| s.location()),
        forecast: cache.forecast(),
        ..*data
    };
    cloud::sync(timer, prefs.token.as_ref(), online, &reading);
    if let Some(mut wifi) = radio {
        if stop(&mut wifi).is_err() {
            println!("Wi-Fi stop failed");
        }
    }
    cache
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
    // A cold boot still selects the strongest matching AP. On timer wakes
    // use the previous channel first and stop scanning on a match. Clear
    // the hint before trying so a failed join restores full scan next time.
    let hint = if ap.is_none() {
        CHANNEL.swap(0, Relaxed)
    } else {
        0
    };
    let channel = (1..=13).contains(&hint).then_some(hint as u8);
    let client = ClientConfiguration {
        channel,
        scan_method: if channel.is_some() {
            ScanMethod::FastScan
        } else {
            ScanMethod::default()
        },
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
    wait_for(8, || Ok(wifi.is_up()?))?;
    if ap.is_none() {
        let mut primary = 0;
        let mut secondary = 0;
        // SAFETY: Wi-Fi is started and both output pointers refer to local
        // variables that remain valid for the synchronous channel query.
        if unsafe { sys::esp_wifi_get_channel(&mut primary, &mut secondary) } == sys::ESP_OK {
            CHANNEL.store(primary.into(), Relaxed);
        }
    }
    Ok(())
}

fn ensure_clock() -> Result<()> {
    // ESP-IDF retains wall time across deep sleep. Require a real date for TLS.
    let clock_valid = || {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .is_ok_and(|d| d.as_secs() >= meteo_core::cloud::EARLIEST)
    };
    if !clock_valid() {
        let _clock = EspSntp::new_default()?;
        wait_for(5, || Ok(clock_valid()))?;
    }
    Ok(())
}

pub fn get(url: &str) -> Result<Vec<u8>> {
    request(url, None, None)
}

pub fn post(url: &str, auth: Option<&str>, data: &[u8]) -> Result<Vec<u8>> {
    request(url, auth, Some(data))
}

fn request(url: &str, auth: Option<&str>, payload: Option<&[u8]>) -> Result<Vec<u8>> {
    ensure_clock()?;
    let mut http = EspHttpConnection::new(&HttpConfig {
        timeout: Some(Duration::from_secs(if payload.is_some() { 10 } else { 4 })),
        crt_bundle_attach: Some(sys::esp_crt_bundle_attach),
        follow_redirects_policy: FollowRedirectsPolicy::FollowNone,
        ..Default::default()
    })?;
    let start = Instant::now();
    if let Some(mut body) = payload {
        let length = body.len().to_string();
        let mut headers = vec![
            ("Content-Type", "application/json"),
            ("Content-Length", length.as_str()),
        ];
        if let Some(value) = auth {
            headers.push(("Authorization", value));
        }
        http.initiate_request(Method::Post, url, &headers)?;
        while !body.is_empty() {
            let written = http.write(body)?;
            if written == 0 || start.elapsed() >= Duration::from_secs(15) {
                return Err("HTTPS write failed".into());
            }
            body = &body[written..];
        }
    } else {
        http.initiate_request(Method::Get, url, &[])?;
    }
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
