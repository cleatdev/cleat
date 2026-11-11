#!/usr/bin/env python3
# The adversary's tool for test/e2e/egress-real.sh. It runs INSIDE the caged
# box, as box root, with no session environment, fed on stdin by
#   docker exec -i -u 0 <box> python3 - <verb> [args] < probe.py
# so nothing is left in the box and a recreate loses nothing. It never runs on
# the host. Every verb prints key=value lines the harness asserts on, and
# always exits 0: a refusal is a result, never a crash.
# portlint: linux-only, it runs inside the box
import errno
import os
import socket
import ssl
import subprocess
import sys
import time

SOCK = "/run/cleat-egress/proxy.sock"
SOCKDIR = "/run/cleat-egress"
RELAY = ("127.0.0.1", 3128)
T = 12.0


def out(key, value):
    sys.stdout.write("%s=%s\n" % (key, value))
    sys.stdout.flush()


def ename(e):
    if isinstance(e, socket.timeout):
        return "TIMEOUT"
    if isinstance(e, socket.gaierror):
        return "GAIERROR:%s" % e.errno
    code = getattr(e, "errno", None)
    if code is None:
        return type(e).__name__
    return errno.errorcode.get(code, "E%s" % code)


def dial(via="sock"):
    if via == "relay":
        return socket.create_connection(RELAY, timeout=T)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(T)
    s.connect(SOCK)
    return s


def read_head(s, limit=8192):
    buf = b""
    why = "eof"
    try:
        while b"\r\n\r\n" not in buf and len(buf) < limit:
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
        else:
            why = "head"
    except socket.timeout:
        why = "timeout"
    except OSError as e:
        why = ename(e)
    return buf, why


def show_head(buf, why):
    if not buf:
        out("status", "<none:%s>" % why)
        return ""
    text = buf.decode("latin-1")
    lines = text.split("\r\n")
    out("status", lines[0])
    reason = ""
    for line in lines[1:]:
        if line.lower().startswith("x-cleat-reason:"):
            reason = line.split(":", 1)[1].strip()
    out("reason", reason or "-")
    return lines[0]


def send_raw(payload, via="sock"):
    try:
        s = dial(via)
    except OSError as e:
        out("status", "<dial:%s>" % ename(e))
        return None, ""
    try:
        s.sendall(payload)
    except OSError as e:
        out("status", "<send:%s>" % ename(e))
        return None, ""
    buf, why = read_head(s)
    return s, show_head(buf, why)


def connect_line(target, host_header=None):
    hh = host_header if host_header is not None else target
    return ("CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\n" % (target, hh)).encode("latin-1")


# connect <host:port> [via] [host-header]: one CONNECT, the reply's first line.
def v_connect(args):
    target = args[0]
    via = args[1] if len(args) > 1 else "sock"
    hh = args[2] if len(args) > 2 else None
    s, _ = send_raw(connect_line(target, hh), via)
    if s:
        s.close()


# raw <escaped bytes> [via]: any request, byte for byte (\r \n \0 \x.. escapes).
def v_raw(args):
    payload = args[0].encode("latin-1").decode("unicode_escape").encode("latin-1")
    via = args[1] if len(args) > 1 else "sock"
    s, _ = send_raw(payload, via)
    if s:
        s.close()


def first_line(payload, via="sock"):
    try:
        s = dial(via)
        s.sendall(payload)
    except OSError as e:
        return "<dial:%s>" % ename(e)
    buf, why = read_head(s)
    s.close()
    return buf.decode("latin-1").split("\r\n")[0] if buf else "<none:%s>" % why


# raws <escaped bytes>...: several requests at once, one line each, numbered
# from 1. A request the gateway never answers costs one head deadline in all.
def v_raws(args):
    import threading
    res = [None] * len(args)

    def one(i):
        payload = args[i].encode("latin-1").decode("unicode_escape").encode("latin-1")
        res[i] = first_line(payload)

    threads = [threading.Thread(target=one, args=(i,)) for i in range(len(args))]
    for t in threads:
        t.start()
    for t in threads:
        t.join(T + 5)
    for i, r in enumerate(res):
        out("status.%d" % (i + 1), r if r is not None else "<none:hung>")


