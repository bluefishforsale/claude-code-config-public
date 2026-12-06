#!/usr/bin/env perl
# Reads a command on stdin and prints each body file a `gh pr ...` or
# `gh issue ...` in it would read that is not in a session scratchpad, one per
# line, a line for any `gh pr create --template`, and the same for the files
# `gh pr|issue create` uploads with --attach or reads with --recover. Prints
# nothing when every file is fine. guard.sh blocks on output.
#
# A scratchpad is a directory named scratchpad under /tmp/claude-<uid>/, the
# per-user root Claude Code gives each session. The path is judged after ~,
# relative paths, .. and symlinks are resolved, so a link or a climb out of the
# scratchpad is judged by where it lands. A file that does not exist, and stdin
# (-), are refused: there is nothing to judge.
#
# Usage: pr-body-file.pl <cwd>
use strict;
use warnings;
use FindBin;
use lib $FindBin::RealBin;
use ShellWords;
use Cwd qw(abs_path);
use File::Spec;

my $cwd = shift // '.';
my $cmd = do { local $/; <STDIN> } // '';
# ShellWords.pm: a program name built from an expansion is refused here too, so
# the checks below only ever judge literal command words.
if (my $p = ShellWords::problem($cmd)) { print "$p\n"; exit 0 }
my $uid = $<;
my $ok = qr{^(?:/private)?/tmp/claude-$uid/(?:[^/]+/)*scratchpad/[^/]+$};
my $gh_pr = qr{\bgh\b.*\b(?:pr|issue)\b}s;
# Set per command line by check(), read by judge().
my ($alone, @others);

