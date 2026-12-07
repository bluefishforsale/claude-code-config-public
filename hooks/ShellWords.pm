package ShellWords;
# The guard helpers read command text, but the shell runs whatever that text
# expands to. Four rounds of review each beat a name check with a new spelling
# ($'\x67h', ${G}h, $(printf gh), ansib?e-playbook, ${A}ble-playbook), because
# a name check has to guess what an expansion becomes. This module removes the
# guess: a word the shell will run as a program must be written plainly, so
# every later name check only ever sees literals.
#
# problem($cmd) returns undef when every command word is a plain literal, else
# a short reason naming the first word that is not.
#
# Command position is the first word of each command (after VAR=value
# assignments and the keywords if/then/else/elif/do/while/until/!/time), the
# command inside $( ), backticks, <( ) and >( ), and the script of bash -c /
# sh -c. After a wrapper that runs its arguments (sudo, env, xargs, exec,
# timeout, eval and the like), every following word must be plain too, since
# the wrapper picks its command out of them.
use strict;
use warnings;

my $LIT = qr{^(?:~/)?[A-Za-z0-9_./+-]+$};
my $ARG = qr{^(?:~/)?[A-Za-z0-9_./+=:,@%-]+$};
my %KEYWORD = map { $_ => 1 } qw(if then else elif do while until ! coproc);
my %SKIPSEG = map { $_ => 1 } qw(for select case);
my %OK      = map { $_ => 1 } ('[', '[[', ']]', ':', 'fi', 'done', 'esac', 'function');
my %SHELL   = map { $_ => 1 } qw(bash sh zsh dash ksh);
my %WRAPPER = map { $_ => 1 } qw(sudo doas env xargs exec command builtin nohup nice
    ionice timeout gtimeout stdbuf watch flock caffeinate chronic unbuffer script parallel
    nsenter chroot su runuser setsid taskset strace ltrace eval);

# Index just past the quoted string opening at $i ('..' or ".." with \ escapes).
sub skip_quote {
    my ($s, $i) = @_;
    my $q = substr($s, $i, 1);
    my $j = $i + 1;
    while ($j < length $s) {
        my $c = substr($s, $j, 1);
        return $j + 1 if $c eq $q;
        $j += ($c eq '\\' && $q eq '"') ? 2 : 1;
    }
    die "an unclosed quote could not be followed\n";
}

