# Mini Meteo

Mini Meteo is a battery-powered weather station with a 200 × 200 e-paper
dashboard. It takes an indoor reading on startup and about every 15 minutes.
With Wi-Fi configured, it also shows outdoor temperatures from Open-Meteo.
The dashboard stays visible while the ESP32 sleeps.

![Light and dark Mini Meteo dashboards](docs/dashboard-preview.png)

*Light and dark dashboards with sample readings, enlarged from 200 × 200 pixels.*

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

PlatformIO detects the port automatically. To override it, set `upload_port`
and `monitor_port` in the `[env:microespink]` section of `local/ports.ini`.
If the port disappears during sleep, connect USB, hold **FLASH**, press and
release **RESET**, then release **FLASH** and retry the upload.
[LaskaKit board documentation](https://github.com/LaskaKit/microESPink)

## Optional cloud sync

For automatic pairing and Android or Linux setup, follow the [pairing guide](supabase/README.md).
The station also works without cloud configuration. Keep personal settings in
the ignored `local/` directory. Do not publish configured firmware or APKs.

## Wi-Fi and location setup

1. Upload the firmware once. When Mini Meteo boots without saved settings,
   its screen shows a temporary `Mini-Meteo-XXXX` Wi-Fi network, a password,
   and a setup address.
2. Join that network on your phone using the displayed password. If your phone
   says the network has no internet, choose to stay connected. Open the
   displayed address (normally `http://192.168.4.1`) in your browser.
3. Enter your home 2.4 GHz Wi-Fi name and password and tap **Connect**.
   Search for your town, choose the matching result, and tap **Save setup**.
   You can edit the short name shown on the dashboard. If the page disconnects
   during the connection test, rejoin the Mini Meteo network and reload the page.

To reopen setup, press and release **RESET**, then within three seconds hold
**FLASH** for about a second. Pressing both together enters firmware upload
mode. The hotspot closes after saving, exiting setup, or five minutes without
activity. Exiting or timing out keeps any previous settings.

## Dashboard theme and weather

In phone setup, choose **Light** (default) or **Dark** under **Dashboard theme**,
tap **Save theme**, then **Exit setup**. The theme is stored separately so you
can switch without entering Wi-Fi or location details again. The setup screen
itself stays light.

The icon shows current conditions with day and night variants. A question
mark means the condition code is missing or unknown. **ZRÁŽKY** shows today's
highest hourly precipitation probability and total forecast precipitation
in millimetres, including snow as water equivalent. The arrows below the icon
mark today's forecast low and high. The red diagonal arrow shows pressure
direction since the previous reading. The bottom row shows forecast age,
which turns red at one hour. The circular arrow in the header shows the
indoor update interval.

The device requests the [Open-Meteo forecast](https://open-meteo.com/en/docs)
at the configured coordinates. It attempts a refresh on startup and
about once an hour. With cloud sync enabled, the station also connects to
upload each indoor reading every 15 minutes. This uses more battery than
hourly Wi-Fi alone. Wi-Fi is off during sleep. When a refresh fails
during normal operation, the last successful forecast stays on the dashboard
with its approximate age. Indoor readings continue on their own schedule.
[Weather data by Open-Meteo](https://open-meteo.com/)

## Battery estimate

The dashboard shows the measured voltage beside the estimated charge (for
example, `3.94V ~70%`). For long town names the voltage appears above the
percentage. Both readings use the same startup sample.

Open **Battery estimate** in phone setup to compare the voltage measured
before Wi-Fi started with the saved full reference (default 4.171 V).
The board samples GPIO9 through its [resistor divider](https://github.com/LaskaKit/microESPink).
The reading is an estimate and cannot confirm charging is complete.

If the estimate repeatedly falls short after a verified full charge, unplug
USB and restart into setup on battery power. Check the startup voltage.
If it is unexpectedly low, verify charging and the voltage reading before
calibrating. Select **Use reading as 100%** only for a known full battery,
then **Exit setup**. The firmware accepts board readings of 3.90–4.25 V
for this adjustment. These are software limits, not charging targets.
**Restore default** clears the adjustment. Changes persist across restarts
and only affect the display curve above 3.752 V (25%). This does not control
charging or measure remaining capacity directly.

## Operation

- The dashboard shows temperature, relative humidity, pressure, estimated dew
  point, and the pressure change since the previous reading. The firmware
  retains the previous pressure reading across timer wakeups. The trend
  appears after two consecutive valid readings.
- The `~` in `~69%` marks a voltage-based estimate. The battery icon and
  percentage turn red when the displayed value is below 20%. The estimate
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
