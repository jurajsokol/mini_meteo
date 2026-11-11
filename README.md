# Mini Meteo

Mini Meteo is a battery-powered indoor weather station with a 200 × 200 e-paper
dashboard. It takes a reading on startup and about every 15 minutes. The last
reading stays visible while the ESP32 sleeps.

![Mini Meteo e-paper dashboard with the battery percentage to the left of its icon](docs/dashboard-preview.png)

*Dashboard preview with sample readings.*

## Hardware

- **Board** — LaskaKit microESPink v1.2 (ESP32-S3).
- **Display** — GDEM0154F51H, 200 × 200, four-colour e-paper.
- **Sensor** — BME280 over I²C (SDA GPIO42, SCL GPIO2). The firmware tries both
  `0x76` and `0x77`.
- **Battery** — single-cell LiPo. The board measures its voltage through the
  built-in divider on GPIO9.

## Build and upload

Build and upload with PlatformIO from the repository root.

```sh
pio run -e microespink
pio run -e microespink -t upload
```

The default port is `/dev/ttyACM0`. Set `upload_port` and `monitor_port` in
[`platformio.ini`](platformio.ini) if the board appears on a different port.
If the port disappears during sleep, connect USB, hold **FLASH**, press and
release **RESET**, then release **FLASH** and retry the upload.
[LaskaKit board documentation](https://github.com/LaskaKit/microESPink)

## Operation

- The dashboard shows temperature, relative humidity, pressure, estimated dew
  point, and the pressure change since the previous reading. The firmware
  retains the previous pressure reading across timer wakeups. The trend
  appears after two consecutive valid readings.
- The battery label uses `~` for an estimate, such as `~59%`. The estimate
  varies with the cell, load, temperature, and USB charging. A reading outside
  the supported voltage range displays `--`.
  [DS2786 reference curve](https://www.analog.com/media/en/technical-documentation/data-sheets/ds2786.pdf)
- After each refresh, the ESP32 switches off the peripheral rail and enters
  timer-driven deep sleep. Press **RESET** to take a fresh reading immediately.
  Change `UPDATE_INTERVAL_MINUTES` in [`src/main.cpp`](src/main.cpp) to adjust
  the refresh interval.

Run `pio device monitor -e microespink` while the board is awake to see sensor
readings and battery voltage at 115200 baud. USB serial disconnects during
deep sleep.

## E-paper driver

The firmware uses a local copy of the LaskaKit e-paper library by Patrik Novak
in `lib/laskakit_epaper/`. The local changes add BUSY timeouts, make
`GDEM0154F51H::fullUpdate()` report success or failure, and remove the unused
QRCode helper and dependency. The firmware polls BUSY during refresh so USB
serial stays connected and can report a timeout.
[LaskaKit upstream source](https://github.com/LaskaKit/laskakit_epaper/tree/develop/src)

## License

The [MIT License](LICENSE) covers Mini Meteo's original firmware and
documentation. See the [e-paper driver notes](#e-paper-driver) for attribution
and redistribution details for the bundled LaskaKit library.
