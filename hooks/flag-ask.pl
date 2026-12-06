#!/usr/bin/env perl
# Reads a command on stdin and prints one line per finding, each starting with
# "deny<TAB>" or "ask<TAB>". Any `gh api` at all is a deny, reads included, and
# so is an fd that argv-ok.py cannot prove only lists (-x, -X, --exec): both
# go through the scripts/claude wrappers in <root-repo> instead
# (<root-repo>#320). A gh word that may be an alias for gh api, or a
# word that cannot be read, is an ask. Prints nothing when the command is
# clear. guard.sh turns the output into a deny or an ask.
#
# settings.json rules used to do this with globs, and globs cannot win:
# `fd *-*x*` prompted on `fd -t f index`, and `gh api* -X*` let
# `gh api x '-XDELETE'` through (<root-repo>#291, #292). This reads
# words the way the shell does and leaves the fd flag rules to argv-ok.py, the
# same file jev.sh uses.
use strict;
use warnings;
use FindBin;
use lib $FindBin::RealBin;
use ShellWords;

my $ARGV_OK = "$FindBin::RealBin/argv-ok.py";
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ksh);
# gh's own commands, plus the stock `co` alias. Any other word is an alias or
# an extension, and an alias can expand to `api -X DELETE ...`, so it asks.
my %GH = map { $_ => 1 } qw(auth browse codespace discussion gist issue org pr
    project release repo skill cache run workflow agent-task alias api
    attestation completion config copilot extension gpg-key label licenses
    preview ruleset search secret ssh-key status variable help co);
my $cmd = do { local $/; <STDIN> } // '';

# A word with its quotes and backslashes taken off, or undef when the shell
# would expand something in it, so its value is unknown here.
sub flat {
    my ($w) = @_;
    my ($out, $q) = ('', '');
    for (my $i = 0; $i < length $w; $i++) {
        my $c = substr($w, $i, 1);
        if ($q eq "'") { if ($c eq "'") { $q = '' } else { $out .= $c } next }
        return undef if $c eq '$' || $c eq '`';
        if ($c eq '\\') { $out .= substr($w, ++$i, 1); next }
        if ($c eq '"') { $q = $q ? '' : '"'; next }
        if ($c eq "'" && !$q) { $q = "'"; next }
        $out .= $c;
    }
    return $out;
}

sub base { my $f = flat($_[0]) // ''; $f =~ s{.*/}{}; return $f }

sub deny { print "deny\t$_[0]\n" }
sub ask  { print "ask\t$_[0]\n" }

sub fd_reads {
    my ($text) = @_;
    system('python3', '-I', $ARGV_OK, 'fd', $text);
    deny($text) if $? != 0;
}

# NOTE: fd and gh are looked for at every word, not only the first, the way
# pr-body-file.pl looks for gh. Wrappers (sudo, xargs, timeout, find -exec)
# put words before them, and a list of wrappers is a list of holes. The cost
# is a prompt on `echo fd -x`, which nobody runs.
sub check {
    my ($s, $depth) = @_;
    $s =~ s/\\\n//g;
    my ($segs, $nested) = eval { ShellWords::lex($s) };
    if (!$segs) {
        # NOTE: unreadable input that mentions either tool asks. Its words are
        # unknown, so no read can be proved.
        ask("(could not read the command)") if $s =~ /\b(?:fd|api)\b/;
        return;
    }
    if ($depth > 5) { ask("(commands nested too deep to check)"); return }
    check($_, $depth + 1) for @$nested;
    for my $seg (@$segs) {
        my @w = map { $_->[0] } grep { !$_->[1] } @$seg;
        for my $j (0 .. $#w) {
            my $b = base($w[$j]);
            if ($b eq 'fd') {
                fd_reads(join ' ', @w[$j .. $#w]);
            } elsif ($b eq 'gh') {
                gh_words(runs_here(\@w, $j), @w[$j + 1 .. $#w]);
            } elsif ($SHELL{$b}) {
                # -c may sit anywhere in the shell's options (bash -e -c, -xc).
                for (my $k = $j + 1; $k <= $#w; $k++) {
                    my $f = flat($w[$k]);
                    last unless defined $f && $f =~ /^[-+]/;
                    next unless $f =~ /^-\w*c\w*$/;
                    my $script = $k < $#w ? flat($w[$k + 1]) : undef;
                    if (defined $script) { check($script, $depth + 1) }
                    else { ask("(a shell -c script that cannot be read)") }
                    last;
                }
            } elsif ($b eq 'trap' && $j < $#w) {
                my $script = flat($w[$j + 1]);
                if (defined $script) { check($script, $depth + 1) }
                else { ask("(a trap action that cannot be read)") }
            }
        }
    }
}

# Whether word $j runs as a program: the first word after assignments and
# keywords, or any word once a wrapper that runs its arguments has been seen.
my %LEAD = map { $_ => 1 } qw(if then else elif do while until ! time);
my %WRAPPER = map { $_ => 1 } qw(sudo doas env xargs exec command builtin nohup nice
    ionice timeout gtimeout stdbuf watch flock caffeinate chronic unbuffer script parallel
    nsenter chroot su runuser setsid taskset strace ltrace eval);
sub runs_here {
    my ($w, $j) = @_;
    my $i = 0;
    $i++ while $i < $j && ((flat($w->[$i]) // '') =~ /^[A-Za-z_]\w*\+?=/ || $LEAD{flat($w->[$i]) // ''});
    return 1 if $i == $j;
    return scalar grep { $WRAPPER{base($_)} } @$w[$i .. $j - 1];
}

# The words after gh. Global flags (-R o/r) come first, then the command.
# Unknown commands only ask where gh runs, so `rg gh file` stays quiet.
# NOTE: `gh api` is denied wherever it appears, running or not. Proving it
# does not run means a full list of what runs its arguments (find -exec,
# make, a wrapper nobody listed), and a stray `echo gh api` costs nothing.
sub gh_words {
    my ($runs, @w) = @_;
    my $k = 0;
    while ($k <= $#w && (flat($w[$k]) // '') =~ /^-/) {
        my $f = flat($w[$k]);
        $k += ($f eq '-R' || $f eq '--repo') ? 2 : 1;
    }
    return if $k > $#w;
    my $sub = flat($w[$k]);
    my $verb = $k < $#w ? flat($w[$k + 1]) // '' : '';
    if (!defined $sub) { ask("(a gh command word that cannot be read)") if $runs; return }
    if (!$GH{$sub}) { ask("gh $sub (an alias or extension may run gh api)") if $runs; return }
    if ($sub eq 'alias' && $verb =~ /^(?:set|import)$/) { ask("gh alias $verb (can make an alias run gh api)"); return }
    deny(join ' ', 'gh', @w[$k .. $#w]) if $sub eq 'api';
}

# NOTE: guard.sh's plain-words.pl already blocks a command word built from an
# expansion. This repeats it so the helper fails closed on its own.
if (my $p = ShellWords::problem($cmd)) { ask("($p)"); exit 0 }
check($cmd, 0);
