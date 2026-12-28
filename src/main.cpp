#include <Arduino.h>
#include <Wire.h>
#include <Adafruit_BME280.h>
#include <driver/gpio.h>
#include <esp_attr.h>
#include <esp_sleep.h>

#include "epdbus.hpp"
#include "gfx.hpp"
#include "laskakit_GDEM0154F51H.hpp"
#include "outdoor_weather.h"
#include "weather_icons.h"
#include "cloud.h"

// HTTPS handshakes run on the Arduino loop task alongside the forecast buffers.
SET_LOOP_TASK_STACK_SIZE(20 * 1024);

using namespace LaskaKit::Epaper;

constexpr gpio_num_t PIN_PERIPHERAL_POWER = GPIO_NUM_47;
constexpr uint8_t PIN_I2C_SDA = 42;
constexpr uint8_t PIN_I2C_SCL = 2;
constexpr uint8_t PIN_BATTERY_ADC = 9;
constexpr uint8_t PIN_FLASH_BUTTON = 0;
constexpr float BATTERY_DIVIDER_RATIO = (1.0F + 1.3F) / 1.3F;
constexpr EPDBusSettings DISPLAY_PINS = {12, 11, 10, 48, 38, 45}; // SCK, MOSI, CS, DC, BUSY, RST
constexpr uint32_t UPDATE_INTERVAL_MINUTES = 15;
constexpr uint32_t UPDATE_INTERVAL_MS = UPDATE_INTERVAL_MINUTES * 60 * 1000;
constexpr uint8_t BLACK = 0, WHITE = 1, RED = 2, YELLOW = 3;
constexpr int16_t LEFT = 8, RIGHT = 192, READINGS_X = 114, CHAR_WIDTH = 6;
constexpr char CELSIUS[] = "\xF8" "C"; // CP437

Adafruit_BME280 bme;
GDEM0154F51H display(DISPLAY_PINS);
GFX<GDEM0154F51H> gfx(&display);
RTC_DATA_ATTR float previousPressure = NAN;

bool initializeSensor()
{
    if (bme.begin(0x76, &Wire)) {
        Serial.println("BME280 found at 0x76");
        return true;
    }

    if (bme.begin(0x77, &Wire)) {
        Serial.println("BME280 found at 0x77");
        return true;
    }

    Serial.println("ERROR: BME280 not found!");
    return false;
}

float estimateDewPoint(float temperature, float humidity)
{
    // WMO Magnus approximation over water.
    if (humidity <= 0 || humidity > 100 || temperature < -45 || temperature > 60) {
        return NAN;
    }
    constexpr float a = 17.62F, b = 243.12F;
    const float gamma = logf(humidity / 100.0F) + a * temperature / (b + temperature);
    const float dewPoint = b * gamma / (a - gamma);
    return dewPoint >= -45 ? dewPoint : NAN;
}

float readBatteryVoltage()
{
    // Prime the ADC, then discard the two extremes before averaging.
    analogReadMilliVolts(PIN_BATTERY_ADC);
    constexpr unsigned sampleCount = 18;
    uint32_t lowest = UINT32_MAX, highest = 0;
    uint32_t sumMilliVolts = 0;
    for (unsigned i = 0; i < sampleCount; ++i) {
        delay(1);
        const uint32_t mv = analogReadMilliVolts(PIN_BATTERY_ADC);
        if (mv < lowest) lowest = mv;
        if (mv > highest) highest = mv;
        sumMilliVolts += mv;
    }
    return (sumMilliVolts - lowest - highest) * BATTERY_DIVIDER_RATIO / (1000.0F * (sampleCount - 2));
}

uint8_t ink = BLACK;
uint8_t paper = WHITE;

void printAt(int16_t x, int16_t y, uint8_t size, const String& text, uint8_t color = ink)
{
    gfx.setCursor(x, y);
    gfx.setTextSize(size);
    gfx.setTextColor(color);
    gfx.print(text);
}

String valueText(float value, unsigned int decimals = 0)
{
    return isfinite(value) ? String(value, decimals) : String("--");
}

