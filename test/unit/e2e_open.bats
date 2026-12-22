#!/usr/bin/env bats
# test/e2e/open-owned.sh and its bite script, as far as a host with no engine
# of its own can ask them anything: the table of cases, the arguments, the
# refusal without the owned-engine file and that every break of the bite
# script still applies to bin/cleat. The cases themselves need a Docker
# engine made for a test. They run in a bottle.
load "../setup"

setup() {
  _common_setup
  export OPEN_CALLS="$TEST_TEMP/docker.calls"
  mkdir -p "$TEST_TEMP/stubbin"
  : > "$OPEN_CALLS"
  local t
  for t in docker sudo; do
    printf '#!/bin/sh\necho "%s $*" >> "$OPEN_CALLS"\nexit 1\n' "$t" > "$TEST_TEMP/stubbin/$t"
    chmod +x "$TEST_TEMP/stubbin/$t"
  done
  export PATH="$TEST_TEMP/stubbin:$PATH"
}

teardown() {
  _common_teardown
}

@test "open cases: --list names the eight cases in order and asks docker nothing" {
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --list
  assert_success
  assert_equal "${#lines[@]}" 8
  assert_line --index 0 --partial "OP01  a caged box serves a page through cleat open"
  assert_line --index 1 --partial "OP02  docker stop of the box from outside"
  assert_line --index 2 --partial "OP03  the engine stops under a live forward"
  assert_line --index 3 --partial "OP04  the engine frozen under a new connection"
  assert_line --index 4 --partial "OP05  1000 connections, 50 streams let go"
  assert_line --index 5 --partial "OP06  a session ends while another runs"
  assert_line --index 6 --partial "OP07  two ports a person approved in .cleat come up as a session starts"
  assert_line --index 7 --partial "OP08  in a caged box a port of .cleat comes up and serves its page"
  run cat "$OPEN_CALLS"
  assert_output ""
}

@test "open cases: an unknown argument and an unknown case are refused with exit 2 and docker is not asked" {
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --frobnicate
  assert_failure 2
  assert_output --partial "unknown argument: --frobnicate"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --only OP09
  assert_failure 2
  assert_output --partial "no such case: OP09 (see --list)"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --only
  assert_failure 2
  assert_output --partial "--only needs case ids"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --help
  assert_success
  assert_line --index 0 "test/e2e/open-owned.sh: cleat open on a Docker engine of its own."
  run cat "$OPEN_CALLS"
  assert_output ""
}

# The one switch of the scripts that reach across a daemon. On a host that is
# itself an owned test engine (a bottle, a throwaway CI runner) the file is
# there and nothing can be asked of the refusal, so the test says so and stops.
@test "open cases: without the owned-engine file the script and its bite script refuse before docker is asked" {
  if [ -f /etc/cleat-e2e-owned-engine ]; then skip "this host is an owned test engine"; fi
  local a
  for a in "" "--only OP04" "--assume-validated" "--keep"; do
    : > "$OPEN_CALLS"
    # shellcheck disable=SC2086
    run "$PROJECT_ROOT/test/e2e/open-owned.sh" $a
    assert_failure 2
    assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
    run cat "$OPEN_CALLS"
    assert_output ""
  done
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-open"
  : > "$OPEN_CALLS"
  run "$PROJECT_ROOT/test/e2e/prove-open-bites.sh"
  assert_failure 2
  assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
  run cat "$OPEN_CALLS"
  assert_output ""
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-open"
}

@test "open cases: every break of the bite script applies to bin/cleat, names a listed case and a text the case prints" {
  local chk c
  run "$PROJECT_ROOT/test/e2e/prove-open-bites.sh" --check
  assert_success
  assert_line "PASS: 11 breaks apply to $PROJECT_ROOT/bin/cleat, one line each"
  chk="$output"
  # Every case has a break.
  for c in OP01 OP02 OP03 OP04 OP05 OP06 OP07 OP08; do
    run grep -c " $c\$" <<< "$chk"
    refute_output "0"
  done
  run cat "$OPEN_CALLS"
  assert_output ""
}

