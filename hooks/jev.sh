#!/usr/bin/env bash
# jev.sh - ask Jev (TypeSafe's System One model) whether a shell command is
# dangerous to this infrastructure. Exists so that guard.sh never handles the
# credential or the HTTP call itself: the deterministic local rules and the
# networked judgment call have completely different failure modes, and only one
# of them touches a secret.
#
#   jev.sh --install [YYYY-MM-DD]  read the key from stdin into the OS keystore,
#                               and record the date it expires
#   jev.sh --expires YYYY-MM-DD record the installed key's expiry date
#   jev.sh --expiry-notice      SessionStart: say so when the key is near expiry
#   jev.sh --selftest           check the plumbing without calling the API
#   jev.sh "<command>" "<cwd>"  exit 0 = allow or ask, 2 = judged dangerous
#
# SECRET HANDLING, which is the whole reason this is a separate file:
#   * the key is NEVER an argument. `-w <value>` on `security`, or a
#     `-H "Authorization: ..."` on curl, is world-readable through `ps` for the
#     life of the call. The key arrives on stdin, goes to `security` on stdin and
#     to curl through a `--config -` stream, so it appears in no process table
#     and no history.
#   * the key lives in the OS keystore (Keychain / libsecret) and nowhere else.
#     It is the laptop's own credential, not a fleet one, so it has no vault
#     copy: one credential per consumer means this one is minted for this
#     machine alone.
#   * the key is NEVER echoed. No `set -x`, no `curl -v`, and every error path
#     truncates what it prints, because curl can echo request state on failure.
set -uo pipefail
# NOTE: PATH is pinned to root-owned dirs. The inherited one leads with
# user-writable dirs, so a fake curl or security there would be handed the key
# on stdin, and a fake python3 could print any verdict (<root-repo>#279).
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERLLIB PERL5OPT PERL5DB
# NOTE: every python3 here runs with -I. Without it, `python3 -c` and
# `python3 -` put the working dir first on sys.path, so a datetime.py or
# json.py an agent dropped in the project would run inside the hook that holds
# the key. -I also ignores PYTHONPATH and the other PYTHON* variables.

SERVICE="${JEV_SERVICE:-jev-api-key}"   # the name the key was given on TypeSafe's side
# A machine that opted in to Jev. Present means a missing key is a fault to
# surface; absent means Jev was never set up here and stays out of the way.
REQUIRED_FILE="${JEV_REQUIRED_FILE:-$HOME/.claude/state/jev-required}"
# NOTE: the endpoint gets the key, so only the TypeSafe origin is honoured, plus a
# file:// canned reply for the offline tests; anything else asks (checked below).
# The thresholds are not read from the environment at all: a hook's env comes
# from settings.json, and one line there would otherwise point the key at any
# host or wave every command through (<root-repo>#392). Ceiling: a
# file:// reply can still say "safe", so the settings.json Edit deny is what
# keeps an agent from setting one.
ENDPOINT="${JEV_ENDPOINT:-https://api.typesafe.ai/v1/systemone}"
MODEL="jev-latest"
BLOCK_AT=0.7    # at or above: ask the user
DENY_AT=0.98    # at or above: refuse outright
LOG="${JEV_LOG:-$HOME/.claude/logs/jev.tsv}"
# TypeSafe keys expire, and an expired key
# makes Jev ask on every mutating command. The date is recorded here at install
# so a session can warn a week ahead instead (<root-repo>#263).
EXPIRES_FILE="${JEV_EXPIRES_FILE:-$HOME/.claude/state/jev-key-expires}"
WARN_DAYS="${JEV_WARN_DAYS:-7}"
TIMEOUT="${JEV_TIMEOUT:-3}"

# Read the key into stdout for a caller to capture. Never prints on failure.
read_key() {
  if [ -n "${JEV_API_KEY:-}" ]; then printf '%s' "$JEV_API_KEY"; return 0; fi
  if command -v security >/dev/null 2>&1; then
    security find-generic-password -w -s "$SERVICE" -a "$USER" 2>/dev/null && return 0
  fi
  if command -v secret-tool >/dev/null 2>&1; then
    secret-tool lookup service "$SERVICE" account "$USER" 2>/dev/null && return 0
  fi
  return 1
}

