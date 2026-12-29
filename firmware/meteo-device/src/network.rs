use esp_idf_svc::{
    eventloop::EspSystemEventLoop,
    hal::modem::Modem,
    http::client::{Configuration as HttpConfig, EspHttpConnection, FollowRedirectsPolicy, Method},
    nvs::{EspDefaultNvs, EspDefaultNvsPartition},
    sntp::{EspSntp, SyncStatus},
    sys,
    wifi::{AuthMethod, ClientConfiguration, Configuration, EspWifi},
};
use std::thread::sleep;
use std::time::{Duration, Instant};

use super::Result;

pub fn probe(modem: Modem<'static>) -> Result<()> {
    // Never erase or migrate the user's NVS during the probe.
    let partition = EspDefaultNvsPartition::take_with(false)?;
    let settings = EspDefaultNvs::new(partition, "mini-meteo", false)?;
    let mut buffer = [0; 120];
    let (ssid, password) = settings
        .get_blob("config-v1", &mut buffer)?
        .and_then(meteo_core::settings::wifi_credentials)
        .ok_or("missing or invalid config-v1")?;
    let config = Configuration::Client(ClientConfiguration {
        ssid: ssid.try_into().map_err(|_| "invalid SSID length")?,
        password: password.try_into().map_err(|_| "invalid password length")?,
        auth_method: AuthMethod::WPA2Personal,
        ..Default::default()
    });
    let mut wifi = EspWifi::new(modem, EspSystemEventLoop::take()?, None)?;
    wifi.set_configuration(&config)?;
    let result = check_network(&mut wifi);
    wifi.stop()?;
    wait_for("Wi-Fi stop", 5, || Ok(!wifi.is_started()?))?;
    println!("stage2 Wi-Fi stopped");
    result
}

fn wait_for(label: &str, seconds: u64, ready: impl Fn() -> Result<bool>) -> Result<()> {
    let start = Instant::now();
    while !ready()? {
        if start.elapsed() >= Duration::from_secs(seconds) {
            return Err(format!("{label} timed out").into());
        }
        sleep(Duration::from_millis(100));
    }
    Ok(())
}

fn check_network(wifi: &mut EspWifi<'_>) -> Result<()> {
    wifi.start()?;
    wait_for("Wi-Fi start", 5, || Ok(wifi.is_started()?))?;
    wifi.connect()?;
    wait_for("Wi-Fi association and DHCP", 20, || Ok(wifi.is_up()?))?;
    println!("stage2 IP acquired");

    let clock = EspSntp::new_default()?;
    wait_for("SNTP", 20, || {
        Ok(clock.get_sync_status() == SyncStatus::Completed)
    })?;

    let mut http = EspHttpConnection::new(&HttpConfig {
        timeout: Some(Duration::from_secs(10)),
        crt_bundle_attach: Some(sys::esp_crt_bundle_attach),
        follow_redirects_policy: FollowRedirectsPolicy::FollowNone,
        ..Default::default()
    })?;
    http.initiate_request(Method::Get, "https://example.com/", &[])?;
    http.initiate_response()?;
    let status = http.status();
    if status != 200 || http.read(&mut [0; 64])? == 0 {
        return Err(format!("unexpected HTTPS response ({status})").into());
    }
    println!("stage2 verified HTTPS {status}");
    Ok(())
}
