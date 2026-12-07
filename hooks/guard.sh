#!/usr/bin/env bash
# PreToolUse (Bash) hook: enforce the documented "never" rules that were previously
# only prose in CLAUDE.md. exit 2 blocks the tool call and feeds the reason back.
# NOTE: PATH is pinned to root-owned dirs. The inherited one leads with
# user-writable dirs (~/.local/bin, /opt/homebrew/bin, a world-writable
# /usr/local/bin), and a fake jq, perl or grep there would make every rule
# below read nothing and permit everything (<root-repo>#279).
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERLLIB PERL5OPT PERL5DB
input=$(cat)
tool=$(printf '%s' "$input" | jq -r '.tool_name // empty' 2>/dev/null)
[ "$tool" = "Bash" ] || exit 0
cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null)
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)
[ -n "$cmd" ] || exit 0

# Separators inside a quoted string are text, not command boundaries. Rules that
# split the command into segments run it through this first, so an rg pattern
# like 'a|git push x :y' stays one segment headed by rg. The quoted text is
# kept, only its ; | & and newlines are masked, so a quoted argument such as
# "--force" is still seen by the rule that looks for it. mask-quoted.pl holds
# the quoting rules and the cases where it refuses to mask.
#
# NOTE: fall back to the raw command if perl or the script is missing or prints
# nothing. An empty result here would give every loop below nothing to read,
# and the guard would permit everything while still looking present.
MASK="$(dirname "${BASH_SOURCE[0]}")/mask-quoted.pl"
mask_quoted() {
  local raw masked
  raw=$(cat)
  masked=$(printf '%s' "$raw" | perl "$MASK" 2>/dev/null)
  if [ -n "$masked" ]; then printf '%s' "$masked"; else printf '%s' "$raw"; fi
}

# Every word the shell will run as a program must be plain text, so the rules
# below, which read text, see the program that actually runs. ShellWords.pm has
# the rule and the four review rounds behind it.
# NOTE: fail closed. If perl or the helper fails, every command is blocked.
PLAIN="$(dirname "${BASH_SOURCE[0]}")/plain-words.pl"
why=$(printf '%s' "$cmd" | perl "$PLAIN" 2>/dev/null) || why="could not be checked: plain-words.pl failed to run"
if [ -n "$why" ]; then
  echo "BLOCKED: $why. Write the command plainly: each program name, and every word after sudo, env, xargs, timeout, eval and the like, as plain text with no \$, quotes, globs, braces, backticks or substitutions in it, and a bash -c script as one quoted string." >&2
  exit 2
fi

# is this a publishing action (push / PR create-merge-ready)?
is_publish() { printf '%s' "$cmd" | grep -qE '\bgit([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--?[^[:space:]]+))*[[:space:]]+push\b|\bgh +pr +(create|merge|ready)\b'; }

