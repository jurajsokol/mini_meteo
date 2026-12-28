#pragma once

#include <math.h>
#include <stddef.h>

constexpr float DEFAULT_FULL_VOLTAGE = 4.171F;

inline bool validFullReference(float voltage)
{
    // Bounds on the board reading accepted for manual display calibration.
    return isfinite(voltage) && voltage >= 3.90F && voltage <= 4.25F;
}

struct BatterySample {
    float voltage;
    float fullVoltage = DEFAULT_FULL_VOLTAGE;
};

inline float estimateBatteryPercent(float voltage, float fullVoltage = DEFAULT_FULL_VOLTAGE)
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
        {4.042F, 85.0F}, {4.087F, 90.5F}, {DEFAULT_FULL_VOLTAGE, 100.0F},
    };
    // A single full-charge observation cannot calibrate the discharge floor.
    // Re-map only the part above 25%, keeping the low-battery threshold intact.
    constexpr float anchor = curve[3].volts;
    if (validFullReference(fullVoltage) && fullVoltage != DEFAULT_FULL_VOLTAGE && voltage > anchor) {
        if (voltage >= fullVoltage) return 100.0F;
        voltage = anchor + (voltage - anchor) * (DEFAULT_FULL_VOLTAGE - anchor) / (fullVoltage - anchor);
    }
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
