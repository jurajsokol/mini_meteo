use crate::{cloud::PROJECT, network, preferences::Preferences, Result};
use esp_idf_svc::{
    sys,
    wifi::{AccessPointConfiguration, AuthMethod, Configuration, EspWifi, WifiDeviceId},
};
use meteo_core::{
    battery::{valid_full_reference, DEFAULT_FULL_VOLTS},
    settings::Credentials,
    setup::{Request, Stage},
};
use std::{
    borrow::Cow,
    io::{ErrorKind, Read, Write},
    net::{TcpListener, TcpStream},
    thread::sleep,
    time::{Duration, Instant},
};

const PAGE: &str = include_str!("../../../src/phone_setup_page.h");

pub fn run(
    wifi: &mut EspWifi<'_>,
    prefs: &mut Preferences,
    voltage: Option<f32>,
    show: impl FnOnce(&str, &str, &str) -> Result<()>,
) -> Result<bool> {
    // Enable the radio as an entropy source before generating the one-time key.
    wifi.set_configuration(&Configuration::Client(Default::default()))?;
    wifi.start()?;
    network::wait_for(5, || Ok(wifi.is_started()?))?;
    let mac = wifi.get_mac(WifiDeviceId::Sta)?;
    let name = format!("Mini-Meteo-{:02X}{:02X}", mac[1], mac[0]);
    let mut random = [0u8; 12];
    // SAFETY: the entire destination is uniquely borrowed and initialized by IDF.
    unsafe { sys::esp_fill_random(random.as_mut_ptr().cast(), random.len()) };
    let password: String = random
        .iter()
        .map(|b| b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789"[(b & 31) as usize] as char)
        .collect();
    let ap = AccessPointConfiguration {
        ssid: name.as_str().try_into().map_err(|_| "AP name")?,
        password: password.as_str().try_into().map_err(|_| "AP key")?,
        auth_method: AuthMethod::WPA2Personal,
        channel: 1,
        max_connections: 1,
        ..Default::default()
    };
    // Configure the protected AP before starting it, so no default AP is advertised.
    network::stop(wifi)?;
    wifi.set_configuration(&Configuration::AccessPoint(ap.clone()))?;
    wifi.start()?;
    network::wait_for(5, || {
        Ok(wifi.ap_netif().is_up()? && wifi.driver().is_ap_started()?)
    })?;
    let ip = wifi.ap_netif().get_ip_info()?.ip;
    if ip.is_unspecified() {
        return Err("AP address unavailable".into());
    }
    let host = ip.to_string();
    let listener = TcpListener::bind((ip, 80))?;
    listener.set_nonblocking(true)?;
    show(&name, &password, &host)?;

    let mut session = Session {
        stage: Stage::Wifi,
        pair: false,
        prefs,
        voltage,
        last: Instant::now(),
    };
    let mut buf = vec![0; 4096];
    while session.last.elapsed() < session.stage.timeout() {
        match listener.accept() {
            Ok((mut stream, _)) => {
                let _ = session.serve(&mut stream, &host, &mut buf, wifi);
                drop(stream);
                if matches!(session.stage, Stage::Testing(_)) {
                    // Return 202 before the AP moves to the router's channel.
                    sleep(Duration::from_millis(250));
                    if let Stage::Testing(credentials) =
                        std::mem::replace(&mut session.stage, Stage::Failed)
                    {
                        if network::connect(wifi, &credentials, Some(&ap)).is_ok() {
                            session.stage = Stage::Town(credentials);
                        } else {
                            let _ = wifi.disconnect();
                            wifi.set_configuration(&Configuration::AccessPoint(ap.clone()))?;
                        }
                    }
                }
            }
            Err(e) if e.kind() == ErrorKind::WouldBlock => sleep(Duration::from_millis(20)),
            Err(e) => return Err(e.into()),
        }
    }
    Ok(session.pair)
}

struct Session<'a> {
    stage: Stage,
    pair: bool,
    prefs: &'a mut Preferences,
    voltage: Option<f32>,
    last: Instant,
}

