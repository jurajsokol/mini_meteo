# Mini Meteo firmware

The ESP32-S3 station runs Rust with ESP-IDF. The portable logic lives in
`meteo-core` and the hardware integration in `meteo-device`. See the
[firmware guide](../docs/rust-firmware.md) for design details.

The previous PlatformIO firmware is available at Git revision `4c9c5b4`.
The migration record below distinguishes host tests from hardware checks.
The Stage 7 power comparison and rollback checks remain open.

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

## Build and flash preparation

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

To create an application-only image with esptool 5.4.0, use the following after
building. These commands do not access the board.

```sh
release="$HOME/.cache/mini-meteo/target/xtensa-esp32s3-espidf/release"
esptool --chip esp32s3 elf2image --flash-size 8MB --flash-freq 80m \
    --flash-mode dio --elf-sha256-offset 0xb0 \
    -o "$release/meteo-device.bin" "$release/meteo-device"
esptool --chip esp32s3 image-info "$release/meteo-device.bin"
```

## Stage 6 cloud sync

The device build reads only `SUPABASE_URL` from the ignored
`local/cloud.json`. A missing file or empty URL leaves sync unavailable.
Keep configured binaries private. A station already paired to that project
resumes sync automatically. The firmware accepts the original NVS
`mini-meteo/cloud-token` string only when its project URL matches exactly.

To pair, open phone setup as described below. Select **Pair with saved
Wi-Fi**, or choose pairing while saving a new location. Enter the ten
characters shown on the panel in the Mini Meteo app within five minutes.
The station polls for registration every six seconds and saves the new
token only after confirmation. Turning sync off removes the local token.
The phone page never receives the token or pairing code.

A paired station connects every 15 minutes. A forecast refresh still runs
once per hour. The device requires a valid UTC clock for timestamps and
certificate checks. It submits readings over HTTPS with redirects disabled.
Up to 12 samples survive timer wakes in a checksummed RTC record. The
oldest is evicted on overflow. A failed request or partial acknowledgement
keeps the batch for retry. A complete `received` count clears it even when
the server ignored duplicates. Resetting the board clears unsent samples.

### Stage 6 checks

Host tests cover credential binding, pairing responses, timestamp checks,
missing values, queue overflow, corruption, partial replies and recovery.
A synthetic 12-row Rust batch passed the TypeScript upload handler with
mocked database calls, including two duplicate measurements. A loopback
test exercised the phone routes with simulated hardware and storage.

### Stage 6 board checks

The partition table, OTA selection and installed Stage 5 application were
verified before writing only app0 at 0x10000. The 1,557,712-byte image
passed flash verification. Supabase acknowledged a batch on cold boot with
fresh weather and another on a timer wake with a 15-minute-old forecast.
Both cycles used the existing pairing, stopped Wi-Fi, refreshed the panel
and reported a successful rail hold. The timer wake reported 32.812 seconds
awake and scheduled 867.187 seconds asleep. Minimum free main task stack
across the two observations was 12,376 bytes. New pairing, disabling sync
and outage recovery were tested with synthetic inputs only.

## Stage 5 settings and weather

Build the standard 15-minute firmware from the repository root with
`bash scripts/build-esp32.sh`. Check the device with
`bash scripts/build-esp32.sh clippy --all-features -- -D warnings`.

On a cold start, press FLASH during the first three seconds after reset
to enter setup. An unconfigured station enters setup automatically on a
cold start. Join the one-client WPA2 hotspot and open the address shown on
the panel. Its password changes each session. The page uses [embedded HTML](meteo-device/src/phone_setup.html)
and the original setup API, listens on the hotspot address and closes after five minutes
of inactivity or 2.5 seconds after save or cancel.

Wi-Fi testing and town search leave the old settings in place until Save.
Theme and battery calibration take effect independently. Rust uses the
original `mini-meteo` namespace, 120-byte `config-v1` blob, `dark` byte and
`full-v` float blob. NVS recovery by erasing the partition is disabled.
Wi-Fi and location changes leave the cloud credential untouched.

The station samples battery and indoor conditions before starting Wi-Fi.
A configured station requests one day of weather on cold start and every
four 15-minute wakes. HTTPS uses a synchronized clock, the ESP-IDF root
bundle and hostname verification. A failed request retains the previous
forecast and its age. The dashboard shows **BEZ DAT** without a forecast
or **NASTAV WI-FI** without a configuration. The RTC record checks a
version, coordinates, checksum, countdown and weather fields. The optional
`short-wakes` build advances forecast time by a simulated 15 minutes per
wake. The optional `network-probe` adds a verified example.com request
when connected for a forecast.

### Stage 5 checks

The host encoder matched a synthetic Xtensa C++ settings record byte for
byte. Host tests cover malformed responses, cold boot, damaged RTC data,
a failed hourly refresh followed by recovery, form parsing and setup
screen replacement. A loopback check exercised the phone routes with
simulated Wi-Fi, geocoding and NVS, including a failed save.

### Stage 5 board checks

The partition table, OTA selection and installed Stage 4 image matched the
previously checked app0 layout. Only the 1,507,408-byte application was
written at 0x10000. Flash verification passed. The first boot sampled the
BME280 and used the saved settings to retrieve a new forecast. The radio
stopped before the panel refresh, which took 22.074 seconds. The GPIO47
hold succeeded. The firmware reported 34.527 seconds awake and scheduled
865.472 seconds asleep. After another fresh boot, an automatic timer wake
restored the forecast at 15 minutes old, took a new indoor sample and
completed the refresh and rail hold without a network refresh. Phone
provisioning, an hourly retry and a real outage still need board checks.

## Stage 4 e-paper dashboard

The renderer packs four pixels per byte in native orientation. One heap
allocation holds the 10,000-byte frame. Run `python3 scripts/display_assets.py`
from the repository root to sync Flutter after changing the checked-in
assets in `meteo-core/assets/`. Rust embeds them directly. The font has
256 five-byte glyphs. The icon file contains 16 consecutive 196-byte
images in the order used by the dashboard.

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
597,616-byte image passed flash verification. The sensor succeeded on the first attempt.
The light theme refreshed, the rail hold succeeded and minimum free main
task stack was 17,388 bytes. No watchdog warnings appeared during that
cycle. The user confirmed the offline dashboard matched the original.

## Stage 2 board probe (historical)

- The probe reads the existing Arduino `mini-meteo/config-v1` record with
  NVS reinitialization disabled and a read-only namespace. It requires a
  configured station. It keeps GPIO47 low and performs no sampling, panel
  updates, pairing or uploads.
- Monitor USB Serial/JTAG at 115200, reconnecting after each deep sleep.
  Expect IP acquisition, SNTP synchronization, a verified HTTPS 200 from
  `https://example.com/`, Wi-Fi stopped and network pass. After a reset,
  two 20-second sleeps should yield timer wakes 1 and 2. Subsequent probe
  sleeps last 900 seconds, excluding awake time. Reset to repeat the test.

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
The BME280 answered at 0x77 on all three boots. Pressure history was absent on the
first wake. Both subsequent changes were below the display threshold.
ADC readings with USB connected were functional checks only.

The HAL uses the older ESP-IDF I2C driver, which issues a startup warning
on IDF 5.5.5. The rail shutdown and hold calls succeeded. Physical rail
voltage, sleep current and behavior with a disconnected sensor have not
been measured.

One subsequent 15-minute timer cycle measured 896 seconds by USB timestamps.
The pressure change used the retained reading and the rail hold succeeded.
