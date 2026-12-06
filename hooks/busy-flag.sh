#!/usr/bin/env bash
# Marks a session busy for the statusline's activity indicator: UserPromptSubmit
# runs it with "on", Stop with "off". Claude Code tells the statusline nothing
# about whether a turn is open, so this flag is the only source.
input=$(cat)
[[ $input =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]] || exit 0
flag="$HOME/.claude/.cache/busy/${BASH_REMATCH[1]}"
case "${1:-}" in
  on)  mkdir -p "${flag%/*}" && : > "$flag" ;;
  off) rm -f "$flag" ;;
esac
exit 0
