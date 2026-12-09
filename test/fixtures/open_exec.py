# The stand-in for one `docker exec` of the relay of cleat open, run by
# test/fixtures/open_exec through the exec arm of the docker stub
# (DOCKER_STUB_EXEC_SCRIPT). Its argv starts at the word exec.
#
# It refuses every argv but the one the data plane must send (A1-23):
#   exec -i -u coder <OPEN_EXEC_ID> /usr/bin/python3 -I -S -c <OPEN_EXEC_PROG> <OPEN_EXEC_PORT>
# A refused argv drains stdin first (until its end or one second without a
# byte, as the real client consumes stdin) and exits 125 with nothing on
# stdout. For the right argv it runs the REAL in-box half (OPEN_EXEC_PROG)
# under this python and pumps its own stdin into the half from the moment it
# starts. When the half ends it exits with the half's status at once, so bytes
# the half never read are lost, as with the engine. The half writes straight
# to this process's stdout and stderr.
#
# It also takes the open-time exec of cleat open (K3, A1-49), which has no -i:
#   exec -u coder <OPEN_EXEC_ID> /usr/bin/python3 -I -S -c <program> listen /proc/net/tcp /proc/net/tcp6
# It runs that program under this python and exits with its status, writing
# probe.<pid>. The two files the program reads are this test's, never the
# /proc of this machine: OPEN_EXEC_PROC=<dir> names a directory that holds
# tcp and tcp6 (a fixture of test/fixtures/open_proc, one of them may be
# missing). Without it the box has one listener, on 127.0.0.1 of
# OPEN_EXEC_PORT when that is set. Nothing listens when it is not. With
# OPEN_EXEC_NOPY=1 every exec answers as a box with no /usr/bin/python3 does:
# a line on stderr, exit 127.
# OPEN_EXEC_PROBE_DELAY=<seconds> holds the open-time exec that long before
# it answers: an open held in flight. OPEN_EXEC_PROBE_RAW=<file> makes it
# answer the bytes of that file and exit 0 without running the program: a
# box whose /usr/bin/python3 was replaced.
#
# OPEN_EXEC_PIDS names a directory. Each run writes exec.<pid> there for
# itself and half.<pid> for the half, so a test counts what is left by pid,
# never by a pattern over the process table. A refused argv also writes
# refused.<pid>.
#
# When its stdin ends it writes eof.<pid> of its own pid there, so a test
# sees which stand-ins were told the connection is over.
#
# OPEN_EXEC_MODE=flood: the right argv runs no half. It writes bytes to its
# stdout without end and exits 0 at the end of its stdin, whatever it was
# writing then: a box that ended by itself with bytes the relay still holds.
#
# OPEN_EXEC_DELAY=<seconds>: the right argv waits that long before it starts
# the half, so the half's first byte comes that late: an engine slow to start
# an exec (U3 of round 4).
#
# OPEN_EXEC_MODE=swallow: the half writes to a pipe of this stand-in, which
# copies it to its own stdout and, once that is refused (the relay let the
# connection go), reads on and drops every byte, as an engine does with the
# stdout of a box process whose docker client is gone (S1 of the spikes). So
# the half learns that its client went only from the end of its stdin.
#
# OPEN_EXEC_MODE=noread-first: the first run (the one that makes the
# directory first.d under OPEN_EXEC_PIDS) never reads its stdin, writes
# nothing and sleeps until it is killed: a box whose half stops reading.
#
# OPEN_EXEC_MODE=hostile: the right argv runs no half. It writes C to its
# stderr, reads its stdin to the end and then sleeps until it is killed: a
# box whose /usr/bin/python3 ignores the end of its stdin, so only the kill
# of the data plane ends its docker client (M1 of check s4a).
import os
import select
import subprocess
import sys
import threading
import time


def mark(name):
    d = os.environ.get("OPEN_EXEC_PIDS", "")
    if d:
        with open(os.path.join(d, name), "w") as f:
            f.write("")


def drain():
    while True:
        r = select.select([0], [], [], 1.0)[0]
        if not r:
            return
        try:
            if not os.read(0, 65536):
                return
        except OSError:
            return


def pump(child):
    try:
        while True:
            d = os.read(0, 65536)
            if not d:
                mark("eof.%d" % os.getpid())
                break
            v = memoryview(d)
            while v:
                n = os.write(child.stdin.fileno(), v)
                v = v[n:]
    except (OSError, ValueError):
        pass
    try:
        child.stdin.close()
    except (OSError, ValueError):
        pass


