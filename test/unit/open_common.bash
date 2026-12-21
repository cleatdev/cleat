# Shared by test/unit/open.bats and test/unit/open_relay.bats: the setup of a
# test of cleat open and the helpers that start the relay, the box's server
# and the browser. Loaded after ../setup.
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
  local f pid args bad=0
  _open_end_forwards || bad=1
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
  [ "$bad" = 0 ]
}

# True while <pid> runs a supervisor or a data plane of cleat open.
_open_ours_alive() {
  local args st
  kill -0 "$1" 2>/dev/null || return 1
  st="$(ps -o stat= -p "$1" 2>/dev/null || true)"
  case "$st" in Z*) return 1 ;; esac
  args="$(ps -ww -o args= -p "$1" 2>/dev/null || true)"
  case "$args" in *" __open-relay "* | *" --id "*) return 0 ;; esac
  return 1
}

# Every forward a test opened is closed here by its stop flag. Every
# supervisor and data plane it started must then end by itself within 15 s:
# the kill grace of a data plane and its slack. The pids are the ones the
# supervisors wrote into their logs. One left behind is killed by its pid
# and fails the test.
_open_end_forwards() {
  local run="$HOME/.config/cleat/run" f n pids pid i=0 left
  [ -d "$run" ] || return 0
  for f in "$run"/*/forwards/*.fwd; do
    [ -f "$f" ] || continue
    n="$(sed -n 's/^nonce=//p' "$f")"
    [ -z "$n" ] || printf 'closed\n' > "${f%/*}/$n.stop"
  done
  pids="$(cat "$run"/*/logs/open.log 2>/dev/null \
    | sed -n -e 's/.* start pid=\([0123456789]*\).*/\1/p' -e 's/.* relay_pid=\([0123456789]*\).*/\1/p')"
  [ -n "$pids" ] || return 0
  while [ "$i" -lt 150 ]; do
    left=0
    for pid in $pids; do
      if _open_ours_alive "$pid"; then left=1; fi
    done
    [ "$left" = 1 ] || return 0
    sleep 0.1
    i=$((i + 1))
  done
  for pid in $pids; do
    if _open_ours_alive "$pid"; then
      echo "a process of cleat open outlived the test: $pid" >&2
      kill -9 "$pid" 2>/dev/null || true
    fi
  done
  return 1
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
    *open_srv.py* | *open_exec* | *open_cli.py* | *"-I -S -c"* | sleep* | *timeout* | *perl* | "relay --id "* | *" __open-relay "*)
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

# End the lifeline of the last relay. The second of the cut is kept for
# _open_say_relay.
_open_cut() {
  OPEN_CUT_AT="$SECONDS"
  kill "$OPEN_LW" 2>/dev/null || true
}

# What a person needs to judge a relay that did not end after the cut of its
# lifeline, printed on the test's output, which bats shows for a failing test
# only. Called only where the wait for the end failed, so a passing test pays
# nothing. Every command here runs on a Mac with /bin/bash 3.2 and BSD tools
# as on Linux: ps -o with -p and -A, lsof where the host has it and /proc
# where it has that.
_open_say_relay() {
  local fifo="$TEST_TEMP/life.$OPEN_N" pid fd p n=0 found=0
  echo "== the relay did not write its end in time"
  echo "seconds since the cut of its lifeline: $(( SECONDS - ${OPEN_CUT_AT:-$SECONDS} ))"
  echo "host: $(uname -s) $(uname -r) $(uname -m), bash $BASH_VERSION"
  echo "python: $OPEN_PYTHON, $("$OPEN_PYTHON" -V 2>&1)"
  echo "bounded by: ${_BOUNDED_ARGV[*]:-nothing}"
  echo "relay pid (from its bound file): ${OPEN_RPID:-none}, started as: $OPEN_RWRAP"
  echo "lifeline writer: $OPEN_LW, $(if kill -0 "$OPEN_LW" 2>/dev/null; then echo alive; else echo gone; fi)"
  echo "== its bound file and its end file"
  cat "$TEST_TEMP/fw/$OPEN_NONCE.bound" 2>&1
  if [ -f "$TEST_TEMP/fw/$OPEN_NONCE.end" ]; then
    echo "end: $(cat "$TEST_TEMP/fw/$OPEN_NONCE.end")"
  else
    echo "no end file"
  fi
  echo "== the relay's log"
  cat "$TEST_TEMP/fw/open.log" 2>&1
  echo "== the relay's stderr"
  cat "$TEST_TEMP/relay.$OPEN_N.err" 2>&1
  echo "== the relay's stdout"
  cat "$TEST_TEMP/relay.$OPEN_N.out" 2>&1
  for pid in "$OPEN_RWRAP" "$OPEN_RPID"; do
    [ -n "$pid" ] || continue
    echo "== process $pid and its children"
    ps -ww -o pid,ppid,stat,etime,command -p "$pid" 2>&1 | cut -c1-150
    ps -A -ww -o pid=,ppid=,stat=,etime=,command= 2>/dev/null | awk -v p="$pid" '$2 == p' | cut -c1-150
  done
  echo "== who holds the lifeline $fifo"
  if command -v lsof > /dev/null 2>&1; then
    lsof "$fifo" 2>&1 || echo "lsof names nobody"
  elif [ -d /proc/self/fd ]; then
    for p in /proc/[0123456789]*; do
      for fd in "$p"/fd/*; do
        [ "$fd" -ef "$fifo" ] 2>/dev/null || continue
        found=1
        echo "pid ${p#/proc/} fd ${fd##*/} $(sed -n 's/^flags:[[:space:]]*/flags /p' "$p/fdinfo/${fd##*/}" 2>/dev/null) $(cat "$p/comm" 2>/dev/null)"
      done
    done
    [ "$found" = 1 ] || echo "nobody"
  else
    echo "no lsof and no /proc on this host"
  fi
  [ -n "$OPEN_RPID" ] || return 0
  echo "== the files the relay holds open"
  if command -v lsof > /dev/null 2>&1; then
    lsof -p "$OPEN_RPID" 2>&1 | cut -c1-150
  elif [ -d "/proc/$OPEN_RPID/fd" ]; then
    ls -l "/proc/$OPEN_RPID/fd" 2>&1
  fi
  echo "== where the relay waits"
  if [ -r "/proc/$OPEN_RPID/wchan" ]; then
    echo "wchan: $(cat "/proc/$OPEN_RPID/wchan" 2>/dev/null)"
  fi
  if command -v sample > /dev/null 2>&1; then
    _portable_timeout 20 sample "$OPEN_RPID" 1 -file "$TEST_TEMP/relay.sample" > /dev/null 2>&1 || true
    grep -E "kevent|select|poll|read|wait4" "$TEST_TEMP/relay.sample" 2>/dev/null > "$TEST_TEMP/relay.sample.hits" || true
    sed -n '1,15p' "$TEST_TEMP/relay.sample.hits"
  fi
  return 0
}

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
