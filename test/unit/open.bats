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
    *open_srv.py* | *open_exec* | *open_cli.py* | *"-I -S -c"* | sleep* | *timeout* | *perl* | "relay --id "*)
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

# Gone, or a zombie nobody reaped yet: a process that no longer runs.
_open_dead_or_zombie() {
  local st
  kill -0 "$1" 2>/dev/null || return 0
  st="$(ps -o stat= -p "$1" 2>/dev/null || true)"
  case "$st" in Z*) return 0 ;; esac
  return 1
}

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

@test "open: both programs parse as python 3.9, compile without a warning and hold no single quote (A1-18)" {
  local v src
  for v in _OPEN_BOX_PY _OPEN_RELAY_PY; do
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

@test "open: _open_candidates gives the range of A1-21" {
  run _open_candidates 3000
  assert_output "3000 3099"
  run _open_candidates 80
  assert_output "8080 8179"
  run _open_candidates 1023
  assert_output "8080 8179"
  run _open_candidates 1024
  assert_output "1024 1123"
  run _open_candidates 65500
  assert_output "65500 65535"
  run _open_candidates 3000 4000
  assert_output "4000 4000"
}

# ── the in-box half by itself ───────────────────────────────────────────────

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

@test "open: the relay listens on 127.0.0.1 and ::1 of one port and nothing else (A1-20, 4.1.2)" {
  _need_v6
  local p
  p="$(_open_free 3)"
  _open_relay "$p" $((p + 2)) 1
  assert_equal "${OPEN_BOUND%% *}" "bound"
  run python3 "$FX/open_cli.py" listening "$OPEN_RPID"
  assert_success
  assert_output "$(printf '%s\n%s' "127.0.0.1 $OPEN_HP" "::1 $OPEN_HP")"
  run cat "$TEST_TEMP/fw/$OPEN_NONCE.bound"
  assert_output "bound $OPEN_HP 4,6 $OPEN_RPID"
}

# ── connections ──────────────────────────────────────────────────────────────

@test "open: a second and a tenth connection and six at once each get their own body, one exec each (R-2, A1-23)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli seq 127.0.0.1 "$OPEN_HP" 10
  assert_output "ok 10"
  run _cli para 127.0.0.1 "$OPEN_HP" 6
  assert_output "ok 6"
  run _cli echo 127.0.0.1 "$OPEN_HP" last
  assert_output "last"
  run _open_count exec
  assert_output "17"
  run _open_count refused
  assert_output "0"
}

@test "open: a websocket echoes through the relay over ::1 (R-1)" {
  _need_v6
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli ws ::1 "$OPEN_HP"
  assert_output "ok"
}

@test "open: an 8 KiB POST in one write reaches a server on ::1 only whole (R-4)" {
  _need_v6
  local p b
  b="$(_open_free 1)"
  _open_srv ::1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli post 127.0.0.1 "$OPEN_HP" 8192
  assert_output "match"
  run _cli post ::1 "$OPEN_HP" 8192
  assert_output "match"
}

@test "open: an 8 KiB POST in one write reaches a server on 127.0.0.1 only whole (R-4)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli post 127.0.0.1 "$OPEN_HP" 8192
  assert_output "match"
}

@test "open: a box port nothing listens on resets the client fast and the same relay serves the next connection once it listens (R-5, K1)" {
  local p b
  b="$(_open_free 1)"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli reset 127.0.0.1 "$OPEN_HP"
  assert_output --regexp '^reset [0-9]+$'
  run test "${output#reset }" -lt 3000
  assert_success
  _open_srv 127.0.0.1 "$b"
  run _cli echo 127.0.0.1 "$OPEN_HP" alive
  assert_output "alive"
  run test -e "$TEST_TEMP/fw/$OPEN_NONCE.end"
  assert_failure
}

@test "open: a connection held idle past every timer still carries bytes (R-3, A1-27)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_KILL_GRACE_SECS=1
  _open_relay "$p" $((p + 4)) "$b"
  run _cli idle 127.0.0.1 "$OPEN_HP" 3
  assert_output "before after"
}

