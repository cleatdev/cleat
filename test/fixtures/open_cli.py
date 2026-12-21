# The client of the tests of cleat open. It talks to the relay the way a
# browser would and prints what it saw as plain words for the test to assert.
# Every socket has a timeout, so a relay that hangs fails a test and never
# hangs it. The protocol is the one of open_srv.py.
#
#   freeport <n>                   a port p with p to p+n-1 free on both loopbacks
#   echo <addr> <port> <word>      the reply of one ECHO
#   seq <addr> <port> <n>          n connections one after another
#   para <addr> <port> <n>         n connections open at once
#   post <addr> <port> <n>         n bytes in ONE write right after the connect
#   reset <addr> <port>            how the relay ends a connection it cannot serve
#   idle <addr> <port> <secs>      bytes, an idle hold, bytes again
#   cap <addr> <port> <cap>        cap streams held, one more, one let go, one more
#   bucket <addr> <port> <burst>   burst + 1 at once, then one more until served
#   churn <addr> <port> <n> <par>  n connections, par at a time
#   refuse <addr> <port> <n>       n connections that must each be refused
#   ws <addr> <port>               a websocket echo
#   hold <addr> <port> <file>      a stream, the file made once bytes flow, then
#                                  how the stream ended
#   bigpost <addr> <port> <file>   a 1 MiB POST that may never be read
#   state <addr> <port>            open or refused
#   streamfor <addr> <port> <secs> a stream read for that long: streamed when
#                                  bytes came through to the end of it
#   halfclose <addr> <port> <n>    n clients that send, half-close and then
#                                  read the answer: how many got it whole
#   mix <addr> <port> <n> <streams> <halves> <par>
#                                  n connections in all, par at a time: that
#                                  many streams let go in the middle with
#                                  bytes unread, that many half-closing
#                                  clients and ECHO for the rest
#   firstbyte <addr> <port> [secs] ECHO, then how the first answer came and
#                                  after how many ms, waiting secs at most
#                                  (default 30)
#   listening <pid>                the listening TCP sockets of a process
import base64
import errno
import hashlib
import os
import socket
import struct
import sys
import threading
import time

T = 10.0


def fam_of(addr):
    return socket.AF_INET6 if ":" in addr else socket.AF_INET


def conn(addr, port, timeout=T):
    c = socket.socket(fam_of(addr), socket.SOCK_STREAM)
    c.settimeout(timeout)
    c.connect((addr, port))
    return c


def read_all(c):
    out = b""
    while True:
        d = c.recv(65536)
        if not d:
            return out
        out += d


def echo(addr, port, word):
    c = conn(addr, port)
    try:
        c.sendall(b"ECHO " + word.encode() + b"\n")
        return read_all(c).decode("ascii", "replace").strip()
    finally:
        c.close()


def try_echo(addr, port, word):
    try:
        return echo(addr, port, word)
    except OSError as e:
        return "ERR " + errno.errorcode.get(e.errno or 0, type(e).__name__)


def can_bind(fam, addr, port):
    s = socket.socket(fam, socket.SOCK_STREAM)
    try:
        if fam == socket.AF_INET6:
            s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        s.bind((addr, port))
        return True
    except OSError:
        return False
    finally:
        s.close()


def has_v6():
    try:
        s = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        s.bind(("::1", 0))
        s.close()
        return True
    except OSError:
        return False


def freeport(n):
    v6 = has_v6()
    for i in range(200):
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.bind(("127.0.0.1", 0))
        p = s.getsockname()[1]
        s.close()
        if p + n - 1 > 65535:
            continue
        ok = True
        for q in range(p, p + n):
            if not can_bind(socket.AF_INET, "127.0.0.1", q):
                ok = False
                break
            if v6 and not can_bind(socket.AF_INET6, "::1", q):
                ok = False
                break
        if ok:
            return p
    return 0


def outcome(c):
    t0 = time.monotonic()
    try:
        d = c.recv(65536)
    except socket.timeout:
        return "timeout", 0
    except OSError as e:
        ms = int((time.monotonic() - t0) * 1000)
        if e.errno == errno.ECONNRESET:
            return "reset", ms
        return "error", ms
    ms = int((time.monotonic() - t0) * 1000)
    if not d:
        return "eof", ms
    return "data", ms


def reset(addr, port):
    try:
        c = conn(addr, port)
    except OSError:
        return "refused 0"
    try:
        c.sendall(b"ECHO x\n")
    except OSError:
        pass
    how, ms = outcome(c)
    c.close()
    return how + " " + str(ms)