# Reads a heredoc delimiter word starting at $i (just past << or <<-) the way
# the shell does, quotes and all, and returns (delimiter, quoted, index past
# it). Only a plain word or one wholly quoted word is accepted: E'OF', "E"OF
# and \EOF are legal shell but leave the delimiter, and so where the body
# ends, a guess (review of #32).
sub heredoc_delim {
    my ($s, $i) = @_;
    $i++ while $i < length $s && substr($s, $i, 1) =~ /[ \t]/;
    my $j = $i;
    $j++ while $j < length $s && substr($s, $j, 1) !~ /[\s;&|()<>]/;
    my $word = substr($s, $i, $j - $i);
    return ($word, 0, $j) if $word =~ /^[A-Za-z0-9_.-]+$/;
    return ($2, 1, $j) if $word =~ /^(['"])([A-Za-z0-9_.-]+)\1$/;
    die "a heredoc delimiter that is not one plain or one fully quoted word\n";
}

# Index of the ) closing the ( at $i, skipping quoted text.
sub close_paren {
    my ($s, $i) = @_;
    my $depth = 0;
    my $j = $i;
    while ($j < length $s) {
        my $c = substr($s, $j, 1);
        if ($c eq '\\') { $j += 2; next }
        if ($c eq "'" || $c eq '"') { $j = skip_quote($s, $j); next }
        # A heredoc body inside $( ) is text, apostrophes and all: skip from
        # the end of its line to the delimiter line.
        if (substr($s, $j) =~ /^<<(-?)(?!<)/) {
            my $tabs = $1;
            my ($delim, undef, $after) = heredoc_delim($s, $j + 2 + length $tabs);
            my $nl = index($s, "\n", $after);
            die "a heredoc was never closed\n" if $nl < 0;
            $j = $nl + 1;
            while (1) {
                my $e = index($s, "\n", $j);
                my $line = $e < 0 ? substr($s, $j) : substr($s, $j, $e - $j);
                $line =~ s/^\t+// if $tabs;
                die "a heredoc was never closed\n" if $e < 0 && $line ne $delim;
                $j = $e < 0 ? length $s : $e + 1;
                last if $line eq $delim;
            }
            next;
        }
        $depth++ if $c eq '(';
        return $j if $c eq ')' && --$depth == 0;
        $j++;
    }
    die "an unbalanced ( could not be followed\n";
}

sub close_backtick {
    my ($s, $i) = @_;
    my $j = $i + 1;
    while ($j < length $s) {
        my $c = substr($s, $j, 1);
        return $j if $c eq '`';
        $j += $c eq '\\' ? 2 : 1;
    }
    die "an unclosed backtick could not be followed\n";
}

# Splits a command line into commands of words, each word [raw text, the
# redirect operator it is the target of, or 0]. Command lines nested in $( ), backticks, <( ) and >( ) are
# returned separately. Dies with a reason on input it cannot follow.
sub lex {
    my ($s) = @_;
    my (@segs, @nested, @cur, @heredocs, $w);
    my $target = 0;
    my $end_word = sub { if (defined $w) { push @cur, [$w, $target]; $target = 0 } undef $w };
    my $end_seg  = sub { $end_word->(); push @segs, [@cur] if @cur; @cur = () };
    my $len = length $s;
    my $i = 0;
    while ($i < $len) {
        my $c = substr($s, $i, 1);
        my $rest = substr($s, $i);
        if ($c eq "\n") {
            $end_seg->();
            $i++;
            # Heredoc bodies follow the line that opened them. A quoted
            # delimiter keeps the body literal; an unquoted one expands it.
            while (my $h = shift @heredocs) {
                my ($delim, $tabs, $expands) = @$h;
                my $body = '';
                while ($i < $len) {
                    my $nl = index($s, "\n", $i);
                    my $line = $nl < 0 ? substr($s, $i) : substr($s, $i, $nl - $i);
                    $i = $nl < 0 ? $len : $nl + 1;
                    my $cmp = $line;
                    $cmp =~ s/^\t+// if $tabs;
                    last if $cmp eq $delim;
                    $body .= "$line\n";
                }
                die "a heredoc with an unquoted delimiter runs \$( ) or backticks in its body\n"
                    if $expands && $body =~ /\$\(|`/;
            }
            next;
        }
        if ($c eq ' ' || $c eq "\t") { $end_word->(); $i++; next }
        if ($rest =~ /^(?:&>>?|<<<|<<-?|<>|>>|>\||[<>]&[\d-]?|[<>])/ && $rest !~ /^[<>]\(/) {
            my $op = $&;
            if (defined $w && $w =~ /^\d+$/) { undef $w } else { $end_word->() }
            $i += length $op;
            if ($op =~ /^<<-?$/) {
                my ($delim, $quoted, $after) = heredoc_delim($s, $i);
                push @heredocs, [$delim, $op eq '<<-', !$quoted];
                $i = $after;
                next;
            }
            $target = $op unless $op =~ /&[\d-]$/;
            next;
        }
        if ($c =~ /[;&|()]/) { $end_seg->(); $i++; next }
        if (!defined $w && $c eq '#') { my $nl = index($s, "\n", $i); $i = $nl < 0 ? $len : $nl; next }
        if (!defined $w && ($c eq '{' || $c eq '}') && $rest =~ /^.(?:[\s;]|$)/s) { $end_seg->(); $i++; next }
        if ($rest =~ /^(?:\$\(|[<>]\()/) {
            my $open = $i + length($&) - 1;
            my $close = close_paren($s, $open);
            push @nested, substr($s, $open + 1, $close - $open - 1);
            $w .= substr($s, $i, $close - $i + 1);
            $i = $close + 1;
            next;
        }
        if ($c eq '`') {
            my $k = close_backtick($s, $i);
            push @nested, substr($s, $i + 1, $k - $i - 1);
            $w .= substr($s, $i, $k - $i + 1);
            $i = $k + 1;
            next;
        }
        if ($c eq "'") {
            my $k = skip_quote($s, $i);
            $w .= substr($s, $i, $k - $i);
            $i = $k;
            next;
        }
        if ($c eq '"') {
            my $k = $i + 1;
            while (1) {
                die "an unclosed quote could not be followed\n" if $k >= $len;
                my $d = substr($s, $k, 1);
                last if $d eq '"';
                if ($d eq '\\') { $k += 2; next }
                if (substr($s, $k, 2) eq '$(') {
                    my $close = close_paren($s, $k + 1);
                    push @nested, substr($s, $k + 2, $close - $k - 2);
                    $k = $close + 1;
                    next;
                }
                if ($d eq '`') {
                    my $e = close_backtick($s, $k);
                    push @nested, substr($s, $k + 1, $e - $k - 1);
                    $k = $e + 1;
                    next;
                }
                $k++;
            }
            $w .= substr($s, $i, $k - $i + 1);
            $i = $k + 1;
            next;
        }
        if ($c eq '\\') { $w .= substr($s, $i, 2); $i += 2; next }
        $w .= $c;
        $i++;
    }
    $end_seg->();
    die "a heredoc was never closed\n" if @heredocs;
    return (\@segs, \@nested);
}

# The text of a bash -c script word with its quotes taken off. Only a word
# that is wholly one quoted string, or plain, is unquoted.
sub unquote {
    my ($w) = @_;
    return $1 if $w =~ /^'([^']*)'$/s;
    return $1 if $w =~ /^"([^"\\\$`]*)"$/s;
    return $w if $w =~ $ARG;
    return undef;
}

sub problem {
    my ($cmd, $depth) = @_;
    $depth //= 0;
    return "commands nested too deep to check" if $depth > 5;
    $cmd =~ s/\\\n//g;
    my ($segs, $nested) = eval { lex($cmd) };
    if (!$segs) { (my $e = $@) =~ s/\n$//; return $e }
    for my $sub (@$nested) {
        my $p = problem($sub, $depth + 1);
        return $p if $p;
    }
    for my $seg (@$segs) {
        my $p = command_problem([map { $_->[0] } grep { !$_->[1] } @$seg], $depth);
        return $p if $p;
    }
    return undef;
}

sub base { (my $b = $_[0]) =~ s{.*/}{}; return $b }

# One command's words, command word first (after assignments and keywords).
sub command_problem {
    my ($words, $depth) = @_;
    my @w = @$words;
    while (@w) {
        if ($w[0] =~ /^[A-Za-z_]\w*\+?=/) { shift @w; next }
        # time takes -p and --; review of #32 found `time -p cmd` judged -p.
        if ($w[0] eq 'time') { shift @w; shift @w while @w && $w[0] =~ /^(?:-p|--)$/; next }
        if ($KEYWORD{$w[0]}) { shift @w; next }
        last;
    }
    return undef unless @w;
    return undef if $SKIPSEG{$w[0]} || $OK{$w[0]};
    my $first = shift @w;
    return "the command word `$first` is not plain text" unless $first =~ $LIT && $first !~ /^-/;
    my $base = base($first);
    return gh_problem(\@w) if $base eq 'gh';
    return shell_problem(\@w, $depth) if $SHELL{$base};
    return xargs_problem(\@w, $depth) if $base eq 'xargs';
    return trap_problem(\@w, $depth) if $base eq 'trap';
    return source_problem(\@w) if $base eq 'source' || $base eq '.';
    return undef unless $WRAPPER{$base};
    # eval runs its arguments as a command line, judged as one.
    if ($base eq 'eval') {
        for my $x (@w) { return "`$x` after eval is not plain text, and eval runs it" unless $x =~ $ARG }
        return command_problem(\@w, $depth);
    }
    # The other wrappers run one of their words. Every word up to a shell,
    # xargs, trap, source or gh must be plain; from there on that command's
    # own rule applies, as if it stood first.
    for my $i (0 .. $#w) {
        my $b = base($w[$i]);
        return command_problem([@w[$i .. $#w]], $depth)
            if $SHELL{$b} || $b eq 'xargs' || $b eq 'trap' || $b eq 'source' || $b eq 'gh';
        return "`$w[$i]` after $base is not plain text, and $base may run it" unless $w[$i] =~ $ARG;
    }
    return undef;
}

# gh picks its action from the next two words (pr create, issue edit), and
# the body-file rules key on them, so they are held to plain text too.
# Global flags before them (-R o/r) are skipped, and held plain as well.
sub gh_problem {
    my @w = @{ $_[0] };
    my $named = 0;
    while ($named < 2 && @w) {
        my $x = shift @w;
        return "`$x` after gh is not plain text, and gh takes its command from it" unless $x =~ $ARG;
        if ($x eq '-R' || $x eq '--repo') {
            my $v = shift(@w) // '';
            return "`$v` after gh is not plain text, and gh takes its command from it" unless $v =~ $ARG;
            next;
        }
        $named++ unless $x =~ /^-/;
    }
    return undef;
}

# A shell runs a -c string, a script file, or whatever arrives on stdin. The
# last is a pipe, a here-string or a redirect the guard never reads as
# commands (echo cmd | bash, bash <<<'..', sh < f), so a shell needs a -c or
# a plain script path, and -s or -i, which force stdin, are refused.
sub shell_problem {
    my ($words, $depth) = @_;
    my @w = @$words;
    while (@w) {
        my $x = shift @w;
        if ($x =~ /^-\w*c\w*$/) {
            my $script = unquote(shift(@w) // '');
            return "a bash -c script that is not one plain quoted string" unless defined $script;
            return problem($script, $depth + 1);
        }
        return "a shell told to read commands from stdin" if $x =~ /^-\w*[si]/ || $x eq '-';
        if ($x =~ /^[-+][oO]$/ || $x =~ /^--(?:rcfile|init-file)$/) { shift @w; next }
        if ($x eq '--') { $x = shift(@w) // last }
        elsif ($x =~ /^[-+]/) { next }
        return $x =~ $LIT ? undef : "a shell script path that is not plain text";
    }
    return "a shell with no -c and no script file reads its commands from stdin, which the guard cannot see";
}

# xargs runs the first word after its options with stdin items appended. That
# word must be a plain command, not missing and not the {} or -I placeholder,
# and every word after xargs must be plain apart from the placeholder.
my %XARGS_VALUE = map { $_ => 1 } qw(I J L P R S a d E n s);
sub xargs_problem {
    my ($words, $depth) = @_;
    my @w = @$words;
    my $ph;
    while (@w) {
        my $x = $w[0];
        last if $x !~ /^-/;
        shift @w;
        last if $x eq '--';
        if ($x =~ /^-(\w)(.*)$/ && $XARGS_VALUE{$1}) {
            my $v = $2 ne '' ? $2 : shift(@w) // '';
            $ph = $v if $1 eq 'I' || $1 eq 'J';
            return "`$v` after xargs is not plain text" unless $v =~ $ARG || $v eq '{}';
            next;
        }
        return "`$x` after xargs is not plain text" unless $x =~ $ARG;
    }
    return "xargs with no command of its own" unless @w;
    my $cmd = $w[0];
    return "xargs runs `$cmd`, which is not a plain command word"
        if $cmd !~ $LIT || $cmd =~ /^-/ || (defined $ph && index($cmd, $ph) >= 0);
    # A shell's -c script is a quoted string, judged by the shell rule.
    return command_problem(\@w, $depth) if $SHELL{base($cmd)};
    for my $x (@w[1 .. $#w]) {
        my $y = $x;
        $y =~ s/\Q$ph\E//g if defined $ph && length $ph;
        $y =~ s/\{\}//g;
        next if $y eq '';
        return "`$x` after xargs is not plain text, and xargs may run it" unless $y =~ $ARG;
    }
    return command_problem(\@w, $depth);
}

# trap's first argument is a command line run later; it is judged now.
sub trap_problem {
    my ($words, $depth) = @_;
    my $a = $words->[0] // '';
    return undef if $a eq '' || $a eq '-' || $a =~ /^-[lp]$/ || $a eq "''" || $a eq '""';
    my $script = unquote($a);
    return "a trap action that is not one plain quoted string" unless defined $script;
    return problem($script, $depth + 1);
}

# source and . run a file; it must be a plain path, and not stdin or a pipe.
sub source_problem {
    my ($words) = @_;
    my $f = $words->[0] // '';
    return "source of `$f`, which is not a plain file path"
        if $f !~ $LIT || $f =~ m{^/dev/|^/proc/};
    return undef;
}

1;
