#!/usr/bin/env python3
"""keysweep.py: press every key once, each right after a resize. Count the
ones a key reader took for Enter.

  keysweep.py <script>

Runs `bash <script>` in a pseudo-terminal, with the bash that is first in
PATH. The script prints READY, then reads one key at a time for ever and
prints one line for each key: ENTER for an empty key, any other word for the
rest, then a space and the columns it read the window at after the key.
For each byte of the sweep the driver resizes the window (TIOCSWINSZ, to 80
and to 100 columns by turns) and sends SIGWINCH while the script waits in
its read, then the byte. Then it reads the line that answers it.

Why it exists: bash 3.2 runs a trap inside the signal handler while read
waits. A trap that is a simple command drops the temporary environment of
the read it interrupted, the IFS= in front of it. The read then splits its
key on freed memory. A few byte values come back empty in every process.
Which ones depends on where the heap lies, so one key proves nothing and the
whole sweep does. bash 4 and later run the trap after the read. The screen
kit catches no resize now: the signal must change nothing and the window
must still be read at the size it was given.

The sweep is every byte a terminal passes through untouched in both of its
modes: 32 to 126 and 128 to 255. The control bytes are left out because the
terminal acts on some of them between two reads. The script runs under
LC_ALL=C, so a byte is a key on every bash.

Prints one line, `<n> keys after a resize each, <m> read as Enter, <k> read
at the wrong size`, then the bytes that were read as Enter. Exit 0 when every key was answered, 1 when one was not
within the deadline. Python 3.9 standard library only, macOS and Linux.
"""
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

DEADLINE = 10.0
SETTLE = 0.003


def main():
    if len(sys.argv) != 2:
        sys.stderr.write("usage: keysweep.py <script>\n")
        return 2
    keys = list(range(32, 127)) + list(range(128, 256))
    env = dict(os.environ, LC_ALL="C")
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe("bash", ["bash", sys.argv[1]], env)
    buf = [b""]

    def pump(seconds):
        end = time.monotonic() + seconds
        while True:
            left = end - time.monotonic()
            if left <= 0:
                return
            ready, _, _ = select.select([fd], [], [], left)
            if ready:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    return
                if not data:
                    return
                buf[0] += data

    def lines():
        return buf[0].replace(b"\r", b"").split(b"\n")[:-1]

    def wait_lines(n):
        end = time.monotonic() + DEADLINE
        while len(lines()) < n:
            if time.monotonic() >= end:
                return False
            pump(0.002)
        return True

    taken = []
    stale = 0
    ok = wait_lines(1) and lines()[0] == b"READY"
    if ok:
        for i, byte in enumerate(keys):
            cols = 100 if i % 2 == 0 else 80
            pump(SETTLE)
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, cols, 0, 0))
            os.kill(pid, signal.SIGWINCH)
            pump(SETTLE)
            os.write(fd, bytes([byte]))
            if not wait_lines(i + 2):
                ok = False
                break
            words = lines()[i + 1].split(b" ")
            if words[0] == b"ENTER":
                taken.append(byte)
            if words[-1] != str(cols).encode():
                stale += 1
    try:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
    except OSError:
        pass
    os.close(fd)
    if not ok:
        sys.stdout.write("keysweep: the script stopped answering after %d keys\n" % max(len(lines()) - 1, 0))
        sys.stdout.write(buf[0].decode("latin-1")[-400:] + "\n")
        return 1
    sys.stdout.write("%d keys after a resize each, %d read as Enter, %d read at the wrong size\n" % (len(keys), len(taken), stale))
    if taken:
        sys.stdout.write("read as Enter: " + " ".join("0x%02x" % b for b in taken) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
