#!/usr/bin/env bats
# ── cleat open: the timers of the relay ──────────────────────────────────────
#
# The two bounds of round 4 of cleat open, run like the rest of the relay in
# test/unit/open.bats (whose setup and helpers are test/unit/open_common.bash):
# the data plane and the in-box half for real on this machine's loopback, the
# docker stub's exec arm handing every docker exec to test/fixtures/open_exec.
#
# - The handshake bound (A1-52, L-4): a connection whose exec gives no sign
#   within _OPEN_HANDSHAKE_SECS is reset and its docker client killed. It is
#   the one timer of a connection that never answered. One that answered is
#   never ended by a timer (R-3).
# - The half-close of the in-box half (A1-53, R-1).
load "../setup"
load "open_common"

# ── the handshake bound (U3 of round 4) ─────────────────────────────────────

@test "open: a connection whose exec never answers is reset within the handshake bound and the next is served (A1-52)" {
  local p b res ms
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  # The first exec never writes, never reads and never ends: an engine that
  # froze under the connection. The kill grace is far, so only the bound can
  # end it.
  export OPEN_EXEC_MODE=noread-first
  _OPEN_HANDSHAKE_SECS=2
  _OPEN_KILL_GRACE_SECS=60
  _open_relay "$p" $((p + 4)) "$b"
  res="$(_cli firstbyte 127.0.0.1 "$OPEN_HP" 8)"
  run test -d "$TEST_TEMP/pids/first.d"
  assert_success
  ms="${res#* }"
  assert_equal "${res%% *}" reset
  run test "$ms" -ge 1500
  assert_success
  run test "$ms" -le 5000
  assert_success
  # Its docker client was killed with it. The relay serves the next one.
  run _open_poll 5 _open_none_left
  assert_success
  run _cli echo 127.0.0.1 "$OPEN_HP" next
  assert_output "next"
  # The log counts it under a word of its own.
  _open_cut
  run _open_poll 10 _open_end_is lifeline
  if [ "$status" != 0 ]; then _open_say_relay; fi
  assert_success
  run grep -c "counts .* stalled=1\$" "$TEST_TEMP/fw/open.log"
  assert_output "1"
}

@test "open: an exec whose first sign comes after half the handshake bound is served (A1-52)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  export OPEN_EXEC_DELAY=2
  _OPEN_HANDSHAKE_SECS=4
  _open_relay "$p" $((p + 4)) "$b"
  run _cli echo 127.0.0.1 "$OPEN_HP" late
  assert_output "late"
  _open_cut
  run _open_poll 10 _open_end_is lifeline
  if [ "$status" != 0 ]; then _open_say_relay; fi
  assert_success
  run grep -c "counts .* stalled=0\$" "$TEST_TEMP/fw/open.log"
  assert_output "1"
}

@test "open: a stream that runs past the handshake bound is not cut (A1-52, R-3)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_HANDSHAKE_SECS=1
  _open_relay "$p" $((p + 4)) "$b"
  run _cli streamfor 127.0.0.1 "$OPEN_HP" 4
  assert_output "streamed"
}

@test "open: a connection idle past the handshake bound after its first sign is not cut (A1-52, R-3)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _OPEN_HANDSHAKE_SECS=1
  _open_relay "$p" $((p + 4)) "$b"
  run _cli idle 127.0.0.1 "$OPEN_HP" 3
  assert_output "before after"
}

# ── the half-close (U4 of round 4) ──────────────────────────────────────────

@test "open: the in-box half gives the answer to a client that half-closed: SUM, then the end of its stdin (A1-53, R-1)" {
  local p
  p="$(_open_free 1)"
  _open_srv 127.0.0.1 "$p"
  { printf 'SUM\n'; printf '%01000d' 0; } > "$TEST_TEMP/in"
  run _open_half "$p" < "$TEST_TEMP/in"
  assert_equal "$status" "$_OPEN_BOX_RC_OK"
  run cat "$TEST_TEMP/out"
  assert_output "sum 1000"
}

@test "open: through the relay a client that half-closes and then reads gets the whole answer, 10 of 10 (A1-53, R-1)" {
  local p b
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli halfclose 127.0.0.1 "$OPEN_HP" 10
  assert_output "whole 10 of 10"
}

# What is left of the stand-ins and the halves, counted once.
_open_left_now() { _open_left; }

@test "open: 200 connections with 20 streams let go under an engine that swallows output and 20 half-closing clients leave nothing two seconds after the grace (A1-53, R-7)" {
  local p b mix
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  export OPEN_EXEC_MODE=swallow
  _open_relay "$p" $((p + 4)) "$b"
  mix="$(_portable_timeout 240 python3 "$FX/open_cli.py" mix 127.0.0.1 "$OPEN_HP" 200 20 20 8)"
  assert_equal "$mix" "echo 160 streams 20 halfclose 20"
  run _open_count half
  assert_output "200"
  # Every half under a stream that was let go reads on for the grace, then
  # ends: none is left two seconds after it ran out.
  sleep $((_OPEN_HALF_CLOSE_SECS + 2))
  run _open_left_now
  assert_output "0"
}

# ── the lifeline read at every pass (R1 of the release day) ─────────────────
#
# The data plane reads its lifeline at every pass of its loop and waits half a
# second at most, so it learns the end with no event of the kernel. On a Mac a
# kqueue did not report the end of the fifo of tests 1 and 2 above: the relay
# sat in kevent for good. Linux reports it at once, so here these two hold the
# bound and the registry entries of the read and of the wait make them fail.
# The relay that never had a connection is open.bats (A1-19).

@test "open: a forward whose one connection had ended ends within 3 s of the end of its lifeline, its listeners closed (R1)" {
  local p b rc=0
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 5)"
  _open_relay "$p" $((p + 4)) "$b"
  run _cli echo 127.0.0.1 "$OPEN_HP" once
  assert_output "once"
  run _open_poll 5 _open_none_left
  assert_success
  # The page was served and the tab sits idle. The session ends.
  _open_cut
  run _open_poll 3 _open_end_is lifeline
  assert_success
  run _open_poll 2 _open_gone "$OPEN_RPID"
  assert_success
  wait "$OPEN_RWRAP" || rc=$?
  assert_equal "$rc" 0
  run _cli state 127.0.0.1 "$OPEN_HP"
  assert_output "refused"
  run grep -c "counts accepted=1 .*stalled=0\$" "$TEST_TEMP/fw/open.log"
  assert_output "1"
}

@test "open: a relay whose lifeline's writer is killed ends within 3 s, its listeners closed (R1)" {
  local p rc=0
  p="$(_open_free 3)"
  _open_relay "$p" $((p + 2)) 1
  # A terminal closed under the supervisor: its writer of the lifeline gets
  # no chance to close anything.
  kill -9 "$OPEN_LW"
  run _open_poll 3 _open_end_is lifeline
  assert_success
  run _open_poll 2 _open_gone "$OPEN_RPID"
  assert_success
  wait "$OPEN_RWRAP" || rc=$?
  assert_equal "$rc" 0
  run _cli state 127.0.0.1 "$OPEN_HP"
  assert_output "refused"
}
