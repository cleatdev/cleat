#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# CLEAT OPEN AND THE LAST SESSION, IN A REAL TERMINAL
#
# A forward of cleat open lives while a session runs in its box (D1, L-3).
# Here the session is a real `cleat shell` in a pty, driven by
# test/pty/ptydrive.py. Its `docker exec -it` is held by a stand-in that
# plays the shell: it waits for the forward, says SHELL READY and ends at the
# line exit. Beside it the real bin/cleat runs `cleat open --no-browser` as a
# program. When the shell ends, the forward's state and its processes must
# be gone within 3 s. Run it with PTYDRIVE_BLIND=1 as well (a Mac's driver
# cannot see whether a program runs or sleeps).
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

@test "open pty: the last session of the box ends and within 3 s no state and no process of its forward is left (L-3, D1)" {
  local cname walk i rc=0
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
  walk=$!
  echo "$walk" >> "$KILLS"
  i=0
  while [ ! -e "$TEST_TEMP/shell.up" ] && [ "$i" -lt 200 ]; do sleep 0.1; i=$((i + 1)); done
  run test -e "$TEST_TEMP/shell.up"
  assert_success
  cd "$PROJECT"
  run env PATH="$MOCK_BIN:$PATH" "$CLI" open --no-browser "$BP"
  assert_success
  assert_line --index 1 "http://localhost:$((BP + 1))"
  run test -f "$RUNB/forwards/$BP.fwd"
  assert_success
  SUP="$(sed -n 's/^pid=//p' "$RUNB/forwards/$BP.fwd")"
  RPID="$(sed -n 's/^relay_pid=//p' "$RUNB/forwards/$BP.fwd")"
  echo "$SUP $RPID" >> "$KILLS"
  run python3 "$FX/open_cli.py" echo 127.0.0.1 $((BP + 1)) through-the-pty
  assert_output "through-the-pty"
  : > "$TEST_TEMP/go"
  wait "$walk" || rc=$?
  if [ "$rc" != 0 ]; then cat "$TEST_TEMP/walk.out" >&2; fi
  assert_equal "$rc" 0
  # The shell has ended: from here the forward has 3 s.
  i=0
  while ! _open_pty_gone && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  run _open_pty_gone
  assert_success
  run python3 "$FX/open_cli.py" state 127.0.0.1 $((BP + 1))
  assert_output "refused"
  run grep -c "end session-ended" "$RUNB/logs/open.log"
  assert_output "1"
}