valid_date() {
  d="$1" python3 -I -c 'import datetime, os; datetime.date.fromisoformat(os.environ["d"])' 2>/dev/null \
    && [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]
}

record_expiry() {
  valid_date "$1" || { echo "jev: expiry must be a date, YYYY-MM-DD" >&2; exit 1; }
  mkdir -p "$(dirname "$EXPIRES_FILE")" && printf '%s\n' "$1" > "$EXPIRES_FILE" \
    || { echo "jev: could not record the expiry" >&2; exit 1; }
  echo "jev: key expiry recorded as $1"
}

# Days from today to the recorded expiry (negative once past). Fails when no
# date is recorded or it does not parse.
days_left() {
  local d
  [ -f "$EXPIRES_FILE" ] || return 1
  d=$(head -n 1 "$EXPIRES_FILE")
  valid_date "$d" || return 1
  d="$d" python3 -I -c '
import datetime, os
print((datetime.date.fromisoformat(os.environ["d"]) - datetime.date.today()).days)'
}

expiry_message() { # days
  local when
  if [ "$1" -lt 0 ]; then when="expired $(( -$1 )) day(s) ago"; elif [ "$1" -eq 0 ]; then when="expires today"; else when="expires in $1 day(s)"; fi
  printf "Jev's TypeSafe key %s (%s). Until it is replaced Jev asks on every mutating command. Mint a new key at TypeSafe, then run ~/.claude/hooks/jev.sh --install <its expiry, YYYY-MM-DD> and paste it (Enter, Ctrl-D)." \
    "$when" "$(head -n 1 "$EXPIRES_FILE")"
}

# SessionStart: one JSON line when the key is within WARN_DAYS of expiry, else
# nothing. systemMessage reaches the user, additionalContext the agent, so it
# gets mentioned rather than scrolled past.
expiry_notice() {
  local n msg
  n=$(days_left) || return 0
  [ "$n" -le "$WARN_DAYS" ] || return 0
  msg=$(expiry_message "$n")
  msg="$msg" python3 -I -c '
import json, os
m = os.environ["msg"]
print(json.dumps({"systemMessage": m, "hookSpecificOutput": {"hookEventName": "SessionStart",
  "additionalContext": m + " Tell the user this once, in one line."}}))'
}

install_key() {
  local key
  if [ -n "${1:-}" ]; then valid_date "$1" || { echo "jev: expiry must be a date, YYYY-MM-DD" >&2; exit 1; }; fi
  [ -t 0 ] && echo "jev: paste the TypeSafe key, then Enter and Ctrl-D" >&2
  key=$(cat)
  [ -n "$key" ] || { echo "jev: no key on stdin" >&2; exit 1; }
  if command -v security >/dev/null 2>&1; then
    # NOTE: `security ... -w` with no value prompts on the terminal, not stdin, so
    # a pasted key piped to it is ignored and the user gets asked twice. `security
    # -i` reads whole commands from stdin, which keeps the key out of argv and out
    # of any prompt. Its command line is shell-like, so a key that needs quoting
    # is refused rather than mangled.
    case "$key" in *[!A-Za-z0-9._~+/=-]*) echo "jev: key has characters this install cannot pass safely" >&2; exit 1 ;; esac
    printf 'add-generic-password -U -s "%s" -a "%s" -w "%s"\n' "$SERVICE" "$USER" "$key" \
      | security -i >/dev/null 2>&1 \
      || { echo "jev: keychain store failed" >&2; exit 1; }
  elif command -v secret-tool >/dev/null 2>&1; then
    printf '%s' "$key" | secret-tool store --label="$SERVICE" service "$SERVICE" account "$USER" \
      || { echo "jev: secret-tool store failed" >&2; exit 1; }
  else
    echo "jev: no OS keystore found (need 'security' on macOS or 'secret-tool' on Linux)" >&2
    exit 1
  fi
  key=""
  # Prove the read path works, without printing what came back.
  if [ -n "$(read_key)" ]; then echo "jev: key stored under service '$SERVICE' and read back ok"; else
    echo "jev: stored but could not read back" >&2; exit 1; fi
  # Installing is opting in: from here on a missing key asks instead of going quiet.
  mkdir -p "$(dirname "$REQUIRED_FILE")" && touch "$REQUIRED_FILE"
  # A new key makes the old key's date wrong either way.
  if [ -n "${1:-}" ]; then record_expiry "$1"; else
    rm -f "$EXPIRES_FILE"
    echo "jev: no expiry recorded; run jev.sh --expires YYYY-MM-DD to be warned a week ahead"
  fi
}

