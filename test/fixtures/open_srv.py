# The server of the tests of cleat open: the dev server in the box. The tests
# run the in-box half on this machine, so this listens on this machine.
#
#   python3 open_srv.py <addr> <port> <ready file> [bind-only]
#
# <addr> is one of 127.0.0.1, ::1, 0.0.0.0 and ::. A v6 address is bound with
# IPV6_V6ONLY on for ::1 and off for ::. With bind-only the socket is bound and
# never listens: it holds the port for a bind and answers no connect. The pid
# is written to the ready file once the socket is up. It runs until it is
# killed.
#
# What a connection asks for, by its first line:
#   ECHO <word>   the word and a newline come back, then the end
#   POST <n>      n bytes follow, the hex sha256 of them comes back, then the end
#   STREAM        an endless stream of 1 KiB chunks
#   FLOOD         an endless stream of 64 KiB chunks, as fast as it goes
#   LINES         `ready`, then every line sent is sent back, until the end
#   SUM           every byte up to the end of what the client sends is counted,
#                 then `sum <n>` comes back, then the end: a client that
#                 half-closes and reads the answer (U4 of round 4)
#   GET ... with `Upgrade: websocket`: a websocket that echoes every frame
import base64
import hashlib
import os
import socket
import struct
import sys
import threading
import time

WS_GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def read_line(c, buf):
    while b"\n" not in buf:
        d = c.recv(65536)
        if not d:
            return None, buf
        buf += d
    i = buf.index(b"\n")
    return buf[:i], buf[i + 1:]


def read_n(c, buf, n):
    while len(buf) < n:
        d = c.recv(65536)
        if not d:
            return None, buf
        buf += d
    return buf[:n], buf[n:]


def websocket(c, first, buf):
    head = first + b"\n"
    while b"\r\n\r\n" not in head:
        line, buf = read_line(c, buf)
        if line is None:
            return
        head += line + b"\n"
    key = b""
    for line in head.split(b"\n"):
        if line.lower().startswith(b"sec-websocket-key:"):
            key = line.split(b":", 1)[1].strip()
    acc = base64.b64encode(hashlib.sha1(key + WS_GUID).digest())
    c.sendall(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
              b"Connection: Upgrade\r\nSec-WebSocket-Accept: " + acc + b"\r\n\r\n")
    while True:
        h, buf = read_n(c, buf, 2)
        if h is None:
            return
        op = h[0] & 0x0F
        n = h[1] & 0x7F
        if n == 126:
            e, buf = read_n(c, buf, 2)
            if e is None:
                return
            n = struct.unpack("!H", e)[0]
        elif n == 127:
            return
        mask, buf = read_n(c, buf, 4)
        if mask is None:
            return
        data, buf = read_n(c, buf, n)
        if data is None:
            return
        data = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        if op == 8:
            c.sendall(b"\x88\x00")
            return
        if n < 126:
            c.sendall(bytes([0x80 | op, n]) + data)
        else:
            c.sendall(bytes([0x80 | op, 126]) + struct.pack("!H", n) + data)


def serve(c):
    try:
        buf = b""
        first, buf = read_line(c, buf)
        if first is None:
            return
        first = first.rstrip(b"\r")
        if first.startswith(b"ECHO "):
            c.sendall(first[5:] + b"\n")
        elif first.startswith(b"POST "):
            body, buf = read_n(c, buf, int(first[5:]))
            if body is not None:
                c.sendall(hashlib.sha256(body).hexdigest().encode() + b"\n")
        elif first == b"STREAM":
            chunk = b"s" * 1023 + b"\n"
            while True:
                c.sendall(chunk)
                time.sleep(0.02)
        elif first == b"FLOOD":
            chunk = b"f" * 65536
            while True:
                c.sendall(chunk)
        elif first == b"LINES":
            c.sendall(b"ready\n")
            while True:
                line, buf = read_line(c, buf)
                if line is None:
                    return
                c.sendall(line + b"\n")
        elif first == b"SUM":
            n = len(buf)
            while True:
                d = c.recv(65536)
                if not d:
                    break
                n += len(d)
            time.sleep(0.2)
            c.sendall(b"sum " + str(n).encode() + b"\n")
        elif first.startswith(b"GET "):
            websocket(c, first, buf)
    except OSError:
        pass
    finally:
        try:
            c.close()
        except OSError:
            pass


def main():
    addr, port, ready = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    bind_only = len(sys.argv) > 4 and sys.argv[4] == "bind-only"
    fam = socket.AF_INET6 if ":" in addr else socket.AF_INET
    s = socket.socket(fam, socket.SOCK_STREAM)
    if fam == socket.AF_INET6:
        s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1 if addr == "::1" else 0)
    s.bind((addr, port))
    if not bind_only:
        s.listen(64)
    tmp = ready + ".tmp"
    with open(tmp, "w") as f:
        f.write("%d\n" % os.getpid())
    os.rename(tmp, ready)
    if bind_only:
        while True:
            time.sleep(3600)
    while True:
        c = s.accept()[0]
        t = threading.Thread(target=serve, args=(c,))
        t.daemon = True
        t.start()


main()
