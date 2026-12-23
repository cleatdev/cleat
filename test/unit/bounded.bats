#!/usr/bin/env bats
# The arm of _bounded_argv (bin/cleat) that bounds a command on a host with
# neither timeout nor gtimeout: a perl that stays as the parent of the command.
# Every test hides the two tools with standin_farm, so this arm is the one
# under test on every leg. What stands for docker is test/fixtures/drops_signals,
# never a plain sleep, which an alarm ends all by itself.

load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli
  BD_FARM="$(standin_farm timeout gtimeout)"
  BD_DROPS="$BATS_TEST_DIRNAME/../fixtures/drops_signals"
}

teardown() {
  local p
  # What a broken limit left running. Each stand-in wrote its own pid.
  for p in "$TEST_TEMP"/*.pid; do
    if [ -s "$p" ]; then kill -9 "$(cat "$p")" 2>/dev/null || true; fi
  done
  _common_teardown
}

# process_exited with twice its time, for a busy machine.
_bd_gone() { process_exited "$1" || process_exited "$1"; }

# The prefix this arm leaves for a bound of $1 seconds.
_bd_arm() {
  PATH="$BD_FARM" _bounded_argv "$1"
  assert_equal "${_BOUNDED_ARGV[0]-none}" perl
}

# _bd_drive SECS OPTION... -- COMMAND...: the driver over COMMAND under SECS.
_bd_drive() {
  local o=()
  _bd_arm "$1"
  shift
  while [ "$1" != -- ]; do o+=("$1"); shift; done
  shift
  perl "$BATS_TEST_DIRNAME/../fixtures/bound_driver.pl" ${o[@]+"${o[@]}"} -- "${_BOUNDED_ARGV[@]}" "$@" 3>&-
}

@test "a time limit without timeout: a command that drops TERM too is killed a second after its limit" {
  run _bd_drive 1 signals= -- "$BD_DROPS" 60 "$TEST_TEMP/both.pid" ALRM TERM
  assert_success
  assert_output "status 142"
  run _bd_gone "$(cat "$TEST_TEMP/both.pid")"
  assert_success
}

@test "a time limit without timeout: a command is asked to end by TERM first and its own status is not the answer" {
  printf '%s\n' 'trap "echo asked; exit 0" TERM' 'while :; do sleep 0.1; done' > "$TEST_TEMP/asked.sh"
  run _bd_drive 1 signals= -- sh "$TEST_TEMP/asked.sh"
  assert_success
  assert_output "$(printf 'status 142\nasked')"
}

@test "a time limit without timeout: a TERM to the pid the caller holds ends the command, 200 times" {
  # From the instant of the start over the first 60 ms, which is the time perl
  # takes to be there, to fork and to stand. A run before that ends perl alone.
  run _bd_drive 60 times=200 step=300 -- sleep 30
  assert_success
  assert_output "status 143"
}

@test "a time limit without timeout: TERM, INT and HUP each reach a command that runs" {
  local s want
  for s in TERM:143 INT:130 HUP:129; do
    want="${s#*:}"
    run _bd_drive 60 "signals=${s%:*}" ready=1 -- sh -c 'echo up; exec sleep 30'
    assert_success
    assert_output "$(printf 'status %s\nup' "$want")"
  done
}

@test "a time limit without timeout: a TERM that comes between the fork and the known pid is not lost" {
  # The fork is made to take a second to return in the parent, so the signal
  # falls into that gap every time: the command runs and perl has no pid yet.
  mkdir -p "$TEST_TEMP/lib"
  printf '%s\n' 'package SlowFork;' \
    'BEGIN { *CORE::GLOBAL::fork = sub { my $p = CORE::fork(); select(undef, undef, undef, 1) if $p; $p } }' \
    '1;' > "$TEST_TEMP/lib/SlowFork.pm"
  _bd_arm 60
  # Only the perl of the limit gets the slow fork.
  run perl "$BATS_TEST_DIRNAME/../fixtures/bound_driver.pl" ready=1 -- \
    env "PERL5OPT=-I$TEST_TEMP/lib -MSlowFork" "${_BOUNDED_ARGV[@]}" sh -c 'echo up; exec sleep 30' 3>&-
  assert_success
  assert_output "$(printf 'status 143\nup')"
}

@test "a time limit without timeout: a signal the caller ignored stays ignored for the command" {
  # A shell script starts a background command with INT ignored, so a Ctrl-C
  # at the terminal passes the helpers of a session by. The TERM that follows
  # is what ends this one. The command is one program from its first line to
  # its end: a shell that is just about to exec can take the two out of order.
  run _bd_drive 60 ignore=INT signals=INT,TERM ready=1 -- perl -e '$| = 1; print "up\n"; sleep 30'
  assert_success
  assert_output "$(printf 'status 143\nup')"
}

@test "a time limit without timeout: a Ctrl-C at a bounded command ends the script that waits for it" {
  # bash goes on after a Ctrl-C when the command it waited for did not die of
  # it. The perl in between has to die the way the command did.
  _bd_arm 60
  printf '%s\n' '"$@" sh -c "echo up; exec sleep 30"' 'echo "the script went on"' > "$TEST_TEMP/caller.sh"
  run perl "$BATS_TEST_DIRNAME/../fixtures/bound_driver.pl" signals=INT to=group ready=1 -- \
    "$BASH" "$TEST_TEMP/caller.sh" "${_BOUNDED_ARGV[@]}" 3>&-
  assert_success
  assert_output "$(printf 'status 130\nup')"
}

@test "a time limit without timeout: the status of the command comes back" {
  local s
  _bd_run() { PATH="$BD_FARM" _run_bounded 60 "$@"; }
  for s in 0 3 124; do
    run _bd_run sh -c "exit $s"
    assert_equal "$status" "$s"
  done
  # A death by a signal, by the number a shell gives it.
  for s in 9:137 15:143 13:141; do
    run _bd_run sh -c "kill -${s%:*} \$\$"
    assert_equal "$status" "${s#*:}"
  done
  s=0
  _bd_run "$TEST_TEMP/no-such-command" > "$TEST_TEMP/said" 2>&1 || s=$?
  assert_equal "$s" 127
  run cat "$TEST_TEMP/said"
  assert_output ""
}

@test "a time limit without timeout: stdin, stdout and stderr are the command's own" {
  head -c 1048576 /dev/zero | tr '\0' x > "$TEST_TEMP/in"
  _bd_arm 60
  cat "$TEST_TEMP/in" | "${_BOUNDED_ARGV[@]}" sh -c 'cat; echo said >&2' > "$TEST_TEMP/out" 2> "$TEST_TEMP/err"
  run cmp "$TEST_TEMP/in" "$TEST_TEMP/out"
  assert_success
  run cat "$TEST_TEMP/err"
  assert_output "said"
}

@test "a time limit without timeout: no signal goes to the process group" {
  # The caller and a sibling of the command live on, after a TERM at the limit
  # and after a KILL. The driver ends the sibling with the group.
  _bd_arm 1
  cat > "$TEST_TEMP/group.sh" <<'S'
drops="$1" d="$2"
shift 2
sleep 60 > /dev/null 2>&1 &
sib=$!
"$@" "$drops" 60 "$d/one.pid" ALRM
echo "first $?"
"$@" "$drops" 60 "$d/two.pid" ALRM TERM
echo "second $?"
kill -0 "$sib" && echo "the sibling lives"
S
  run perl "$BATS_TEST_DIRNAME/../fixtures/bound_driver.pl" signals= wait=30 -- \
    "$BASH" "$TEST_TEMP/group.sh" "$BD_DROPS" "$TEST_TEMP" "${_BOUNDED_ARGV[@]}" 3>&-
  assert_success
  assert_output "$(printf '%s\n' 'status 0' 'first 142' 'second 142' 'the sibling lives')"
}

# ── the three callers that put the prefix before a command of their own ──────

# A PATH without python3 as well, so the sign-in forward takes socat.
_bd_no_python() {
  rm -f "$BD_FARM/python3"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/docker"
  chmod +x "$TEST_TEMP/docker"
  ln -sf "$TEST_TEMP/docker" "$BD_FARM/docker"
}

# A port of 127.0.0.1 that was free a moment ago.
_bd_free_port() {
  python3 -c 'import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])'
}

# Whether something takes a connection on 127.0.0.1 port $1. Asked once: a
# socat takes one connection and then leaves the port by itself.
_bd_port_taken() { ( exec 9<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null; }

# Polls for 10 seconds until "$@" is true.
_bd_until() {
  local i=0
  while [ "$i" -lt 100 ]; do
    if "$@"; then return 0; fi
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

@test "a time limit without timeout: a TERM to the sign-in forward ends its socat and frees the port" {
  command -v socat >/dev/null 2>&1 || skip "socat is not installed on this host"
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local port pp
  # The real socat, which leaves its pid.
  local real; real="$(command -v socat)"
  _bd_no_python
  rm -f "$BD_FARM/socat"
  printf '#!/bin/sh\necho "$$" > "%s/socat.pid"\nexec "%s" "$@"\n' "$TEST_TEMP" "$real" > "$BD_FARM/socat"
  chmod +x "$BD_FARM/socat"
  port="$(_bd_free_port)"
  PATH="$BD_FARM" _auth_callback_proxy "$port" mybox "$TEST_TEMP/plog" "$TEST_TEMP/ready" 3>&- &
  pp=$!
  run _bd_until test -e "$TEST_TEMP/ready"
  assert_success
  kill -TERM "$pp"
  run _bd_gone "$pp"
  assert_success
  run _bd_gone "$(cat "$TEST_TEMP/socat.pid")"
  assert_success
  run _bd_port_taken "$port"
  assert_failure
}

@test "a time limit without timeout: a socat that could not take its port reads as gone and never as ready" {
  # The code looks a moment after the start whether the pid is there. The pid
  # is perl's, so perl has to leave with its socat. The moment is 0.3 seconds
  # and 3 here, by a sleep of the test's own: how fast a busy machine starts
  # two programs is not what this test asks.
  command -v socat >/dev/null 2>&1 || skip "socat is not installed on this host"
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local port="" pp hold
  _bd_no_python
  rm -f "$BD_FARM/sleep"
  printf '#!/bin/sh\ncase "$1" in 0.3) set -- 3 ;; esac\nexec "%s" "$@"\n' "$(command -v sleep)" > "$BD_FARM/sleep"
  chmod +x "$BD_FARM/sleep"
  python3 -c 'import socket, sys, os, time
s = socket.socket()
s.bind(("127.0.0.1", 0))
s.listen(5)
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(s.getsockname()[1]))
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
time.sleep(60)' "$TEST_TEMP/held" 3>&- &
  hold=$!
  printf '%s\n' "$hold" > "$TEST_TEMP/hold.pid"
  run _bd_until test -e "$TEST_TEMP/held"
  assert_success
  port="$(cat "$TEST_TEMP/held")"
  PATH="$BD_FARM" _auth_callback_proxy "$port" mybox "$TEST_TEMP/plog" "$TEST_TEMP/ready" 3>&- &
  pp=$!
  run _bd_until grep -q "socat bind failed, retrying" "$TEST_TEMP/plog"
  kill -TERM "$pp" 2>/dev/null || true
  wait "$pp" 2>/dev/null || true
  assert_success
  run test -e "$TEST_TEMP/ready"
  assert_failure
}

@test "a time limit without timeout: a host hook gets its event whole and is held to its limit" {
  command -v jq >/dev/null 2>&1 || skip "the bridge needs jq on the host"
  # Both forms: with no folder known for the hook and from the hook's folder.
  # The hook drops the alarm, as a hook that runs a Go program does.
  local n ws="$TEST_TEMP/project" t0
  ws="$(mkdir -p "$ws" && cd -P "$ws" && pwd -P)"
  _hook_timeout_for() { printf '1'; }
  for n in none folder; do
    printf '{"hooks":{"PostToolUse":[{"hooks":[{"type":"command","command":"cat > %s/%s.event; exec %s 60 %s/%s.pid ALRM"}]}]}}\n' \
      "$TEST_TEMP" "$n" "$BD_DROPS" "$TEST_TEMP" "$n" > "$TEST_TEMP/$n.json"
    _HOOK_RUN_DIR=""
    _HOOK_RUN_WS=""
    if [ "$n" = folder ]; then _HOOK_RUN_DIR="$ws"; _HOOK_RUN_WS="$ws"; fi
    PATH="$BD_FARM" _execute_host_hooks '{"hook_event_name":"PostToolUse","tool_name":"Bash","data":"hello"}' \
      "$TEST_TEMP/$n.json" 3>&- &
    t0=$!
    run _bd_until test -s "$TEST_TEMP/$n.pid"
    assert_success
    run _bd_gone "$t0"
    assert_success
    run _bd_gone "$(cat "$TEST_TEMP/$n.pid")"
    assert_success
    run cat "$TEST_TEMP/$n.event"
    assert_output '{"hook_event_name":"PostToolUse","tool_name":"Bash","data":"hello"}'
  done
}

@test "a time limit without timeout: the read of the project settings takes the file and refuses a link" {
  local ws="$TEST_TEMP/project"
  mkdir -p "$ws/.claude" "$TEST_TEMP/out"
  printf '{"a":1}\n' > "$ws/.claude/settings.json"
  ln -s settings.json "$ws/.claude/settings.local.json"
  _bd_snap() { PATH="$BD_FARM" _project_settings_snapshot "$ws" "$1" "$TEST_TEMP/out/$1"; }
  run _bd_snap settings.json
  assert_success
  run cat "$TEST_TEMP/out/settings.json"
  assert_output '{"a":1}'
  # The child says 3 for what it will not read. That has to come back as it is.
  run _bd_snap settings.local.json
  assert_failure 1
  run test -e "$TEST_TEMP/out/settings.local.json"
  assert_failure
}
