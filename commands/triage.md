---
description: List open parked and blocked issues across <github-owner> repos for the daily sort.
---

# /triage

Read-only. List them and let me sort; don't change any issue until I say so.

1. Run both calls. Issues live in <root-repo> now, but the search stays owner-wide
   so a straggler left in a work repo still shows up:
   - `gh search issues --owner <github-owner> --state open --label parked --limit 100 --json repository,number,title,labels,updatedAt,url`
   - `gh search issues --owner <github-owner> --state open --label blocked --limit 100 --json repository,number,title,labels,updatedAt,url`
2. Show two tables, oldest first: **🅿️ Parked** and **⛔ Blocked**, with columns
   `repo#n`, work repo (the `repo:<name>` label, or `?` if none), title, and age in days
   since update. For each blocked issue, say what it waits on in one phrase, taken from
   its body or its newest `~/.handoff/<work-repo>/issue-<n>-*.md`.
3. End with one ❓ line asking me which to promote to real work, close, or leave.
