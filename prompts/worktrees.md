# Branches and worktrees

Read before creating a branch or worktree, rebasing or merging upstream, or changing `~/.claude` or `~/.config/opencode`.

- Every agent gets its own `git worktree` + branch, always. Nobody waits on or commits to a shared checkout another agent may switch.
- Worktrees live at `<repo>/.worktrees/<branch-slug>`, never as siblings (`~/Projects/<github-owner>/<infra-repo>-foo` is wrong; siblings once buried the project dir under 130+ clones). Before the first one, make sure `.worktrees/` is ignored (the repo's ignore file, else `.git/info/exclude`).
- Live config (`~/.claude`, `~/.config/opencode`): that checkout is what runs, so keep it on `main`, clean, never edited in place. Change it in `<repo>/.worktrees/<branch>`, test hooks and evals from the worktree (run the evals under `<worktree>/evals/`), land via PR, then go live with `git -C ~/.claude pull --ff-only` (or `~/.config/opencode`).
- Never assume a worktree is current. Fetch before branching or reasoning about the tree, and re-fetch before concluding anything from a grep: a stale tree makes an absence look like a fact. Rebase on fresh upstream before the FIRST push; after that, merge `origin/<base>` and push normally, since the guard blocks `--force-with-lease`.
