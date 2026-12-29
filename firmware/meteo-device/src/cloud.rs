use crate::{
    network::{self, Screen},
    preferences::Preferences,
    Result,
};
use esp_idf_svc::wifi::EspWifi;
use meteo_core::{
    cloud::{self, Queue, Token},
    display::Dashboard,
};
use std::{
    sync::atomic::{AtomicU32, Ordering::Relaxed},
    thread::sleep,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

pub const PROJECT: &str = include_str!(concat!(env!("OUT_DIR"), "/project.txt"));

#[link_section = ".rtc.data"]
static BATCH: [AtomicU32; cloud::WORDS] = [const { AtomicU32::new(0) }; cloud::WORDS];

fn post(token: Option<&Token>, body: &[u8]) -> Option<Vec<u8>> {
    if PROJECT.is_empty() {
        return None;
    }
    let endpoint = format!("{PROJECT}/functions/v1/upload-measurements");
    let auth = token.map(Token::authorization);
    network::post(&endpoint, auth.as_deref(), body).ok()
}

pub fn pair(
    wifi: Option<&EspWifi<'_>>,
    prefs: &mut Preferences,
    show: &mut impl FnMut(Screen<'_>) -> Result<()>,
) {
    let result = match wifi {
        Some(wifi) => register(wifi, prefs, show),
        None => "Check Wi-Fi and retry.",
    };
    let _ = show(Screen::Pair(None, result));
    sleep(Duration::from_secs(4));
}

fn register(
    wifi: &EspWifi<'_>,
    prefs: &mut Preferences,
    show: &mut impl FnMut(Screen<'_>) -> Result<()>,
) -> &'static str {
    let Some((code, token)) = post(None, br#"{"pair":true}"#).and_then(|b| cloud::pairing(&b))
    else {
        return "Pairing unavailable. Retry.";
    };
    let start = Instant::now();
    if show(Screen::Pair(Some(&code), "Pair your station")).is_err() {
        return "Display error. Retry.";
    }
    let timeout = Duration::from_secs(300);
    let poll = Duration::from_secs(6);
    while start.elapsed() + poll < timeout && wifi.is_up().unwrap_or(false) {
        sleep(poll);
        if post(Some(&token), br#"{"check":true}"#).is_some_and(|b| cloud::registered(&b))
            && start.elapsed() < timeout
        {
            return if prefs.pair(token).is_ok() {
                "Paired. Cloud sync enabled."
            } else {
                "Save failed. Pair again."
            };
        }
    }
    "Pairing timed out. Retry."
}

pub fn sync(timer: bool, token: Option<&Token>, online: bool, data: &Dashboard<'_>) {
    let mut words = std::array::from_fn(|i| BATCH[i].load(Relaxed));
    let mut queue = Queue::restore(timer, &words);
    let at = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |t| t.as_secs());
    let mut acknowledged = false;
    queue.sync(token, at, data, online, |token, body| {
        let reply = post(Some(token), body);
        acknowledged = reply.is_some();
        reply
    });
    queue.store(&mut words);
    for (slot, value) in BATCH.iter().zip(words) {
        slot.store(value, Relaxed);
    }
    if token.is_some() {
        if acknowledged && queue.pending() == 0 {
            println!("cloud batch acknowledged");
        } else {
            println!("cloud pending={}", queue.pending());
        }
    }
}
