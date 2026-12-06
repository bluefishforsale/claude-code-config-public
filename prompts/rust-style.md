# Rust style

Rust-specific detail on top of `coding-style.md`. The reference codebase is UPSTREAM_PROJECT (`~/Projects/example-org/UPSTREAM_PROJECT`).

## Formatting and lints
- Stock rustfmt. Do NOT add `rustfmt.toml`/`clippy.toml`; there is no house style.
- Every Rust repo gets two gates: a pre-commit hook running `cargo fmt` and re-staging, and CI running `cargo fmt -- --check`, `cargo clippy -- -D warnings` (warnings fail), then `cargo test`.

## Errors
- `anyhow::Result` for application and control flow: `?` everywhere, `bail!` for early exits, `.context()` / `.with_context(|| ...)` at I/O boundaries with the offending value interpolated, e.g. `format!("unable to read show file \"{}\"", path.display())`.
- `thiserror` ONLY where a caller must match on the error, not just log it. One typed error at that seam (UPSTREAM_PROJECT's only one: `OscError` at the OSC-parse boundary), not an enum per module.
- No `type Result<T> = ...` aliases; use `anyhow::Result<T>`.

## Panics
- On runtime paths: no `.unwrap()` / `.expect()` on anything fallible, no unchecked `[i]` (use `.get(i)`), no `panic!` / `unreachable!` / `todo!`. Strictest for long-running or live services; relax for a batch tool or CLI, where a loud panic beats silent wrong output.
- `.expect()` is fine for truly unrecoverable invariants: a poisoned mutex (`.expect("shutdown lock")`, a bug, not a runtime condition), a static that cannot be absent.
- Tests and proc-macros panic freely.

## Modules and visibility
- Named files over `mod.rs` stubs; `mod.rs` only for a real module root with shared types.
- Private submodules, curated re-exports: `mod control;` then `pub use control::{Control, EmitState, RenderMode};`.
- Each subsystem gets a `pub mod prelude` for glob import (`use crate::fixture::prelude::*;`).
- `//!` on nearly every file: why the module exists, not its contents.

## Doc comments
- `///` on public types, fns and fields: single-entity and timeless. No "see other field", process notes or cross-references, so it doesn't rot when a sibling changes.
- Cross-references and rationale go in plain `//`. Flag a critical decision with `// NOTE:` stating the consequence of getting it wrong (UPSTREAM_PROJECT: why a type must NOT derive Serialize, why handles are awaited together).

## Types and construction
- Thin identifier newtypes with hand-written trait impls, not blanket derives: `FixtureType(&'static str)` implementing `Deref<Target=str>`, `AsRef<str>`, `Display`.
- Validate in newtype constructors at the boundary (`UnipolarFloat::new`, `Phase::new`).
- Fluent builders for multi-option construction: `Unipolar::channel("Dimmer",0,0,129).strobed().with_channel_level()`.
- `let ... else { return / bail! }` is the standard early exit.
- Enum-driven design and derive macros for many parallel variants (UPSTREAM_PROJECT's fixture profiles). For a handful, a plain `match`; no `linkme`/derive plugin system before the count justifies it.

## Testing
- Unit tests in-file under `#[cfg(test)] mod tests`; `tests/` only for integration crates or snapshot baselines.
- Docstring names the bug or invariant pinned: "a poll-driven worker that owns a bound socket must stop on signal and free its port."
- Assertions carry interpolated context: `assert!(x.is_empty(), "worker did not stop within timeout: {x:?}")`.
- Property-test at the registry/boundary: one test iterating every registered plugin with boundary values (`0.0, 1.0, -0.1, 1.1, f32::MIN_POSITIVE`) covers new ones for free. Untestable ones go in an `EXCLUDED` const with a comment saying why.
- Make boundary code testable with an injected mock trait object plus a `test_new` constructor, not the real dependency.