# does it target the UPSTREAM_PROJECT upstream (repo <user> does not own)?
# check only the actual target — an explicit `gh --repo X` / `-R X` value and the
# origin of every dir the command runs git in (cwd, `git -C <dir>`) — NOT the
# whole command (a commit message mentioning UPSTREAM_PROJECT must not
# trip this). Reading only --repo and the cwd let `gh pr create -R <upstream>`
# and `git -C <upstream> push` through (<root-repo>#401).
repo_flag=$(printf '%s' "$cmd" | grep -oE '(^|[[:space:]])(--repo|-R)[= ]+[^ ]+')
origin=$(git -C "$cwd" remote get-url origin 2>/dev/null)
while IFS= read -r _d; do
  [ -n "$_d" ] || continue
  case "$_d" in /*) ;; '~'/*) _d="$HOME/${_d#\~/}" ;; *) _d="$cwd/$_d" ;; esac
  origin+=$'\n'$(git -C "$_d" remote get-url origin 2>/dev/null)
done <<< "$(printf '%s' "$cmd" | grep -oE '(^|[[:space:]])-C[[:space:]]+[^[:space:]]+' | sed -E 's/^.*[[:space:]]//')"
targets_upstream() {
  printf '%s\n%s' "$repo_flag" "$origin" | grep -qiE 'example-org/UPSTREAM_PROJECT|UPSTREAM[_-]PROJECT'
}

if is_publish && targets_upstream; then
  echo "BLOCKED: UPSTREAM_PROJECT (example-org upstream) has a higher bar — never auto-push or open PRs. Every PR is hand-reviewed by <user> with a human-written commit message. Do local edits/analysis only." >&2
  exit 2
fi

# Rewriting or deleting a published branch is confirm-first, and a hook cannot
# ask, so it blocks. --force-with-lease is NOT an exemption: the lease only stops
# you clobbering someone ELSE's push, it still rewrites shared history under an
# open PR, orphaning review comments and every already-fetched copy. Append-only
# alternatives: `git merge origin/<base>` then a plain push, or `git revert`. A
# duplicate commit after an upstream squash-merge needs no rebase at all.
#
# NOTE: match and scan ONE SEGMENT at a time, never the whole command. Matching
# `git push` anywhere and then hunting flags anywhere else means a command that
# merely quotes "&& git push --force" trips on an unrelated `:ref` three lines
# later. A guard that false-positives gets turned off, which is worse than no
# guard at all. Ceiling: a push inside $(...) or behind an alias is not seen.
# Splitting on a | inside quotes did exactly that: three sessions in one week had
# a read-only `rg 'a|git push \* :\*' settings.json` blocked as a branch delete.
#
# NOTE: the loop body must exit the SCRIPT, so feed it with a here-string, not a
# pipe. `tr ... | while` runs the body in a subshell where `exit 2` only ends the
# subshell, the script then falls through to `exit 0`, and the guard silently
# permits every force-push while still looking present.
while IFS= read -r seg; do
  printf '%s' "$seg" | grep -qE '^[[:space:]]*git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--?[^[:space:]]+))*[[:space:]]+push([[:space:]]|$)' || continue
  # NOTE: judge the words git will see, not the text. The shell drops quotes and
  # backslashes ('--force', --for""ce), git reads a short cluster (-uf is -u -f)
  # and any unambiguous prefix of a long option (--force-with-l). Each of those
  # slipped past a regex on the text (<root-repo>#401). -o takes a value,
  # so a cluster stops reading flags at the o.
  args=$(printf '%s' "$seg" | sed -E 's/^.*[[:space:]]push([[:space:]]|$)/ /' | tr -d "\"'\\\\")
  verb=""
  set -f
  for w in $args; do
    case "$w" in
      --?*)
        n=${w#--}; n=${n%%=*}
        for name in force force-with-lease force-if-includes mirror delete prune; do
          case "$name" in "$n"*)
            case "$name" in force*) verb="force-push" ;; mirror) verb="mirror push" ;; *) verb="branch delete (--$name)" ;; esac ;;
          esac
        done ;;
      -?*)
        cl=${w#-}; cl=${cl%%o*}
        case "$cl" in *f*) verb="force-push" ;; *d*) verb="branch delete" ;; esac ;;
      +?*) verb="force-push (+refspec)" ;;
      :?*) verb="branch delete (:refspec)" ;;
    esac
  done
  set +f
  if [ -n "$verb" ]; then
    echo "BLOCKED: $verb. Rewriting or deleting a published branch is confirm-first (CLAUDE.md lists it alongside rm -rf), and --force-with-lease is not an exemption -- it still rewrites shared history under an open PR. Use an append-only path: 'git merge origin/<base>' then a normal push, or 'git revert'. After an upstream squash-merge a duplicate commit needs no rebase. If this is genuinely break-glass, ask <user> and let them run it themselves with '! <command>'." >&2
    exit 2
  fi
done <<< "$(printf '%s' "$cmd" | mask_quoted | tr ';|&' '\n' | sed -E 's/^[[:space:]]*cd[[:space:]]+[^[:space:]]+[[:space:]]+//')"

# A push runs as its own command. The allow rules for push match one bare
# command, so `git fetch && git rebase origin/master && git push ... | tail -3`
# is denied whole, and in auto mode that denial takes down the reads queued
# behind it (4 sessions in the week of 2026-11-11). Blocking here turns a vague
# permission denial into an instruction the agent can act on.
# A leading `cd <dir>` and a bare fd redirect (2>&1) are not chaining. Anything
# else sharing the command line is: && ; | or a second line.
#
# NOTE: separators inside quotes are masked before splitting, so a push that
# is only text (a commit message, an rg pattern holding `a|git push`) is not
# judged. Ceiling: a heredoc body is not quoted, so a line in one that starts
# with `git push` still counts. Fails closed, and the hint says what to do.
if printf '%s' "$cmd" | grep -q 'push'; then
  bare=$(printf '%s' "$cmd" | mask_quoted | sed -E 's/[0-9]*>&[0-9-]+//g')
  pushes=0; others=0
  while IFS= read -r seg; do
    [[ "$seg" =~ ^[[:space:]]*$ ]] && continue
    if printf '%s' "$seg" | grep -qE '^[[:space:]]*git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--?[^[:space:]]+))*[[:space:]]+push([[:space:]]|$)'; then
      pushes=$((pushes + 1))
    elif ! printf '%s' "$seg" | grep -qE '^[[:space:]]*cd[[:space:]]+[^[:space:]]+[[:space:]]*$'; then
      others=$((others + 1))
    fi
  done <<< "$(printf '%s' "$bare" | tr ';|&' '\n')"
  if [ "$pushes" -gt 0 ] && [ "$others" -gt 0 ]; then
    echo "BLOCKED: git push chained with other commands. Run the push as its own bare command, with nothing before or after it: no &&, no ;, no pipe into tail or grep. Do the fetch and rebase first as separate calls, then 'git push' (or 'git push -u origin <branch>') alone, then read the result in the next call. The allow rules only match a bare push, and a denied chain takes the reads behind it down too." >&2
    exit 2
  fi
fi

# Commits and PRs carry <user>'s authorship only (CLAUDE.md). The harness keeps
# suggesting a Claude co-author trailer, so prose alone was not enough.
# Ceiling: a message read from a file (`-F msg.txt`) is not seen.
# NOTE: match the trailer's real shape (line start, an email) and the footer's
# link form, not the words. A bare-words match blocked this rule's own commit,
# whose message only described the trailer.
# The session link counts too. It ties a claude.ai session to the repo, which is
# the exposure the rule exists for, and the first cut of the pattern missed it.
if printf '%s' "$cmd" | grep -qE '(^|[;&|])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--?[^[:space:]]+))*[[:space:]]+commit|gh[[:space:]]+pr[[:space:]]+(create|edit))([[:space:]]|$)' \
   && printf '%s' "$cmd" | grep -qiE '^[[:space:]]*co-authored-by:[^<]*claude[^<]*<[^>]+@[^>]+>|generated with \[claude code\]|^[[:space:]]*claude-session:[[:space:]]*https?://|^[[:space:]]*https://claude\.ai/code/session_'; then
  echo "BLOCKED: Claude attribution in a commit or PR. commits and PRs carry <user>'s authorship only: drop the Co-Authored-By: Claude trailer, the Claude-Session trailer or session link, and any 'Generated with Claude Code' line, then rerun." >&2
  exit 2
fi

# The live ~/.claude checkout, and ~/.claude/state in it, hold the hooks' own
# switches: the issue-first break-glass is <user>'s call only, and
# jev-required makes Jev fail closed. claude-dir-guard.pl holds the why and the
# few command shapes allowed to touch it outside a worktree. <user>'s own
# `! touch ...` does not pass through this hook, and the Write and Edit tools
# are held off by a deny rule in settings.json.
# NOTE: no pre-filter. Every Bash command goes to the helper. A grep for
# claude|break in front of it was beaten by the same spellings the helper
# exists to see (cl\aude, cl''aude, .cl*de, .c{l,}aude), so it never ran.
# NOTE: fail closed. If perl or the helper fails, every command is blocked:
# a broken helper must not look like a passing one.
CLAUDEDIR="$(dirname "${BASH_SOURCE[0]}")/claude-dir-guard.pl"
why=$(printf '%s' "$cmd" | perl "$CLAUDEDIR" "$cwd" 2>/dev/null) || why="could not be checked: the ~/.claude guard (claude-dir-guard.pl) failed to run"
if [ -n "$why" ]; then
  echo "BLOCKED: this command $why. The live ~/.claude checkout and its state dir are <user>'s switches, never an agent's (~/.claude/prompts/issue-first.md and worktrees.md): work in ~/.claude/.worktrees/<branch>, and to end a turn run /handoff, or stop and tell <user> why it cannot end. Reads pass as one plain cat/ls/stat/rg/head/tail/wc/jq of a literal path; upkeep passes as git -C ~/.claude pull --ff-only, fetch, status, worktree list or worktree add -b <b> ~/.claude/.worktrees/<b> origin/<base>." >&2
  exit 2
fi

# gh pr/issue --body-file (or -F) reads any local file into a PR on GitHub,
# so a prompt-injected agent could publish an .envrc or a key as a PR body. An ask
# rule guarded it and prompted on every PR, so this checks the path instead: a
# body file in a session scratchpad passes, anything else is blocked.
# pr-body-file.pl resolves ~, .., relative paths and symlinks before judging.
# `gh pr create --template/-T` and `gh pr|issue create --recover` also take a
# file and are refused outright, and `--attach` uploads one, so it is held to
# the scratchpad like a body file; the helper says why.
# NOTE: the helper runs on every command. Each regex pre-filter in front of it
# was walked past: quoting the flag ("-T" x), a continuation, "g"h, \gh, a
# newline gluing the word to the one before it, and finally a command word the
# text never spells ($'\x67h', ${G}h, $(printf gh), backticks). The helper
# reads words the way the shell does, finds gh at any position, and refuses a
# pr/issue command whose words it cannot resolve.
# NOTE: fail closed. If perl or the helper is missing or errors, every command
# is blocked rather than waved through.
PRBODY="$(dirname "${BASH_SOURCE[0]}")/pr-body-file.pl"
bad=$(printf '%s' "$cmd" | perl "$PRBODY" "$cwd" 2>/dev/null) || bad="(could not check the body file)"
if [ -n "$bad" ]; then
  echo "BLOCKED: gh pr body file or --attach outside the session scratchpad, a pr create --template or --recover, or a pr/issue command with a shell expansion the guard cannot resolve: $(printf '%s' "$bad" | tr '\n' ' '). A body file is published to GitHub as-is, so it must be one written for the PR. Write the body to the scratchpad directory (it is under /tmp/claude-$(id -u)/.../scratchpad/) and pass that path, with no \$, \${}, \$() or backticks in the gh command." >&2
  exit 2
fi

# Raw `gh api` (reads included) and an fd that runs a command are denied: every
# GitHub API call and every fd exec goes through a wrapper script
# (<root-repo>#320). Globs
# could not hold this line (#291, #292), so flag-ask.pl reads the words the way
# the shell does. What it cannot settle (a gh alias, an unreadable word) asks.
# A jq filter that reads the environment (env, $ENV) or that the guard cannot
# read (-f, import, an expansion) asks too; root settings.json held that as a
# glob that also prompted on keys like .app_environment (#276).
# gh --jq (gojq) and yq expressions get the same check (#484). An rg that may
# read a gitignored file (a named path or dir git ignores, a positive glob,
# -u, --no-ignore*) asks: `Bash(rg *)` is allowed and its ask globs missed
# all but -u and --no-ignore (#275).
# NOTE: this decides before Jev. Jev allows what it scores safe, and with no
# key on a machine it allows everything.
# NOTE: fail closed to an ask. If perl or the helper fails, every command asks.
FLAGASK="$(dirname "${BASH_SOURCE[0]}")/flag-ask.pl"
hits=$(printf '%s' "$cmd" | perl "$FLAGASK" "$cwd" 2>/dev/null) || hits=$'ask\t(could not be checked: flag-ask.pl failed to run)'
denied=$(printf '%s\n' "$hits" | sed -n $'s/^deny\t//p')
if [ -n "$denied" ]; then
  echo "BLOCKED: raw gh api and fd -x/-X are denied, reads included: $(printf '%s' "$denied" | tr '\n' ' '). Use a wrapper script by absolute path, or a plain gh subcommand (gh pr, gh issue, gh run). If none covers the call, say so and add a subcommand in its own PR." >&2
  exit 2
fi
if [ -n "$hits" ]; then
  jq -n --arg r "may run gh api or fd exec, have jq, gh --jq or yq read the environment, or have rg read a gitignored file, cannot prove otherwise:$(printf '%s' "$hits" | sed $'s/^ask\t//' | tr '\n' ' ')" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
  exit 0
fi

# Stage 2: Jev judges what the deterministic rules above did not name. Kept in
# its own script because it is the only part that touches a secret and the only
# part that can fail from a network, and this file must stay trivially testable
# offline. It fails open on its own and says so, so no error handling here.
JEV="$(dirname "${BASH_SOURCE[0]}")/jev.sh"
if [ -x "$JEV" ]; then
  "$JEV" "$cmd" "$cwd" || exit $?
fi
exit 0
