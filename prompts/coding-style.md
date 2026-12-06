# Coding style

Read before writing or reviewing code.

- Read surrounding code first; match its style, naming and patterns.
- Default to no comments. Add one only when the *why* is non-obvious (hidden constraint, subtle invariant, workaround); never narrate *what*. Flag a decision the code depends on with a `NOTE:` stating the consequence of getting it wrong.
- Give a file or module a short header saying why it exists, not what it contains.
- Keep internals private; export a curated surface, not the file tree.
- No speculative abstractions: no helpers, flags or layers for hypothetical needs. Three similar lines beat a premature abstraction.
- Guard-and-return early exits over nested conditionals; happy path at the left margin.
- No error handling, fallbacks or validation for cases that can't happen. Trust internal callers; validate only at system boundaries, in constructors, so the rest of the code holds valid values.
- Typed errors only where a caller must match on them; otherwise propagate with context, attaching the offending value at I/O boundaries.
- Name each test after the bug or invariant it pins, so the test file reads as a defect ledger. Property-test at the boundary or registry, not per implementation, so new implementations are covered automatically.
- Done means the relevant tests, typecheck and build pass; say which ran.
- Rust: also follow `~/.claude/prompts/rust-style.md`.
- Test-first work follows the `tdd` skill (`~/.claude/skills/tdd`): one test at a time, smallest general implementation, all green before the next, no per-test check-ins.
