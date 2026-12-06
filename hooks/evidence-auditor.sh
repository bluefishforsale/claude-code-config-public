#!/usr/bin/env bash
# Stop hook: scan the last assistant message for uncited factual claims.
# On hit: run SAFE read-only checks to gather fresh evidence, then exit 2 with
# that evidence + a verify-or-retract instruction on stderr → the response is
# blocked and the model must reconcile with reality BEFORE the user sees it.
set -uo pipefail

input=$(cat)

# Bail on recursive stops to prevent infinite loops.
if [[ "$(echo "$input" | jq -r '.stop_hook_active // false')" == "true" ]]; then
  exit 0
fi

transcript=$(echo "$input" | jq -r '.transcript_path // empty')
session_id=$(echo "$input" | jq -r '.session_id // empty')

if [[ -z "$transcript" || ! -f "$transcript" ]]; then
  if [[ -n "$session_id" ]]; then
    cand=$(find "$HOME/.claude/projects" -name "${session_id}.jsonl" -type f 2>/dev/null | head -1)
    [[ -n "$cand" ]] && transcript="$cand"
  fi
fi

[[ -z "$transcript" || ! -f "$transcript" ]] && exit 0

# Slurp the JSONL, drop assistant messages that produced no text (tool-only
# turns), take the most recent surviving one, and concatenate its text blocks.
last_msg=$(jq -rs '
  map(select(.type=="assistant" and (.message.content // [] | any(.type=="text"))))
  | last
  | [.message.content[] | select(.type=="text") | .text]
  | join("\n\n")
' "$transcript" 2>/dev/null | tail -c 6000)

# Nothing substantive to audit.
if [[ -z "${last_msg// }" ]] || [[ ${#last_msg} -lt 80 ]]; then
  exit 0
fi

# Gate: skip the Haiku call unless the message shows a "claim surface" — a code
# span, path, number, or an assertion verb the auditor cares about. Pure
# conversational/planning prose with none of these carries no auditable factual
# claim, so auditing it just burns a per-turn LLM round-trip. Risky bare claims
# ("tests pass", "works", "verified") are kept in the trigger set on purpose.
claim_re='`|/[A-Za-z0-9._-]|[A-Za-z0-9_-]+\.[A-Za-z]{2,5}|[0-9]|\b(tests? (pass|passed)|passes|passed|works|working|worked|fails?|failed|returns?|outputs?|is located|exists|verified|confirmed|no errors|succeeds?|succeeded|contains?|equals?|matches?)\b'
if ! printf '%s' "$last_msg" | grep -qiE "$claim_re"; then
  exit 0
fi

# --- Safety gate for auto-run verification commands ------------------------
# The commands below come from an LLM, so treat them as hostile input. Only a
# strict positive allowlist of read-only tools may run, with NO shell operators
# (chaining/redirection/substitution), NO sensitive-path reads, and GET-only
# curl. This is the security boundary; keep it tight over convenient.
argv_ok() { python3 -I "$(dirname "${BASH_SOURCE[0]}")/argv-ok.py" "$@"; }

cmd_is_safe() {
  local c="$1" lc first sub
  [[ -z "${c// }" || "$c" == "NONE" ]] && return 1
  # reject any shell metacharacter that enables chaining/redirect/substitution
  case "$c" in
    *';'*|*'|'*|*'&'*|*'>'*|*'<'*|*'`'*|*'$('*|*'${'*|*'('*|*')'*|*$'\n'*) return 1 ;;
  esac
  lc=$(printf '%s' "$c" | tr 'A-Z' 'a-z')
  # reject dangerous tokens anywhere in the string
  case " $lc " in
    *' rm '*|*' sudo '*|*' mv '*|*' cp '*|*' dd '*|*' tee '*|*xargs*|*eval*|*' kill '*|\
    *chmod*|*chown*|*mkfs*|*' set '*|*' export '*|*'--config'*|*' -k '*) return 1 ;;
  esac
  # reject reads of anything secret-shaped
  case "$lc" in
    *.ssh*|*id_rsa*|*.env*|*secret*|*credential*|*password*|*.aws*|*token*|*/etc/shadow*|*.netrc*) return 1 ;;
  esac
  first=$(printf '%s' "$c" | awk '{print $1}')
  # NOTE: the first word alone is not a read. rg --pre runs a program, git
  # config with a value writes, find -fls writes, curl -F uploads a file, and
  # each of those passed a first-word list (<root-repo>#392, #401). The
  # flag rules live in argv-ok.py, shared with jev.sh and the guard; it also
  # refuses any $, backtick, glob or escape a shell would expand.
  case "$first" in
    curl|rg|find|date|hostname|git) argv_ok "$first" "$c" || return 1 ;;
  esac
  case "$first" in
    curl|rg|find|date|hostname) : ;;
    systemctl)
      sub=$(printf '%s' "$c" | awk '{print $2}')
      case "$sub" in status|is-active|is-enabled|is-failed|show|list-units|list-timers|cat) : ;; *) return 1 ;; esac
      ;;
    docker)
      sub=$(printf '%s' "$c" | awk '{print $2}')
      case "$sub" in ps|inspect|logs|images|stats|top|port|version|info) : ;; *) return 1 ;; esac
      ;;
    git)
      sub=$(printf '%s' "$c" | awk '{print $2}')
      case "$sub" in status|log|diff|show|ls-files|cat-file|remote|rev-parse|branch|describe|config) : ;; *) return 1 ;; esac
      ;;
    jq|cat|head|tail|ls|grep|wc|dig|host|nslookup|stat|readlink|ps|df|free|uptime|uname)
      : ;;
    *) return 1 ;;
  esac
  return 0
}

