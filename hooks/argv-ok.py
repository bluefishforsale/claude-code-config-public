#!/usr/bin/env python3
# argv-ok.py <mode> <segment>: exit 0 only when the segment, split the way the
# shell would split it, is a read for that mode. Shared by jev.sh (a read skips
# the model) and flag-ask.pl (anything else asks a human), so a reader and the
# guard can never disagree on what counts as a read.
import re, shlex, sys

mode, s = sys.argv[1], sys.argv[2]
outside, state = [], None
for c in s:
    if state == "'":
        if c == "'":
            state = None
        continue
    if state == '"':
        if c == '"':
            state = None
        elif c in '$`\\':
            sys.exit(1)
        continue
    if c in "'\"":
        state = c
        continue
    outside.append(c)
u = "".join(outside)
if state or re.search(r"[$`\\*?\[\]()]", u) or re.search(r"\{[^}]*(,|\.\.)", u):
    sys.exit(1)
try:
    argv = shlex.split(s)
except ValueError:
    sys.exit(1)


def short_has(t, letters):
    return t.startswith("-") and not t.startswith("--") and any(c in letters for c in t[1:])


def long_hits(t, names):
    # getopt_long and git both accept any unambiguous prefix of a long option
    if not t.startswith("--") or len(t) < 3:
        return False
    n = t[2:].split("=", 1)[0]
    return any(name.startswith(n) for name in names)


def flag_rule(shorts="", longs=(), exact=()):
    for t in argv[1:]:
        # NOTE: `--` is not a safe place to stop scanning. For find it is just a
        # value (`find . -name -- -delete` still deletes), and for getopt tools it
        # can be an option's argument. Any `--` goes to Jev instead.
        if t == "--":
            sys.exit(1)
        if t in exact or short_has(t, shorts) or long_hits(t, longs):
            sys.exit(1)
    sys.exit(0)


def positionals():
    return [t for t in argv[1:] if not t.startswith("-")]


if mode == "main-apply":
    args, i = argv[2:], 0
    while i < len(args):
        t, v = args[i], None
        if t in ("--ref", "-r"):
            i += 1
            v = args[i] if i < len(args) else ""
        elif t.startswith("--ref="):
            v = t[len("--ref="):]
        elif t.startswith("-r") and len(t) > 2:
            v = t[2:]
        if v is not None and v != "master":
            sys.exit(1)
        i += 1
    sys.exit(0)

if mode == "api":
    VALUE = {"-H", "--header", "-q", "--jq", "-t", "--template", "--cache", "--hostname"}
    BARE = {"--paginate", "--slurp", "-i", "--include", "--silent", "--verbose"}
    args, i = argv[2:], 0
    while i < len(args):
        t = args[i]
        if not t.startswith("-"):
            if t in ("", "graphql"):
                sys.exit(1)
        elif t in ("-X", "--method"):
            i += 1
            if i >= len(args) or args[i].upper() != "GET":
                sys.exit(1)
        elif t.startswith("--method=") or t.startswith("-X"):
            if t.split("=", 1)[-1].removeprefix("-X").upper() != "GET":
                sys.exit(1)
        elif t in VALUE:
            # A value flag followed by a flag, or by nothing, is not the shape of a read.
            i += 1
            if i >= len(args) or args[i].startswith("-"):
                sys.exit(1)
        elif not (t.startswith("--") and "=" in t and t.split("=", 1)[0] in VALUE) and t not in BARE:
            sys.exit(1)
        i += 1
    sys.exit(0)

if mode == "find":
    flag_rule(exact={"-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0", "-fprintf", "-fls"})
