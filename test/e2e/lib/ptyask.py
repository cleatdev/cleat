#!/usr/bin/env python3
"""ptyask.py: run one command in a pseudo-terminal and answer what it asks.

For the real-engine cases that meet a question on a terminal, or that only
happen on one. It keeps no screen. It copies every byte the program writes to
its own stdout, so the caller reads a transcript the way it reads any other
command's output. test/pty/ptydrive.py is the tool for a screen read cell by
cell. It stops on bytes it does not model, which a live Claude Code session
writes by the thousand, so it cannot carry a launch that ends in a session.

Python 3 standard library only (3.9 and later, macOS and Linux).

USAGE
  ptyask.py [options] -- <command> [<arg>...]

OPTIONS
  --cwd DIR             run the command in DIR
  --size ROWSxCOLS      the window (default 50x200, wide so no line wraps)
  --deadline SECS       longest the command may run (default 300)
  --stdin-null          the command's stdin is /dev/null and only its stdout
                        and stderr are the terminal. Every question then reads
                        end of file and docker exec -it refuses to start
  --answer TEXT=REPLY   when TEXT shows in the output, type REPLY and Enter.
                        Each rule fires once, in the order given
  --run TEXT=COMMAND    when TEXT shows, run COMMAND with sh -c in the
                        background (to end a session from the engine's side)
  --hangup TEXT         when TEXT shows, close the terminal under the
                        command, as closing its window does
  --settle MS           wait this long after TEXT showed before a hangup
                        (default 1500), so the lines printed with it are read
  --keep-open           keep the terminal after the command ended, for as
                        long as a --run command is still going. The command
                        then runs under a small shell that owns the terminal,
                        as a program typed at a prompt does, so killing the
                        command hangs up nothing it started

OUTPUT
  The program's bytes as they came, then one line per event:
    [ptyask] answered: TEXT -> REPLY
    [ptyask] ran: TEXT
    [ptyask] hangup: TEXT
    [ptyask] never shown: TEXT        a rule whose text never came
    [ptyask] deadline                 the command was killed at the deadline
    [ptyask] exit=N                   128 + n after signal n

EXIT STATUS
  The command's own. 124 at the deadline. 2 on a usage error.
"""
import errno
import fcntl
import os
import re
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time

ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]")


def usage(msg):
    sys.stderr.write("ptyask: %s\n" % msg)
    sys.exit(2)