@test "open: past the cap a connection is reset at once and a freed slot serves again (R-6, A1-26)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_MAX_CONNS=3
  _open_relay "$p" $((p + 4)) "$b"
  run _cli cap 127.0.0.1 "$OPEN_HP" 3
  assert_success
  assert_line --index 0 "held 3"
  assert_line --index 1 "over reset fast"
  assert_line --index 2 "served again"
}

@test "open: past the token bucket a connection is reset at accept and served again a second later (K7 b)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_BUCKET_BURST=3
  _OPEN_BUCKET_RATE=1
  _open_relay "$p" $((p + 4)) "$b"
  run _cli bucket 127.0.0.1 "$OPEN_HP" 3
  assert_success
  assert_line --index 0 "first w0 w1 w2"
  assert_line --index 1 --regexp '^over (ERR ECONNRESET|eof)$'
  assert_line --index 2 "served again"
}

@test "open: 200 connections leave no stand-in and no in-box half behind (R-7)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_KILL_GRACE_SECS=30
  _open_relay "$p" $((p + 4)) "$b"
  run _cli churn 127.0.0.1 "$OPEN_HP" 200 8
  assert_output "ok 200"
  run _open_count exec
  assert_output "200"
  run _open_count half
  assert_output "200"
  run _open_poll 10 _open_none_left
  assert_success
}

@test "open: a client that leaves a stream ends its in-box half long before the kill grace (A1-24)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_KILL_GRACE_SECS=60
  _open_relay "$p" $((p + 4)) "$b"
  python3 "$FX/open_cli.py" hold 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/up" > /dev/null 2>&1 &
  local cli=$!
  echo "$cli" >> "$KILLS"
  run _open_poll 10 test -f "$TEST_TEMP/up"
  assert_success
  kill -9 "$cli"
  run _open_poll 5 _open_none_left
  assert_success
}

@test "open: a docker client that runs on after its stdin closed is killed after the kill grace (A1-27)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  export OPEN_EXEC_MODE=noread-first
  _OPEN_KILL_GRACE_SECS=1
  _open_relay "$p" $((p + 4)) "$b"
  run _cli state 127.0.0.1 "$OPEN_HP"
  run _open_poll 10 test -d "$TEST_TEMP/pids/first.d"
  assert_success
  run _open_poll 5 _open_none_left
  assert_success
  run _cli echo 127.0.0.1 "$OPEN_HP" next
  assert_output "next"
}

# ── the host port ────────────────────────────────────────────────────────────

@test "open: a port held on 127.0.0.1 is passed over, by a listener and by a bare bind (H-1)" {
  local p
  p="$(_open_free 4)"
  _open_srv 127.0.0.1 "$p"
  _open_srv 127.0.0.1 $((p + 1)) bind-only
  _open_relay "$p" $((p + 3)) 1
  assert_equal "$OPEN_HP" $((p + 2))
}

@test "open: a port held on ::1 only is passed over, by a listener and by a bare bind (H-1)" {
  _need_v6
  local p
  p="$(_open_free 4)"
  _open_srv ::1 "$p"
  _open_srv ::1 $((p + 1)) bind-only
  _open_relay "$p" $((p + 3)) 1
  assert_equal "$OPEN_HP" $((p + 2))
}

@test "open: an explicit host port that is held answers busy and binds nothing (H-2, C-2)" {
  local p
  p="$(_open_free 2)"
  _open_srv 127.0.0.1 "$p"
  _open_relay "$p" "$p" 1
  assert_equal "$OPEN_BOUND" "busy $p"
  run _open_poll 10 _open_end_is busy
  assert_success
  run _open_poll 10 _open_gone "$OPEN_RWRAP"
  assert_success
  run _cli state 127.0.0.1 $((p + 1))
  assert_output "refused"
}

@test "open: a range held whole answers nofree (H-2)" {
  local p
  p="$(_open_free 2)"
  _open_srv 127.0.0.1 "$p"
  _open_srv 127.0.0.1 $((p + 1))
  _open_relay "$p" $((p + 1)) 1
  assert_equal "$OPEN_BOUND" "nofree $p $((p + 1))"
  run _open_poll 10 _open_end_is nofree
  assert_success
}

