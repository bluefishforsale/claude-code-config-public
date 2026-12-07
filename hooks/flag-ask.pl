#!/usr/bin/env perl
# Reads a command on stdin and prints one line per finding, each starting with
# "deny<TAB>" or "ask<TAB>". Any `gh api` at all is a deny, reads included, and
# so is an fd that argv-ok.py cannot prove only lists (-x, -X, --exec): both
# go through wrapper scripts instead (<root-repo>#320). A gh word that may be an alias for gh api, or a
# word that cannot be read, is an ask. So is a jq filter that reads the
# environment (the env builtin, $ENV), which holds every secret direnv loaded,
# and one the guard cannot read: -f, import/include, an expansion
# (<root-repo>#276). gh's --jq is gojq and asks the same way, and so
# does a yq expression that reads the environment or a file (#484). An rg that
# could read a gitignored file asks too (#275). Prints nothing when the
# command is clear. guard.sh turns the output into a deny or an ask.
#
# Usage: flag-ask.pl <cwd>   (the dir relative rg paths are judged from)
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
use Cwd qw(abs_path);
use File::Basename qw(dirname);

my $CWD = shift // '';
# The rg path checks ask git, and a GIT_DIR or GIT_WORK_TREE in the hook's
# environment would have it judge some other checkout.
delete $ENV{$_} for grep { /^GIT_/ } keys %ENV;
my $ARGV_OK = "$FindBin::RealBin/argv-ok.py";
my %SHELL = map { $_ => 1 } qw(bash sh zsh dash ksh);
# gh's own commands, plus the stock `co` alias. Any other word is an alias or
# an extension, and an alias can expand to `api -X DELETE ...`, so it asks.
my %GH = map { $_ => 1 } qw(auth browse codespace discussion gist issue org pr
    project release repo skill cache run workflow agent-task alias api
    attestation completion config copilot extension gpg-key label licenses
    preview ruleset search secret ssh-key status variable help co);
