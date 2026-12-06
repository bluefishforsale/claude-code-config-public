---
name: github-pat
description: >
  Hand the user a pre-filled GitHub URL whenever a personal access token has to
  be created, rotated, or re-scoped. Use when a PAT is missing, 403s, lacks a
  permission or repo, or the user asks for a new token. Never tell them to click
  through the token form.
---

# github-pat

The user creates every GitHub PAT from a link Claude generates, never by
clicking through the form. A hand-made token easily misses a permission such as
`pull_requests=read`, and then every pull on a private repo 403s.

## Build the URL

Base: `https://github.com/settings/personal-access-tokens/new`

Query parameters (GitHub docs, "Pre-filling fine-grained personal access token
details using URL parameters"):

- `name`: 40 characters max, URL-encoded (`+` for spaces). Names must be unique
  per account, so add a date suffix (`<agent-repo>-2026-11`) for a
  replacement token; the old one stays until the new one is verified.
- `description`: 1024 characters max. Say what uses it and where it lives in the vault.
- `target_name`: the resource owner, a user or an org. Use `<github-owner>`.
- `expires_in`: a number of days from 1 to 366, or `none`. The default is `none` unless the user says otherwise.
- `<permission>=<read|write|admin>`, one parameter per permission, e.g.
  `contents=write&pull_requests=write&issues=write&workflows=write&actions=write`.
  `write` includes `read`. `metadata=read` is implied.

Before you pick permissions, work out what the consumer actually calls: grep its
`gh`, `git` and API uses. Missing one means a 403 later.

## What the URL cannot do

The URL cannot set repository access. Tell the user, in the same message, to
pick "All repositories" or the specific repos before they click Generate.

An existing token's scope cannot be changed by URL either. A new token is
usually the quicker route, then rotate it into the vault.

## After they generate it

Store the token in the vault from the clipboard. It never goes through chat:

```
cd ~/Projects/<github-owner>/<infra-repo>
pbpaste | uv run -q --with pyyaml python scripts/vault-cli.py rotate <key> -
```

Then commit the vault change and redeploy whatever reads the key.

Example (<agent-repo> token):

```
https://github.com/settings/personal-access-tokens/new?name=<agent-repo>-2026-11&description=<agent-repo>+PAT+(vault+<key>)&target_name=<github-owner>&expires_in=none&contents=write&pull_requests=write&issues=write&workflows=write&actions=write
```
