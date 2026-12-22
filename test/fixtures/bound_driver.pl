#!/usr/bin/perl
# bound_driver.pl [name=value...] -- COMMAND ARG...: starts COMMAND, sends its
# pid a signal and says how it ended, for the tests of a time limit.
#
#   signals=TERM     what is sent, in this order, a comma between two. Empty
#                    sends nothing.
#   to=pid|group     the pid that was started, or its process group as a
#                    Ctrl-C at a terminal does.
#   times=1          how often the whole is done.
#   step=0           microseconds. Run number i sends after i times this.
#   ready=0          1: send once the command has printed its first line.
#   ignore=          a signal the command is started with ignored.
#   wait=15          seconds a run may take. Every wait here is a poll with
#                    this bound.
#
# It prints one line "status N" for each status another run did not have (128
# and the signal for a death by one, as a shell reads it), the lines the
# command printed in the last run. "left behind" comes when a process of a run
# still held its output 3 seconds after the pid was gone. It stops at the
# first run that was not over in time and says so. Each run is a process
# group of its own, which is killed at its end: nothing outlives the driver.
use POSIX ();
my %o = (signals => "TERM", to => "pid", times => 1, step => 0, ready => 0, ignore => "", wait => 15);
while (@ARGV && $ARGV[0] ne "--") {
  my ($k, $v) = split /=/, shift @ARGV, 2;
  exists $o{$k} or die "no such option: $k\n";
  $o{$k} = $v;
}
shift @ARGV;
my (%seen, $out);
sub taken {                              # what the command prints, up to a line, the end or a time
  my ($r, $line, $until) = @_;
  while (time < $until) {
    return 1 if $line && $out =~ /\n/;
    my $v = "";
    vec($v, fileno($r), 1) = 1;
    next unless select($v, undef, undef, 0.2);
    my $n = sysread($r, $out, 65536, length $out);
    return 1 if defined $n && $n == 0;
  }
  return 0;
}
for my $i (0 .. $o{times} - 1) {
  my $until = time + $o{wait};
  $out = "";
  pipe(my $r, my $w) or die "no pipe\n";
  my $pid = fork;
  defined $pid or die "no fork\n";
  if (!$pid) {
    setpgrp(0, 0);
    $SIG{$_} = "DEFAULT" for qw(TERM INT HUP ALRM);
    $SIG{$o{ignore}} = "IGNORE" if $o{ignore} ne "";
    open(STDOUT, ">&", $w) or POSIX::_exit(126);
    exec { $ARGV[0] } @ARGV or POSIX::_exit(126);
  }
  setpgrp($pid, $pid);
  close $w;
  taken($r, 1, $until) if $o{ready};
  select(undef, undef, undef, $i * $o{step} / 1e6) if $o{step};
  kill($_, $o{to} eq "group" ? -$pid : $pid) for map { POSIX->can("SIG$_")->() } split /,/, $o{signals};
  my $got = 0;
  select(undef, undef, undef, 0.005) while !($got = waitpid($pid, POSIX::WNOHANG())) && time < $until;
  my $st = $?;
  if (!$got) {
    print "not over after $o{wait} seconds, run ", $i + 1, "\n";
    kill -9, $pid;
    waitpid $pid, 0;
    exit 1;
  }
  $st = $st & 127 ? 128 + ($st & 127) : $st >> 8;
  print "status $st\n" unless $seen{$st}++;
  my $gone = taken($r, 0, time + 4);
  kill -9, $pid;
  if (!$gone) { print "left behind, run ", $i + 1, "\n"; exit 1 }
}
print $out;
