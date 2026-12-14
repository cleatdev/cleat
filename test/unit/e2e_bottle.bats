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
  unset BOTTLE_MEM BOTTLE_CPUS BOTTLE_KEEP
  # git looks no higher than the test's own directory for a checkout.
  export GIT_CEILING_DIRECTORIES="$TEST_TEMP"
  mkdir -p "$BOTTLE_STATE/fs" "$TEST_TEMP/stubbin"
  : > "$BOTTLE_CALLS"
  cat > "$TEST_TEMP/stubbin/docker" <<'STUB'
#!/bin/sh
# A docker that keeps a bottle as files. Every call is one line of the log.
echo "$*" >> "$BOTTLE_CALLS"
S="$BOTTLE_STATE"
# The engine driver names its engine by the socket. The answer is the same.
if [ "$1" = -H ]; then shift 2; fi
last=""; for a in "$@"; do last="$a"; done
case "$1" in
  inspect)
    [ -f "$S/c-$last" ] || exit 1
    if [ "$2" = -f ]; then
      case "$3" in
        *Config.Image*) cat "$S/i-$last" 2>/dev/null ;;
        *) cat "$S/c-$last" ;;
      esac
    fi
    exit 0 ;;
  image) exit 0 ;;
  info) exit 0 ;;
  volume)
    case "$2" in
      inspect) [ -f "$S/v-$last" ] || exit 1; if [ "$3" = -f ]; then cat "$S/v-$last"; fi; exit 0 ;;
      create) echo 1 > "$S/v-$last"; exit 0 ;;
      rm) rm -f "$S/v-$last"; exit 0 ;;
    esac ;;
  run)
    n=""; p=""
    for a in "$@"; do [ "$p" = --name ] && n="$a"; p="$a"; done
    echo 1 > "$S/c-$n"; echo "$last" > "$S/i-$n"; exit 0 ;;
  ps)
    # What the engine holds, for the guard of the engine scripts.
    cat "$S/containers" 2>/dev/null; exit 0 ;;
  start|pause|unpause|stop) exit 0 ;;
  rm) rm -f "$S/c-$last" "$S/i-$last"; exit 0 ;;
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
      "timeout 10") exit 0 ;;
      "rm -f") exit 0 ;;
      "tar --warning=no-unknown-keyword") mkdir -p "$S/fs$6" && exec tar -xf - -C "$S/fs$6" ;;
      "tar -C") exec tar -C "$S/fs$3" -cf - "$6" ;;
      "test -d") [ -d "$S/fs$3" ]; exit $? ;;
      "/bin/bash -s") shift 3; cat > "$S/driver.stdin"; echo "driver got: $*"; exit 0 ;;
      "bash -c") echo "ran as asked: $3"; exit 0 ;;
      "sh -c")
        case "$3" in
          # Is an earlier run still going in this bottle?
          *"kill -0"*) [ -f "$S/run.pid" ] && kill -0 "$(cat "$S/run.pid")" 2>/dev/null; exit $? ;;
        esac
        exit 0 ;;
      "/bin/bash -c")
        case "$3" in
          # The run itself: the script leaves its process id and takes over.
          *'exec /bin/bash "$@"'*)
            shift 6
            if [ -n "${BOTTLE_STUB_LOSE_STREAM:-}" ]; then
              # The docker client ends and the script in the bottle goes on.
              /bin/sh "$BOTTLE_FAKE_SCRIPT" "$@" >/dev/null 2>&1 3>&- &
              echo $! > "$S/run.pid"
              i=0
              while [ ! -f "$S/started" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
              exit 0
            fi
            echo $$ > "$S/run.pid"
            exec /bin/sh "$BOTTLE_FAKE_SCRIPT" "$@" ;;
          # A signal handed on to the script.
          *"ps -o pgid="*)
            p="$(cat "$S/run.pid" 2>/dev/null)"
            [ -z "$p" ] || kill -"$6" "$p" 2>/dev/null
            exit 0 ;;
        esac
        exit 0 ;;
    esac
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

