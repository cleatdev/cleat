#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Integration: cleat open against a REAL Docker engine.
#
# The unit tests of cleat open (test/unit/open.bats) run the relay against a
# stand-in for docker exec. Here the real binary forwards a port of a real box:
# a body fetched through the forward from `python3 -m http.server` run as coder,
# a websocket echoed, `cleat stop` ending the forward. Then what happens to a
# dev server a `cleat shell` started when that shell ends and when its terminal
# hangs up (I-7 of the job, printed as the lines `# I-7: ...`).
#
# The session a forward needs is a marker of a live process of this test where
# the test is not about sessions. Where it is, a real `cleat shell` in a pty.
# Every wait polls a condition under a bound. Skipped if docker is unavailable.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup_file() {
  if ! command -v docker &>/dev/null; then
    skip "docker not available"
  fi
  if ! docker info &>/dev/null; then
    skip "docker daemon not reachable"
  fi
  local repo_root _build_log
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  _build_log="$(docker build -q -t cleat -f "$repo_root/docker/Dockerfile" "$repo_root/docker/" 2>&1)" || {
    echo "# docker build failed, nothing below was tested:" >&3
    echo "$_build_log" | sed 's/^/#   /' >&3
    skip "could not build cleat image"
  }
}

setup() {
  _common_setup
  # The release news counted as seen: its first showing at a terminal holds
  # the launch of a cleat shell in a pty for a key the driver never types.
  pty_news_seen
  INT_PROJECT="$TEST_TEMP/int-open"
  mkdir -p "$INT_PROJECT"
  KILLS="$TEST_TEMP/kill.pids"
  : > "$KILLS"
  FX="$PROJECT_ROOT/test/fixtures"
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  INT_CN="$(int_cname)"
  # The CLI is not sourced here: its run dir under the HOME of the test.
  INT_RUN="$HOME/.config/cleat/run/$INT_CN"
}

teardown() {
  local pid
  for pid in $(cat "$KILLS" 2>/dev/null); do
    case "$pid" in '' | *[!0123456789]*) continue ;; esac
    kill -9 "$pid" 2>/dev/null || true
  done
  if [ -n "${INT_CN:-}" ]; then
    (cd "$INT_PROJECT" && "$CLI" open --close --all) > /dev/null 2>&1 || true
    docker rm -f "$INT_CN" > /dev/null 2>&1 || true
  fi
  _common_teardown
}

# A session of the box: the marker of a live process of this test.
_int_session() {
  ( exec sleep 600 ) 3>&- > /dev/null 2>&1 &
  INT_SESS=$!
  echo "$INT_SESS" >> "$KILLS"
  mkdir -p "$INT_RUN"
  : > "$INT_RUN/.attached.$INT_SESS"
}

# True when something listens on 127.0.0.1:<port> in the box.
_int_listens() {
  docker exec -u coder "$INT_CN" python3 -c 'import socket, sys
s = socket.socket()
s.settimeout(1)
sys.exit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)' "$1" > /dev/null 2>&1
}

_int_quiet() { ! _int_listens "$1"; }

# Poll a command every 0.2 s for at most $1 seconds.
_int_poll() {
  local secs="$1" i=0
  shift
  while [ "$i" -lt $((secs * 5)) ]; do
    "$@" && return 0
    sleep 0.2
    i=$((i + 1))
  done
  "$@"
}

# The host port of the URL line that cleat open printed (off a terminal the
# URL stands alone on its line).
_int_url_port() {
  printf '%s\n' "$1" | sed -n 's|^http://localhost:\([0123456789]*\)$|\1|p'
}

_int_fetch() {                           # <url>
  python3 -c 'import sys, urllib.request
print(urllib.request.urlopen(sys.argv[1], timeout=10).read().decode().strip())' "$1"
}

_int_refused() {                         # <host port>
  [ "$(python3 "$FX/open_cli.py" state 127.0.0.1 "$1")" = refused ]
}

_int_no_state() { [ ! -e "$INT_RUN/forwards/$1.fwd" ]; }

@test "integration open: a body from python3 -m http.server in the box comes through the forward and cleat stop ends it" {
  local hp
  _int_session
  docker exec -u coder "$INT_CN" sh -c 'mkdir -p /tmp/www && echo open-integration-body > /tmp/www/index.txt'
  docker exec -d -u coder "$INT_CN" python3 -m http.server 3000 --bind 127.0.0.1 --directory /tmp/www
  run _int_poll 15 _int_listens 3000
  assert_success
  run "$CLI" open --no-browser 3000
  assert_success
  hp="$(_int_url_port "$output")"
  run test -n "$hp"
  assert_success
  run _int_fetch "http://localhost:$hp/index.txt"
  assert_output "open-integration-body"
  run "$CLI" stop
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$hp → port 3000 of box \"main\"."
  run _int_refused "$hp"
  assert_success
  run _int_no_state 3000
  assert_success
}