if mode == "fd":
    # NOTE: clap reads a short cluster left to right and a value flag takes the
    # rest of it, so -tx is --type x (executables) and -ex is --extension x,
    # while -Hx and -xrm run a command (<root-repo>#276). A letter not in
    # VALUE keeps the scan going, so an unknown one can only over-match.
    VALUE = set("dEteSojcC")
    for t in argv[1:]:
        if t.startswith("-") and not t.startswith("--"):
            for c in t[1:]:
                if c in "xX":
                    sys.exit(1)
                if c in VALUE:
                    break
    flag_rule("", ("exec", "exec-batch"))
if mode == "rg":
    # --hostname-bin runs a program too (<root-repo>#440)
    flag_rule("", ("pre", "hostname-bin"))
if mode == "sort":
    flag_rule("o", ("output", "compress-program"))
if mode == "printf":
    flag_rule("v")
if mode == "tree":
    flag_rule("o")
if mode == "yq":
    flag_rule("is", ("inplace", "split-exp"))
if mode == "journalctl":
    flag_rule("", ("vacuum-size", "vacuum-time", "vacuum-files", "rotate", "flush", "sync",
                   "relinquish-var", "smart-relinquish-var", "setup-keys", "update-catalog"))
if mode == "dmesg":
    flag_rule("cCDEn", ("clear", "read-clear", "console-off", "console-on", "console-level"))
if mode == "git":
    # NOTE: branch and remote are reads only in their listing forms. Any other
    # argument creates, renames or deletes (git branch -D, git remote remove),
    # so only the listing flags pass and a name needs --list in front of it.
    sub, rest = (argv[1] if len(argv) > 1 else ""), argv[2:]
    if sub == "branch":
        LIST = {"-a", "-r", "-v", "-vv", "-l", "--all", "--remotes", "--verbose", "--list",
                "--show-current", "--no-color", "--no-column", "-i", "--ignore-case"}
        if any(t.startswith("-") and t not in LIST for t in rest):
            sys.exit(1)
        if any(not t.startswith("-") for t in rest) and not {"-l", "--list"} & set(rest):
            sys.exit(1)
    if sub == "remote":
        ok = rest in ([], ["-v"], ["--verbose"]) or (rest[:1] == ["get-url"] and len(rest) >= 2) \
            or (rest[:1] == ["show"] and all(not t.startswith("-") for t in rest[1:]))
        if not ok:
            sys.exit(1)
    # NOTE: judge the subcommand's own verb, argv[2]. Grepping the text for
    # "stash list" passed `git stash clear stash list` (<root-repo>#392).
    if sub == "stash" and rest[:1] not in (["list"], ["show"]):
        sys.exit(1)
    if sub == "worktree" and rest[:1] != ["list"]:
        sys.exit(1)
    if sub == "tag" and not (rest == [] or rest[0] in ("-l", "--list")):
        sys.exit(1)
    if sub == "config":
        # NOTE: a read needs a read action: --get and friends, or the get and
        # list subcommands. Scope and type flags only modify one; on their own
        # (`git config --global core.pager x`) the words after them are a set
        # (<root-repo>#440). With an action present git never sets.
        ACTION = {"--get", "--get-all", "--get-regexp", "--list", "-l", "--get-urlmatch"}
        READ = ACTION | {"--show-origin", "--show-scope", "--null", "-z", "--name-only", "--global",
                         "--system", "--local", "--includes", "--no-includes", "--type", "--bool",
                         "--int", "--path", "--default", "--all", "--regexp", "--value",
                         "--fixed-value", "--url", "--show-names"}
        flags = [t.split("=", 1)[0] for t in rest if t.startswith("-")]
        if any(f not in READ for f in flags):
            sys.exit(1)
        if not (rest[:1] in (["get"], ["list"]) or any(f in ACTION for f in flags)):
            sys.exit(1)
    if sub == "fetch":
        # A refspec with a destination (a:b) moves a local ref, and a leading +
        # forces it (<root-repo>#392).
        if any(":" in t or t.startswith("+") for t in positionals()[1:]):
            sys.exit(1)
        # --upload-pack names a program to run; -u lets fetch move the checked-out branch
        flag_rule("u", ("output", "ext-diff", "upload-pack", "update-head-ok", "refmap"))
    flag_rule("", ("output", "ext-diff"))