void drawLabel(int x, int y, const char* label)
{
    gfx.fillRect(x, y - 1, 3, 9, YELLOW);
    printAt(x + 7, y, 1, label);
}

void drawStatusRow(const Reading& reading, const char* location)
{
    gfx.drawFastHLine(10, 7, 4, RED);
    gfx.fillRect(9, 8, 6, 5, RED);
    gfx.drawFastHLine(10, 13, 4, RED);
    gfx.fillRect(11, 14, 2, 2, RED);
    gfx.fillRect(11, 9, 2, 2, paper);
    printAt(19, 9, 1, location[0] ? location : "--");

    const float battery = reading.batteryPercent;
    const bool valid = isfinite(battery);
    const uint8_t color = valid && battery < 20 ? RED : ink;
    const String label = valid ? String("~") + valueText(battery) + "%" : String("--");
    const String volts = isfinite(reading.batteryVoltage) ? valueText(reading.batteryVoltage, 2) + "V"
                                                        : String("--V");
    const int percentX = 168 - int(label.length()) * CHAR_WIDTH;
    const int voltageWidth = int(volts.length()) * CHAR_WIDTH;
    const String interval = String(UPDATE_INTERVAL_MINUTES) + "m";
    const int intervalWidth = 13 + int(interval.length()) * CHAR_WIDTH;
    const int townEnd = 19 + int(location[0] ? strlen(location) : 2) * CHAR_WIDTH;
    // Keep the entire town name by stacking battery readings when space is tight.
    const int inlineX = percentX - 5 - voltageWidth;
    const bool stack = inlineX - townEnd < intervalWidth + 8;
    const int voltsX = stack ? 168 - voltageWidth : inlineX;
    const int refreshX = (townEnd + voltsX - intervalWidth) / 2;
    gfx.drawCircle(refreshX + 4, 12, 4, ink);
    gfx.fillRect(refreshX + 6, 9, 4, 4, paper);
    gfx.drawFastHLine(refreshX + 5, 10, 4, ink);
    gfx.drawFastVLine(refreshX + 8, 7, 4, ink);
    printAt(refreshX + 13, 9, 1, interval);
    printAt(voltsX, stack ? 3 : 9, 1, volts);
    printAt(percentX, stack ? 14 : 9, 1, label, color);
    gfx.drawRect(172, 8, 17, 9, color);
    gfx.fillRect(190, 11, 2, 3, color);
    if (valid && battery > 0) {
        const int width = lroundf(battery * 13 / 100);
        gfx.fillRect(174, 10, width ? width : 1, 5, battery < 20 ? RED : YELLOW);
    }
    gfx.drawFastHLine(LEFT, 23, RIGHT - LEFT, ink);
}

// Draw the accent separately because the classic GFX font lacks Slovak capitals.
void acute(int x, int y, uint8_t color)
{
    gfx.drawLine(x + 2, y - 2, x + 3, y - 3, color);
}

void drawTemperature(int y, bool indoor, float temperature)
{
    gfx.fillRoundRect(LEFT, y, indoor ? 44 : 38, 14, 2, YELLOW);
    printAt(LEFT + 4, y + 4, 1, indoor ? "VNUTRI" : "VONKU", BLACK);
    if (indoor) acute(LEFT + 16, y + 4, BLACK);
    printAt(87, y + 4, 1, CELSIUS);
    if (!isfinite(temperature) || fabsf(temperature) > 99.9f) {
        printAt(36, y + 20, 3, "--");
        if (indoor) printAt(14, y + 42, 1, "CHYBA SNIMACA", RED);
        return;
    }
    // Compact punctuation keeps even -18.5 at the same scale as 5.2.
    const String value = valueText(fabsf(temperature), 1);
    const int whole = value.indexOf('.');
    const int signWidth = temperature <= -0.05f ? 16 : 0;
    const int width = signWidth + whole * 24 + 28;
    const int x = 54 - width / 2;
    const int top = y + 19;
    if (signWidth) gfx.fillRect(x, top + 12, 12, 4, ink);
    const int dot = x + signWidth + whole * 24;
    printAt(x + signWidth, top, 4, value.substring(0, whole));
    gfx.fillRect(dot, top + 24, 4, 4, ink);
    printAt(dot + 8, top, 4, value.substring(whole + 1));
}

