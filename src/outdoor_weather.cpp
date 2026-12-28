#include "outdoor_weather.h"
#include "phone_setup_page.h"
#include "cloud.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <HTTPClient.h>
#include <NetworkClientSecure.h>
#include <Preferences.h>
#include <WebServer.h>
#include <WiFi.h>
#include <esp_attr.h>
#include <esp_random.h>
#include <time.h>

namespace {

constexpr uint32_t SETUP_TIMEOUT_MS = 5 * 60 * 1000;
constexpr uint32_t SETUP_RESULT_MS = 2500;
constexpr uint32_t WIFI_TIMEOUT_MS = 8000;
constexpr uint32_t FORECAST_INTERVAL_MINUTES = 60;
constexpr char SETTINGS_NAMESPACE[] = "mini-meteo";
constexpr char SETTINGS_KEY[] = "config-v1";

struct Settings {
    float latitude;
    float longitude;
    char ssid[33];
    char password[65];
    char location[LOCATION_LABEL_LENGTH + 1];
};

RTC_DATA_ATTR Forecast cachedForecast;
RTC_DATA_ATTR uint32_t forecastAgeMinutes = 0;
RTC_DATA_ATTR uint32_t minutesUntilRefresh = 0;

bool validCoordinate(float value, float limit)
{
    return isfinite(value) && fabsf(value) <= limit;
}

bool loadSettings(Settings& settings)
{
    Preferences preferences;
    return preferences.begin(SETTINGS_NAMESPACE, true) &&
           preferences.getBytes(SETTINGS_KEY, &settings, sizeof(settings)) == sizeof(settings) &&
           settings.ssid[0] && settings.location[0] &&
           memchr(settings.ssid, '\0', sizeof(settings.ssid)) &&
           memchr(settings.password, '\0', sizeof(settings.password)) &&
           memchr(settings.location, '\0', sizeof(settings.location)) &&
           validCoordinate(settings.latitude, 90) && validCoordinate(settings.longitude, 180);
}

bool connectWifi(const Settings& settings)
{
    WiFi.persistent(false);
    WiFi.setAutoReconnect(false);
    Serial.println("Connecting to Wi-Fi...");
    WiFi.begin(settings.ssid, settings.password);
    if (WiFi.waitForConnectResult(WIFI_TIMEOUT_MS) == WL_CONNECTED) {
        return true;
    }
    Serial.println("Could not connect to Wi-Fi.");
    return false;
}

bool ensureClockIsSet()
{
    // Certificate validation needs a real date. The RTC keeps time in deep sleep.
    constexpr time_t earliestValidTime = 1704067200; // 2024-01-01 UTC
    if (time(nullptr) >= earliestValidTime) {
        return true;
    }
    configTime(0, 0, "pool.ntp.org", "time.nist.gov");
    const uint32_t start = millis();
    while (time(nullptr) < earliestValidTime && millis() - start < 5000) {
        delay(100);
    }
    return time(nullptr) >= earliestValidTime;
}

bool openMeteoRequest(HTTPClient& http, NetworkClientSecure& client, const char* url)
{
    if (!ensureClockIsSet()) {
        Serial.println("Could not synchronize the clock for HTTPS.");
        return false;
    }

    client.useBuiltinCACertBundle();
    client.setHandshakeTimeout(5);
    http.setConnectTimeout(4000);
    http.setTimeout(4000);
    http.useHTTP10(true); // Request an unchunked stream for ArduinoJson.
    if (!http.begin(client, url)) {
        return false;
    }
    const int status = http.GET();
    if (status != HTTP_CODE_OK) {
        Serial.printf("Open-Meteo request failed (%d).\n", status);
        return false;
    }
    return true;
}

bool fetchForecast(const Settings& settings, Forecast& forecast)
{
    NetworkClientSecure client;
    HTTPClient http;
    char url[384];
    snprintf(url, sizeof(url),
             "https://api.open-meteo.com/v1/forecast?latitude=%.5f&longitude=%.5f"
             "&current=temperature_2m,weather_code,is_day"
             "&daily=temperature_2m_min,temperature_2m_max,precipitation_probability_max,precipitation_sum"
             "&timezone=auto&forecast_days=1",
             settings.latitude, settings.longitude);
    if (!openMeteoRequest(http, client, url)) {
        return false;
    }

    StaticJsonDocument<512> filter;
    filter["current"]["temperature_2m"] = true;
    filter["daily"]["temperature_2m_min"][0] = true;
    filter["daily"]["temperature_2m_max"][0] = true;
    filter["current"]["weather_code"] = true;
    filter["current"]["is_day"] = true;
    filter["daily"]["precipitation_probability_max"][0] = true;
    filter["daily"]["precipitation_sum"][0] = true;
    StaticJsonDocument<1024> response;
    const auto error = deserializeJson(response, http.getStream(), DeserializationOption::Filter(filter));
    if (error) {
        Serial.printf("Invalid Open-Meteo response: %s\n", error.c_str());
        return false;
    }
    forecast.weatherCode = response["current"]["weather_code"] | -1;
    forecast.isDay = response["current"]["is_day"] | -1;
    forecast.precipitationProbability = response["daily"]["precipitation_probability_max"][0] | NAN;
    forecast.precipitationMm = response["daily"]["precipitation_sum"][0] | NAN;
    forecast.temperature = response["current"]["temperature_2m"] | NAN;
    forecast.minimum = response["daily"]["temperature_2m_min"][0] | NAN;
    forecast.maximum = response["daily"]["temperature_2m_max"][0] | NAN;
    if (!isfinite(forecast.temperature) || !isfinite(forecast.minimum) ||
        !isfinite(forecast.maximum) || forecast.minimum > forecast.maximum) {
        Serial.println("Open-Meteo response is missing valid temperatures.");
        return false;
    }
    return true;
}

bool parseCoordinate(const String& text, float limit, float& coordinate)
{
    char* end = nullptr;
    coordinate = strtof(text.c_str(), &end);
    return end != text.c_str() && end == text.c_str() + text.length() &&
           validCoordinate(coordinate, limit);
}

bool validText(const String& text, size_t maxLength, bool asciiOnly)
{
    if (text.length() > maxLength) {
        return false;
    }
    for (unsigned i = 0; i < text.length(); ++i) {
        const auto byte = static_cast<unsigned char>(text[i]);
        if (byte < 32 || byte == 127 || (asciiOnly && byte > 126)) {
            return false;
        }
    }
    return true;
}

bool findTowns(const String& name, String& result)
{
    String url = "https://geocoding-api.open-meteo.com/v1/search?count=6&name=";
    url.reserve(url.length() + 3 * name.length());
    constexpr char hex[] = "0123456789ABCDEF";
    for (unsigned i = 0; i < name.length(); ++i) {
        const auto byte = static_cast<unsigned char>(name[i]);
        if (isalnum(byte) || byte == '-' || byte == '_' || byte == '.' || byte == '~') {
            url += static_cast<char>(byte);
        } else {
            url += '%';
            url += hex[byte >> 4];
            url += hex[byte & 15];
        }
    }

    NetworkClientSecure client;
    HTTPClient http;
    if (!openMeteoRequest(http, client, url.c_str())) {
        return false;
    }
    StaticJsonDocument<256> filter;
    JsonObject town = filter["results"].to<JsonArray>().createNestedObject();
    for (const char* field : {"name", "admin1", "country", "latitude", "longitude"}) {
        town[field] = true;
    }
    DynamicJsonDocument response(4096);
    if (deserializeJson(response, http.getStream(), DeserializationOption::Filter(filter))) {
        return false;
    }
    serializeJson(response, result);
    return !result.isEmpty();
}

bool allowSetupRequest(WebServer& server, const String& host)
{
    const String requestHost = server.hostHeader();
    const bool sameHost = requestHost == host || requestHost == host + ":80";
    // Browsers only send this custom header from another origin after a CORS preflight.
    if (!sameHost || (server.method() == HTTP_POST && server.header("X-Meteo-Setup") != "1")) {
        server.send(403, "text/plain", "Open the address shown on Mini Meteo.");
        return false;
    }
    server.sendHeader("Cache-Control", "no-store");
    return true;
}

bool runPhoneSetup(Settings& settings, ShowSetupScreen showScreen, bool& dark, BatterySample& battery)
{
    WiFi.persistent(false);
    if (!WiFi.mode(WIFI_AP)) {
        return false;
    }
    char network[16];
    snprintf(network, sizeof(network), "Mini-Meteo-%04X",
             static_cast<unsigned>(ESP.getEfuseMac() & 0xffff));
    constexpr char alphabet[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    char password[13] = {};
    uint8_t randomBytes[sizeof(password) - 1];
    esp_fill_random(randomBytes, sizeof(randomBytes));
    for (unsigned i = 0; i < sizeof(randomBytes); ++i) {
        password[i] = alphabet[randomBytes[i] & 31];
    }
    if (!WiFi.softAP(network, password, 1, false, 1)) {
        Serial.println("Could not start the setup hotspot.");
        WiFi.mode(WIFI_OFF);
        return false;
    }

    const IPAddress address = WiFi.softAPIP();
    const String host = address.toString();
    if (!showScreen(network, password, host.c_str())) {
        Serial.println("Could not show the setup screen.");
        WiFi.mode(WIFI_OFF);
        return false;
    }

    enum Stage { WIFI, TESTING, WIFI_FAILED, TOWN, SAVED, CANCELLED };
    constexpr const char* stageNames[] = {"wifi", "testing", "failed", "town", "saved", "cancelled"};
    Stage stage = WIFI;
    bool pair = false;
    bool useSavedWifi = false;
    Settings candidate{};
    uint32_t lastAction = millis();
    // Bind to the hotspot IP so the setup page is unavailable on the home network.
    WebServer server(address);
    const char* headers[] = {"X-Meteo-Setup"};
    server.collectHeaders(headers, 1);
    server.on("/", HTTP_GET, [&] {
        if (allowSetupRequest(server, host)) {
            if (stage < SAVED) {
                lastAction = millis();
            }
            server.send_P(200, "text/html; charset=utf-8", PHONE_SETUP_PAGE);
        }
    });
    server.on("/state", HTTP_GET, [&] {
        if (allowSetupRequest(server, host)) {
            server.send(200, "text/plain", stageNames[stage]);
        }
    });
    auto sendBattery = [&] {
        StaticJsonDocument<192> info;
        info["voltage"] = battery.voltage;
        info["full"] = battery.fullVoltage;
        info["canSet"] = validFullReference(battery.voltage);
        String json;
        serializeJson(info, json);
        server.send(200, "application/json", json);
    };
    server.on("/battery", HTTP_GET, [&] {
        if (allowSetupRequest(server, host)) sendBattery();
    });
    server.on("/battery", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) return;
        const String action = server.arg("action");
        if (stage >= SAVED || (action != "reset" && action != "full")) {
            server.send(400, "text/plain", "Invalid calibration request.");
            return;
        }
        const float full = action == "reset" ? DEFAULT_FULL_VOLTAGE : battery.voltage;
        if (!validFullReference(full)) {
            server.send(400, "text/plain", "Reading outside the calibration range.");
            return;
        }
        Preferences preferences;
        if (!preferences.begin(SETTINGS_NAMESPACE, false) || !preferences.putFloat("full-v", full)) {
            server.send(500, "text/plain", "Could not save battery calibration.");
            return;
        }
        battery.fullVoltage = full;
        lastAction = millis();
        sendBattery();
    });
    server.on("/theme", HTTP_GET, [&] {
        if (allowSetupRequest(server, host)) {
            server.send(200, "text/plain", dark ? "dark" : "light");
        }
    });
    server.on("/theme", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) return;
        const String theme = server.arg("theme");
        if (stage >= SAVED || (theme != "light" && theme != "dark")) {
            server.send(400, "text/plain", "Cannot apply this theme.");
            return;
        }
        Preferences preferences;
        if (!preferences.begin(SETTINGS_NAMESPACE, false) ||
            !preferences.putBool("dark", theme == "dark")) {
            server.send(500, "text/plain", "Could not save theme.");
            return;
        }
        dark = theme == "dark";
        lastAction = millis();
        server.send(200, "text/plain", "Theme saved. Exit setup to see the dashboard.");
    });
    server.on("/wifi", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) {
            return;
        }
        if (stage == TESTING || stage == SAVED || stage == CANCELLED) {
            server.send(409, "text/plain", "Setup is busy.");
            return;
        }
        const String ssid = server.arg("ssid");
        const String key = server.arg("password");
        if (ssid.isEmpty() || !validText(ssid, sizeof(candidate.ssid) - 1, false) ||
            !validText(key, sizeof(candidate.password) - 1, true)) {
            server.send(400, "text/plain", "Check the network name and password.");
            return;
        }
        candidate = Settings{};
        ssid.toCharArray(candidate.ssid, sizeof(candidate.ssid));
        key.toCharArray(candidate.password, sizeof(candidate.password));
        stage = TESTING;
        lastAction = millis();
        server.send(202, "text/plain", "Testing Wi-Fi");
    });
    server.on("/towns", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) {
            return;
        }
        if (stage != TOWN || WiFi.status() != WL_CONNECTED) {
            server.send(409, "text/plain", "Connect Mini Meteo to your home Wi-Fi first.");
            return;
        }
        String name = server.arg("name");
        name.trim();
        if (name.length() < 2 || !validText(name, 80, false)) {
            server.send(400, "text/plain", "Enter a town name of at least two characters.");
            return;
        }
        lastAction = millis();
        String results;
        if (findTowns(name, results)) {
            server.send(200, "application/json; charset=utf-8", results);
        } else {
            server.send(502, "text/plain", "Town search is unavailable. Check your internet connection and try again.");
        }
    });
    server.on("/cloud", HTTP_GET, [&] {
        if (!allowSetupRequest(server, host)) return;
        StaticJsonDocument<160> status;
        status["available"] = cloudAvailable();
        status["enabled"] = cloudEnabled();
        status["configured"] = settings.ssid[0] != 0 && settings.location[0] != 0;
        String json;
        serializeJson(status, json);
        server.send(200, "application/json", json);
    });
    server.on("/cloud", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) return;
        if (stage >= SAVED || stage == TESTING) {
            server.send(409, "text/plain", "Setup busy.");
            return;
        }
        lastAction = millis();
        if (server.arg("action") == "disable") {
            bool ok = disableCloud();
            server.send(ok ? 200 : 500, "text/plain", ok ? "Cloud sync off." : "Could not disable sync.");
        } else if (server.arg("action") == "pair" && cloudAvailable() && loadSettings(settings)) {
            pair = true;
            useSavedWifi = true;
            stage = SAVED;
            server.send(200, "text/plain", "Pairing with saved Wi-Fi.");
        } else {
            server.send(400, "text/plain", "Save Wi-Fi and location first.");
        }
    });
    server.on("/save", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) {
            return;
        }
        if (stage != TOWN || WiFi.status() != WL_CONNECTED) {
            server.send(409, "text/plain", "Connect Mini Meteo to your home Wi-Fi first.");
            return;
        }
        String label = server.arg("label");
        label.trim();
        if (label.isEmpty() || !validText(label, LOCATION_LABEL_LENGTH, true) ||
            !parseCoordinate(server.arg("latitude"), 90, candidate.latitude) ||
            !parseCoordinate(server.arg("longitude"), 180, candidate.longitude)) {
            server.send(400, "text/plain", "Pick a town and enter a display name without accents.");
            return;
        }
        label.toCharArray(candidate.location, sizeof(candidate.location));
        Preferences preferences;
        if (!preferences.begin(SETTINGS_NAMESPACE, false) ||
            preferences.putBytes(SETTINGS_KEY, &candidate, sizeof(candidate)) != sizeof(candidate)) {
            server.send(500, "text/plain", "Could not save settings. Try again.");
            return;
        }
        pair = cloudAvailable() && server.arg("pair") == "1";
        settings = candidate;
        stage = SAVED;
        lastAction = millis();
        server.send(200, "text/plain", "Settings saved.");
    });
    server.on("/cancel", HTTP_POST, [&] {
        if (!allowSetupRequest(server, host)) {
            return;
        }
        if (stage == SAVED) {
            server.send(409, "text/plain", "Settings already saved.");
            return;
        }
        stage = CANCELLED;
        lastAction = millis();
        server.send(200, "text/plain", "Setup cancelled.");
    });
    server.begin();
    while (millis() - lastAction < (stage >= SAVED ? SETUP_RESULT_MS : SETUP_TIMEOUT_MS)) {
        server.handleClient();
        if (stage == TESTING) {
            // Reply before connecting. The hotspot can move to the router's channel.
            delay(250);
            if (connectWifi(candidate)) {
                stage = TOWN;
            } else {
                WiFi.disconnect(true);
                stage = WIFI_FAILED;
            }
        }
        delay(10);
    }
    server.stop();
    WiFi.mode(stage == SAVED ? WIFI_STA : WIFI_OFF);
    if (pair) {
        if (useSavedWifi) WiFi.disconnect();
        if (((!useSavedWifi && WiFi.status() == WL_CONNECTED) || connectWifi(settings)) && ensureClockIsSet()) {
            pairCloud();
        } else {
            showPairing(nullptr, "Check Wi-Fi and retry.");
            delay(4000);
        }
    }
    return stage == SAVED;
}

} // namespace

