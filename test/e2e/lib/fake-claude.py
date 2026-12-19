#!/usr/bin/env python3
"""fake-claude.py: a stand-in for Claude Code inside a test box, for the
sign-in cases of test/e2e. It plays the box side of a loopback sign-in with
no account and no request to anybody:

  claude auth login
    1. listens on a loopback port of its own choosing
    2. hands an authorize URL that names that port to $BROWSER, as the real
       binary does (the URL is never loaded by anything)
    3. takes one GET /callback?code=..&state=.. and checks the state
    4. writes a placeholder credential with made-up values into the store the
       environment names (CLAUDE_SECURESTORAGE_CONFIG_DIR, else ~/.claude)
    5. answers the browser and exits

Every other invocation is handed to the real binary, kept beside the wrapper
as claude.e2e-real.

The plan is /tmp/cleat-e2e-claude/plan, lines of key=value written by the
harness. (The unit suite names another directory with CLEAT_E2E_CLAUDE_CTL, so
a test never writes outside its own scratch.) Every key has a default:

  label=lab-a            names the made-up login. Tokens are e2e-at-<label>-<gen>
                         and e2e-rt-<label>-<gen>
  gen=1                  the generation of that login (a refresh would raise it)
  expires_in=28800       seconds until the access token expires. May be small
  refresh_expires_in=    seconds until the refresh token expires. Empty writes
                         no refreshTokenExpiresAt, as older logins have none
  listen=v4              v4 binds 127.0.0.1 (the real 2.1.322 does), v6 binds ::1
  reply=redirect         what the browser is answered with after a good callback:
                         redirect        a 302 to the success page, as the real binary
                         redirect:<url>  a 302 to a URL the box picks (finding R02:
                                         the forward must not hand it to the browser)
                         page:N          a 200 with an N byte body that starts with
                                         BOX-AUTHORED-PAGE (for the bound on the forward)
                         Every answer carries the header X-E2E-Box-Wrote, so a
                         case can tell bytes the box wrote from a page of the host
  write=yes              no leaves the store alone and still exits 0
  store=env              env writes where CLAUDE_SECURESTORAGE_CONFIG_DIR says, as
                         the real binary does. home ignores that variable and
                         writes to ~/.claude, which is what a Claude Code that
                         stopped honouring it would do
  rc=0                   the exit status after a good callback
  wait=120               seconds to wait for the callback
  linger=0.3             seconds between the answer to the browser and the exit.
                         The real binary answers, then finishes its own work
  mode=standin           real hands `auth login` to the real binary as well, for
                         the case that runs the real sign-in as far as it goes
  host=claude.com        the host of the authorize URL it hands over. A case of a
                         project's [browser] names another one (round B of v1.7.1).
                         Nothing loads it: the stand-in for the browser only calls
                         the loopback redirect_uri back
  also=                  a host name. With mode=real one request goes to
                         https://<host>/ from inside the box before the real
                         sign-in starts: a sign-in that came to need one more host.
                         Only the bite script sets it, to prove the case sees it

  claude e2e-refresh     writes the credential of the plan and nothing else. It
                         plays a token refresh that happened inside the box

What it leaves in /tmp/cleat-e2e-claude/trace, one fact per line, for the
harness to read: argv, the store it was pointed at, the proxy settings it was
started with, the URL it opened, the request line it got, whether the state
matched, where it wrote.

Nothing here is a real token, a real client id or a real account.
Python 3 standard library only.
"""
import json
import os
import secrets
import socket
import subprocess
import sys
import time
import urllib.request
from urllib.parse import parse_qs, quote, urlsplit

CTL = os.environ.get("CLEAT_E2E_CLAUDE_CTL") or "/tmp/cleat-e2e-claude"
REAL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "claude.e2e-real")
MARK = b"BOX-AUTHORED-PAGE"
SUCCESS = "https://platform.claude.com/oauth/code/success?app=claude-code"
WROTE = b"X-E2E-Box-Wrote: 1\r\n"


def plan():
    p = {"label": "lab-a", "gen": "1", "expires_in": "28800", "refresh_expires_in": "",
         "listen": "v4", "reply": "redirect", "write": "yes", "store": "env", "rc": "0",
         "wait": "120", "linger": "0.3", "mode": "standin", "host": "claude.com"}
    p["also"] = ""
    try:
        with open(os.path.join(CTL, "plan")) as f:
            for line in f:
                k, sep, v = line.strip().partition("=")
                if sep and k in p:
                    p[k] = v
    except OSError:
        pass
    return p