_a_bottle() { echo 1 > "$BOTTLE_STATE/c-mtbottle-$1"; echo "$BOTTLE_IMAGE" > "$BOTTLE_STATE/i-mtbottle-$1"; }
_not_a_bottle() { : > "$BOTTLE_STATE/c-mtbottle-$1"; }

# A small checkout that holds the bottle script, for the verbs that copy a
# tree in. The suite's own tree may be no checkout at all (a tarball, a copy
# pushed into a bottle). It is also too big to send through tar in every test.
# Files are added and never committed: git ls-files reads the index.
_a_tree() {
  TREE="$TEST_TEMP/tree"
  mkdir -p "$TREE/test/e2e/lib" "$TREE/bin" "$TREE/a dir"
  cp "$PROJECT_ROOT/test/e2e/bottle.sh" "$TREE/test/e2e/bottle.sh"
  cp "$PROJECT_ROOT/test/e2e/lib/engine-bottle.sh" "$TREE/test/e2e/lib/engine-bottle.sh"
  echo cli > "$TREE/bin/cleat"
  echo spaced > "$TREE/a dir/file one"
  printf 'echo "a script of the tree"\n' > "$TREE/test/e2e/egress-real.sh"
  git -C "$TREE" init -q >/dev/null 2>&1
  git -C "$TREE" add -A >/dev/null 2>&1
  TREE_SH="$TREE/test/e2e/bottle.sh"
}

@test "bottle: up asks docker for one privileged, capped container and nothing else" {
  # The whole of what docker is asked, word for word. One flag more on the
  # run line (a host mount, a port, the host's pid space) fails this.
  run "$BOTTLE_SH" up t1
  assert_success
  assert_output "mtbottle-t1 up"
  run cat "$BOTTLE_CALLS"
  assert_output "inspect mtbottle-t1
image inspect stub-engine:1
volume inspect mtbottle-t1-data
volume create --label mt.bottle=1 mtbottle-t1-data
run -d --init --name mtbottle-t1 --hostname mtbottle-t1 --privileged --label mt.bottle=1 --memory 3g --cpus 4 --pids-limit 8192 -v mtbottle-t1-data:/var/lib/docker stub-engine:1
exec mtbottle-t1 timeout 10 docker info
exec mtbottle-t1 sh -c mkdir -p /work && chown dev:dev /work"
}