void drawCondition(int code, int day, bool dark)
{
    using WeatherIcons::Icon;
    Icon icon;
    switch (code) {
        case 0: case 1: icon = day == 0 ? Icon::ClearNight : Icon::Sunny; break;
        case 2: icon = day == 0 ? Icon::CloudyNight : Icon::PartlyCloudy; break;
        case 3: icon = Icon::Overcast; break;
        case 45: case 48: icon = Icon::Fog; break;
        case 51: case 53: case 55: icon = Icon::Drizzle; break;
        case 56: case 57: case 66: case 67: icon = Icon::FreezingRain; break;
        case 61: case 63: icon = Icon::Rain; break;
        case 65: case 82: icon = Icon::HeavyRain; break;
        case 68: case 69: case 83: case 84: icon = Icon::Sleet; break;
        case 71: case 73: case 75: case 77: case 85: case 86: icon = Icon::Snow; break;
        case 80: case 81: icon = day == 1 ? Icon::Showers : Icon::Rain; break;
        case 95: case 97: icon = Icon::Thunderstorm; break;
        case 96: case 99: icon = Icon::Hail; break;
        default: printAt(17, 147, 2, "?"); return;
    }
    WeatherIcons::draw(gfx, LEFT, 140, icon, dark);
}

void drawExtreme(int x, float value, bool high)
{
    const uint8_t color = high ? RED : ink;
    const int tip = high ? 171 : 178;
    gfx.drawFastVLine(x + 3, 171, 8, color);
    gfx.drawLine(x, tip + (high ? 3 : -3), x + 3, tip, color);
    gfx.drawLine(x + 6, tip + (high ? 3 : -3), x + 3, tip, color);
    printAt(x + 9, 171, 1, valueText(value, 1) + "\xF8", color);
}

void drawOutdoorWeather(const OutdoorWeather& weather)
{
    const Forecast& f = weather.forecast;
    drawTemperature(85, false, f.temperature);
    if (!isfinite(f.temperature)) {
        printAt(LEFT, 150, 1, weather.location[0] ? "BEZ DAT" : "NASTAV WI-FI");
        return;
    }
    drawCondition(f.weatherCode, f.isDay, weather.dark);
    printAt(40, 144, 1, "ZRAZKY");
    const String probability = valueText(f.precipitationProbability) + "%";
    printAt(102 - int(probability.length()) * CHAR_WIDTH, 144, 1, probability);
    acute(52, 144, ink);
    printAt(40, 156, 1, valueText(f.precipitationMm, 1) + " mm");
    drawExtreme(LEFT, f.minimum, false);
    drawExtreme(56, f.maximum, true);
    const uint32_t age = weather.ageMinutes;
    const String ageText = age < 60 ? String(age) + " min" :
                           age >= 5940 ? String("99h+") : String(age / 60) + "h " + String(age % 60) + "m";
    printAt(LEFT, 187, 1, "pred " + ageText, age >= 60 ? RED : ink);
    printAt(READINGS_X, 187, 1, "Open-Meteo");
}

void drawReadingValue(int x, int y, const String& value, const String& unit)
{
    const int width = value.length() * CHAR_WIDTH;
    const int size = x + width * 2 + 2 + int(unit.length()) * CHAR_WIDTH <= RIGHT ? 2 : 1;
    printAt(x, y, size, value);
    if (value != "--") printAt(x + width * size + 2, y + (size == 2 ? 6 : 0), 1, unit);
}

