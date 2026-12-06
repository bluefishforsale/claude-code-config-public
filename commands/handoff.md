---
description: Write the active issue's local handoff note and update its labels.
---

# /handoff

1. The active issue is the latest `issue-first: active <owner/repo>#<n> worktree=<path>`
   marker you printed this session. If there is none, say so and stop.
2. Commit any work in progress on the issue branch first, so the note describes
   committed state. Don't push unless the normal flow already calls for it.
3. Write the note **after** the last commit. The Stop hook compares the note's mtime to
   the branch's newest commit. Path: `~/.handoff/<work-repo-name>/issue-<n>-<slug>.md`,
   where `<work-repo-name>` = the GitHub name of the repo the worktree belongs to
   (`git -C <path> remote get-url origin`), not the issue repo, and `<slug>` = the branch
   slug. The Stop hook looks in the same place. One file per issue:
   - If the file is new, its first line is `# <owner/repo>#<n>: <title>`.
   - Add this session as a new section at the top, under the title:
     ```
     ## <YYYY-MM-DD HH:MM> session
     - Done: ...
     - Stopped at: branch, last commit sha, PR url if any
     - Next: the single next step
     - Parked: <root-repo> issue urls from this session
     - Defaults taken: decisions made without asking
     ```
   It stays local. Never post it to the issue, a PR, or any web page.
4. Labels on `<owner/repo>#<n>` (the issue repo, usually <root-repo>):
   - Merged or closed: `--remove-label in-progress`.
   - Blocked on another issue: `--add-label blocked --remove-label in-progress`.
   - Otherwise leave `in-progress` on.
5. One line back: the note's path and the label state.
