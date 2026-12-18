#!/usr/bin/env python3
# A stand-in for the tool of the screen kit's drain before a key read
# (_ui_settle in bin/cleat, which runs /usr/bin/perl on a Mac). A test
# copies it into a folder of its own and hands its path to the kit through
# _UI_SETTLE_TOOL. Each call adds one line to drain.log in that folder:
#
#   at <offset of stdin, or none>  out <screen|elsewhere|tty|none>
#   PERL5OPT <[value] or unset>  PERL5LIB <[value] or unset>  args <its words>
#
# The offset says how many bytes of a key file the reads before it took, so
# a call made before a read stands at the first byte of that key. out says
# whether its descriptor 1 is the file named screen in that folder (where a
# test sends what the screen writes) or a terminal. It writes a line to its
# stderr, which must never reach the screen. Then it does what the file
# drain.mode in that folder says, one word a line, in order:
#
#   ignore-int   SIGINT ignored from here on
#   sleep <s>    waits that many seconds
#   rc <n>       ends with status n (the default is 0)
#   kill <sig>   ends by that signal (TERM, INT, KILL)
#
# SIGINT keeps its default action unless ignored, so a Ctrl-C ends it by
# the signal as it ends perl. python3 3.9 and later. Leaves no file but its
# log line.
import os
import signal
import sys
import time

signal.signal(signal.SIGINT, signal.SIG_DFL)
here = os.path.dirname(os.path.abspath(sys.argv[0]))

try:
    pos = str(os.lseek(0, 0, os.SEEK_CUR))
except OSError:
    pos = "none"
try:
    if os.isatty(1):
        out = "tty"
    elif os.path.samestat(os.fstat(1), os.stat(os.path.join(here, "screen"))):
        out = "screen"
    else:
        out = "elsewhere"
except OSError:
    out = "none"


def env(name):
    return "[%s]" % os.environ[name] if name in os.environ else "unset"


with open(os.path.join(here, "drain.log"), "a") as f:
    f.write("at %s out %s PERL5OPT %s PERL5LIB %s args %s\n"
            % (pos, out, env("PERL5OPT"), env("PERL5LIB"), " ".join(sys.argv[1:])))
sys.stderr.write("drain stand-in: a word on stderr\n")
sys.stderr.flush()

rc = 0
try:
    with open(os.path.join(here, "drain.mode")) as f:
        steps = [line.split() for line in f if line.strip()]
except OSError:
    steps = []
for step in steps:
    if step[0] == "ignore-int":
        signal.signal(signal.SIGINT, signal.SIG_IGN)
    elif step[0] == "sleep":
        time.sleep(float(step[1]))
        with open(os.path.join(here, "drain.log"), "a") as f:
            f.write("slept\n")
    elif step[0] == "rc":
        rc = int(step[1])
    elif step[0] == "kill":
        sig = getattr(signal, "SIG" + step[1])
        try:
            signal.signal(sig, signal.SIG_DFL)
        except (OSError, ValueError):
            pass
        os.kill(os.getpid(), sig)
        time.sleep(5)
sys.exit(rc)
