#!/usr/bin/env bats
# test/e2e/bottle.sh, run as a program against a docker that records what it
# was asked. The suite runs this file on every leg, so the Mac legs prove the
# script under bash 3.2 with BSD tar. What no stub can show (a real engine in
# a real bottle) is test/e2e/egress-engine.sh's business.
load "../setup"

setup() {
  _common_setup
  BOTTLE_SH="$PROJECT_ROOT/test/e2e/bottle.sh"
  export BOTTLE_CALLS="$TEST_TEMP/docker.calls"
  export BOTTLE_STATE="$TEST_TEMP/state"
  export BOTTLE_IMAGE="stub-engine:1"
  export BOTTLE_LOGS="$TEST_TEMP/kept"
  mkdir -p "$BOTTLE_STATE/fs" "$TEST_TEMP/stubbin"
  : > "$BOTTLE_CALLS"
  cat > "$TEST_TEMP/stubbin/docker" <<'STUB'
#!/bin/sh
# A docker that keeps a bottle as files. Every call is one line of the log.
echo "$*" >> "$BOTTLE_CALLS"
S="$BOTTLE_STATE"
last=""; for a in "$@"; do last="$a"; done
case "$1" in
  inspect)
    [ -f "$S/c-$last" ] || exit 1
    if [ "$2" = -f ]; then cat "$S/c-$last"; fi
    exit 0 ;;
  image) exit 0 ;;
  volume)
    case "$2" in
      inspect) [ -f "$S/v-$last" ] || exit 1; if [ "$3" = -f ]; then cat "$S/v-$last"; fi; exit 0 ;;
      create) echo 1 > "$S/v-$last"; exit 0 ;;
      rm) rm -f "$S/v-$last"; exit 0 ;;
    esac ;;
  run)
    n=""; p=""
    for a in "$@"; do [ "$p" = --name ] && n="$a"; p="$a"; done
    echo 1 > "$S/c-$n"; exit 0 ;;
  start|pause|unpause|ps) exit 0 ;;
  rm) rm -f "$S/c-$last"; exit 0 ;;
  exec)
    shift
    while :; do
      case "$1" in
        -i|-d) shift ;;
        -u|-e|-w) shift 2 ;;
        *) break ;;
      esac
    done
    shift
    case "$1 ${2:-}" in
      "docker info") exit 0 ;;
      "sh -c") exit 0 ;;
      "tar --warning=no-unknown-keyword") mkdir -p "$S/fs$6" && exec tar -xf - -C "$S/fs$6" ;;
      "tar -C") exec tar -C "$S/fs$3" -cf - "$6" ;;
      "test -d") [ -d "$S/fs$3" ]; exit $? ;;
      "/bin/bash -s") shift 3; cat > "$S/driver.stdin"; echo "driver got: $*"; exit 0 ;;
      "bash -c") echo "ran as asked: $3"; exit 0 ;;
    esac
    if [ "$1" = /bin/bash ]; then shift 2; exec /bin/sh "$BOTTLE_FAKE_SCRIPT" "$@"; fi
    exit 0 ;;
esac
exit 0
STUB
  chmod +x "$TEST_TEMP/stubbin/docker"
  export PATH="$TEST_TEMP/stubbin:$PATH"
}

teardown() {
  _common_teardown
}

_a_bottle() { echo 1 > "$BOTTLE_STATE/c-mtbottle-$1"; }
_not_a_bottle() { : > "$BOTTLE_STATE/c-mtbottle-$1"; }

@test "bottle: up creates a privileged, capped container with no host mount and no port" {
  run "$BOTTLE_SH" up t1
  assert_success
  assert_output --partial "mtbottle-t1 up"
  run grep -c '^run -d ' "$BOTTLE_CALLS"
  assert_output "1"
  run grep '^run -d ' "$BOTTLE_CALLS"
  assert_output --partial "--privileged"
  assert_output --partial "--label mt.bottle=1"
  assert_output --partial "--memory 3g"
  assert_output --partial "--pids-limit 8192"
  assert_output --partial "-v mtbottle-t1-data:/var/lib/docker"
  refute_output --partial " -p "
  refute_output --partial "--publish"
  refute_output --partial "-v /"
  refute_output --partial "--network host"
  refute_output --partial "docker.sock"
}

