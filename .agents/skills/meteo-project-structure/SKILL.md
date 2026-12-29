---
name: meteo-project-structure
description: Choose file locations and module boundaries in Mini Meteo. Use when adding packages, organizing new features, moving files, or reviewing repository structure across Rust, PlatformIO, Flutter and Supabase.
---

# Mini Meteo project structure

Resolve paths from the repository root. Inspect the nearest manifest and similar files before creating a new directory. Keep changes local to the requested feature. Treat the Rust port and the existing PlatformIO build as independent projects.

## Choose a home for each change

| Responsibility | Location |
| --- | --- |
| Rust Cargo workspace, shared dependency settings and lockfile | `firmware/` alongside `app/` |
| Portable Rust calculations, data models, queues, framebuffer and layout | `firmware/meteo-core/src/` |
| ESP32-S3 entry point, device drivers, GPIO, power, storage and network I/O | `firmware/meteo-device/src/` |
| Arduino C++ firmware and PlatformIO configuration | Root `src/`, `include/`, `lib/`, `test/` and `platformio.ini` |
| Flutter application | `app/lib/` with existing models, repositories, services, view_models and views. Put assets in `app/assets/` and tests in `app/test/` |
| Backend | `supabase/functions/<function>/`, `supabase/migrations/` and `supabase/tests/` |
| Repository tooling, documentation and Codex skills | `scripts/`, `docs/` and `.agents/skills/<skill-name>/` respectively |

Keep Cargo manifests and Rust source under `firmware/`. Let meteo-device depend on meteo-core. Keep the core buildable on the host without ESP-IDF. For example, split a battery feature into ADC acquisition in the device package and voltage conversion in the core. Put Rust unit tests beside their module and integration tests in the owning package's tests/ directory. Remove a directory's .gitkeep when adding its first source file.

## Check the impact of a move

- Trace imports, manifest paths, build scripts, CI, test fixtures and documentation. Search for the old path after updating references. Preserve local settings and keep generated build outputs out of version control.
- Check generated file ownership. For example, scripts/display_assets.py reads src/weather_icons.h and PlatformIO's Adafruit GFX dependency to produce app/lib/bitmaps.dart. Verify inputs before regenerating. Update the generator if its source moves.
- For changes to measurement fields or units, trace the firmware payload, Supabase upload function and Flutter model. Preserve their contract unless a coordinated change is requested.
- Check only affected components. Run Cargo from firmware/ once its manifest exists, PlatformIO from the repository root, and Flutter from app/. Follow supabase/README.md for backend checks. For layout-only scaffolding, verify paths and Git visibility with `git status --short -uall` and `git check-ignore`. Report any checks that could not run.
