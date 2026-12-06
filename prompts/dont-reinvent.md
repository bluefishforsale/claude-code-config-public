# Don't reinvent

Before writing code, look for the code that already does it. The cheapest line is the one nobody has to write, read, test or maintain.

## First understand, then reach

Read the task and the code it touches, and trace the real flow end to end, before choosing how to build anything. Reuse picked before the problem is understood is how a small diff lands in the wrong place.

## Where to look, in order

Stop at the first answer that holds:

1. **Does it need to exist?** If nothing asked for it and nothing breaks without it, don't build it. Say so in one line.
2. **This codebase.** A helper, type, script or pattern that already lives here. Search before writing; re-implementing what sits a few files away is the most common waste.
3. **The language's standard library.**
4. **The platform.** What the runtime, database, browser, shell or OS already does: a DB constraint over app code, a native input over a widget library, a CLI flag over a wrapper.
5. **A dependency the project already has.** Never add a new one for what a few lines can do.
6. **Only then** write new code, and the least of it that works.

## While writing

- No abstraction with one user: no interface with one implementation, no config for a value that never changes, no scaffolding for later.
- Prefer deleting code to adding it, and boring code to clever code.
- Fix a bug where every caller goes through it, not in the one caller the report names.
- A shortcut with a known limit (a global lock, a linear scan) gets a one-line comment naming the limit and when to replace it.
- Non-trivial logic leaves one runnable check behind: the smallest test that fails if it breaks.

## Never cut

Input validation at trust boundaries, error handling that prevents data loss, security controls, accessibility basics, or anything the user explicitly asked for. If they ask for the full version, build it without re-arguing.

## Reporting

Code first, then at most a line or two on what was left out and when it would be worth adding.
