#!/usr/bin/env python3
"""ttydrive.py: run a program in a real pseudo-terminal, type into it and read
the words it prints. For a full-screen program that is not Cleat's own, which
means Claude Code.

test/pty/ptydrive.py resolves a whole screen and stops on any escape sequence
that bin/cleat does not write. Claude Code's screen uses many more. They
change from release to release. This driver does not rebuild a screen. It
keeps the words: every byte the program wrote, with the escape sequences taken
out. A wait compares with all white space removed on both sides, because a
full-screen program often moves the cursor where a person sees a space.

Python 3 standard library only (3.9 and later, macOS and Linux).

USAGE
  ttydrive.py [options] -- <command> [<arg>...] -- <step>...

OPTIONS
  --size ROWSxCOLS   the window (default 40x120)
  --deadline SECS    longest wait of any one step (default 60)
  --text FILE        write the words of the whole run to FILE
  --raw FILE         write the raw bytes of the whole run to FILE
  --cwd DIR          run the command in DIR
  --hide TEXT        never write TEXT to a file or to the output (repeatable).
                     For a key that must not reach a log.
  --hide-env NAME    the same, with the text taken from the environment
  --answer TEXT=KEYS whenever TEXT is written, send KEYS, one key at a time
                     (repeatable). For a question the program asks on some
                     runs and not on others. It is answered each time it
                     comes and never waited for.
  --at-timeout CMD   when a step is not met, run CMD through sh before the
                     program is ended and print what it wrote after the line
                     "--- at the timeout". For a look at what the program had
                     started, taken while it is still there.

STEPS (one argument each, run in order)
  wait:TEXT      wait until TEXT was written after the last thing sent
  any:A|B|C      wait until one of the texts was written. The one that came
                 is printed as "any=<text>"
  seen:TEXT      the same as wait, over everything written since the start
  send:KEYS      send the keys. Named keys in angle brackets: <ENTER> <ESC>
                 <TAB> <UP> <DOWN> <LEFT> <RIGHT> <BS> <CTRL-C> <CTRL-D> <LT>
  line:TEXT      type TEXT, wait a moment, then press Enter. A full-screen
                 program that reads fast input as a paste would otherwise keep
                 the Enter as a line break.
  pause:MS       read for MS milliseconds
  quiet:MS       wait until the program wrote nothing for MS milliseconds
  mark           forget what was written so far, as send does
  exit           wait for the program to end

OUTPUT
  One line per step, then "exit=<status>". Exit status 0 when every step was
  met, 1 when a step was not (the last words written are printed), 2 on a
  usage error. A step that was not met says which of two things happened:
  "ran out of time" when the program was still running and never wrote the
  words, "the program ended before the words came" when it had closed its
  terminal. The first is a screen that reads differently. The second is a
  program that gave up.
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
import termios
import time

KEYS = {
    "ENTER": b"\r", "ESC": b"\x1b", "TAB": b"\t", "BS": b"\x7f", "SPACE": b" ",
    "UP": b"\x1b[A", "DOWN": b"\x1b[B", "RIGHT": b"\x1b[C", "LEFT": b"\x1b[D",
    "CTRL-C": b"\x03", "CTRL-D": b"\x04", "LT": b"<",
}

# CSI, OSC (ended by BEL or ST), DCS and the like (ended by ST), then the
# two-byte escapes. What is left is text and control characters.
ESCAPES = re.compile(
    rb"\x1b\[[0-9:;<=>?]*[ -/]*[@-~]"
    rb"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    rb"|\x1b[PX^_][^\x1b]*\x1b\\"
    rb"|\x1b[ -/]*[0-~]"
)
SQUEEZE = re.compile(r"\s+")

# What a terminal answers when a program asks what it is. A program that asks
# and hears nothing may wait before it draws.
ANSWERS = [
    (re.compile(rb"\x1b\[6n"), b"\x1b[1;1R"),
    (re.compile(rb"\x1b\[0?c"), b"\x1b[?62;22c"),
    (re.compile(rb"\x1b\[>0?c"), b"\x1b[>0;0;0c"),
    (re.compile(rb"\x1b\[\?u"), b"\x1b[?0u"),
    (re.compile(rb"\x1b\[>0?q"), b"\x1bP>|ttydrive\x1b\\"),
]


def die(msg):
    sys.stderr.write("ttydrive: %s\n" % msg)
    sys.exit(2)


def key_list(text):
    """The keys of a KEYS text, one item per key."""
    out = []
    i = 0
    while i < len(text):
        if text[i] == "<":
            j = text.find(">", i)
            if j < 0:
                die("an unclosed < in %r (write <LT> for the character)" % text)
            name = text[i + 1:j]
            if name not in KEYS:
                die("no such key: <%s>" % name)
            out.append(KEYS[name])
            i = j + 1
        else:
            out.append(text[i].encode("utf-8"))
            i += 1
    return out


def keys_of(text):
    return b"".join(key_list(text))


class Run:
    def __init__(self, argv, rows, cols, cwd, hide, answers=()):
        self.hide = [h.encode("utf-8") for h in hide if h]
        # [squeezed text, keys, the raw offset it was last answered at, label]
        self.answers = [[SQUEEZE.sub("", t), key_list(k), 0, t] for t, k in answers]
        self.answered_log = []
        self.raw = b""
        self.mark = 0
        self.answered = 0
        self.status = None
        self.last_write = time.monotonic()
        pid, fd = os.forkpty()
        if pid == 0:
            try:
                if cwd:
                    os.chdir(cwd)
                os.execvp(argv[0], argv)
            except OSError as e:
                os.write(2, ("ttydrive: cannot run %s: %s\n" % (argv[0], e)).encode())
            os._exit(127)
        self.pid, self.fd = pid, fd
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        try:
            os.kill(pid, signal.SIGWINCH)
        except OSError:
            pass

    def pump(self, secs):
        """Read what the program wrote for up to secs. False once it has ended."""
        if self.fd is None:
            return False
        r, _, _ = select.select([self.fd], [], [], max(0.0, secs))
        if not r:
            return True
        try:
            data = os.read(self.fd, 65536)
        except OSError as e:
            if e.errno != errno.EIO:
                raise
            data = b""
        if not data:
            os.close(self.fd)
            self.fd = None
            return False
        self.raw += data
        self.last_write = time.monotonic()
        self.answer()
        self.answer_questions()
        return True

    def answer_questions(self):
        for a in self.answers:
            if a[0] and a[0] in self.squeezed(a[2]):
                # Let the question finish drawing, then one key at a time.
                self.settle(0.4)
                a[2] = len(self.raw)
                for k in a[1]:
                    self.write(k)
                    self.settle(0.2)
                a[2] = len(self.raw)
                self.answered_log.append(a[3])

    def settle(self, secs):
        end = time.monotonic() + secs
        while self.fd is not None and time.monotonic() < end:
            r, _, _ = select.select([self.fd], [], [], 0.05)
            if not r:
                continue
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                data = b""
            if not data:
                os.close(self.fd)
                self.fd = None
                return
            self.raw += data
            self.last_write = time.monotonic()
            self.answer()

    def answer(self):
        tail = self.raw[self.answered:]
        for pat, reply in ANSWERS:
            for _ in pat.finditer(tail):
                self.write(reply)
        # Keep a few bytes back: a question can arrive in two reads.
        self.answered = max(self.answered, len(self.raw) - 8)

    def write(self, data):
        if self.fd is None:
            return
        try:
            os.write(self.fd, data)
        except OSError:
            pass

    def words(self, start=0):
        data = ESCAPES.sub(b"", self.raw[start:])
        for h in self.hide:
            data = data.replace(h, b"<hidden>")
        return data.decode("utf-8", "replace").replace("\r", "\n")

    def squeezed(self, start=0):
        return SQUEEZE.sub("", self.words(start))

    def wait_any(self, texts, start, deadline):
        wants = [(t, SQUEEZE.sub("", t)) for t in texts]
        end = time.monotonic() + deadline
        while True:
            have = self.squeezed(start)
            for t, w in wants:
                if w and w in have:
                    return t
            left = end - time.monotonic()
            if left <= 0:
                return None
            if not self.pump(min(left, 0.25)):
                have = self.squeezed(start)
                for t, w in wants:
                    if w and w in have:
                        return t
                return None

    def reap(self, deadline):
        end = time.monotonic() + deadline
        while self.fd is not None and time.monotonic() < end:
            self.pump(0.25)
        while time.monotonic() < end:
            pid, st = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.status = os.WEXITSTATUS(st) if os.WIFEXITED(st) else 128 + os.WTERMSIG(st)
                return True
            time.sleep(0.05)
        return False

    def kill(self):
        if self.status is not None:
            return
        for sig in (signal.SIGHUP, signal.SIGTERM, signal.SIGKILL):
            try:
                os.kill(self.pid, sig)
            except OSError:
                break
            if self.reap(3):
                break


def main():
    args = sys.argv[1:]
    rows, cols, deadline = 40, 120, 60.0
    text_file = raw_file = cwd = None
    hide = []
    answers = []
    at_timeout = None
    probe = None
    while args and args[0] != "--":
        a = args.pop(0)
        if a in ("-h", "--help"):
            sys.stdout.write(__doc__)
            return 0
        if not args:
            die("%s needs a value" % a)
        v = args.pop(0)
        if a == "--size":
            try:
                rows, cols = [int(x) for x in v.lower().split("x")]
            except ValueError:
                die("--size wants ROWSxCOLS")
        elif a == "--deadline":
            deadline = float(v)
        elif a == "--text":
            text_file = v
        elif a == "--raw":
            raw_file = v
        elif a == "--cwd":
            cwd = v
        elif a == "--hide":
            hide.append(v)
        elif a == "--hide-env":
            hide.append(os.environ.get(v, ""))
        elif a == "--at-timeout":
            at_timeout = v
        elif a == "--answer":
            t, sep, k = v.rpartition("=")
            if not sep or not t:
                die("--answer wants TEXT=KEYS")
            answers.append((t, k))
        else:
            die("unknown option: %s" % a)
    if not args:
        die("usage: ttydrive.py [options] -- <command>... -- <step>...")
    args.pop(0)
    if "--" not in args:
        die("no steps: end the command with -- and list the steps")
    cut = len(args) - 1 - args[::-1].index("--")
    argv, steps = args[:cut], args[cut + 1:]
    if not argv:
        die("no command")

    run = Run(argv, rows, cols, cwd, hide, answers)
    failed = None
    try:
        for n, step in enumerate(steps, 1):
            kind, _, arg = step.partition(":")
            if kind in ("wait", "seen", "any"):
                texts = arg.split("|") if kind == "any" else [arg]
                got = run.wait_any(texts, 0 if kind == "seen" else run.mark, deadline)
                if got is None and run.fd is None:
                    failed = "step %d (%s): the program ended before the words came" % (n, step)
                    break
                if got is None:
                    failed = "step %d (%s) ran out of time after %ds" % (n, step, deadline)
                    break
                print("ok %s" % step if kind != "any" else "ok %s any=%s" % (step, got))
            elif kind == "send":
                run.mark = len(run.raw)
                run.write(keys_of(arg))
                print("ok send")
            elif kind == "line":
                run.mark = len(run.raw)
                run.write(arg.encode("utf-8"))
                end = time.monotonic() + 0.6
                while time.monotonic() < end:
                    run.pump(0.1)
                run.write(b"\r")
                print("ok line")
            elif kind == "pause":
                end = time.monotonic() + int(arg) / 1000.0
                while time.monotonic() < end:
                    if not run.pump(0.1):
                        break
                print("ok %s" % step)
            elif kind == "quiet":
                need = int(arg) / 1000.0
                end = time.monotonic() + deadline
                while time.monotonic() < end and time.monotonic() - run.last_write < need:
                    if not run.pump(0.1):
                        break
                print("ok %s" % step)
            elif kind == "mark":
                run.mark = len(run.raw)
                print("ok mark")
            elif kind == "exit":
                if not run.reap(deadline):
                    failed = "step %d (exit): the program was still running after %ds" % (n, deadline)
                    break
                print("ok exit")
            else:
                die("no such step: %s" % step)
        if failed and at_timeout:
            try:
                probe = subprocess.run(["sh", "-c", at_timeout], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, timeout=30).stdout.decode("utf-8", "replace")
            except (OSError, subprocess.SubprocessError) as e:
                probe = "the command could not be run: %s\n" % e
    finally:
        run.kill()
        if text_file:
            with open(text_file, "w", encoding="utf-8") as f:
                f.write(run.words())
        if raw_file:
            data = run.raw
            for h in run.hide:
                data = data.replace(h, b"<hidden>")
            with open(raw_file, "wb") as f:
                f.write(data)
    for a in run.answered_log:
        print("answered %s" % a)
    if failed:
        print("FAILED %s" % failed)
        if probe is not None:
            for h in run.hide:
                probe = probe.replace(h.decode("utf-8", "replace"), "<hidden>")
            print("--- at the timeout")
            print(probe.rstrip("\n"))
        tail = run.words(run.mark)[-1500:]
        print("--- the last words written")
        print(tail)
        print("exit=%s" % run.status)
        return 1
    print("exit=%s" % run.status)
    return 0


if __name__ == "__main__":
    sys.exit(main())
