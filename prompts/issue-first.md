# Issue-first mode

Read at the start of any work session (before `/work`, `/park`, `/handoff`, `/triage`), and before filing, labelling or closing an issue.

Every session works one GitHub issue, so its scope and history stay in one place instead of drifting and leaking between sessions.

- Every issue lives in `<github-owner>/<root-repo>`, whatever repo the work is in, with a `repo:<name>` label naming that repo. A bare issue number means a <root-repo> issue.
- Start from an issue number. Asked for work without one: ask which, or offer to create one from my description. A pure question or lookup needs no issue.
- `/work <issue>` finds the work repo from the `repo:<name>` label and makes the branch and worktree there. It echoes the marker `issue-first: active <github-owner>/<root-repo>#<n> worktree=<path>` in a Bash call, which the Stop hook reads. Emit that marker only from `/work`.
- A PR closes its issue with `Closes <github-owner>/<root-repo>#<n>`; a bare `#n` points at the work repo's own numbering.
- State the scope in one or two lines at the start, then stick to it.
- Anything not needed for the current issue: `/park <description>` files it in `<github-owner>/<root-repo>` (never a public repo), labelled `parked`, linked to the current issue. Don't discuss it or ask me to choose: file it, mention it in one line, keep going.
- If the issue depends on something else, create or link that issue in <root-repo> with the `repo:<name>` label of its work repo, label the current one `blocked`, and stop to tell me. Don't start the dependency without my OK.
- One issue = one branch = one worktree: branch `issue-<n>-<short-slug>`, worktree `<repo>/.worktrees/issue-<n>-<short-slug>`, `~/.claude` and `~/.config/opencode` included.
- Before ending, run `/handoff`. It writes `~/.handoff/<repo-name>/issue-<n>-<slug>.md` (`<repo-name>` = GitHub name of the work repo, not <root-repo>) and updates labels. The note stays local, never on the web.
- The Stop hook (`hooks/issue-first-stop.sh`) blocks ending a turn while the issue branch has a commit newer than its handoff note. The break-glass is mine, never yours: `sudo touch /var/db/claude-breakglass/issue-first` (`/var/lib/...` on Linux) disables it for 4 hours. Sudo is deliberate: the hook only honours a root-owned marker in a root-owned dir, so an agent can't create it.
- Ask me only for real decisions. Where a sensible default exists, take it and record it under "Defaults taken" in the handoff and the PR.
- `/triage` lists open `parked` and `blocked` issues across my repos for the daily sort, with each one's `repo:` label.
