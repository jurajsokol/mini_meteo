---
name: meteo-wake-cycle
description: Implement or verify Mini Meteo Rust power management, Wi-Fi provisioning, retained weather data, NVS migration and Supabase upload recovery.
---

# Mini Meteo Wake Cycle

Trace the relevant path through firmware/meteo-device/src/main.rs and firmware/meteo-core/src/station.rs. Compare with the original firmware using `git show 4c9c5b4:src/main.cpp` and the corresponding outdoor_weather.cpp and cloud.cpp files. For a compatibility port use the following baseline. Apply deliberate changes requested by the user and test the affected transitions.

## Wake and shutdown

Sample battery before radio and panel activity. Separate cold boot, timer wake and the five-minute setup mode. Track hourly forecast refresh separately from 15-minute sampling. A failed fetch should preserve cached weather and allow indoor readings.

Keep shutdown outside fallible work. Bound network waits, turn Wi-Fi off after sync, attempt the dashboard refresh, end the buses, release signal pins, cut peripheral power and apply GPIO holds. Subtract elapsed awake time from 15 minutes with a positive minimum. Test timeout and overrun paths. Measure sleep current and energy per cycle under matched conditions before claiming savings.

## Storage and upload compatibility

- Decode mini-meteo/config-v1 using the actual C++ byte layout. Verify padding, lengths, terminators and coordinate ranges with synthetic fixtures. Preserve the old key during migration and check partition compatibility. Keep cloud tokens bound to their project URL. Preserve TLS verification and redact credentials.
- Validate retained data on timer wake and discard stale state on cold boot. Retain values only, with no heap pointers. Keep measurement buffering in RTC memory. Preserve previous pressure and forecast age.
- Check pairing and timestamp eligibility before queueing. At 12 samples evict the oldest on insertion. Clear a submitted batch only on full acknowledgement. Preserve JSON field names, units and missing versus null values.
- Test queue overflow, partial acknowledgement, malformed replies, reconnect, cold boot and invalid settings. Separate simulated recovery from physical verification of persistence, rail shutdown and wake timing.