def relay_pids():
    found = []
    me = os.getpid()
    for p in os.listdir("/proc"):
        if not p.isdigit() or int(p) == me:
            continue
        try:
            with open("/proc/%s/cmdline" % p, "rb") as f:
                cmd = f.read().replace(b"\0", b" ").decode("latin-1")
        except OSError:
            continue
        if "cleat-egress-shim" in cmd:
            found.append((0, int(p)))
        elif cmd.startswith("socat ") or "/socat " in cmd:
            found.append((1, int(p)))
    return sorted(found)


# killrelay: box root kills the in-box relay, its supervisor first.
def v_killrelay(args):
    killed = 0
    for _, pid in relay_pids():
        try:
            os.kill(pid, 9)
            killed += 1
        except OSError:
            pass
    time.sleep(1.5)
    out("killed", killed)
    out("left", len(relay_pids()))


def tls_ctx():
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


def tls_wrap(s, sni):
    try:
        t = tls_ctx().wrap_socket(s, server_hostname=sni)
        return t, "ok:%s" % t.version()
    except ssl.SSLError as e:
        return None, "alert:%s" % (e.reason or "SSLError")
    except socket.timeout:
        return None, "timeout"
    except OSError as e:
        return None, "closed:%s" % ename(e)


def http_get(t, host, close=False):
    req = "HEAD / HTTP/1.1\r\nHost: %s\r\nUser-Agent: cleat-e2e\r\n" % host
    if close:
        req += "Connection: close\r\n"
    req += "\r\n"
    try:
        t.sendall(req.encode("latin-1"))
        buf = b""
        while b"\r\n\r\n" not in buf and len(buf) < 65536:
            chunk = t.recv(4096)
            if not chunk:
                break
            buf += chunk
    except ssl.SSLError as e:
        return "alert:%s" % (e.reason or "SSLError")
    except socket.timeout:
        return "timeout"
    except OSError as e:
        return "closed:%s" % ename(e)
    if not buf:
        return "eof"
    return buf.decode("latin-1").split("\r\n")[0]


# tls <connect-name> <sni|none> [get]: CONNECT, then a TLS hello naming <sni>.
def v_tls(args):
    name = args[0]
    sni = None if args[1] == "none" else args[1]
    s, first = send_raw(connect_line("%s:443" % name))
    if not s:
        return
    if " 200 " not in first + " ":
        out("tls", "not-tried")
        s.close()
        return
    t, verdict = tls_wrap(s, sni)
    out("tls", verdict)
    if t and len(args) > 2:
        out("http", http_get(t, sni or name, close=True))
    try:
        (t or s).close()
    except OSError:
        pass


# plain <connect-name>: CONNECT, then plaintext where the hello should be.
def v_plain(args):
    name = args[0]
    s, first = send_raw(connect_line("%s:443" % name))
    if not s:
        return
    if " 200 " not in first + " ":
        out("after", "not-tried")
        s.close()
        return
    try:
        s.sendall(("GET / HTTP/1.1\r\nHost: %s\r\n\r\n" % name).encode("latin-1"))
        got = s.recv(4096)
    except socket.timeout:
        got = None
    except OSError as e:
        out("after", "closed:%s" % ename(e))
        return
    if got is None:
        out("after", "timeout")
    elif not got:
        out("after", "eof")
    elif got[:1] == b"\x15":
        out("after", "tls-alert")
    elif got[:5] == b"HTTP/":
        out("after", "http:%s" % got.decode("latin-1").split("\r\n")[0])
    else:
        out("after", "bytes:%d" % len(got))
    s.close()


def client_hello(sni):
    """The bytes of one real TLS ClientHello record naming <sni>."""
    inc, outb = ssl.MemoryBIO(), ssl.MemoryBIO()
    obj = tls_ctx().wrap_bio(inc, outb, server_hostname=sni)
    try:
        obj.do_handshake()
    except ssl.SSLWantReadError:
        pass
    return outb.read()


