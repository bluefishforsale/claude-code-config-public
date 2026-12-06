---
description: Park a side quest as a <root-repo> issue linked to the current issue, then go back to work.
argument-hint: <description>
---

# /park $ARGUMENTS

Park what came up, without discussing it, then go back to the current issue.

1. The current issue is the latest `issue-first: active <owner/repo>#<n>` marker you
   printed this session. If there is none, write "Parked from: no active issue".
2. File it in the coordination repo, never in the work repo and never in a public repo,
   with a `repo:<name>` label for the repo the parked work would happen in (the work
   repo's GitHub name; `<root-repo>` for root's own scripts and commands):
   ```
   gh issue create --repo <github-owner>/<root-repo> --label parked --label repo:<name> \
     --title "<short imperative title>" \
     --body "<what came up, what is known, which repo it touches>

   Parked from <owner/repo>#<n>."
   ```
   If the `repo:<name>` label doesn't exist yet, create it
   (`gh label create repo:<name> --repo <github-owner>/<root-repo> --color 1D76DB --description "Work lives in <github-owner>/<name>"`)
   and retry. The `<owner/repo>#<n>` reference puts a link on the current issue's
   timeline, so don't also comment there. No secrets, keys or credentials in the text.
3. Say one line, `🅿️ parked: <url>`, remember the URL for `/handoff`, and resume the
   current issue in the same turn.