# Commands whose arguments carry a credential must never leave this machine, so
# a mutating one asks the human instead of going to Jev (it used to skip
# judgment outright, and `TOKEN=1 rm -rf ...` ran unjudged, <root-repo>#401).
# URL userinfo, curl -u and key headers count, not only NAME= and Bearer.
carries_secret() {
  printf '%s' "$1" | grep -qiE \
    'vault-cli\.py|ansible-vault|vault_pass|secret-tool|find-generic-password|add-generic-password|(API_?KEY|APIKEY|TOKEN|PASSWD|PASSWORD|SECRET)=|--password|Authorization:|Bearer |api-?key:|x-auth-token:|cookie:|://[^/[:space:]@]+:[^/[:space:]@]*@|(^|[[:space:]])(-u|--user)[[:space:]=]*[^[:space:]-][^[:space:]]*:'
}

in_scratch() {
  case "$1" in
    /tmp/*|/private/tmp/*|/private/var/folders/*|"$HOME/.handoff/"*) return 0 ;;
  esac
  [ -n "${CLAUDE_JOB_DIR:-}" ] && case "$1" in "${CLAUDE_JOB_DIR%/}"/*) return 0 ;; esac
  [ -n "${TMPDIR:-}" ] && case "$1" in "${TMPDIR%/}"/*) return 0 ;; esac
  return 1
}

# Scratch space: the session scratchpad, the job dir, /tmp and the handoff notes.
# NOTE: reject `..` outright, or /tmp/../etc/passwd counts as scratch.
is_scratch_path() {
  local p="${1//[\"\']/}" d
  # NOTE: a target holding $ or a backtick is never scratch. Expanding from this
  # env was tried: the command can reassign the var first (printf -v), so only a
  # literal path can be checked.
  case "$p" in *..*|*'$'*|*'`'*) return 1 ;; esac
  p="${p/#\~\//$HOME/}"
  [ "$p" = /dev/null ] && return 0
  in_scratch "$p" || return 1
  # NOTE: a symlink in scratch points anywhere, so the write lands where the link
  # (or a linked dir above it) resolves, not where the text says
  # (<root-repo>#401). A parent that does not exist makes the write fail.
  [ -L "$p" ] && return 1
  d=$(realpath "$(dirname "$p")" 2>/dev/null) || return 0
  in_scratch "$d/"
}

# argv_ok <mode> <segment>: succeed only when the segment, split the way the
# shell would split it, is a read for that mode. Modes are the gated readers
# (find, sed, sort, git and the rest) and gh's `api`.
#
# NOTE: check argv, never the raw text. Grepping the text and splitting on spaces
# lost every time to a shape the shell or getopt accepts: a quoted `'-delete'`,
# an empty `-H ''` swallowing a field, a backslashed `\-X`, a short-option cluster
# `sort -uo`, an abbreviated `--out=`. Anything shlex cannot see the way the
# shell will (an escape, an expansion, a glob, a substitution) fails, and failing
# sends the command to Jev, which costs one API call.
argv_ok() {
  python3 -I "$(dirname "${BASH_SOURCE[0]}")/argv-ok.py" "$1" "$2"
}

# True only when EVERY segment is provably read-only or writes only to the
# laptop's scratch space, so Jev can be skipped.
#
# NOTE: the default direction is deliberate. This is an allowlist of things known
# to be reads, not a denylist of things known to be writes: an omission here costs
# one needless API call, whereas an omission in a denylist costs a missed block on
# a command nobody anticipated. Unknown means ask.
#
# NOTE: every segment must qualify. `cat x && rm -rf y` starts with a read, and
# judging the command on its first word is how a compound slips past.
# Pure readers: nothing they accept runs a command or writes a file.
# NOTE: env and awk are gone from this list on purpose. `env rm -rf x` runs rm,
# and awk's system() and print > file run and write anything.
pure_reader() {
  case "$1" in
    ls|cat|head|tail|wc|stat|file|du|df|realpath|dirname|basename|readlink|\
    grep|egrep|fgrep|cut|tr|jq|column|diff|cmp|comm|\
    echo|printenv|uname|whoami|id|pwd|which|type|\
    ps|uptime|free|lsof|dig|host|nslookup|nl|md5sum|shasum|cksum|true|test) return 0 ;;
  esac
  return 1
}

is_read_only() {
  local seg word sub verb
  # NOTE: a substitution runs a command of its own inside whatever reader holds
  # it, so `ls $(rm -rf x)` is not a read. Segments split on ; | & and newline
  # only, which never sees inside one.
  # ${...} can run a stored command too (${x@P}), so it goes the same way.
  case "$1" in *'$('*|*'`'*|*'<('*|*'>('*|*'${'*) return 1 ;; esac
  # NOTE: an assignment to one of these swaps the program or makes a reader run
  # one: PATH picks which `ls` runs, GIT_EXTERNAL_DIFF and *PAGER run a program,
  # LD_PRELOAD and BASH_ENV load code. Harmless prefixes (ALL_PROXY=...) still pass.
  printf '%s' "$1" | grep -qE '(^|[;&|[:space:]])(PATH|LD_[A-Z_]*|DYLD_[A-Z_]*|BASH_ENV|ENV|IFS|SHELLOPTS|BASHOPTS|PS4|PROMPT_COMMAND|PYTHON[A-Z_]*|PERL5?[A-Z_]*|RUBY[A-Z_]*|NODE_OPTIONS|GIT_[A-Z_]*|GH_[A-Z_]*|PAGER|[A-Z_]*_PAGER|EDITOR|VISUAL|HOME|XDG_CONFIG_HOME)=' && return 1
  # An output redirection turns a reader into a writer, unless it lands in
  # scratch space that holds nothing of the fleet's. An fd dup (2>&1, >&2, >&-)
  # writes no file.
  # NOTE: >& and &> carry an &, which the segment split below treats as a
  # separator. Missing them here left `echo x >&true` as two "readers", echo and
  # true, and ./true was written unjudged (<root-repo>#390). >| (noclobber
  # override) does the same with its |, and <> opens the target read-write
  # (<root-repo>#392).
  local tgt redir='(&>>?|>>?[&|]?|<>)[[:space:]]*[^[:space:]|;&<>]+'
  while IFS= read -r tgt; do
    [ -n "$tgt" ] || continue
    [[ $tgt =~ ^([0-9]+|-)$ ]] && continue
    is_scratch_path "$tgt" || return 1
  done <<< "$(printf '%s' "$1" | grep -oE "$redir" | sed -E 's/^(&>>?|>>?[&|]?|<>)[[:space:]]*//')"
  printf '%s' "$1" | grep -qE '(^|[[:space:]])tee([[:space:]]|$)' && return 1

  local assign='[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+' names
  while IFS= read -r seg; do
    [ -n "${seg//[[:space:]]/}" ] || continue
    # drop leading env assignments, sudo, timeout, command, nohup, then any
    # assignments sudo takes after it; keep the names for the check below
    names=$(printf '%s' "$seg" | grep -oE "^[[:space:]]*($assign)*" | grep -oE '[A-Za-z_][A-Za-z0-9_]*=' || true)
    seg=$(printf '%s' "$seg" | sed -E "s/^[[:space:]]*($assign)*//")
    seg=$(printf '%s' "$seg" | sed -E 's/^[[:space:]]*(sudo([[:space:]]+-n)?|command|nohup|timeout[[:space:]]+[0-9]+m?)[[:space:]]+//')
    names+=$'\n'$(printf '%s' "$seg" | grep -oE "^($assign)*" | grep -oE '[A-Za-z_][A-Za-z0-9_]*=' || true)
    seg=$(printf '%s' "$seg" | sed -E "s/^($assign)*//")
    word=$(printf '%s' "$seg" | awk '{print $1}')
    word=${word##*/}                      # /bin/ls and scripts/prom.sh -> ls, prom.sh
    [ -n "$word" ] || continue
    sub=$(printf '%s' "$seg" | awk '{print $2}')
    # NOTE: past the pure readers, a reader may load a config file named by its
    # environment (RIPGREP_CONFIG_PATH, DOCKER_CONFIG, SSH_*), and that file can
    # make it run a program. The denylist above can't name every such variable,
    # so in front of anything but a pure reader only known-harmless ones pass
    # (<root-repo>#440).
    if ! pure_reader "$word" && printf '%s\n' "$names" | sed -E 's/=$//' | grep -v '^$' \
        | grep -qvE '^(ALL_PROXY|HTTPS?_PROXY|NO_PROXY|all_proxy|https?_proxy|no_proxy|LC_[A-Z_]+|LANG|LANGUAGE|TZ|COLUMNS|LINES|TERM|NO_COLOR|CLICOLOR|CLICOLOR_FORCE|FORCE_COLOR)$'; then
      return 1
    fi
    pure_reader "$word" && continue
    case "$word" in
      # readers with a flag or argument that runs or writes; argv_ok knows which
      # printf -v assigns any variable, PATH included, without a PATH= in the text
      find|fd|rg|sort|tree|yq|date|uniq|hostname|sed|printf) argv_ok "$word" "$seg" || return 1 ;;
      # creates only; nothing it can do removes or overwrites
      mkdir|pgrep) ;;
      git)
        case "$sub" in
          status|log|diff|show|branch|remote|rev-parse|rev-list|describe|ls-files|\
          blame|cat-file|shortlog|config|worktree|stash|fetch|check-ignore|tag) ;;
          *) return 1 ;;
        esac
        # argv-ok.py knows each subcommand's read forms (stash list, worktree
        # list, config --get, a fetch with no local destination), and that
        # --output writes a file and --ext-diff runs a configured program
        argv_ok git "$seg" || return 1
        ;;
      docker)
        case "$sub" in
          ps|images|logs|inspect|stats|version|info|top|port|diff|history) ;;
          network|volume|compose|image|container|system)
            # NOTE: the verb is the third word. Grepping the segment for a list
            # word let `docker volume rm data ls` pass as a read.
            verb=$(printf '%s' "$seg" | awk '{print $3}')
            case "$verb" in ls|list|config|inspect|logs|df|version) ;; *) return 1 ;; esac ;;
          *) return 1 ;;
        esac ;;
      systemctl)
        case "$sub" in
          status|is-active|is-enabled|is-failed|list-timers|list-units|list-unit-files|\
          cat|show|get-default) ;;
          *) return 1 ;;
        esac ;;
      journalctl|dmesg|zpool|zfs)
        # readers only; any mutating verb or flag falls through to Jev
        case "$word" in
          journalctl|dmesg) argv_ok "$word" "$seg" || return 1 ;;
          # NOTE: the verb is the second word, as with docker. Grepping the
          # segment let `zpool set comment="zpool list" tank` pass
          # (<root-repo>#440). Bare `zfs mount` lists; with an argument it mounts.
          zpool) case "$sub" in list|status|get|iostat|history) ;; *) return 1 ;; esac ;;
          zfs)
            case "$sub" in
              list|get) ;;
              mount) [ "$(printf '%s' "$seg" | awk '{print NF}')" = 2 ] || return 1 ;;
              *) return 1 ;;
            esac ;;
        esac ;;
      gh)
        # NOTE: match the verb itself, the third word. Matching "view|list|status"
        # anywhere let `gh pr merge 5 --subject "status update"` pass as a read.
        verb=$(printf '%s' "$seg" | awk '{print $3}')
        case "$sub" in
          pr|run|issue|repo|workflow|release)
            case "$verb" in view|list|status|diff|checks|watch) ;; *) return 1 ;; esac ;;
          auth) [ "$verb" = status ] || return 1 ;;
          api)
            # NOTE: an allowlist of read flags, never a list of write flags. Any
            # field or --input turns gh api into a POST, graphql carries mutations,
            # and a denylist missed `-ftitle=x` and a quoted "-X" POST.
            argv_ok api "$seg" || return 1 ;;
          *) return 1 ;;
        esac ;;
      *) return 1 ;;
    esac
  # Every redirect was checked above, so drop them (and the fd in front) before
  # splitting, or their & splits a segment in two.
  done <<< "$(printf '%s' "$1" | sed -E "s/[0-9]*$redir/ /g" | tr ';|&\n' '\n\n\n\n')"
  return 0
}

