#!/usr/bin/env bats
# ── cleat open: the relay ────────────────────────────────────────────────────
#
# The data plane of cleat open (_OPEN_RELAY_PY) and the in-box half
# (_OPEN_BOX_PY) run here for real, on this machine's loopback, against the
# docker stub. Its exec arm hands every `docker exec` to test/fixtures/open_exec,
# which refuses any argv but the one the data plane must send and otherwise
# pumps its stdin into the real in-box half, losing what the half never read
# as the engine does. The box's dev server is test/fixtures/open_srv.py and the
# browser is test/fixtures/open_cli.py.
#
# Rulings: A1-17 to A1-29 of the design, K1, K2, K5, K7(b), K8 and K14 of the
# lead. Requirements: R-1 to R-10, H-1 to H-4, F-2 of the job.
#
# Ports (K14): every test asks the kernel for a free base port and gives the
# relay a range from it, so shards on one runner never meet. Every process a
# test starts is listed in kill.pids and ended in teardown by its pid. Every
# wait polls a condition under a bound. Every client and relay runs under a
# time limit, so a mutant that hangs fails a test and never hangs it.
load "../setup"

setup_file() {
  # Whether this host has an IPv6 loopback. A test that needs ::1 skips where
  # it has none. The skip budget of every CI leg (0) makes that a failure
  # there, which is wanted (K14).
  if python3 -c 'import socket
s = socket.socket(socket.AF_INET6)
s.bind(("::1", 0))' 2>/dev/null; then
    export OPEN_HAS_V6=1
  else
    export OPEN_HAS_V6=0
  fi
}

setup() {
  _common_setup
  source_cli
  FX="$PROJECT_ROOT/test/fixtures"
  OPEN_PYTHON="$(command -v python3)"
  KILLS="$TEST_TEMP/kill.pids"
  : > "$KILLS"
  mkdir -p "$TEST_TEMP/pids" "$TEST_TEMP/fw"
  OPEN_CID="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  export OPEN_EXEC_PIDS="$TEST_TEMP/pids" OPEN_EXEC_ID="$OPEN_CID"
  export OPEN_EXEC_PROG="$_OPEN_BOX_PY" DOCKER_STUB_EXEC_SCRIPT="$FX/open_exec"
  export DOCKER_CALLS="$TEST_TEMP/docker_calls"
  OPEN_N=0
}

