#!/usr/bin/env perl
# Reads a command on stdin and prints a reason when it touches the live
# ~/.claude config outside its worktrees in any shape other than a short list
# of known-safe ones. guard.sh blocks on output.
#
# ~/.claude/state holds the hooks' own switches: the issue-first break-glass
# (turns the handoff check off for 4h, the user's call only) and jev-required
# (makes Jev fail closed). Four rounds of patterns for "a write into state"
# were each beaten by another spelling: a pipe into xargs, <( ), quotes and
# backslashes inside the name, braces, globs, $'..', /./, pushd, git's
# abbreviated --outp=. So this fails closed instead. Touching ~/.claude at all
# is suspect; only the shapes below pass, and anything clever is refused.
#
# Usage: claude-dir-guard.pl <cwd>
use strict;
use warnings;
use FindBin;
use lib $FindBin::RealBin;
use ShellWords;

my $cwd  = shift // '';
my $home = $ENV{HOME} // '';
my $cmd  = do { local $/; <STDIN> } // '';
# ShellWords.pm: a program name built from an expansion is refused here too, so
# the checks below only ever judge literal command words.
if (my $p = ShellWords::problem($cmd)) { print "$p\n"; exit 0 }
$cmd =~ s/\\\n//g;

# What the shell would most plausibly spell, for spotting a reference: quotes
# and backslashes gone, /./ and // collapsed.
sub flatten {
    (my $s = shift) =~ s/[\\'"]//g;
    1 while $s =~ s{/\./}{/}g;
    $s =~ s{/{2,}}{/}g;
    return $s;
}
my $flat = flatten($cmd);

# NOTE: case-insensitive throughout, because APFS is: ~/.CLAUDE/state is the
# live state dir (<root-repo>#287).
my $root = qr{(?:~|\$HOME|\$\{HOME\}|\Q$home\E)/\.claude(?=/|\s|$)}i;
my $tree = qr{$root/\.worktrees/[^/\s]+};

sub block { print "$_[0]\n"; exit 0 }

# NOTE: a worktree of ~/.claude is ordinary work (CLAUDE.md: change it there,
# land it by PR), so references into one do not count, unless the command
# climbs with .. out of it.
sub outside_trees {
    my $s = shift;
    $s =~ s/$tree//g unless $s =~ /\.\./;
    return $s;
}
my $rest = outside_trees($flat);

# Splits a command into shell words the way bash and zsh would, but only for
# the plain subset: no backslash, $ or backtick outside single quotes, and no
# #, < or newline outside any quotes. Past that subset where a quote starts
# depends on context (an escaped quote, a comment, a heredoc body, a $( )
# inside double quotes), and a wrong split could pass expandable text off as
# quoted, so it returns nothing and callers fall back to the raw command.
# Each word comes back as [text, literal]; literal means the shell cannot
# expand any part of it.
sub words {
    my ($w, $lit, $q, @out) = ('', 1, '');
    for my $c (split //, shift) {
        if ($q eq "'") { $q = '' if $c eq "'"; $w .= $c; next }
        return if $c =~ /[\\\$`]/ || (!$q && $c =~ /[#<\n]/);
        if ($q eq '"') { $q = '' if $c eq '"'; $w .= $c; next }
        if ($c =~ /\s/) { push @out, [$w, $lit] if length $w; ($w, $lit) = ('', 1); next }
        if ($c eq "'" || $c eq '"') { $q = $c } elsif ($c !~ m{[\w./:=,@%+-]}) { $lit = 0 }
        $w .= $c;
    }
    return if $q;
    push @out, [$w, $lit] if length $w;
    return \@out;
}
my $words = words($cmd);

# A worktree cwd is ordinary work, but two .. from one is the live checkout.
# Only .. as a path component counts, so a git range (main..HEAD) does not.
my $in_live = $cwd =~ m{^\Q$home\E/\.claude(?:/|$)}i
    && ($cwd !~ m{^\Q$home\E/\.claude/\.worktrees/[^/]+}i
        || $flat =~ m{(?:^|[^\w.-])\.\.(?=[/\s;&|)]|$)});

# A .claude after a / used to pass as some other repo's, which let a climb
# (~/Projects/../.claude), a symlink to ~ and ~user or ~+ reach the live one
# (<root-repo>#287). Now it passes only when its parent is a literal
# absolute dir that exists right now and its .claude is not the live dir by
# device and inode, so a symlink, a case-folded spelling or a .. cannot fake
# it. A relative parent depends on where an earlier cd left the shell, and a
# missing one may be a symlink this same command creates, so both count.
my @live = stat "$home/.claude";
sub reaches_live {
    for my $t (split ' ', shift) {
        while ($t =~ m{/(\.claude)(?=/|$)}gi) {
            my ($dir, $name) = (substr($t, 0, $-[0]), $1);
            $dir =~ s/^.*[;&|()<>=:,]//;
            $dir =~ s{^(?:~|\$HOME|\$\{HOME\})(?=/|$)}{$home};
            return 1 unless $dir eq '' || $dir =~ m{^/[^\$`*?\[\{]*$};
            $dir = '/' if $dir eq '';
            return 1 unless -d $dir;
            my @c = stat "$dir/$name";
            return 1 if @c && @live && $c[0] == $live[0] && $c[1] == $live[1];
        }
    }
    return 0;
}
# A bare .claude token is relative to somewhere (cd ~, pushd, -C ~), and the
# guard cannot tell where, so it counts. So does anything the shell could
# expand into .claude, since the guard sees the text before expansion: a path
# component starting with a dot and then a glob, brace or $ (.cl*de, .c{l,}aude,
# .c?aude, .??aude), a brace that yields a dot ({.,}claude), and an ANSI-C
# escape ($'\x2eclaude'), which the quote stripping above would garble.
# NOTE: this over-matches on purpose (.e* in a find, {a.txt,b.txt}); each hit
# only means the command must then take one of the plain shapes below. Only
# words the shell can expand are held to it, so a quoted jq filter such as
# '{labels:[.labels[].name]}' is not (<root-repo>#284).
my $could_expand = qr!
      (?:^|[\s/=:(])\.(?:[*?\[\{\$]|c[^/\s]*[*?\[\{\$])
    | \{[^\}\s/]*\.[^\}\s/]*\}
    | \$'[^']*\\(?:[0-7]|x|u|U)
!x;
# Names built at run time (<root-repo>#287): an expansion inside a path
# under home (~/${X}aude, $HOME/$X), a cd, pushd or -C to an expansion, and a
# printf or echo -e escape for the dot (\56, \x2e and the unicode form).
# NOTE: this is the ceiling of a text guard, not a closed door: tr, base64 or
# python can still build the name where no pattern sees it. The real control
# for the state switches is a marker the agent cannot create, as the
# break-glass got (#20).
my $run_time = qr%
      (?:~|\$HOME|\$\{HOME\}|\Q$home\E)/[^\s;&|<>()]*[\$`]
    | (?:^|[\s;&|(])(?:cd|pushd|-C)\s+
      (?!(?:\$HOME|\$\{HOME\})(?:/[^\s;&|\$`]*)?(?:[\s;&|]|$))[^\s;&|]*[\$`]
%xi;
my $dot_escape = qr/\\(?:0{0,2}56|x2e|u002e|U0000002e)/i;

my $expandable = $words ? join(' ', map { $_->[0] } grep { !$_->[1] } @$words) : $cmd;
my $touches = $rest =~ $root || $in_live || $rest =~ m{(?:^|[^\w./~-])\.claude(?![\w-])}i
    || reaches_live($rest) || flatten($expandable) =~ $run_time || $cmd =~ $dot_escape
    || outside_trees(flatten($expandable)) =~ $could_expand || $expandable =~ $could_expand
    || $flat =~ /breakglass/i;
exit 0 unless $touches;

# From here the command touches live ~/.claude. Allowed: one command, no
# expansion of any kind, matching one of the shapes below. Quoted text in a
# command words() could split is literal to the shell, so it is dropped before
# the metacharacter check. Any other command is checked raw, quotes and all:
# a naive strip of '..' let "'" ; touch ... "'" hide the ; (#284).
# Whole-word 2>&1 and 2>/dev/null are the only redirects tolerated.
my $bare = $words ? join(' ', map { $_->[0] =~ s/'[^']*'|"[^"]*"/''/gr } @$words) : $cmd;
$bare =~ s/(?:^|(?<=\s))2>&1(?=\s|$)//g;
$bare =~ s/(?:^|(?<=\s))2>\/dev\/null(?=\s|$)//g;
my $why = "touches ~/.claude outside a worktree in a shape the guard cannot prove safe";
block("$why (shell syntax: ; & | newline redirect substitution glob or brace)")
    if $bare =~ /[;&|\n`<>(){}*?\[\]\$]/;

my @w;
while ($cmd =~ /\G\s*(?:'([^']*)'|"([^"]*)"|(\S+))/gc) { push @w, defined $1 ? $1 : defined $2 ? $2 : $3 }
s/^~(?=\/|$)/$home/ for @w;
my $live = "$home/.claude";

# Plain reads of a literal path. git log/show/diff are not here: git takes
# abbreviated long options, so --outp= writes a file and no list of spellings
# keeps up. rg --pre runs a command per file.
if ($w[0] =~ /^(cat|ls|stat|rg|head|tail|wc|jq)$/) {
    block("$why (rg --pre runs a command)") if grep { /^--pre/ } @w;
    exit 0;
}
# The live checkout's own upkeep (CLAUDE.md: pull --ff-only after a merge).
if ($w[0] eq 'git' && @w >= 4 && $w[1] eq '-C' && $w[2] =~ m{^\Q$live\E/?$}) {
    my $sub = join ' ', @w[3 .. $#w];
    exit 0 if $sub =~ /^(?:pull --ff-only|fetch(?: -q)?|status(?: -sb)?|worktree list|remote get-url origin)$/;
    exit 0 if $sub =~ m{^worktree add -b \S+ \Q$live\E/\.worktrees/[^/\s]+ origin/\S+$};
}
# An issue title that names the dir is text, not a path (<root-repo>#403).
# gh issue text is only posted, but a body read from a file would post that
# file, so --body-file and -F do not pass.
if ($w[0] eq 'gh' && @w >= 3 && $w[1] eq 'issue' && $w[2] =~ /^(?:create|comment|edit)$/) {
    block("$why (gh --body-file / -F reads a file)") if grep { /^(?:-F|--body-file)/ } @w;
    exit 0;
}
# The CI watcher lives in the live checkout and only reads.
exit 0 if $w[0] eq "$live/bin/ci-watch";
block($why);