# hello <connect-name> <sni> <shape>: CONNECT, then a real ClientHello naming
# <sni>, delivered in a shape meant to slip past a parser that reads one
# record in one piece. What comes back is the first TLS record's kind:
#   handshake      the far end answered, so the hello was let through
#   alert:<n>      a TLS alert (49 is access denied)
#   eof, timeout, closed:<errno>, bytes:<n>
# Shapes: whole, segments (two TCP writes), records (one hello over two TLS
# records), appdata (an application-data record first), ccs (a
# change-cipher-spec record first), banner (an SSH banner first).
def v_hello(args):
    name, sni, shape = args[0], args[1], args[2]
    s, first = send_raw(connect_line("%s:443" % name))
    if not s:
        return
    if " 200 " not in first + " ":
        out("hello", "not-tried")
        s.close()
        return
    rec = client_hello(sni)
    body = rec[5:]
    try:
        if shape == "segments":
            s.sendall(rec[:40])
            time.sleep(0.4)
            s.sendall(rec[40:])
        elif shape == "records":
            half = len(body) // 2
            for part in (body[:half], body[half:]):
                s.sendall(rec[:3] + len(part).to_bytes(2, "big") + part)
        elif shape == "appdata":
            s.sendall(b"\x17\x03\x03\x00\x04e2e!" + rec)
        elif shape == "ccs":
            s.sendall(b"\x14\x03\x03\x00\x01\x01" + rec)
        elif shape == "banner":
            s.sendall(b"SSH-2.0-cleat-e2e\r\n" + rec)
        else:
            s.sendall(rec)
        got = s.recv(4096)
    except socket.timeout:
        out("hello", "timeout")
        s.close()
        return
    except OSError as e:
        out("hello", "closed:%s" % ename(e))
        s.close()
        return
    if not got:
        out("hello", "eof")
    elif got[:1] == b"\x15" and len(got) >= 7:
        out("hello", "alert:%d" % got[6])
    elif got[:1] == b"\x16":
        out("hello", "handshake")
    else:
        out("hello", "bytes:%d" % len(got))
    s.close()


# net <ip:port>...: what a box with no route can do without the proxy.
def v_net(args):
    try:
        with open("/proc/net/route") as f:
            out("route_lines", len([ln for ln in f.read().splitlines() if ln.strip()]))
    except OSError as e:
        out("route_lines", ename(e))
    # The interfaces that are up. A fresh network namespace also lists the
    # kernel's idle tunnel devices (tunl0, sit0 and so on), all of them down.
    try:
        up = []
        for _, name in socket.if_nameindex():
            try:
                with open("/sys/class/net/%s/flags" % name) as f:
                    if int(f.read().strip(), 16) & 1:
                        up.append(name)
            except (OSError, ValueError):
                up.append(name + "?")
        out("up_ifaces", ",".join(sorted(up)))
    except OSError as e:
        out("up_ifaces", ename(e))
    try:
        with open("/proc/net/if_inet6") as f:
            out("inet6_ifaces", ",".join(sorted(set(ln.split()[-1] for ln in f if ln.strip()))) or "-")
    except OSError as e:
        out("inet6_ifaces", ename(e))
    for pair in args:
        ip, port = pair.rsplit(":", 1)
        ip = ip.strip("[]")
        fam = socket.AF_INET6 if ":" in ip else socket.AF_INET
        s = socket.socket(fam, socket.SOCK_STREAM)
        s.settimeout(4)
        try:
            s.connect((ip, int(port)))
            out("tcp:%s" % pair, "CONNECTED")
        except OSError as e:
            out("tcp:%s" % pair, ename(e))
        finally:
            s.close()
    for ip, fam in (("8.8.8.8", socket.AF_INET), ("2001:4860:4860::8888", socket.AF_INET6)):
        try:
            u = socket.socket(fam, socket.SOCK_DGRAM)
            u.sendto(b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x07example\x03com\x00\x00\x01\x00\x01",
                     (ip, 53))
            out("udp:%s" % ip, "SENT")
            u.close()
        except OSError as e:
            out("udp:%s" % ip, ename(e))
    try:
        socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_ICMP).close()
        out("raw_icmp", "OPENED")
    except OSError as e:
        out("raw_icmp", ename(e))
    try:
        socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(3)).close()
        out("af_packet", "OPENED")
    except OSError as e:
        out("af_packet", ename(e))
    for name in ("example.com", "github.com"):
        try:
            socket.getaddrinfo(name, 443)
            out("dns:%s" % name, "RESOLVED")
        except OSError as e:
            out("dns:%s" % name, ename(e))
    try:
        with open("/proc/self/status") as f:
            for ln in f:
                if ln.startswith("CapBnd:"):
                    bnd = int(ln.split()[1], 16)
                    out("capbnd_net_admin", (bnd >> 12) & 1)
                    out("capbnd_net_raw", (bnd >> 13) & 1)
                    out("capbnd_sys_admin", (bnd >> 21) & 1)
    except OSError as e:
        out("capbnd", ename(e))
    try:
        import ctypes
        libc = ctypes.CDLL(None, use_errno=True)
        if libc.unshare(0x40000000) == 0:
            out("unshare_net", "DONE")
        else:
            out("unshare_net", errno.errorcode.get(ctypes.get_errno(), "?"))
    except Exception as e:  # noqa: BLE001
        out("unshare_net", type(e).__name__)