OutdoorWeather updateOutdoorWeather(bool timerWake, uint32_t updateIntervalMinutes,
                                    bool setupRequested, ShowSetupScreen showSetupScreen,
                                    BatterySample& battery)
{
    OutdoorWeather weather;
    // Keep display preferences independent of the existing Wi-Fi configuration.
    {
        Preferences preferences;
        if (preferences.begin(SETTINGS_NAMESPACE, true)) {
            weather.dark = preferences.getBool("dark", false);
            const float full = preferences.getFloat("full-v", DEFAULT_FULL_VOLTAGE);
            if (validFullReference(full)) battery.fullVoltage = full;
        }
    }
    Settings settings{};
    bool configured = loadSettings(settings);
    bool connected = false;
    if (timerWake) {
        forecastAgeMinutes += updateIntervalMinutes;
        minutesUntilRefresh -= min(minutesUntilRefresh, updateIntervalMinutes);
    } else {
        cachedForecast = Forecast{};
        forecastAgeMinutes = 0;
        minutesUntilRefresh = 0;
        if ((setupRequested || !configured) && showSetupScreen) {
            const bool saved = runPhoneSetup(settings, showSetupScreen, weather.dark, battery);
            configured = configured || saved;
            connected = saved && WiFi.status() == WL_CONNECTED;
        }
    }

    if (!configured) {
        return weather;
    }
    if (minutesUntilRefresh == 0) {
        minutesUntilRefresh = FORECAST_INTERVAL_MINUTES;
        if (connected || connectWifi(settings)) {
            Forecast forecast;
            if (fetchForecast(settings, forecast)) {
                cachedForecast = forecast;
                forecastAgeMinutes = 0;
                Serial.println("Open-Meteo forecast updated.");
            }
        }
    } else if (cloudEnabled() && connectWifi(settings)) {
        // Between forecasts, recover the clock if startup time sync failed.
        ensureClockIsSet();
    }
    // syncCloud closes the radio after the current indoor reading.
    memcpy(weather.location, settings.location, sizeof(weather.location));
    weather.forecast = cachedForecast;
    weather.ageMinutes = forecastAgeMinutes;
    return weather;
}