@test "open: two relays started together for one range get two ports (H-3, H-4)" {
  local p one
  p="$(_open_free 6)"
  OPEN_N=10
  _open_relay "$p" $((p + 5)) 1 &
  local bg=$!
  OPEN_N=20
  _open_relay "$p" $((p + 5)) 1
  wait "$bg"
  run _open_poll 15 test -f "$TEST_TEMP/fw/$(printf '%032x' 11).bound"
  assert_success
  one="$(cat "$TEST_TEMP/fw/$(printf '%032x' 11).bound")"
  echo "${one##* }" >> "$KILLS"
  assert_equal "${one%% *}" "bound"
  assert_equal "${OPEN_BOUND%% *}" "bound"
  set -- $one
  run test "$2" != "$OPEN_HP"
  assert_success
}

# ── the lifeline ─────────────────────────────────────────────────────────────

@test "open: the end of the lifeline ends an idle relay with both listeners closed and its end written (A1-19)" {
  local p
  p="$(_open_free 3)"
  _OPEN_KILL_GRACE_SECS=1
  _open_relay "$p" $((p + 2)) 1
  _open_cut
  run _open_poll 4 _open_gone "$OPEN_RPID"
  assert_success
  run cat "$TEST_TEMP/fw/$OPEN_NONCE.end"
  assert_output "lifeline"
  run _cli state 127.0.0.1 "$OPEN_HP"
  assert_output "refused"
}

@test "open: the end of the lifeline ends a relay while a connection streams (A1-19)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 3)"
  _OPEN_KILL_GRACE_SECS=1
  _open_relay "$p" $((p + 2)) "$b"
  python3 "$FX/open_cli.py" hold 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/up" > "$TEST_TEMP/hold.out" 2>&1 &
  local cli=$!
  echo "$cli" >> "$KILLS"
  run _open_poll 10 test -f "$TEST_TEMP/up"
  assert_success
  _open_cut
  run _open_poll 4 _open_gone "$OPEN_RPID"
  assert_success
  run _open_end_is lifeline
  assert_success
  run _open_poll 5 _open_gone "$cli"
  assert_success
  run cat "$TEST_TEMP/hold.out"
  assert_output --regexp '^ended (eof|reset)$'
  run _open_poll 5 _open_none_left
  assert_success
}

@test "open: the end of the lifeline closes the stdin of every exec, so each in-box half ends by itself (A1-19)" {
  local p b i cli
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 3)"
  # A grace far longer than the wait below: a relay that only kills its
  # docker clients at the end of the grace fails here.
  _OPEN_KILL_GRACE_SECS=30
  _open_relay "$p" $((p + 2)) "$b"
  for i in 1 2 3; do
    python3 "$FX/open_cli.py" hold 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/up.$i" > /dev/null 2>&1 &
    cli=$!
    echo "$cli" >> "$KILLS"
  done
  for i in 1 2 3; do
    run _open_poll 10 test -f "$TEST_TEMP/up.$i"
    assert_success
  done
  run _open_count exec
  assert_output "3"
  _open_cut
  run _open_poll 3 _open_gone "$OPEN_RPID"
  assert_success
  run _open_count eof
  assert_output "3"
  run _open_end_is lifeline
  assert_success
  run grep "counts" "$TEST_TEMP/fw/open.log"
  assert_output --partial "killed=0"
}

@test "open: an in-box half that stops reading stalls only its own connection and the lifeline still ends the relay (K5)" {
  _need_v6
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 3)"
  export OPEN_EXEC_MODE=noread-first
  _OPEN_KILL_GRACE_SECS=3
  _open_relay "$p" $((p + 2)) "$b"
  python3 "$FX/open_cli.py" bigpost 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/sending" > /dev/null 2>&1 &
  echo "$!" >> "$KILLS"
  run _open_poll 10 test -d "$TEST_TEMP/pids/first.d"
  assert_success
  run _open_poll 10 test -f "$TEST_TEMP/sending"
  assert_success
  sleep 1
  run _cli echo 127.0.0.1 "$OPEN_HP" meanwhile
  assert_output "meanwhile"
  run _cli echo ::1 "$OPEN_HP" meanwhile6
  assert_output "meanwhile6"
  _open_cut
  # The listeners close at once, well inside the grace of 3 s, while the
  # relay still waits on the docker client that does not read.
  run _open_poll 1 _open_refused 127.0.0.1
  assert_success
  run _open_refused ::1
  assert_success
  run kill -0 "$OPEN_RPID"
  assert_success
  run _open_poll 6 _open_gone "$OPEN_RPID"
  assert_success
  run _open_end_is lifeline
  assert_success
  run _open_poll 5 _open_none_left
  assert_success
}

