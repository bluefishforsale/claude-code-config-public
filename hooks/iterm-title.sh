#!/usr/bin/env bash
# Sets iTerm tab/window title to "[●] repo · NN%" and toggles the attention
# flag read by the statusline. Called by Stop (needy) and
# UserPromptSubmit (clear) hooks. ponytail: writes /dev/tty because hook stdout
# is captured by Claude, not the terminal.
[ "$TERM_PROGRAM" = "iTerm.app" ] || exit 0

state="$1"                       # needy | clear
input=$(cat)
sid=$(echo "$input" | jq -r '.session_id // "nosess"')
cwd=$(echo "$input" | jq -r '.cwd // .workspace.current_dir // ""')

dir="$HOME/.claude/.title-state"; mkdir -p "$dir"
flag="$dir/$sid"
[ "$state" = "needy" ] && : > "$flag" || rm -f "$flag"

if [ -n "$cwd" ]; then
  repo=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
  repo=$(basename "${repo:-$cwd}")
else
  repo="claude"
fi
pct=$(cat "$dir/$sid.pct" 2>/dev/null); pct=${pct:-0}
[ "$state" = "needy" ] && mark="● " || mark=""
printf '\033]0;%s%s · %s%%\007' "$mark" "$repo" "$pct" > /dev/tty 2>/dev/null
exit 0
