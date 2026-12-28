#include "cloud.h"
#include <Arduino.h>
#include <ArduinoJson.h>
#include <NetworkClientSecure.h>
#include <HTTPClient.h>
#include <Preferences.h>
#include <WiFi.h>
#include <time.h>

#ifndef METEO_URL
#define METEO_URL ""
#endif

namespace {
constexpr char endpoint[] = METEO_URL "/functions/v1/upload-measurements";
constexpr char storage[] = "mini-meteo";
constexpr char key[] = "cloud-token";
struct Sample {
    time_t at;
    Reading reading;
    OutdoorWeather weather;
};
constexpr unsigned capacity = 12;
// No flash writes for measurements. A cold boot clears the queue.
RTC_DATA_ATTR Sample queue[capacity];
RTC_DATA_ATTR unsigned count = 0;

String savedToken()
{
    Preferences prefs;
    if (!prefs.begin(storage, true) || !prefs.isKey(key)) return "";
    const String saved = prefs.getString(key, "");
    // Never forward an old credential to a new project after reflashing.
    if (!saved.startsWith(METEO_URL "|")) return "";
    return saved.substring(sizeof(METEO_URL));
}

bool post(const String& body, const String& token, JsonDocument& result)
{
    NetworkClientSecure client;
    client.useBuiltinCACertBundle();
    client.setHandshakeTimeout(5);
    HTTPClient http;
    http.setConnectTimeout(5000);
    http.setTimeout(10000);
    http.useHTTP10(true);
    if (!http.begin(client, endpoint)) return false;
    http.addHeader("Content-Type", "application/json");
    if (token.length()) http.addHeader("Authorization", "Bearer " + token);
    return http.POST(body) == 200 && !deserializeJson(result, http.getStream());
}

void appendSample(JsonObject row, const Sample& sample, unsigned interval)
{
    const Reading& r = sample.reading;
    const OutdoorWeather& w = sample.weather;
    const Forecast& f = w.forecast;
    char stamp[24];
    struct tm utc;
    gmtime_r(&sample.at, &utc);
    strftime(stamp, sizeof(stamp), "%Y-%m-%dT%H:%M:%SZ", &utc);
    row["measured_at"] = String(stamp);
    row["dark_mode"] = w.dark;
    row["interval_minutes"] = interval;
    row["location_label"] = w.location;
    row["temperature_c"] = r.temperature;
    row["humidity_pct"] = r.humidity;
    row["pressure_hpa"] = r.pressure;
    row["dew_point_c"] = r.dewPoint;
    row["pressure_change_hpa"] = r.pressureChange;
    row["battery_v"] = r.batteryVoltage;
    row["battery_pct"] = r.batteryPercent;
    if (isfinite(f.temperature)) {
        row["outdoor_c"] = f.temperature;
        row["low_c"] = f.minimum;
        row["high_c"] = f.maximum;
        if (f.weatherCode >= 0) row["weather_code"] = f.weatherCode;
        if (f.isDay >= 0) row["is_day"] = f.isDay != 0;
        row["precipitation_pct"] = f.precipitationProbability;
        row["precipitation_mm"] = f.precipitationMm;
        row["forecast_age_minutes"] = w.ageMinutes;
    }
}
} // namespace

bool cloudAvailable() { return sizeof(METEO_URL) > 1; }
bool cloudEnabled() { return cloudAvailable() && savedToken().length() == 64; }

bool disableCloud()
{
    Preferences prefs;
    count = 0;
    return prefs.begin(storage, false) && (!prefs.isKey(key) || prefs.remove(key));
}

void pairCloud()
{
    StaticJsonDocument<512> start;
    if (!post("{\"pair\":true}", "", start) ||
        strlen(start["code"] | "") != 10 || strlen(start["token"] | "") != 64) {
        showPairing(nullptr, "Pairing unavailable. Retry.");
        delay(4000);
        return;
    }
    const String token = start["token"].as<String>();
    const uint32_t began = millis();
    showPairing(start["code"], "Pair your station");
    while (millis() - began < 300000 && WiFi.status() == WL_CONNECTED) {
        delay(6000);
        StaticJsonDocument<128> reply;
        if (post("{\"check\":true}", token, reply) && reply["registered"] == true) {
            Preferences prefs;
            const String credential = String(METEO_URL "|") + token;
            bool ok = prefs.begin(storage, false) && prefs.putString(key, credential) == credential.length();
            count = 0;
            showPairing(nullptr, ok ? "Paired. Cloud sync enabled." : "Save failed. Pair again.");
            delay(3000);
            return;
        }
    }
    showPairing(nullptr, "Pairing timed out. Retry.");
    delay(4000);
}

void syncCloud(const Reading& reading, const OutdoorWeather& weather, unsigned interval)
{
    const bool online = WiFi.status() == WL_CONNECTED;
    const time_t now = time(nullptr);
    if (cloudEnabled() && now >= 1704067200) {
        if (count >= capacity) {
            memmove(queue, queue + 1, sizeof(Sample) * (capacity - 1));
            count = capacity - 1;
        }
        queue[count++] = {now, reading, weather};
        if (online) {
            DynamicJsonDocument batch(1200 * count + 128);
            auto rows = batch.createNestedArray("readings");
            for (unsigned i = 0; i < count; ++i) appendSample(rows.createNestedObject(), queue[i], interval);
            String body;
            StaticJsonDocument<128> reply;
            if (!batch.overflowed() && serializeJson(batch, body) == measureJson(batch) &&
                post(body, savedToken(), reply) && reply["received"].as<unsigned>() == count) {
                count = 0;
            } else {
                Serial.println("Cloud upload deferred.");
            }
        }
    }
    if (WiFi.getMode() != WIFI_OFF) WiFi.mode(WIFI_OFF);
}
