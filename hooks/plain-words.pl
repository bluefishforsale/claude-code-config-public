#!/usr/bin/env perl
# guard.sh's first content rule: prints a reason when a word the shell will run
# as a program is not plain text. ShellWords.pm holds the rule and the why.
#
# Usage: plain-words.pl < command
use strict;
use warnings;
use FindBin;
use lib $FindBin::RealBin;
use ShellWords;

my $cmd = do { local $/; <STDIN> } // '';
my $p = ShellWords::problem($cmd);
print "$p\n" if $p;