void drawPressureTrend(float change)
{
    drawLabel(READINGS_X, 151, "TREND");
    int x = READINGS_X;
    if (isfinite(change) && change != 0) {
        const int tip = change > 0 ? 167 : 174;
        gfx.drawLine(x, change > 0 ? 174 : 167, x + 7, tip, RED);
        gfx.drawLine(x, change > 0 ? 173 : 168, x + 7, tip + (change > 0 ? -1 : 1), RED);
        gfx.drawFastHLine(x + 3, tip, 5, RED);
        gfx.drawFastVLine(x + 7, change > 0 ? tip : tip - 4, 5, RED);
        x += 12;
    }
    drawReadingValue(x, 164, valueText(fabsf(change), 1), "hPa");
}

bool refreshDashboard(const Reading& reading, const OutdoorWeather& outdoor)
{
    ink = outdoor.dark ? WHITE : BLACK;
    paper = outdoor.dark ? BLACK : WHITE;
    gfx.fillScreen(paper);
    drawStatusRow(reading, outdoor.location);
    gfx.drawFastVLine(106, 29, 151, ink);
    gfx.drawFastHLine(LEFT, 81, 92, ink);
    drawTemperature(29, true, reading.temperature);
    drawOutdoorWeather(outdoor);

    drawLabel(READINGS_X, 32, "VLHKOST");
    const int t = READINGS_X + 7 + 6 * CHAR_WIDTH;
    gfx.drawLine(t, 29, t + 2, 31, ink);
    gfx.drawLine(t + 2, 31, t + 4, 29, ink);
    drawReadingValue(READINGS_X, 45, valueText(reading.humidity), "%");
    drawLabel(READINGS_X, 72, "ROSNY BOD");
    acute(READINGS_X + 7 + 4 * CHAR_WIDTH, 72, ink);
    drawReadingValue(READINGS_X, 85, valueText(reading.dewPoint, 1), CELSIUS);
    drawLabel(READINGS_X, 112, "TLAK");
    drawReadingValue(READINGS_X, 125, valueText(reading.pressure), "hPa");
    drawPressureTrend(reading.pressureChange);
    return display.fullUpdate();
}

bool showPhoneSetup(const char* network, const char* password, const char* address)
{
    gfx.fillScreen(WHITE);
    printAt(LEFT, 9, 2, "Mini Meteo");
    gfx.drawFastHLine(LEFT, 32, RIGHT - LEFT, BLACK);
    drawLabel(LEFT, 46, "1. Join this Wi-Fi");
    printAt(LEFT, 60, 2, network);
    printAt(LEFT, 86, 1, "Wi-Fi password");
    printAt(LEFT, 98, 2, password);
    drawLabel(LEFT, 129, "2. Open in your browser");
    printAt(LEFT, 143, 1, String("http://") + address);
    printAt(LEFT, 173, 1, "Stay connected if your phone");
    printAt(LEFT, 185, 1, "says there is no internet.");
    return display.fullUpdate();
}

void showPairing(const char* code, const char* message)
{
    gfx.fillScreen(WHITE);
    printAt(LEFT, 12, 2, "Mini Meteo", BLACK);
    gfx.drawFastHLine(LEFT, 36, RIGHT - LEFT, BLACK);
    printAt(LEFT, 56, 1, message, BLACK);
    if (code) {
        printAt(LEFT, 88, 3, code, BLACK);
        printAt(LEFT, 140, 1, "Enter in the Mini Meteo app", BLACK);
        printAt(LEFT, 160, 1, "Code expires in 5 minutes", BLACK);
    }
    display.fullUpdate();
}

bool flashPressedAfterReset()
{
    // GPIO0 selects the bootloader at reset and becomes a normal input afterward.
    pinMode(PIN_FLASH_BUTTON, INPUT_PULLUP);
    const uint32_t start = millis();
    while (millis() - start < 3000) {
        if (digitalRead(PIN_FLASH_BUTTON) == LOW) {
            delay(30);
            if (digitalRead(PIN_FLASH_BUTTON) == LOW) {
                return true;
            }
        }
        delay(10);
    }
    return false;
}

