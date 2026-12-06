#!/usr/bin/env bash
# Stop hook for issue-first mode. Once /work has printed the active-issue marker,
# a turn may not end while that issue's worktree has a commit newer than its local
# handoff (~/.handoff/<repo>/issue-<n>-*.md). Strict: stop_hook_active is ignored,
# and Claude Code's 8-consecutive-block cap is the backstop.
# NOTE: every path that can't read its input exits 0. A hook that blocks on its
# own breakage traps the user in the session.
# NOTE: PATH is fixed to root-owned dirs before anything runs. The inherited one
# leads with user-writable dirs (~/.local/bin, /opt/homebrew/bin, a world-writable
# /usr/local/bin), so a fake stat there reported a root-owned marker and forged
# the break-glass, and a fake jq or git there could disarm the whole check.
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERLLIB PERL5OPT PERL5DB
input=$(cat)

# Break-glass for the user: a root-owned marker disables the check until it is
# 4h old. It used to be a file under ~/.claude/state, which the agent's own user
# could write, and five rounds of guard patterns failed to keep agents off it
# (<root-repo>#277). Agents here have no sudo, so a marker only root can
# create is one they cannot forge.
# NOTE: every link in the chain is checked with lstat: the dir and its parent
# root-owned and not group- or world-writable, the marker a plain root-owned
# file, not a symlink. A user-writable parent would let an agent swap the dir
# for a link to some other root-owned dir; a user-owned marker is just a touch.
# The OS comes from bash's own $OSTYPE and the parent dir is spelled out, so
# the only binaries on this path are /usr/bin/stat and /bin/date by full name.
case "$OSTYPE" in
  darwin*) bg_parent=/var/db ;;
  *)       bg_parent=/var/lib ;;
esac
bg_dir=$bg_parent/claude-breakglass
breakglass="$bg_dir/issue-first"
bg_stat() { # path -> "uid perms mtime", without following a symlink
  case "$OSTYPE" in
    darwin*) /usr/bin/stat -f '%u %Sp %m' "$1" ;;
    *)       /usr/bin/stat -c '%u %A %Y' "$1" ;;
  esac 2>/dev/null
}
bg_root_dir() { # path -> ok if a root-owned dir nobody but root can write
  local uid perms
  read -r uid perms _ <<< "$(bg_stat "$1")"
  [ "$uid" = 0 ] && [ "${perms:0:1}" = d ] && [ "${perms:5:1}" != w ] && [ "${perms:8:1}" != w ]
}
bg_honoured() {
  local uid perms mtime now
  bg_root_dir "$bg_parent" && bg_root_dir "$bg_dir" || return 1
  read -r uid perms mtime <<< "$(bg_stat "$breakglass")"
  [ "$uid" = 0 ] && [ "${perms:0:1}" = - ] && [ -n "$mtime" ] || return 1
  now=$(/bin/date +%s)
  [ "$mtime" -ge $((now - 14400)) ] && [ "$mtime" -le $((now + 300)) ]
}
bg_honoured && exit 0

transcript=$(printf '%s' "$input" | jq -r '.transcript_path // empty' 2>/dev/null)
[ -f "$transcript" ] || exit 0

# Only the assistant's own Bash calls count, so a marker quoted in a prompt or a
# file read can't arm the check. Latest marker wins when a session switches issues.
# NOTE: reply text is not reliably written to the transcript (issue #7), so /work
# echoes the marker through Bash; reading text here would silently disarm the hook.
marker=$(grep -F 'issue-first: active ' "$transcript" 2>/dev/null \
  | jq -r 'select(.type=="assistant") | .message.content[]? | select(.type=="tool_use" and .name=="Bash") | .input.command // empty' 2>/dev/null \
  | grep -oE "issue-first: active [A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+ worktree=[^[:space:]\`\"']+" \
  | tail -n 1)
[ -n "$marker" ] || exit 0

ref=${marker#issue-first: active }; ref=${ref%% *}      # owner/name#n
num=${ref##*#}; name=${ref%#*}; name=${name##*/}
wt=${marker##*worktree=}
[ -d "$wt" ] || exit 0
# Issues live in <root-repo>, but the note sits under the repo the work
# is in (<root-repo>#224), so its dir comes from the worktree's origin.
if url=$(git -C "$wt" remote get-url origin 2>/dev/null); then
  name=${url%.git}; name=${name##*[/:]}
fi

# Only commits the branch adds count; a fresh branch has nothing to hand off.
base=""
for b in origin/HEAD origin/main origin/master; do
  git -C "$wt" rev-parse -q --verify "$b" >/dev/null 2>&1 && { base=$b; break; }
done
[ -n "$base" ] || exit 0
last_commit=$(git -C "$wt" log -1 --format=%ct "$base..HEAD" 2>/dev/null) || exit 0
[ -n "$last_commit" ] || exit 0

handoff=$(ls -t "$HOME/.handoff/$name/issue-$num-"*.md 2>/dev/null | head -n 1)
if [ -n "$handoff" ]; then
  handoff_at=$(date -r "$handoff" +%s 2>/dev/null) || exit 0
  [ "$handoff_at" -ge "$last_commit" ] && exit 0
fi

reason="issue-first: $ref has commits newer than its handoff (~/.handoff/$name/issue-$num-*.md). Run /handoff before ending the turn. Break-glass is the user's call, not yours: they run ! sudo touch $breakglass, and you cannot."
jq -cn --arg r "$reason" '{decision:"block", reason:$r}'
exit 0