def trace(line):
    try:
        with open(os.path.join(CTL, "trace"), "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


def store_dir(p):
    d = os.environ.get("CLAUDE_SECURESTORAGE_CONFIG_DIR")
    if d and p["store"] != "home":
        return d
    return os.path.join(os.environ.get("HOME", "/home/coder"), ".claude")


def write_credential(p):
    now_ms = int(time.time() * 1000)
    login = {
        "accessToken": "e2e-at-%s-%s" % (p["label"], p["gen"]),
        "refreshToken": "e2e-rt-%s-%s" % (p["label"], p["gen"]),
        "expiresAt": now_ms + int(float(p["expires_in"]) * 1000),
        "scopes": ["user:inference", "user:profile"],
        "subscriptionType": "max",
    }
    if p["refresh_expires_in"] != "":
        login["refreshTokenExpiresAt"] = now_ms + int(float(p["refresh_expires_in"]) * 1000)
    d = store_dir(p)
    path = os.path.join(d, ".credentials.json")
    doc = {}
    try:
        with open(path) as f:
            doc = json.load(f)
        if not isinstance(doc, dict):
            doc = {}
    except (OSError, ValueError):
        doc = {}
    doc["claudeAiOauth"] = login
    os.makedirs(d, mode=0o700, exist_ok=True)
    tmp = path + ".e2e-tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(doc, f)
    os.replace(tmp, path)
    trace("wrote=%s" % path)
    trace("wrote-refresh=%s" % login["refreshToken"])


def auth_login(p):
    os.makedirs(CTL, exist_ok=True)
    try:
        os.remove(os.path.join(CTL, "trace"))
    except OSError:
        pass
    trace("argv=%s" % " ".join(sys.argv[1:]))
    trace("store-env=%s" % os.environ.get("CLAUDE_SECURESTORAGE_CONFIG_DIR", ""))
    for k in ("HTTPS_PROXY", "NO_PROXY", "NODE_USE_ENV_PROXY", "DISABLE_TELEMETRY", "BROWSER"):
        trace("env %s=%s" % (k, os.environ.get(k, "")))
    trace("tty=%d" % (1 if sys.stdout.isatty() else 0))
    if p["listen"] == "v6":
        srv = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        srv.bind(("::1", 0))
    else:
        srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        srv.bind(("127.0.0.1", 0))
    srv.listen(4)
    port = srv.getsockname()[1]
    state = secrets.token_urlsafe(24)
    url = ("https://%s/cai/oauth/authorize?code=true&client_id=e2e-made-up-client"
           "&response_type=code&redirect_uri=%s&scope=user%%3Aprofile+user%%3Ainference"
           "&code_challenge=e2e-made-up-challenge&code_challenge_method=S256&state=%s"
           % (p["host"], quote("http://localhost:%d/callback" % port, safe=""), state))
    trace("port=%d" % port)
    trace("opened=%s" % url)
    sys.stdout.write("Opening browser to sign in…\n")
    sys.stdout.write("If the browser didn't open, visit: (stand-in, nothing to visit)\n")
    sys.stdout.flush()
    browser = os.environ.get("BROWSER")
    if browser:
        try:
            subprocess.run([browser, url], timeout=10, check=False)
        except (OSError, subprocess.SubprocessError) as e:
            trace("browser-failed=%s" % e)
    deadline = time.time() + float(p["wait"])
    served = 0
    while True:
        left = deadline - time.time()
        if left <= 0:
            trace("timeout=no good callback")
            sys.stdout.write("Login failed: nobody called back\n")
            return 1
        srv.settimeout(left)
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            continue
        served += 1
        conn.settimeout(10)
        data = b""
        try:
            while b"\r\n\r\n" not in data and len(data) < 65536:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                data += chunk
        except socket.timeout:
            pass
        trace("request-bytes=%d" % len(data))
        line = data.split(b"\r\n", 1)[0].decode("latin-1")
        trace("request-line=%s" % line)
        parts = line.split(" ")
        if len(parts) < 2:
            trace("empty-request=%d" % served)
            conn.close()
            continue
        q = parse_qs(urlsplit(parts[1]).query)
        code = (q.get("code") or [""])[0]
        got_state = (q.get("state") or [""])[0]
        trace("code=%s" % code)
        if got_state != state or not code:
            trace("state-ok=0")
            body = b"Invalid state parameter"
            conn.sendall(b"HTTP/1.1 400 Bad Request\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
            conn.close()
            continue
        trace("state-ok=1")
        if p["write"] == "yes":
            write_credential(p)
        if p["reply"].startswith("page:"):
            n = int(p["reply"][5:])
            body = (MARK + b" " + b"x" * n)[:n] if n >= len(MARK) else MARK
            head = b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n" + WROTE + b"Content-Length: %d\r\nConnection: close\r\n\r\n" % len(body)
            try:
                conn.sendall(head + body)
                trace("replied=page %d" % len(body))
            except OSError as e:
                trace("reply-failed=%s" % e)
        else:
            where = p["reply"][9:] if p["reply"].startswith("redirect:") else SUCCESS
            try:
                conn.sendall(b"HTTP/1.1 302 Found\r\nLocation: " + where.encode("latin-1") + b"\r\n" + WROTE
                             + b"Content-Length: 0\r\nConnection: close\r\n\r\n")
                trace("replied=redirect %s" % where)
            except OSError as e:
                trace("reply-failed=%s" % e)
        try:
            conn.close()
        except OSError:
            pass
        rc = int(p["rc"])
        time.sleep(float(p["linger"]))
        sys.stdout.write("Login successful.\n" if rc == 0 else "Login failed: stand-in told to fail\n")
        sys.stdout.flush()
        trace("exit=%d" % rc)
        return rc


def main():
    args = sys.argv[1:]
    p = plan()
    if args[:1] == ["e2e-refresh"]:
        write_credential(p)
        return 0
    if args[:2] == ["auth", "login"] and p["mode"] != "real":
        return auth_login(p)
    if args[:2] == ["auth", "login"] and p["also"]:
        try:
            urllib.request.urlopen("https://%s/" % p["also"], timeout=20).read(1)
            trace("also=%s reached" % p["also"])
        except Exception as e:
            trace("also=%s failed: %s" % (p["also"], e))
    if os.path.exists(REAL):
        os.execv(REAL, ["claude"] + args)
    sys.stderr.write("fake-claude: no real binary beside the stand-in for: %s\n" % " ".join(args))
    return 127


if __name__ == "__main__":
    sys.exit(main())
