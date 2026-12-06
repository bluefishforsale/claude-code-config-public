#!/usr/bin/env bash
# Stop hook: append a learning entry when the final assistant message carries a
# self-rating tag  <!--learn:N-->  or  <!--learn:N improved-->  (N = 0-10).
# No tag -> nothing logged.
input=$(cat)
transcript=$(echo "$input" | jq -r '.transcript_path // empty')
[ -n "$transcript" ] && [ -f "$transcript" ] || exit 0
log="$HOME/.claude/learning.jsonl"

last=$(tail -n 60 "$transcript" 2>/dev/null \
  | jq -r 'select(.type=="assistant") | .message.content[]? | select(.type=="text") | .text' 2>/dev/null)
tag=$(printf '%s' "$last" | grep -oE '<!--learn:[0-9]+(\.[0-9]+)?( improved)?-->' | tail -n 1)
[ -n "$tag" ] || exit 0

score=$(printf '%s' "$tag" | grep -oE '[0-9]+(\.[0-9]+)?' | head -1)
improved=false; printf '%s' "$tag" | grep -q improved && improved=true
ts=$(date +%s)

# dedup: skip if the last logged line is this same tag within the same second
if [ -f "$log" ]; then
  read -r ltime lscore < <(tail -n 1 "$log" | jq -r '"\(.ts) \(.score)"' 2>/dev/null)
  [ "$ltime" = "$ts" ] && [ "$lscore" = "$score" ] && exit 0
fi
printf '{"ts":%s,"score":%s,"improved":%s}\n' "$ts" "$score" "$improved" >> "$log"
exit 0