my %FEEDS = map { $_ => 1 } qw(xargs parallel -exec -execdir -ok -okdir);
my $cmd = do { local $/; <STDIN> } // '';
# Set once a cd, pushd or popd has run earlier in the command: relative rg
# paths then name a dir the guard cannot know.
my $moved;
# rg loads extra flags (--no-ignore among them) from the file this names.
my $rg_config = $cmd =~ /RIPGREP_CONFIG_PATH/ || exists $ENV{RIPGREP_CONFIG_PATH};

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
        ask("(could not read the command)") if $s =~ /\b(?:fd|api|jq|yq|rg)\b/;
        return;
    }
    if ($depth > 5) { ask("(commands nested too deep to check)"); return }
    check($_, $depth + 1) for @$nested;
    for my $seg (@$segs) {
        my @w = map { $_->[0] } grep { !$_->[1] } @$seg;
        my @stdin = map { $_->[0] } grep { $_->[1] && $_->[1] =~ /^<>?$/ } @$seg;
        for my $j (0 .. $#w) {
            my $b = base($w[$j]);
            # NOTE: xargs, parallel and find -exec add words the guard never
            # sees (stdin items, ::: lists, file names), so a command they run
            # may get -x, -f or api from there.
            my $fed = grep { $FEEDS{base($_)} } @w[0 .. $j - 1];
            if ($b eq 'fd') {
                fd_reads(join ' ', @w[$j .. $#w]);
                ask("fd under xargs, parallel or find -exec (they may add -x)") if $fed;
            } elsif ($b eq 'jq') {
                jq_words($fed, @w[$j + 1 .. $#w]);
            } elsif ($b eq 'yq') {
                yq_words($fed, @w[$j + 1 .. $#w]);
            } elsif ($b eq 'rg' && ($fed || runs_here(\@w, $j))) {
                rg_words($fed, \@stdin, @w[$j + 1 .. $#w]);
            } elsif ($b =~ /^(?:cd|pushd|popd)$/ && runs_here(\@w, $j)) {
                $moved = 1;
            } elsif ($b eq 'gh') {
                gh_words(runs_here(\@w, $j), $fed, @w[$j + 1 .. $#w]);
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

# jq options by how many words follow them. Anything not listed asks.
my %JQ_BOOL = map { $_ => 1 } qw(--null-input --raw-input --slurp --compact-output
    --raw-output --raw-output0 --join-output --ascii-output --sort-keys --color-output
    --monochrome-output --tab --unbuffered --stream --stream-errors --seq --exit-status
    --version --build-configuration --help --args --jsonargs);
my %JQ_VALUE = ('--indent' => 1, '-L' => 1, '--library-path' => 1, '--arg' => 2,
    '--argjson' => 2, '--slurpfile' => 2, '--rawfile' => 2);
my $JQ_SHORT = qr/^-[nRscrjaSCMeVh]+$/;

# The words after jq. The first positional is the filter; the rest are files
# or --args strings and are not judged. --arg values are skipped unread, so
# `--arg t "$TAG"` stays quiet.
# NOTE: any other word that cannot be read asks, wherever it sits: an
# expansion that turns out to be -f makes jq read its filter from a file.
sub jq_words {
    my ($fed, @w) = @_;
    if ($fed) { ask("jq under xargs, parallel or find -exec (they may add a filter or -f)"); return }
    my ($filter, $opts_done);
    for (my $k = 0; $k <= $#w; $k++) {
        my $f = flat($w[$k]);
        if (!defined $f) { ask("jq $w[$k] (a word the guard cannot read)"); return }
        if (!$opts_done && $f =~ /^-./) {
            if ($f eq '--') { $opts_done = 1; next }
            # jq reads every letter of a short cluster, so -nf is -n -f.
            if ($f eq '--from-file' || ($f =~ /^-[^-L]/ && $f =~ /f/)) {
                ask("jq $f (the filter is read from a file)");
                return;
            }
            if (my $n = $JQ_VALUE{$f}) { $k += $n; next }
            next if $f =~ /^-L./ || $JQ_BOOL{$f} || $f =~ $JQ_SHORT;
            ask("jq $f (an option the guard does not know)");
            return;
        }
        $filter //= $f;
    }
    return unless defined $filter;
    my $why = jq_filter_problem($filter);
    ask("jq '$filter' ($why)") if $why;
}

# Why a jq filter may read the environment, or undef. `env` and `$ENV` read
# it; import and include load a module file the guard cannot see. A key
# (.env, .app_environment), a $env variable or a string "env" is
# not a read.
sub jq_filter_problem {
    my $code = jq_code($_[0]);
    return 'reads $ENV' if $code =~ /\$\s*ENV(?!\w)/;
    return "calls $1" if $code =~ /(?<![\w.\$])(env|import|include)(?!\w)/;
    return undef;
}

# The filter with its string literals blanked out.
# NOTE: an interpolation \( or a # comment makes where a string ends a guess
# (a quote inside a comment opens no string), so then nothing is blanked and
# a mention of env anywhere asks.
sub jq_code {
    my ($p) = @_;
    return $p if $p =~ /\\\(/;
    my ($out, $i) = ('', 0);
    while ($i < length $p) {
        my $c = substr($p, $i, 1);
        return $p if $c eq '#';
        if ($c eq '"') {
            my $j = $i + 1;
            $j += substr($p, $j, 1) eq '\\' ? 2 : 1 while $j < length $p && substr($p, $j, 1) ne '"';
            return $p if $j >= length $p;
            $out .= ' ';
            $i = $j + 1;
            next;
        }
        $out .= $c;
        $i++;
    }
    return $out;
}

# yq (mikefarah, checked against 4.54) reads the environment with env(),
# strenv() and envsubst, reads any file with load(), load_str() and the rest,
# runs commands with system once a flag allows it, and eval() runs an
# expression built from data. Every word is scanned, since yq itself guesses
# which positional is the expression; a file named env.yaml costs a prompt.
sub yq_words {
    my ($fed, @w) = @_;
    if ($fed) { ask("yq under xargs, parallel or find -exec (they may add the expression)"); return }
    for my $raw (@w) {
        my $f = flat($raw);
        if (!defined $f) { ask("yq $raw (a word the guard cannot read)"); return }
        if ($f =~ /^--(from-file|split-exp-file|security-enable-system-operator)(?:=|$)/) {
            ask("yq --$1 (an expression or command the guard cannot see)");
            return;
        }
        if ($f =~ /(?<![\w.\$])(env|strenv|envsubst|load\w*|system|eval)(?!\w)/) {
            ask("yq '$f' (calls $1)");
            return;
        }
    }
}

# rg options (ripgrep 16) by what follows them. Anything not listed asks.
# NOTE: -u, -L, --no-ignore* and --in are not here: they unhide ignored files,
# follow links out of the tree, or take paths from a file, so they ask.
my %RG_SHORT_VALUE = (e => '--regexp', f => '--file', E => '--encoding',
    m => '--max-count', j => '--threads', g => '--glob', G => '--glob-not',
    d => '--max-depth', t => '--type', T => '--type-not', A => '--after-context',
    B => '--before-context', C => '--context', M => '--max-columns', r => '--replace');
my %RG_VALUE = map { $_ => 1 } values(%RG_SHORT_VALUE), qw(--pre-glob
    --dfa-size-limit --engine --max-bytes --regex-size-limit --iglob --ignore-file
    --max-filesize --type-add --type-clear --color --colors --context-separator
    --field-context-separator --field-match-separator --hyperlink-format
    --path-separator --sort --sortr --generate);
my $RG_SHORT_BOOL = 'zsFivxUPSawbhnN0opqHIcl.V';
my %RG_BOOL = map { $_ => 1 } qw(--search-zip --case-sensitive --crlf
    --fixed-strings --ignore-case --invert-match --line-regexp --mmap --multiline
    --multiline-dotall --null-data --pcre2 --smart-case --stop-on-nonmatch --text
    --word-regexp --auto-hybrid-regex --binary --glob-case-insensitive --hidden
    --ignore-file-case-insensitive --one-file-system --block-buffered
    --byte-offset --column --heading --help --include-zero --line-buffered
    --line-number --max-columns-preview --null --only-matching --passthru
    --pretty --quiet --trim --vimgrep --with-filename --sort-files --count
    --count-matches --files-with-matches --files-without-match --json --debug
    --stats --trace --files --pcre2-version --type-list --version
    --no-ignore-messages);
my $uid = $<;
my $SCRATCH = qr{^(?:/private)?/tmp/claude-$uid/(?:[^/]+/)*scratchpad(?:/|$)};
my $HOME_REAL = abs_path($ENV{HOME} // '/nonexistent') // '';
my $TOOL_RESULTS = qr{^\Q$HOME_REAL\E/\.claude/projects/[^/]+/[^/]+/tool-results/[^/]+$};

# Whether the shell would expand a word into other words: an unquoted glob or
# brace, or a zsh =cmd. rg foo *.key hands rg every ignored key file by name.
sub expands {
    my ($w) = @_;
    return 1 if $w =~ /^=/;
    my $q = '';
    for (my $i = 0; $i < length $w; $i++) {
        my $c = substr($w, $i, 1);
        if ($q eq "'") { $q = '' if $c eq "'"; next }
        if ($c eq '\\') { $i++; next }
        if ($c eq '"') { $q = $q ? '' : '"'; next }
        if ($c eq "'" && !$q) { $q = "'"; next }
        return 1 if !$q && $c =~ /[*?[{]/;
    }
    return 0;
}

# The words after rg. rg searches an explicitly named path even when git
# ignores it, so each path (and the cwd when none is named) is judged by
# rg_path_problem. A positive glob overrides .gitignore too; an exclude
# (-g '!x', -G) does not.
sub rg_words {
    my ($fed, $stdin, @w) = @_;
    if ($fed) { ask("rg under xargs, parallel or find -exec (they may add a path)"); return }
    if ($rg_config) { ask("rg with RIPGREP_CONFIG_PATH (its file may add --no-ignore)"); return }
    # Paths as [value, raw word]: only a raw word that starts with ~ gets
    # tilde expansion, so a value glued to its flag (-f~/x) stays literal.
    my (@pos, @files, $no_pattern, $done);
    my $opt = sub {    # a problem with option $name and its value, or undef
        my ($name, $val, $raw) = @_;
        $no_pattern = 1 if $name eq '--regexp' || $name eq '--file';
        if ($name eq '--glob' || $name eq '--iglob') {
            return "$name with a value the guard cannot read" unless defined $val;
            return "$name $val (a positive glob overrides .gitignore)" unless $val =~ /^!/;
        }
        if ($name eq '--file') {
            return "--file with a path the guard cannot read" unless defined $val;
            push @files, [$val, $raw // ''];
        }
        return undef;
    };
    for (my $k = 0; $k <= $#w; $k++) {
        my $raw = $w[$k];
        my $f = flat($raw);
        if (!defined $f) { ask("rg $raw (a word the guard cannot read)"); return }
        if (expands($raw)) { ask("rg $raw (the shell may expand it into file names)"); return }
        if ($done || $f !~ /^-./) { push @pos, [$f, $raw]; next }
        if ($f eq '--') { $done = 1; next }
        if ($f =~ /^--/) {
            my ($name, $val) = $f =~ /^(--[^=]+)(?:=(.*))?$/s;
            if ($RG_VALUE{$name}) {
                my $vraw;
                if (!defined $val) {
                    $k++;
                    last if $k > $#w;
                    if (expands($w[$k])) { ask("rg $w[$k] (the shell may expand it into file names)"); return }
                    ($val, $vraw) = (flat($w[$k]), $w[$k]);
                }
                if (my $why = $opt->($name, $val, $vraw)) { ask("rg $why"); return }
                next;
            }
            $no_pattern = 1 if $name eq '--files' || $name eq '--type-list';
            next if $RG_BOOL{$name} || ($name =~ /^--no-/ && $name !~ /^--no-ignore/);
            ask("rg $name (an option that may unhide ignored files, or one the guard does not know)");
            return;
        }
        # A short cluster: bool letters, then maybe one value letter that takes
        # the rest of the word or the next word (-nC3, -g'*.key').
        my $cl = substr($f, 1);
        for (my $i = 0; $i < length $cl; $i++) {
            my $l = substr($cl, $i, 1);
            if (my $name = $RG_SHORT_VALUE{$l}) {
                my ($val, $vraw) = (substr($cl, $i + 1), undef);
                if ($val eq '') {
                    $k++;
                    last if $k > $#w;
                    if (expands($w[$k])) { ask("rg $w[$k] (the shell may expand it into file names)"); return }
                    ($val, $vraw) = (flat($w[$k]), $w[$k]);
                }
                if (my $why = $opt->($name, $val, $vraw)) { ask("rg $why"); return }
                last;
            }
            next if index($RG_SHORT_BOOL, $l) >= 0;
            ask("rg -$l (an option that may unhide ignored files, or one the guard does not know)");
            return;
        }
    }
    shift @pos unless $no_pattern;
    # NOTE: with no path rg searches the cwd, or stdin when it is a file or
    # pipe; judging the cwd either way only ever adds an ask.
    push @pos, ['.', '.'] unless @pos || @$stdin;
    my @in = map { [expands($_) ? undef : flat($_), $_] } @$stdin;
    for my $p (@pos, @files, @in) {
        my ($val, $raw) = @$p;
        my $why = defined $val ? rg_path_problem($val, $raw) : 'a word the guard cannot read';
        if ($why) { ask("rg reading $raw ($why)"); return }
    }
}

# Why rg reading path $p may reach a file git ignores, or undef.
# NOTE: rg applies ignore rules only while it walks, so a named file, a named
# dir that is itself ignored, and one under an ignored dir are all read in
# full. A dir that is the top of its own checkout is fine (a sub-repo or
# worktree its parent ignores): rg walks it with that checkout's ignores.
# Ceiling: a `git init` dropped inside an ignored dir becomes such a top.
sub rg_path_problem {
    my ($p, $raw) = @_;
    return undef if $p eq '-';
    if ($raw =~ m{^~}) {
        return 'a ~user path' unless $raw =~ m{^~(?:/|$)};
        $p = ($ENV{HOME} // '') . substr($p, 1);
    }
    if ($p !~ m{^/}) {
        return 'a relative path after a cd' if $moved;
        return 'no working directory to judge it from' unless $CWD =~ m{^/};
        $p = "$CWD/$p";
    }
    return undef unless -e $p;    # rg reads nothing that is not there
    my $real = abs_path($p) // return 'a path that cannot be resolved';
    return undef if $real eq '/dev/null' || $real =~ $SCRATCH || $real =~ $TOOL_RESULTS;
    return 'inside a .git dir' if $real =~ m{/\.git(?:/|$)};
    my $dir = -d $real ? $real : dirname($real);
    open(my $fh, '-|', 'git', '-C', $dir, 'rev-parse', '--show-toplevel')
        or return 'git could not be run';
    my $top = <$fh>;
    close $fh;
    return 'outside any git checkout, so nothing is ignored' if $? != 0 || !defined $top;
    chomp $top;
    $top = abs_path($top) // return 'a checkout that cannot be resolved';
    return undef if $real eq $top;
    return 'outside its own checkout' unless index($real, "$top/") == 0;
    system('git', '-C', $top, 'check-ignore', '-q', '--', substr($real, length($top) + 1));
    my $rc = $? == -1 ? -1 : $? >> 8;
    return undef if $rc == 1;
    return $rc == 0 ? 'ignored by git' : 'git check-ignore failed';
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
    my ($runs, $fed, @w) = @_;
    my $k = 0;
    while ($k <= $#w && (flat($w[$k]) // '') =~ /^-/) {
        my $f = flat($w[$k]);
        $k += ($f eq '-R' || $f eq '--repo') ? 2 : 1;
    }
    # `echo api x | xargs gh` runs gh api with its words from stdin
    # (<root-repo>#327), and `xargs gh alias` an alias set.
    if ($fed && $k + 1 > $#w && ($k > $#w || (flat($w[$k]) // '') ne 'api')) { ask("gh under xargs, parallel or find -exec, with its command left to them"); return }
    return if $k > $#w;
    my $sub = flat($w[$k]);
    my $verb = $k < $#w ? flat($w[$k + 1]) // '' : '';
    if (!defined $sub) { ask("(a gh command word that cannot be read)") if $runs; return }
    if (!$GH{$sub}) { ask("gh $sub (an alias or extension may run gh api)") if $runs; return }
    if ($sub eq 'alias' && $verb =~ /^(?:set|import)$/) { ask("gh alias $verb (can make an alias run gh api)"); return }
    deny(join ' ', 'gh', @w[$k .. $#w]) if $sub eq 'api';
    gh_jq(@w[$k + 1 .. $#w]);
}

# gh's --jq (-q) runs gojq, which has env and $ENV like jq (checked against
# gh 2.x: `--jq '$ENV|length'` counts the session's variables).
# NOTE: pflag lets -q close a short cluster with its value glued on (-qenv,
# -Lq env), so any cluster holding a q is read as -q: a value that merely
# holds a q costs a check, never a missed filter. A word the guard cannot
# read may itself be --jq=env, so it asks.
sub gh_jq {
    my @w = @_;
    for (my $k = 0; $k <= $#w; $k++) {
        my $f = flat($w[$k]);
        if (!defined $f) { ask("gh $w[$k] (a word the guard cannot read may be a --jq filter)"); return }
        last if $f eq '--';
        my $filter;
        if ($f =~ /^--jq(=(.*))?$/s) { $filter = $1 ? $2 : flat($w[++$k] // '') }
        elsif ($f =~ /^-[A-Za-z]*q(.*)$/s) { $filter = length $1 ? $1 : flat($w[++$k] // '') }
        else { next }
        if (!defined $filter) { ask("gh --jq $w[$k] (a filter the guard cannot read)"); return }
        my $why = jq_filter_problem($filter);
        if ($why) { ask("gh --jq '$filter' ($why)"); return }
    }
}

# NOTE: guard.sh's plain-words.pl already blocks a command word built from an
# expansion. This repeats it so the helper fails closed on its own.
if (my $p = ShellWords::problem($cmd)) { ask("($p)"); exit 0 }
check($cmd, 0);
