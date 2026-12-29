---
name: rust-quality
description: Plan or run Rust tests, diagnose Cargo and Clippy failures, or verify a Rust change across host and embedded targets.
---

# Rust verification

Locate the affected Cargo workspace and inspect its manifests, toolchain pin, .cargo/config.toml, feature flags, CI and lint policy. Identify which crates can run on the host. If the project is still at the design stage, give a test plan and identify missing build prerequisites.

## Choose a useful test

- For a regression, reproduce the failure with the smallest observable example before fixing it. For a port, compare against known outputs or independently derived fixtures.
- Put private calculation tests beside the module and public behavior tests in tests/. Use doctests for executable public examples. Include boundary values, empty inputs and relevant failure paths.
- Test state transitions such as failure followed by retry. Check retained data and side effects alongside the return value. Use deterministic clocks or fake buses for timing and transport tests.
- Where unsafe code is involved, inspect bounds, alignment, initialization, lifetime and aliasing assumptions at the safe boundary. A passing test alone cannot establish soundness.

## Run checks proportionate to the change

Adapt these commands to actual package names and targets. Use the repository toolchain. Resolve HOST from the host line of `rustc -vV` when a device target is configured by default.

```sh
cargo fmt --all -- --check
cargo test -p HOST_PACKAGE --target HOST
cargo clippy -p HOST_PACKAGE --target HOST --all-targets -- -D warnings
cargo build -p DEVICE_PACKAGE --target DEVICE_TARGET
```

For host-only projects, omit the device build and use the normal host defaults. For embedded code, run target Clippy when supported. Use the strict warning gate on pinned toolchains or where CI expects it. Avoid combining mutually exclusive features or enabling every restriction lint. Fix the cause of a warning before considering a narrowly scoped exception with a reason.

Report exactly which checks passed, failed or were unavailable. Separate baseline failures from regressions. Distinguish host tests, cross-compilation and physical board measurements. Flag untested hardware behavior explicitly.

References include [Clippy usage](https://doc.rust-lang.org/clippy/usage.html) and [Cargo test](https://doc.rust-lang.org/cargo/commands/cargo-test.html).