@test "open cases: the bite script's check stops on a break that no longer applies" {
  local t="$TEST_TEMP/tree"
  mkdir -p "$t/bin" "$t/test/e2e/lib"
  cp "$PROJECT_ROOT/test/e2e/prove-open-bites.sh" "$PROJECT_ROOT/test/e2e/open-owned.sh" "$t/test/e2e/"
  # The line of the handshake bound reworded: its break must say so.
  sed 's/^        if k.rc is None and not k.answered and now - k.born >= HANDSHAKE:$/        if k.rc is None and now - k.born >= HANDSHAKE and not k.answered:/' \
    "$PROJECT_ROOT/bin/cleat" > "$t/bin/cleat"
  run "$t/test/e2e/prove-open-bites.sh" --check
  assert_failure 2
  assert_output --partial "the break expects exactly one line reading:         if k.rc is None and not k.answered and now - k.born >= HANDSHAKE: (found 0)"
}

# The sandbox of the open cases starts with a fresh HOME and every session of
# a case is a `cleat shell` at a terminal, the first showing of the release
# news there holds for a key that no case types. The sandbox, entered the way
# the script enters it, counts the news of the CLI under test as seen three
# times. The lines of the top level from `enter_sandbox` on that wipe the
# sandbox, make it or count the news run in the script's order.
@test "open cases: the sandbox counts the release news of the CLI under test as seen" {
  local root="$TEST_TEMP/sbx-open"
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  run env -i PATH="$PATH" HOME="$TEST_TEMP/home" bash -c '
    f="$1"; ROOT="$2"; SBX="$2"; SBX_HOME="$2/home"; SBX_TMP="$2/tmp"; SBX_BIN="$2/bin"
    P_CAGED="$2/p1"; P_PLAIN="$2/p2"; CLEAT_SRC="$3"; CLEAT_COPY="$3"
    die() { echo "die: $*" >&2; exit 2; }
    rm() { case "$2" in "$ROOT"|"$ROOT"/*) command rm "$@" ;; *) exit 4 ;; esac; }
    make_copy() { :; }
    top="$(sed -n "/^enter_sandbox\$/,\$p" "$f" \
      | grep -E "^(  )?rm -rf \"\\\$SBX\"\$|^mkdir -p \"\\\$SBX_HOME\"|^seed_news_seen ")"
    [ -n "$top" ] || exit 5
    code="$(sed -n "/^seed_news_seen() {/,/^}/p" "$f")
$(sed -n "/^enter_sandbox() {/,/^}/p" "$f")
enter_sandbox
$top"
    eval "$code"' _ "$PROJECT_ROOT/test/e2e/open-owned.sh" "$root" "$PROJECT_ROOT/bin/cleat"
  assert_success
  run cat "$root/home/.config/cleat/state/last_seen_version"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  LAST_SEEN_VERSION_FILE="$root/home/.config/cleat/state/last_seen_version"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}

# The walks of test/unit/open_pty.bats run `cleat shell` at a terminal under
# the fresh HOME of a test. Their setup counts the news as seen the same way,
# once, through pty_news_seen of test/setup.bash.
@test "open pty: the setup of the walks counts the release news of the CLI under test as seen" {
  local home="$TEST_TEMP/walkhome"
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  mkdir -p "$home"
  run env -i PATH="$PATH" HOME="$home" bash -c '
    CLI="$3"; PROJECT_ROOT="$4"; TEST_TEMP="$1"
    _common_setup() { :; }
    _pty_setup() { :; }
    source_cli() { :; }
    code="$(sed -n "/^pty_news_seen() {/,/^}/p" "$2")
$(sed -n "/^setup() {/,/^}/p" "$5")"
    eval "$code"
    setup' _ "$home" "$PROJECT_ROOT/test/setup.bash" "$PROJECT_ROOT/bin/cleat" "$PROJECT_ROOT" \
      "$PROJECT_ROOT/test/unit/open_pty.bats"
  assert_success
  run cat "$home/.config/cleat/state/last_seen_version"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  LAST_SEEN_VERSION_FILE="$home/.config/cleat/state/last_seen_version"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}

# The functions of open-owned.sh that run a case, taken out of the script and
# run with cases of the test's own: no engine and no cleat are asked.
_open_cases_fns() {
  local f="$PROJECT_ROOT/test/e2e/open-owned.sh" n
  printf '%s\n' "say() { printf '%s\\n' \"\$*\"; }"
  for n in fail not_run say_not_run standin_end standin_session markers sessions_clean run_case; do
    sed -n "/^$n() {/,/^}/p" "$f"
  done
}
_open_cases_env() {
  OC_ENV="$TEST_TEMP/oc"
  mkdir -p "$OC_ENV/logs" "$OC_ENV/run/box-a" "$OC_ENV/bin"
  printf '#!/bin/sh\nexit 0\n' > "$OC_ENV/bin/cleat"
  chmod +x "$OC_ENV/bin/cleat"
  _open_cases_fns > "$OC_ENV/fns.sh"
}

# Round M4 of v1.7.0: OP03 failed on a hosted runner before its stand-in
# session ended, so its marker stood and OP06 and OP07 then failed on a box
# the product rightly kept a forward for.
@test "open cases: a case that leaves early ends its stand-in and the next case starts with no session of the script" {
  _open_cases_env
  run bash -c '
    D="$1"
    source "$D/fns.sh"
    LOGS="$D/logs"; RUN_DIR="$D/run"; C_PLAIN=box-a; C_CAGED=""; CLEAT_COPY="$D/bin/cleat"
    BG_PIDS=""; N_OK=0 N_FAIL=0 N_RUN=0 N_NOTRUN=0 FAILED_IDS="" NOTRUN_IDS="" CASE_NOTRUN=""
    IDS=(OPA OPB); TITLES=("leaves early" "counts the sessions")
    c_OPA() { standin_session box-a; echo "$STANDIN" > "$D/standin.pid"; fail "its first check"; return 0; }
    c_OPB() { markers box-a > "$D/seen.b"; }
    # A process sent KILL a moment ago can still answer kill -0 on a busy
    # host, so it has 5 s to be gone.
    runs_on() {
      local i=0
      while kill -0 "$1" 2>/dev/null; do
        [ "$i" -lt 50 ] || return 0
        sleep 0.1
        i=$((i + 1))
      done
      return 1
    }
    run_case 0 > "$1/out.a"
    p="$(cat "$1/standin.pid")"
    if runs_on "$p"; then echo "the stand-in still runs"; fi
    echo "after OPA: [$(ls -A "$1/run/box-a")]"
    # A cleat shell an earlier case left running beside a session of
    # somebody else: the first is ended, the second stays.
    ( exec -a "bash $CLEAT_COPY shell" sleep 300 ) > /dev/null 2>&1 &
    left=$!
    : > "$1/run/box-a/.attached.$left"
    # It is known by its argv, which it has once it became its program.
    n=0
    while [ "$n" -lt 100 ]; do
      case "$(ps -ww -o args= -p "$left" 2>/dev/null)" in "bash $CLEAT_COPY shell"*) break ;; esac
      sleep 0.05
      n=$((n + 1))
    done
    sleep 300 > /dev/null 2>&1 &
    other=$!
    : > "$1/run/box-a/.attached.$other"
    run_case 1 > "$1/out.b"
    echo "seen by OPB: $(cat "$1/seen.b")"
    if runs_on "$left"; then echo "the left shell still runs"; kill "$left"; fi
    if kill -0 "$other" 2>/dev/null; then echo "the other session runs"; kill "$other"; fi
    if [ -e "$1/run/box-a/.attached.$left" ]; then echo "the marker of the left shell stands"; fi
    if [ -e "$1/run/box-a/.attached.$other" ]; then echo "the marker of the other session stands"; fi
    echo "logged: $(grep -c "ended a session an earlier case left: pid $left " "$1/logs/OPB.log")"
    echo "N_FAIL=$N_FAIL N_OK=$N_OK"' _ "$OC_ENV"
  assert_success
  refute_line "the stand-in still runs"
  assert_line "after OPA: []"
  refute_line "the left shell still runs"
  refute_line "the marker of the left shell stands"
  assert_line "the other session runs"
  assert_line "the marker of the other session stands"
  assert_line "seen by OPB: 1"
  assert_line "logged: 1"
  assert_line "N_FAIL=1 N_OK=1"
  run cat "$OC_ENV/out.a"
  assert_line --index 0 --regexp "^FAIL +OPA +leaves early"
}

# The stand-in is a child forked a moment before a case that leaves at its
# first check ends it. Until it has made itself sleep it is a copy of the
# script with the script's traps: a TERM there ran the EXIT trap of the
# script in the child, whose teardown removed the boxes and the sandbox
# under the next cases (the bottle run of round M4 of v1.7.0). It is ended
# by KILL, which runs no trap. Here the stand-in is such a copy: a shell
# whose TERM runs a trap.
@test "open cases: the stand-in of a case that leaves at once is ended without the script's traps" {
  _open_cases_env
  run bash -c '
    D="$1"
    source "$D/fns.sh"
    LOGS="$D/logs"; RUN_DIR="$D/run"; C_PLAIN=box-a; C_CAGED=""; CLEAT_COPY="$D/bin/cleat"
    BG_PIDS=""; N_OK=0 N_FAIL=0 N_RUN=0 N_NOTRUN=0 FAILED_IDS="" NOTRUN_IDS="" CASE_NOTRUN=""
    IDS=(OPE); TITLES=("leaves at once")
    c_OPE() {
      standin_session box-a
      kill -KILL "$STANDIN"
      bash -c "trap \"echo the trap of the copy ran >> $D/copy.trap; exit 143\" TERM; : > $D/copy.up; while :; do sleep 0.1; done" &
      STANDIN=$!
      echo "$STANDIN" > "$D/copy.pid"
      n=0
      while [ ! -e "$D/copy.up" ] && [ "$n" -lt 100 ]; do sleep 0.05; n=$((n + 1)); done
      return 0
    }
    run_case 0 > /dev/null
    p="$(cat "$D/copy.pid")"
    n=0
    while kill -0 "$p" 2>/dev/null && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
    if kill -0 "$p" 2>/dev/null; then echo "the copy still runs"; kill -KILL "$p"; fi
    echo "trap lines: $(cat "$D/copy.trap" 2>/dev/null | wc -l | tr -d " ")"' _ "$OC_ENV"
  assert_success
  refute_line "the copy still runs"
  assert_line "trap lines: 0"
}

# A case this host cannot make prints "not run" with its reason and is
# counted apart. A failure seen before wins.
@test "open cases: a case the host cannot make reads not run, counts apart and a failure before it still fails" {
  _open_cases_env
  run bash -c '
    D="$1"
    source "$D/fns.sh"
    LOGS="$D/logs"; RUN_DIR="$D/run"; C_PLAIN=box-a; C_CAGED=""; CLEAT_COPY="$D/bin/cleat"
    BG_PIDS=""; N_OK=0 N_FAIL=0 N_RUN=0 N_NOTRUN=0 FAILED_IDS="" NOTRUN_IDS="" CASE_NOTRUN=""
    IDS=(OPC OPD); TITLES=("cannot here" "failed first")
    c_OPC() { not_run "the engine of this host cannot be stopped for good: it answered again before the next command"; }
    c_OPD() { fail "a check before"; not_run "the engine of this host cannot be frozen"; }
    run_case 0
    run_case 1
    echo "N_RUN=$N_RUN N_OK=$N_OK N_FAIL=$N_FAIL N_NOTRUN=$N_NOTRUN NOTRUN_IDS=$NOTRUN_IDS FAILED_IDS=$FAILED_IDS"' _ "$OC_ENV"
  assert_success
  assert_line --index 0 --regexp "^- +OPC +cannot here"
  assert_line --index 1 "      not run: the engine of this host cannot be stopped for good: it"
  assert_line --index 2 "        answered again before the next command"
  assert_line --index 3 --regexp "^FAIL +OPD +failed first"
  refute_line --partial "not run: the engine of this host cannot be frozen"
  assert_line "N_RUN=1 N_OK=0 N_FAIL=1 N_NOTRUN=1 NOTRUN_IDS= OPC FAILED_IDS= OPD"
}

# The reasons the script holds, each as it prints it: no line of one is wider
# than 78 columns and no word of it is lost in the fold.
@test "open cases: every reason of a case not run fits 78 columns and keeps its words" {
  local f="$PROJECT_ROOT/test/e2e/open-owned.sh" why n=0 cg
  cg="$(printf '/%s' sys fs cgroup docker)"
  _open_cases_env
  source "$OC_ENV/fns.sh"
  while IFS= read -r why; do
    n=$((n + 1))
    # The one reason with a part of its own ends in the driver's longest.
    # Its folder is the default CG of lib/engine-bottle.sh, held as words:
    # nothing here opens it.
    case "$why" in *'$('*) why="${why%%\$(*}no $cg/cgroup.freeze: no container was ever made, or the cgroup driver is not cgroupfs" ;; esac
    run say_not_run "$why"
    assert_line --index 0 --regexp "^      not run: the engine of this host "
    refute_line --regexp "^.{79}"
    run sed -e 's/^ *//' <<< "$output"
    run tr '\n' ' ' <<< "$output"
    assert_output "not run: $why "
  done < <(sed -n 's/^ *not_run "\(.*\)"$/\1/p' "$f")
  assert_equal "$n" 3
}

# A signal sent right after a fork can be lost on a Mac, so nothing waits for
# a child that only a signal can end. Here every signal of the script is lost:
# the watchdog of a command that has ended ends by itself. The signal is KILL,
# since a watchdog forked a moment before still has the script's traps.
@test "open cases: a bounded command returns its status when the signal to its watchdog is lost" {
  local f="$PROJECT_ROOT/test/e2e/open-owned.sh"
  sed -n '/^bounded() {/,/^}/p' "$f" > "$TEST_TEMP/bounded.sh"
  run _portable_timeout 15 bash -c '
    source "$1"
    D="$2"
    kill() {
      if [ "$1" = -0 ]; then builtin kill "$@"; return $?; fi
      echo "sent $1" >> "$D"
    }
    rc=0
    bounded 60 sh -c "exit 7" || rc=$?
    echo "rc $rc"' _ "$TEST_TEMP/bounded.sh" "$TEST_TEMP/kills"
  assert_success
  assert_output "rc 7"
  run cat "$TEST_TEMP/kills"
  assert_output "sent -KILL"
}

# The bite script reads a case that was not run as not run on this host,
# never as a bite and never as a break that got through.
@test "open bites: a case not run on this host is counted apart, a FAIL on the named text bites and anything else does not" {
  local f="$PROJECT_ROOT/test/e2e/prove-open-bites.sh" o="$TEST_TEMP/bites"
  mkdir -p "$o"
  printf '%s\n' "-     OP03  the engine stops under a live forward    8s" \
    "      not run: the engine of this host cannot be stopped for good: the next" \
    "        command found it up again" "ok    OP04  the engine frozen    9s" > "$o/notrun"
  printf '%s\n' "FAIL  OP03  the engine stops under a live forward    8s" \
    "      - the forward still stands 25 s after the engine stopped" "      full evidence: x" > "$o/bit"
  printf '%s\n' "FAIL  OP03  the engine stops under a live forward    8s" \
    "      - the next command did not say the forward ended with the engine" > "$o/other"
  printf '%s\n' "ok    OP03  the engine stops under a live forward    8s" > "$o/ok"
  run bash -c '
    die() { echo "die: $*"; exit 2; }
    prog="/^fail_lines() {/,/^}/p;/^not_run_why() {/,/^}/p;/^judge_case() {/,/^}/p"
    code="$(sed -n "$prog" "$1")"
    eval "$code"
    for k in notrun bit other ok; do
      rc=0
      judge_case "$2/$k" OP03 FAIL engine-gone "the forward still stands 25 s after the engine stopped" > "$2/$k.out" || rc=$?
      echo "$k $rc $(head -n 1 "$2/$k.out")"
    done' _ "$f" "$o"
  assert_success
  assert_line --index 0 --regexp "^notrun 3 not run engine-gone +OP03 the engine of this host cannot be stopped for good: the next command found it up again$"
  assert_line --index 1 --regexp "^bit 0 bites  engine-gone +FAIL  OP03"
  assert_line --index 2 --regexp "^other 1 NO BITE engine-gone +OP03 ended FAIL, but on no line that holds"
  assert_line --index 3 --regexp "^ok 1 NO BITE engine-gone +OP03 must end FAIL and ended: ok"
}