@test "bottle: BOTTLE_MEM sets the memory cap of a new bottle" {
  BOTTLE_MEM=6g run "$BOTTLE_SH" up t1
  assert_success
  run grep '^run -d ' "$BOTTLE_CALLS"
  assert_output --partial "--memory 6g"
}

@test "bottle: every verb refuses a container that does not carry the bottle label" {
  _not_a_bottle x1
  local v
  for v in "exec x1 id" "root x1 id" "push x1 $TEST_TEMP" "pull x1 /work/a $TEST_TEMP/out" "engine x1 stop" "pause x1 1" "seed x1" "down x1" "up x1"; do
    : > "$BOTTLE_CALLS"
    # shellcheck disable=SC2086
    run "$BOTTLE_SH" $v
    assert_failure
    assert_output --partial "is not a bottle"
    run grep -E -c '^(exec|rm|pause|start|volume rm|save) ' "$BOTTLE_CALLS"
    assert_output "0"
  done
}

@test "bottle: a name that is not lowercase letters and digits is refused before docker is asked" {
  local n
  for n in "My" "a-b" "../x" "averyveryverylongname" ""; do
    : > "$BOTTLE_CALLS"
    run "$BOTTLE_SH" up "$n"
    assert_failure
    run cat "$BOTTLE_CALLS"
    assert_output ""
  done
}

@test "bottle: down removes the bottle with its volume and never a volume that is not a bottle's" {
  _a_bottle t1
  : > "$BOTTLE_STATE/v-mtbottle-t1-data"
  run "$BOTTLE_SH" down t1
  assert_success
  run grep -c '^volume rm mtbottle-t1-data$' "$BOTTLE_CALLS"
  assert_output "1"
  # No container of that name and a volume without the label: somebody else's.
  : > "$BOTTLE_CALLS"
  : > "$BOTTLE_STATE/v-mtbottle-t2-data"
  run "$BOTTLE_SH" down t2
  assert_success
  run grep -c '^volume rm ' "$BOTTLE_CALLS"
  assert_output "0"
}

@test "bottle: push sends the tree through tar without its .git" {
  _a_bottle t1
  mkdir -p "$TEST_TEMP/tree/.git" "$TEST_TEMP/tree/bin" "$TEST_TEMP/tree/a dir"
  echo secret > "$TEST_TEMP/tree/.git/config"
  echo cli > "$TEST_TEMP/tree/bin/cleat"
  echo spaced > "$TEST_TEMP/tree/a dir/file one"
  : > "$TEST_TEMP/tree/.test-suite.lock"
  run "$BOTTLE_SH" push t1 "$TEST_TEMP/tree" src
  assert_success
  run cat "$BOTTLE_STATE/fs/work/src/bin/cleat"
  assert_output "cli"
  run cat "$BOTTLE_STATE/fs/work/src/a dir/file one"
  assert_output "spaced"
  run ls -A "$BOTTLE_STATE/fs/work/src"
  refute_output --partial ".git"
  refute_output --partial ".test-suite.lock"
}

