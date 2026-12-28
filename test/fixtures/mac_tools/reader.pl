#!/usr/bin/env perl
# The reader of the stand-ins of this folder (see tool, which says what they
# copy). reader.pl <awk|cut|sed|tr> <the real tool> <its arguments>...
#
# A tool that does not decode characters is started as it is. Any other gets
# its text up to the first byte that is no part of whole UTF-8: a file it
# names as a copy that ends there, its standard input through a pipe.
use strict;
use warnings;
no warnings "exec";                       # what stands behind an exec runs where it fails
use Errno qw(EINTR);
use File::Temp ();
use POSIX qw(:sys_wait_h);

my ($name, $real, @args) = @ARGV;
my $END = "\001the first bad byte\001";       # the record behind the last whole one, for awk
my $CHAR = qr/[\x00-\x7f]+|[\xc2-\xdf][\x80-\xbf]|\xe0[\xa0-\xbf][\x80-\xbf]
  |[\xe1-\xec\xee\xef][\x80-\xbf]{2}|\xed[\x80-\x9f][\x80-\xbf]
  |\xf0[\x90-\xbf][\x80-\xbf]{2}|[\xf1-\xf3][\x80-\xbf]{3}|\xf4[\x80-\x8f][\x80-\xbf]{2}/x;

sub as_it_is { exec { $real } $name, @args; print STDERR "$name: cannot start $real\n"; exit 127 }

# How much of a text is whole UTF-8.
sub whole {
  my ($text) = @_;
  return length $text if $text !~ /[\x80-\xff]/;
  pos($text) = 0;
  1 while $text =~ /\G$CHAR/gc;
  return pos($text) || 0;
}

# The part of a text the tool still reads, or undef where the text is whole:
# awk and sed up to the start of the bad line, cut and tr up to the byte.
sub in_front {
  my ($text) = @_;
  my $n = whole($text);
  return undef if $n == length $text;
  $n = rindex(substr($text, 0, $n), "\n") + 1 if $name eq "awk" || $name eq "sed";
  return substr($text, 0, $n);
}

