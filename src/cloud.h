#pragma once
#include "outdoor_weather.h"

struct Reading {
    float temperature = NAN;
    float humidity = NAN;
    float pressure = NAN;
    float dewPoint = NAN;
    float pressureChange = NAN;
    float batteryVoltage = NAN;
    float batteryPercent = NAN;
};

bool cloudAvailable();
bool cloudEnabled();
bool disableCloud();
void showPairing(const char* code, const char* message);
void pairCloud();
void syncCloud(const Reading& reading, const OutdoorWeather& weather, unsigned interval);