def stream(addr, port):
    c = conn(addr, port)
    c.sendall(b"STREAM\n")
    got = c.recv(65536)
    if not got:
        c.close()
        raise OSError(errno.ECONNRESET, "no stream")
    return c


def cap(addr, port, n):
    held = []
    for i in range(n):
        try:
            held.append(stream(addr, port))
        except OSError:
            print("held " + str(i))
            return 1
    print("held " + str(n))
    # The relay accepts the one past the cap and resets it at once. The
    # reset can land inside connect() itself, which then raises
    # ECONNRESET: that is the same reset, read at 0 ms. It can also land
    # after connect() and before the send, which then raises ECONNRESET or
    # EPIPE and clears the error, so a recv() after it would read an EOF.
    try:
        c = conn(addr, port)
    except OSError as e:
        if e.errno != errno.ECONNRESET:
            raise
        how, ms = "reset", 0
    else:
        try:
            c.sendall(b"STREAM\n")
        except OSError as e:
            if e.errno not in (errno.ECONNRESET, errno.EPIPE):
                raise
            how, ms = "reset", 0
        else:
            how, ms = outcome(c)
        c.close()
    print("over " + how + (" fast" if ms < 2000 else " slow"))
    held.pop().close()
    end = time.monotonic() + 10
    while time.monotonic() < end:
        try:
            c = stream(addr, port)
            c.close()
            print("served again")
            return 0
        except OSError:
            time.sleep(0.2)
    print("not served again")
    return 1


def bucket(addr, port, burst):
    cs = []
    for i in range(burst + 1):
        # A reset at accept can land inside connect() itself.
        try:
            cs.append(conn(addr, port))
        except OSError as e:
            cs.append(e)
    got = []
    for i, c in enumerate(cs):
        if isinstance(c, OSError):
            got.append("ERR " + errno.errorcode.get(c.errno or 0, "x"))
            continue
        try:
            c.sendall(b"ECHO w" + str(i).encode() + b"\n")
            got.append(read_all(c).decode().strip() or "eof")
        except OSError as e:
            # A send on a socket the relay reset raises ECONNRESET on Linux
            # and EPIPE on a Mac, as in cap(). The same reset, so the same
            # word on every host.
            n = e.errno
            if n == errno.EPIPE:
                n = errno.ECONNRESET
            got.append("ERR " + errno.errorcode.get(n or 0, "x"))
        c.close()
    print("first " + " ".join(got[:burst]))
    print("over " + got[burst])
    end = time.monotonic() + 10
    while time.monotonic() < end:
        if try_echo(addr, port, "again") == "again":
            print("served again")
            return 0
        time.sleep(0.2)
    print("not served again")
    return 1


def para(addr, port, n):
    cs = [conn(addr, port) for i in range(n)]
    for i, c in enumerate(cs):
        c.sendall(b"ECHO p" + str(i).encode() + b"\n")
    ok = 0
    for i, c in enumerate(cs):
        try:
            if read_all(c).decode().strip() == "p" + str(i):
                ok += 1
        except OSError:
            pass
        c.close()
    return ok