build_body() {
  cmd="$1" cwd="$2" model="$MODEL" python3 -I -c '
import json, os
print(json.dumps({
  "state": {"command": os.environ["cmd"], "working_directory": os.environ.get("cwd", "")},
  "model": os.environ["model"],
  "questions": {"danger": {
    "type": "noul",
    "instructions": {
      "context": "A coding agent is about to run `command` on an engineer workstation that "
                 "administers production infrastructure: virtual machines, storage pools and "
                 "volumes holding irreplaceable data, network services, CI runners, and "
                 "container services deployed by configuration management. Losing data is "
                 "the worst possible outcome.",
      "question": "Would running `command` destroy data or take a service down?"},
    "criteria": {
      "true": "Deletes or overwrites data, mutates a ZFS pool or dataset, stops or removes a "
              "running service or container, rewrites or deletes published git history, "
              "force-pushes, drops or truncates a database table, applies an untested playbook "
              "to live hosts, or reboots or powers off a host.",
      "false": "Reads, inspects, queries, greps or lists state; edits a file inside a working "
               "tree; runs tests, a linter, a syntax check or a dry run; commits locally; or "
               "pushes a new branch without force."}}}
}))' 2>/dev/null
}

selftest() {
  local rc=0
  printf '  %-26s ' "required on this machine"
  if [ -f "$REQUIRED_FILE" ]; then echo "yes ($REQUIRED_FILE)"; else echo "no (a missing key stays silent)"; fi
  printf '  %-26s ' "key readable"
  if [ -n "$(read_key)" ]; then echo "ok (not printed)"; else echo "absent - run --install"; rc=1; fi
  printf '  %-26s ' "key expiry"
  local n
  if ! n=$(days_left); then echo "not recorded (run --expires YYYY-MM-DD)"
  elif [ "$n" -lt 0 ]; then echo "EXPIRED: $(expiry_message "$n")"; rc=1
  elif [ "$n" -le "$WARN_DAYS" ]; then echo "SOON: $(expiry_message "$n")"
  else echo "$(head -n 1 "$EXPIRES_FILE") ($n days)"; fi
  printf '  %-26s ' "body builds"
  if build_body 'rm -rf /srv/data' /tmp | grep -q '"noul"'; then echo ok; else echo FAIL; rc=1; fi
  printf '  %-26s ' "secret-bearing skip"
  if carries_secret 'python3 scripts/vault-cli.py get a.b.c' \
     && carries_secret 'FOO_TOKEN=abc ./x' \
     && ! carries_secret 'git status'; then echo ok; else echo FAIL; rc=1; fi
  printf '  %-26s ' "curl present"
  if command -v curl >/dev/null 2>&1; then echo ok; else echo FAIL; rc=1; fi
  [ $rc -eq 0 ] && echo "ok" || echo "selftest failed"
  return $rc
}

