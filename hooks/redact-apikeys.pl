#!/usr/bin/env perl
# Reads a PostToolUse hook payload on stdin and prints a hook response that
# masks API key values in .tool_response, or nothing when there is none.
# redact-apikeys.sh holds the why; this holds the patterns.
#
# The response keeps the tool's shape (only string values change), because
# Claude Code ignores an updatedToolOutput that does not match the tool's
# output shape and shows the original instead. A plain "[withheld]" string
# was tried and the raw output came through.
use strict;
use warnings;
use JSON::PP;

my $WITHHELD = '[output withheld: redaction failed]';
# URL-encoding, applied up to four times (%5F, %255F, %25255F, ...).
my $pct = qr/%(?:25){0,3}/;
# The name, also URL-encoded (api%5Fkey, api%255Fkey, api%2Dkey).
# NOTE: redact-apikeys.sh skips perl unless the payload matches api.{0,16}key.
# That gate must stay looser than every spelling here, or perl never sees the
# ones it misses (a gate of api([-_]|%5f|%2d)?key let api%255Fkey through).
# The longest middle here is %252525 plus 5F, nine characters.
my $marker = qr/api(?:[-_]|${pct}5[fF]|${pct}2[dD])?key/i;
# An optional quote, escaped any number of times (\"api_key\" inside a JSON
# string inside JSON).
my $q = qr/(?:\\*["'])?/;
# key, optional closing quote, separator (: or =, = URL-encoded), optional
# opening quote. Covers query strings, headers, JSON, YAML and ini. The value
# stops at a backslash so an escaped closing quote ends it.
my $sep = qr/$q[ \t]*(?:[:=]|${pct}3[dD])[ \t]*$q/;
# NOTE: a value starting with $ or { is a reference ($SERVICE_KEY, ${KEY},
# {{ myservice_api_key }}), not a key. Masking it would make an Edit built from
# a Read of that script stop matching the file, for no gain. [ is the mask.
my $ref = qr/[\$\{\[]/;
# What is left after masking that still looks like a key being set: the name,
# a separator and a value that is neither a reference nor the mask.
my $leftover = qr/$marker[\\"' \t]*(?:[:=]|${pct}3[dD])[\\"' \t]*(?!$ref)[A-Za-z0-9]/;

sub mask {
    my ($s) = @_;
    $s =~ s/($marker$sep)(?!$ref)[^\s"'&,;<>\\]+/$1\[REDACTED]/g;
    $s =~ s/(<$marker>)(?!$ref)[^<]+(?=<\/)/$1\[REDACTED]/g;
    # NOTE: fail closed per string. A spelling the patterns above did not
    # foresee shows up here as the name and a separator with a live value
    # still after them, and then the whole string is withheld rather than
    # guessed at. Only a name with a separator triggers it, so prose and code
    # that merely mention api keys read back unchanged.
    return $WITHHELD if $s =~ $leftover;
    return $s;
}

my $changed = 0;
# NOTE: a value under a key named like an api key is masked whatever it holds,
# because structured output (an MCP structuredContent, a JSON API) carries the
# key as an apiKey field and the string itself never names it.
sub walk {
    my ($v, $f, $key) = @_;
    if (ref $v eq 'HASH')  { $v->{$_} = walk($v->{$_}, $f, $_) for keys %$v; return $v }
    if (ref $v eq 'ARRAY') { $_ = walk($_, $f, $key) for @$v; return $v }
    return $v if ref $v || !defined $v;
    if (defined $key && $key =~ /api[-_]?key/i && $v !~ /^$ref/) { $changed = 1; return '[REDACTED]' }
    my $n = $f->($v);
    $changed = 1 if $n ne $v;
    return $n;
}

my $raw = do { local $/; <STDIN> } // '';
my $in = eval { decode_json($raw) };
# NOTE: unparseable input means no shape to rebuild, so the output cannot be
# withheld; exit 2 at least puts the warning in front of the model.
if (!$in) { print STDERR "redact-apikeys: could not parse the hook payload, output NOT masked\n"; exit 2 }
my $resp = $in->{tool_response};
exit 0 unless defined $resp;

my $out = eval { walk($resp, \&mask) };
if (!defined $out) {
    # Fail closed: any string that could hold a key is dropped whole. Strings
    # without the marker (an enum like "text", a status) keep the shape valid.
    $changed = 0;
    $out = walk(decode_json($raw)->{tool_response}, sub { $_[0] =~ $marker ? $WITHHELD : $_[0] });
}
exit 0 unless $changed;
print encode_json({ hookSpecificOutput => { hookEventName => 'PostToolUse', updatedToolOutput => $out } }), "\n";
