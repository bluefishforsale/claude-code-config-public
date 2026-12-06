#!/usr/bin/env bash
# SessionStart hook: reminds every session that it runs in issue-first mode, so
# scope is pinned to one GitHub issue before work starts. Re-fires on resume and
# compact, when the rules have dropped out of recent context.
source=$(jq -r '.source // "startup"' 2>/dev/null)
msg="Issue-first mode is on (rules: ~/.claude/prompts/issue-first.md, read it before starting work). This session works exactly one GitHub issue. If no issue is active yet and the user asks for work, ask which issue, or offer to create one from what they described, then run /work <issue>. Side quests go to /park. Run /handoff before ending."
case "$source" in
  resume|compact) msg="$msg If /work already ran this session, its issue is still active: restate the issue and its scope in one line, and keep going." ;;
esac
jq -cn --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart", additionalContext:$m}}'