read -r -d '' rules <<'EOF' || true
You are an evidence auditor. Below is an assistant's last message to its user.

The user's standing rule: every factual claim must cite a verifiable source — file:line, shown command output, URL — or be verified fresh. This applies to claims about code, file contents, command output, paths, behavior, values, project state, or how a tool/system works.

DO flag: stating code behavior or file contents without a Read citation; "tests pass" / "X works" / "site is healthy" / "alert cleared" without shown output; describing how a third-party tool/API behaves without a source; specific values, paths, names, or timelines asserted from memory.

DO NOT flag: questions, suggestions, plans, recommendations, opinions, narration of intended next steps, generic best-practice advice, or a claim whose supporting output is quoted verbatim anywhere in this same message. Also DO NOT flag the assistant's own workflow bookkeeping — task/todo completion, counts like "N tasks done", "marked complete", "no open tasks" — that is self-reported process state, not an external fact, and is often unverifiable once the work clears the list.

For each uncited claim, output ONE line, EXACTLY this shape:
CLAIM: <the offending phrase> ::: CHECK: <a single read-only shell command that would verify it right now, or NONE>
The CHECK must be ONE command: no pipes, no redirects, no ; && || $() backticks. Prefer: curl -sS for HTTP/URLs, systemctl status, docker ps/inspect, git status/log/diff, jq/grep/cat over a file. Use NONE for historical facts or anything not checkable by one command.

If the message is fully cited, output ONLY the literal word: OK
Output nothing else.
EOF

prompt="${rules}

ASSISTANT MESSAGE:
---
${last_msg}
---"

audit=$(printf '%s' "$prompt" | claude -p --model claude-haiku-4-5 2>/dev/null) || exit 0

# Keep only well-formed CLAIM lines (or the literal OK).
mapfile -t lines < <(printf '%s\n' "$audit" | grep -E '^CLAIM: .+ ::: CHECK: .+' | head -5)
if [[ "$(printf '%s' "$audit" | awk 'NF' | head -1)" == "OK" ]] || [[ ${#lines[@]} -eq 0 ]]; then
  exit 0
fi

# For each flagged claim, run its CHECK if (and only if) it clears the allowlist.
TO=$(command -v timeout || command -v gtimeout || true)   # bound runtime if available
report=""
for line in "${lines[@]}"; do
  claim=${line#CLAIM: }; claim=${claim%% ::: CHECK: *}
  check=${line#* ::: CHECK: }
  report+="• ${claim}"$'\n'
  if cmd_is_safe "$check"; then
    # NOTE: no shell. The check is split the way shlex splits it and run as one
    # argv, so a glob, a variable or a quote trick the gate missed is a literal
    # word, never an expansion.
    out=$(${TO:+$TO 8} python3 -I -c 'import shlex, subprocess, sys; sys.exit(subprocess.run(shlex.split(sys.argv[1])).returncode)' "$check" 2>&1 | head -c 600)
    report+="  FRESH CHECK ($check):"$'\n'"  ${out:-<no output>}"$'\n'
  else
    report+="  (no safe auto-check — run the verifying command yourself)"$'\n'
  fi
done

{
  echo "Evidence auditor: these claims need fresh verification, not annotation."
  echo
  printf '%s' "$report"
  echo
  echo "For each: confirm it against the FRESH output above and cite that output, or fix/retract the claim to match. Where no fresh check ran, run the verifying command now and cite its output. Do NOT cite stale/earlier runs, and do NOT defer with \"I can verify if you want\" — verify now. Mark \"unverified\" ONLY for something genuinely uncheckable (e.g. a historical timeline), and say why. Do not apologize."
} >&2
exit 2
