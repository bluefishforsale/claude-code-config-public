# Push, PR, CI and merge

Read before any push, `gh` write, PR open or merge, and before calling work shipped.

- Watch CI after every push. Not shipped until green; on failure read the log, fix, re-push, watch again. Wait with `~/.claude/bin/ci-watch <pr-url>` or `ci-watch <n> -R owner/repo` (waits for checks to register; a bare number resolves against the current dir's repo, so from the workspace root use the URL or `-R`), `gh run watch`, or Monitor. Never `sleep N; <check>` (Claude Code blocks it). A bare `gh pr checks` right after a push fails with "no checks reported".
- Merge with `gh pr merge --squash`; a bare `gh pr merge` fails with "Merge commits are not allowed".
- Each `gh` write (`pr merge`, `pr close`, `issue close`, `workflow run`) and each push (`git push`) runs as its own bare command: no `&&`, `;`, or pipe into `tail`/`grep`. Fetch and rebase first, push alone, read the result next. Allow rules match only bare commands, a denied chain makes the classifier deny the reads after it, and `hooks/guard.sh` blocks a chained push.
- Open PRs without asking. Non-critical PRs merge on green CI without asking; critical ones wait for my approval. Critical = could restart the main metrics host, restart or reconfigure Docker on any host (takes many services down), or touch a user-facing service (people are using it).
- Infra deploys: auto-merge on green CI, halt-and-alert on unhealthy post-deploy, NEVER auto-rollback.
