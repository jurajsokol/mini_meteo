# Mini Meteo firmware

Indoor weather dashboard for the LaskaKit microESPink v1.2 (ESP32-S3), the
GDEM0154F51H 200 × 200 four-colour e-paper panel, and a BME280 sensor.

## Operation

The device samples the sensors and fully refreshes the display at startup and
about every 15 minutes. Between updates it switches off the peripheral rail
and enters timer-driven deep sleep. The last image stays visible. The
dashboard shows temperature, relative humidity, pressure,
estimated dew point, pressure change since the previous reading, and battery
percentage. Temperature, humidity, pressure, and battery voltage are written
to USB serial at 115200 baud while the board is awake. The USB serial port
disconnects during deep sleep. Press **RESET** to take a fresh reading and
redraw the display.

The update interval is set by `UPDATE_INTERVAL_MINUTES` in
[src/main.cpp](src/main.cpp). The firmware probes the BME280 at I²C addresses
`0x76` and `0x77` and retries initialization at the next update after a
failure. The previous pressure reading is retained across timer wakeups. The
pressure trend appears once two consecutive valid readings are available.

The firmware samples the battery divider on GPIO9 before refreshing the
display. The `~` next to the percentage marks an estimate based on the
[DS2786 reference curve](https://www.analog.com/media/en/technical-documentation/data-sheets/ds2786.pdf)
for a single lithium-ion cell. The estimate varies with the battery, load,
temperature, and USB charging. The display shows `--` if the measured voltage
is outside the supported range.

## E-paper driver

The firmware builds against a local copy of the LaskaKit e-paper library in
`lib/laskakit_epaper/`. The library credits Patrik Novak as its author. The local
changes add timeouts to the GDEM0154F51H driver's BUSY waits, return refresh
success or failure from `fullUpdate()`, and remove the unused QRCode helper
and dependency. The firmware logs a timeout to USB serial and keeps the USB
connection active during refreshes by polling BUSY without light sleep.
[LaskaKit upstream source](https://github.com/LaskaKit/laskakit_epaper/tree/develop/src)

Keep the modified driver in a private development checkout until its
redistribution terms are confirmed with LaskaKit. A public source snapshot
that omits the driver requires a compatible local driver at
`lib/laskakit_epaper/` before it can build. The firmware expects
`GDEM0154F51H::fullUpdate()` to return a boolean result.

## Build

```sh
pio run -e microespink
pio run -e microespink -t upload
pio device monitor -b 115200
```

The upload and monitor ports in `platformio.ini` are set to
`/dev/ttyACM0`. Adjust them if your board appears on a different serial port.

## License

Mini Meteo's original firmware and documentation are available under the
[MIT License](LICENSE). The LaskaKit e-paper driver is third-party code.
See the [driver notes](#e-paper-driver) for attribution and redistribution details.
