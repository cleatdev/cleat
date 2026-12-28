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
load "open_common"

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

@test "open: the in-box half says C, reads on for the half-close grace after the end of its stdin while the server streams and ends 0 (K2, A1-53)" {
  local p t0 t1
  p="$(_open_free 1)"
  _open_srv 127.0.0.1 "$p"
  printf 'STREAM\n' > "$TEST_TEMP/in"
  t0="$(date +%s)"
  run _open_half "$p" < "$TEST_TEMP/in"
  t1="$(date +%s)"
  assert_equal "$status" "$_OPEN_BOX_RC_OK"
  run cat "$TEST_TEMP/err"
  assert_output "C"
  # Its stdout never refuses a byte here, as an engine swallows them: only
  # the grace ends it.
  run test $((t1 - t0)) -ge $((_OPEN_HALF_CLOSE_SECS - 1))
  assert_success
  run test $((t1 - t0)) -le $((_OPEN_HALF_CLOSE_SECS + 2))
  assert_success
  run test -s "$TEST_TEMP/out"
  assert_success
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

@test "open: the data plane ends by the end slack it is given, past a browser that reads nothing (L8)" {
  local p b cli
  b="$(_open_free 1)"
  _open_srv 127.0.0.1 "$b"
  p="$(_open_free 3)"
  _OPEN_KILL_GRACE_SECS=1
  _OPEN_END_SLACK_SECS=4
  export OPEN_EXEC_MODE=flood
  _open_relay "$p" $((p + 2)) "$b"
  python3 "$FX/open_cli.py" stall 127.0.0.1 "$OPEN_HP" "$TEST_TEMP/up" > /dev/null 2>&1 &
  cli=$!
  echo "$cli" >> "$KILLS"
  run _open_poll 10 test -f "$TEST_TEMP/up"
  assert_success
  # The box ended by itself at the end of its stdin and the browser reads
  # nothing, so the data plane holds bytes it cannot hand over. It ends
  # only at the kill grace plus the end slack: 5 s after the cut.
  sleep 1
  _open_cut
  sleep 3
  run kill -0 "$OPEN_RPID"
  assert_success
  run _open_poll 4 _open_gone "$OPEN_RPID"
  assert_success
  run _open_end_is lifeline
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
  # Each half reads on for the half-close grace after the end of its stdin
  # (A1-53), then ends by itself, long before the kill grace.
  run _open_poll $((_OPEN_HALF_CLOSE_SECS + 3)) _open_gone "$OPEN_RPID"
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

@test "open: a closer gives a data plane that ends by itself its time before any KILL (L8)" {
  local nonce d="$TEST_TEMP/fw"
  nonce="$(printf '%032x' 80)"
  _OPEN_KILL_GRACE_SECS=1
  : > "$d/$nonce.bound"
  # A data plane that ends by itself 2 s from now and leaves a mark then.
  # It is no child of the test, so nothing but its own end or a KILL ends it.
  ( ( exec -a "relay --id $nonce x" bash -c 'echo "$$" > "$0.pid"
sleep 2
: > "$0"' "$TEST_TEMP/ended.mark" ) 3>&- > /dev/null 2>&1 & )
  run _open_poll 5 test -s "$TEST_TEMP/ended.mark.pid"
  assert_success
  FAKE="$(cat "$TEST_TEMP/ended.mark.pid")"
  echo "$FAKE" >> "$KILLS"
  run _open_discard "$d" "" "$nonce" "$FAKE"
  assert_success
  run test -e "$TEST_TEMP/ended.mark"
  assert_success
  run test -e "$d/$nonce.bound"
  assert_failure
  # The data plane takes the end slack by argument from the same constant
  # the KILL slack is worked out from.
  _open_relay_argv "$OPEN_PYTHON" "$nonce" "$d" 1 2000 2000 "$MOCK_BIN/docker" "$OPEN_CID" "$d/open.log"
  assert_equal "${_OPEN_RELAY_ARGV[17]}" "$_OPEN_END_SLACK_SECS"
  run test "$_OPEN_KILL_SLACK_SECS" -gt $((_OPEN_END_SLACK_SECS + 1))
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
  # The closers call the kill directly past their bound: it too spares a
  # pid whose argv does not carry the nonce.
  run _open_kill_if_ours "$FAKE" "--id $nonce "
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
  # The slot frees once the held stream's docker client is reaped. Its half
  # may read on for a moment after the end of its stdin (A1-53), so the
  # stand-ins are waited for first: a connection made sooner is refused and
  # counted.
  run _open_poll 10 _open_none_left
  assert_success
  run _open_echo_is "$marker"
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
12|0
12|61
13|open.log
14|
15|0
15|3601
15|10s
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

# ── the verb (round 1b) ──────────────────────────────────────────────────────
#
# cmd_open runs sourced here, with the docker stub, the open_exec stand-in and
# a session that is the marker the tree writes (.attached.<pid>, the shape the
# idle sweep's tests make) held by a sleep of the test. The supervisor it
# starts is the real bin/cleat run again with its hidden verb (_OPEN_SELF),
# so it carries no function of the test. Every forward is closed and checked
# in teardown (_open_end_forwards).

OPEN_T0="2026-12-08T10:00:00.123456789Z"
OPEN_BACKSTOP_FMT='{{.State.Running}}|{{.State.StartedAt}}'

# A running box with a session: project dir, inspect answers, the marker.
# $1 the box (main), $2 caged or empty. Sets OPEN_PROJ, OPEN_CN, OPEN_RUN,
# OPEN_SESS (the pid that holds the session).
_open_box() {
  local box="${1:-main}"
  use_docker_stub
  OPEN_PROJ="$TEST_TEMP/proj"
  mkdir -p "$OPEN_PROJ"
  cd "$OPEN_PROJ"
  OPEN_CN="$(container_name_for "$(resolve_project "")" "$box")"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|${2:-}"
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "true|$OPEN_T0"
  OPEN_RUN="$CLEAT_RUN_DIR/$OPEN_CN"
  mkdir -p "$OPEN_RUN"
  ( exec sleep 300 ) 3>&- > /dev/null 2>&1 &
  OPEN_SESS=$!
  echo "$OPEN_SESS" >> "$KILLS"
  : > "$OPEN_RUN/.attached.$OPEN_SESS"
  _OPEN_SELF="$CLI"
}

# A box port with a server on it (open_srv.py on 127.0.0.1) into OPEN_BP.
_open_box_port() {
  OPEN_BP="$(_open_free 3)"
  _open_srv 127.0.0.1 "$OPEN_BP"
  export OPEN_EXEC_PORT="$OPEN_BP"
}

# The host port of the live forward of box port $1 into OPEN_HP, from its
# state file. Fails when there is none.
_open_fwd_port() {
  local f="$OPEN_RUN/forwards/$1.fwd"
  [ -f "$f" ] || return 1
  OPEN_HP="$(sed -n 's/^host_port=//p' "$f")"
  OPEN_SUP="$(sed -n 's/^pid=//p' "$f")"
  OPEN_RPID="$(sed -n 's/^relay_pid=//p' "$f")"
  [ -n "$OPEN_HP" ]
}

_open_no_state() { [ ! -e "$OPEN_RUN/forwards/$1.fwd" ]; }

# The forward of box port $1 has ended: no state, its supervisor and data
# plane gone, its host port refused.
_open_ended() {
  _open_no_state "$1" || return 1
  _open_dead_or_zombie "$OPEN_SUP" || return 1
  _open_dead_or_zombie "$OPEN_RPID" || return 1
  _open_refused 127.0.0.1
}

# The one refused line of cleat open for the arguments after it, with no
# docker call.
_open_refused_as() {
  local want="$1"
  shift
  : > "$DOCKER_CALLS"
  run cmd_open "$@"
  assert_equal "$status" 1
  assert_line --index 0 "  ✖ $want"
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "open: every refused form says its one line and calls no docker (A1-5, C-7, C-11, 4.1.2, 4.1.6)" {
  use_docker_stub
  _open_refused_as "cleat open takes a port in the box, such as cleat open 3000." https://x
  run cmd_open https://x
  assert_line --index 1 "    Links from the box reach your browser through the browser bridge."
  _open_refused_as "cleat open takes a port. For a box: cleat open --box dev 3000" dev
  _open_refused_as "Not a port: 03000. Use 1 to 65535 in digits, such as 3000." 03000
  _open_refused_as "Not a port: +80. Use 1 to 65535 in digits, such as 3000." +80
  _open_refused_as "Not a port: 3e3. Use 1 to 65535 in digits, such as 3000." 3e3
  _open_refused_as "Not a port: 0x50. Use 1 to 65535 in digits, such as 3000." 0x50
  _open_refused_as "Not a port: 3000/tcp. Use 1 to 65535 in digits, such as 3000." 3000/tcp
  _open_refused_as "Not a port: 0. Use 1 to 65535 in digits, such as 3000." 0
  _open_refused_as "Not a port: 65536. Use 1 to 65535 in digits, such as 3000." 65536
  _open_refused_as "Not a port: 3000 . Use 1 to 65535 in digits, such as 3000." "3000 "
  _open_refused_as "Not a port: 1234567890123456. Use 1 to 65535 in digits, such as 3000." 12345678901234567890
  _open_refused_as "cleat open binds loopback only. Give a port, or hostport:port." 127.0.0.1:80:80
  _open_refused_as "cleat open binds loopback only. Give a port, or hostport:port." localhost:3000
  _open_refused_as "cleat open binds loopback only. Give a port, or hostport:port." :3000
  _open_refused_as "Not a port: 8080:0. Use 1 to 65535 in digits, such as 3000." 8080:0
  _open_refused_as "Host port 80 is below 1024. Pick one from 1024 up, such as 8080:80." 80:80
  _open_refused_as "cleat open takes one port. Run it once for each port." 3000 4000
  _open_refused_as "cleat open --list takes nothing more." --list 3000
  _open_refused_as "cleat open --list takes nothing more." --list --close
  _open_refused_as "cleat open --list takes nothing more." --box dev --list
  _open_refused_as "--all goes with --close: cleat open --close --all" --all
  _open_refused_as "--close takes a port or --all, not both." --close --all 3000
  _open_refused_as "--box takes one box name, such as --box dev." --box
  _open_refused_as "--box takes one box name, such as --box dev." --box a --box b 3000
  _open_refused_as "--box takes one box name, such as --box dev." --box= 3000
  _open_refused_as "Invalid box name: Dev. Names use a-z, 0-9, - and _." --box Dev 3000
  _open_refused_as "--close takes a port in the box, such as --close 3000." --close
  _open_refused_as "--close takes a port in the box, such as --close 3000." --close 8080:3000
  _open_refused_as "--close takes a port in the box, such as --close 3000." --close --close 3000
  _CLI_CAPS=(ssh)
  _open_refused_as "Session flags such as --cap and --fork have no meaning for cleat open." 3000
  _CLI_CAPS=()
  _FORK_REQUESTED=true
  _open_refused_as "Session flags such as --cap and --fork have no meaning for cleat open." 3000
}

@test "open: a refusal shows each control byte of the argument as ? on its one line (L4)" {
  use_docker_stub
  _open_refused_as "Not a port: 12?  ! x. Use 1 to 65535 in digits, such as 3000." $'12\n  ! x'
  run cmd_open $'12\n  ! x'
  assert_equal "${#lines[@]}" 1
  _open_refused_as "Not a port: 1?2. Use 1 to 65535 in digits, such as 3000." $'1\t2'
  _open_refused_as "Not a port: 1?[2J2. Use 1 to 65535 in digits, such as 3000." $'1\033[2J2'
  _open_refused_as "Not a port: 1?2. Use 1 to 65535 in digits, such as 3000." $'1\0012'
  _open_refused_as "Unknown option for cleat open: --?X?Y" $'--\tX\nY'
  run cmd_open $'--\tX\nY'
  assert_equal "${#lines[@]}" 1
  _open_refused_as "Invalid box name: a?b. Names use a-z, 0-9, - and _." --box $'a\rb' 3000
  run grep -c $'\033' <<< "$(cmd_open $'1\033[2J2' 2>&1)"
  assert_output "0"
  # In a UTF-8 locale a byte over 127 is ? as well: a lone 8-bit CSI, a
  # byte that is no character and a letter with an accent (F2 of the check
  # of round 3).
  ui_utf8
  _open_refused_as "Not a port: 1?2J. Use 1 to 65535 in digits, such as 3000." $'1\x9b2J'
  _open_refused_as "Not a port: 1?2. Use 1 to 65535 in digits, such as 3000." $'1\xff2'
  _open_refused_as "Invalid box name: ??. Names use a-z, 0-9, - and _." --box $'\xc3\xa9' 3000
}

@test "open: a bare number is a port and a box comes only with --box, which takes a numeric name (C-3)" {
  _open_box
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  run cmd_open --box 3000 4000
  assert_failure
  assert_line --index 0 '  ✖ Box "3000" does not exist here.'
  run cmd_open --box=3000 4000
  assert_line --index 0 '  ✖ Box "3000" does not exist here.'
  run cmd_open 4000 --box dev
  assert_line --index 0 '  ✖ Box "dev" does not exist here.'
  run cmd_open 3000
  assert_line --index 0 "  ✖ No box is running for this project. Start one with: cleat"
  run grep -c "inspect.*$(container_name_for "$OPEN_PROJ" 3000)\$" "$DOCKER_CALLS"
  assert_output "2"
}

@test "open: the port grammar holds under a natural-language locale (C-6)" {
  local loc
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "this host has no natural-language UTF-8 locale"
  use_docker_stub
  LC_ALL="$loc"
  export LC_ALL
  run _open_port_ok "3000" 1
  assert_success
  run _open_port_ok "³000" 1
  assert_failure
  run _open_port_ok "٣٠٠٠" 1
  assert_failure
  run _open_port_ok "３０００" 1
  assert_failure
  run _open_port_ok "0080" 1
  assert_failure
  run _open_port_ok "1023" 1024
  assert_failure
  # A refusal shows each byte over 127 as ?, so the two of ³ are two (T1 a
  # of round 2).
  _open_refused_as "Not a port: ??000. Use 1 to 65535 in digits, such as 3000." ³000
}

@test "open: Docker out of reach, not installed, down, slow or giving an unreadable answer each says so (C-8)" {
  _open_box
  _CLEAT_DOCKER_LOST="/somewhere"
  run cmd_open 3000
  assert_failure
  assert_output "  ✖ cleat open needs Docker, which cleat cannot reach. See above."
  _CLEAT_DOCKER_LOST=""
  _docker_cli_present() { return 1; }
  run cmd_open 3000
  assert_line --index 0 "  ✖ Docker isn't installed."
  assert_line --index 1 --partial "    Install it with: "
  unset -f _docker_cli_present
  source_cli
  _open_box
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  _autostart_pick() { echo engine-linux; }
  _autostart_hint() { echo "sudo systemctl start docker"; }
  DOCKER_EXIT_CODE=1 run cmd_open 3000
  assert_line --index 0 "  ✖ Docker isn't running."
  assert_line --index 1 "    Start it with: sudo systemctl start docker"
  _autostart_pick() { echo wsl-none; }
  _autostart_hint() { echo "start Docker Desktop on Windows"; }
  DOCKER_EXIT_CODE=1 run cmd_open 3000
  assert_line --index 1 "    start Docker Desktop on Windows"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|"
  _OPEN_DOCKER_SECS=1
  DOCKER_STUB_DELAY=3 run cmd_open 3000
  assert_output "  ✖ Docker did not answer in 1 seconds. Try again once it does."
  # The inspect fails at once and docker info then runs into its own bound:
  # the line names the seconds of that bound (L6).
  _OPEN_DOCKER_SECS=7
  _OPEN_INSPECT_SECS=1
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  printf '#!/bin/sh\n[ "$1" = info ] && exec sleep 3\nexec "%s" "$@"\n' "$MOCK_BIN/docker" > "$TEST_TEMP/slowinfo"
  mkdir -p "$TEST_TEMP/slowbin"
  mv "$TEST_TEMP/slowinfo" "$TEST_TEMP/slowbin/docker"
  chmod +x "$TEST_TEMP/slowbin/docker"
  PATH="$TEST_TEMP/slowbin:$PATH" run cmd_open 3000
  assert_output "  ✖ Docker did not answer in 1 seconds. Try again once it does."
  _OPEN_DOCKER_SECS=10
  _OPEN_INSPECT_SECS=5
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|caged|x"
  run cmd_open 3000
  assert_output "  ✖ Docker gave an answer cleat open cannot read. Try again."
}

@test "open: a stopped box and a box with no session each name the command that fixes it with nothing started (C-8, L-2)" {
  _open_box
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "false|$OPEN_CID|$OPEN_T0|"
  run cmd_open 3000
  assert_failure
  assert_output '  ✖ Box "main" is stopped. Start a session with: cleat'
  _open_box dev
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "false|$OPEN_CID|$OPEN_T0|"
  run cmd_open --box dev 3000
  assert_line --index 0 '  ✖ Box "dev" is stopped.'
  assert_line --index 1 "    Start a session with: cleat start dev"
  _open_box
  rm -f "$OPEN_RUN"/.attached.*
  run cmd_open 3000
  assert_line --index 0 '  ✖ No session runs in box "main". A forward lives only while one does.'
  assert_line --index 1 "    Start one in another terminal: cleat resume, or cleat shell"
  _open_box dev
  rm -f "$OPEN_RUN"/.attached.*
  run cmd_open --box dev 3000
  assert_line --index 1 "    Start one in another terminal: cleat resume dev, or cleat shell dev"
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
  run ls "$OPEN_RUN"
  assert_output ""
}

@test "open: a forward comes up off a terminal as plain lines with the URL alone on one and carries bytes (P-4, A1-11, K23)" {
  local hp
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  hp="$OPEN_HP"
  # The box's own server holds the box port on this machine, so the forward
  # took the next one.
  run test "$hp" = $((OPEN_BP + 1))
  assert_success
  run cmd_open --no-browser "$OPEN_BP"
  run grep -c $'\033' <<< "$output"
  assert_output "0"
  run grep -c '^http://' <<< "$(cmd_open --no-browser "$OPEN_BP")"
  assert_output "1"
  run _open_echo_is "through-the-forward"
  assert_success
  run _cli echo ::1 "$hp" six
  assert_output "six"
}

@test "open: the lines of a new forward, at a terminal and off one, by their bytes (A1-9, P-1, P-2, H-2)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  assert_line --index 0 "  ! Port $OPEN_BP is taken on this machine. Using $OPEN_HP."
  assert_line --index 1 "http://localhost:$OPEN_HP"
  assert_line --index 2 "    Forwards port $OPEN_BP of box \"main\"."
  assert_line --index 3 "    It closes when the last session in the box ends."
  assert_line --index 4 "    End it sooner: cleat open --close $OPEN_BP"
  run test "${#lines[@]}" -eq 5
  assert_success
  # At a terminal: the same words with the mark of success on the URL.
  _is_tty() { return 0; }
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  assert_line --index 0 --partial "Port $OPEN_BP of box \"main\" is already forwarded."
  assert_line --index 1 --partial "✔ http://localhost:$OPEN_HP → port $OPEN_BP in box \"main\""
  refute_output --partial "127.0.0.1"
}

@test "open: the block of a new forward at a terminal, by its bytes, in a window of 80 and folded in one of 40 (L9, A1-9, A1-16, K18)" {
  local e=$'\033' url c80 c40 bp hp
  ui_utf8
  _open_box main caged
  _open_box_port
  bp="$OPEN_BP"
  hp=$((bp + 1))
  url="http://localhost:$hp"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/opener"
  chmod +x "$TEST_TEMP/opener"
  _host_open_cmd() { echo "$TEST_TEMP/opener"; }
  _is_tty() { return 0; }
  _open_at_terminal() { return 0; }
  export TERM_PROGRAM=iTerm.app
  # The output of the process is a terminal: _links_decide said so.
  _LINKS_OK=1
  ui_window "24 80"
  c80="  ${e}[38;5;214m! Port $bp is taken on this machine. Using $hp.${e}[0m
  ${e}[38;5;214m! Box \"main\" is caged. Its page runs in your browser, outside the cage.${e}[0m
  ${e}[0;32m✔ ${e}]8;;$url${e}\\$url${e}]8;;${e}\\ → port $bp in box \"main\"${e}[0m
    ${e}[2mOpened in your browser.${e}[0m
    ${e}[2mIt closes when the last session in the box ends.${e}[0m
    ${e}[2mEnd it sooner: cleat open --close $bp${e}[0m"
  run cmd_open "$bp"
  assert_success
  assert_output "$c80"
  run cmd_open --close "$bp"
  assert_success
  # Folded to a window of 40: each line under its own words, the colour of
  # a line still on in its rows, the URL plain where its line folds.
  ui_window "24 40"
  c40="  ${e}[38;5;214m! Port $bp is taken on this
    machine. Using $hp.${e}[0m
  ${e}[38;5;214m! Box \"main\" is caged. Its page runs
    in your browser, outside the cage.${e}[0m
  ${e}[0;32m✔ $url → port $bp
    in box \"main\"${e}[0m
    ${e}[2mOpened in your browser.${e}[0m
    ${e}[2mIt closes when the last session in
    the box ends.${e}[0m
    ${e}[2mEnd it sooner: cleat open --close
    $bp${e}[0m"
  run cmd_open "$bp"
  assert_success
  assert_output "$c40"
}

@test "open: a box port under 1024 takes a host port from the low base and says so (C-6, A1-21, K14)" {
  _open_box
  # The first host port of the low range is the test's, from the kernel
  # (K14): the candidates are worked out in the command, which runs here.
  # That the product's base is 8080 is held by the test of _open_candidates.
  _OPEN_LOW_PORT_BASE="$(_open_free 4)"
  export OPEN_EXEC_PORT=80
  run cmd_open --no-browser 80
  assert_success
  _open_fwd_port 80
  assert_equal "$OPEN_HP" "$_OPEN_LOW_PORT_BASE"
  assert_line --index 0 "  ▸ Port 80 is below 1024 on this machine. Using $OPEN_HP."
}

@test "open: an explicit host port that is taken is refused, never remapped (C-2, H-2)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP:$OPEN_BP"
  assert_failure
  assert_output "  ✖ Port $OPEN_BP is taken on this machine. Pick another, or leave it out."
  run _open_no_state "$OPEN_BP"
  assert_success
}

@test "open: a caged box gets the amber line on every forward and its egress port is refused (D2, K18, A1-14)" {
  _open_box main caged
  _open_box_port
  : > "$DOCKER_CALLS"
  run cmd_open 3128
  assert_failure
  assert_output "  ✖ Port 3128 belongs to Cleat in this caged box: the egress relay."
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  assert_line --index 1 '  ! Box "main" is caged. Its page runs in your browser, outside the cage.'
  _is_tty() { return 0; }
  run cmd_open --no-browser "$OPEN_BP"
  assert_line --index 1 "  $(echo -e "$AMBER")! Box \"main\" is caged. Its page runs in your browser, outside the cage.$(echo -e "$RESET")"
}

@test "open: the browser opens at a terminal without being waited for, never off one and never with --no-browser (D5, K6, I-3)" {
  local opener="$TEST_TEMP/opener"
  _open_box
  _open_box_port
  printf '#!/bin/sh\necho "$$" > "%s/opener.pid"\nprintf "%%s\\n" "$*" > "%s/opener.args"\nexec sleep 30\n' \
    "$TEST_TEMP" "$TEST_TEMP" > "$opener"
  chmod +x "$opener"
  _host_open_cmd() { echo "$TEST_TEMP/opener"; }
  run cmd_open "$OPEN_BP"
  assert_success
  run test -e "$TEST_TEMP/opener.args"
  assert_failure
  run cmd_open --no-browser "$OPEN_BP"
  _open_at_terminal() { return 0; }
  run cmd_open --no-browser "$OPEN_BP"
  run test -e "$TEST_TEMP/opener.args"
  assert_failure
  run cmd_open "$OPEN_BP"
  assert_success
  assert_line --partial "    Opened in your browser."
  run _open_poll 5 test -s "$TEST_TEMP/opener.pid"
  assert_success
  echo "$(cat "$TEST_TEMP/opener.pid")" >> "$KILLS"
  _open_fwd_port "$OPEN_BP"
  run cat "$TEST_TEMP/opener.args"
  assert_output "http://localhost:$OPEN_HP"
  # The command came back while the opener still runs.
  run kill -0 "$(cat "$TEST_TEMP/opener.pid")"
  assert_success
  _host_open_cmd() { echo ""; }
  run cmd_open "$OPEN_BP"
  assert_line --partial "    Open the link above in your browser."
}

@test "open: the browser is started under the locale of the user" {
  utf8_type
  local how
  for how in LANG LC_ALL; do
    locale_teller "$TEST_TEMP/$how/opener" "$TEST_TEMP/$how/told"
    _host_open_cmd() { echo "$TEST_TEMP/$how/opener"; }
    run eval 'user_locale_start "$how"; _open_browser http://localhost:1/'
    assert_success
    run locale_told "$TEST_TEMP/$how/told" 1
    assert_success
    run cat "$TEST_TEMP/$how/told"
    assert_output "$how=$UTF8_TYPE
---"
  done
}

@test "open: the supervisor is started under the locale of the user" {
  utf8_type
  local how
  for how in LANG LC_ALL; do
    locale_teller "$TEST_TEMP/$how/sup" "$TEST_TEMP/$how/told"
    run eval 'user_locale_start "$how"; _open_spawn "$TEST_TEMP/$how/sup" "$TEST_TEMP/$how/log" ""'
    assert_success
    run locale_told "$TEST_TEMP/$how/told" 1
    assert_success
    run cat "$TEST_TEMP/$how/told"
    assert_output "$how=$UTF8_TYPE
---"
  done
}

@test "open: a second open of a live forward reuses it and an explicit other host port is refused (L-6, A1-39)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  assert_line --index 0 "  ▸ Port $OPEN_BP of box \"main\" is already forwarded."
  assert_line --index 1 "http://localhost:$OPEN_HP"
  run grep -c " start pid=" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run cmd_open --no-browser "$OPEN_HP:$OPEN_BP"
  assert_success
  run cmd_open --no-browser "$((OPEN_HP + 1)):$OPEN_BP"
  assert_failure
  assert_line --index 0 "  ✖ Port $OPEN_BP of box \"main\" is forwarded at http://localhost:$OPEN_HP already."
  assert_line --index 1 "    End it first: cleat open --close $OPEN_BP"
}

@test "open: two opens of one box port at once make one forward and print the same URL (H-4, A1-22)" {
  _open_box
  _open_box_port
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/one.out" 2>&1 ) &
  local one=$!
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/two.out" 2>&1 ) &
  local two=$!
  local rc1=0 rc2=0
  wait "$one" || rc1=$?
  wait "$two" || rc2=$?
  assert_equal "$rc1" 0
  assert_equal "$rc2" 0
  _open_fwd_port "$OPEN_BP"
  run grep -h '^http://' "$TEST_TEMP/one.out" "$TEST_TEMP/two.out"
  assert_line --index 0 "http://localhost:$OPEN_HP"
  assert_line --index 1 "http://localhost:$OPEN_HP"
  run grep -c " start pid=" "$OPEN_RUN/logs/open.log"
  assert_output "1"
}

# The same two on a host whose mkdir tells the maker who came second yes.
@test "open: two opens of one box port at once make one forward where mkdir tells both that they made the lock" {
  local one two rc1=0 rc2=0
  _open_box
  _open_box_port
  yes_mkdir
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/one.out" 2>&1 ) &
  one=$!
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/two.out" 2>&1 ) &
  two=$!
  wait "$one" || rc1=$?
  wait "$two" || rc2=$?
  run grep -c " start pid=" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  assert_equal "$rc1" 0
  assert_equal "$rc2" 0
  _open_fwd_port "$OPEN_BP"
  run grep -h '^http://' "$TEST_TEMP/one.out" "$TEST_TEMP/two.out"
  assert_line --index 0 "http://localhost:$OPEN_HP"
  assert_line --index 1 "http://localhost:$OPEN_HP"
}

@test "open: a second command waits for the lock of the box and of the host and is refused where mkdir tells both yes" {
  local d owner hd="$CLEAT_RUN_DIR/.open"
  _open_box
  mkdir -p "$OPEN_RUN/forwards" "$hd"
  yes_mkdir
  for d in "$OPEN_RUN/forwards" "$hd"; do
    _open_lock_take "$d/.lock" 0
    owner="$_OPEN_TAKEN_OWNER"
    run ls -A "$d/.lock"
    assert_output "$(printf '.claimed\nowner')"
    : > "$TEST_TEMP/polls"
    sleep() { echo "$1" >> "$TEST_TEMP/polls"; }
    run _open_lock_take "$d/.lock" 1
    unset -f sleep
    assert_failure 1
    assert_output ""
    run grep -c '^0\.1$' "$TEST_TEMP/polls"
    assert_output "10"
    run cat "$d/.lock/owner"
    assert_output "$owner"
    # The owner record goes before the marker, so nobody can claim a
    # directory whose old record is about to go.
    : > "$TEST_TEMP/rm.log"
    rm() { printf '%s\n' "$*" >> "$TEST_TEMP/rm.log"; command rm "$@"; }
    _open_unlock_one "$d/.lock" "$owner"
    unset -f rm
    run cat "$TEST_TEMP/rm.log"
    assert_output "-rf $d/.lock/owner $d/.lock"
    run ls -A "$d"
    assert_output ""
    run _open_lock_take "$d/.lock" 0
    assert_success
    rm -rf "$d/.lock"
  done
  # What a person reads is what it was.
  _OPEN_LOCK_WAIT_SECS=0
  _open_lock_take "$OPEN_RUN/forwards/.lock" 0
  run cmd_open --no-browser 3000
  assert_failure
  assert_output "  ✖ Another cleat open of box \"main\" is running. Try again in a moment."
}

@test "open: a lock its maker left without a record is taken over after ten seconds, with a marker or without" {
  local d="$TEST_TEMP/dead" kind
  mkdir -p "$d"
  for kind in bare marked; do
    mkdir "$d/.lock"
    if [ "$kind" = marked ]; then : > "$d/.lock/.claimed"; fi
    run _open_lock_take "$d/.lock" 0
    assert_equal "$kind $status" "$kind 1"
    touch -t 200001010000 "$d/.lock"
    run _open_lock_take "$d/.lock" 0
    assert_equal "$kind $status" "$kind 0"
    run ls -A "$d/.lock"
    assert_output "$(printf '.claimed\nowner')"
    run ls -A "$d"
    assert_output ".lock"
    rm -rf "$d/.lock"
  done
}

# A fake live forward of box <box> port <port>: a state file whose
# supervisor pid is a process whose argv carries __open-relay and the nonce.
_open_fake_fwd() {                       # <cname> <box port> <nonce>
  local d="$CLEAT_RUN_DIR/$1/forwards" pid
  mkdir -p "$d"
  ( exec -a "bash cleat __open-relay $3 x" sleep 300 ) 3>&- > /dev/null 2>&1 &
  pid=$!
  echo "$pid" >> "$KILLS"
  printf 'v=1\nnonce=%s\npid=%s\nrelay=python3\nrelay_pid=%s\nbox=main\nbox_port=%s\nhost_port=%s\nfamilies=4,6\ncontainer=%s\nstarted=%s\nopened=1\n' \
    "$3" "$pid" "$pid" "$2" "$2" "$OPEN_CID" "$OPEN_T0" > "$d/$2.fwd"
  local i=0
  while [ "$i" -lt 50 ]; do
    _open_argv_of "$pid"
    case "$_OPEN_ARGV" in *" __open-relay $3 "*) return 0 ;; esac
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

@test "open: a ninth live forward on this machine is refused with one line that names how to close one (K7 a, K20)" {
  local i
  _open_box
  for i in 1 2 3 4 5 6 7 8; do
    _open_fake_fwd "cleat-other$i-0000000$i" $((5000 + i)) "$(printf '%032x' $((900 + i)))"
  done
  run cmd_open --no-browser 3000
  assert_failure
  assert_line --index 0 "  ✖ 8 forwards are open on this machine, the most cleat allows."
  assert_line --index 1 "    Close one in its project with: cleat open --close <port>"
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
}

# ── the listing (round 3) ───────────────────────────────────────────────────
#
# cmd_open with no port runs the real in-box program of the open-time exec
# over a fixture of test/fixtures/open_proc (OPEN_EXEC_PROC). What it prints
# must be exactly the listing of the ports of the fixture's expect file.

# The lines of a listing of box main that shows the ports $1 (none: the
# line that nothing listens).
_open_listing_of() {                     # <ports>
  local p
  if [ -z "$1" ]; then
    printf '  ▸ Nothing listens in box "main" yet.'
    return 0
  fi
  printf '  ▸ Listening in box "main":'
  for p in $1; do printf '\n      cleat open %s' "$p"; done
}

# A fixture of one listener on 127.0.0.1 of port $1, in $TEST_TEMP/one.
_open_proc_one() {
  mkdir -p "$TEST_TEMP/one"
  printf '  sl  local_address rem_address   st\n   0: 0100007F:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000 0 1\n' "$1" \
    > "$TEST_TEMP/one/tcp"
  export OPEN_EXEC_PROC="$TEST_TEMP/one"
}

@test "open: the listing prints only the integers it parsed from each hostile fixture, never a byte of it (N1, N2, O-2, D-14)" {
  local fx
  _open_box
  for fx in nonhex control port0 portffff fivehex addrlen notlisten dns11 mapped wildcard twofam cage3128 none; do
    export OPEN_EXEC_PROC="$FX/open_proc/$fx"
    : > "$DOCKER_CALLS"
    run cmd_open
    assert_success
    assert_output "$(_open_listing_of "$(cat "$FX/open_proc/$fx/expect")")"
    # One inspect and one exec, nothing started.
    run grep -c "docker exec" "$DOCKER_CALLS"
    assert_output "1"
  done
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
  run test -e "$OPEN_RUN/logs/open.log"
  assert_failure
}

@test "open: the host holds each row of the answer to its exact shape when the box replaced the program (N1 b, O-2)" {
  _open_box
  printf '%s\n' ok "0100007F 0BB8" "0100007F 00BB8" "0100007F  0BB9" "0100007F 0BBD 0BBE" \
    "0100007FF 0BBC" "0B00007F 0BBB" "0100007F 0000" "0100007F" " 0BBF" ok "0000000000000000FFFF00000100007F FFFF" \
    "000000000000000000000000000000000 0BC0" end > "$TEST_TEMP/rows.raw"
  export OPEN_EXEC_PROBE_RAW="$TEST_TEMP/rows.raw"
  run cmd_open
  assert_success
  assert_output "$(_open_listing_of "3000 65535")"
}

@test "open: the listing reads 2 MiB of rows and shows the three that listen where a forward reaches (N2, O-1)" {
  _open_box
  python3 "$FX/open_proc/make_big.py" "$TEST_TEMP/big"
  run test "$(wc -c < "$TEST_TEMP/big/tcp")" -ge 2097152
  assert_success
  export OPEN_EXEC_PROC="$TEST_TEMP/big"
  run cmd_open
  assert_success
  assert_output "$(_open_listing_of "5173 8000 65535")"
}

# A raw answer in $TEST_TEMP/rows.raw: ok, <n> rows of 127.0.0.1 with the
# ports 1 to <n>, end.
_open_rows_raw() {                       # <n>
  python3 -c 'import sys
rows = ["ok"] + ["0100007F %04X" % p for p in range(1, int(sys.argv[2]) + 1)] + ["end"]
open(sys.argv[1], "w").write("\n".join(rows) + "\n")' "$TEST_TEMP/rows.raw" "$1"
}

@test "open: an answer of more rows than the program sends is refused at once and 4096 rows are listed (F1, concept/41 rule 6)" {
  local t0
  _open_box
  # 18000 distinct well-formed rows stay under the bound of bytes. bash
  # 3.2 took over five minutes on them before the bound of rows.
  _open_rows_raw 18000
  run test "$(wc -c < "$TEST_TEMP/rows.raw")" -le "$_OPEN_PROBE_MAX"
  assert_success
  export OPEN_EXEC_PROBE_RAW="$TEST_TEMP/rows.raw"
  t0=$SECONDS
  run cmd_open
  assert_failure
  assert_output '  ✖ Box "main" has no usable /usr/bin/python3.
    cleat open needs it in the box.'
  run test $((SECONDS - t0)) -le 30
  assert_success
  # One row more than the program sends is refused too.
  _open_rows_raw 4097
  run cmd_open
  assert_failure
  # The most the program sends is listed.
  _open_rows_raw 4096
  run cmd_open
  assert_success
  assert_line --index 1 "      cleat open 1"
  assert_line --index 20 "      cleat open 20"
  assert_line --index 21 "      and 4076 more."
}

@test "open: 3128 is never listed for a caged box and is listed for a box without the cage (O-3, N1 c)" {
  _open_box main caged
  export OPEN_EXEC_PROC="$FX/open_proc/cage3128"
  run cmd_open
  assert_success
  assert_output "$(_open_listing_of "5173")"
}

@test "open: the listing shows 20 commands and then how many more (N1 c, O-4)" {
  local p
  _open_box
  export OPEN_EXEC_PROC="$FX/open_proc/many"
  run cmd_open
  assert_success
  assert_line --index 0 '  ▸ Listening in box "main":'
  for p in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19; do
    assert_line --index $((p + 1)) "      cleat open $((6000 + p))"
  done
  assert_line --index 21 "      and 5 more."
  assert_equal "${#lines[@]}" 22
}

@test "open: the listing puts the live forwards of the box first and leaves their ports out below (O-7, N1 c)" {
  _open_box
  _open_fake_fwd "$OPEN_CN" 5173 "$(printf '%032x' 521)"
  # A forward of another box is not this box's.
  _open_fake_fwd "cleat-other-00000001" 8000 "$(printf '%032x' 522)"
  export OPEN_EXEC_PROC="$FX/open_proc/wildcard"
  run cmd_open
  assert_success
  assert_output '  ▸ Forwarded from box "main":
      http://localhost:5173 → port 5173
  ▸ Listening in box "main":
      cleat open 4000
      cleat open 8000
      cleat open 8001'
}

@test "open: the listing of a named box and of a box with no session names how to start one and asks nothing (N1 f, D-12)" {
  _open_box
  _open_more_box dev
  rm -f "$CLEAT_RUN_DIR/$(container_name_for "$(resolve_project "")" dev)/.attached.$OPEN_SESS"
  _open_at_terminal() { return 0; }
  export OPEN_EXEC_PROC="$FX/open_proc/nonhex"
  run cmd_open --box dev < /dev/null
  assert_success
  assert_output '  ▸ Listening in box "dev":
      cleat open --box dev 5173
    A forward needs a session in the box: cleat resume dev, or cleat shell dev'
  rm -f "$OPEN_RUN/.attached.$OPEN_SESS"
  run cmd_open < /dev/null
  assert_success
  assert_output '  ▸ Listening in box "main":
      cleat open 5173
    A forward needs a session in the box: cleat resume, or cleat shell'
}

@test "open: the listing of a missing box, a stopped box and Docker down says what cleat open <port> says (N1 f, C-8)" {
  _open_box
  run cmd_open
  assert_success
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  run cmd_open
  assert_failure
  assert_output "  ✖ No box is running for this project. Start one with: cleat"
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "false|$OPEN_CID|$OPEN_T0|"
  run cmd_open
  assert_failure
  assert_output '  ✖ Box "main" is stopped. Start a session with: cleat'
  _autostart_pick() { echo engine-linux; }
  _autostart_hint() { echo "sudo systemctl start docker"; }
  rm -f "$DOCKER_MOCK_DIR/inspect/$OPEN_CN"
  DOCKER_EXIT_CODE=1 run cmd_open
  assert_failure
  assert_line --index 0 "  ✖ Docker isn't running."
  assert_line --index 1 "    Start it with: sudo systemctl start docker"
  export OPEN_EXEC_NOPY=1
  mock_docker_inspect_field "$OPEN_CN" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|"
  run cmd_open
  assert_failure
  assert_output '  ✖ Box "main" has no usable /usr/bin/python3.
    cleat open needs it in the box.'
}

@test "open: one listener at a terminal is asked about with default yes: Enter alone forwards it (O-6, N1 d, concept/48)" {
  _open_box
  _open_box_port
  _open_proc_one "$OPEN_BP"
  _open_at_terminal() { return 0; }
  _host_open_cmd() { echo ""; }
  run cmd_open <<< ""
  assert_success
  run test -e "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_success
  run cmd_open --close "$OPEN_BP"
  assert_success
  run cmd_open <<< ""
  assert_success
  assert_output --partial "    Open port $OPEN_BP of box \"main\" in your browser? [Y/n] "
  _open_fwd_port "$OPEN_BP"
  assert_output --partial "http://localhost:$OPEN_HP"
  assert_output --partial "    Open the link above in your browser."
  refute_output --partial "Listening in box"
}

@test "open: what was typed while the box was asked is dropped before the question (F10, concept/48)" {
  _open_box
  _open_box_port
  _open_proc_one "$OPEN_BP"
  _open_at_terminal() { return 0; }
  _host_open_cmd() { echo ""; }
  _ui_drain() { _UI_DRAIN=0; printf 'DRAINED'; }
  run cmd_open <<< "n"
  assert_success
  assert_line --index 0 --partial "DRAINED    Open port $OPEN_BP of box \"main\" in your browser? [Y/n] "
  run _open_no_state "$OPEN_BP"
  assert_success
}

@test "open: two listeners at a terminal with a session are listed and nothing is asked (O-6, F6 of the check of round 3)" {
  _open_box
  _open_at_terminal() { return 0; }
  _host_open_cmd() { echo ""; }
  export OPEN_EXEC_PROC="$FX/open_proc/mapped"
  run cmd_open <<< "y"
  assert_success
  assert_output "$(_open_listing_of "5173 9229")"
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: no, the end of input or no terminal at the question each list the one listener and forward nothing (O-6, N1 d)" {
  _open_box
  _open_box_port
  _open_proc_one "$OPEN_BP"
  _host_open_cmd() { echo ""; }
  # Off a terminal nothing is asked.
  run cmd_open < /dev/null
  assert_success
  assert_output "$(_open_listing_of "$OPEN_BP")"
  _open_at_terminal() { return 0; }
  run cmd_open <<< "n"
  assert_success
  assert_line --index 0 --partial "    Open port $OPEN_BP of box \"main\" in your browser? [Y/n] "
  assert_line --index 0 --partial '  ▸ Listening in box "main":'
  assert_line --index 1 "      cleat open $OPEN_BP"
  # The end of input: the question, then the list on a row of its own (F3
  # of the check of round 3).
  run cmd_open < /dev/null
  assert_success
  assert_line --index 0 "    Open port $OPEN_BP of box \"main\" in your browser? [Y/n] "
  assert_line --index 1 '  ▸ Listening in box "main":'
  assert_line --index 2 "      cleat open $OPEN_BP"
  run _open_no_state "$OPEN_BP"
  assert_success
  # With --no-browser the question asks to forward. A y forwards.
  run cmd_open --no-browser <<< "y"
  assert_success
  assert_output --partial "    Forward port $OPEN_BP of box \"main\" to this machine? [Y/n] "
  _open_fwd_port "$OPEN_BP"
  # Its port forwarded, the box has no listener left to ask about.
  run cmd_open <<< ""
  assert_success
  assert_output "  ▸ Forwarded from box \"main\":
      http://localhost:$OPEN_HP → port $OPEN_BP"
}

@test "open: a forward of a port nothing listens on yet comes up and says so on one line (A1-51, N1 e)" {
  _open_box
  _open_box_port
  export OPEN_EXEC_PROC="$FX/open_proc/none"
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  assert_line --index 1 "http://localhost:$OPEN_HP"
  assert_line --index 5 "  ! Nothing listens on port $OPEN_BP in box \"main\" yet. It connects once it does."
  assert_equal "${#lines[@]}" 6
  run _open_echo_is "it-connects-once-it-does"
  assert_success
}

# Another running box <box> of the project of _open_box, with a session.
_open_more_box() {                       # <box>
  local cn
  cn="$(container_name_for "$(resolve_project "")" "$1")"
  mock_docker_inspect_field "$cn" "$_OPEN_INSPECT_FMT" "true|$OPEN_CID|$OPEN_T0|"
  mkdir -p "$CLEAT_RUN_DIR/$cn"
  : > "$CLEAT_RUN_DIR/$cn/.attached.$OPEN_SESS"
}

@test "open: eight opens of eight boxes at once against a cap of 3 make three forwards and refuse five (L2, K7 a, K20)" {
  local i pids="" pid rc ok=0 capped=0 n
  _open_box
  OPEN_BP="$(_open_free 12)"
  _open_srv 127.0.0.1 "$OPEN_BP"
  export OPEN_EXEC_PORT="$OPEN_BP"
  for i in 1 2 3 4 5 6 7 8; do _open_more_box "b$i"; done
  # Eight commands, each a process of its own as eight terminals are, each
  # with the cap set to 3 (the seam: the count runs in the command).
  sed 's/^set -euo pipefail$//' "$CLI" > "$TEST_TEMP/cli.sh"
  {
    printf 'source "%s/cli.sh"\n' "$TEST_TEMP"
    printf '_OPEN_SELF="%s"\n' "$CLI"
    printf '_OPEN_MAX_FORWARDS=3\n'
    printf 'cd "%s"\n' "$OPEN_PROJ"
    printf 'cmd_open --box "$1" --no-browser "$2"\n'
  } > "$TEST_TEMP/drive8.sh"
  for i in 1 2 3 4 5 6 7 8; do
    "$BASH" "$TEST_TEMP/drive8.sh" "b$i" "$OPEN_BP" > "$TEST_TEMP/o.$i" 2>&1 3>&- &
    pids="$pids $!"
  done
  # None hangs: every open has ended within 60 s.
  n=0
  for pid in $pids; do
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 600 ]; do
      sleep 0.1
      n=$((n + 1))
    done
    run kill -0 "$pid"
    assert_failure
    rc=0
    wait "$pid" || rc=$?
    case "$rc" in 0) ok=$((ok + 1)) ;; esac
  done
  assert_equal "$ok" 3
  run grep -l "^http://localhost:" "$TEST_TEMP"/o.*
  assert_equal "${#lines[@]}" 3
  run grep -lx "  ✖ 3 forwards are open on this machine, the most cleat allows." "$TEST_TEMP"/o.*
  assert_equal "${#lines[@]}" 5
  # Nothing else was printed: no line of a lock and no word of the shell.
  run cat "$TEST_TEMP"/o.*
  refute_output --partial "No such file"
  refute_output --partial "Another cleat open"
  _open_count_live
  assert_equal "$_OPEN_LIVE_N" 3
  run test -e "$CLEAT_RUN_DIR/.open/.lock"
  assert_failure
}

@test "open: a lock path that is a file or a link says the state cannot be kept and is left as it is (L5)" {
  local lock
  _open_box
  mkdir -p "$OPEN_RUN/forwards" "$TEST_TEMP/elsewhere"
  lock="$OPEN_RUN/forwards/.lock"
  printf 'planted\n' > "$lock"
  run cmd_open --no-browser 3000
  assert_failure
  assert_output "  ✖ cleat open cannot keep its state for box \"main\" on this machine."
  printf 'x\n' > "$OPEN_RUN/forwards/3000.fwd"
  run cmd_open --close 3000
  assert_failure
  assert_output "  ✖ cleat open cannot keep its state for box \"main\" on this machine."
  run cat "$lock"
  assert_output "planted"
  rm -f "$lock"
  ln -s "$TEST_TEMP/elsewhere" "$lock"
  run cmd_open --no-browser 3000
  assert_failure
  assert_output "  ✖ cleat open cannot keep its state for box \"main\" on this machine."
  run test -L "$lock"
  assert_success
  run ls -A "$TEST_TEMP/elsewhere"
  assert_output ""
  rm -f "$lock"
  # The lock of the host the same way.
  mkdir -p "$CLEAT_RUN_DIR/.open"
  printf 'planted\n' > "$CLEAT_RUN_DIR/.open/.lock"
  rm -f "$OPEN_RUN/forwards/3000.fwd"
  run cmd_open --no-browser 3000
  assert_failure
  assert_output "  ✖ cleat open cannot keep its state on this machine."
  run cat "$CLEAT_RUN_DIR/.open/.lock"
  assert_output "planted"
  run test -e "$lock"
  assert_failure
}

@test "open: a box without a usable /usr/bin/python3 is refused before anything starts (K3)" {
  _open_box
  export OPEN_EXEC_NOPY=1
  run cmd_open --no-browser 3000
  assert_failure
  assert_line --index 0 '  ✖ Box "main" has no usable /usr/bin/python3.'
  assert_line --index 1 "    cleat open needs it in the box."
  run _open_count probe
  assert_output "1"
  run test -e "$OPEN_RUN/logs/open.log"
  assert_failure
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: the answer of the open-time exec is read with a bound and as bytes, never echoed (L3, concept/41 rules 3 and 6)" {
  local raw
  _open_box
  # A NUL inside the answer: bash would drop it from a capture and warn.
  printf 'o\000k\nend\n' > "$TEST_TEMP/nul.raw"
  # Megabytes with no newline.
  python3 -c 'import sys; sys.stdout.write("ok" * (3 * 1024 * 1024))' > "$TEST_TEMP/big.raw"
  # An escape sequence. Then the answer with an escape after it.
  printf '\033]0;owned\007\033[2Jok\n' > "$TEST_TEMP/esc.raw"
  printf 'ok\033[31m\n' > "$TEST_TEMP/esc2.raw"
  # No end, a line after the end, a row with an escape inside the frame.
  printf 'ok\nok\n' > "$TEST_TEMP/two.raw"
  printf 'ok\nend\n0100007F 0BB8\n' > "$TEST_TEMP/after.raw"
  printf 'ok\n0100007F 0BB8\033[2J\nend\n' > "$TEST_TEMP/rowesc.raw"
  for raw in nul big esc esc2 two after rowesc; do
    export OPEN_EXEC_PROBE_RAW="$TEST_TEMP/$raw.raw"
    run cmd_open --no-browser 3000
    assert_failure
    assert_output "  ✖ Box \"main\" has no usable /usr/bin/python3.
    cleat open needs it in the box."
    run ls -A "$OPEN_RUN/forwards"
    assert_output ""
  done
  # The exact answer passes: the stand-in answers ok and end and the
  # forward starts.
  printf 'ok\nend\n' > "$TEST_TEMP/ok.raw"
  export OPEN_EXEC_PROBE_RAW="$TEST_TEMP/ok.raw"
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
}

@test "open: no usable python3 on this machine gives the lines of K19 (R-9)" {
  _open_box
  _open_host_python() { return 1; }
  _is_macos() { return 1; }
  run cmd_open 3000
  assert_failure
  assert_output "  ✖ cleat open needs python3 on this machine."
  _is_macos() { return 0; }
  run cmd_open 3000
  assert_line --index 0 "  ✖ cleat open needs python3 on this machine."
  assert_line --index 1 "    Install Apple's Command Line Tools:  xcode-select --install"
}

@test "open: the state reader tells live, dead, a reused pid, an unreadable argv, a link and a bad shape apart (A1-37, A1-38)" {
  local d n f
  _open_box
  n="$(printf '%032x' 501)"
  _open_fake_fwd "$OPEN_CN" 4001 "$n"
  f="$OPEN_RUN/forwards/4001.fwd"
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" live
  assert_equal "$_OPEN_F_HOST" 4001
  # The pid runs, its argv cannot be read.
  _open_argv_of() { _OPEN_ARGV=""; }
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" unknown
  unset -f _open_argv_of
  source_cli
  # The pid runs another program: reused.
  sed -i.bak "s/^nonce=.*/nonce=$(printf '%032x' 502)/" "$f"
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" dead
  # The pid is gone.
  sed -i.bak "s/^nonce=.*/nonce=$n/; s/^pid=.*/pid=99999999/" "$f"
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" dead
  # Values of the wrong shape.
  for bad in "s/^host_port=.*/host_port=80/" "s/^nonce=.*/nonce=xyz/" "s/^container=.*/container=abc/" \
    "s/^v=1/v=2/" "s/^families=.*/families=6/" "/^box=/d" "s/^started=.*/started=a b/"; do
    sed "$bad" "$f.bak" > "$f"
    _open_fwd_state "$f"
    assert_equal "$_OPEN_F_STATE" bad
  done
  # A link is never followed.
  cp "$f.bak" "$TEST_TEMP/real.fwd"
  rm -f "$f"
  ln -s "$TEST_TEMP/real.fwd" "$f"
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" bad
}

@test "open: a state whose pid belongs to another user reads dead and one whose owner cannot be read reads unknown (L10)" {
  local n f
  _open_box
  n="$(printf '%032x' 511)"
  _open_fake_fwd "$OPEN_CN" 4011 "$n"
  f="$OPEN_RUN/forwards/4011.fwd"
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" live
  _open_pid_uid() { _OPEN_UID=$((EUID + 1)); }
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" dead
  _open_pid_uid() { _OPEN_UID=""; }
  _open_fwd_state "$f"
  assert_equal "$_OPEN_F_STATE" unknown
}

@test "open: the owner of a pid is read from /proc and from ps alike (L10)" {
  _open_pid_uid "$$"
  assert_equal "$_OPEN_UID" "$EUID"
  _OPEN_PROC="$TEST_TEMP/no-proc"
  _open_pid_uid "$$"
  assert_equal "$_OPEN_UID" "$EUID"
  _open_pid_uid 99999999
  assert_equal "$_OPEN_UID" ""
  _OPEN_PROC=/proc
  _open_pid_uid 99999999
  assert_equal "$_OPEN_UID" ""
  # pid 1 belongs to root on every host this runs on. Run as root, it is
  # this user's and says nothing.
  if [ "$EUID" != 0 ]; then
    _open_pid_uid 1
    assert_equal "$_OPEN_UID" 0
  fi
}

# U1 of round 4: the cause of the flaky close beside an open in flight. A
# line read of /proc/<pid>/status that stops at Uid: left the rest of bash's
# buffer behind when the process ended under it. The next line read of the
# shell returned it: the owner of the lock read as Gid: and the lock stayed.
# Each process here ends while its owner is read again and again. A line
# read of another file follows every read. Only a race shows it: the rest
# stays where the process is reaped between the read of the status and the
# seek back. No stand-in of the status file does that (a fifo is read byte
# by byte, a plain file always takes the seek). Measured with the mutant
# (round M4 of v1.7.0): 0.30 of the processes showed it on bash 5.2 and 0.28
# on bash 3.2.57 on the machine of the rounds. 40 processes missed it once on
# an x86 runner, about 0.034 a process there. A miss stays under one in a
# million while a process shows it at 0.023 or more with 600 of them, a
# sixth of the rate where 241 would do on a host five times faster. About
# 14 s on that machine. Where no /proc gives the owner (a Mac) ps reads it,
# no buffer is left behind and 40 processes walk that path.
@test "open: the owner of a pid that ends while it is read leaves nothing for the next read of the shell (U1)" {
  local i=0 p n=0 bad=0 o k tries=40
  if [ -r "$_OPEN_PROC/$$/status" ]; then tries=600; fi
  printf 'pid 1 at 2\n' > "$TEST_TEMP/owner"
  while [ "$i" -lt "$tries" ]; do
    i=$((i + 1))
    sleep 0.02 &
    p=$!
    k=0
    # Until it is gone, or a zombie nobody reaps yet, at most 3000 reads.
    while [ "$k" -lt 3000 ] && kill -0 "$p" 2>/dev/null; do
      _open_pid_uid "$p"
      o=""
      { IFS= read -r o < "$TEST_TEMP/owner"; } 2>/dev/null || true
      if [ "$o" != "pid 1 at 2" ]; then bad=$((bad + 1)); fi
      n=$((n + 1))
      k=$((k + 1))
      if [ $((k % 100)) = 0 ] && _open_dead_or_zombie "$p"; then break; fi
    done
    kill -9 "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
    if [ "$bad" != 0 ]; then break; fi
  done
  assert_equal "$bad" 0
  # The owner was read while each process ran.
  run test "$n" -ge "$tries"
  assert_success
}

# U1 of round 4, the second cause: a lock let go between the look for a
# directory and the look for its owner read as a lock of another user. The
# close then said its state could not be kept. Here another process makes and
# removes the lock, holding it and leaving it free for a fraction of a
# millisecond each, while it is taken up to 5000 times. Only a race shows
# the mutant. Measured on the machine of the rounds (round M4 of v1.7.0):
# 0.022 of the takes refused on bash 5.2 and 0.042 on bash 3.2.57. At a
# fifth of the lower, as on a host five times faster, 3200 takes keep a
# miss under one in a million. 5000 keep it under one in a billion and
# take about 20 s there. The loop stops at the first refusal.
@test "open: a lock let go while it is looked at is never taken for one of another user (U1)" {
  local d="$TEST_TEMP/lk" i=0 rc got=0 held=0 refused=0 ch n
  mkdir -p "$d"
  python3 -I -S -c 'import os, sys, time
p = sys.argv[1]
open(sys.argv[2], "w").close()
end = time.monotonic() + float(sys.argv[3])
while time.monotonic() < end:
    try:
        os.mkdir(p)
    except OSError:
        time.sleep(0.0003)
        continue
    time.sleep(0.0003)
    try:
        os.rmdir(p)
    except OSError:
        pass
    time.sleep(0.0003)' "$d/.lock" "$d/churn.up" 120 &
  ch=$!
  echo "$ch" >> "$KILLS"
  run _open_poll 10 test -f "$d/churn.up"
  assert_success
  while [ "$i" -lt 5000 ]; do
    i=$((i + 1))
    rc=0
    _open_lock_take "$d/.lock" 0 || rc=$?
    case "$rc" in
      0)
        got=$((got + 1))
        # The churn makes the folder again at any moment. A path made again
        # under rm -rf makes it say "Is a directory" (GNU rm 9.1 to 9.7), so
        # it is tried again until the path is gone, at most 20 times.
        n=0
        until rm -rf "$d/.lock" 2>/dev/null || [ "$n" -ge 20 ]; do n=$((n + 1)); done ;;
      1) held=$((held + 1)) ;;
      *) refused=$((refused + 1)) ;;
    esac
    if [ "$refused" != 0 ]; then break; fi
  done
  kill "$ch" 2>/dev/null || true
  assert_equal "$refused" 0
  # The other process held the lock while it was looked at.
  run test "$held" -gt 0
  assert_success
}

@test "open: a reader that holds the lock removes old files of a nonce no state names and only those (K11)" {
  local d old young named
  _open_box
  d="$OPEN_RUN/forwards"
  mkdir -p "$d"
  old="$(printf '%032x' 601)"
  young="$(printf '%032x' 602)"
  named="$(printf '%032x' 603)"
  _open_fake_fwd "$OPEN_CN" 4002 "$named"
  : > "$d/$old.bound"
  : > "$d/$old.ready"
  : > "$d/$young.bound"
  : > "$d/$named.bound"
  touch -t 202001010000 "$d/$old.bound" "$d/$old.ready" "$d/$named.bound"
  _open_sweep_stale "$d"
  run test -e "$d/$old.bound"
  assert_failure
  run test -e "$d/$old.ready"
  assert_failure
  run test -e "$d/$young.bound"
  assert_success
  run test -e "$d/$named.bound"
  assert_success
}

@test "open: --close ends a forward with Docker down and calls no docker (A1-40, L-3)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  : > "$DOCKER_CALLS"
  DOCKER_EXIT_CODE=1 run cmd_open --close "$OPEN_BP"
  assert_success
  assert_output "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run cat "$DOCKER_CALLS"
  assert_output ""
  run _open_poll 3 _open_ended "$OPEN_BP"
  assert_success
  # Ended by its stop flag, not by the KILL at the close bound.
  run grep -c "end closed" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
  run cmd_open --close "$OPEN_BP"
  assert_success
  assert_output "  ▸ No forward of port $OPEN_BP is open for box \"main\"."
}

@test "open: a close beside an open in flight waits for its lock and ends the forward it made (L1)" {
  local one rc=0
  _open_box
  _open_box_port
  # The open-time exec answers after 2 s: the open holds the lock meanwhile.
  export OPEN_EXEC_PROBE_DELAY=2
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/one.out" 2>&1 ) &
  one=$!
  run _open_poll 10 test -d "$OPEN_RUN/forwards/.lock"
  assert_success
  run test -e "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_failure
  ( cmd_open --close "$OPEN_BP" ) > "$TEST_TEMP/close.out" 2>&1 || rc=$?
  assert_equal "$rc" 0
  wait "$one" || rc=$?
  assert_equal "$rc" 0
  OPEN_HP="$(sed -n 's|^http://localhost:||p' "$TEST_TEMP/one.out")"
  run cat "$TEST_TEMP/close.out"
  assert_output "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run cmd_open --close "$OPEN_BP"
  assert_output "  ▸ No forward of port $OPEN_BP is open for box \"main\"."
  run _open_poll 3 _open_refused 127.0.0.1
  assert_success
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: the tick ends a forward on its stop flag (A1-34)" {
  local n
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  n="$(sed -n 's/^nonce=//p' "$OPEN_RUN/forwards/$OPEN_BP.fwd")"
  printf 'closed\n' > "$OPEN_RUN/forwards/$n.stop"
  run _open_poll 4 _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end closed" "$OPEN_RUN/logs/open.log"
  assert_output "1"
}

@test "open: the tick ends a forward whose state is gone and writes nothing more (A1-34)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  rm -f "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  run _open_poll 4 _open_ended "$OPEN_BP"
  assert_success
  # The supervisor's lines begin [open <time>, the data plane's [open-relay.
  run grep -c '^\[open [0123456789].* end ' "$OPEN_RUN/logs/open.log"
  assert_output "0"
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: the tick ends a forward whose data plane was killed (A1-34)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  kill -9 "$OPEN_RPID"
  run _open_poll 4 _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end relay-died" "$OPEN_RUN/logs/open.log"
  assert_output "1"
}

@test "open: the tick ends a forward when the last session of its box ends (A1-34, L-3)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  kill -9 "$OPEN_SESS"
  run _open_poll 4 _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end session-ended" "$OPEN_RUN/logs/open.log"
  assert_output "1"
}

@test "open: a kill -9 of the supervisor ends the forward within a tick (K4)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  kill -9 "$OPEN_SUP"
  run _open_poll 4 _open_dead_or_zombie "$OPEN_RPID"
  assert_success
  run _open_refused 127.0.0.1
  assert_success
  # The state of a supervisor killed so stays for the next reader, which
  # reads it as dead (A1-38).
  _open_fwd_state "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_equal "$_OPEN_F_STATE" dead
  rm -f "$OPEN_RUN/forwards/$OPEN_BP.fwd"
}

@test "open: the backstop reads a stopped box, another start, a removed box and a gone engine while a fired bound ends nothing (A1-35, K9)" {
  use_docker_stub
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "true|$OPEN_T0"
  run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output ""
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "false|$OPEN_T0"
  run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output "box-stopped"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "true|2026-12-08T11:00:00Z"
  run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output "box-stopped"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output "box-removed"
  DOCKER_EXIT_CODE=1 run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output "engine-gone"
  _OPEN_INSPECT_SECS=1
  DOCKER_STUB_DELAY=3 run _open_backstop "$OPEN_CID" "$OPEN_T0"
  assert_output ""
}

_open_inspects_at_least() { [ "$(grep -c "inspect.*$OPEN_CID" "$DOCKER_CALLS")" -ge "$1" ]; }

@test "open: the backstop ends a forward whose box stopped and costs one inspect per 5 s and no exec while idle (L-4, Q-3)" {
  _open_box
  _open_box_port
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  : > "$DOCKER_CALLS"
  run _open_poll 12 _open_inspects_at_least 2
  assert_success
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
  run grep -c "docker inspect" "$DOCKER_CALLS"
  assert_output "2"
  rm -rf "$DOCKER_MOCK_DIR/inspect/$OPEN_CID" "$DOCKER_MOCK_DIR/inspect/.seq"
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "false|$OPEN_T0"
  run _open_poll 8 _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end box-stopped" "$OPEN_RUN/logs/open.log"
  assert_output "1"
}

@test "open: over 12 s an idle forward costs one inspect each interval and no exec (L11, Q-3)" {
  local n
  _open_box
  _open_box_port
  # The seam: the supervisor is a copy of the CLI whose interval of the
  # backstop is 2 s. Every other line is the CLI's own.
  sed 's/^_OPEN_INSPECT_EVERY_SECS=5$/_OPEN_INSPECT_EVERY_SECS=2/' "$CLI" > "$TEST_TEMP/cleat-every2"
  run grep -c '^_OPEN_INSPECT_EVERY_SECS=2$' "$TEST_TEMP/cleat-every2"
  assert_output "1"
  _OPEN_SELF="$TEST_TEMP/cleat-every2"
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  : > "$DOCKER_CALLS"
  # The window is the measure: twelve seconds of a forward nobody uses.
  sleep 12
  n="$(grep -c "inspect.*$OPEN_CID" "$DOCKER_CALLS")"
  run test "$n" -ge 4
  assert_success
  run test "$n" -le 7
  assert_success
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
  run grep -vc "inspect.*$OPEN_CID" "$DOCKER_CALLS"
  assert_output "0"
}

# What a process of the test holds, read from /proc where it exists and
# from lsof elsewhere (a Mac): its working directory, the targets of its
# descriptors, one a line.
_open_cwd_of() {
  if [ -d "/proc/$1" ]; then readlink "/proc/$1/cwd"; return 0; fi
  lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'
}
_open_fds_of() {
  local f
  if [ -d "/proc/$1/fd" ]; then
    for f in /proc/"$1"/fd/*; do readlink "$f" 2>/dev/null || true; done
    return 0
  fi
  lsof -p "$1" -Fn 2>/dev/null | sed -n 's/^n//p'
}
# The supervisor's own environment at its start, on every host, in
# $OPEN_SUP_ENV: its pid, PWD and DOCKER_CONTEXT (none where it is unset). A Mac
# hides the environment of a system binary from ps and the supervisor runs
# under /bin/bash there, so nothing outside can read it. The program the
# spawn starts is a script that writes the three down and then becomes the
# CLI under the same pid with the same words. Call it behind _open_box_port.
_open_note_env() {
  export OPEN_SUP_ENV="$TEST_TEMP/sup.env" OPEN_SUP_CLI="$CLI"
  rm -f "$OPEN_SUP_ENV"
  cat > "$TEST_TEMP/sup-start" << 'SH'
printf 'pid=%s\nPWD=%s\nDOCKER_CONTEXT=%s\n' "$$" "$PWD" "${DOCKER_CONTEXT-none}" > "$OPEN_SUP_ENV"
exec "$BASH" "$OPEN_SUP_CLI" "$@"
SH
  _OPEN_SELF="$TEST_TEMP/sup-start"
}

@test "open: the supervisor runs from / and holds no descriptor 3 to 9 of the command (L12, K15, A1-31)" {
  local pid
  _open_box
  _open_box_port
  _open_note_env
  # PWD in the environment, as a login shell has it, so a child sees it.
  export PWD
  run pwd -P
  assert_output "$(cd "$OPEN_PROJ" && pwd -P)"
  exec 4> "$TEST_TEMP/fdmark.4" 5> "$TEST_TEMP/fdmark.5" 6> "$TEST_TEMP/fdmark.6" \
    7> "$TEST_TEMP/fdmark.7" 8> "$TEST_TEMP/fdmark.8" 9> "$TEST_TEMP/fdmark.9"
  run cmd_open --no-browser "$OPEN_BP"
  exec 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-
  assert_success
  _open_fwd_port "$OPEN_BP"
  for pid in "$OPEN_SUP" "$OPEN_RPID"; do
    run _open_cwd_of "$pid"
    assert_output "/"
    run _open_fds_of "$pid"
    assert_success
    refute_output --partial "fdmark"
    refute_output --partial "$OPEN_PROJ"
  done
  # The command stands in the project folder here. The executed binary goes
  # to / at its start whatever folder it got, so only the environment shows
  # the spawn's own move: the supervisor was started with PWD=/ and no PWD
  # that names the project.
  run cat "$OPEN_SUP_ENV"
  assert_line "pid=$OPEN_SUP"
  assert_line "PWD=/"
}

@test "open: with no DOCKER_HOST the supervisor keeps the docker context in use when it started (L12, A1-30)" {
  _open_box
  _open_box_port
  _open_note_env
  _docker_context_name() { echo "ctx-of-the-test"; }
  unset DOCKER_CONTEXT
  DOCKER_HOST="" run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  run cat "$OPEN_SUP_ENV"
  assert_line "pid=$OPEN_SUP"
  assert_line "DOCKER_CONTEXT=ctx-of-the-test"
  run cmd_open --close "$OPEN_BP"
  assert_success
  rm -f "$OPEN_SUP_ENV"
  # With DOCKER_HOST set the context is not touched: DOCKER_HOST wins.
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  run cat "$OPEN_SUP_ENV"
  assert_line "pid=$OPEN_SUP"
  assert_line "DOCKER_CONTEXT=none"
}

@test "open: a forward writes nothing under a directory mounted into the box and no byte of its traffic (F-1, F-2)" {
  local marker="cookie-$RANDOM-$RANDOM" f
  _open_box
  _open_box_port
  mkdir -p "$OPEN_RUN/auth" "$OPEN_RUN/clip" "$OPEN_RUN/home" "$OPEN_RUN/hooks" "$OPEN_RUN/kit" "$OPEN_RUN/settings"
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
  run _open_echo_is "$marker"
  assert_success
  run cmd_open --close "$OPEN_BP"
  assert_success
  run find "$OPEN_RUN/auth" "$OPEN_RUN/clip" "$OPEN_RUN/home" "$OPEN_RUN/hooks" "$OPEN_RUN/kit" "$OPEN_RUN/settings" -mindepth 1
  assert_output ""
  run grep -rl "$marker" "$OPEN_RUN"
  assert_output ""
  run find "$OPEN_RUN" -mindepth 1 -maxdepth 1
  assert_line "$OPEN_RUN/forwards"
  assert_line "$OPEN_RUN/logs"
}

@test "open: cleat open 3000 works end to end in the real binary, the body fetched through the forward" {
  local hp
  _open_box
  _open_box_port
  run env PATH="$MOCK_BIN:$PATH" "$CLI" open --no-browser "$OPEN_BP"
  assert_success
  assert_line --index 1 "http://localhost:$((OPEN_BP + 1))"
  _open_fwd_port "$OPEN_BP"
  run _open_echo_is "real-binary"
  assert_success
  run env PATH="$MOCK_BIN:$PATH" "$CLI" open --close "$OPEN_BP"
  assert_success
  run _open_poll 3 _open_ended "$OPEN_BP"
  assert_success
}

# A supervisor that never answers: it writes its pid and sleeps.
_open_mute_supervisor() {
  printf '#!/bin/sh\necho "$$" > "%s/mute.pid"\nexec sleep 300\n' "$TEST_TEMP" > "$TEST_TEMP/mute"
  chmod +x "$TEST_TEMP/mute"
  _OPEN_SELF="$TEST_TEMP/mute"
}

_open_one_stop_is() {
  local f n=0 w=""
  for f in "$OPEN_RUN"/forwards/*.stop; do
    [ -f "$f" ] || continue
    n=$((n + 1))
    IFS= read -r w < "$f"
  done
  [ "$n" = 1 ] && [ "$w" = "$1" ]
}

@test "open: a forward that does not come up in time is told to stop before the lock goes (K10)" {
  _open_box
  _open_box_port
  _open_mute_supervisor
  _OPEN_READY_SECS=1
  run cmd_open --no-browser "$OPEN_BP"
  assert_failure
  assert_line --index 0 "  ✖ The forward did not come up in 1 seconds."
  assert_line --index 1 "    Its log: $OPEN_RUN/logs/open.log"
  run _open_poll 5 test -s "$TEST_TEMP/mute.pid"
  assert_success
  echo "$(cat "$TEST_TEMP/mute.pid")" >> "$KILLS"
  run _open_one_stop_is timeout
  assert_success
  run test -e "$OPEN_RUN/forwards/.lock"
  assert_failure
}

# Start the command in a driver that has SIGINT at its default, wait for
# the lock and the mute supervisor, then send <signal> and read the status.
# A job of a shell without job control starts with SIGINT ignored. A
# shell cannot trap what it was started ignoring. The driver gets it back.
_open_signal_wait() {                    # <signal>
  local drv rc=0
  rm -f "$TEST_TEMP/mute.pid"
  python3 -c 'import os, signal, sys
signal.signal(signal.SIGINT, signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])' "$BASH" "$TEST_TEMP/drive.sh" "$OPEN_BP" \
    > "$TEST_TEMP/drive.out" 2>&1 3>&- &
  drv=$!
  echo "$drv" >> "$KILLS"
  _open_poll 10 test -s "$TEST_TEMP/mute.pid" || return 90
  echo "$(cat "$TEST_TEMP/mute.pid")" >> "$KILLS"
  test -d "$OPEN_RUN/forwards/.lock" || return 91
  kill "-$1" "$drv"
  wait "$drv" || rc=$?
  return "$rc"
}

@test "open: Ctrl-C while the command waits tells the supervisor to stop, lets the lock go and exits 130 (A1-22, L13)" {
  _open_box
  _open_box_port
  _open_mute_supervisor
  sed 's/^set -euo pipefail$//' "$CLI" > "$TEST_TEMP/cli.sh"
  {
    printf 'source "%s/cli.sh"\n' "$TEST_TEMP"
    printf '_OPEN_SELF="%s"\n' "$_OPEN_SELF"
    printf 'cd "%s"\n' "$OPEN_PROJ"
    printf 'cmd_open --no-browser "$1"\n'
  } > "$TEST_TEMP/drive.sh"
  run _open_signal_wait INT
  assert_equal "$status" 130
  run _open_one_stop_is interrupted
  assert_success
  run test -e "$OPEN_RUN/forwards/.lock"
  assert_failure
  run test -e "$CLEAT_RUN_DIR/.open/.lock"
  assert_failure
  # TERM keeps the status of every other failure: 1.
  rm -f "$OPEN_RUN"/forwards/*.stop
  run _open_signal_wait TERM
  assert_equal "$status" 1
  run _open_one_stop_is interrupted
  assert_success
  run test -e "$OPEN_RUN/forwards/.lock"
  assert_failure
}

# ── round 2: the leftovers of the check of round 3 ──────────────────────────

@test "open: Ctrl-C while the box is asked exits 130 with the locks let go and no word about python3 (F4 of the check of round 3)" {
  local drv rc=0 f
  _open_box
  _open_box_port
  # The open-time exec answers after 3 s, so the command is in it.
  export OPEN_EXEC_PROBE_DELAY=3
  sed 's/^set -euo pipefail$//' "$CLI" > "$TEST_TEMP/cli.sh"
  {
    printf 'source "%s/cli.sh"\n' "$TEST_TEMP"
    printf '_OPEN_SELF="%s"\n' "$CLI"
    printf 'cd "%s"\n' "$OPEN_PROJ"
    printf 'cmd_open --no-browser "$1"\n'
  } > "$TEST_TEMP/drive.sh"
  # A group of its own with SIGINT at its default: Ctrl-C reaches every
  # process of the terminal's group, the command and its pipeline.
  python3 -c 'import os, signal, sys
os.setsid()
signal.signal(signal.SIGINT, signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])' "$BASH" "$TEST_TEMP/drive.sh" "$OPEN_BP" \
    > "$TEST_TEMP/drive.out" 2>&1 3>&- &
  drv=$!
  echo "$drv" >> "$KILLS"
  run _open_poll 10 _open_probe_running
  assert_success
  kill -INT -- "-$drv"
  wait "$drv" || rc=$?
  assert_equal "$rc" 130
  run cat "$TEST_TEMP/drive.out"
  refute_output --partial "python3"
  run test -e "$OPEN_RUN/forwards/.lock"
  assert_failure
  run test -e "$CLEAT_RUN_DIR/.open/.lock"
  assert_failure
  for f in "$OPEN_RUN"/forwards/.probe.*; do
    run test -e "$f"
    assert_failure
  done
  run _open_no_state "$OPEN_BP"
  assert_success
}

# True while a scratch file of the open-time exec stands in the forwards dir.
_open_probe_running() {
  local f
  for f in "$OPEN_RUN"/forwards/.probe.*; do
    [ -e "$f" ] && return 0
  done
  return 1
}

@test "open: a closer does not wait for a relay pid that now runs another program (F5 of the check of round 3)" {
  local pid d="$TEST_TEMP/fw" n t0
  n="$(printf '%032x' 77)"
  ( exec sleep 300 ) 3>&- > /dev/null 2>&1 &
  pid=$!
  echo "$pid" >> "$KILLS"
  : > "$d/$n.end"
  t0=$SECONDS
  _open_discard "$d" "" "$n" "$pid"
  run test $((SECONDS - t0)) -le 2
  assert_success
  # Not killed: it is no process of the forward.
  run kill -0 "$pid"
  assert_success
  run test -e "$d/$n.end"
  assert_failure
}

@test "open: the sweep of old files says nothing when a state cannot be read (found in round 3)" {
  [ "$(id -u)" != 0 ] || skip "this test runs as root, who reads a file of any mode"
  local d="$TEST_TEMP/fw"
  printf 'v=1\nnonce=%032x\n' 5 > "$d/3000.fwd"
  chmod 000 "$d/3000.fwd"
  run _open_sweep_stale "$d"
  chmod 600 "$d/3000.fwd"
  assert_success
  assert_output ""
}

# ── round 2: every command that ends a box ends its forwards (T2) ───────────
#
# A1-40, A1-41, K13, L-5. A docker on PATH before the stub notes each call
# made while a state of a forward still stood, so a test can hold that the
# forwards ended before the command's first docker call. It goes on PATH
# only once the forward is up, so the supervisor never runs it.

_open_watch_docker() {
  mkdir -p "$TEST_TEMP/watch"
  cat > "$TEST_TEMP/watch/docker" <<WATCH
#!/bin/sh
for f in "$CLEAT_RUN_DIR"/*/forwards/*.fwd; do
  if [ -e "\$f" ]; then echo "\$*" >> "$TEST_TEMP/docker-with-state"; fi
  break
done
exec "$MOCK_BIN/docker" "\$@"
WATCH
  chmod +x "$TEST_TEMP/watch/docker"
  rm -f "$TEST_TEMP/docker-with-state"
  PATH="$TEST_TEMP/watch:$PATH"
}

# A forward of box main up for the box port of _open_box_port, its pids and
# host port in OPEN_SUP, OPEN_RPID and OPEN_HP.
_open_up() {
  run cmd_open --no-browser "$OPEN_BP"
  assert_success
  _open_fwd_port "$OPEN_BP"
}

# The forward of _open_up ended by the stop flag <word>, before any docker
# call. The command printed its line.
_open_closed_by() {                      # <word>
  run _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end $1\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run test -e "$TEST_TEMP/docker-with-state"
  assert_failure
}

@test "open: cleat stop ends the forwards of its box before its first docker call, with Docker up and down (A1-41, L-5)" {
  _open_box
  _open_box_port
  _open_up
  _open_watch_docker
  mock_docker_ps "$OPEN_CN"
  run cmd_stop
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_line --index 1 --partial "Session ended. Resume with:"
  _open_closed_by stop
  : > "$OPEN_RUN/logs/open.log"
  _open_up
  rm -f "$TEST_TEMP/docker-with-state"
  DOCKER_EXIT_CODE=1 run cmd_stop
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  _open_closed_by stop
}

@test "open: cleat rm ends the forwards of its box before its first docker call, with Docker up and down (A1-41, L-5)" {
  _open_box
  _open_box_port
  _open_up
  _open_watch_docker
  DOCKER_EXIT_CODE=1 run cmd_rm
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_line --index 1 --partial "No container to remove."
  _open_closed_by rm
  : > "$OPEN_RUN/logs/open.log"
  _open_up
  rm -f "$TEST_TEMP/docker-with-state"
  mock_docker_ps "$OPEN_CN"
  mock_docker_ps_a "$OPEN_CN"
  run cmd_rm
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run _open_dead_or_zombie "$OPEN_SUP"
  assert_success
  run _open_refused 127.0.0.1
  assert_success
  run test -e "$TEST_TEMP/docker-with-state"
  assert_failure
}

@test "open: cleat stop-all ends every forward of this machine before its first docker call, with Docker up and down (A1-41, L-5)" {
  local sup2 rpid2 hp2 f2
  _open_box
  _open_box_port
  _open_up
  # A forward of a second box, of a project Docker no longer lists.
  _open_more_box dev
  run cmd_open --box dev --no-browser "$OPEN_BP"
  assert_success
  f2="$CLEAT_RUN_DIR/$(container_name_for "$(resolve_project "")" dev)/forwards/$OPEN_BP.fwd"
  sup2="$(sed -n 's/^pid=//p' "$f2")"
  rpid2="$(sed -n 's/^relay_pid=//p' "$f2")"
  hp2="$(sed -n 's/^host_port=//p' "$f2")"
  _open_watch_docker
  printf '%s\n' "$OPEN_CN" > "$DOCKER_MOCK_DIR/ps_a_output"
  run cmd_stop_all
  assert_success
  assert_line --index 0 --partial "Stopping all Cleat containers..."
  assert_output --partial "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_output --partial "  ✔ Closed http://localhost:$hp2 → port $OPEN_BP of box \"dev\"."
  _open_closed_by stop-all
  run _open_dead_or_zombie "$sup2"
  assert_success
  run _open_dead_or_zombie "$rpid2"
  assert_success
  run test -e "$f2"
  assert_failure
  : > "$OPEN_RUN/logs/open.log"
  _open_up
  rm -f "$TEST_TEMP/docker-with-state"
  DOCKER_EXIT_CODE=1 run cmd_stop_all
  assert_success
  assert_line --index 1 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  _open_closed_by stop-all
}

@test "open: cleat clean ends every forward with Docker up and with Docker down, where it removes nothing (A1-41, L-5)" {
  _open_box
  _open_box_port
  _open_up
  _open_watch_docker
  # With Docker up clean reaches the forwards through cmd_stop_all, after
  # it asked Docker whether it runs.
  run cmd_clean
  assert_output --partial "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  rm -f "$TEST_TEMP/docker-with-state"
  _open_ended_by_flag
  _open_rebox
  _open_up
  rm -f "$TEST_TEMP/docker-with-state"
  DOCKER_EXIT_CODE=1 run cmd_clean
  assert_failure
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_line --index 1 --partial "Docker is not running, so cleat cannot tell which boxes still exist."
  # Its one docker call before the forwards ended asked whether Docker runs.
  run grep -c . "$TEST_TEMP/docker-with-state"
  assert_output "1"
  run grep -c '^info' "$TEST_TEMP/docker-with-state"
  assert_output "1"
  rm -f "$TEST_TEMP/docker-with-state"
  _open_closed_by stop-all
}

@test "open: cleat nuke ends every forward after its question and before it removes anything, with Docker up and down (A1-41, L-5)" {
  _open_box
  _open_box_port
  _open_up
  _open_watch_docker
  run cmd_nuke <<< "no"
  assert_output --partial "Aborted."
  run test -f "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_success
  rm -f "$TEST_TEMP/docker-with-state"
  DOCKER_EXIT_CODE=1 run cmd_nuke <<< "nuke"
  assert_output --partial "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  _open_ended_by_flag
  _open_rebox
  _open_up
  rm -f "$TEST_TEMP/docker-with-state"
  run cmd_nuke <<< "nuke"
  assert_output --partial "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  _open_ended_by_flag
}

# As _open_closed_by for a command that wipes the run dir, the log with it:
# the processes of the forward are gone and its port refuses.
_open_ended_by_flag() {
  run _open_dead_or_zombie "$OPEN_SUP"
  assert_success
  run _open_dead_or_zombie "$OPEN_RPID"
  assert_success
  run _open_refused 127.0.0.1
  assert_success
  run test -e "$TEST_TEMP/docker-with-state"
  assert_failure
}

# Milliseconds by the clock of this host, in the form of trust.bats: bash 5
# has EPOCHREALTIME, the /bin/bash 3.2 of a Mac has perl, python3 else.
_open_ms() {
  local t
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    t="${EPOCHREALTIME/[.,]/}"
    printf '%s' "${t:0:$(( ${#t} - 3 ))}"
  elif command -v perl > /dev/null 2>&1; then
    perl -MTime::HiRes=time -e 'printf "%d", time * 1000'
  else
    python3 -c 'import time; print(int(time.time() * 1000))'
  fi
}

# A line of numbers into the file LIN_TIMES names, when it names one, as the
# tests of cost in trust.bats write theirs: a run of CI prints the file.
_open_times() {                          # <words>...
  [ -n "${LIN_TIMES:-}" ] || return 0
  printf '%s %s\n' "${BASH_VERSION%%(*}" "$*" >> "$LIN_TIMES"
}

# <count> fake forwards that never answer their flags (box ports 5001 on,
# nonces from <base> on), then cmd_stop. Its milliseconds into OPEN_MS, the
# pids of the forwards into OPEN_FAKES.
_open_stop_fakes() {                     # <count> <base>
  local i=1 t0
  OPEN_FAKES=""
  while [ "$i" -le "$1" ]; do
    _open_fake_fwd "$OPEN_CN" "500$i" "$(printf '%032x' $(($2 + i)))"
    OPEN_FAKES="$OPEN_FAKES $(sed -n 's/^pid=//p' "$OPEN_RUN/forwards/500$i.fwd")"
    i=$((i + 1))
  done
  mock_docker_ps "$OPEN_CN"
  t0="$(_open_ms)"
  run cmd_stop
  OPEN_MS=$(( $(_open_ms) - t0 ))
}

@test "open: a stop with forwards that never answer their flags waits the close bound once for all, then kills them (K13, A1-40)" {
  local one two p
  _open_box
  _OPEN_CLOSE_SECS=4
  # The product counts its wait in polls of 0.1 s, so a bound of 4 s lasts
  # longer where a poll costs more (6 to 7 s on a macOS runner). The stop
  # of one forward is the measure of that wait on this host.
  _open_stop_fakes 1 610
  one="$OPEN_MS"
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:5001 → port 5001 of box \"main\"."
  for p in $OPEN_FAKES; do
    run _open_poll 2 _open_dead_or_zombie "$p"
    assert_success
  done
  _open_stop_fakes 2 620
  two="$OPEN_MS"
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:5001 → port 5001 of box \"main\"."
  assert_line --index 1 "  ✔ Closed http://localhost:5002 → port 5002 of box \"main\"."
  _open_times "open-close-together one $one two $two"
  # One wait for both: two may take a quarter more than one and a second.
  # One wait a forward takes twice one. Here (a second of the product lasts
  # a second) one takes about 4 s, two may take 6 and one wait a forward
  # takes 8, a third over. On a host where it lasts 1.6 s (the macOS runner
  # of the probes) one takes 6.4 s, two may take 9 and one wait a forward
  # takes 12.8, two fifths over.
  run test "$two" -le $(( one + one / 4 + 1000 ))
  assert_success
  for p in $OPEN_FAKES; do
    run _open_poll 2 _open_dead_or_zombie "$p"
    assert_success
  done
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

# The control loop of the live forward of box port $1 into OPEN_LOOP, from
# the pid it wrote.
_open_loop_of() {
  local n
  n="$(sed -n 's/^nonce=//p' "$OPEN_RUN/forwards/$1.fwd")"
  _open_poll 5 test -s "$OPEN_RUN/forwards/$n.loop" || true
  OPEN_LOOP="$(cat "$OPEN_RUN/forwards/$n.loop" 2>/dev/null)"
  echo "$OPEN_LOOP" >> "$KILLS"
}

# True when pid $2 runs the loop of the forward of box port $1: the argv of
# its supervisor under a pid of its own.
_open_is_loop() {
  local n
  n="$(sed -n 's/^nonce=//p' "$OPEN_RUN/forwards/$1.fwd")"
  _open_pid_ok "$2" || return 1
  [ "$2" != "$OPEN_SUP" ] || return 1
  _open_argv_of "$2"
  case "$_OPEN_ARGV" in *" __open-relay $n "*) return 0 ;; esac
  return 1
}

@test "open: a closer ends the control loop of a forward with its supervisor and its data plane (F5 of the check of round 2)" {
  _open_box
  _open_box_port
  _OPEN_CLOSE_SECS=1
  # --close: a loop a hand stopped is gone when the close returns.
  _open_up
  _open_loop_of "$OPEN_BP"
  run _open_is_loop "$OPEN_BP" "$OPEN_LOOP"
  assert_success
  kill -STOP "$OPEN_LOOP"
  run cmd_open --close "$OPEN_BP"
  assert_success
  assert_output "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run _open_poll 2 _open_dead_or_zombie "$OPEN_LOOP"
  assert_success
  run _open_dead_or_zombie "$OPEN_SUP"
  assert_success
  run _open_poll 15 _open_dead_or_zombie "$OPEN_RPID"
  assert_success
  # cleat stop: the same.
  _open_up
  _open_loop_of "$OPEN_BP"
  run _open_is_loop "$OPEN_BP" "$OPEN_LOOP"
  assert_success
  kill -STOP "$OPEN_LOOP"
  mock_docker_ps "$OPEN_CN"
  run cmd_stop
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run _open_poll 2 _open_dead_or_zombie "$OPEN_LOOP"
  assert_success
  run _open_dead_or_zombie "$OPEN_SUP"
  assert_success
  run _open_poll 15 _open_dead_or_zombie "$OPEN_RPID"
  assert_success
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

# True when $1 connections reached their docker client: the execs recorded
# that are no open-time probe.
_open_conn_execs() { [ $(($(_open_count exec) - $(_open_count probe))) -ge "$1" ]; }

@test "open: a closer that keeps the box running leaves no docker client of an in-box half that ignores the end of its stdin (R-7, M1 of check s4a)" {
  local i t0
  _open_box
  _open_box_port
  # The box's python3 writes its C, reads its stdin to the end and then
  # never ends. Only the kill of the data plane after its kill grace ends
  # its docker client. The bounds are the product's own.
  export OPEN_EXEC_MODE=hostile
  _open_up
  # Each client is a pid of its own under -I -S -c, so the teardown ends it.
  for i in 1 2 3; do
    ( exec python3 -I -S -c 'import socket, sys, time
c = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
time.sleep(60)' "$OPEN_HP" ) > /dev/null 2>&1 < /dev/null 3>&- &
    echo "$!" >> "$KILLS"
  done
  run _open_poll 10 _open_conn_execs 3
  assert_success
  t0=$SECONDS
  run cmd_open --close --all
  t0=$((SECONDS - t0))
  assert_success
  assert_output "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  # The 6 s above the bound are for a slow host, as in the stop of forwards
  # that never answer their flags.
  run test "$t0" -le $((_OPEN_CLOSE_SECS + 6))
  assert_success
  # The data plane ended by itself after its kill grace, not by the TERM of
  # a closer that ran out of its bound first.
  run grep -c "end lifeline\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run _open_poll 3 _open_none_left
  assert_success
}

@test "open: a closer past its bound while the control loop has not seen the stop flag leaves no docker client of a hostile in-box half (R-7, M3 of check s4a round 1)" {
  local i nonce lp
  _open_box
  _open_box_port
  export OPEN_EXEC_MODE=hostile
  _open_up
  for i in 1 2 3; do
    ( exec python3 -I -S -c 'import socket, sys, time
c = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
time.sleep(60)' "$OPEN_HP" ) > /dev/null 2>&1 < /dev/null 3>&- &
    echo "$!" >> "$KILLS"
  done
  run _open_poll 10 _open_conn_execs 3
  assert_success
  # The loop stands still, as it does inside a backstop of an engine that
  # does not answer: the lifeline stays open past the bound of the closer.
  nonce="$(sed -n 's/^nonce=//p' "$OPEN_RUN/forwards/$OPEN_BP.fwd")"
  run _open_poll 10 test -s "$OPEN_RUN/forwards/$nonce.loop"
  assert_success
  lp="$(cat "$OPEN_RUN/forwards/$nonce.loop")"
  kill -STOP "$lp"
  _OPEN_CLOSE_SECS=2
  run cmd_open --close --all
  assert_success
  assert_output "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  run grep -c "end term\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run _open_poll 3 _open_none_left
  assert_success
  run kill -0 "$lp"
  assert_failure
}

@test "open: cleat stop beside an open in flight waits for the lock of the box and closes and names the forward it made (F8 of the check of round 2)" {
  local one rc=0
  _open_box
  _open_box_port
  # The open-time exec answers after 2 s: the open holds the lock meanwhile.
  # The bound of the stop's wait for the lock is wide, so a loaded machine
  # cannot make the open outlast it.
  export OPEN_EXEC_PROBE_DELAY=2
  _OPEN_CLOSE_SECS=30
  ( cmd_open --no-browser "$OPEN_BP" > "$TEST_TEMP/one.out" 2>&1 ) &
  one=$!
  run _open_poll 10 test -d "$OPEN_RUN/forwards/.lock"
  assert_success
  run test -e "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_failure
  mock_docker_ps "$OPEN_CN"
  run cmd_stop
  assert_success
  wait "$one" || rc=$?
  assert_equal "$rc" 0
  OPEN_HP="$(sed -n 's|^http://localhost:||p' "$TEST_TEMP/one.out")"
  assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_line --index 1 --partial "Session ended. Resume with:"
  run grep -c "end stop\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  # Closed and named by the stop: no state, no tombstone, no lock left.
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: cleat stop and rm with no lock to be had go on as before and wait for it no longer than the close bound (F8 of the check of round 2)" {
  local t0 w free held owner verb
  _open_box
  _open_box_port
  _OPEN_CLOSE_SECS=4
  owner="pid $OPEN_SESS at $(date +%s)"
  for verb in cmd_stop cmd_rm; do
    _open_up
    if [ -z "${w:-}" ]; then
      # The product's own wait for a held lock at the bound the verb hands
      # it, on this host: it counts polls of 0.1 s, so a slow poll makes it
      # longer (10 to 11 s for a bound of 6 on a macOS runner).
      mkdir "$OPEN_RUN/forwards/.lock"
      echo "$owner" > "$OPEN_RUN/forwards/.lock/owner"
      t0="$(_open_ms)"
      run _open_lock_take "$OPEN_RUN/forwards/.lock" "$_OPEN_CLOSE_SECS"
      w=$(( $(_open_ms) - t0 ))
      assert_failure 1
      rm -rf "$OPEN_RUN/forwards/.lock"
    fi
    # The verb with the lock free.
    mock_docker_ps "$OPEN_CN"
    t0="$(_open_ms)"
    run "$verb"
    free=$(( $(_open_ms) - t0 ))
    assert_success
    assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
    # The verb with a lock held by a live pid of this user that never lets go.
    _open_up
    mkdir "$OPEN_RUN/forwards/.lock"
    echo "$owner" > "$OPEN_RUN/forwards/.lock/owner"
    mock_docker_ps "$OPEN_CN"
    t0="$(_open_ms)"
    run "$verb"
    held=$(( $(_open_ms) - t0 ))
    assert_success
    assert_line --index 0 "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
    _open_times "open-stop-lock $verb wait $w free $free held $held"
    # The verb free, the wait, a quarter of it and a second. Here (a second
    # of the product lasts a second) the wait takes about 4 s, so held may
    # take 6 s over free. A wait of twice the bound is 8 s over (a third
    # more) and the open's own lock wait (_OPEN_LOCK_WAIT_SECS, 10 s) 10 s
    # over (two thirds more). Where a second lasts 1.6 s (the macOS runner
    # of the probes): the wait 6.4 s, held may take 9 s over, twice the
    # bound is 12.8 s over (two fifths more) and the lock wait of an open
    # 16 s (three quarters more).
    run test "$held" -le $(( free + w + w / 4 + 1000 ))
    assert_success
    # The lock of another is left as it was.
    run cat "$OPEN_RUN/forwards/.lock/owner"
    assert_output "$owner"
    rm -rf "$OPEN_RUN/forwards/.lock"
  done
}

@test "open: a command that ends boxes names three forwards and then how many more" {
  local i
  _open_box
  _OPEN_CLOSE_SECS=1
  for i in 1 2 3 4 5; do
    _open_fake_fwd "$OPEN_CN" "500$i" "$(printf '%032x' $((610 + i)))"
  done
  DOCKER_EXIT_CODE=1 run cmd_stop
  assert_success
  assert_line --index 0 "  ✔ Closed http://localhost:5001 → port 5001 of box \"main\"."
  assert_line --index 2 "  ✔ Closed http://localhost:5003 → port 5003 of box \"main\"."
  assert_line --index 3 "    and 2 more."
  assert_line --index 4 --partial "Container not running."
}

# The run dir of the box of _open_box again, with its session, after a
# command wiped it.
_open_rebox() {
  mkdir -p "$OPEN_RUN"
  : > "$OPEN_RUN/.attached.$OPEN_SESS"
}

# ── round 2: the last session closes the forwards (T3) ──────────────────────
#
# A1-42 as K13 changed it, L-3, L-9, P-5. The session is exec_claude or
# cmd_shell of this test's shell. Its docker exec -it answers at once with
# status 0. The forward's own execs went to open_exec when it came up.

# Every docker exec of a session after the forward is up: the session's
# exec -it ends 0, the rest answer nothing, as the stub does by default.
_open_session_execs() {
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/session-execs"
  chmod +x "$TEST_TEMP/session-execs"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/session-execs"
}

# The forward of _open_up with this test's shell as the one session of the
# box: its marker stands before the marker of the stand-in session goes, so
# the forward never sees the box without a session.
_open_this_shell_holds() {
  : > "$OPEN_RUN/.attached.$$"
  rm -f "$OPEN_RUN/.attached.$OPEN_SESS"
}

@test "open: the last session that ends closes the forwards after its own end lines and they are gone at once (A1-42, K13, L-3, P-5)" {
  local n
  _open_box
  _open_box_port
  _open_up
  _open_this_shell_holds
  _open_session_execs
  # The last of the session's own end lines (F2 of the check of round 2).
  _maybe_report_host_global_config_appeared() { echo "OWN END LINE"; }
  run exec_claude "$OPEN_CN" --dangerously-skip-permissions
  assert_success
  n=${#lines[@]}
  assert_line --index $((n - 3)) --partial "✔ Session ended"
  assert_line --index $((n - 2)) "OWN END LINE"
  assert_line --index $((n - 1)) "  ▸ Closed http://localhost:$OPEN_HP → port $OPEN_BP with the session."
  # The command returned after the end: nothing of the forward is left.
  run _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end session-closed\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run test -e "$OPEN_RUN/.attached.$$"
  assert_failure
}

@test "open: a session that ends while another runs in the box leaves the forward up and says nothing (L-9)" {
  _open_box
  _open_box_port
  _open_up
  : > "$OPEN_RUN/.attached.$$"
  _open_session_execs
  run exec_claude "$OPEN_CN" --dangerously-skip-permissions
  assert_success
  refute_output --partial "Closed"
  run _open_echo_is "still-up"
  assert_success
  mock_docker_ps "$OPEN_CN"
  run cmd_shell
  assert_success
  refute_output --partial "Closed"
  run test -f "$OPEN_RUN/forwards/$OPEN_BP.fwd"
  assert_success
  run ls "$OPEN_RUN"/forwards/*.stop
  assert_failure
  run _open_echo_is "still-up-after-the-shell"
  assert_success
}

@test "open: the end of a cleat shell writes the stop flags before its account harvest and its line after its own end lines (A1-42)" {
  local n
  _open_box
  _open_box_port
  _open_up
  mock_docker_ps "$OPEN_CN"
  _open_this_shell_holds
  _open_session_execs
  _account_sync_out() {
    ls "$OPEN_RUN"/forwards/*.stop > "$TEST_TEMP/at-harvest" 2>/dev/null || true
    return 0
  }
  _maybe_report_hook_drops() { echo "OWN END LINE"; }
  run cmd_shell
  assert_success
  n=${#lines[@]}
  assert_line --index $((n - 2)) "OWN END LINE"
  assert_line --index $((n - 1)) "  ▸ Closed http://localhost:$OPEN_HP → port $OPEN_BP with the session."
  run grep -c '\.stop$' "$TEST_TEMP/at-harvest"
  assert_output "1"
  run _open_ended "$OPEN_BP"
  assert_success
}

# ── round 2: an end nobody printed is told once (T4) ────────────────────────
#
# A1-43, P-5, L-4. The supervisor leaves <box port>.ended. The next cleat
# open, cleat status or session verb of the box prints one line from fixed
# words and removes it.

_open_has_tomb() { [ -f "$OPEN_RUN/forwards/$OPEN_BP.ended" ]; }

@test "open: the last session killed leaves a tombstone that the next command tells once in fixed words (A1-43, P-5)" {
  _open_box
  _open_box_port
  _open_up
  kill -9 "$OPEN_SESS"
  run _open_poll 5 _open_has_tomb
  assert_success
  run _open_poll 5 _open_ended "$OPEN_BP"
  assert_success
  run cmd_open --close "$OPEN_BP"
  assert_success
  assert_line --index 0 "  ! Forward http://localhost:$OPEN_HP of box \"main\" ended with its last session."
  assert_line --index 1 "  ▸ No forward of port $OPEN_BP is open for box \"main\"."
  # Once.
  run cmd_open --close "$OPEN_BP"
  assert_output "  ▸ No forward of port $OPEN_BP is open for box \"main\"."
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: a relay that died and a box that stopped each leave their tombstone, told by cleat status and by a session verb (A1-43, L-4)" {
  _open_box
  _open_box_port
  _open_up
  kill -9 "$OPEN_RPID"
  run _open_poll 5 _open_has_tomb
  assert_success
  run _open_poll 5 _open_ended "$OPEN_BP"
  assert_success
  mock_docker_ps "$OPEN_CN"
  run cmd_status
  assert_line --index 0 "  ! Forward http://localhost:$OPEN_HP of box \"main\" ended: its relay stopped."
  run _open_has_tomb
  assert_failure
  # The box stops by another hand: the backstop sees it.
  _open_up
  _OPEN_INSPECT_EVERY_SECS=1
  mock_docker_inspect_field "$OPEN_CID" "$OPEN_BACKSTOP_FMT" "false|$OPEN_T0"
  run _open_poll 10 _open_has_tomb
  assert_success
  run _open_poll 5 _open_ended "$OPEN_BP"
  assert_success
  : > "$OPEN_RUN/.attached.$$"
  _open_session_execs
  run cmd_shell
  assert_line --index 0 "  ! Forward http://localhost:$OPEN_HP of box \"main\" ended: the box stopped."
  run _open_has_tomb
  assert_failure
}

@test "open: each reason of a tombstone has its line and a tombstone of any other shape prints nothing of it (A1-43)" {
  local d r
  _open_box
  d="$OPEN_RUN/forwards"
  mkdir -p "$d"
  printf 'reason=box-removed host_port=3001 box_port=3000 box=main at=1\n' > "$d/3000.ended"
  printf 'reason=engine-gone host_port=4001 box_port=4000 box=main at=1\n' > "$d/4000.ended"
  run cmd_open --close 9
  assert_line --index 0 '  ! Forward http://localhost:3001 of box "main" ended: the box was removed.'
  assert_line --index 1 '  ! Forward http://localhost:4001 of box "main" ended: Docker went away.'
  # Hostile shapes: an escape, an unknown reason, a low or a long port, a
  # box of another shape, two lines, a NUL, more than 256 bytes, a link, a
  # directory, a key named twice.
  printf 'reason=box-stopped host_port=3001 box_port=3000 box=main at=1 \033]0;x\007\n' > "$d/1.ended"
  printf 'reason=evil host_port=3001 box_port=3000 box=main at=1\n' > "$d/2.ended"
  printf 'reason=box-stopped host_port=80 box_port=3000 box=main at=1\n' > "$d/3.ended"
  printf 'reason=box-stopped host_port=123456 box_port=3000 box=main at=1\n' > "$d/4.ended"
  printf 'reason=box-stopped host_port=3001 box_port=3000 box=Main at=1\n' > "$d/5.ended"
  printf 'reason=box-stopped host_port=3001 box_port=3000 box=main at=1\nreason=box-stopped\n' > "$d/6.ended"
  printf 'reason=box-stopped host_port=3001 box_port=3000 box=main\000 at=1\n' > "$d/7.ended"
  { printf 'reason=box-stopped host_port=3001 box_port=3000 box=main at=1'; printf ' %0300d' 0; printf '\n'; } > "$d/8.ended"
  printf 'reason=box-stopped host_port=3001 box_port=3000 box=main at=1\n' > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$d/9.ended"
  mkdir "$d/10.ended"
  # A key named twice (F4 of the check of round 2): the box, the reason.
  printf 'reason=box-stopped host_port=4003 box_port=3003 box=main at=1 box=evil\n' > "$d/11.ended"
  printf 'reason=box-stopped host_port=4004 box_port=3004 box=main at=1 reason=engine-gone\n' > "$d/12.ended"
  run cmd_open --close 9
  assert_output '  ▸ No forward of port 9 is open for box "main".'
  run ls -A "$d"
  assert_output "10.ended"
  run test -f "$TEST_TEMP/elsewhere"
  assert_success
}

# The control loop of a forward run by itself in this test's shell, its
# data plane stood in for by a sleep (F3 of the check of round 2). The
# session check is _box_has_attached_session, which each test writes. Sets
# OPEN_LD (the forwards dir) and OPEN_LN (the nonce).
_open_loop_alone() {
  local cn="cleat-loop-0123abcd" rp
  OPEN_LD="$CLEAT_RUN_DIR/$cn/forwards"
  OPEN_LN="$(printf '%032x' 977)"
  mkdir -p "$OPEN_LD"
  ( exec sleep 300 ) 3>&- > /dev/null 2>&1 &
  rp=$!
  echo "$rp" >> "$KILLS"
  printf 'bound 40000 4,6 %s\n' "$rp" > "$OPEN_LD/$OPEN_LN.bound"
  ( _open_control_loop "$OPEN_LN" "$cn" main 3000 "$OPEN_CID" "$OPEN_T0" "$OPEN_LD" ) \
    > /dev/null 2> "$TEST_TEMP/loop.log"
}

# The count of the session checks of the loop, in a file: the loop is a
# subshell.
_open_loop_checks() {
  local n=0
  n="$(cat "$TEST_TEMP/sess.n" 2>/dev/null || echo 0)"
  n=$((n + 1))
  echo "$n" > "$TEST_TEMP/sess.n"
  return "$n"
}

@test "open: no tombstone where the last session's stop flag came after the loop found no session (F3 of the check of round 2)" {
  # The first check is the one before the forward is up, the second the
  # tick's. At the second the session is gone and its own end writes the
  # stop flag at that moment, after the loop looked for it.
  _box_has_attached_session() {
    _open_loop_checks
    if [ "$?" -lt 2 ]; then return 0; fi
    printf 'session-closed\n' > "$OPEN_LD/$OPEN_LN.stop"
    return 1
  }
  _open_loop_alone
  run grep -c "end session-ended" "$TEST_TEMP/loop.log"
  assert_output "1"
  run test -f "$OPEN_LD/3000.fwd"
  assert_success
  run test -e "$OPEN_LD/3000.ended"
  assert_failure
}

@test "open: no tombstone for a forward whose session went before it was up (F3 of the check of round 2)" {
  _box_has_attached_session() { return 1; }
  _open_loop_alone
  run cat "$OPEN_LD/$OPEN_LN.ready"
  assert_output "fail session"
  run test -e "$OPEN_LD/3000.fwd"
  assert_failure
  run test -e "$OPEN_LD/3000.ended"
  assert_failure
}

@test "open: a reader that finds a state dead cleans it and leaves the tombstone of a relay that died (A1-43, A1-38)" {
  local n
  _open_box
  n="$(printf '%032x' 701)"
  _open_fake_fwd "$OPEN_CN" 5173 "$n"
  kill -9 "$(sed -n 's/^pid=//p' "$OPEN_RUN/forwards/5173.fwd")"
  _open_poll 5 _open_gone "$(sed -n 's/^pid=//p' "$OPEN_RUN/forwards/5173.fwd")"
  : > "$OPEN_RUN/forwards/$n.stop"
  run cmd_status
  assert_line --index 0 '  ! Forward http://localhost:5173 of box "main" ended: its relay stopped.'
  run ls -A "$OPEN_RUN/forwards"
  assert_output ""
}

@test "open: a supervisor whose forwards dir was wiped never makes it again (A1-43)" {
  _open_box
  _open_box_port
  _open_up
  rm -rf "$OPEN_RUN/forwards"
  kill -9 "$OPEN_SESS"
  run _open_poll 5 _open_dead_or_zombie "$OPEN_SUP"
  assert_success
  run _open_poll 10 _open_dead_or_zombie "$OPEN_RPID"
  assert_success
  run test -e "$OPEN_RUN/forwards"
  assert_failure
}

# ── round 2: --list, --close --all and the rows of cleat status (T6) ───────
#
# A1-47, L-10, I-4, O-7. Host state only, so each works with Docker down and
# makes no docker call.

@test "open: --list shows the live forwards of every box of the project with Docker down and calls no docker (A1-47, L-10)" {
  local dev
  _open_box
  run cmd_open --list
  assert_success
  assert_output "  ▸ No forward is open for this project."
  dev="$(container_name_for "$(resolve_project "")" dev)"
  _open_fake_fwd "$OPEN_CN" 5173 "$(printf '%032x' 801)"
  _open_fake_fwd "$OPEN_CN" 3000 "$(printf '%032x' 802)"
  _open_fake_fwd "$dev" 8000 "$(printf '%032x' 803)"
  sed -i.bak 's/^box=main$/box=dev/' "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd"
  rm -f "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd.bak"
  # A forward of another project and a dead one are not listed.
  _open_fake_fwd "cleat-other-00000001" 4000 "$(printf '%032x' 804)"
  printf 'v=1\nnonce=%032x\npid=999999\nrelay=python3\nrelay_pid=999999\nbox=main\nbox_port=6000\nhost_port=6000\nfamilies=4,6\ncontainer=%s\nstarted=%s\nopened=1\n' \
    805 "$OPEN_CID" "$OPEN_T0" > "$OPEN_RUN/forwards/6000.fwd"
  : > "$DOCKER_CALLS"
  DOCKER_EXIT_CODE=1 run cmd_open --list
  assert_success
  assert_output '  ! Forward http://localhost:6000 of box "main" ended: its relay stopped.
  ▸ Forwarded from this project:
      http://localhost:8000 → port 8000 in box "dev"
      http://localhost:3000 → port 3000 in box "main"
      http://localhost:5173 → port 5173 in box "main"'
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "open: --close --all ends every forward of the box named and no other, with Docker down and no docker call (A1-47, L-3)" {
  local dev
  _open_box
  _open_box_port
  _open_up
  _open_fake_fwd "$OPEN_CN" 5173 "$(printf '%032x' 811)"
  dev="$(container_name_for "$(resolve_project "")" dev)"
  _open_fake_fwd "$dev" 8000 "$(printf '%032x' 812)"
  sed -i.bak 's/^box=main$/box=dev/' "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd"
  rm -f "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd.bak"
  _OPEN_CLOSE_SECS=2
  : > "$DOCKER_CALLS"
  DOCKER_EXIT_CODE=1 run cmd_open --close --all
  assert_success
  assert_output --partial "  ✔ Closed http://localhost:$OPEN_HP → port $OPEN_BP of box \"main\"."
  assert_output --partial '  ✔ Closed http://localhost:5173 → port 5173 of box "main".'
  assert_equal "${#lines[@]}" 2
  run cat "$DOCKER_CALLS"
  assert_output ""
  run _open_ended "$OPEN_BP"
  assert_success
  run grep -c "end closed\$" "$OPEN_RUN/logs/open.log"
  assert_output "1"
  run test -f "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd"
  assert_success
  run cmd_open --close --all
  assert_output '  ▸ No forward is open for box "main".'
  run cmd_open --box dev --close --all
  assert_output '  ✔ Closed http://localhost:8000 → port 8000 of box "dev".'
}

@test "open: cleat status shows one dim row a live forward under its box and cleat ps shows nothing of it (A1-47, I-4)" {
  local i d r
  _open_box
  _open_box_port
  _open_up
  d="$(printf '%b' "$DIM")"
  r="$(printf '%b' "$RESET")"
  mock_docker_ps "$OPEN_CN"
  run cmd_status
  assert_success
  for i in "${!lines[@]}"; do
    case "${lines[$i]}" in *"main"*running*) break ;; esac
  done
  assert_line --index $((i + 1)) "        ${d}http://localhost:$OPEN_HP → port $OPEN_BP${r}"
  # The rows alone call no docker.
  : > "$DOCKER_CALLS"
  run _open_status_rows "$OPEN_CN"
  assert_output "        ${d}http://localhost:$OPEN_HP → port $OPEN_BP${r}"
  run cat "$DOCKER_CALLS"
  assert_output ""
  run cmd_ps
  refute_output --partial "localhost:$OPEN_HP"
}

@test "open: with Docker down cleat status shows the forwards of a named box under a row of its own (F7 of the check of round 2)" {
  local dev d r
  _open_box
  d="$(printf '%b' "$DIM")"
  r="$(printf '%b' "$RESET")"
  dev="$(container_name_for "$(resolve_project "")" dev)"
  _open_fake_fwd "$dev" 8000 "$(printf '%032x' 811)"
  sed -i.bak 's/^box=main$/box=dev/' "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd"
  rm -f "$CLEAT_RUN_DIR/$dev/forwards/8000.fwd.bak"
  # A named box with no live forward gets no row.
  mkdir -p "$CLEAT_RUN_DIR/$(container_name_for "$(resolve_project "")" idle)/forwards"
  DOCKER_EXIT_CODE=1 run cmd_status
  assert_success
  for i in "${!lines[@]}"; do
    case "${lines[$i]}" in *"○ dev"*) break ;; esac
  done
  assert_line --index "$i" "    ${d}○ dev${r} ${d}unknown (Docker isn't running)${r}"
  assert_line --index $((i + 1)) "        ${d}http://localhost:8000 → port 8000${r}"
  refute_output --partial "○ idle"
  # With Docker up and the box listed, its row is the one Docker gave. The
  # installs of the machine the test runs on are no part of that: with two of
  # them cleat status ends in lines that name cleatdev.
  _find_cleat_installs() { :; }
  mock_docker_ps "$dev"
  mock_docker_inspect_field "$dev" '{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{index .Config.Labels "sh.cleat.box"}}|{{.State.Running}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "|dev|true|$(resolve_project "")"
  run cmd_status
  assert_success
  run grep -c "dev" <<< "$output"
  assert_output "1"
}

# ── round 2: the words (T7) ─────────────────────────────────────────────────

# The widest row of the file <file>, in characters, escapes left out.
_open_widest() {                         # <file>
  local l w=0
  while IFS= read -r l; do
    l="$(printf '%s' "$l" | sed "s/$(printf '\033')\[[0123456789;]*m//g")"
    [ "${#l}" -le "$w" ] || w="${#l}"
  done < "$1"
  printf '%s' "$w"
}

@test "open: every new line of round 2 fits 78 columns with box main and five-digit ports and folds to a window of 40 at a terminal (T7)" {
  local r w
  ui_utf8
  _open_box
  # Off a terminal: whole, at most 78.
  _OPEN_CL='12345678901234567890123456789012 1 2 65535 65535 main live /x'$'\n'
  run _open_close_lines box
  assert_output '  ✔ Closed http://localhost:65535 → port 65535 of box "main".'
  run _open_close_lines session
  assert_output '  ▸ Closed http://localhost:65535 → port 65535 with the session.'
  for r in session-ended box-stopped box-removed engine-gone relay-died; do
    _open_tomb_line "$r" 65535 main > "$TEST_TEMP/line"
    w="$(_open_widest "$TEST_TEMP/line")"
    run test "$w" -le 78
    assert_success
  done
  # At a terminal of 40 columns every row of a line that names a box fits.
  _is_tty() { return 0; }
  ui_window "24 40"
  for r in session-ended box-stopped box-removed engine-gone relay-died; do
    _open_tomb_line "$r" 65535 main > "$TEST_TEMP/line"
    w="$(_open_widest "$TEST_TEMP/line")"
    run test "$w" -le 40
    assert_success
  done
  # It was folded, not cut.
  run test "$(grep -c . "$TEST_TEMP/line")" -ge 2
  assert_success
  run grep -c "relay" "$TEST_TEMP/line"
  assert_output "1"
  _open_close_lines box > "$TEST_TEMP/line"
  w="$(_open_widest "$TEST_TEMP/line")"
  run test "$w" -le 40
  assert_success
}

@test "open: a process that ends before its command line is read leaves no line of the shell" {
  # A socket stands for the file that is there at the look and cannot be
  # opened after it: test -r says yes and the open fails.
  local pid=4194299
  mkdir -p "$TEST_TEMP/proc/$pid"
  (cd "$TEST_TEMP/proc/$pid" && python3 -c 'import socket
s = socket.socket(socket.AF_UNIX)
s.bind("cmdline")')
  run test -r "$TEST_TEMP/proc/$pid/cmdline"
  assert_success
  _OPEN_PROC="$TEST_TEMP/proc"
  run _open_argv_of "$pid"
  assert_success
  assert_output ""
  _open_argv_of "$pid"
  assert_equal "$_OPEN_ARGV" ""
}