type Reply = std::result::Result<(u16, &'static str, Cow<'static, str>), (u16, &'static str)>;
fn text(body: &'static str) -> Reply {
    Ok((200, "text/plain", body.into()))
}
fn json(body: String) -> Reply {
    Ok((200, "application/json", body.into()))
}

impl Session<'_> {
    fn serve(
        &mut self,
        stream: &mut TcpStream,
        host: &str,
        buf: &mut [u8],
        wifi: &EspWifi<'_>,
    ) -> Result<()> {
        stream.set_nonblocking(false)?;
        stream.set_read_timeout(Some(Duration::from_secs(2)))?;
        stream.set_write_timeout(Some(Duration::from_secs(2)))?;
        let start = Instant::now();
        let mut used = 0;
        let reply = loop {
            if used == buf.len() || start.elapsed() >= Duration::from_secs(3) {
                break Err((400, "Incomplete request"));
            }
            let n = stream.read(&mut buf[used..])?;
            if n == 0 {
                return Ok(());
            }
            used += n;
            match Request::parse(&buf[..used], host) {
                Ok(None) => continue,
                Err(code) => break Err((code, "Open the address shown on Mini Meteo.")),
                Ok(Some(request)) => break self.handle(request, wifi),
            }
        };
        let (code, mime, body) =
            reply.unwrap_or_else(|(code, message)| (code, "text/plain", message.into()));
        let reason = if code < 300 { "OK" } else { "Error" };
        write!(
            stream,
            "HTTP/1.1 {code} {reason}\r\nCache-Control: no-store\r\nConnection: close\r\n\
            Content-Type: {mime}; charset=utf-8\r\nContent-Length: {}\r\n\r\n",
            body.len()
        )?;
        stream.write_all(body.as_bytes())?;
        Ok(())
    }

    fn battery(&self) -> Reply {
        let voltage = self.voltage.ok_or((503, "Startup reading unavailable."))?;
        let info = serde_json::json!({
            "voltage": voltage,
            "full": self.prefs.full_volts,
            "canSet": valid_full_reference(voltage),
        });
        json(info.to_string())
    }

    fn handle(&mut self, r: Request<'_>, wifi: &EspWifi<'_>) -> Reply {
        let invalid = (400, "Check the supplied settings.");
        let storage = (500, "Could not save settings.");
        if r.method == "POST" && self.stage.finished() {
            return Err((409, "Setup closed."));
        }
        match (r.method, r.path) {
            ("GET", "/") => {
                if !self.stage.finished() {
                    self.last = Instant::now()
                }
                let html = PAGE
                    .split_once("R\"HTML(")
                    .and_then(|(_, s)| s.split_once(")HTML\""))
                    .ok_or((500, "Page unavailable."))?
                    .0;
                Ok((200, "text/html", html.into()))
            }
            ("GET", "/state") => text(self.stage.name()),
            ("GET", "/cloud") => {
                let info = serde_json::json!({
                    "available": !PROJECT.is_empty(),
                    "enabled": self.prefs.token.is_some(),
                    "configured": self.prefs.config.is_some(),
                });
                json(info.to_string())
            }
            ("POST", "/cloud") => {
                if matches!(self.stage, Stage::Testing(_)) {
                    return Err((409, "Setup busy."));
                }
                match r.field("action").as_deref() {
                    Some("disable") if self.prefs.token.is_some() => {
                        self.prefs.disable().map_err(|_| storage)?;
                        self.last = Instant::now();
                        text("Cloud sync off.")
                    }
                    Some("pair") if !PROJECT.is_empty() && self.prefs.config.is_some() => {
                        self.pair = true;
                        self.stage = Stage::Saved;
                        self.last = Instant::now();
                        text("Pairing with saved Wi-Fi.")
                    }
                    _ => Err((400, "Save Wi-Fi and location first.")),
                }
            }
            ("GET", "/theme") => text(if self.prefs.dark { "dark" } else { "light" }),
            ("GET", "/battery") => self.battery(),
            ("POST", "/battery") => {
                let full = match r.field("action").as_deref() {
                    Some("reset") => DEFAULT_FULL_VOLTS,
                    Some("full") => self
                        .voltage
                        .filter(|v| valid_full_reference(*v))
                        .ok_or(invalid)?,
                    _ => return Err(invalid),
                };
                self.prefs.calibrate(full).map_err(|_| storage)?;
                self.last = Instant::now();
                self.battery()
            }
            ("POST", "/theme") => {
                let dark = match r.field("theme").as_deref() {
                    Some("dark") => true,
                    Some("light") => false,
                    _ => return Err(invalid),
                };
                self.prefs.theme(dark).map_err(|_| storage)?;
                self.last = Instant::now();
                text("Theme saved. Exit setup to see the dashboard.")
            }
            ("POST", "/wifi") => {
                let wifi = Credentials::new(
                    &r.field("ssid").ok_or(invalid)?,
                    &r.field("password").ok_or(invalid)?,
                )
                .ok_or(invalid)?;
                self.stage = Stage::Testing(wifi);
                self.last = Instant::now();
                Ok((202, "text/plain", "Testing Wi-Fi".into()))
            }
            ("POST", "/towns" | "/save") => {
                if !matches!(self.stage, Stage::Town(_)) || !wifi.is_up().unwrap_or(false) {
                    return Err((409, "Connect to home Wi-Fi first."));
                }
                if r.path == "/towns" {
                    let url = r.search_url().ok_or(invalid)?;
                    self.last = Instant::now();
                    let unavailable = (502, "Town search unavailable.");
                    let data = network::get(&url).map_err(|_| unavailable)?;
                    let body = meteo_core::setup::towns(&data).ok_or(unavailable)?;
                    return json(body);
                }
                let candidate = self.stage.candidate(&r).ok_or(invalid)?;
                self.prefs.save(candidate).map_err(|_| storage)?;
                self.pair = !PROJECT.is_empty() && r.field("pair").as_deref() == Some("1");
                self.stage = Stage::Saved;
                self.last = Instant::now();
                text("Settings saved.")
            }
            ("POST", "/cancel") => {
                self.stage = Stage::Cancelled;
                self.last = Instant::now();
                text("Setup cancelled.")
            }
            _ => Err((404, "Unavailable.")),
        }
    }
}