def swallow_out(child):
    out = True
    fd = child.stdout.fileno()
    while True:
        try:
            d = os.read(fd, 65536)
        except OSError:
            return
        if not d:
            return
        if out:
            try:
                v = memoryview(d)
                while v:
                    n = os.write(1, v)
                    v = v[n:]
            except OSError:
                out = False


def main():
    me = os.getpid()
    mark("exec.%d" % me)
    want = ["exec", "-i", "-u", "coder", os.environ.get("OPEN_EXEC_ID", "x"),
            "/usr/bin/python3", "-I", "-S", "-c",
            os.environ.get("OPEN_EXEC_PROG", "x"), os.environ.get("OPEN_EXEC_PORT", "x")]
    probe = ["exec", "-u", "coder", os.environ.get("OPEN_EXEC_ID", "x"),
             "/usr/bin/python3", "-I", "-S", "-c"]
    args = sys.argv[1:]
    if len(args) == 12 and args[:8] == probe and args[9:] == ["listen", "/proc/net/tcp", "/proc/net/tcp6"]:
        mark("probe.%d" % me)
        delay = os.environ.get("OPEN_EXEC_PROBE_DELAY", "")
        if delay:
            time.sleep(float(delay))
        raw = os.environ.get("OPEN_EXEC_PROBE_RAW", "")
        if raw:
            with open(raw, "rb") as f:
                data = f.read()
            try:
                v = memoryview(data)
                while v:
                    n = os.write(1, v[:65536])
                    v = v[n:]
            except OSError:
                os._exit(141)
            os._exit(0)
        if os.environ.get("OPEN_EXEC_NOPY", "") == "1":
            sys.stderr.write("exec: /usr/bin/python3: no such file or directory\n")
            os._exit(127)
        d = os.environ.get("OPEN_EXEC_PROC", "")
        if not d:
            d = os.path.join(os.environ.get("OPEN_EXEC_PIDS", "/nonexistent"), "proc.%d" % me)
            os.mkdir(d)
            rows = "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n"
            port = os.environ.get("OPEN_EXEC_PORT", "")
            if port:
                rows += "   0: 0100007F:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 1 1 0000000000000000 100 0 0 10 0\n" % int(port)
            with open(os.path.join(d, "tcp"), "w") as f:
                f.write(rows)
        rc = subprocess.call([sys.executable, "-I", "-S", "-c", args[8], "listen",
                              os.path.join(d, "tcp"), os.path.join(d, "tcp6")], close_fds=True)
        os._exit(rc if rc >= 0 else 128 - rc)
    if os.environ.get("OPEN_EXEC_NOPY", "") == "1" and args == want:
        drain()
        os._exit(127)
    if sys.argv[1:] != want:
        mark("refused.%d" % me)
        drain()
        os._exit(125)
    if os.environ.get("OPEN_EXEC_MODE", "") == "flood":
        def flood():
            chunk = b"f" * 65536
            try:
                while True:
                    os.write(1, chunk)
            except OSError:
                pass
        t = threading.Thread(target=flood)
        t.daemon = True
        t.start()
        try:
            while os.read(0, 65536):
                pass
        except OSError:
            pass
        mark("eof.%d" % me)
        os._exit(0)
    if os.environ.get("OPEN_EXEC_MODE", "") == "noread-first":
        d = os.environ.get("OPEN_EXEC_PIDS", "")
        first = False
        if d:
            try:
                os.mkdir(os.path.join(d, "first.d"))
                first = True
            except OSError:
                first = False
        if first:
            while True:
                time.sleep(3600)
    if os.environ.get("OPEN_EXEC_MODE", "") == "hostile":
        os.write(2, b"C")
        try:
            while os.read(0, 65536):
                pass
        except OSError:
            pass
        mark("eof.%d" % me)
        while True:
            time.sleep(3600)
    delay = os.environ.get("OPEN_EXEC_DELAY", "")
    if delay:
        time.sleep(float(delay))
    swallow = os.environ.get("OPEN_EXEC_MODE", "") == "swallow"
    child = subprocess.Popen([sys.executable, "-I", "-S", "-c", want[9], want[10]],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE if swallow else None,
                             bufsize=0, close_fds=True)
    mark("half.%d" % child.pid)
    t = threading.Thread(target=pump, args=(child,))
    t.daemon = True
    t.start()
    if swallow:
        s = threading.Thread(target=swallow_out, args=(child,))
        s.daemon = True
        s.start()
    rc = child.wait()
    if swallow:
        s.join(5)
    os._exit(rc if rc >= 0 else 128 - rc)


main()
