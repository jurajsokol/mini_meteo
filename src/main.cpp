#include <Arduino.h>
#include <Wire.h>
#include <Adafruit_BME280.h>
#include <driver/gpio.h>
#include <esp_attr.h>
#include <esp_sleep.h>

#include "epdbus.hpp"
#include "gfx.hpp"
#include "laskakit_GDEM0154F51H.hpp"

using namespace LaskaKit::Epaper;

constexpr gpio_num_t PIN_PERIPHERAL_POWER = GPIO_NUM_47;
constexpr uint8_t PIN_I2C_SDA = 42;
constexpr uint8_t PIN_I2C_SCL = 2;
constexpr uint8_t PIN_BATTERY_ADC = 9;
constexpr float BATTERY_DIVIDER_RATIO = (1.0F + 1.3F) / 1.3F;
constexpr EPDBusSettings DISPLAY_PINS = {12, 11, 10, 48, 38, 45}; // SCK, MOSI, CS, DC, BUSY, RST
constexpr uint32_t UPDATE_INTERVAL_MINUTES = 15;
constexpr uint32_t UPDATE_INTERVAL_MS = UPDATE_INTERVAL_MINUTES * 60 * 1000;
constexpr uint8_t BLACK = 0, WHITE = 1, RED = 2;
constexpr int16_t LEFT = 12, RIGHT = 188, CHAR_WIDTH = 6;
constexpr char DEGREE = static_cast<char>(0xF8); // CP437

struct Reading {
    float temperature = NAN;
    float humidity = NAN;
    float pressure = NAN;
    float dewPoint = NAN;
    float pressureChange = NAN;
    float battery = NAN;
};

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
    constexpr unsigned sampleCount = 8;
    uint32_t sumMilliVolts = 0;
    for (unsigned i = 0; i < sampleCount; ++i) {
        sumMilliVolts += analogReadMilliVolts(PIN_BATTERY_ADC);
    }
    return sumMilliVolts * BATTERY_DIVIDER_RATIO / (1000.0F * sampleCount);
}

float estimateBatteryPercent(float voltage)
{
    if (!isfinite(voltage) || voltage < 2.5F || voltage > 4.35F) {
        return NAN;
    }

    // Analog Devices DS2786 default open-circuit voltage curve, Figure 15.
    struct Point {
        float volts;
        float percent;
    };
    constexpr Point curve[] = {
        {3.186F, 0.0F},  {3.619F, 5.0F},  {3.673F, 10.0F},
        {3.752F, 25.0F}, {3.831F, 52.5F}, {4.005F, 80.0F},
        {4.042F, 85.0F}, {4.087F, 90.5F}, {4.171F, 100.0F},
    };
    if (voltage <= curve[0].volts) {
        return curve[0].percent;
    }
    for (size_t i = 1; i < sizeof(curve) / sizeof(curve[0]); ++i) {
        const Point& upper = curve[i];
        if (voltage <= upper.volts) {
            const Point& lower = curve[i - 1];
            const float fraction = (voltage - lower.volts) / (upper.volts - lower.volts);
            return lower.percent + fraction * (upper.percent - lower.percent);
        }
    }
    return 100.0F;
}

void printAt(int16_t x, int16_t y, uint8_t size, const String& text)
{
    gfx.setCursor(x, y);
    gfx.setTextSize(size);
    gfx.print(text);
}

void printRight(int16_t y, uint8_t size, const String& text)
{
    printAt(RIGHT - static_cast<int16_t>(text.length()) * CHAR_WIDTH * size, y, size, text);
}

String valueText(float value, unsigned int decimals = 0)
{
    return isfinite(value) ? String(value, decimals) : String("--");
}

void drawBattery(float battery)
{
    constexpr int16_t x = RIGHT - 19, y = 10;
    constexpr int16_t textGap = 4;
    gfx.drawRect(x, y, 16, 9, BLACK);
    gfx.drawFastVLine(x + 17, y + 3, 3, BLACK);
    const bool hasReading = isfinite(battery);
    if (hasReading) {
        const int16_t fill = lroundf(battery * 12 / 100);
        if (fill > 0) {
            gfx.fillRect(x + 2, y + 2, fill, 5, BLACK);
        }
    }
    const String label = hasReading ? String("~") + valueText(battery) + "%" : String("--");
    const int16_t labelX = x - textGap - static_cast<int16_t>(label.length()) * CHAR_WIDTH;
    printAt(labelX, y + 1, 1, label);
}

