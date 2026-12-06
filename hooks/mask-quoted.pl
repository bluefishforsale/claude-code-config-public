#!/usr/bin/env perl
# guard.sh splits a command into segments on ; | & and newline. A separator
# inside a quoted string is text, not a boundary, so this masks those (and only
# those) with "_" before the split. The quoted text itself is kept.
#
# It follows the shell's quoting rules, because the first version used one
# regex and could be steered: `echo \' ; git push --force x ; echo \'` paired the
# two escaped quotes and hid the push between them.
#
# Every doubt resolves toward NOT masking, which leaves the guard splitting too
# much (a false block) and never too little (a missed one):
#   - a heredoc anywhere: the body is not quoted, an apostrophe in it would
#     open a quote that swallows the commands after it. Print the input as is.
#   - a quote still open at the end: same.
#   - a comment: quotes in it are not quotes, and its separators stay unmasked.
#   - anything this does not model, where the shell and this would disagree
#     about which quotes pair up: the ANSI-C form $'..' (and $$'..', which is
#     a PID and a plain quote), a backtick, a command substitution inside
#     double quotes (its ; runs commands), and a # that is neither clearly a
#     comment nor clearly part of a parameter expansion. Print the input as is.
use strict;
use warnings;

local $/;
my $s = <STDIN> // '';
if ($s =~ /<</) { print $s; exit 0 }

sub raw { print $s; exit 0 }

my ($out, $state, $word_start) = ('', 'plain', 1);
my $n = length $s;
for (my $i = 0; $i < $n; $i++) {
  my $c = substr($s, $i, 1);

  if ($state eq 'plain') {
    if ($c eq '\\') {
      # an escaped character is literal, including an escaped separator or a
      # line continuation
      my $next = $i + 1 < $n ? substr($s, ++$i, 1) : '';
      $next =~ tr/;|&\n/____/;
      $out .= $c . $next;
      $word_start = 0;
      next;
    }
    if    ($c eq "'") { $state = 'single' }
    elsif ($c eq '"') { $state = 'double' }
    elsif ($c eq '$' && $i + 1 < $n && substr($s, $i + 1, 1) eq "'") { raw() }
    elsif ($c eq '`') { raw() }
    elsif ($c eq '#') {
      # NOTE: only a # at an unmistakable word start is a comment, and only one
      # right after $ or { ($#, ${#x}) is unmistakably not. The shell also
      # starts a comment after ) < and >, so anything in between is refused
      # instead of guessed: `(true)# it's` followed by a push on the next line
      # hid the push when this took the apostrophe for a quote.
      my $prev = $i > 0 ? substr($s, $i - 1, 1) : '';
      if ($word_start) { $state = 'comment' }
      elsif ($prev ne '$' && $prev ne '{') { raw() }
    }
    $out .= $c;
    $word_start = $c =~ /[\s;|&(]/ ? 1 : 0;
    next;
  }

  if ($state eq 'comment') {
    if ($c eq "\n") { $state = 'plain'; $word_start = 1 }
    $out .= $c;
    next;
  }

  if ($state eq 'single') {
    if ($c eq "'") { $state = 'plain'; $word_start = 0 } else { $c =~ tr/;|&\n/____/ }
    $out .= $c;
    next;
  }

  # double quotes: a backslash escapes the next character, and a command
  # substitution runs commands, so its separators are real ones
  if ($c eq '\\') {
    my $next = $i + 1 < $n ? substr($s, ++$i, 1) : '';
    $next =~ tr/;|&\n/____/;
    $out .= $c . $next;
    next;
  }
  raw() if $c eq '`' || ($c eq '$' && $i + 1 < $n && substr($s, $i + 1, 1) eq '(');
  if ($c eq '"') { $state = 'plain'; $word_start = 0 } else { $c =~ tr/;|&\n/____/ }
  $out .= $c;
}

print(($state eq 'plain' || $state eq 'comment') ? $out : $s);
