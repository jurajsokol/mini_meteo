---
name: meteo-epaper
description: Port, debug or test the Mini Meteo GDEM0154F51H e-paper driver, packed framebuffer, dashboard rendering or refresh sequence in Rust.
---

# Mini Meteo E-Paper

Start with firmware/meteo-core/src/panel.rs. Read the original driver with `git show 4c9c5b4:lib/laskakit_epaper/src/<filename>`. Compare laskakit_GDEM0154F51H.hpp for panel bytes, epdbus.hpp for signal timing and gfx.hpp for rotation. Check `git show 4c9c5b4:src/main.cpp` for the actual caller settings.

## Separate rendering from transfers

Implement embedded-graphics DrawTarget on a reusable 10,000-byte buffer outside the small task stack. Clip signed coordinates before indexing. Apply rotation once. Pack four pixels per byte, most significant pair first. Map black to 00, white to 01, red to 11 and yellow to 10. The C++ colour IDs for red and yellow differ from their packed values.

Test all four positions, adjacent pixel preservation, corners, clipped coordinates and row transitions. Black, white, red and yellow in sequence must yield 0x1e. Compare both themes with docs/dashboard-preview.png, checking font baselines and icons.

## Verify the panel independently

Use embedded-hal SpiDevice for separate command and data transactions. Set D/C before each write. Follow the source reset pulses, mode, byte order, initialization bytes and BUSY-high waits. Keep the 60-second refresh timeout bounded. Propagate SPI and timeout errors so the caller can still shut down.

Capture mock transactions and compare them with fullUpdate(), including the frame length, border, power-off and sleep commands. Test a stuck BUSY signal. Distinguish mock results from board checks of colour, orientation, timing and power draw.
