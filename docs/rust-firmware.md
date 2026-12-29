# Rust firmware guide for Mini Meteo

These are proposed conventions for a port of the ESP32-S3 firmware at `4c9c5b4`. The app and Supabase contracts stay unchanged. The recommendations below have not been tested on the board.

## Start with a small compatibility test

Use Cargo and the [ESP-IDF Rust template](https://github.com/esp-rs/esp-idf-template) with `std`. The station already needs Wi-Fi, an HTTP setup server, HTTPS, persistent settings and deep sleep. [esp-idf-svc](https://github.com/esp-rs/esp-idf-svc#community-effort) covers several of these services and re-exports the hardware wrappers. Its maintainers describe the bindings as a community effort that can lag ESP-IDF releases. [Espressif's Rust book](https://docs.espressif.com/projects/rust/book/) also covers the bare-metal alternative.

Before porting the dashboard, prove that one build can boot on the microESPink, fetch a verified HTTPS response, switch off Wi-Fi and wake from deep sleep twice. Record the working [Xtensa toolchain](https://docs.espressif.com/projects/rust/book/getting-started/toolchain.html), ESP-IDF version, partition table and SDK configuration. Commit [Cargo.lock](https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html). Test upgrades separately.

## Code style and review

- Follow the [Rust Style Guide](https://doc.rust-lang.org/style-guide/) with default rustfmt. Use `snake_case` for functions and modules, `UpperCamelCase` for types and variants, and `SCREAMING_SNAKE_CASE` for constants.
- Follow the [Rust API Guidelines](https://rust-lang.github.io/api-guidelines/checklist.html). Keep fields private when construction requires validation. Use `pub(crate)` for internal interfaces. Name conversions `as_*`, `to_*` or `into_*` according to borrowing, copying or consuming the value.
- Borrow inputs as `&str` and `&[u8]` where possible. Move owned values into long-lived state. Avoid cloning just to satisfy a borrow error. Give each peripheral one owner and pass mutable references for short operations.
- Document units, valid ranges, failure behavior and hardware timing assumptions. Put the reason for an unusual delay beside it. Avoid logging credentials or deriving an unredacted `Debug` on settings.
- Run `cargo fmt --all -- --check` and [Clippy](https://doc.rust-lang.org/clippy/usage.html) with `-D warnings` on the pinned toolchain. Enable stricter lints individually. Explain narrow exceptions where they occur.

## Keep the wake cycle explicit

Keep the Rust Cargo workspace in [firmware/](../firmware/) alongside app/. Place Rust sources in `firmware/meteo-core/src/` and `firmware/meteo-device/src/`. Reserve the repository root’s `src/` for PlatformIO C++. Keep ESP dependencies out of the host-testable package.

| Proposed package | Responsibilities |
| --- | --- |
| `meteo-core` | Battery curve, pressure change, forecast age, bounded queue, payload types, framebuffer and dashboard layout |
| `meteo-device` | Pin assignments, buses, BME280, panel commands, NVS, RTC memory, Wi-Fi, HTTP, setup portal and sleep |

Start with a synchronous coordinator. The normal cycle runs once every 15 minutes. Keep the five-minute setup mode separate. Add concurrency only when measurements show that overlapping operations saves enough awake time to justify the extra state.

1. Determine the wake cause and restore validated state. Sample battery voltage before Wi-Fi and display activity.
2. Bound network waits. Reuse the cached forecast when a refresh fails. Keep indoor sampling independent of connectivity.
3. Queue eligible samples and attempt upload. Shut down Wi-Fi even on errors.
4. Attempt one dashboard refresh. Limit the panel BUSY wait during refresh to the existing 60 seconds.
5. Release bus pins, switch off the peripheral rail, apply GPIO holds and arm the wake timer. Subtract elapsed awake time from 15 minutes with a positive minimum.

Use [Result and the question-mark operator](https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html) inside each operation. Handle failures at the point where recovery is possible. A failed upload must leave the batch queued and still allow the dashboard to refresh. Keep shutdown outside the fallible work so an early return cannot skip it. Verify the [ESP32-S3 sleep behavior](https://docs.espressif.com/projects/esp-idf/en/stable/esp32s3/api-reference/system/sleep_modes.html) against the selected SDK.

## Model the data explicitly

- Replace the NaN defaults in [cloud.h](../src/cloud.h) with validated values. Use `Result<IndoorReading, SensorError>` for acquisition and `Option<f32>` for a pressure change with no prior sample. Reject non-finite sensor values before computing derived readings. Preserve the existing JSON representation of missing values.
- Use `Duration` for intervals and timeouts. Use unit-bearing fields such as `pressure_hpa` and `battery_mv`. Introduce a newtype when it prevents a real mix-up or enforces a range.
- Prefer small error enums where callers act differently, such as a timeout versus an SPI transfer failure. Avoid `unwrap()` and `expect()` on inputs, peripherals, settings and network responses.
- Keep application logic safe. Isolate required ESP-IDF FFI in narrow wrappers. Document every unsafe block with a safety comment covering relevant ownership, lifetime and initialization assumptions. Avoid [references to mutable statics](https://doc.rust-lang.org/edition-guide/rust-2024/static-mut-references.html).

## Preserve hardware and storage behavior

**Display.** Implement [DrawTarget](https://docs.rs/embedded-graphics/latest/embedded_graphics/draw_target/trait.DrawTarget.html) on the framebuffer. Clip signed coordinates before converting to indices. Keep physical refresh explicit. Give the 10,000-byte buffer one allocation outside the small task stack and check stack headroom on hardware. Use [SpiDevice](https://docs.rs/embedded-hal/latest/embedded_hal/spi/index.html) with separate command and data writes as in [epdbus.hpp](../lib/laskakit_epaper/src/epdbus.hpp). Set D/C before each transaction. Verify reset timing, BUSY polarity and power-off commands against the [panel driver](../lib/laskakit_epaper/src/laskakit_GDEM0154F51H.hpp).

**Settings.** The [setup code](../src/outdoor_weather.cpp) stores a C++ struct as bytes under `mini-meteo/config-v1`. Verify actual size, offsets, padding and string termination with a synthetic C++ fixture. Decode fields explicitly. Keep the old key intact if introducing a versioned format. Confirm the partition layout before flashing. Preserve the URL binding on the cloud token and certificate verification.

**Retained state.** Store only bounded, validated data in RTC memory. Never retain heap pointers across deep sleep. Reset invalid state on a cold boot. Preserve the hourly forecast schedule and [12-sample queue](../src/cloud.cpp). Drop the oldest item on overflow and clear an uploaded batch only when the server acknowledges the full count.

## Verification before switching firmware

| Host tests | Board tests |
| --- | --- |
| Port [battery tests](../test/battery.cpp) including invalid values and monotonicity | Compare battery readings before radio startup |
| Pack black, white, red, yellow into one byte and expect `0x1e`. Test clipping, row boundaries and both themes | Check real colours, orientation, fonts and recovery after BUSY timeout |
| Test settings fixture, payload compatibility, queue overflow and partial acknowledgements | Test pairing, Wi-Fi loss, reconnection and queued upload |
| Test missing pressure history, forecast expiry and overlong cycles | Check cold boot, timer wake, setup button and rail shutdown |

From `firmware/`, run `cargo test -p meteo-core` on the host and build `meteo-device` for `xtensa-esp32s3-espidf`. Scope target selection to the device build. Compare awake time, deep-sleep current, energy per cycle, free heap and stack headroom against C++ on the same board under the same network conditions.
