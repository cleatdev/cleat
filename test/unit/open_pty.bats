#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# CLEAT OPEN AND THE LAST SESSION, IN A REAL TERMINAL
#
# A forward of cleat open lives while a session runs in its box (D1, L-3).
# Here the session is a real `cleat shell` in a pty, driven by
# test/pty/ptydrive.py. Its `docker exec -it` is held by a stand-in that
# plays the shell: it waits for the forward, says SHELL READY and ends at the
# line exit. Beside it the real bin/cleat runs `cleat open --no-browser` as a
# program. When the shell ends, its terminal says the forward closed with it
# and the forward's state and its processes must be gone within 3 s. The
# second test runs cleat open in a terminal of its own that then hangs up.
# Run it with PTYDRIVE_BLIND=1 as well (a Mac's driver cannot see whether a
# program runs or sleeps).
#
# Every process the test starts is ended in teardown by its recorded pid.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"

setup() {
  _common_setup
  _pty_setup
  FX="$PROJECT_ROOT/test/fixtures"
  KILLS="$TEST_TEMP/kill.pids"
  : > "$KILLS"
  mkdir -p "$TEST_TEMP/pids"
  OPEN_CID="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  OPEN_T0="2026-12-08T10:00:00.123456789Z"
  # The shell of a walk is a launch at a terminal: the first showing of the
  # release news would hold it for a key that no walk here types.
  pty_news_seen
  source_cli
}

