#!/usr/bin/env bash
# SessionStart/SubagentStart hook: keeps caveman chat voice always on without the
# caveman plugin (dropped for its 22 extra skills and the caveman-commit/review
# triggers). Injects the local skill body as context. Arg: the hook event name.
skill="$HOME/.claude/skills/caveman/SKILL.md"
[ -f "$skill" ] || exit 0
awk 'NR==1 && $0!="---" {fm=2} fm<2 && $0=="---" {fm++; next} fm>=2' "$skill" \
  | jq -Rs --arg e "${1:-SessionStart}" '{hookSpecificOutput:{hookEventName:$e, additionalContext:.}}'
