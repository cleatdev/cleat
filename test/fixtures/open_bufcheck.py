# How much the data plane of cleat open holds per direction of a connection.
# It reads the program (_OPEN_RELAY_PY) on stdin, runs everything of it but
# the call of main(), then drives its own on_client and on_out with reads of
# uneven size: a short one first, then whole chunks, while the program still
# asks to read. It prints the most each buffer held:
#
#   python3 open_bufcheck.py <scratch dir> < program
#   up <bytes> down <bytes>
#
# A1-19 rules 64 KiB per direction. A read that takes a whole chunk with less
# room than that left overshoots it.
import os
import socket
import sys

src = sys.stdin.read()
cut = src.rfind("\ntry:\n    main()\n")
if cut < 0:
    print("no call of main() in the program")
    sys.exit(2)
scratch = sys.argv[1]
nonce = "0" * 31 + "1"
sys.argv = ["relay", "--id", nonce, scratch, "1", "2000", "2000", sys.executable,
            "0" * 64, "32", "512", "64", "5", "1", os.path.join(scratch, "buf.log"), "x", "10"]
g = {"__name__": "relay"}
exec(compile(src[:cut], "relay", "exec"), g)

a, b = socket.socketpair()


class Sock(object):
    def __init__(self):
        self.first = True

    def fileno(self):
        return a.fileno()

    def setblocking(self, flag):
        a.setblocking(flag)

    def recv(self, n):
        if self.first:
            self.first = False
            return b"u" * min(n, 1000)
        return b"u" * n

    def shutdown(self, how):
        pass

    def setsockopt(self, *args):
        pass

    def close(self):
        pass


class Proc(object):
    pass


r_in, w_in = os.pipe()
r_out, w_out = os.pipe()
r_err, w_err = os.pipe()
p = Proc()
p.stdin = os.fdopen(w_in, "wb", 0)
p.stdout = os.fdopen(r_out, "rb", 0)
p.stderr = os.fdopen(r_err, "rb", 0)
k = g["Conn"](Sock(), p)
BUF = g["BUF"]
CHUNK = g["CHUNK"]
READ = g["READ"]

up = 0
for i in range(100):
    if len(k.up) >= BUF:
        break
    g["on_client"](k, READ)
    up = max(up, len(k.up))

down = 0
first = True
for i in range(100):
    if len(k.down) >= BUF:
        break
    os.write(w_out, b"d" * (1000 if first else CHUNK))
    first = False
    g["on_out"](k)
    down = max(down, len(k.down))

print("up %d down %d" % (up, down))
for f in (p.stdin, p.stdout, p.stderr, a, b):
    f.close()
for fd in (r_in, w_out, w_err):
    os.close(fd)
