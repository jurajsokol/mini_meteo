// Host test: c++ -std=c++17 test/battery.cpp -o /tmp/meteo-battery && /tmp/meteo-battery
#include "../src/battery.h"
#include <cassert>

int main()
{
    assert(isnan(estimateBatteryPercent(NAN)));
    assert(isnan(estimateBatteryPercent(2.4F)));
    assert(isnan(estimateBatteryPercent(4.4F)));
    assert(!validFullReference(3.7F));
    assert(!validFullReference(4.3F));
    assert(!validFullReference(NAN));
    assert(roundf(estimateBatteryPercent(3.942F)) == 70);
    assert(roundf(estimateBatteryPercent(3.942F, 3.942F)) == 100);
    assert(roundf(estimateBatteryPercent(3.942F, 3.7F)) == 70);
    assert(roundf(estimateBatteryPercent(3.699F, 3.942F)) == 15);
    assert(roundf(estimateBatteryPercent(3.723F)) == 19);
    assert(roundf(estimateBatteryPercent(3.724F)) == 20);

    constexpr float references[] = {3.90F, 3.942F, DEFAULT_FULL_VOLTAGE, 4.25F};
    for (float full : references) {
        float previous = 0;
        for (int mv = 2500; mv <= 4350; ++mv) {
            const float voltage = mv / 1000.0F;
            const float percent = estimateBatteryPercent(voltage, full);
            assert(percent >= previous && percent <= 100);
            if (mv <= 3752) assert(percent == estimateBatteryPercent(voltage));
            if (voltage >= full) assert(percent == 100);
            previous = percent;
        }
    }
}