@test "open: the data plane holds at most 64 KiB per direction, whatever size its reads come in (A1-19)" {
  run python3 -W error "$FX/open_bufcheck.py" "$TEST_TEMP" <<< "$_OPEN_RELAY_PY"
  assert_success
  assert_output "up 65536 down 65536"
}

# A stand-in for a data plane: a process whose argv carries --id <nonce>,
# in its pid once it runs as that (the fork before the exec shows the argv
# of the test). Sets FAKE.
_open_fake_relay() {
  local i=0
  ( exec -a "relay --id $1 x" sleep 300 ) 3>&- &
  FAKE=$!
  echo "$FAKE" >> "$KILLS"
  while [ "$i" -lt 50 ]; do
    _open_argv_of "$FAKE"
    case "$_OPEN_ARGV" in "relay --id $1 "*) return 0 ;; esac
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

@test "open: the end of a forward gives its data plane the kill grace plus the slack before a KILL (K5, B2 d)" {
  local nonce start took
  nonce="$(printf '%032x' 77)"
  _OPEN_KILL_GRACE_SECS=1
  _open_fake_relay "$nonce"
  start=$SECONDS
  run _open_reap_relay "$FAKE" "$nonce"
  assert_success
  took=$((SECONDS - start))
  # The grace of 1 s and the slack of 3 s, read in whole seconds.
  run test "$took" -ge 3
  assert_success
  # Gone, or a zombie its parent, this test, has not reaped yet.
  run _open_poll 2 _open_dead_or_zombie "$FAKE"
  assert_success
}

@test "open: the end of a forward never kills a pid that no longer runs its data plane (L-3)" {
  local nonce
  nonce="$(printf '%032x' 78)"
  _OPEN_KILL_GRACE_SECS=1
  _OPEN_KILL_SLACK_SECS=0
  _open_fake_relay "$(printf '%032x' 79)"
  run _open_reap_relay "$FAKE" "$nonce"
  assert_success
  run _open_dead_or_zombie "$FAKE"
  assert_failure
}

# ── hygiene ──────────────────────────────────────────────────────────────────

@test "open: the relay does not keep a descriptor it inherited (A1-28)" {
  local p fifo reader
  p="$(_open_free 3)"
  local life="$TEST_TEMP/life.fd3"
  mkfifo "$life"
  ( exec sleep 300 ) > "$life" &
  OPEN_LW=$!
  echo "$OPEN_LW" >> "$KILLS"
  fifo="$TEST_TEMP/fd3"
  mkfifo "$fifo"
  cat "$fifo" > /dev/null &
  reader=$!
  echo "$reader" >> "$KILLS"
  exec 4> "$fifo"
  OPEN_NONCE="$(printf '%032x' 99)"
  _open_relay_argv "$OPEN_PYTHON" "$OPEN_NONCE" "$TEST_TEMP/fw" 1 "$p" $((p + 2)) \
    "$MOCK_BIN/docker" "$OPEN_CID" "$TEST_TEMP/fw/open.log"
  # No time limit here: a wrapper would hold descriptor 3 itself. The
  # lifeline's writer and the teardown bound it.
  ( cd / && exec "${_OPEN_RELAY_ARGV[@]}" ) < "$life" > /dev/null 2>&1 3>&4 4>&- &
  echo "$!" >> "$KILLS"
  exec 4>&-
  run _open_poll 15 test -f "$TEST_TEMP/fw/$OPEN_NONCE.bound"
  assert_success
  read -r _ _ _ OPEN_RPID < "$TEST_TEMP/fw/$OPEN_NONCE.bound"
  echo "$OPEN_RPID" >> "$KILLS"
  run kill -0 "$OPEN_RPID"
  assert_success
  # The relay runs on, so the reader sees the end of the fifo only if the
  # relay closed the descriptor 3 it was given.
  run _open_poll 5 _open_gone "$reader"
  assert_success
}