if mode == "curl":
    # A positive list, not a denylist: curl has hundreds of options and -F, -T,
    # -K, --json, -d @file and -w @file each send or read a local file. Only an
    # http(s) GET or HEAD whose output goes to the terminal or /dev/null passes.
    BARE = set("sSfLIi")
    VALUE = {"-m", "--max-time", "--connect-timeout", "-w", "--write-out", "-o", "--output"}
    LONG = {"--silent", "--show-error", "--fail", "--location", "--head", "--include"}
    args, i, urls = argv[1:], 0, 0
    while i < len(args):
        t, v = args[i], None
        if t in VALUE:
            i += 1
            v = args[i] if i < len(args) else None
            if v is None:
                sys.exit(1)
        elif t.startswith("--") and "=" in t and t.split("=", 1)[0] in VALUE:
            t, v = t.split("=", 1)
        elif t.startswith("--"):
            if t not in LONG:
                sys.exit(1)
        elif t.startswith("-"):
            if len(t) < 2 or not set(t[1:]) <= BARE:
                sys.exit(1)
        elif re.match(r"https?://[^/@\s]+(/|$)", t):
            urls += 1
        else:
            sys.exit(1)
        if t in ("-o", "--output") and v != "/dev/null":
            sys.exit(1)
        if t in ("-w", "--write-out") and v.startswith("@"):
            sys.exit(1)
        i += 1
    sys.exit(0 if urls else 1)
if mode == "date":
    # a positional that is not a +format sets the clock
    if any(not t.startswith("+") for t in positionals()):
        sys.exit(1)
    flag_rule("s", ("set",))
if mode == "uniq":
    # the second file argument is an output file
    sys.exit(1 if len(positionals()) > 1 else 0)
if mode == "hostname":
    ok = {"-s", "-f", "-d", "-i", "-I", "-A", "--short", "--fqdn", "--long", "--domain",
          "--ip-address", "--all-ip-addresses", "--all-fqdns"}
    sys.exit(0 if all(t in ok for t in argv[1:]) else 1)
if mode == "sed":
    # Only print-shaped scripts: addressed p, d, q or =, and s/// with flags that
    # neither write (w) nor run (e). -i, -f and anything unknown go to Jev.
    addr = r"(?:\d+|\$|/(?:[^/\\]|\\.)*/)"
    cmd = rf"(?:{addr}(?:,{addr})?)?!?(?:[pdq=]|\d*q|s(.)(?:(?!\1)[^\\]|\\.)*\1(?:(?!\1)[^\\]|\\.)*\1[gIip0-9]*)"
    scripts, args, i = [], argv[1:], 0
    while i < len(args):
        t = args[i]
        if t in ("-e", "--expression"):
            i += 1
            if i >= len(args):
                sys.exit(1)
            scripts.append(args[i])
        elif t.startswith("--expression="):
            scripts.append(t.split("=", 1)[1])
        elif t in ("--quiet", "--silent", "--regexp-extended", "--null-data", "--separate",
                   "--unbuffered", "--posix"):
            pass
        elif t.startswith("-") and not t.startswith("--") and len(t) > 1:
            body = t[1:]
            if body.endswith("e") and set(body[:-1]) <= set("nErszu"):
                i += 1
                if i >= len(args):
                    sys.exit(1)
                scripts.append(args[i])
            elif not set(body) <= set("nErszu"):
                sys.exit(1)
        elif t.startswith("-"):
            sys.exit(1)
        elif not scripts:
            scripts.append(t)
        i += 1
    if not scripts:
        sys.exit(1)
    for sc in scripts:
        for part in re.split(r"[;\n]", sc):
            if part.strip() and not re.fullmatch(cmd, part.strip()):
                sys.exit(1)
    sys.exit(0)
sys.exit(1)
