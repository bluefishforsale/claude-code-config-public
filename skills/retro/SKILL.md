---
name: retro
description: Retrospective across every session since the last retro, proposing changes to the agent's environment (hooks, checks, style files, skills, steering files) so later runs go better. Use when the user asks for a retro, a retrospective, "what should we change so this doesn't keep happening", or types /retro. Not for production incidents; use incident-commander's learning review for those.
---

# retro

A retro improves the environment the agent works in, not the code the sessions
produced. It looks across all sessions since the last retro, because one
session shows an accident and thirty show a pattern. The output is a ranked list of proposed changes to hooks, checks,
style files, skills and steering files. Adapted from Matt Pocock's `retro`
skill.

## Steps

1. Run `~/.claude/skills/retro/digest.sh`. It covers every session, in every
   project, since the last retro was marked done (the last 7 days if none ever
   was), and prints the friction signals: hook blocks, permission denials,
   recurring command failures, corrections the user typed, tool result volume,
   and the sessions with the most errors. `--days N` overrides the window. If
   the user names one session, skip the digest and retro that session alone.

2. Read the digest for patterns. The first column is how many sessions a
   signal appeared in, and that is the ranking: an error in seven sessions is
   an environment problem, an error twenty times in one session is one bad
   loop. Never read transcripts whole. They run to hundreds of MB a week.

3. Drill into the signals worth explaining with
   `digest.sh --session <id-prefix>`, which prints one session's prompts and
   errors in order, or with `rg` on the `.jsonl` under `~/.claude/projects/`.
   You want what the agent was trying to do when it hit the wall, and what the
   user had to say to get it unstuck. The correction list is a regex match, so
   expect false hits and check each one in its session before using it.

4. Read the steering those sessions ran under: `~/.claude/CLAUDE.md`, the
   `CLAUDE.md` of the repos that show up most, the hooks, and whatever the
   hooks and harness inject at session start.

5. Turn the patterns into candidates using the categories below, and pick
   where each fix lands using the placement ladder. Every candidate carries
   its evidence: the digest line with its session count, plus a quote from a
   session. A category with no evidence produces no candidate.

6. Present the candidates in chat, most severe first. Don't apply anything
   and don't write a retro document. The user picks, then you make the edits.

7. Once the candidates are presented, run `digest.sh --mark` so the next
   retro starts where this one's digest began. Skip the mark if the retro was
   abandoned, or covered one named session or a `--days` window.

## Categories

- **Navigation.** The session took a long time to find a file or a fact, or
  tripped on a hidden dependency between files. Fix with a navigation pointer:
  one line in the nearest steering file that says where the thing lives.
- **Automated checks.** The agent made a mistake a linter, typechecker, test or
  hook could have caught. Read the repo's own check commands and CI workflow
  first. A check that exists but is unwired or silently broken is the finding,
  so don't reinvent it. A repo with no guardrail at all (no pre-commit hook, no
  CI job running lint, typecheck or tests) is a finding by itself.
- **Coding standards.** Review missed a mistake. Classify it before proposing a
  fix. A mechanical violation (a fixed syntactic pattern, a banned API, an
  import shape, a file-location rule) gets a deterministic check, whichever is
  cheapest in that repo: a lint rule, a pre-commit hook, a CI job. A judgement
  call (cross-file consistency, matching the surrounding style) gets a rule in
  the style file. Default to building the check over writing the rule. Rules
  that have gone stale or unclear are candidates for removal or rewording.
- **Steering bloat.** `CLAUDE.md`, global or repo, has grown instructions that
  belong in a check, a style file or a skill. Use when the file is large.
- **No-ops.** Instructions in steering files that didn't change what the agent
  did, because the model does it anyway or because nothing in the session
  suggests it was read. Propose deleting them.
- **Tool economy.** An expensive tool call that a narrower command, a wrapper
  script or a less chatty tool would have made cheap. Custom CLIs and MCP
  servers that return far more than the agent needed count here.
- **Information access.** A fact the agent needed and could not reach. Typical
  fixes: tee dev server logs to a file, read-only access to a third-party
  service, a wrapper in `~/.claude/bin`.

## Placement ladder

Take the highest rung that can do the job. Higher rungs cost no context and
cannot be forgotten.

1. **Deterministic check.** In a repo: lint rule, pre-commit hook, CI job.
   Across repos: a rule in `~/.claude/hooks/guard.sh`, with a test case for
   it.
2. **Prompt file**, for judgement calls: `~/.claude/prompts/coding-style.md`,
   `~/.claude/prompts/rust-style.md`, a new narrow `prompts/<task>.md` with a
   trigger row in the CLAUDE.md index, or the repo's own standards doc. The
   `code-review` skill enforces these on the diff.
3. **Skill**, for a procedure or a reference that only some sessions need. Only
   its description sits in context until it is used.
4. **Docs**, as reference files that something else points to. Look for an
   existing doc before writing a new one.
5. **`CLAUDE.md`**, last. It is pushed into every session, so keep it to
   standing preferences and navigation pointers.

A fact about one project that is not a rule (where something lives, a decision
already made) goes to the memory service, not a steering file.

## Implementation and review

Work passes through two stages. The implementing agent carries the most context
pressure: it explores, writes and debugs. The reviewing agent carries the
least: it gets a diff and has nothing to explore. So standards enforcement
belongs to review. When a retro finds a standards miss, strengthen what the
reviewer reads or checks before adding another instruction the implementer has
to hold in its head.
