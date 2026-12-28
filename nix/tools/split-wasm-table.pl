#!/usr/bin/env perl
# Fit a GHC-Wasm module into a host that caps the function table.
#
# GHC gives nearly every code block a table slot, because its generated code
# returns the next block's index to one trampoline instead of calling it.
# Nix's pooling allocator allows 20000 slots. This moves a run of slots that
# hold only GHC code out of the table and into a dispatcher that calls those
# functions directly. Function pointers keep their values; the remaining
# indirect calls subtract the gap. Reads and writes the text format.
use strict;
use warnings;

my $limit = shift // 16384;
my @lines = <STDIN>;
my (%type_of, $code_type, $elem_line, $table_line, $last_function_end, $in_function);
my $functions = 0;

for my $i (0 .. $#lines) {
  my $line = $lines[$i];
  if ($line =~ /^  \(type \(;(\d+);\) \(func \(result i32\)\)\)/) { $code_type //= $1 }
  elsif ($line =~ /^  \(import .*\(func \(;(\d+);\) \(type (\d+)\)/) { $type_of{$1} = $2; $functions = $1 + 1 }
  elsif ($line =~ /^  \(func \(;(\d+);\) \(type (\d+)\)/) { $type_of{$1} = $2; $functions = $1 + 1; $in_function = 1 }
  elsif ($line =~ /^  \(table /) { die "expected one table\n" if defined $table_line; $table_line = $i }
  elsif ($line =~ /^  \(elem /) { die "expected one element segment\n" if defined $elem_line; $elem_line = $i }
  if ($in_function && $line =~ /^  \)$/) { $last_function_end = $i; $in_function = 0 }
}
die "no GHC code type\n" unless defined $code_type;
die "expected one fully static element segment\n"
  unless defined $elem_line && $lines[$elem_line] =~ /^  \(elem \(;0;\) \(i32\.const (\d+)\) func ([\d ]+)\)$/;
my ($base, @slots) = ($1, split / /, $2);
my $excess = $base + @slots - $limit;
if ($excess <= 0) { print @lines; exit }

# The longest run of GHC code slots supplies the ones to move.
my ($start, $length, $run) = (0, 0, 0);
for my $i (0 .. $#slots) {
  $run = $type_of{$slots[$i]} == $code_type ? $run + 1 : 0;
  ($start, $length) = ($i - $run + 1, $run) if $run > $length;
}
die "only $length consecutive GHC slots, need $excess\n" if $length < $excess;
my @moved = splice @slots, $start, $excess;
my ($low, $high) = ($base + $start, $base + $start + $excess);

my ($dispatch, $remap) = ($functions, $functions + 1);
my $trampolines = 0;
for (@lines) {
  next unless /^ +call_indirect /;
  if (s/call_indirect \(type $code_type\)/call $dispatch/) { $trampolines++ }
  else { s/^( +)(call_indirect \(type \d+\))/$1call $remap\n$1$2/ or die "unsupported call: $_" }
}
die "expected one trampoline, found $trampolines\n" unless $trampolines == 1;
die "table is used directly\n" if grep { /^ +(table\.|return_call_indirect|ref\.func)/ } @lines;

my (%block, @targets, @distinct);
for my $f (@moved) {
  unless (exists $block{$f}) { $block{$f} = @distinct; push @distinct, $f }
  push @targets, $block{$f};
}
my $default = @distinct;
my @added = (
  "  (func (;$dispatch;) (param i32) (result i32)\n",
  "    block\n", "    block\n" x $default,
  "    local.get 0\n    i32.const $low\n    i32.sub\n    br_table @targets $default\n    end\n",
  (map { "    call $_\n    return\n    end\n" } @distinct),
  "    local.get 0\n    call $remap\n    call_indirect (type $code_type)\n  )\n",
  "  (func (;$remap;) (param i32) (result i32)\n",
  "    local.get 0\n    i32.const $excess\n    i32.sub\n    local.get 0\n",
  "    local.get 0\n    i32.const $high\n    i32.ge_u\n    select\n  )\n",
);
$lines[$elem_line] = "  (elem (;0;) (i32.const $base) func @slots)\n";
$lines[$table_line] =~ s/\d+ \d+ funcref/$limit $limit funcref/ or die "unexpected table\n";
splice @lines, $last_function_end + 1, 0, @added;
print @lines;