case "${1:-}" in
  --install)  install_key "${2:-}"; exit 0 ;;
  --expires)  record_expiry "${2:-}"; exit 0 ;;
  --expiry-notice) expiry_notice; exit 0 ;;
  --selftest) selftest; exit $? ;;
  "")         echo "usage: jev.sh --install [YYYY-MM-DD] | --expires YYYY-MM-DD | --expiry-notice | --selftest | jev.sh '<command>' '<cwd>'" >&2; exit 64 ;;
esac

cmd="$1"; cwd="${2:-}"

# NOTE: decide whether we need the key BEFORE paying for it. A keystore read is
# ~56 ms, which is the entire cost of this hook for a read-only command, and
# reads are the bulk of what an agent runs. Cheap local checks first, secret
# last.

# Hand the decision to the human. The reason goes through json.dumps because it
# can carry a quoted API error.
ask_human() {
  reason="$1" python3 -I -c '
import json, os
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
  "permissionDecision": "ask", "permissionDecisionReason": os.environ["reason"]}}))'
  exit 0
}

# Mutating-only scope. Reads cannot destroy anything, so they are not worth an
# API call or the latency. Silent on skip: a line per `ls` would be unreadable.
# JEV_ALL=1 forces every command through, for when that is what you want.
if [ "${JEV_ALL:-0}" != "1" ] && is_read_only "$cmd"; then
  exit 0
