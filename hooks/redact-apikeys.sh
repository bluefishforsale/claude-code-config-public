#!/usr/bin/env bash
# PostToolUse hook: mask API keys in tool output before the model reads it.
# Some services log indexer URLs with the key in the query string, and an
# agent reading those logs (a log query script, docker logs, a file under the
# config dir) copies a live key into the transcript. Blocking the reads would
# take away the logs agents debug the services with, so the output is
# rewritten instead. It runs on every tool, since a key reaches the model just
# as well through WebFetch, a subagent's report, a background shell or an MCP
# tool. redact-apikeys.pl holds the patterns.
#
# NOTE: the grep is the fast path. Almost no tool output names an API key, and
# a grep over the payload costs a few ms where starting perl costs more, on
# every tool call of every session.
# NOTE: the gate is deliberately looser than the perl patterns, never a copy
# of them. A copy drifts: it took api%5Fkey and missed api%255Fkey, so perl
# never ran on a doubly encoded name. Anything with api, up to 16 characters
# and key passes the gate, and redact-apikeys.pl decides.
# Ceiling: this rewrites what the model is shown, not what the tool printed, so
# a key still reaches anything the command itself wrote to. A key that never
# appears next to an api-key name (a bare token in a log line) is not seen.
# NOTE: PATH is pinned to root-owned dirs, so a fake grep or perl in a
# user-writable dir on the inherited PATH can't wave a key through
# (<root-repo>#279).
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
unset PERL5LIB PERLLIB PERL5OPT PERL5DB
input=$(cat)
printf '%s' "$input" | grep -qiE 'api.{0,16}key' || exit 0
command -v perl >/dev/null || { echo "redact-apikeys: perl missing, output NOT masked" >&2; exit 2; }
printf '%s' "$input" | perl "$(dirname "${BASH_SOURCE[0]}")/redact-apikeys.pl"