teardown() {
  local pid args f
  for f in "$KILLS" "$TEST_TEMP"/pids/*.*; do
    [ -e "$f" ] || continue
    if [ "$f" = "$KILLS" ]; then args="$(cat "$KILLS")"; else args="${f##*.}"; fi
    for pid in $args; do
      case "$pid" in '' | *[!0123456789]*) continue ;; esac
      kill -0 "$pid" 2>/dev/null || continue
      case "$(ps -ww -o args= -p "$pid" 2>/dev/null || true)" in
        *open_srv.py* | *open_exec* | *" __open-relay "* | *" --id "* | *ptydrive* | sleep*)
          kill -9 "$pid" 2>/dev/null || true ;;
      esac
    done
  done
  _common_teardown
}

# The stand-in for every docker exec of the walk. The shell's exec -it plays a
# shell, the execs of cleat open go to open_exec, the rest answer nothing.
_open_pty_execs() {
  cat > "$TEST_TEMP/execs" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    : > "$TEST_TEMP/shell.up"
    i=0
    while [ ! -e "$TEST_TEMP/go" ] && [ "\$i" -lt 300 ]; do sleep 0.1; i=\$((i + 1)); done
    echo "SHELL READY"
    while IFS= read -r line; do
      case "\$line" in exit*) exit 0 ;; esac
    done
    exit 0 ;;
  "exec -i -u coder "* | "exec -u coder "*)
    exec "$FX/open_exec" "\$@" ;;
esac
exit 0
EOF
  chmod +x "$TEST_TEMP/execs"
}

_open_pty_gone() {
  [ ! -e "$RUNB/forwards/$BP.fwd" ] || return 1
  kill -0 "$SUP" 2>/dev/null && return 1
  kill -0 "$RPID" 2>/dev/null && return 1
  return 0
}

# The box, the server and the shell of the walk, the shell in the background
# until it says SHELL READY. Sets BP, RUNB and WALK.
_open_pty_shell() {
  local cname i
  cname="$(_pty_cname "$PROJECT")"
  RUNB="$HOME/.config/cleat/run/$cname"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  mock_docker_inspect_field "$cname" '{{range .Config.Env}}{{println .}}{{end}}' ""
  mock_docker_inspect_field "$cname" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|"
  mock_docker_inspect_field "$OPEN_CID" '{{.State.Running}}|{{.State.StartedAt}}' "true|$OPEN_T0"
  BP="$(python3 "$FX/open_cli.py" freeport 3)"
  python3 "$FX/open_srv.py" 127.0.0.1 "$BP" "$TEST_TEMP/srv.ready" > /dev/null 2>&1 < /dev/null 3>&- &
  echo "$!" >> "$KILLS"
  i=0
  while [ ! -s "$TEST_TEMP/srv.ready" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
  _open_pty_execs
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/execs"
  export OPEN_EXEC_PIDS="$TEST_TEMP/pids" OPEN_EXEC_ID="$OPEN_CID"
  export OPEN_EXEC_PROG="$_OPEN_BOX_PY" OPEN_EXEC_PORT="$BP"
  # cleat shell ends with `stty sane` (_restore_terminal), which is not the
  # mode a pty starts in, so the walk's rule of a terminal left as it was
  # found would fail on a part of cleat shell this test is not about. bash
  # runs it here, keeping the modes it found and putting them back after.
  PTY_CLI=bash
  pty_walk 24x80 -c 'm="$(stty -g)"; "$0" shell; rc=$?; stty "$m"; exit "$rc"' "$CLI" \
    -- 'wait:SHELL READY' 'key:exit<ENTER>' exit > "$TEST_TEMP/walk.out" 2>&1 3>&- &
  WALK=$!
  echo "$WALK" >> "$KILLS"
  i=0
  while [ ! -e "$TEST_TEMP/shell.up" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
  test -e "$TEST_TEMP/shell.up"
}

# The forward is up: its state, its pids in SUP and RPID, a body through it.
_open_pty_up() {
  run test -f "$RUNB/forwards/$BP.fwd"
  assert_success
  SUP="$(sed -n 's/^pid=//p' "$RUNB/forwards/$BP.fwd")"
  RPID="$(sed -n 's/^relay_pid=//p' "$RUNB/forwards/$BP.fwd")"
  echo "$SUP $RPID" >> "$KILLS"
  run python3 "$FX/open_cli.py" echo 127.0.0.1 $((BP + 1)) through-the-pty
  assert_output "through-the-pty"
}

# The shell ends. Its terminal shows the line of the forward that closed with
# it. Within 3 s no state and no process of the forward is left.
_open_pty_shell_ends() {
  local rc=0 i
  : > "$TEST_TEMP/go"
  wait "$WALK" || rc=$?
  if [ "$rc" != 0 ]; then cat "$TEST_TEMP/walk.out" >&2; fi
  assert_equal "$rc" 0
  i=0
  while ! _open_pty_gone && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  run _open_pty_gone
  assert_success
  run python3 "$FX/open_cli.py" state 127.0.0.1 $((BP + 1))
  assert_output "refused"
  run pty_frame end
  assert_output --partial "▸ Closed http://localhost:$((BP + 1)) → port $BP with the session."
  run grep -c "end session-closed" "$RUNB/logs/open.log"
  assert_output "1"
}

@test "open pty: the last session of the box ends, its terminal says the forward closed and within 3 s no state and no process is left (L-3, D1, A1-42)" {
  _open_pty_shell
  run test -e "$TEST_TEMP/shell.up"
  assert_success
  cd "$PROJECT"
  run env PATH="$MOCK_BIN:$PATH" "$CLI" open --no-browser "$BP"
  assert_success
  assert_line --index 1 "http://localhost:$((BP + 1))"
  _open_pty_up
  _open_pty_shell_ends
}

@test "open pty: the terminal that typed cleat open hangs up, the forward lives on and ends with the last session (L-3, A1-42, K17)" {
  local rc=0
  _open_pty_shell
  run test -e "$TEST_TEMP/shell.up"
  assert_success
  # cleat open in a terminal of its own, whose shell then waits for a line.
  # That terminal hangs up: its shell gets SIGHUP and ends, the forward
  # must not. The walk returns once that shell has ended.
  (
    PTY_JSON="$TEST_TEMP/open.json"
    PTY_TAPE="$TEST_TEMP/open.tape"
    pty_walk 24x80 -c '"$0" open --no-browser "$1"; echo OPEN RETURNED; read -r x' "$CLI" "$BP" \
      -- 'wait:OPEN RETURNED' hangup exit
  ) > "$TEST_TEMP/open-walk.out" 2>&1 3>&- || rc=$?
  run python3 "$PTYDRIVE" get "$TEST_TEMP/open.json" frame end
  assert_output --partial "http://localhost:$((BP + 1))"
  _open_pty_up
  # After the hangup and the end of that shell the forward still carries
  # bytes.
  run python3 "$FX/open_cli.py" echo 127.0.0.1 $((BP + 1)) after-the-hangup
  assert_output "after-the-hangup"
  _open_pty_shell_ends
}