# Splits a command into commands of shell words, the way the shell reads
# them: a line continuation is removed, adjacent quoted and unquoted pieces
# glue into one word ("g"h is gh, \gh is gh), and ; | & ( ) ` < > and
# newlines end a command, so (gh ...), $(gh ...) and `gh ...` start one.
# Returns the commands, whether the whole input was consumed, and whether any
# separator, subshell, substitution or redirect was seen.
sub split_cmds {
    my ($s) = @_;
    $s =~ s/\\\n//g;
    my @cmds = ([]);
    my ($cur, $seps);
    my $end = sub { push @{ $cmds[-1] }, $cur if defined $cur; undef $cur };
    pos($s) = 0;
    while (pos($s) < length $s) {
        if    ($s =~ /\G[ \t]+/gc)                       { $end->() }
        elsif ($s =~ /\G[;|&\n()`<>]+/gc)                { $end->(); push @cmds, []; $seps = 1 }
        elsif ($s =~ /\G'([^']*)'/gc)                    { $cur .= $1 }
        elsif ($s =~ /\G\$'((?:[^'\\]|\\.)*)'/gcs)       { $cur .= $1 }
        elsif ($s =~ /\G"((?:[^"\\]|\\.)*)"/gcs)         { (my $t = $1) =~ s/\\(.)/$1/gs; $cur .= $t }
        elsif ($s =~ /\G\\(.)/gcs)                       { $cur .= $1 }
        elsif ($s =~ /\G([^\s;|&()`<>'"\\]+)/gc)         { $cur .= $1 }
        else  { last }
    }
    my $clean = pos($s) == length $s;
    # An unclosed quote (or a trailing backslash) is left. The shell would run
    # none of it, but the words before it are still judged, and the rest goes
    # on the last word as if the quote closed at the end, so a gh in it still
    # gets read.
    if (!$clean) {
        my $rest = substr($s, pos($s));
        my $single = $rest =~ /^'/;
        $rest =~ s/^(?:'|\$'|"|\\)//;
        $rest =~ s/\\(.)/$1/gs unless $single;
        $cur .= $rest;
    }
    $end->();
    return (\@cmds, $clean, $seps);
}

# NOTE: gh is looked for at every word, not only the first. Shell keywords and
# wrappers (! if then { xargs timeout sudo env ...) put words before it, and a
# list of them is a list of holes. A word that is itself a command line
# (bash -c 'gh ...', a "$(gh ...)" in double quotes) is read again as one.
# NOTE: fail closed. Input the splitter cannot finish (an unclosed quote) that
# still reads as gh pr/issue is refused, since its words are unknown.
#
# Whether the shell would expand anything in the text: $name, ${..}, $(..),
# $'..', $".." or a backtick, outside single quotes and not escaped. Quote
# state is tracked character by character, so a quote inside the other kind
# of quote cannot flip it.
sub has_expansion {
    my ($s) = @_;
    my $q = '';
    for (my $i = 0; $i < length $s; $i++) {
        my $c = substr($s, $i, 1);
        if ($q eq "'") { $q = '' if $c eq "'"; next }
        if ($c eq '\\') { $i++; next }
        return 1 if $c eq '`';
        if ($c eq '$') {
            my $n = substr($s, $i + 1, 1);
            return 1 if $n =~ /[\w{(@*#?!\$-]/ || (!$q && $n =~ /['"]/);
            next;
        }
        if ($c eq '"') { $q = $q eq '"' ? '' : '"'; next }
        $q = "'" if $c eq "'" && !$q;
    }
    return 0;
}

sub check {
    my ($s, $depth) = @_;
    my ($cmds, $clean, $seps) = split_cmds($s);
    (my $flat = $s) =~ s/[\\'"]//g;
    # Only the whole command fails closed on a quote it cannot close. A word
    # read again (depth > 0) may be one argument that only looks like a command
    # line, such as a search pattern with a lone " in it. A shell given it
    # runs nothing past the unclosed quote, and every word before the quote,
    # plus the quoted rest, is still judged below.
    if (!$clean && $depth == 0 && $flat =~ $gh_pr) { print "(could not parse the gh command)\n"; return }
    # NOTE: a command word built from an expansion ($'\x67h', ${G}h,
    # $(printf gh), `echo gh`) is gh to the shell and nothing to this reader,
    # so a line that expands anything and holds a pr or issue word is refused.
    if (has_expansion($s) && grep { $_ eq 'pr' || $_ eq 'issue' } map { @$_ } @$cmds) {
        print "(shell expansion in a line with a pr or issue command)\n";
        return;
    }
    # The guard judges a file when the hook runs, not when gh reads it. Anything
    # else in the same line can swap it in between (cp a key over it, ln -sf),
    # so --attach is only judged when gh is the whole line.
    $alone = $depth == 0 && !$seps;
    for my $words (@$cmds) {
        for my $j (0 .. $#$words) {
            my $w = $words->[$j];
            if ($w =~ /\s/ && $w =~ $gh_pr) {
                if ($depth > 4) { print "(gh command nested too deep to check)\n" } else { check($w, $depth + 1) }
                next;
            }
            next unless $w =~ m{(^|/)gh$};
            @others = @$words[0 .. $j];
            judge(@$words[$j + 1 .. $#$words]);
        }
    }
}

sub judge {
    my @w = @_;
    # gh's global flags may come before the command: -R/--repo take a value.
    while (@w && $w[0] =~ /^-/) {
        my $f = shift @w;
        shift @w if ($f eq '-R' || $f eq '--repo') && @w;
    }
    # Every pr and issue command that takes a body reads -F/--body-file as a file
    # (create, edit, comment, review, merge). In `gh api` and `gh workflow run`,
    # -F sets a field, so only pr and issue are read.
    return unless @w >= 2 && $w[0] =~ /^(pr|issue)$/;
    # `gh pr create --template` takes a file, and no run of it from an agent
    # needs one: gh refuses it next to --body or --body-file and ignores it
    # under --fill, so it only does anything at an interactive prompt. Rather
    # than prove which files gh will read through it, it is refused outright.
    # `gh issue create -T` names a template on GitHub and reads no local file.
    my $create = $w[1] =~ /^(create|new)$/;
    my $pr_create = $w[0] eq 'pr' && $create;
    for (my $i = 2; $i < @w; $i++) {
        my $path;
        if ($w[$i] =~ /^--body-file=(.*)$/s) { $path = $1 }
        elsif ($w[$i] =~ /^-F(.+)$/s) { $path = $1 }
        elsif ($w[$i] eq '--body-file' || $w[$i] eq '-F') { $path = $i + 1 < @w ? $w[++$i] : '' }
        elsif ($pr_create && $w[$i] =~ /^(?:--template(?:=|$)|-T)/) { print "--template (not allowed: use --body-file from the scratchpad)\n"; next }
        # --recover reads back the JSON gh saved from a failed create, from a
        # path the caller names. No agent run needs it, so it is refused.
        elsif ($create && $w[$i] =~ /^--recover(?:=|$)/) { print "--recover (not allowed: rerun the create with --body-file)\n"; next }
        # --attach uploads the file to GitHub and links it in the body.
        elsif ($create && $w[$i] =~ /^--attach(?:=(.*))?$/s) {
            my $at = $i;
            my $a = defined $1 ? $1 : $i + 1 < @w ? $w[++$i] : '';
            my @rest = (@others, @w[0 .. $at - 1], @w[$i + 1 .. $#w]);
            if (!$alone) { print "--attach (only when gh is the whole command: no ; & | newline, subshell, substitution or redirect)\n" }
            elsif (!attach_fine($a, @rest)) { print "--attach $a (must be a literal absolute path to a plain file in the scratchpad, named by no other word)\n" }
            next;
        }
        else { next }
        print "$path\n" unless fine($path);
    }
}

# --attach takes '<file>#<alt text>', and a file name may hold a # too, so
# every way of splitting at a # is a file gh might read. Each one that exists
# must sit in the scratchpad, and at least one must. A relative path is
# refused: per `gh pr create --help` gh reads paths against the body file's
# dir before the working dir, so the guard would be judging a guess. A $, a
# glob or a symlink means the file gh reads is not the one judged here, and a
# path another word also names may be the target of that word, so each is
# refused.
sub attach_fine {
    my ($a, @rest) = @_;
    return 0 if $a =~ /[\$`*?\[\]{}]/;
    $a =~ s{^~(?=/|$)}{$ENV{HOME}};
    return 0 unless $a =~ m{^/};
    my @cand = ($a);
    while ($a =~ /#/g) { push @cand, substr($a, 0, pos($a) - 1) }
    my $any = 0;
    for my $c (@cand) {
        next unless -e $c || -l $c;
        return 0 if -l $c || !fine($c);
        return 0 if grep { index($_, $c) >= 0 } @rest;
        $any = 1;
    }
    return $any;
}

sub fine {
    my ($p) = @_;
    return 0 if $p eq '' || $p eq '-';
    $p =~ s{^~(?=/|$)}{$ENV{HOME}};
    $p = File::Spec->rel2abs($p, $cwd);
    return 0 unless -f $p;
    my $real = abs_path($p);
    return defined $real && $real =~ $ok;
}

check($cmd, 0);