@test "open: no byte of traffic reaches a file the relay wrote and 300 refusals write no line each (F-2, K8)" {
  local p b f marker="cookie-marker-$RANDOM-$RANDOM"
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 3)"
  _OPEN_MAX_CONNS=1
  _open_relay "$p" $((p + 2)) "$b"
  python3 "$FX/open_cli.py" hold 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/up" > /dev/null 2>&1 &
  local cli=$!
  echo "$cli" >> "$KILLS"
  run _open_poll 10 test -f "$TEST_TEMP/up"
  assert_success
  run _cli refuse 127.0.0.1 "$OPEN_HP" 300
  assert_output "refused 300"
  kill -9 "$cli"
  # The slot frees once the held stream's docker client is reaped.
  run _open_poll 10 _open_echo_is "$marker"
  assert_success
  _open_cut
  run _open_poll 10 _open_gone "$OPEN_RPID"
  assert_success
  for f in "$TEST_TEMP"/fw/* "$TEST_TEMP/relay.$OPEN_N.out" "$TEST_TEMP/relay.$OPEN_N.err"; do
    run grep -c "$marker" "$f"
    assert_output "0"
  done
  # A start line, the counters and an end line. At most one more line
  # of counters should the run have taken a minute.
  run test "$(grep -c "" "$TEST_TEMP/fw/open.log")" -le 4
  assert_success
  run grep "counts" "$TEST_TEMP/fw/open.log"
  assert_output --partial "refused_cap=300"
}

# ── the arguments ────────────────────────────────────────────────────────────

# Run the data plane with one argument replaced: $1 its index in the argv of
# _open_relay_argv (after python -I -S -c and the program), $2 the value.
_open_bad_arg() {
  local idx="$1" val="$2" p="$3" i
  _open_relay_argv "$OPEN_PYTHON" "$(printf '%032x' 7)" "$TEST_TEMP/fw" 1 "$p" "$p" \
    "$MOCK_BIN/docker" "$OPEN_CID" "$TEST_TEMP/fw/open.log"
  i=$((idx + 5))
  _OPEN_RELAY_ARGV[$i]="$val"
  ( cd / && _portable_timeout 20 "${_OPEN_RELAY_ARGV[@]}" < /dev/null > /dev/null 2>&1 )
}

@test "open: each malformed argument of the relay is refused before anything is bound (A1-18)" {
  local p row idx val
  p="$(_open_free 1)"
  while IFS='|' read -r idx val; do
    rm -f "$TEST_TEMP/fw/"*
    run _open_bad_arg "$idx" "$val" "$p"
    assert_equal "$status" 64
    run test -e "$TEST_TEMP/fw/$(printf '%032x' 7).bound"
    assert_failure
    run _cli state 127.0.0.1 "$p"
    assert_output "refused"
  done <<'ROWS'
3|03000
3|0
3|65536
3|3000x
4|01024
4|1023
4|65536
5|99999
6|docker
6|/nonexistent/docker
7|0123456789abcdef
7|0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF
8|0
8|257
9|0
10|0
11|0
12|open.log
13|
ROWS
}

@test "open: a malformed id or directory writes nothing at all" {
  local p
  p="$(_open_free 1)"
  run _open_bad_arg 1 "not-hex" "$p"
  assert_equal "$status" 64
  run _open_bad_arg 2 "relative/dir" "$p"
  assert_equal "$status" 64
  run ls -A "$TEST_TEMP/fw"
  assert_output ""
}

# ── the start function and the host python ──────────────────────────────────

@test "open: _open_relay_run starts the relay isolated from the directory it is called in, with the lifeline on its stdin (A1-18)" {
  local p life proj
  p="$(_open_free 3)"
  proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  printf "open('%s/planted.ran', 'w').close()\n" "$TEST_TEMP" > "$proj/socket.py"
  printf "open('%s/planted.ran', 'w').close()\n" "$TEST_TEMP" > "$proj/selectors.py"
  life="$TEST_TEMP/life.run"
  mkfifo "$life"
  ( exec sleep 300 ) > "$life" &
  OPEN_LW=$!
  echo "$OPEN_LW" >> "$KILLS"
  OPEN_NONCE="$(printf '%032x' 55)"
  cd "$proj"
  PYTHONEXECUTABLE="$proj/python3" __PYVENV_LAUNCHER__="$proj/python3" \
    _open_relay_run "$OPEN_PYTHON" "$OPEN_NONCE" "$TEST_TEMP/fw" 1 "$p" $((p + 2)) \
    "$MOCK_BIN/docker" "$OPEN_CID" "$TEST_TEMP/fw/open.log" < "$life" > /dev/null 2>&1 3>&- &
  echo "$!" >> "$KILLS"
  run _open_poll 15 test -f "$TEST_TEMP/fw/$OPEN_NONCE.bound"
  assert_success
  read -r _ OPEN_HP _ OPEN_RPID < "$TEST_TEMP/fw/$OPEN_NONCE.bound"
  echo "$OPEN_RPID" >> "$KILLS"
  run pwd
  assert_output "$proj"
  _open_cut
  run _open_poll 10 _open_end_is lifeline
  assert_success
  run test -e "$TEST_TEMP/planted.ran"
  assert_failure
}

# A PATH of the test's own: python3, uname and xcode-select stand-ins. The
# python3 stand-in leaves a mark if anything runs it.
_open_mac_farm() {
  local farm="$TEST_TEMP/farm"
  mkdir -p "$farm"
  printf '#!/bin/sh\n: > "%s/stub.ran"\nexit 0\n' "$TEST_TEMP" > "$farm/python3"
  printf '#!/bin/sh\necho %s\n' "$1" > "$farm/uname"
  chmod +x "$farm/python3" "$farm/uname"
  PATH="$farm:/usr/bin:/bin"
  OSTYPE=other
  _OPEN_MAC_STUB_PYTHON="$farm/python3"
}

@test "open: _open_host_python never runs the stub python3 of a Mac without the Command Line Tools (A1-17, R-9)" {
  _open_mac_farm Darwin
  printf '#!/bin/sh\nexit 2\n' > "$TEST_TEMP/farm/xcode-select"
  chmod +x "$TEST_TEMP/farm/xcode-select"
  run _open_host_python
  assert_failure
  assert_output ""
  # A developer directory without a python3 in it is no better.
  mkdir -p "$TEST_TEMP/dev/usr/bin"
  printf '#!/bin/sh\necho %s\n' "$TEST_TEMP/dev" > "$TEST_TEMP/farm/xcode-select"
  run _open_host_python
  assert_failure
  assert_output ""
  run test -e "$TEST_TEMP/stub.ran"
  assert_failure
}

@test "open: _open_host_python knows the stub python3 of a Mac by what it is, not by its spelling (A1-17, R-9)" {
  _open_mac_farm Darwin
  printf '#!/bin/sh\nexit 2\n' > "$TEST_TEMP/farm/xcode-select"
  chmod +x "$TEST_TEMP/farm/xcode-select"
  # The same directory spelled another way.
  PATH="$TEST_TEMP/farm/.:/usr/bin:/bin"
  run _open_host_python
  assert_failure
  assert_output ""
  # A link in another directory to the stub.
  mkdir -p "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/farm/python3" "$TEST_TEMP/elsewhere/python3"
  PATH="$TEST_TEMP/elsewhere:$TEST_TEMP/farm:/usr/bin:/bin"
  run _open_host_python
  assert_failure
  assert_output ""
  run test -e "$TEST_TEMP/stub.ran"
  assert_failure
}

@test "open: _open_host_python takes the python3 of a Mac with the Command Line Tools and of any other host" {
  _open_mac_farm Darwin
  mkdir -p "$TEST_TEMP/dev/usr/bin"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/dev/usr/bin/python3"
  chmod +x "$TEST_TEMP/dev/usr/bin/python3"
  printf '#!/bin/sh\necho %s\n' "$TEST_TEMP/dev" > "$TEST_TEMP/farm/xcode-select"
  chmod +x "$TEST_TEMP/farm/xcode-select"
  run _open_host_python
  assert_success
  assert_output "$TEST_TEMP/farm/python3"
  _open_mac_farm Linux
  rm -f "$TEST_TEMP/farm/xcode-select"
  run _open_host_python
  assert_success
  assert_output "$TEST_TEMP/farm/python3"
  run test -e "$TEST_TEMP/stub.ran"
  assert_failure
}
