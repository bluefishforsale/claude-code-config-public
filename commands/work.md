---
description: Pick up one GitHub issue (worktree, branch, labels, prior handoffs) and state its scope.
argument-hint: <issue# | owner/repo#n | issue URL>
---

# /work $ARGUMENTS

Issue-first mode: this session works this one issue. Rules: read `~/.claude/prompts/issue-first.md` first.

Issues live in `<github-owner>/<root-repo>` (the issue repo below); the work happens
in the repo its `repo:<name>` label names (the work repo).

1. **Resolve the issue.** A bare number is a <root-repo> issue. `owner/repo#n` or a
   URL names the repo; an issue that is still in a work repo is read there, and that repo
   is also its work repo. Read it:
   `gh issue view <n> --repo <issue repo> --json number,title,body,labels,state,comments`.
   If it's closed, stop and tell me.
2. **Find the work repo.** The `repo:<name>` label names it. No such label: if the issue
   is in a work repo, use that; otherwise ask me which repo and add the label once I say.
   Several `repo:` labels: ask which one this session works, unless the body makes it
   plain. The checkout is the repo's dir under `~/Projects/<github-owner>/` (the dir
   can differ from the GitHub name). `<config-repo>` is
   `~/.claude`, `<opencode-repo>` is `~/.config/opencode`, `<bin-repo>` is `~/bin`, and `<root-repo>` is
   `~/Projects/<github-owner>` itself. All git here runs as
   `git -C <checkout> <verb>`, from the workspace root, where
   `<checkout>` is `.`, the repo dir (`<infra-repo>`), or `~/.claude`, `~/.config/opencode`,
   `~/bin`. Run `git -C <checkout> fetch origin`.
3. **Branch and worktree**, in the work repo. Branch `issue-<n>-<slug>`, slug = 2 to 4
   kebab words from the title. Check `git -C <checkout> worktree list` for
   an `issue-<n>-` worktree and reuse it if there is one: `git -C
   <worktree> rebase origin/<default>` if it isn't pushed yet, `merge origin/<default>`
   if it is. Otherwise `git -C <checkout> worktree add
   .worktrees/<branch> <branch>` if the branch exists locally or on origin, else
   `git -C <checkout> worktree add .worktrees/<branch> -b <branch>
   origin/<default>`. Add `.worktrees/` to `.git/info/exclude` when it isn't
   ignored yet.
4. **Prior handoffs.** Read `~/.handoff/<work-repo-name>/issue-<n>-*.md` if it exists
   (`<work-repo-name>` = the work repo's GitHub name). The newest session section's "Next"
   is where to start.
5. **Label** the issue, in the issue repo:
   `gh issue edit <n> --repo <issue repo> --add-label in-progress`. If the label is
   missing, create it (`gh label create in-progress --repo <issue repo> --color 0e8a16`)
   and retry. Leave `blocked` as it is; only I clear a block.
6. **Mark** the session with its own Bash call, absolute path. The Stop hook reads
   this from the Bash call, not from reply text, because reply text doesn't reliably
   reach the transcript. It finds the handoff dir from the worktree's origin:
   `echo 'issue-first: active <issue repo>#<n> worktree=<absolute worktree path>'`
7. **Report**, then start work:
   - The issue as `<issue repo>#<n>: <title>`, and the work repo.
   - Scope in one or two lines, taken from the issue. Stick to it.
   - The prior handoff's next step, if there is one.
   - PRs from this session close it with `Closes <issue repo>#<n>`, never a bare `#n`.
