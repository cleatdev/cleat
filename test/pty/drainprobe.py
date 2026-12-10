#!/usr/bin/env python3
# Whether the screen kit's drain (_ui_settle in bin/cleat) waits for the
# terminal to read a frame, on a real pseudo-terminal. For ui_kit.bats, on a
# Mac alone: a Linux pty never waits for a drain, so there the call returns
# at once and this says so.
#
#   python3 drainprobe.py <bin/cleat without its strict mode>
#
# A child bash sources the file, decides whether to drain as a region does,
# writes a frame of 600 bytes to the terminal, says so on a pipe of its own
# and calls the drain. Nobody reads the terminal for a tenth of a second.
# Then the frame is read whole. One line is printed:
#
#   drained after the read: status 0, drain on   the call waited, as on a Mac
#   returned before the frame was read           it did not wait
#   ...                                          anything else that went wrong
#
# python3 3.9 and later.
import os
import pty
import select
import subprocess
import sys
import time

FRAME = 600
CHILD = r'''
exec 3>&"$2"
source "$1"
_ui_settle arm
printf "%s" "$(printf "%0600d" 0)"
echo wrote >&3
_ui_settle
echo "done $_UI_SETTLE" >&3
'''


def line_from(fd, deadline):
    buf = b""
    while not buf.endswith(b"\n"):
        left = deadline - time.monotonic()
        if left <= 0:
            return None
        r, _, _ = select.select([fd], [], [], left)
        if not r:
            return None
        b = os.read(fd, 1)
        if not b:
            return None
        buf += b
    return buf.decode().strip()


def main():
    master, slave = pty.openpty()
    rd, wr = os.pipe()
    child = subprocess.Popen(["bash", "-c", CHILD, "_", sys.argv[1], str(wr)], stdin=slave,
                             stdout=slave, stderr=slave, pass_fds=(wr,))
    os.close(slave)
    os.close(wr)
    try:
        if line_from(rd, time.monotonic() + 30) != "wrote":
            print("the child never wrote its frame")
            return
        time.sleep(0.1)
        r, _, _ = select.select([rd], [], [], 0)
        if r:
            print("returned before the frame was read")
            return
        got = 0
        end = time.monotonic() + 10
        while got < FRAME and time.monotonic() < end:
            r, _, _ = select.select([master], [], [], 0.5)
            if r:
                got += len(os.read(master, 4096))
        if got < FRAME:
            print("the frame was not read whole: %d bytes" % got)
            return
        done = line_from(rd, time.monotonic() + 10)
        if done is None:
            print("the call did not return after the frame was read")
            return
        child.wait(timeout=10)
        print("drained after the read: status %d, drain %s"
              % (child.returncode, "on" if done == "done 1" else "off"))
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()


if __name__ == "__main__":
    main()
