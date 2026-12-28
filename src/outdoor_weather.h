#pragma once

#include "battery.h"

#include <math.h>
#include <stdint.h>

constexpr unsigned LOCATION_LABEL_LENGTH = 12;

struct Forecast {
    float temperature = NAN;
    float minimum = NAN;
    float maximum = NAN;
    int weatherCode = -1;
    int isDay = -1;
    float precipitationProbability = NAN;
    float precipitationMm = NAN;
};

struct OutdoorWeather {
    char location[LOCATION_LABEL_LENGTH + 1] = {};
    bool dark = false;
    Forecast forecast;
    uint32_t ageMinutes = 0;
};

using ShowSetupScreen = bool (*)(const char* network, const char* password, const char* address);

OutdoorWeather updateOutdoorWeather(bool timerWake, uint32_t updateIntervalMinutes,
                                    bool setupRequested, ShowSetupScreen showSetupScreen,
                                    BatterySample& battery);
