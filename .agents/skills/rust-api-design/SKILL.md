---
name: rust-api-design
description: Design or review Rust types, traits, constructors, state transitions, conversions and error handling when defining or changing a Rust API.
---

# Rust API design

Start from representative callers. Identify valid inputs, who owns each resource, which states can coexist and what the caller can do after failure. Check existing public and serialized contracts before changing signatures.

## Encode invariants

- Group independent properties in a struct. Model mutually exclusive states with an enum carrying only the data available in each state. Prefer exhaustive matches for internal state machines.
- Use a newtype when two values of the same primitive type can be mixed up or require validation. Keep its field private. Check every construction path including deserialization, Default and arithmetic. For floats, handle non-finite inputs explicitly.
- Use From for infallible, lossless conversions and TryFrom for validated ones. Prefer as_* for cheap borrowed views, to_* for potentially expensive conversions from a borrow and into_* for consuming conversions.
- Add a trait at a real substitution boundary, such as an existing embedded-hal device interface. Prefer a concrete type for a single internal implementation. Use a builder when optional parameters obscure call sites.
- Derive only traits whose semantics fit the type. Ensure Debug cannot leak credentials. Avoid Copy for handles with exclusive ownership.

## Put recovery decisions in the right place

| Situation | Suggested return type |
| --- | --- |
| No previous sample yet | `Option<Pressure>` |
| A sensor read can fail | `Result<Reading, SensorError>` |
| A lookup may fail or find no entry | `Result<Option<Settings>, StorageError>` |

Use ? where the caller should decide recovery. Match errors locally when retry, fallback or cleanup differs. Preserve underlying causes and add context without including secrets. Avoid converting errors to None unless losing the distinction is intentional. Check that early returns leave resources and persisted state consistent.

Reserve panics for violated programmer invariants. When using expect, state why success is guaranteed. Document relevant Errors, Panics and Safety sections. Test invalid construction, boundary values, round trips and failures from a caller's perspective.

See the [Rust API Guidelines](https://rust-lang.github.io/api-guidelines/checklist.html) and [Rust Book on recoverable errors](https://doc.rust-lang.org/book/ch09-03-to-panic-or-not-to-panic.html).
