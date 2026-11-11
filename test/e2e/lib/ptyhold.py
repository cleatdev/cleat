#!/usr/bin/env python3
"""ptyhold.py: run one command in a pseudo-terminal and keep what it printed.

Python 3 standard library only (3.9 and later, macOS and Linux). It emulates
nothing: every byte the command writes goes to a file as it arrives, so a
harness can read what a person would have seen scroll past. It presses a key
only when the harness writes one to the pipe named by --in.
test/pty/ptydrive.py is the tool for a screen that is read cell by cell. This
one is for a session that some other event ends, such as the engine going
away under it. It also serves a prompt that wants one answer.

USAGE
  ptyhold.py --out FILE [--in FIFO] [--size ROWSxCOLS] [--max SECS] [--cwd DIR] -- <command> [<arg>...]

  --out FILE   the raw bytes the command wrote. FILE.status gets one line when
               the command ended: "exit N", "signal N" or "killed after SECS s"
  --in FIFO    a named pipe this makes. Bytes written to it are typed into the
               terminal, so a harness can press a key: printf '\r' > FIFO
  --size       the window (default 40x120)
  --max SECS   end the command after that long (default 600): TERM, then KILL
  --cwd DIR    run the command in DIR

The exit status is the command's own, 128 plus the signal that ended it, or
124 when --max ended it. A TERM, INT or HUP sent to ptyhold itself ends the
command the same way --max does.

A harness that holds a session in the background and reads it later:
  ptyhold.py --out s.raw --in s.keys --max 600 -- ./bin/cleat &
  ...                                  the event under test
  printf '\r' > s.keys                 Enter, typed into the session
  cat s.raw.status                     "exit 0" once it ended
"""
import errno
import fcntl
import os
import select
import signal
import struct
import sys
import termios
import time


def main(argv):
    out = None
    fifo = None
    rows, cols = 40, 120
    limit = 600.0
    cwd = None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--":
            i += 1
            break
        if a in ("--out", "--in", "--size", "--max", "--cwd"):
            if i + 1 >= len(argv):
                sys.exit("ptyhold: %s needs a value" % a)
            v = argv[i + 1]
            if a == "--out":
                out = v
            elif a == "--in":
                fifo = v
            elif a == "--size":
                r, _, c = v.partition("x")
                rows, cols = int(r), int(c)
            elif a == "--max":
                limit = float(v)
            else:
                cwd = v
            i += 2
            continue
        sys.exit("ptyhold: unknown option %s" % a)
    cmd = argv[i:]
    if not out or not cmd:
        sys.exit("usage: ptyhold.py --out FILE [--in FIFO] [--size RxC] [--max SECS] [--cwd DIR] -- <command> [<arg>...]")

    keys = None
    if fifo:
        try:
            os.unlink(fifo)
        except FileNotFoundError:
            pass
        os.mkfifo(fifo, 0o600)
        # Read and write, so the pipe never reads as closed when a writer leaves.
        keys = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)

    master, slave = os.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    pid = os.fork()
    if pid == 0:
        try:
            os.close(master)
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
            for fd in (0, 1, 2):
                os.dup2(slave, fd)
            if slave > 2:
                os.close(slave)
            if cwd:
                os.chdir(cwd)
            os.execvp(cmd[0], cmd)
        except Exception as e:  # the child must never return into the parent's code
            os.write(2, ("ptyhold: cannot run %s: %s\n" % (cmd[0], e)).encode())
        os._exit(127)
    os.close(slave)

    deadline = time.monotonic() + limit

    def asked_to_end(signum, frame):
        nonlocal deadline
        deadline = 0.0

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, asked_to_end)
    status = None
    word = None
    killed_at = None
    with open(out, "wb", buffering=0) as f:
        while True:
            if status is None:
                try:
                    p, st = os.waitpid(pid, os.WNOHANG)
                except ChildProcessError:
                    p, st = pid, 0
                if p == pid:
                    status = st
            now = time.monotonic()
            if status is None and now >= deadline:
                if killed_at is None:
                    killed_at = now
                    word = "killed after %d s" % int(limit) if deadline else "killed on a signal"
                    try:
                        os.killpg(pid, signal.SIGTERM)
                    except OSError:
                        pass
                elif now - killed_at > 5:
                    try:
                        os.killpg(pid, signal.SIGKILL)
                    except OSError:
                        pass
            watch = [master] if keys is None else [master, keys]
            try:
                r, _, _ = select.select(watch, [], [], 0.2)
            except InterruptedError:
                continue
            if keys is not None and keys in r:
                try:
                    typed = os.read(keys, 4096)
                except OSError:
                    typed = b""
                if typed and status is None:
                    try:
                        os.write(master, typed)
                    except OSError:
                        pass
                r = [x for x in r if x != keys]
                if not r:
                    continue
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError as e:
                    if e.errno != errno.EIO:
                        raise
                    data = b""
                if data:
                    f.write(data)
                    continue
                if status is not None:
                    break
                # The terminal closed before the command was reaped: wait for it.
                time.sleep(0.05)
            elif status is not None:
                break
    if fifo:
        try:
            os.close(keys)
            os.unlink(fifo)
        except OSError:
            pass
    if word is None:
        if os.WIFSIGNALED(status):
            word = "signal %d" % os.WTERMSIG(status)
        else:
            word = "exit %d" % os.WEXITSTATUS(status)
    with open(out + ".status", "w") as f:
        f.write(word + "\n")
    if word.startswith("killed"):
        return 124
    if os.WIFSIGNALED(status):
        return 128 + os.WTERMSIG(status)
    return os.WEXITSTATUS(status)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
