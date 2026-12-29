---
name: meteo-rust
description: Design, write, port or review Mini Meteo ESP32-S3 Rust firmware. Use for Cargo setup, module boundaries, ownership, error handling and host tests.
---

# Mini Meteo Rust

Read the relevant sections of `docs/rust-firmware.md` in the project when available. Inspect existing manifests and toolchain pins before choosing packages. Keep the Cargo workspace in `firmware/` alongside `app/`. Run Cargo there. Put portable Rust code in `firmware/meteo-core/src/` and board code in `firmware/meteo-device/src/`. The root `src/` belongs to PlatformIO C++. For a C++ port, compare the affected behavior with the original source or `git show original_c++_version:src/main.cpp` and corresponding files without switching branches.

## Design for a short wake cycle

- For a fresh port, prefer Cargo with ESP-IDF, std and esp-idf-svc. Record compatible Xtensa and SDK versions and commit Cargo.lock. Before a full port, prove boot, verified HTTPS, Wi-Fi shutdown and two timer wakes on hardware when available.
- Keep calculations, queue rules, payload types and rendering testable on the host. Confine SDK dependencies to device code. Scope the Xtensa target to device builds. Start with synchronous calls and introduce concurrency only for a concrete scheduling need.
- Give each peripheral a single owner. Borrow buffers and settings for short operations. Avoid global mutable references. Keep FFI in small safe wrappers and explain each unsafe block's lifetime, initialization and ownership assumptions.

## Write and verify

- Use standard rustfmt, snake_case functions, UpperCamelCase types and SCREAMING_SNAKE_CASE constants. Make validated fields private. Express units in names and use Duration for timeouts.
- Return Result for acquisition failures and Option for absent history. Reject non-finite readings. Keep optional sensor fields independent of battery data. Use typed errors where recovery differs. Handle failures before they can skip shutdown.
- Test boundaries and failure paths. Reuse test/battery.cpp as a behavior reference. Run cargo fmt --all -- --check, host tests and Clippy with -D warnings for affected packages on the pinned toolchain. Build the device separately for xtensa-esp32s3-espidf. Adapt commands to the actual workspace. Report host results, target builds and physical observations separately.