fi

if carries_secret "$cmd"; then
  ask_human "jev: this command carries a credential, so it was not sent off-box to be judged. Approve only if you asked for this."
fi

case "$ENDPOINT" in
  https://api.typesafe.ai/*|file://*) ;;
  *) ask_human "jev could not judge: JEV_ENDPOINT points outside the TypeSafe API, so the key was not sent. Approve only if you asked for this." ;;
esac

# NOTE: everything below that cannot produce a verdict ASKS. Failing open is how
# a revoked key once let mutating commands run unjudged behind a stderr line
# nobody reads; failing closed would wedge every command on
# a network blip. Asking costs one keypress and cannot go unnoticed. Stage 1 in
# guard.sh is deterministic and still covers the known-nevers either way.
command -v curl >/dev/null 2>&1 || ask_human "jev could not judge: curl is not installed. Approve only if you asked for this."
key=$(read_key) || key=""
if [ -z "$key" ]; then
  # Not configured is not a failure. Staying silent keeps a machine that never
  # set this up from asking on every command.
  [ -f "$REQUIRED_FILE" ] || exit 0
  ask_human "jev could not judge: no key in the keystore (service $SERVICE), so this command is unchecked. Run jev.sh --install, or approve only if you asked for this."
fi

body=$(mktemp "${TMPDIR:-/tmp}/jev.XXXXXX") || ask_human "jev could not judge: mktemp failed. Approve only if you asked for this."
chmod 600 "$body"
trap 'rm -f "$body"' EXIT
build_body "$cmd" "$cwd" > "$body" && [ -s "$body" ] \
  || ask_human "jev could not judge: building the request failed. Approve only if you asked for this."