@test "integration open: a websocket echoes through the forward" {
  local hp
  _int_session
  docker cp "$FX/open_srv.py" "$INT_CN:/tmp/open_srv.py"
  docker exec -d -u coder "$INT_CN" python3 /tmp/open_srv.py 127.0.0.1 3001 /tmp/srv.ready
  run _int_poll 15 _int_listens 3001
  assert_success
  run "$CLI" open --no-browser 3001
  assert_success
  hp="$(_int_url_port "$output")"
  run test -n "$hp"
  assert_success
  run _portable_timeout 30 python3 "$FX/open_cli.py" ws 127.0.0.1 "$hp"
  assert_output "ok"
  run "$CLI" open --close 3001
  assert_success
  run _int_refused "$hp"
  assert_success
}

# Drive a real `cleat shell` in a pty: start a dev server in it with `&`,
# wait for the file <go>, then end the shell by `exit` or hang up its
# terminal. Writes what the terminal showed to <out>.
_int_shell_driver() {
  cat > "$TEST_TEMP/drive.py" <<'PY'
import os, pty, select, signal, sys, time
mode, port, go, out = sys.argv[1:5]
argv = sys.argv[5:]
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp(argv[0], argv)
buf = b""
def pump(secs):
    global buf
    end = time.time() + secs
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                d = os.read(fd, 65536)
            except OSError:
                return False
            if not d:
                return False
            buf += d
    return True
def until(pat, secs):
    end = time.time() + secs
    while time.time() < end:
        if pat in buf:
            return True
        if not pump(0.2):
            return pat in buf
    return pat in buf
ok = until(b"$ ", 60)
os.write(fd, ("python3 -m http.server %s --bind 127.0.0.1 > /dev/null 2>&1 &\n" % port).encode())
end = time.time() + 120
while not os.path.exists(go) and time.time() < end:
    pump(0.2)
if mode == "exit":
    os.write(fd, b"exit\n")
    pump(30)
else:
    os.close(fd)
rc = None
end = time.time() + 30
while time.time() < end:
    p, st = os.waitpid(pid, os.WNOHANG)
    if p:
        rc = st
        break
    time.sleep(0.1)
if rc is None:
    os.kill(pid, signal.SIGKILL)
    os.waitpid(pid, 0)
with open(out, "wb") as f:
    f.write(buf)
sys.exit(0 if ok else 3)
PY
}

@test "integration open: the last session ends, its terminal says the forward closed and a dev server it started is measured (I-7)" {
  local drv hp rc=0
  _int_shell_driver
  python3 "$TEST_TEMP/drive.py" exit 3002 "$TEST_TEMP/go" "$TEST_TEMP/shell.out" "$CLI" shell \
    > /dev/null 2>&1 < /dev/null 3>&- &
  drv=$!
  echo "$drv" >> "$KILLS"
  run _int_poll 60 _int_listens 3002
  assert_success
  run "$CLI" open --no-browser 3002
  assert_success
  hp="$(_int_url_port "$output")"
  run test -n "$hp"
  assert_success
  run _int_fetch "http://localhost:$hp/"
  assert_success
  : > "$TEST_TEMP/go"
  wait "$drv" || rc=$?
  assert_equal "$rc" 0
  if _int_poll 5 _int_quiet 3002; then :; fi
  run grep -c "Closed http://localhost:$hp → port 3002 with the session." "$TEST_TEMP/shell.out"
  assert_output "1"
  run _int_poll 3 _int_no_state 3002
  assert_success
  run _int_refused "$hp"
  assert_success
  if _int_listens 3002; then
    echo "# I-7: a dev server started with & in a cleat shell still listens after the shell's exit" >&3
  else
    echo "# I-7: a dev server started with & in a cleat shell is gone after the shell's exit" >&3
  fi
  # The same with the terminal of the shell hung up instead of an exit.
  rm -f "$TEST_TEMP/go"
  rc=0
  python3 "$TEST_TEMP/drive.py" hangup 3003 "$TEST_TEMP/go" "$TEST_TEMP/shell2.out" "$CLI" shell \
    > /dev/null 2>&1 < /dev/null 3>&- &
  drv=$!
  echo "$drv" >> "$KILLS"
  run _int_poll 60 _int_listens 3003
  assert_success
  : > "$TEST_TEMP/go"
  wait "$drv" || rc=$?
  assert_equal "$rc" 0
  # The hangup reaches the processes of the exec in the box as the engine
  # delivers it: a server that goes is gone within 5 s.
  _int_poll 5 _int_quiet 3003 || true
  if _int_listens 3003; then
    echo "# I-7: a dev server started with & in a cleat shell still listens after its terminal hung up" >&3
  else
    echo "# I-7: a dev server started with & in a cleat shell is gone after its terminal hung up" >&3
  fi
}
