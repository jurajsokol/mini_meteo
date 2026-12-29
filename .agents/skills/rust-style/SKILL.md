---
name: rust-style
description: Write, refactor or review Rust code for idiomatic naming, formatting, borrowing, iteration, module visibility and documentation.
---

# Rust style and idioms

Inspect the nearest Cargo.toml, rust-toolchain, rustfmt configuration and surrounding code. Respect the project's edition and minimum supported Rust version. Keep mechanical formatting separate from behavioral changes. In a review, identify concrete consequences and distinguish preferences from defects.

## Make the common path readable

- Let rustfmt handle layout. Use snake_case for modules, fields and functions, UpperCamelCase for types and variants, and SCREAMING_SNAKE_CASE for constants. Prefer HttpClient over HTTPClient. Keep external names stable through serialization attributes when internal names change.
- Use domain names and explicit units such as pressure_hpa. Prefer Duration for intervals. Name predicates positively, such as is_ready. Use a short guard clause for invalid input and a match when cases have different outcomes.
- Prefer direct iteration over indexing when only elements matter. Use enumerate when the position matters, zip when truncation to the shorter input is intended, and a loop when side effects or early exits are clearer. Avoid collecting intermediate vectors solely to iterate again.
- Keep helpers private by default. Expose pub(crate) only where other modules need access. Document public behavior, units and failure conditions with ///. Explain the reason for hardware constraints and subtle invariants beside the code.

## Review ownership at call sites

- Accept &str or &[T] for borrowed reads, &mut [T] for in-place edits, and owned values when the callee keeps or consumes them. Reserve &mut Vec<T> for operations needing vector capabilities such as resizing.
- Before adding clone(), check whether a shorter borrow, moving the value, or borrowing separate fields solves the problem. Keep intentional copies when independent ownership simplifies correctness.
- Choose iter(), iter_mut() or into_iter() based on what the caller needs afterward. Avoid adding shared ownership or locking to resolve a local borrow conflict.

Run `cargo fmt --all -- --check` from the appropriate workspace. Avoid rewriting unrelated files if the baseline already fails.

Consult the [Rust Style Guide](https://doc.rust-lang.org/style-guide/) and [Rust API naming conventions](https://rust-lang.github.io/api-guidelines/naming.html) for ambiguous cases.