Reading readWeather()
{
    Reading reading;
    bool sensorReady = initializeSensor();
    if (sensorReady) {
        reading = {bme.readTemperature(), bme.readHumidity(), bme.readPressure() / 100.0F};
        sensorReady = isfinite(reading.temperature) && isfinite(reading.humidity) && isfinite(reading.pressure);
    }
    if (sensorReady) {
        reading.dewPoint = estimateDewPoint(reading.temperature, reading.humidity);
        if (isfinite(previousPressure)) {
            const float change = reading.pressure - previousPressure;
            reading.pressureChange = fabsf(change) < 0.05F ? 0.0F : change;
        }
        Serial.printf("Temperature: %.2f C\n", reading.temperature);
        Serial.printf("Humidity:    %.2f %%\n", reading.humidity);
        Serial.printf("Pressure:    %.2f hPa\n", reading.pressure);
        Serial.println("-------------------");
    } else {
        reading = Reading{};
        Serial.println("Sensor read failed");
    }
    previousPressure = reading.pressure;
    return reading;
}

void sleepUntilNextUpdate()
{
    Wire.end();
    EPDBus::End();
    // Release bus signals so they cannot feed power into the switched rail.
    for (const int pin : {PIN_I2C_SDA, PIN_I2C_SCL}) {
        pinMode(pin, INPUT);
    }
    for (const int pin : {DISPLAY_PINS.sck, DISPLAY_PINS.mosi, DISPLAY_PINS.cs,
                          DISPLAY_PINS.dc, DISPLAY_PINS.reset}) {
        pinMode(pin, INPUT);
    }
    digitalWrite(PIN_PERIPHERAL_POWER, LOW);
    gpio_hold_en(PIN_PERIPHERAL_POWER);
    gpio_deep_sleep_hold_en();
    Serial.flush();

    // Count the time spent sampling and refreshing towards the update interval.
    const uint32_t awakeMs = millis();
    const uint32_t sleepMs = awakeMs < UPDATE_INTERVAL_MS ? UPDATE_INTERVAL_MS - awakeMs : 1;
    esp_sleep_enable_timer_wakeup(static_cast<uint64_t>(sleepMs) * 1000);
    esp_deep_sleep_start();
}

void setup()
{
    const bool timerWake = esp_sleep_get_wakeup_cause() == ESP_SLEEP_WAKEUP_TIMER;
    if (!timerWake) {
        previousPressure = NAN;
    }
    Serial.begin(115200);
    const bool setupRequested = !timerWake && flashPressedAfterReset();
    if (timerWake) {
        delay(2000);
    }

    Serial.println();
    Serial.println("LaskaKit Meteo v1.0");
    Serial.println("-------------------");

    pinMode(PIN_PERIPHERAL_POWER, OUTPUT);
    digitalWrite(PIN_PERIPHERAL_POWER, HIGH);
    gpio_hold_dis(PIN_PERIPHERAL_POWER);
    gpio_deep_sleep_hold_dis();
    delay(500);
    BatterySample battery{readBatteryVoltage()}; // Sample before Wi-Fi and display activity.
    Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);

    EPDBus::Begin(DISPLAY_PINS);
    EPDBus::UseSleep(false); // Keep USB serial connected during a panel refresh.
    const bool displayReady = display.init();
    if (!displayReady) {
        Serial.println(F("Display buffer allocation failed"));
    }
    gfx.setTextWrap(false);
    gfx.cp437(true);

    const OutdoorWeather outdoor = updateOutdoorWeather(
        timerWake, UPDATE_INTERVAL_MINUTES, setupRequested, displayReady ? showPhoneSetup : nullptr, battery);
    Reading reading = readWeather();
    reading.batteryVoltage = battery.voltage;
    reading.batteryPercent = roundf(estimateBatteryPercent(battery.voltage, battery.fullVoltage));
    Serial.printf("Battery: %.3f V, full reference %.3f V, estimate %.0f%%\n",
                  battery.voltage, battery.fullVoltage, reading.batteryPercent);
    syncCloud(reading, outdoor, UPDATE_INTERVAL_MINUTES);
    if (displayReady && !refreshDashboard(reading, outdoor)) {
        Serial.println(F("Display refresh timed out waiting for BUSY"));
    }
    sleepUntilNextUpdate();
}

void loop() {}