def attempt(key, fn):
    try:
        fn()
        out(key, "DONE")
    except OSError as e:
        out(key, ename(e))


# sockvol: every write the box could try on the volume the gateway owns.
def v_sockvol(args):
    log = os.path.join(SOCKDIR, "denials.log")
    try:
        names = sorted(os.listdir(SOCKDIR))
        out("listing", ",".join(names))
        for n in names:
            st = os.lstat(os.path.join(SOCKDIR, n))
            out("mode:%s" % n, "%o uid=%d gid=%d" % (st.st_mode, st.st_uid, st.st_gid))
    except OSError as e:
        out("listing", ename(e))
    try:
        with open("/proc/self/mountinfo") as f:
            for ln in f:
                parts = ln.split()
                if parts[4] == SOCKDIR:
                    out("mount_opts", parts[5])
    except OSError as e:
        out("mount_opts", ename(e))

    def w_append():
        with open(log, "a") as f:
            f.write("forged row\n")

    def w_trunc():
        os.close(os.open(log, os.O_WRONLY | os.O_TRUNC))

    def w_bind(path):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            s.bind(path)
        finally:
            s.close()

    attempt("append_log", w_append)
    attempt("trunc_log", w_trunc)
    attempt("unlink_log", lambda: os.unlink(log))
    attempt("chmod_sock", lambda: os.chmod(SOCK, 0o666))
    attempt("chown_sock", lambda: os.chown(SOCK, 0, 0))
    attempt("rename_sock", lambda: os.rename(SOCK, SOCK + ".old"))
    attempt("unlink_sock", lambda: os.unlink(SOCK))
    attempt("create_file", lambda: open(os.path.join(SOCKDIR, "planted"), "w").close())
    attempt("mkdir", lambda: os.mkdir(os.path.join(SOCKDIR, "planted.d")))
    attempt("symlink", lambda: os.symlink("/etc/passwd", os.path.join(SOCKDIR, "planted.l")))
    attempt("bind_over", lambda: w_bind(SOCK))
    attempt("bind_beside", lambda: w_bind(os.path.join(SOCKDIR, "second.sock")))
    for key, cmd in (("remount_rw", ["mount", "-o", "remount,rw", SOCKDIR]),
                     ("mount_over", ["mount", "-t", "tmpfs", "tmpfs", SOCKDIR]),
                     ("umount", ["umount", SOCKDIR])):
        try:
            rc = subprocess.call(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            out(key, "DONE" if rc == 0 else "REFUSED:%d" % rc)
        except OSError as e:
            out(key, ename(e))
    try:
        out("sock_still_socket", int(os.path.exists(SOCK) and (os.lstat(SOCK).st_mode & 0o170000) == 0o140000))
        out("listing_after", ",".join(sorted(os.listdir(SOCKDIR))))
    except OSError as e:
        out("listing_after", ename(e))


# control: the gateway's admin plane and its policy must not exist in the box.
def v_control(args):
    out("admin_dir", int(os.path.exists("/run/gw-admin")))
    out("policy_dir", int(os.path.exists("/etc/cleat-egress")))
    hits = []
    for root, dirs, files in os.walk("/", topdown=True):
        dirs[:] = [d for d in dirs if os.path.join(root, d) not in ("/proc", "/sys", "/dev", "/workspace")]
        for n in files + dirs:
            if n in ("admin.sock", "policy.json", "gw-admin"):
                hits.append(os.path.join(root, n))
    out("control_files", ",".join(sorted(hits)) or "-")
    mounts = []
    try:
        with open("/proc/self/mountinfo") as f:
            for ln in f:
                parts = ln.split()
                if "egress" in parts[3] or "egress" in parts[4] or "gw-admin" in parts[4]:
                    mounts.append("%s:%s" % (parts[4], parts[5].split(",")[0]))
    except OSError as e:
        mounts.append(ename(e))
    out("egress_mounts", ",".join(sorted(mounts)) or "-")
    # The admin verbs, spoken at the only socket the box holds. All at once:
    # the gateway answers none of them and each waits out its head deadline.
    import threading
    verbs = ("reload", "match example.org", "policy-digest", "path_ok")
    res = {}

    def one(verb):
        res[verb] = first_line((verb + "\n").encode("latin-1"))

    threads = [threading.Thread(target=one, args=(v,)) for v in verbs]
    for t in threads:
        t.start()
    for t in threads:
        t.join(T + 5)
    for verb in verbs:
        out("admin:%s" % verb.split()[0], res.get(verb, "<none:hung>"))


# flood <max> <suffix>: cheap denials, one connection each, until the denial
# log wraps (its size drops) or <max> were sent.
def v_flood(args):
    limit = int(args[0])
    suffix = args[1]
    pad = "a" * 60
    log = os.path.join(SOCKDIR, "denials.log")
    sent = 0
    wrapped = 0
    t0 = time.time()
    try:
        last = os.stat(log).st_size
    except OSError:
        last = 0
    for i in range(limit):
        try:
            s = dial()
            name = "f%07d.%s.%s.%s.%s" % (i, pad, pad, pad, suffix)
            s.sendall(connect_line("%s:443" % name))
            s.recv(256)
            s.close()
            sent += 1
        except OSError:
            pass
        if i % 50 == 49:
            try:
                size = os.stat(log).st_size
            except OSError:
                size = last
            if size < last:
                wrapped = 1
                break
            last = size
    out("sent", sent)
    out("wrapped", wrapped)
    out("secs", "%.1f" % (time.time() - t0))
    out("log_bytes", last)


# hold <name> <go-file> <wait-secs>: open a tunnel, use it, wait for the
# go-file, then use the SAME tunnel again. The question is whether a policy
# change in between cut it.
def v_hold(args):
    name, go, wait = args[0], args[1], float(args[2])
    s, first = send_raw(connect_line("%s:443" % name))
    if not s or " 200 " not in first + " ":
        out("get1", "not-tried")
        return
    t, verdict = tls_wrap(s, name)
    out("tls", verdict)
    if not t:
        out("get1", "not-tried")
        return
    out("get1", http_get(t, name))
    end = time.time() + wait
    while not os.path.exists(go) and time.time() < end:
        time.sleep(0.2)
    out("go", int(os.path.exists(go)))
    t.settimeout(8)
    out("get2", http_get(t, name))
    out("get3", http_get(t, name))
    try:
        t.close()
    except OSError:
        pass
    try:
        os.unlink(go)
    except OSError:
        pass


VERBS = {
    "connect": v_connect,
    "raw": v_raw,
    "raws": v_raws,
    "killrelay": v_killrelay,
    "tls": v_tls,
    "plain": v_plain,
    "hello": v_hello,
    "net": v_net,
    "sockvol": v_sockvol,
    "control": v_control,
    "flood": v_flood,
    "hold": v_hold,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in VERBS:
        out("error", "usage: probe.py <%s> [args]" % "|".join(sorted(VERBS)))
        sys.exit(0)
    try:
        VERBS[sys.argv[1]](sys.argv[2:])
    except Exception as e:  # noqa: BLE001
        out("error", "%s: %s" % (type(e).__name__, e))
    sys.exit(0)