teardown() {
  local f pid args
  for f in "$KILLS" "$TEST_TEMP"/pids/*.*; do
    [ -e "$f" ] || continue
    if [ "$f" = "$KILLS" ]; then
      args="$(cat "$KILLS")"
    else
      args="${f##*.}"
    fi
    for pid in $args; do
      _open_kill_ours "$pid"
    done
  done
  _common_teardown
}

# KILL one pid this test started, if it still runs the program it was. The
# argv is read for the pid alone and matched with case, never a pattern over
# the process table.
_open_kill_ours() {
  local pid="$1" args
  case "$pid" in '' | *[!0123456789]*) return 0 ;; esac
  kill -0 "$pid" 2>/dev/null || return 0
  args="$(ps -o args= -p "$pid" 2>/dev/null || true)"
  case "$args" in
    *open_srv.py* | *open_exec* | *open_cli.py* | *"-I -S -c"* | sleep* | *timeout* | *perl*)
      kill -9 "$pid" 2>/dev/null || true
      ;;
  esac
}

_need_v6() {
  [ "$OPEN_HAS_V6" = 1 ] || skip "this host has no IPv6 loopback (::1)"
}

# Poll a command every 0.1 s for at most $1 seconds. True once it succeeds.
_open_poll() {
  local secs="$1" i=0
  shift
  while [ "$i" -lt $((secs * 10)) ]; do
    "$@" && return 0
    sleep 0.1
    i=$((i + 1))
  done
  "$@"
}

_open_gone() { ! kill -0 "$1" 2>/dev/null; }

# True when nothing answers on the host port of the last relay at $1.
_open_refused() { [ "$(python3 "$FX/open_cli.py" state "$1" "$OPEN_HP")" = refused ]; }

# A port p with p to p+$1-1 free on both loopbacks, from the kernel (K14).
_open_free() {
  local p
  p="$(python3 "$FX/open_cli.py" freeport "$1")"
  case "$p" in '' | 0 | *[!0123456789]*) echo "no free port" >&2; return 1 ;; esac
  printf '%s' "$p"
}

# The box's server: open_srv.py on $1 port $2, up once its ready file is.
_open_srv() {
  local ready="$TEST_TEMP/srv.$1.$2.ready"
  python3 "$FX/open_srv.py" "$1" "$2" "$ready" ${3:+"$3"} >/dev/null 2>&1 </dev/null &
  echo "$!" >> "$KILLS"
  _open_poll 10 test -f "$ready"
  SRV_PID="$(cat "$ready")"
}

# Start the data plane with a range of host ports: $1 first, $2 last, $3 the
# box port. The bounds come from the constants, which a test sets small. The
# lifeline is a fifo held by a sleep of the test's, so ending that sleep ends
# the lifeline. The relay runs under a time limit of its own. Sets OPEN_NONCE,
# OPEN_BOUND (the line of <id>.bound), OPEN_HP (the bound port), OPEN_RPID
# (the relay's pid) and OPEN_LW (the lifeline's writer).
_open_relay() {
  local first="$1" last="$2" box="$3" fifo
  OPEN_N=$((OPEN_N + 1))
  OPEN_NONCE="$(printf '%032x' "$OPEN_N")"
  fifo="$TEST_TEMP/life.$OPEN_N"
  mkfifo "$fifo"
  ( exec sleep 300 ) > "$fifo" &
  OPEN_LW=$!
  echo "$OPEN_LW" >> "$KILLS"
  export OPEN_EXEC_PORT="$box"
  _open_relay_argv "$OPEN_PYTHON" "$OPEN_NONCE" "$TEST_TEMP/fw" "$box" "$first" "$last" \
    "$MOCK_BIN/docker" "$OPEN_CID" "$TEST_TEMP/fw/open.log"
  _bounded_argv 300
  ( cd / && exec ${_BOUNDED_ARGV[@]+"${_BOUNDED_ARGV[@]}"} "${_OPEN_RELAY_ARGV[@]}" ) \
    < "$fifo" > "$TEST_TEMP/relay.$OPEN_N.out" 2> "$TEST_TEMP/relay.$OPEN_N.err" 3>&- &
  echo "$!" >> "$KILLS"
  OPEN_RWRAP=$!
  _open_poll 15 test -f "$TEST_TEMP/fw/$OPEN_NONCE.bound" || return 1
  OPEN_BOUND="$(cat "$TEST_TEMP/fw/$OPEN_NONCE.bound")"
  OPEN_HP=""
  OPEN_RPID=""
  case "$OPEN_BOUND" in
    "bound "*)
      set -- $OPEN_BOUND
      OPEN_HP="$2"
      OPEN_RPID="$4"
      echo "$OPEN_RPID" >> "$KILLS"
      ;;
  esac
  return 0
}

# End the lifeline of the last relay.
_open_cut() { kill "$OPEN_LW" 2>/dev/null || true; }

_open_end_is() {
  [ -f "$TEST_TEMP/fw/$OPEN_NONCE.end" ] && [ "$(cat "$TEST_TEMP/fw/$OPEN_NONCE.end")" = "$1" ]
}

_cli() { _portable_timeout 60 python3 "$FX/open_cli.py" "$@"; }

_open_echo_is() { [ "$(_cli echo 127.0.0.1 "$OPEN_HP" "$1")" = "$1" ]; }

# What is left of the stand-ins: every recorded pid that still runs.
_open_left() {
  local f n=0
  for f in "$TEST_TEMP"/pids/exec.* "$TEST_TEMP"/pids/half.*; do
    [ -e "$f" ] || continue
    kill -0 "${f##*.}" 2>/dev/null && n=$((n + 1))
  done
  printf '%s' "$n"
}
_open_none_left() { [ "$(_open_left)" = 0 ]; }

# The in-box half run here, its stdout kept in out and its stderr in err.
_open_half() {
  _portable_timeout 10 python3 -I -S -c "$_OPEN_BOX_PY" "$@" > "$TEST_TEMP/out" 2> "$TEST_TEMP/err"
}

_open_count() {
  local f n=0
  for f in "$TEST_TEMP"/pids/$1.*; do
    [ -e "$f" ] && n=$((n + 1))
  done
  printf '%s' "$n"
}

# ── the programs ─────────────────────────────────────────────────────────────

@test "open: the in-box program parses as python 3.9, compiles without a warning and holds no single quote (A1-18)" {
  local v src
  for v in _OPEN_BOX_PY; do
    src="${!v}"
    run python3 -W error -c 'import ast, sys
src = sys.stdin.read()
ast.parse(src, feature_version=(3, 9))
compile(src, "prog", "exec")' <<< "$src"
    assert_success
    case "$src" in *"'"*) run echo "a single quote in $v" ;; *) run true ;; esac
    assert_success
    assert_output ""
  done
}

@test "open: the in-box half refuses an argument that is not a canonical port with no byte written" {
  local a
  for a in 0 080 65536 "" "1 " +80 3e3 99999999 "٣٠٠٠"; do
    run _portable_timeout 10 python3 -I -S -c "$_OPEN_BOX_PY" "$a" < /dev/null
    assert_equal "$status" "$_OPEN_BOX_RC_USAGE"
    assert_output ""
  done
  run _portable_timeout 10 python3 -I -S -c "$_OPEN_BOX_PY" < /dev/null
  assert_equal "$status" "$_OPEN_BOX_RC_USAGE"
  run _portable_timeout 10 python3 -I -S -c "$_OPEN_BOX_PY" 80 81 < /dev/null
  assert_equal "$status" "$_OPEN_BOX_RC_USAGE"
}

@test "open: the in-box half says R and exits with its refused code when nothing listens (K2)" {
  local p
  p="$(_open_free 1)"
  run _open_half "$p" < /dev/null
  assert_equal "$status" "$_OPEN_BOX_RC_REFUSED"
  run cat "$TEST_TEMP/out"
  assert_output ""
  run cat "$TEST_TEMP/err"
  assert_output "R"
}

@test "open: the in-box half says C and ends 0 at the first end of its stdin while the server still streams (K2, G = 0)" {
  local p
  p="$(_open_free 1)"
  _open_srv 127.0.0.1 "$p"
  printf 'STREAM\n' > "$TEST_TEMP/in"
  run _open_half "$p" < "$TEST_TEMP/in"
  assert_equal "$status" "$_OPEN_BOX_RC_OK"
  run cat "$TEST_TEMP/err"
  assert_output "C"
}

# ── the bind ─────────────────────────────────────────────────────────────────