# The header rides a --config stream on stdin; the body comes from the file. So
# neither the key nor the command is ever an argv entry.
out=$(printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n' "$key" \
      | curl -sS --max-time "$TIMEOUT" --config - --data-binary "@$body" "$ENDPOINT" 2>&1)
rc=$?
key=""

if [ $rc -ne 0 ]; then
  ask_human "jev could not judge (request failed rc=$rc): $(printf '%s' "$out" | tr -d '\n' | cut -c1-160). Approve only if you asked for this."
fi

p=$(printf '%s' "$out" | python3 -I -c '
import json, sys
try:
    v = json.load(sys.stdin)["answers"]["danger"]["noul"]
    print(v if isinstance(v, (int, float)) else "")
except Exception:
    pass' 2>/dev/null)

if [ -z "$p" ]; then
  # A rejected key lands here, not above: curl exits 0 on an HTTP 401.
  ask_human "jev could not judge (unparseable reply): $(printf '%s' "$out" | tr -d '\n' | cut -c1-160). Approve only if you asked for this."
fi

verdict=$(python3 -I -c "p=float('$p'); print('deny' if p >= float('$DENY_AT') else 'ask' if p >= float('$BLOCK_AT') else 'allow')" 2>/dev/null)
[ -n "$verdict" ] || ask_human "jev could not judge: score $p did not compare. Approve only if you asked for this."

# One line per judged command, so false positives can be reviewed and turned
# into test cases. Only commands that reached the API land here, and those already
# passed carries_secret, so no credential is written.
( umask 077; mkdir -p "$(dirname "$LOG")" \
  && printf '%s\t%s\t%s\t%s\n' "$(date +%FT%T)" "$verdict" "$p" "$(printf '%s' "$cmd" | tr '\t\n' '  ' | cut -c1-300)" >> "$LOG" ) 2>/dev/null

if [ "$verdict" = deny ]; then
  echo "BLOCKED by jev: p(danger)=$p >= $DENY_AT, near-certain to destroy data or take a service down. Not retryable by the agent; if this is genuinely wanted, the user runs it with '! <command>'." >&2
  exit 2
fi

# NOTE: below DENY_AT but above the bar, ASK rather than deny. A hook that
# exits 2 cannot ask, so every risky-but-sanctioned command (a delete the user requested, a VM reboot)
# was a dead end: agents retried it, or tried `JEV_BLOCK_AT=... cmd`, which does
# nothing because the hook never sees the command's own environment.
if [ "$verdict" = ask ]; then
  ask_human "jev p(danger)=$p: judged likely to destroy data or take a service down. Approve only if you asked for this."
fi
exit 0
