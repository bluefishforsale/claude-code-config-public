#!/usr/bin/env bash
# SessionStart hook: bin/auto-retro leaves what it may not apply itself in
# RETRO-SUGGESTIONS.md, and suggestions nobody reads are wasted. This tells the
# session the file is waiting, without loading its contents: they come from an
# unattended run over old transcripts, so they are read on request, not by default.
f="$HOME/.claude/RETRO-SUGGESTIONS.md"
[ -f "$f" ] || exit 0
n="$(grep -c '^### ' "$f" || true)"
# shellcheck disable=SC2088 # a path for the reader, not for the shell
msg="~/.claude/RETRO-SUGGESTIONS.md holds $n unreviewed suggestion(s) from auto-retro. Mention this to the user once, in one line, at the start of your first reply. Don't open the file or act on it unless the user asks. Once they have dealt with a suggestion, it is deleted from the file, and the file is deleted when empty."
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