def main(argv):
    cwd = None
    rows, cols = 50, 200
    deadline = 300.0
    stdin_null = False
    keep_open = False
    settle = 1.5
    rules = []                      # [kind, text, payload, fired]
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--":
            i += 1
            break
        if a == "--stdin-null":
            stdin_null = True
            i += 1
            continue
        if a == "--keep-open":
            keep_open = True
            i += 1
            continue
        if i + 1 >= len(argv):
            usage("%s needs a value" % a)
        v = argv[i + 1]
        if a == "--cwd":
            cwd = v
        elif a == "--size":
            try:
                rows, cols = (int(x) for x in v.lower().split("x"))
            except ValueError:
                usage("--size wants ROWSxCOLS")
        elif a == "--deadline":
            deadline = float(v)
        elif a == "--settle":
            settle = float(v) / 1000.0
        elif a in ("--answer", "--run"):
            if "=" not in v:
                usage("%s wants TEXT=VALUE" % a)
            text, payload = v.split("=", 1)
            rules.append([a[2:], text, payload, False])
        elif a == "--hangup":
            rules.append(["hangup", v, "", False])
        else:
            usage("unknown option: %s" % a)
        i += 2
    cmd = argv[i:]
    if not cmd:
        usage("no command")

    master, slave = os.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    env = dict(os.environ)
    env["LINES"] = str(rows)
    env["COLUMNS"] = str(cols)

    def child_setup():
        # The terminal is the command's controlling terminal either way, as
        # it is for "command < /dev/null" typed in a window. With stdin
        # closed it is taken through stdout.
        os.setsid()
        fcntl.ioctl(1 if stdin_null else 0, termios.TIOCSCTTY, 0)

    # With --keep-open the terminal belongs to a shell that runs the command
    # and then waits. A session leader that dies takes its terminal's
    # foreground group with it (SIGHUP), which is not what happens to a
    # program a person started at a prompt.
    linger = None
    ended = None
    if keep_open:
        fd, linger = tempfile.mkstemp(prefix="ptyask-linger-")
        os.close(fd)
        ended = linger + ".ended"
        env["PTYASK_LINGER"] = linger
        env["PTYASK_ENDED"] = ended
        cmd = ["/bin/sh", "-c",
               '"$@"; rc=$?; : > "$PTYASK_ENDED"; '
               'while [ -e "$PTYASK_LINGER" ]; do sleep 0.2; done; exit "$rc"',
               "sh"] + cmd

    def drop_linger():
        nonlocal linger
        for f in (linger, ended):
            try:
                if f:
                    os.unlink(f)
            except OSError:
                pass
        linger = None

    stdin = subprocess.DEVNULL if stdin_null else slave
    try:
        proc = subprocess.Popen(cmd, stdin=stdin, stdout=slave, stderr=slave, cwd=cwd,
                                env=env, preexec_fn=child_setup, close_fds=True)
    except OSError as e:
        usage("cannot run %s: %s" % (cmd[0], e))
    os.close(slave)

    out = sys.stdout.buffer
    seen = b""                      # the output with escape sequences removed
    events = []
    spawned = []
    start = time.time()
    hang_at = None
    hung = False
    timed_out = False
    master_open = True

    def fire():
        nonlocal seen, hang_at
        blocked = False
        for r in rules:
            if r[3]:
                continue
            if r[0] == "answer" and blocked:
                continue
            pos = seen.find(r[1].encode())
            if pos < 0:
                # Answers fire in the order given: a later one waits for an
                # earlier one. A run or a hangup waits for nothing.
                if r[0] == "answer":
                    blocked = True
                continue
            r[3] = True
            if r[0] == "answer":
                # What was matched is used up, so the same text asked twice
                # needs two rules.
                seen = seen[pos + len(r[1]):]
                try:
                    os.write(master, r[2].encode() + b"\n")
                except OSError:
                    pass
                events.append("answered: %s -> %s" % (r[1], r[2]))
            elif r[0] == "run":
                spawned.append(subprocess.Popen(["sh", "-c", r[2]], stdin=subprocess.DEVNULL,
                                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
                events.append("ran: %s" % r[1])
            else:
                hang_at = time.time() + settle
                events.append("hangup: %s" % r[1])

    while True:
        now = time.time()
        if now - start > deadline:
            timed_out = True
            break
        if hang_at is not None and now >= hang_at and not hung:
            hung = True
            os.close(master)
            master_open = False
        if not master_open:
            if proc.poll() is not None:
                break
            if now - hang_at > 20:
                break
            time.sleep(0.1)
            continue
        try:
            r, _, _ = select.select([master], [], [], 0.2)
        except InterruptedError:
            continue
        if master in r:
            try:
                data = os.read(master, 65536)
            except OSError as e:
                if e.errno in (errno.EIO, errno.EBADF):
                    data = b""
                else:
                    raise
            if not data:
                break
            out.write(data)
            out.flush()
            seen += ANSI.sub(b"", data).replace(b"\r", b"")
            if len(seen) > 400000:
                seen = seen[-200000:]
            fire()
        elif proc.poll() is not None:
            # The command ended and the terminal is drained.
            break
        if linger and os.path.exists(ended) and all(p.poll() is not None for p in spawned):
            # The command is gone and nothing this started is still going:
            # the shell that owns the terminal may leave.
            drop_linger()

    drop_linger()
    if proc.poll() is None:
        if not timed_out and not hung:
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                pass
    if proc.poll() is None:
        for sig in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(proc.pid, sig)
            except OSError:
                pass
            try:
                proc.wait(timeout=5)
                break
            except subprocess.TimeoutExpired:
                continue
    if master_open:
        try:
            os.close(master)
        except OSError:
            pass
    for p in spawned:
        try:
            p.wait(timeout=30)
        except subprocess.TimeoutExpired:
            p.kill()

    rc = proc.returncode
    if rc is None:
        rc = 124
    elif rc < 0:
        rc = 128 - rc
    if timed_out:
        rc = 124
    out.write(b"\n")
    for e in events:
        out.write(("[ptyask] %s\n" % e).encode())
    for r in rules:
        if not r[3]:
            out.write(("[ptyask] never shown: %s\n" % r[1]).encode())
    if timed_out:
        out.write(b"[ptyask] deadline\n")
    out.write(("[ptyask] exit=%d\n" % rc).encode())
    out.flush()
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