void drawPressureTrend(float change)
{
    printRight(142, 1, "TREND TLAKU");
    if (!isfinite(change)) {
        printRight(156, 2, "--");
        return;
    }

    String value = valueText(change, 1);
    if (change > 0) {
        value = String("+") + value;
    }
    constexpr int16_t unitX = RIGHT - 3 * CHAR_WIDTH;
    printAt(unitX - 3 - static_cast<int16_t>(value.length()) * CHAR_WIDTH * 2, 156, 2, value);
    printAt(unitX, 162, 1, "hPa");

    if (change != 0) {
        constexpr int16_t x = RIGHT - 11 * CHAR_WIDTH - 15, y = 146;
        const int16_t direction = change > 0 ? -1 : 1;
        const int16_t tipY = y + 3 * direction;
        gfx.drawLine(x, y - 3 * direction, x + 8, tipY, RED);
        gfx.drawLine(x + 5, tipY, x + 8, tipY, RED);
        gfx.drawLine(x + 8, tipY, x + 8, tipY - 3 * direction, RED);
    }
}

bool refreshDashboard(const Reading& reading)
{
    gfx.fillScreen(WHITE);
    gfx.setTextColor(BLACK);
    printAt(LEFT, 12, 1, "TEPLOTA");
    drawBattery(reading.battery);

    const String temperature = valueText(reading.temperature, 1);
    const uint8_t temperatureSize = temperature.length() <= 4 ? 6 : 5;
    printAt(LEFT, 35, temperatureSize, temperature);
    if (isfinite(reading.temperature)) {
        gfx.setCursor(gfx.getCursorX() + 2, 35);
        gfx.setTextSize(3);
        gfx.print(DEGREE);
    }

    printAt(LEFT, 83, 1, "VLHKOST");
    printRight(83, 1, "TLAK");
    const String humidity = valueText(reading.humidity);
    printAt(LEFT, 97, humidity.length() <= 2 ? 4 : 3, humidity);
    if (isfinite(reading.humidity)) {
        printAt(gfx.getCursorX() + 3, 105, 2, "%");
    }
    printRight(97, 4, valueText(reading.pressure));
    printRight(127, 1, "hPa");

    printAt(LEFT, 142, 1, "ROSNY BOD");
    const String dewPoint = valueText(reading.dewPoint, 1);
    printAt(LEFT, 156, 2, dewPoint);
    if (isfinite(reading.dewPoint)) {
        const bool compactUnit = dewPoint.length() > 4;
        gfx.setCursor(gfx.getCursorX() + 2, compactUnit ? 162 : 156);
        gfx.setTextSize(compactUnit ? 1 : 2);
        gfx.print(DEGREE);
        gfx.print('C');
    }
    drawPressureTrend(reading.pressureChange);

    gfx.setTextColor(RED);
    printAt(LEFT, 182, 1, isfinite(reading.temperature) ? "BME280" : "CHYBA SNIMACA");
    gfx.setTextColor(BLACK);
    printRight(182, 1, String(UPDATE_INTERVAL_MINUTES) + " min");
    return display.fullUpdate();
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
    if (esp_sleep_get_wakeup_cause() != ESP_SLEEP_WAKEUP_TIMER) {
        previousPressure = NAN;
    }
    Serial.begin(115200);
    delay(2000);

    Serial.println();
    Serial.println("LaskaKit Meteo v1.0");
    Serial.println("-------------------");

    pinMode(PIN_PERIPHERAL_POWER, OUTPUT);
    digitalWrite(PIN_PERIPHERAL_POWER, HIGH);
    gpio_hold_dis(PIN_PERIPHERAL_POWER);
    gpio_deep_sleep_hold_dis();
    delay(500);
    const float batteryVoltage = readBatteryVoltage();
    const float batteryPercent = estimateBatteryPercent(batteryVoltage);
    if (isfinite(batteryPercent)) {
        Serial.printf("Battery: %.2f V (~%.0f%%)\n", batteryVoltage, batteryPercent);
    } else {
        Serial.printf("Battery: %.2f V (outside the single-cell range)\n", batteryVoltage);
    }
    Wire.begin(PIN_I2C_SDA, PIN_I2C_SCL);

    EPDBus::Begin(DISPLAY_PINS);
    EPDBus::UseSleep(false); // Keep USB serial connected during a panel refresh.
    const bool displayReady = display.init();
    if (!displayReady) {
        Serial.println(F("Display buffer allocation failed"));
    }
    gfx.setTextWrap(false);
    gfx.cp437(true);

    Reading reading = readWeather();
    reading.battery = batteryPercent;
    if (displayReady && !refreshDashboard(reading)) {
        Serial.println(F("Display refresh timed out waiting for BUSY"));
    }
    sleepUntilNextUpdate();
}

void loop() {}
