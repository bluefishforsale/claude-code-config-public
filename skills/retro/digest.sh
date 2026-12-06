#!/usr/bin/env bash
# A week of transcripts is hundreds of MB, far too much for a retro to read.
# This boils every session since the last retro down to the friction signals:
# recurring errors, hook blocks, permission denials, corrections the user
# typed, and which tools returned the most bytes.
#
#   digest.sh               sessions since the last marked retro (7 days if none)
#   digest.sh --days N      last N days, ignoring the marker
#   digest.sh --session ID  one session's prompts and errors in order (id prefix)
#   digest.sh --mark        record that the retro covering the last digest is done
set -uo pipefail

PROJECTS="$HOME/.claude/projects"
STATE="$HOME/.claude/state"
LAST="$STATE/retro-last-run"
PENDING="$STATE/retro-pending"
TOP=25

# One TSV row per signal. Tags: S session seen, H human prompt, E tool error,
# U tool call, R tool result size, C compaction.
# shellcheck disable=SC2016
EXTRACT='
def flat: if type=="array" then (map(.text? // "")|join(" ")) elif type=="string" then . else tostring end;
def clean($n): gsub("\u001b\\[[0-9;]*m";"") | gsub("\\s+";" ") | .[0:$n];
select((.timestamp // "") > $since)
| (.sessionId // "?") as $s
| .timestamp as $t
| if .type=="user" then
    ["S",$s,(.cwd // "?"),.timestamp],
    (if .origin.kind=="human" and (.isMeta|not)
       then ["H",$s,.timestamp,(.message.content|flat|clean(240))] else empty end),
    (if (.message.content|type)=="array" then
       (.message.content[] | select(.type=="tool_result")
        | ["R",$s,.tool_use_id,(.content|flat|length)],
          (if .is_error==true then ["E",$s,$t,(.content|flat|clean(200))] else empty end))
     else empty end)
  elif .type=="assistant" then
    (.message.content[]? | select(.type=="tool_use") | ["U",$s,.id,.name])
  elif .type=="system" and .subtype=="compact_boundary" then ["C",$s]
  else empty end
| @tsv'

# "try again" and "retry" count: a prompt that only repeats the ask means the
# first attempt failed in a way the agent did not notice.
CORRECTION='^(no|nope|stop|wrong|wait|undo|revert|retry|again|try again)([ ,.!]|$)|i said|i told you|not what i|that.s not|you didn.t|you forgot|you missed|why did you|why are you|stop doing|don.t do that|do not do that|never do that'

mode=digest days="" session=""
while [ $# -gt 0 ]; do
  case "$1" in
    --days) days="${2:?--days needs a number}"; shift 2 ;;
    --session) mode=session; session="${2:?--session needs an id}"; shift 2 ;;
    --mark) mode=mark; shift ;;
    *) echo "digest.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done

if [ "$mode" = mark ]; then
  [ -f "$PENDING" ] || { echo "digest.sh: no digest has run since the last mark" >&2; exit 1; }
  mv -f "$PENDING" "$LAST"
  echo "retro marked: next digest starts at $(cat "$LAST")"
  exit 0
fi

tsv="$(mktemp)"
trap 'rm -f "$tsv"' EXIT

if [ "$mode" = session ]; then
  find "$PROJECTS" -name "${session}*.jsonl" -not -path '*/subagents/*' -print0 \
    | xargs -0 jq -r --arg since "" "$EXTRACT" 2>/dev/null > "$tsv"
  [ -s "$tsv" ] || { echo "digest.sh: no session matches $session" >&2; exit 1; }
  awk -F'\t' '$1=="S" && !seen++ {print "session " $2 "  " $3}' "$tsv"
  awk -F'\t' '$1=="H" {print $3 "  USER   " $4} $1=="E" {print $3 "  ERROR  " $4}' "$tsv"
  exit 0
fi

# NOTE: the pending stamp is taken before the scan, and --mark promotes that
# stamp rather than the time the retro finished. Stamping at the end would
# skip whatever other sessions did while the retro was running.
mkdir -p "$STATE"
days_ago() { # UTC timestamp N days back: BSD date (macOS), else GNU date (Linux)
  date -u -v-"$1"d +%FT%TZ 2>/dev/null || date -u -d "$1 days ago" +%FT%TZ
}

if [ -n "$days" ]; then
  since="$(days_ago "$days")"
  newer=(-mtime "-$days")
elif [ -f "$LAST" ]; then
  since="$(cat "$LAST")"
  newer=(-newer "$LAST")
else
  since="$(days_ago 7)"
  newer=(-mtime -7)
fi
date -u +%FT%TZ > "$PENDING"

# Subagent transcripts are skipped: their tool errors reach the parent session
# as the agent's result, and counting both would double every one.
find "$PROJECTS" -name '*.jsonl' -not -path '*/subagents/*' "${newer[@]}" -print0 \
  | xargs -0 jq -r --arg since "$since" "$EXTRACT" 2>/dev/null > "$tsv"

sessions="$(awk -F'\t' '$1=="S"{print $2}' "$tsv" | sort -u | wc -l | tr -d ' ')"
echo "# Retro digest: $sessions sessions since $since"
[ "$sessions" = 0 ] && exit 0

# count, distinct sessions, text. An error seen in many sessions is an
# environment problem; one seen 20 times in a single session is one bad loop.
errors() {
  awk -F'\t' -v want="$1" '
    $1=="E" {
      t=$4
      cat = (t ~ /BLOCKED:|hook error/) ? "hook" : (t ~ /^Permission/) ? "perm" \
          : (t ~ /^The user doesn.t want/) ? "reject" : "fail"
      if (cat != want) next
      # Every denied Bash command is unique text; key on its first two words
      # so "git fetch" denied in five sessions shows up as one row.
      if (t ~ /^Permission to use Bash with command /) {
        split(substr(t, 37), w, " "); t = "Bash command denied: " w[1] " " w[2]
      }
      n[t]++; if (!((t,$2) in seen)) { seen[t,$2]=1; s[t]++ }
    }
    END { for (t in n) printf "%d\t%d\t%s\n", s[t], n[t], t }' "$tsv" \
  | sort -t$'\t' -k1,1nr -k2,2nr | head -"$TOP" \
  | awk -F'\t' '{printf "%3d sessions %4dx  %s\n", $1, $2, $3}'
}

echo; echo "## Hook blocks"; errors hook
echo; echo "## Permission denials"; errors perm
echo; echo "## Command and tool failures"; errors fail
echo; echo "## Tool calls the user rejected: $(awk -F'\t' '$1=="E" && $4 ~ /^The user doesn.t want/' "$tsv" | wc -l | tr -d ' ')"

echo; echo "## Corrections the user typed (newest first)"
awk -F'\t' '$1=="H"{print $3 "\t" substr($2,1,8) "\t" $4}' "$tsv" \
  | awk -F'\t' -v re="$CORRECTION" 'tolower($3) ~ re' \
  | sort -r | head -40 | awk -F'\t' '{print substr($1,1,10) "  " $2 "  " $3}'

echo; echo "## Tool result volume (KB returned, calls)"
awk -F'\t' '
  $1=="U" {name[$3]=$4}
  $1=="R" {k=($3 in name) ? name[$3] : "?"; b[k]+=$4; c[k]++}
  END { for (k in b) printf "%d\t%d\t%s\n", b[k]/1024, c[k], k }' "$tsv" \
  | sort -t$'\t' -k1,1nr | head -15 | awk -F'\t' '{printf "%7d KB %6d calls  %s\n", $1, $2, $3}'

echo; echo "## Sessions with the most errors (drill in with --session ID)"
awk -F'\t' '
  $1=="S" && !($2 in cwd) {cwd[$2]=$3; ts[$2]=$4}
  $1=="H" {h[$2]++} $1=="U" {u[$2]++} $1=="E" {e[$2]++} $1=="C" {c[$2]++}
  END { for (s in cwd) printf "%d\t%s\t%s\t%d\t%d\t%d\t%s\n", e[s], substr(s,1,8), substr(ts[s],1,10), h[s], u[s], c[s], cwd[s] }' "$tsv" \
  | sort -t$'\t' -k1,1nr | head -"$TOP" \
  | awk -F'\t' '{n=split($7,p,"/"); printf "%4d errors  %s  %s  %3d prompts %5d calls %2d compactions  %s\n", $1, $2, $3, $4, $5, $6, p[n]}'