# awk: its options, its program and its operands.
my (@opt, @operand, $prog);
if ($name eq "awk") {
  my ($mark, @rest) = ("", @args);
  while (@rest && $rest[0] =~ /^-./) {
    my $o = shift @rest;
    last if $o eq "--";
    as_it_is() if $o !~ /^-([Fvf])(.*)$/s;
    my ($k, $v) = ($1, $2);
    $v = shift @rest if $v eq "";
    if ($k eq "f") {
      open my $h, "<", $v or as_it_is();
      local $/;
      $prog = (defined $prog ? "$prog\n" : "") . <$h>;
      next;
    }
    $mark = $v if $k eq "F";
    push @opt, "-$k", $v;
  }
  $prog = shift @rest if !defined $prog;
  as_it_is() if !defined $prog;
  @operand = @rest;
  # The program without its texts and comments, a text of two characters or
  # more given to FS kept in mind.
  $mark = $1 if $prog =~ /\bFS\s*=\s*"((?:\\.|[^"\\])*)"/;
  (my $code = $prog) =~ s/"(?:\\.|[^"\\])*"/S/gs;
  $code =~ s/#[^\n]*//g;
  my $regex = $code =~ /~|\b(?:g?sub|match)\s*\(/
    || $code =~ m{(?:\A|[(,&|!\{\};\n])\s*/[^\n]*/}
    || (length $mark > 1 && $mark !~ /^\\.$/);
  as_it_is() if !$regex;
  # BEGIN alone reads no text.
  my $body = $code;
  1 while $body =~ s/\A\s*BEGIN\s*(\{(?:[^{}]++|(?1))*\})//;
  as_it_is() if $body =~ /\A\s*\z/;
} elsif ($name eq "sed") {
  my ($script, @rest) = (undef, @args);
  while (@rest && $rest[0] =~ /^-./) {
    my $o = shift @rest;
    last if $o eq "--";
    push @opt, $o;
    if ($o =~ /^-[nEru]*e$/) {
      as_it_is() if !@rest;
      $script = (defined $script ? "$script\n" : "") . $rest[0];
      push @opt, shift @rest;
    } elsif ($o !~ /^-[nEru]+$/) {
      as_it_is();
    }
  }
  if (!defined $script) {
    as_it_is() if !@rest;
    $script = $rest[0];
    push @opt, shift @rest;
  }
  @operand = @rest;
  as_it_is() if $script =~ /\A[\s0-9\$,;!pdq]*\z/;
} elsif ($name eq "cut") {
  my ($chars, @rest) = (0, @args);
  while (@rest && $rest[0] =~ /^-./) {
    my $o = shift @rest;
    push @opt, $o;
    last if $o eq "--";
    $chars = 1 if $o =~ /^-c/;
    push @opt, shift @rest if $o =~ /^-[bcdf]$/ && @rest;
  }
  @operand = @rest;
  as_it_is() if !$chars;
} else {
  @opt = @args;
}

# The files it names, in their order. One that is no regular file (the pipe of
# a process substitution, standard input) is taken whole first.
my ($bad, @files, @kept) = (undef);
for my $f (@operand) {
  if ($name eq "awk" && $f =~ /^[A-Za-z_]\w*=/) { push @files, $f; next }
  if ($f ne "-" && (!-e $f || -d $f)) { push @files, $f; next }
  my $h;
  if ($f eq "-") { $h = \*STDIN } else { open $h, "<", $f or do { push @files, $f; next } }
  binmode $h;
  my $text = do { local $/; <$h> };
  $text = "" if !defined $text;
  my $front = in_front($text);
  if (!defined $front && $f ne "-" && -f $f) { push @files, $f; next }
  my $copy = File::Temp->new(TEMPLATE => "mac-tool.XXXXXXXX", TMPDIR => 1);
  binmode $copy;
  print $copy defined $front ? $front : $text;
  print $copy "$END\n" if defined $front && $name eq "awk";
  close $copy;
  push @kept, $copy;
  push @files, $copy->filename;
  if (defined $front) { $bad = $f eq "-" ? "stdin" : $f; last }
}
my $piped = !grep { $name ne "awk" || !/^[A-Za-z_]\w*=/ } @operand;
as_it_is() if !$piped && !@kept;

# The program of awk ends at the record behind the last whole one, by a KILL
# of the awk itself: an exit would run its END.
my @run = (@opt, @files);
@run = (@opt, "--", "\$0 == \"\\001the first bad byte\\001\" { fflush(); system(\"kill -9 \$PPID\") }\n$prog", @files)
  if $name eq "awk";

my ($from, $to);
if ($piped) { pipe $from, $to or die "$name: pipe: $!\n" }
my $pid = fork;
die "$name: fork: $!\n" if !defined $pid;
if (!$pid) {
  if ($piped) { close $to; open STDIN, "<&", $from or exit 127; close $from }
  exec { $real } $name, @run;
  exit 127;
}

my $status;
if ($piped) {
  close $from;
  local $SIG{PIPE} = "IGNORE";
  my $give = sub {
    my ($s, $o) = ($_[0], 0);
    while ($o < length $s) {
      my $n = syswrite $to, $s, length($s) - $o, $o;
      next if !defined $n && $! == EINTR;
      return 0 if !defined $n;
      $o += $n;
    }
    return 1;
  };
  my $rest = "";
  while (1) {
    # A tool that has ended is not kept waiting for by a slow writer.
    my $in = "";
    vec($in, fileno(STDIN), 1) = 1;
    my $ready = select $in, undef, undef, 0.2;
    if ($ready <= 0) {
      if (waitpid($pid, WNOHANG) == $pid) { $status = $?; last }
      next;
    }
    my $n = sysread STDIN, my $buf, 65536;
    next if !defined $n && $! == EINTR;
    my $text = $rest . ($buf // "");
    # A line, or a character at the end, may go on in the next read.
    if ($n) {
      my $k = rindex($text, "\n") + 1;
      $rest = substr($text, $k);
      $text = substr($text, 0, $k);
    }
    my $front = in_front($text);
    if (defined $front) {
      $bad = "stdin";
      $give->($front) and $name eq "awk" and $give->("$END\n");
      last;
    }
    last if !$give->($text) || !$n;
  }
  close $to;
}
if (!defined $status) {
  1 while waitpid($pid, 0) < 0 && $! == EINTR;
  $status = $?;
}
@kept = ();

my $sig = $status & 127;
if (defined $bad) {
  if ($name eq "awk" && $sig == 9) {
    print STDERR "awk: towc: multibyte conversion failure on: '...'\n";
    exit 2;
  }
  if ($name ne "awk" && $status == 0) {
    if ($name eq "cut") { print STDERR "cut: $bad: Illegal byte sequence\n"; exit 74 }
    print STDERR $name eq "tr" ? "tr: Illegal byte sequence\n" : "sed: RE error: illegal byte sequence\n";
    exit 1;
  }
}
# Its reader left: it ends the same way, without a word.
if ($sig) { $SIG{PIPE} = "DEFAULT"; kill $sig, $$; sleep 1; exit 128 + $sig }
exit($status >> 8);