@test "bottle: BOTTLE_MEM and BOTTLE_CPUS set the caps of a new bottle and change nothing else" {
  BOTTLE_MEM=6g BOTTLE_CPUS=2 run "$BOTTLE_SH" up t1
  assert_success
  run grep '^run ' "$BOTTLE_CALLS"
  assert_output "run -d --init --name mtbottle-t1 --hostname mtbottle-t1 --privileged --label mt.bottle=1 --memory 6g --cpus 2 --pids-limit 8192 -v mtbottle-t1-data:/var/lib/docker stub-engine:1"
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

# A range of a pattern follows the collation of the locale: bash 3.2 of a Mac
# took My as lowercase letters under en_US.UTF-8. The script pins it.
@test "bottle: a name with an upper case letter is refused under a natural-language locale" {
  local loc how n
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  for how in LANG LC_ALL; do
    for n in My café; do
      : > "$BOTTLE_CALLS"
      run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" "$BOTTLE_SH" up "$n"
      assert_failure
      run cat "$BOTTLE_CALLS"
      assert_output ""
    done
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

@test "bottle: push sends the files git tracks and nothing else of the tree" {
  _a_bottle t1
  _a_tree
  # What a work tree holds beside the project. None of it is tracked: two
  # names git ignores, two it has only not been told of, the suite's lock.
  printf '.cleat.env\n.idea/\n' > "$TREE/.gitignore"
  git -C "$TREE" add .gitignore
  echo "TOKEN=not-for-a-privileged-container" > "$TREE/.cleat.env"
  mkdir -p "$TREE/.idea" "$TREE/.claude"
  echo ide > "$TREE/.idea/workspace.xml"
  echo local > "$TREE/.claude/settings.local.json"
  echo new > "$TREE/not-added-yet.sh"
  : > "$TREE/.test-suite.lock"
  # Tracked and deleted from the work tree since: left out, with no error.
  echo gone > "$TREE/gone.txt"
  git -C "$TREE" add gone.txt
  rm "$TREE/gone.txt"
  # Tracked and edited since: the work tree's bytes go, not the index's.
  echo cli-edited > "$TREE/bin/cleat"
  run "$TREE_SH" push t1 "$TREE" src
  assert_success
  assert_output --partial "git does not track stayed behind"
  assert_output --partial "not-added-yet.sh"
  run cat "$BOTTLE_STATE/fs/work/src/bin/cleat"
  assert_output "cli-edited"
  run cat "$BOTTLE_STATE/fs/work/src/a dir/file one"
  assert_output "spaced"
  # Everything that arrived, by name. No env file, no editor folder, no .git.
  run sh -c 'cd "$1" && find . -type f | LC_ALL=C sort' _ "$BOTTLE_STATE/fs/work/src"
  assert_output "./.gitignore
./a dir/file one
./bin/cleat
./test/e2e/bottle.sh
./test/e2e/egress-real.sh
./test/e2e/lib/engine-bottle.sh"
}

@test "bottle: push sends nothing of a submodule that is not initialized here, whatever its directory holds" {
  # git lists such a submodule as one name, its directory. It cannot say
  # which files under it are tracked. tar takes a directory with all that lies
  # under it, so an env file in there went along.
  _a_bottle t1
  _a_tree
  mkdir -p "$TREE/vendor/helper"
  git -C "$TREE" update-index --add --cacheinfo 160000,d9faff0d7bc32e7adebc6552446f978118d3ab3b,vendor/helper
  echo "TOKEN=not-for-a-privileged-container" > "$TREE/vendor/helper/.cleat.env"
  echo code > "$TREE/vendor/helper/helper.sh"
  run "$TREE_SH" push t1 "$TREE" src
  assert_success
  assert_output --partial "vendor/helper is a submodule that is not initialized here"
  # Not the files and not the directory either.
  run sh -c 'cd "$1" && find . | LC_ALL=C sort' _ "$BOTTLE_STATE/fs/work/src"
  refute_output --partial "vendor"
  refute_output --partial ".cleat.env"
  # What git tracks arrived as before.
  run cat "$BOTTLE_STATE/fs/work/src/bin/cleat"
  assert_output "cli"
}

@test "bottle: push and run refuse a tree that is not a git checkout, before anything is copied" {
  _a_bottle t1
  local plain="$TEST_TEMP/plain"
  mkdir -p "$plain/test/e2e/lib" "$plain/bin"
  cp "$PROJECT_ROOT/test/e2e/bottle.sh" "$plain/test/e2e/bottle.sh"
  cp "$PROJECT_ROOT/test/e2e/lib/engine-bottle.sh" "$plain/test/e2e/lib/engine-bottle.sh"
  printf 'echo "PASS: 1 ok"\n' > "$plain/test/e2e/egress-real.sh"
  echo "TOKEN=not-for-a-privileged-container" > "$plain/.cleat.env"
  : > "$BOTTLE_CALLS"
  run "$BOTTLE_SH" push t1 "$plain"
  assert_failure 2
  assert_output --partial "is not a git checkout"
  assert_output --partial "Nothing was copied"
  run grep -c '^exec ' "$BOTTLE_CALLS"
  assert_output "0"
  # run, from a tree that is no checkout: docker is not asked once.
  : > "$BOTTLE_CALLS"
  run "$plain/test/e2e/bottle.sh" run t1 test/e2e/egress-real.sh
  assert_failure 2
  assert_output --partial "is not a git checkout"
  run cat "$BOTTLE_CALLS"
  assert_output ""
  run test -e "$BOTTLE_STATE/fs/work"
  assert_failure
}

@test "bottle: push refuses when git cannot list what it tracks, before anything is copied" {
  # A listing that failed would send nothing, or half a tree, with no word.
  _a_bottle t1
  _a_tree
  echo "not an index" > "$TREE/.git/index"
  : > "$BOTTLE_CALLS"
  run "$TREE_SH" push t1 "$TREE" src
  assert_failure 2
  assert_output --partial "git could not list the files it tracks"
  assert_output --partial "Nothing was copied"
  run grep -c '^exec ' "$BOTTLE_CALLS"
  assert_output "0"
  run test -e "$BOTTLE_STATE/fs/work"
  assert_failure
}

@test "bottle: run refuses a script git does not track, which would not arrive" {
  _a_tree
  printf 'echo "PASS: 1 ok"\n' > "$TREE/test/e2e/new-case.sh"
  run "$TREE_SH" run t1 test/e2e/new-case.sh
  assert_failure 2
  assert_output --partial "git does not track test/e2e/new-case.sh"
  run cat "$BOTTLE_CALLS"
  assert_output ""
}

@test "bottle: run pushes this tree, runs the script, copies its logs out, ends with its verdict and status and stops the bottle" {
  _a_tree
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
  run "$TREE_SH" run t1 test/e2e/egress-real.sh --only "E01,E02" --assume-validated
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
  # The bottle does not stay up with its memory cap on the daemon.
  run grep -c '^stop -t 20 mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
  # --keep leaves it running. So does BOTTLE_KEEP=1.
  : > "$BOTTLE_CALLS"
  run "$TREE_SH" run t1 --keep test/e2e/egress-real.sh
  assert_failure 1
  assert_output --partial "the bottle stays up"
  BOTTLE_KEEP=1 run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure 1
  run grep -c '^stop ' "$BOTTLE_CALLS"
  assert_output "0"
}

@test "bottle: run of a script that prints no verdict line never ends as a pass" {
  _a_tree
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  printf 'echo "all good"\nexit 0\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure
  assert_output --partial "NO VERDICT"
}

# egress-real.sh, egress-engine.sh, egress-owned.sh and bsd-leg.sh end a run
# whose setup failed, or that left an object behind, with the reason in
# brackets before the colon. That is a verdict and run must read it as one.
@test "bottle: run reads a verdict that names its reason in brackets" {
  _a_tree
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  printf 'echo "FAIL  setup the image did not build"\necho "FAIL (setup): 0 ok, 0 failed, 0 known gaps still open. Cases run: 0, in 3s"\nexit 1\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure 1
  assert_output --partial "bottle t1, test/e2e/egress-real.sh: FAIL (setup): 0 ok, 0 failed"
  refute_output --partial "NO VERDICT"
  printf 'echo "FAIL (objects left behind): 12 ok, 0 failed"\nexit 1\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure 1
  assert_output --partial "bottle t1, test/e2e/egress-real.sh: FAIL (objects left behind): 12 ok, 0 failed"
  # A case line that starts FAIL is no verdict.
  printf 'echo "FAIL  E40   a case"\nexit 1\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure 1
  assert_output --partial "NO VERDICT"
}

@test "bottle: run takes only a script inside this tree" {
  _a_tree
  local s
  # The third one exists and still leaves the tree on its way there.
  for s in /etc/passwd ../outside.sh test/../test/e2e/egress-real.sh test/e2e/no-such-script.sh; do
    : > "$BOTTLE_CALLS"
    run "$TREE_SH" run t1 "$s"
    assert_failure
    run grep -c '^exec ' "$BOTTLE_CALLS"
    assert_output "0"
  done
}

@test "bottle: a TERM at run is handed to the script in the bottle, which cleans up before run ends" {
  # docker exec does not pass a signal on. Without the hand-over the script
  # went on stopping and freezing the engine inside after its run had ended.
  _a_tree
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  cat > "$BOTTLE_FAKE_SCRIPT" <<'FAKE'
trap 'echo "script: removing what it made"; : > "$BOTTLE_STATE/cleaned"; exit 143' TERM INT
: > "$BOTTLE_STATE/started"
i=0
while [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
echo "PASS: ran to its end"
FAKE
  "$TREE_SH" run t1 test/e2e/egress-real.sh > "$TEST_TEMP/run.out" 2>&1 3>&- &
  local pid=$! i=0 rc=0
  while [ ! -f "$BOTTLE_STATE/started" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
  run test -f "$BOTTLE_STATE/started"
  assert_success
  kill -TERM "$pid"
  wait "$pid" || rc=$?
  run echo "status $rc"
  assert_output "status 143"
  run test -f "$BOTTLE_STATE/cleaned"
  assert_success
  run cat "$TEST_TEMP/run.out"
  assert_output --partial "script: removing what it made"
  assert_output --partial "STOPPED by TERM"
  refute_output --partial "PASS:"
  # The signal went in by its name, to the process the script left its id for.
  run grep -c ' _ /tmp/cleat-bottle-run.pid TERM$' "$BOTTLE_CALLS"
  assert_output "1"
}

@test "bottle: run ends a script whose output was lost while it still runs, and never reports a verdict for it" {
  # The docker client can end while the script inside goes on: a Ctrl-C when
  # the shell was started with that signal ignored, so no trap of it runs, or
  # a connection to the daemon that dropped. Found with a Ctrl-C typed into a
  # real terminal: run said NO VERDICT and left the case script freezing the
  # engine in the bottle.
  _a_tree
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  cat > "$BOTTLE_FAKE_SCRIPT" <<'FAKE'
trap ': > "$BOTTLE_STATE/cleaned"; exit 143' TERM
: > "$BOTTLE_STATE/started"
i=0
while [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
: > "$BOTTLE_STATE/ran-to-its-end"
FAKE
  BOTTLE_STUB_LOSE_STREAM=1 run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_failure 2
  assert_output --partial "ended while it still runs there"
  assert_output --partial "STOPPED before its verdict"
  refute_output --partial "NO VERDICT"
  refute_output --partial "PASS:"
  run test -f "$BOTTLE_STATE/cleaned"
  assert_success
  run test -f "$BOTTLE_STATE/ran-to-its-end"
  assert_failure
  # Told to end by name, the process the script left its id for.
  run grep -c ' _ /tmp/cleat-bottle-run.pid TERM$' "$BOTTLE_CALLS"
  assert_output "1"
}

@test "bottle: run refuses while an earlier run is still going in the bottle" {
  # The next step of a run empties /work/cli, under the script that runs there.
  # A bottle made from another image is made again by run, which would end
  # that script with it. So the question comes before either.
  _a_tree
  _a_bottle t1
  echo "older-engine:0" > "$BOTTLE_STATE/i-mtbottle-t1"
  sleep 30 3>&- &
  local bg=$!
  echo "$bg" > "$BOTTLE_STATE/run.pid"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  kill "$bg" 2>/dev/null || true
  assert_failure 2
  assert_output --partial "an earlier run is still going in mtbottle-t1"
  run grep -cE '^rm |^run |^start |rm -rf|tar ' "$BOTTLE_CALLS"
  assert_output "0"
}

@test "bottle: run makes a bottle again when it was made from another image and up only says so" {
  _a_tree
  _a_bottle t1
  echo "older-engine:0" > "$BOTTLE_STATE/i-mtbottle-t1"
  echo 1 > "$BOTTLE_STATE/v-mtbottle-t1-data"
  run "$BOTTLE_SH" up t1
  assert_success
  assert_output --partial "mtbottle-t1 was made from older-engine:0, not from stub-engine:1"
  run grep -cE '^rm |^run ' "$BOTTLE_CALLS"
  assert_output "0"
  : > "$BOTTLE_CALLS"
  export BOTTLE_FAKE_SCRIPT="$TEST_TEMP/fake.sh"
  printf 'echo "PASS: 1 ok"\n' > "$BOTTLE_FAKE_SCRIPT"
  run "$TREE_SH" run t1 test/e2e/egress-real.sh
  assert_success
  assert_output --partial "Making it again from stub-engine:1"
  run grep -c '^rm -f mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
  run grep -c '^run -d .* stub-engine:1$' "$BOTTLE_CALLS"
  assert_output "1"
  # The volume, with the images inside, is kept.
  run grep -cE '^volume rm |^volume create ' "$BOTTLE_CALLS"
  assert_output "0"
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
  "$BOTTLE_SH" pause t1 30 3>&- &
  local pid=$! i=0
  # The signal goes once docker was asked to pause, however long that took.
  # The script sets its traps before it asks, so no moment in between is bare.
  while ! grep -q '^pause mtbottle-t1$' "$BOTTLE_CALLS" && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
  run grep -c '^pause mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
  kill -TERM "$pid"
  wait "$pid" || true
  run grep -c '^unpause mtbottle-t1$' "$BOTTLE_CALLS"
  assert_output "1"
}

# The scripts that stop a daemon, on the two kinds of host there are.
#
# A host without /etc/cleat-e2e-owned-engine (a developer's machine, every
# suite leg of CI): each script refuses before docker is asked once. The file
# is the one switch.
#
# A host with it (a bottle, a throwaway runner): the engine is a test's, and
# still each script stops before its first engine event when the engine holds
# a container the run did not make. The docker here says it holds one.
#
# Either way nothing real can be reached. docker and sudo are stand-ins that
# only write down what they were asked. The driver is asked for its verbs only
# when this test is not root, because root would not pass through the sudo
# stand-in on its way to the engine.
@test "engine cases: each script refuses on an engine that is not a test's own, or not this run's alone" {
  printf '#!/bin/sh\necho "sudo $*" >> "$BOTTLE_CALLS"\nexit 1\n' > "$TEST_TEMP/stubbin/sudo"
  chmod +x "$TEST_TEMP/stubbin/sudo"
  local s v
  if [ ! -f /etc/cleat-e2e-owned-engine ]; then
    for s in "test/e2e/egress-engine.sh" "test/e2e/egress-engine.sh --only G01" "test/e2e/egress-engine.sh --check" \
             "test/e2e/prove-engine-bites.sh" "test/e2e/lib/engine-bottle.sh state" "test/e2e/lib/engine-bottle.sh stop"; do
      : > "$BOTTLE_CALLS"
      # shellcheck disable=SC2086
      run "$PROJECT_ROOT"/$s
      assert_failure 2
      assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
      run cat "$BOTTLE_CALLS"
      assert_output ""
    done
  else
    echo bystander > "$BOTTLE_STATE/containers"
    for s in "test/e2e/egress-engine.sh --only G01" "test/e2e/egress-engine.sh --check" "test/e2e/prove-engine-bites.sh"; do
      : > "$BOTTLE_CALLS"
      # shellcheck disable=SC2086
      run env CLEAT_E2E_ENGINE_ROOT="$TEST_TEMP/engine-root" "$PROJECT_ROOT"/$s
      assert_failure 2
      assert_output --partial "this engine holds a container this run did not make: bystander"
      # Asked what the engine holds and nothing after it: no event, no object.
      run grep -cE '^sudo |^run |^exec |^rm |^stop |^build |^volume ' "$BOTTLE_CALLS"
      assert_output "0"
    done
    if [ "$(id -u)" != 0 ]; then
      for v in "crash" "freeze 5"; do
        : > "$BOTTLE_CALLS"
        # shellcheck disable=SC2086
        run "$PROJECT_ROOT/test/e2e/lib/engine-bottle.sh" $v
        assert_failure 2
        assert_output --partial "holds a container the caller did not name as its own: bystander"
        run grep -c '^sudo ' "$BOTTLE_CALLS"
        assert_output "0"
      done
      # Named as the caller's own, the same container lets the verb through to
      # its step to root, where the stand-in stops it.
      : > "$BOTTLE_CALLS"
      CLEAT_E2E_ENGINE_MINE="other bystander" run "$PROJECT_ROOT/test/e2e/lib/engine-bottle.sh" crash
      assert_failure
      run grep -c '^sudo -n /usr/bin/env CLEAT_E2E_ENGINE_MINE=other bystander /bin/bash ' "$BOTTLE_CALLS"
      assert_output "1"
    fi
  fi
}

@test "engine cases: --list names every case and every break and needs no engine" {
  run "$PROJECT_ROOT/test/e2e/egress-engine.sh" --list
  assert_success
  assert_line --index 0 --partial "G01  "
  assert_line --partial "G10  "
  run "$PROJECT_ROOT/test/e2e/prove-engine-bites.sh" --list
  assert_success
  assert_line --partial "G01 "
  run cat "$BOTTLE_CALLS"
  assert_output ""
}

# Every sandbox of the engine cases starts with a fresh HOME. A launch at a
# terminal there would be the first showing of the release news, which holds
# for a key that no case types. Each sandbox, entered the way its script
# enters it, counts the news of the CLI under test as seen three times.
# egress-real.sh and egress-owned.sh make their sandbox again at the top level
# after they enter it: the lines that wipe it, make it and count the news run
# in the order the script has them, so the state is the one the cases meet.
@test "engine cases: every sandbox counts the release news of the CLI under test as seen" {
  local s root
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  for s in egress-real egress-owned egress-engine egress-login egress-claude; do
    root="$TEST_TEMP/sbx-$s"
    run env -i PATH="$PATH" HOME="$TEST_TEMP/home" bash -c '
      f="$1"; SBX="$2"; ROOT="$2"; SBX_HOME="$2/home"; SBX_TMP="$2/tmp"; SBX_BIN="$2/bin"
      CLEAT_SRC="$3"; CLEAT_COPY="$3"
      PROJ="$2/p"; PROJ_PLAIN="$2/p"; PROJ_SETUP="$2/p"; PROJ_REF="$2/p"
      P_OLD="$2/p"; P_SWA="$2/p"; P_SWB="$2/p"; P_SWC="$2/p"; P_HOOK="$2/p"
      die() { echo "die: $*" >&2; exit 2; }
      rm() { case "$2" in "$ROOT"|"$ROOT"/*) command rm "$@" ;; *) exit 4 ;; esac; }
      mkdir -p "$SBX_HOME" || exit 3
      code="$(sed -n "/^seed_news_seen() {/,/^}/p" "$f")"
      if [ -n "$(sed -n "/^enter_sandbox() {/p" "$f")" ]; then
        body="$(sed -n "/^enter_sandbox() {/,/^}/p" "$f")"
        top="$(sed -n "/^enter_sandbox\$/,\$p" "$f" \
          | grep -E "^(  )?rm -rf \"\\\$SBX\"\$|^mkdir -p \"\\\$SBX_HOME\"|^seed_news_seen ")"
        [ -n "$top" ] || exit 5
        code="$code
$body
enter_sandbox
$top"
      else
        body="$(sed -n "/# The sandbox the neighbour made, entered the way it enters it\./,/^  export PATH=/p" "$f")"
        code="$code
entry() {
$body
}
entry"
      fi
      eval "$code"' _ "$PROJECT_ROOT/test/e2e/$s.sh" "$root" "$PROJECT_ROOT/bin/cleat"
    assert_success
    run cat "$root/home/.config/cleat/state/last_seen_version"
    assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
    LAST_SEEN_VERSION_FILE="$root/home/.config/cleat/state/last_seen_version"
    run _maybe_show_release_highlight
    assert_success
    assert_output ""
  done
}

# egress-owned.sh launches the released CLI on a terminal. That CLI counts its
# own news in the same state file ("1.5.4 1"), which the CLI under test reads as
# other news and would show again with its hold. After each such launch the
# news of the CLI under test is counted as seen again.
@test "engine cases: a launch of the released CLI on a terminal leaves the news of the CLI under test seen" {
  local root="$TEST_TEMP/sbx-rel"
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  mkdir -p "$root/home/.config/cleat/state"
  run env -i PATH="$PATH" HOME="$TEST_TEMP/home" bash -c '
    f="$1"; XDG_CONFIG_HOME="$2/home/.config"; CLEAT_SRC="$3"; REL_COPY="$2/rel"
    die() { echo "die: $*" >&2; exit 2; }
    guard() { :; }
    x() { shift; "$@"; }
    pty_any() { printf "1.5.4 1\n" > "$XDG_CONFIG_HOME/cleat/state/last_seen_version"; }
    code="$(sed -n "/^seed_news_seen() {/,/^}/p" "$f")
$(sed -n "/^xptyrel() {/,/^}/p" "$f")"
    eval "$code"
    xptyrel "$2/p" --answer "[Y/n] =y" -- start' _ "$PROJECT_ROOT/test/e2e/egress-owned.sh" "$root" "$PROJECT_ROOT/bin/cleat"
  assert_success
  run cat "$root/home/.config/cleat/state/last_seen_version"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  LAST_SEEN_VERSION_FILE="$root/home/.config/cleat/state/last_seen_version"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}