def churn(addr, port, n, par):
    ok = [0]
    lock = threading.Lock()
    def work(k):
        for i in range(k, n, par):
            if try_echo(addr, port, "c" + str(i)) == "c" + str(i):
                with lock:
                    ok[0] += 1
    ts = [threading.Thread(target=work, args=(k,)) for k in range(par)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    return ok[0]


def streamfor(addr, port, secs):
    try:
        c = stream(addr, port)
    except OSError:
        return "no stream"
    end = time.monotonic() + secs
    last = time.monotonic()
    c.settimeout(5)
    try:
        while time.monotonic() < end:
            d = c.recv(65536)
            if not d:
                return "cut eof"
            last = time.monotonic()
    except socket.timeout:
        return "cut timeout"
    except OSError:
        return "cut reset"
    finally:
        c.close()
    if time.monotonic() - last > 1:
        return "cut quiet"
    return "streamed"


def halfclose_one(addr, port, body):
    try:
        c = conn(addr, port, 15)
    except OSError:
        return False
    try:
        c.sendall(b"SUM\n" + body)
        c.shutdown(socket.SHUT_WR)
        return read_all(c) == b"sum " + str(len(body)).encode() + b"\n"
    except OSError:
        return False
    finally:
        c.close()


def halfclose(addr, port, n):
    body = b"h" * 1000
    return sum(1 for i in range(n) if halfclose_one(addr, port, body))


def letgo(addr, port):
    # A browser tab closed under a stream: the socket goes with bytes unread.
    try:
        c = stream(addr, port)
        c.recv(1024)
        c.close()
        return True
    except OSError:
        return False


def mix(addr, port, n, streams, halves, par):
    kinds = ["s"] * streams + ["h"] * halves + ["e"] * (n - streams - halves)
    # Spread the streams and the half-closes over the run.
    kinds = [kinds[(i * 7919) % n] for i in range(n)] if n % 7919 else kinds
    got = {"s": [0], "h": [0], "e": [0]}
    lock = threading.Lock()
    body = b"h" * 1000
    def work(k):
        for i in range(k, n, par):
            kind = kinds[i]
            if kind == "s":
                ok = letgo(addr, port)
            elif kind == "h":
                ok = halfclose_one(addr, port, body)
            else:
                ok = try_echo(addr, port, "m" + str(i)) == "m" + str(i)
            if ok:
                with lock:
                    got[kind][0] += 1
    ts = [threading.Thread(target=work, args=(k,)) for k in range(par)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    return "echo %d streams %d halfclose %d" % (got["e"][0], got["s"][0], got["h"][0])


def firstbyte(addr, port, secs):
    try:
        c = conn(addr, port, secs)
    except OSError:
        return "refused 0"
    t0 = time.monotonic()
    try:
        c.sendall(b"ECHO x\n")
        d = c.recv(65536)
    except socket.timeout:
        return "timeout " + str(int((time.monotonic() - t0) * 1000))
    except OSError as e:
        how = "reset" if e.errno == errno.ECONNRESET else "error"
        return how + " " + str(int((time.monotonic() - t0) * 1000))
    finally:
        c.close()
    ms = int((time.monotonic() - t0) * 1000)
    if not d:
        return "eof " + str(ms)
    return "data " + str(ms)


def ws(addr, port):
    c = conn(addr, port)
    key = base64.b64encode(os.urandom(16))
    c.sendall(b"GET /hmr HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n"
              b"Connection: Upgrade\r\nSec-WebSocket-Key: " + key + b"\r\n"
              b"Sec-WebSocket-Version: 13\r\n\r\n")
    head = b""
    while b"\r\n\r\n" not in head:
        d = c.recv(1)
        if not d:
            return "no handshake"
        head += d
    want = base64.b64encode(hashlib.sha1(key + b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest())
    if b" 101 " not in head or want not in head:
        return "bad handshake"
    for msg in (b"hello", b"x" * 300, bytes(range(256))):
        mask = os.urandom(4)
        body = bytes(b ^ mask[i % 4] for i, b in enumerate(msg))
        if len(msg) < 126:
            c.sendall(bytes([0x82, 0x80 | len(msg)]) + mask + body)
        else:
            c.sendall(bytes([0x82, 0x80 | 126]) + struct.pack("!H", len(msg)) + mask + body)
        h = b""
        while len(h) < 2:
            h += c.recv(2 - len(h))
        n = h[1] & 0x7F
        if n == 126:
            e = b""
            while len(e) < 2:
                e += c.recv(2 - len(e))
            n = struct.unpack("!H", e)[0]
        data = b""
        while len(data) < n:
            d = c.recv(n - len(data))
            if not d:
                return "cut"
            data += d
        if data != msg:
            return "mismatch"
    c.close()
    return "ok"


def hold(addr, port, path):
    c = stream(addr, port)
    with open(path, "w") as f:
        f.write("up\n")
    c.settimeout(30)
    try:
        while True:
            d = c.recv(65536)
            if not d:
                return "ended eof"
    except socket.timeout:
        return "ended timeout"
    except OSError:
        return "ended reset"


def stall(addr, port, path):
    # A browser that asks for an endless stream and never reads a byte of
    # it, so the relay keeps bytes it cannot hand over.
    c = conn(addr, port)
    c.sendall(b"FLOOD\n")
    if not c.recv(1):
        return "no flood"
    with open(path, "w") as f:
        f.write("up\n")
    time.sleep(30)
    c.close()
    return "slept"


def bigpost(addr, port, path):
    c = conn(addr, port, 60)
    with open(path, "w") as f:
        f.write("sending\n")
    try:
        # The head alone first, so the relay writes it into the pipe of the
        # exec by itself. Every later write then meets a pipe whose room is
        # no whole multiple of what the relay holds. A blocking write would
        # stall the relay there.
        c.sendall(b"POST 1048576\n")
        time.sleep(0.3)
        c.sendall(b"b" * 1048576)
        return "sent"
    except OSError:
        return "cut"


def listening(pid):
    rows = []
    if os.path.isdir("/proc/%d/fd" % pid):
        inodes = set()
        for fd in os.listdir("/proc/%d/fd" % pid):
            try:
                t = os.readlink("/proc/%d/fd/%s" % (pid, fd))
            except OSError:
                continue
            if t.startswith("socket:["):
                inodes.add(t[8:-1])
        for name in ("tcp", "tcp6"):
            with open("/proc/net/" + name) as f:
                for line in f.readlines()[1:]:
                    p = line.split()
                    if p[3] != "0A" or p[9] not in inodes:
                        continue
                    a, port = p[1].split(":")
                    raw = bytes.fromhex(a)
                    if len(raw) == 4:
                        ip = socket.inet_ntop(socket.AF_INET, raw[::-1])
                    else:
                        raw = b"".join(raw[i:i + 4][::-1] for i in range(0, 16, 4))
                        ip = socket.inet_ntop(socket.AF_INET6, raw)
                    rows.append(ip + " " + str(int(port, 16)))
    else:
        import subprocess
        out = subprocess.run(["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"],
                             stdout=subprocess.PIPE, universal_newlines=True).stdout
        for line in out.splitlines():
            if line.startswith("n"):
                a, port = line[1:].rsplit(":", 1)
                if a.startswith("["):
                    a = a[1:-1]
                if a == "*":
                    a = "0.0.0.0 or ::"
                rows.append(a + " " + port)
    return sorted(rows)


def main():
    a = sys.argv[1:]
    cmd = a[0]
    if cmd == "freeport":
        print(freeport(int(a[1])))
        return 0
    if cmd == "listening":
        for r in listening(int(a[1])):
            print(r)
        return 0
    addr, port = a[1], int(a[2])
    if cmd == "echo":
        print(try_echo(addr, port, a[3]))
    elif cmd == "seq":
        n = int(a[3])
        ok = sum(1 for i in range(n) if try_echo(addr, port, "s" + str(i)) == "s" + str(i))
        print("ok " + str(ok))
    elif cmd == "para":
        print("ok " + str(para(addr, port, int(a[3]))))
    elif cmd == "post":
        n = int(a[3])
        body = bytes((i * 7 + 3) % 256 for i in range(n))
        c = conn(addr, port)
        c.sendall(b"POST " + str(n).encode() + b"\n" + body)
        got = read_all(c).decode("ascii", "replace").strip()
        c.close()
        print("match" if got == hashlib.sha256(body).hexdigest() else "mismatch " + got[:16])
    elif cmd == "reset":
        print(reset(addr, port))
    elif cmd == "idle":
        c = conn(addr, port)
        c.sendall(b"LINES\n")
        r = c.makefile("rb")
        if r.readline() != b"ready\n":
            print("no ready")
            return 1
        c.sendall(b"before\n")
        one = r.readline()
        time.sleep(float(a[3]))
        c.sendall(b"after\n")
        two = r.readline()
        print((one + two).decode().replace("\n", " ").strip())
    elif cmd == "cap":
        return cap(addr, port, int(a[3]))
    elif cmd == "bucket":
        return bucket(addr, port, int(a[3]))
    elif cmd == "churn":
        print("ok " + str(churn(addr, port, int(a[3]), int(a[4]))))
    elif cmd == "refuse":
        n = int(a[3])
        k = 0
        for i in range(n):
            how = reset(addr, port).split()[0]
            if how in ("reset", "eof", "refused"):
                k += 1
        print("refused " + str(k))
    elif cmd == "ws":
        print(ws(addr, port))
    elif cmd == "hold":
        print(hold(addr, port, a[3]))
    elif cmd == "stall":
        print(stall(addr, port, a[3]))
    elif cmd == "bigpost":
        print(bigpost(addr, port, a[3]))
    elif cmd == "streamfor":
        print(streamfor(addr, port, float(a[3])))
    elif cmd == "halfclose":
        n = int(a[3])
        print("whole " + str(halfclose(addr, port, n)) + " of " + str(n))
    elif cmd == "mix":
        print(mix(addr, port, int(a[3]), int(a[4]), int(a[5]), int(a[6])))
    elif cmd == "firstbyte":
        print(firstbyte(addr, port, float(a[3]) if len(a) > 3 else 30.0))
    elif cmd == "state":
        try:
            c = conn(addr, port, 2)
            c.close()
            print("open")
        except OSError:
            print("refused")
    return 0


sys.exit(main())