@test "bottle: run pushes this tree, runs the script, copies its logs out and ends with its verdict and status" {
  mkdir -p "$BOTTLE_STATE/fs/home/dev/logs/run-1"
  echo evidence > "$BOTTLE_STATE/fs/home/dev/logs/run-1/G01.log"
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  cat > "$BOTTLE_FAKE_SCRIPT" <<'FAKE'
echo "ok    G01   a case"
echo "args: $*"
echo "  logs: /home/dev/logs/run-1"
echo "FAIL: 0 ok, 1 failed"
exit 1
FAKE
  run "$BOTTLE_SH" run t1 test/e2e/egress-real.sh --only "E01,E02" --assume-validated
  assert_failure 1
  assert_output --partial "args: --only E01,E02 --assume-validated"
  assert_output --partial "bottle t1, test/e2e/egress-real.sh: FAIL: 0 ok, 1 failed"
  # The tree went in before the script ran.
  run test -f "$BOTTLE_STATE/fs/work/cli/bin/cleat"
  assert_success
  # The logs directory the script named came out, beside its output.
  run sh -c 'cat "$BOTTLE_LOGS"/t1/*/run-1/G01.log'
  assert_output "evidence"
  run sh -c 'grep -c "ok    G01" "$BOTTLE_LOGS"/t1/*/run.out'
  assert_output "1"
}

@test "bottle: run of a script that prints no verdict line never ends as a pass" {
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  printf 'echo "all good"\nexit 0\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$BOTTLE_SH" run t1 test/e2e/egress-real.sh
  assert_failure
  assert_output --partial "NO VERDICT"
}

@test "bottle: run takes only a script inside this tree" {
  local s
  # The third one exists and still leaves the tree on its way there.
  for s in /etc/passwd ../outside.sh test/../test/e2e/egress-real.sh test/e2e/no-such-script.sh; do
    : > "$BOTTLE_CALLS"
    run "$BOTTLE_SH" run t1 "$s"
    assert_failure
    run grep -c '^exec ' "$BOTTLE_CALLS"
    assert_output "0"
  done
}

@test "bottle: engine hands the tree's driver to the bottle with the verb" {
  _a_bottle t1
  run "$BOTTLE_SH" engine t1 freeze 30
  assert_success
  assert_output --partial "driver got: freeze 30"
  run cmp "$BOTTLE_STATE/driver.stdin" "$PROJECT_ROOT/test/e2e/lib/engine-bottle.sh"
  assert_success
}

@test "bottle: pause unpauses the bottle again, also when it is interrupted" {
  _a_bottle t1
  run "$BOTTLE_SH" pause t1 1
  assert_success
  run grep -c '^unpause mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
  : > "$BOTTLE_CALLS"
  "$BOTTLE_SH" pause t1 30 &
  local pid=$!
  sleep 1
  kill -TERM "$pid"
  wait "$pid" || true
  run grep -c '^unpause mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
}

# The one switch of the scripts that stop a daemon. On a host that is itself
# an owned test engine (a bottle, a throwaway CI runner) the file is there and
# nothing can be asked of the refusal, so the test says so and stops.
# The driver is asked for its harmless verb only. Its refusal is one line in
# front of every verb, and a test that asked a broken driver to crash an
# engine would be a hazard of its own. A sudo that does nothing stands in
# front of the real one for the same reason.
@test "engine cases: without the owned-engine file each script refuses before docker is asked" {
  if [ -f /etc/cleat-e2e-owned-engine ]; then skip "this host is an owned test engine"; fi
  printf '#!/bin/sh\necho "sudo $*" >> "$BOTTLE_CALLS"\nexit 1\n' > "$TEST_TEMP/stubbin/sudo"
  chmod +x "$TEST_TEMP/stubbin/sudo"
  local s
  for s in "test/e2e/egress-engine.sh" "test/e2e/egress-engine.sh --only G01" "test/e2e/prove-engine-bites.sh" \
           "test/e2e/lib/engine-bottle.sh state"; do
    : > "$BOTTLE_CALLS"
    # shellcheck disable=SC2086
    run "$PROJECT_ROOT"/$s
    assert_failure 2
    assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
    run cat "$BOTTLE_CALLS"
    assert_output ""
  done
}

@test "engine cases: --list names every case and needs no engine" {
  run "$PROJECT_ROOT/test/e2e/egress-engine.sh" --list
  assert_success
  assert_line --index 0 --partial "G01  "
  assert_line --partial "G10  "
  run cat "$BOTTLE_CALLS"
  assert_output ""
}
