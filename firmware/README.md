# Mini Meteo Rust migration

Stage 4 renders the offline dashboard on the ESP32-S3. PlatformIO remains the reference
build and rollback path. Keep the Flutter and Supabase contracts unchanged.
See the [firmware guide](../docs/rust-firmware.md) for implementation details.

Work in small changes. For each stage, compare with the C++ behavior, test
failure paths and record host and board results separately before advancing.

| Stage | Completion check |
| --- | --- |
| 1. Portable core | Match the C++ battery curve, calibration and warning thresholds in `meteo-core`. |
| 2. Board bring-up | Record the C++ baseline and confirm partition compatibility before flashing. Add `meteo-device` using ESP-IDF and Rust std. Verify boot, HTTPS certificate validation, Wi-Fi shutdown and two timer wakes. Record working SDK and Xtensa versions. |
| 3. Offline station | Sample the ADC before radio activity, read the BME280 and track pressure across wakes. Check the 15-minute cadence and rail shutdown even on sensor failure. |
| 4. E-paper | Compare both themes on the host. Check panel colours, orientation, full refresh and shutdown after a BUSY timeout on the board. |
| 5. Settings and weather | Test the old settings layout with synthetic fixtures before reading real settings. Preserve the old key. Verify five-minute setup mode, hourly updates and cached weather during outages. |
| 6. Cloud sync | Verify pairing, payloads, the 12-sample queue, partial acknowledgements and recovery after reconnecting. |
| 7. Cutover | Compare repeated cycles against C++ on the same board and network. Check sleep current, energy per cycle, awake time, heap and stack headroom. Verify rollback before switching defaults. |

Run host checks from this directory (verified with Rust 1.90.0).

```sh
cargo fmt --all -- --check
cargo test --locked -p meteo-core
cargo clippy --locked -p meteo-core --all-targets -- -D warnings
```

Keep the `xtensa-esp32s3-espidf` target specific to device builds.

## Stage 4 e-paper dashboard

Use `bash scripts/build-esp32.sh` from the repository root for the standard
15-minute cycle. The default firmware reads the existing location, theme and
battery reference from NVS without modifying settings. It samples before
display activity. The first cycle has no pressure trend. The outdoor area
shows **BEZ DAT** for a configured station or **NASTAV WI-FI** without a
location. The renderer supports forecasts, but fetching them and provisioning
the station are Stage 5 work. No sample forecast is sent to the panel.

[Offline preview](../docs/rust-offline-preview.png) uses an example location
and Stage 3 measurements. Regenerate it from `firmware/` with

```sh
cargo run --locked -p meteo-core --example offline_preview > ../docs/rust-offline-preview.png
```

The renderer packs four pixels per byte in native orientation. One heap
allocation holds the 10,000-byte frame. Run `python3 scripts/display_assets.py`
from the repository root after changing icons or the Adafruit GFX font.
It needs the PlatformIO libraries and regenerates Rust and Flutter assets.
Normal Rust builds consume the checked-in assets.

The GDEM0154F51H driver uses SPI2 at 1 MHz, mode 0, MSB first. SCK, MOSI,
CS, D/C, BUSY and RESET are GPIO 12, 11, 10, 48, 38 and 45 respectively.
A refresh waits up to 60 seconds for BUSY high. The other three waits each
allow five seconds. On failure, both buses are dropped and the signal pins
released before cutting peripheral power and entering sleep. On success
the panel also receives border, power-off and sleep commands.

Host tests compare both 200×200 themes against the
[forecast preview](../docs/dashboard-preview.png), including accents, icons
and font position. Mock transactions check reset timing, command and data
boundaries, frame transfer, SPI failure and each stuck BUSY deadline.

### Stage 4 board checks

The first hardware refresh completed in 22 seconds. The 1 ms polling
delay kept the CPU busy because ESP-IDF spins for delays below one tick.
The project uses 100 Hz FreeRTOS ticks. The corrected driver polls every
20 ms so the idle task can run during the refresh. The watchdog stays on.

The next refresh finished without watchdog warnings even though the
BME280 returned InvalidData. The sensor delay now allows at least 10 ms
after soft reset, and a failed acquisition is retried once. The final
597,616-byte image passed flash verification. On the first attempt the
sensor returned 25.49 °C, 55.43% RH and 985.85 hPa. The light theme
refresh took 22.054 seconds, the rail hold succeeded, and minimum free
main task stack was 17,388 bytes. No watchdog warnings appeared during
that cycle. The host preview verifies the pixel layout. Physical color
and orientation still require visual confirmation.

## Stage 2 board probe (historical)

Run `bash scripts/build-esp32.sh` from the repository root on Linux. It uses
the local ESP toolchain under `~/.cache/mini-meteo` when present. On another
machine install Rust with espup (ESP32-S3), source its export script and
install ldproxy. Keep the build cache on a path without spaces. The script
stages the custom partition CSV under that cache because the IDF CMake
project is generated outside this checkout.

- Xtensa Rust 1.100.0.0 (rustc 1.100.0-nightly, 860c29730), ldproxy 0.3.5,
  ESP-IDF v5.5.5, esp-idf-svc 0.54.2. Use the lockfile. libc 0.2.192
  dropped the ESP-IDF flock declaration checked by esp-idf-sys 0.39.0.
- The release ELF is in
  `~/.cache/mini-meteo/target/xtensa-esp32s3-espidf/release/meteo-device`.
  Building does not flash the device. Before writing an application, back up
  flash, compare the actual partition table with the generated table and
  check which OTA slot boots. Keep backups private because they contain NVS.
- The probe reads the existing Arduino `mini-meteo/config-v1` record with
  NVS reinitialization disabled and a read-only namespace. It requires a
  configured station. It keeps GPIO47 low and performs no sampling, panel
  updates, pairing or uploads.
- Monitor USB Serial/JTAG at 115200, reconnecting after each deep sleep.
  Expect IP acquisition, SNTP synchronization, a verified HTTPS 200 from
  `https://example.com/`, Wi-Fi stopped and network pass. After a reset,
  two 20-second sleeps should yield timer wakes 1 and 2. Subsequent probe
  sleeps last 900 seconds, excluding awake time. Reset to repeat the test.

To reproduce the app-only image with esptool 5.4.0, use the following after
building. These commands do not access the board.

```sh
release="$HOME/.cache/mini-meteo/target/xtensa-esp32s3-espidf/release"
esptool --chip esp32s3 elf2image --flash-size 8MB --flash-freq 80m \
    --flash-mode dio --elf-sha256-offset 0xb0 \
    -o "$release/stage2.bin" "$release/meteo-device"
esptool --chip esp32s3 image-info "$release/stage2.bin"
```

On the test board, the 8 MiB flash backup matched the PlatformIO partition
table and application at 0x10000. Only app0 was written. The Rust image
was 1,221,632 bytes and esptool verified the flashed hash. The existing
bootloader and Arduino settings were used. The Xtensa C++ compiler confirmed
a 120-byte settings record with SSID, password and location offsets 8, 41
and 106 respectively.

On hardware, the initial boot and two consecutive timer wakes each
acquired an IP, returned HTTPS 200 with certificate verification enabled
and reported Wi-Fi stopped. The retained count progressed from 0 to 1 to 2.
The final log announced a 900-second sleep. No current, rail voltage or
full 900-second interval measurement was made.

## Stage 3 offline station (historical)

From the repository root, run `bash scripts/build-esp32.sh` for the
15-minute offline build. Use `bash scripts/build-esp32.sh build --features short-wakes`
for hardware checks. After reset that variant schedules two 20-second
cycles, then uses 15-minute cycles. Both variants subtract awake time from
the target period, with a 1 ms minimum sleep. The optional `network-probe`
feature runs the Stage 2 HTTPS check after sampling and powering down.
The display, setup portal and cloud uploads remain inactive.

GPIO47 powers the peripherals. After 500 ms, ADC1 on GPIO9 uses curve
calibration, one priming read and 18 readings trimmed to 16. The full-charge
reference comes from the Arduino `full-v` blob when valid. The BME280 uses
SDA 42 and SCL 2, checks chip ID 0x60 at 0x76 then 0x77, and takes one forced
sample with 4x oversampling per channel. Each I2C transaction has a 100 ms
timeout. The driver drops before the bus pins are released and GPIO47 is
held low, including on sensor errors.

A cold boot or failed sample clears pressure history. On timer wake, the
previous valid pressure is restored from RTC memory. Changes below 0.05 hPa
in magnitude report zero. Battery acquisition and indoor measurements can
fail independently. The serial monitor runs at 115200 and must reconnect
after sleep. Run `bash scripts/build-esp32.sh clippy --all-features -- -D warnings`
to check both optional features.

### Stage 3 board checks

The offline verification image (534,368 bytes, `short-wakes`) was flashed
to app0 and the hash verified. USB timestamps showed two 20-second cycles.
The BME280 answered at 0x77 on all three boots. The first pressure was
985.55 hPa, the next two were 985.56 hPa and both deltas were zero after
the threshold. The ADC reported 4.071–4.073 V with USB connected. These
are functional checks, not calibration against reference instruments.

The HAL uses the older ESP-IDF I2C driver, which issues a startup warning
on IDF 5.5.5. The rail shutdown and hold calls succeeded. Physical rail
voltage, sleep current and behavior with a disconnected sensor have not
been measured.

The next normal timer wake was logged at 09:42:03 after 09:27:07,
an observed 896 seconds against the 900-second target. This is one
USB-timestamped interval. Check repeated intervals before adjusting
the timer. The retained 985.5605 hPa and new 985.68 hPa produced
a +0.12 hPa change. The board again reported a successful rail hold.
