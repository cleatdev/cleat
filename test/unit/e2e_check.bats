#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# THE ONE COMMAND AND ITS TWO TOOLS
#
# test/e2e/check.sh runs every layer of proof of the egress cage and prints
# one table and one verdict. test/e2e/lib/portlint.py is the tripwire for
# GNU-only forms in the scripts a Mac run executes. test/e2e/host-facts.sh
# prints the engine facts for the validation record.
#
# No test here reaches a Docker daemon. check.sh is run from a copy inside a
# tree of stand-ins: a test.sh, a bottle.sh, an egress-real.sh and their
# neighbours that record how they were called and print what a test tells
# them to. A docker that only records sits first in PATH, so a call of the
# real one would show.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup
  TREE="$TEST_TEMP/tree"
  STUB="$TEST_TEMP/stub"
  BIN="$TEST_TEMP/bin"
  CALLS="$TEST_TEMP/calls.log"
  mkdir -p "$TREE/test/e2e/lib" "$TREE/test/unit" "$TREE/test/pty" "$STUB" "$BIN" "$TEST_TEMP/work" "$TEST_TEMP/dd" "$TEST_TEMP/dd-check"
  # check.sh is handed a settings folder that gives both facts, so its facts
  # layer has something to read. The host-facts tests use the empty one.
  printf '{"UseVirtualizationFramework": true, "UseVirtualizationFrameworkVirtioFS": true}\n' > "$TEST_TEMP/dd-check/settings-store.json"
  : > "$CALLS"
  export STUB CALLS
  # What check.sh reads from its environment is the test's to give and never
  # the caller's of bats. A root left there would be one place for what
  # every test here keeps. The two variables of the progress are the ones a
  # person is told to set: check.sh hands its environment to its layers and
  # this file is in its unit layer, so CLEAT_E2E_PROGRESS=0 before the check
  # once failed every test of the progress.
  unset CLEAT_E2E_ROOT CLEAT_E2E_PROGRESS CLEAT_E2E_PROGRESS_EVERY
  # The copy looks for the file that marks a throwaway engine in the test's
  # own directory, so a test can make it and none depends on this host's /etc.
  OWNED="$TEST_TEMP/owned-engine-mark"
  sed "s|^OWNED_MARK=.*|OWNED_MARK=\"$OWNED\"|" "$PROJECT_ROOT/test/e2e/check.sh" > "$TREE/test/e2e/check.sh"
  cp "$PROJECT_ROOT/test/e2e/host-facts.sh" "$TREE/test/e2e/host-facts.sh"
  : > "$TREE/test/e2e/lib/portlint.py"
  : > "$TREE/test/unit/egress_alpha.bats"
  : > "$TREE/test/unit/egress_beta.bats"
  : > "$TREE/test/unit/e2e_gamma.bats"
  : > "$TREE/test/unit/egress_pty.bats"
  : > "$TREE/test/unit/other.bats"
  ln -s "$TREE" "$TEST_TEMP/work/cli"
  PORTLINT="$PROJECT_ROOT/test/e2e/lib/portlint.py"
  FACTS="$PROJECT_ROOT/test/e2e/host-facts.sh"

  # What a stand-in prints when a test gave it a text: the file as it is. A
  # line "PAUSE <seconds>" is not printed: the stand-in sleeps there, so a
  # test can hold a layer at a place of its log and read what the check says
  # of it meanwhile.
  cat > "$STUB/said" <<'SH'
#!/usr/bin/env bash
if ! grep -q '^PAUSE ' "$1"; then exec cat "$1"; fi
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    "PAUSE "*) sleep "${line#PAUSE }" ;;
    *) printf '%s\n' "$line" ;;
  esac
done < "$1"
SH
  chmod +x "$STUB/said"

  # test.sh: the suite, or the files it is handed.
  cat > "$TREE/test.sh" <<'SH'
#!/usr/bin/env bash
key=suite
names=""
for a in "$@"; do
  names="$names $(basename "$a")"
  key=unit
done
case "$names" in *egress_pty.bats*) key=pty ;; esac
printf 'test.sh%s\n' "$names" >> "$CALLS"
echo "${TEST_MAX_SKIPPED:-unset}" > "$STUB/$key.budget"
echo "${TEST_SHOW_TIMES-unset}" > "$STUB/$key.times"
# Asked for the seconds of each file, the real suite ends each row with them.
times() { if [ "${TEST_SHOW_TIMES:-}" = 1 ]; then sed 's/)$/)  7s/'; else cat; fi; }
if [ -f "$STUB/$key.out" ]; then
  "$STUB/said" "$STUB/$key.out" | times
elif [ "$key" = suite ]; then
  printf '  ✔ egress_alpha  (3 passed)\n  ✔ egress_pty  (40 passed)\n  All tests passed\n  43 total  43 passed  (9s)\n' | times
else
  printf '1..2\nok 1 first\nok 2 second\n'
fi
exit "$(cat "$STUB/$key.rc" 2>/dev/null || echo 0)"
SH
  chmod +x "$TREE/test.sh"

  # A case script: --list, a verdict line, a result a test can set. A line
  # of its own text names the flags it takes, as a real one's usage does:
  # the harness, prove-bites and the engine script take --assume-validated,
  # the owned script takes that and --i-own-this-daemon, the Claude one none.
  for s in egress-real prove-bites egress-engine egress-claude egress-owned egress-login; do
    case "$s" in
      egress-claude) flags="# takes no flag of the two" ;;
      egress-owned) flags="# takes --assume-validated and --i-own-this-daemon" ;;
      *) flags="# takes --assume-validated" ;;
    esac
    { printf '#!/usr/bin/env bash\n%s\n' "$flags"; cat <<'SH'
me="$(basename "$0" .sh)"
if [ "${1:-}" = --list ]; then
  # Asking for the list is no run and is not recorded with the runs. It is
  # counted in a file of its own, for the test of who asks.
  echo asked >> "$STUB/$me.lists"
  # An answer that takes a while, when a test wants a signal to come under it.
  if [ -f "$STUB/$me.list-sleep" ]; then : > "$STUB/$me.list-started"; sleep "$(cat "$STUB/$me.list-sleep")"; fi
  printf 'E01  shape\nE20  a denial\nE76  setup commands\nE78  relay death\nE79  orphaned gateway\nE80  gateway crash\nE84  out of pids\nE90  refusing engine\n'
  exit 0
fi
printf '%s %s\n' "$me" "$*" >> "$CALLS"
# Its process, for a test that holds that nothing of a run is left.
echo $$ > "$STUB/$me.pid"
if [ -f "$STUB/$me.cleans-up" ]; then
  # Like the harness: one signal ends the run through a handler that removes
  # what was made, which takes a second here. While it runs a signal is no
  # longer caught, as in the harness, so a second one cuts the removal short.
  on_exit() {
    trap - EXIT INT TERM
    echo "$me cleanup started" >> "$CALLS"
    sleep 1
    echo "$me cleanup done" >> "$CALLS"
  }
  trap on_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  sleep 8 &
  echo $! > "$STUB/$me.child"
  : > "$STUB/$me.started"
  wait $!
fi
if [ -f "$STUB/$me.dies-of" ]; then
  # A layer whose own process a signal ends, three seconds after its first
  # row: a kill by hand, a kill for want of memory, a crash.
  printf 'ok    E01   shape   0s\n'
  sleep 3
  kill -s "$(cat "$STUB/$me.dies-of")" $$
  sleep 5
fi
[ -f "$STUB/$me.sleep" ] && { : > "$STUB/$me.started"; sleep "$(cat "$STUB/$me.sleep")"; }
if [ -f "$STUB/$me.out" ]; then "$STUB/said" "$STUB/$me.out"; else printf 'ok    E01   shape\nPASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux\n'; fi
exit "$(cat "$STUB/$me.rc" 2>/dev/null || echo 0)"
SH
    } > "$TREE/test/e2e/$s.sh"
    chmod +x "$TREE/test/e2e/$s.sh"
  done

  # The bottle: every verb is recorded, exec runs the command line in a
  # directory that holds the tree as cli, the way a real bottle does.
  cat > "$TREE/test/e2e/bottle.sh" <<'SH'
#!/usr/bin/env bash
verb="$1"
if [ "$verb" = ls ]; then
  # The bottles on the daemon. Asking is not recorded: it changes nothing.
  # When a test asks for it: how a writer ends here whose reader has left,
  # 141 where a pipe that breaks is the signal it is by default.
  if [ -f "$STUB/bottle-ls.probe" ]; then
    yes 2>/dev/null | head -n 1 > /dev/null
    echo "${PIPESTATUS[0]}" > "$STUB/bottle-ls.pipe"
  fi
  # A list that takes a while, when a test wants a signal to come under it.
  if [ -f "$STUB/bottle-ls.sleep" ]; then : > "$STUB/bottle-ls.started"; sleep "$(cat "$STUB/bottle-ls.sleep")"; fi
  cat "$STUB/bottle-ls.out" 2>/dev/null
  exit 0
fi
printf 'bottle %s\n' "$*" >> "$CALLS"
# How many arguments the verb was handed: the line above cannot show whether
# a path with a space came as one.
echo "$#" > "$STUB/bottle-$verb.argc"
# seed ends with 2 where the daemon holds no image to copy, which is the
# common case. A test that wants one there writes 0.
default=0
[ "$verb" = seed ] && default=2
# What the real tool says on stderr while it works, when a test wants it said.
if [ -f "$STUB/bottle-$verb.says" ]; then cat "$STUB/bottle-$verb.says" >&2; fi
# A verb that takes a while, when a test wants to see the check wait for it.
if [ -f "$STUB/bottle-$verb.sleep" ]; then sleep "$(cat "$STUB/bottle-$verb.sleep")"; fi
rc="$(cat "$STUB/bottle-$verb.rc" 2>/dev/null || echo "$default")"
[ "$rc" = 0 ] || { echo "bottle: $verb refused"; exit "$rc"; }
if [ "$verb" = exec ]; then cd "$BOTTLE_WORK" && exec bash -c "$3"; fi
if [ "$verb" = down ]; then
  if [ -f "$STUB/bottle-down.slow" ]; then
    # A removal that takes a while and dies of an interrupt, as docker does.
    trap 'echo "bottle down interrupted" >> "$CALLS"; exit 130' INT
    : > "$STUB/bottle-down.started"
    sleep 2 &
    wait $!
    echo "bottle down finished" >> "$CALLS"
  fi
  # The real tool's last word, printed once the container and the volume went.
  echo "mtbottle-$2 removed"
fi
exit 0
SH
  export BOTTLE_WORK="$TEST_TEMP/work"

  # Tools check.sh may call. python3 stands in for the lint, so these tests
  # need no Python. docker only records.
  cat > "$BIN/python3" <<'SH'
#!/usr/bin/env bash
printf 'python3 %s\n' "$(basename "$1")" >> "$CALLS"
if [ -f "$STUB/lint.out" ]; then cat "$STUB/lint.out"; else echo "portlint: 9 file(s), no finding by the rules (bash: 3.2.57(1)-release)"; fi
exit "$(cat "$STUB/lint.rc" 2>/dev/null || echo 0)"
SH
  cat > "$BIN/shellcheck" <<'SH'
#!/usr/bin/env bash
printf 'shellcheck %s files\n' "$(($# - 2))" >> "$CALLS"
exit "$(cat "$STUB/shellcheck.rc" 2>/dev/null || echo 0)"
SH
  cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >> "$CALLS"
case "$1" in version) echo "Docker Desktop 4.96.3 (244472)" ;; esac
exit 0
SH
  cat > "$BIN/uname" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  -s|"") cat "$STUB/uname" 2>/dev/null || echo Linux ;;
  -m) echo x86_64 ;;
esac
SH
  # The process list host-facts reads, as a Mac prints it (the comm column is
  # the whole path of a program): the test's own lines and nothing of this
  # host, where a Docker Desktop may run. Any other question goes to ps.
  REAL_PS="$(command -v ps)"
  cat > "$BIN/ps" <<SH
#!/usr/bin/env bash
if [ "\$*" = "-axo pid=,comm=" ]; then cat "\$STUB/facts-ps.out" 2>/dev/null; exit 0; fi
exec "$REAL_PS" "\$@"
SH
  chmod +x "$BIN"/*
}

teardown() {
  # The stand-in for Docker Desktop's VM is a sleep of this test's own.
  if [ -f "${STUB:-/nonexistent}/vm.pid" ]; then kill -KILL "$(cat "$STUB/vm.pid")" 2>/dev/null || true; fi
  if [ -f "${STUB:-/nonexistent}/other.pid" ]; then kill -KILL "$(cat "$STUB/other.pid")" 2>/dev/null || true; fi
  if [ -f "${STUB:-/nonexistent}/helper.pid" ]; then kill -KILL "$(cat "$STUB/helper.pid")" 2>/dev/null || true; fi
  _common_teardown
}

# check.sh from the tree of stand-ins, with the stand-in tools first in PATH
# and Docker Desktop's settings looked for in the test's own directory.
check() {
  run env PATH="$BIN:$PATH" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd-check" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" "$@"
}

last_line() { printf '%s\n' "$output" | tail -n 1; }

# ── check.sh: what runs ──────────────────────────────────────────────────────

@test "check: --list names every layer, where it runs and whether the quick check has it" {
  check --list
  assert_success
  assert_line --regexp '^lint +yes +here '
  assert_line --regexp '^real +yes +engine '
  assert_line --regexp '^bites +no +engine '
  assert_line --regexp '^engine +no +bottle '
  assert_line --regexp '^owned +no +owned '
  assert_line --regexp '^login +no +owned '
  run cat "$CALLS"
  assert_output ""
}

@test "check quick: the lint, the egress unit files, the terminal file, the harness in the bottle and the facts" {
  check
  assert_success
  run last_line
  assert_output --regexp '^PASS: 5 layers ok, 5 not run\. The quick check took '
  run cat "$CALLS"
  assert_line "python3 portlint.py"
  assert_line "test.sh egress_alpha.bats egress_beta.bats e2e_gamma.bats"
  assert_line "test.sh egress_pty.bats"
  assert_line "bottle up check"
  assert_line "bottle push check $TREE cli"
  assert_line "bottle down check"
  refute_line --partial "prove-bites"
  refute_line --partial "egress-engine"
}

@test "check quick: the harness is asked for every case but the five that wait minutes, with the engine assumed validated" {
  check --only real
  assert_success
  run cat "$CALLS"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  assert_line "bottle exec check cd cli && ./test/e2e/egress-real.sh --assume-validated --only E01,E20,E90"
}

@test "check: without --native nothing asks this machine's docker anything" {
  check --full
  assert_success
  run grep -c '^docker ' "$CALLS"
  assert_output "0"
}

@test "check full: the whole suite once, every case, prove-bites and each script of another track that exists" {
  check --full
  assert_success
  assert_line --regexp '^  unit +ok +[0-9]+s +here +43 total  43 passed  \(9s\)$'
  assert_line --regexp '^  pty +ok +[0-9]+s +here +40 passed in egress_pty \(inside the unit run\)$'
  assert_line --regexp '^  login +ok +[0-9]+s +bottle '
  assert_line --regexp '^PASS: 10 layers ok, 0 not run\. The full check took '
  run cat "$CALLS"
  assert_line "test.sh"
  refute_line --partial "test.sh egress"
  assert_line "egress-real --assume-validated"
  assert_line "prove-bites --assume-validated"
}

@test "check full: prove-bites runs before the harness, so the good copy of the CLI the harness makes is the one left" {
  check --full --only real,bites
  assert_success
  run grep -n -E '^(prove-bites|egress-real) ' "$CALLS"
  assert_line --index 0 --regexp '^[0-9]+:prove-bites '
  assert_line --index 1 --regexp '^[0-9]+:egress-real '
}

@test "check: a script is handed the two flags only when its own text names them" {
  check --full --only engine,owned,claude
  assert_success
  run cat "$CALLS"
  # In a bottle the engine is never Docker Desktop on macOS and is always a
  # throwaway one, so every flag a script names is handed over.
  assert_line "egress-engine --assume-validated"
  assert_line "egress-owned --i-own-this-daemon --assume-validated"
  assert_line "egress-claude "
}

# egress-login.sh ends PASS with its socat cases skipped on a host with no
# socat. It also ends PASS with its real sign-in skipped on a host with no
# route to Anthropic. Its flag --need-socat turns both into a FAIL. A check
# before a release must not read such a run as proof, so check.sh always
# hands it.
@test "check: the sign-in cases are always handed --need-socat, in a bottle and on a throwaway engine" {
  check --full --only login
  assert_success
  assert_line --regexp '^  login +ok +[0-9]+s +bottle '
  run cat "$CALLS"
  assert_line "egress-login --assume-validated --need-socat"
  assert_line "bottle exec check cd cli && ./test/e2e/egress-login.sh --assume-validated --need-socat"
  : > "$CALLS"
  echo Linux > "$STUB/uname"
  : > "$OWNED"
  check --full --native --only login
  assert_success
  assert_line --regexp '^  login +ok +[0-9]+s +native '
  run cat "$CALLS"
  assert_line "egress-login --assume-validated --need-socat"
}

@test "check --native beside the file that marks a throwaway engine: the owned scripts run on this daemon, the engine script in the bottle" {
  echo Linux > "$STUB/uname"
  : > "$OWNED"
  check --full --native --only engine,owned,claude
  assert_success
  assert_line --regexp '^  engine +ok +[0-9]+s +bottle '
  assert_line --regexp '^  owned +ok +[0-9]+s +native '
  assert_line --regexp '^  claude +ok +[0-9]+s +native '
  run cat "$CALLS"
  assert_line "egress-owned --i-own-this-daemon --assume-validated"
  assert_line "bottle exec check cd cli && ./test/e2e/egress-engine.sh --assume-validated "
  refute_line --partial "egress-owned.sh"
  refute_line --partial "egress-claude.sh"
}

@test "check --native on a Mac without that file: an owned script goes into the bottle and is told the engine there is its own" {
  echo Darwin > "$STUB/uname"
  check --full --native --only owned
  assert_success
  assert_line --regexp '^  owned +ok +[0-9]+s +bottle '
  run cat "$CALLS"
  assert_line "bottle exec check cd cli && ./test/e2e/egress-owned.sh --i-own-this-daemon --assume-validated "
}

@test "check: the evidence of a failed bottle run is pulled from the directory the script named" {
  echo 1 > "$STUB/egress-engine.rc"
  printf 'FAIL  G01   a quit\n  logs: /home/dev/.cleat-e2e-engine/logs/20261111-101500\nFAIL: 0 ok, 1 failed\n' > "$STUB/egress-engine.out"
  check --full --only engine
  assert_failure 1
  run cat "$CALLS"
  assert_line "bottle pull check /home/dev/.cleat-e2e-engine/logs/20261111-101500 $TEST_TEMP/logs/engine-evidence"
}

@test "check: the table has a row for each layer and the verdict is the last line" {
  check
  assert_success
  assert_line --regexp '^  lint +ok +[0-9]+s +here +9 file\(s\), no finding by the rules'
  assert_line --regexp '^  unit +ok +[0-9]+s +here +2 passed in 3 egress files$'
  assert_line --regexp '^  pty +ok +[0-9]+s +here +2 passed in egress_pty$'
  assert_line --regexp '^  real +ok +[0-9]+s +bottle +3 ok, 0 failed, 0 known gaps still open'
  assert_line --regexp '^  bites +- +- +- +in the full check only$'
  assert_line --regexp '^  facts +ok +[0-9]+s +here +vm manager: Apple Virtualization framework, file sharing: VirtioFS$'
  assert_line "  Still for a person (the numbers are the items of test/e2e/COVERAGE.md):"
}

# ── check.sh: what fails it ──────────────────────────────────────────────────

@test "check: a failed harness turns the verdict to FAIL, names the layer and the later layers still run" {
  echo 1 > "$STUB/egress-real.rc"
  printf 'FAIL  E20   a denial\nFAIL: 2 ok, 1 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux\n' > "$STUB/egress-real.out"
  check
  assert_failure 1
  assert_line --regexp '^  real +FAIL +[0-9]+s +bottle +FAIL: 2 ok, 1 failed'
  assert_line --regexp '^  facts +ok '
  run last_line
  assert_output --regexp '^FAIL: 1 of 5 layers failed: real\. '
  run cat "$CALLS"
  assert_line "bottle pull check /home/dev/.cleat-e2e/logs $TEST_TEMP/logs/real-evidence"
  assert_line "bottle down check"
}

@test "check: a script that ends with 0 and prints no verdict line is a failure" {
  printf 'ok    E01   shape\n' > "$STUB/egress-real.out"
  check --only real
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*egress-real\.sh ended with 0 and printed no verdict'
}

@test "check: a script that ends with 0 and whose verdict line says FAIL is a failure" {
  printf 'FAIL (objects left behind): 3 ok, 0 failed\n' > "$STUB/egress-real.out"
  check --only real
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*objects left behind'
}

@test "check: a failing unit test fails the unit layer and so does a run in which no test ran" {
  printf '1..2\nok 1 first\nnot ok 2 second\n' > "$STUB/unit.out"
  echo 1 > "$STUB/unit.rc"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL +[0-9]+s +here +1 passed, 1 failed in 3 egress files'
  printf '1..0\n' > "$STUB/unit.out"
  echo 0 > "$STUB/unit.rc"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL .*no test ran'
}

@test "check full: a suite that ends without its summary line is a failure and so is a failed suite" {
  printf 'Killed\n' > "$STUB/suite.out"
  check --full --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL .*printed no summary'
  printf '  ✖ egress_alpha  (2 passed, 1 failed)\n  44 total  43 passed  1 failed  (9s)\n' > "$STUB/suite.out"
  echo 1 > "$STUB/suite.rc"
  check --full --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL +[0-9]+s +here +44 total  43 passed  1 failed'
}

@test "check: terminal tests that were skipped fail the pty layer" {
  printf '1..2\nok 1 first\nok 2 second # skip no UTF-8 locale available on this host\n' > "$STUB/pty.out"
  check --only pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL +[0-9]+s +here +1 passed, but 1 tests were skipped and drove no terminal \(no UTF-8 locale available on this host\), see pty\.out$'
}

@test "check: a lint finding fails the lint layer and shows the count" {
  echo 1 > "$STUB/lint.rc"
  echo "portlint: 2 finding(s) in 9 file(s) (bash: 5.2.15(1)-release)" > "$STUB/lint.out"
  check --only lint
  assert_failure 1
  assert_line --regexp '^  lint +FAIL +[0-9]+s +here +2 finding\(s\) in 9 file\(s\)'
}

@test "check: a shellcheck error fails the lint layer" {
  echo 1 > "$STUB/shellcheck.rc"
  check --only lint
  assert_failure 1
  assert_line --regexp '^  lint +FAIL .*shellcheck found errors'
}

@test "check: a bottle that does not start fails the engine layer with the reason and runs nothing in it" {
  echo 1 > "$STUB/bottle-up.rc"
  check --full --only real,bites
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*the bottle did not start'
  assert_line --regexp '^  bites +FAIL .*the bottle did not start'
  run cat "$CALLS"
  refute_line --partial "bottle exec"
  refute_line --partial "egress-real"
}

@test "check: no layer ran is a FAIL and not a PASS" {
  check --only bites --skip bites
  assert_failure 1
  run last_line
  assert_output --regexp '^FAIL: no layer ran\.'
}

# ── check.sh: the bottle and the native run ──────────────────────────────────

@test "check: the bottle is removed at the end and --keep-bottle leaves it" {
  check --only real
  run grep -c '^bottle down check$' "$CALLS"
  assert_output "1"
  : > "$CALLS"
  check --only real --keep-bottle
  assert_success
  assert_line --partial "the bottle check is left up"
  run grep -c '^bottle down' "$CALLS"
  assert_output "0"
}

@test "check: a bottle that is already there is another check's: it is refused and never removed" {
  printf 'mtbottle-check  Up 3 minutes\n' > "$STUB/bottle-ls.out"
  check --only real,facts
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*a bottle named check is already there and was left alone'
  assert_line --regexp '^  facts +ok '
  # Not one verb reached the bottle tool: no up, no push, no exec, no down.
  run cat "$CALLS"
  assert_output ""
}

@test "check: --keep-bottle uses a bottle that is already there and leaves it" {
  printf 'mtbottle-check  Up 3 minutes\n' > "$STUB/bottle-ls.out"
  check --only real --keep-bottle
  assert_success
  run cat "$CALLS"
  assert_line "bottle up check"
  assert_line --partial "bottle exec check"
  refute_line --partial "bottle down"
}

@test "check: a bottle of another name, also one that ends the same, is nobody's business" {
  printf 'mtbottle-other  Up 3 minutes\nmtbottle-mycheck  Up 1 minute\n' > "$STUB/bottle-ls.out"
  check --only real
  assert_success
  run cat "$CALLS"
  assert_line "bottle up check"
  assert_line "bottle down check"
  refute_line --partial "down other"
  refute_line --partial "down mycheck"
}

@test "check: a bottle run with no verdict names memory as one possible cause, a native one does not" {
  printf 'Killed\n' > "$STUB/egress-real.out"
  echo 137 > "$STUB/egress-real.rc"
  check --only real
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*ended with 137 and printed no verdict.*BOTTLE_MEM=6g'
  check --only real --native
  assert_failure 1
  refute_output --partial "BOTTLE_MEM"
}

@test "check: a program a layer starts can still be ended by an interrupt" {
  # The two tests of the egress editor that send an interrupt failed under
  # check.sh and passed by hand: a script's background command ignores it.
  cat > "$TREE/test.sh" <<'SH'
#!/usr/bin/env bash
rc=0
said="$(bash -c 'kill -INT $$; echo it was ignored' 2>/dev/null)" || rc=$?
printf '1..1\n'
if [ "$rc" = 130 ]; then echo "ok 1 an interrupt ended the program"; else echo "not ok 1 $said (ended with $rc)"; fi
SH
  check --only unit
  assert_success
  assert_line --regexp '^  unit +ok .* 1 passed'
}

@test "check: a tree and a logs directory with a space in their paths change nothing" {
  mv "$TREE" "$TEST_TEMP/a tree"
  ln -s "$TEST_TEMP/a tree" "$TREE"
  rm "$TEST_TEMP/work/cli"
  ln -s "$TEST_TEMP/a tree" "$TEST_TEMP/work/cli"
  run env PATH="$BIN:$PATH" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd-check" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
    bash "$TEST_TEMP/a tree/test/e2e/check.sh" --logs "$TEST_TEMP/some logs"
  assert_success
  run last_line
  assert_output --regexp '^PASS: 5 layers ok, 5 not run\. The quick check took .* Logs: .*/some logs$'
  run cat "$CALLS"
  assert_line "test.sh egress_alpha.bats egress_beta.bats e2e_gamma.bats"
  assert_line "bottle push check $TEST_TEMP/a tree cli"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  # push, the name, the tree as ONE argument, the name it gets inside.
  run cat "$STUB/bottle-push.argc"
  assert_output "4"
}

@test "check: a layer that needs no engine starts no bottle" {
  check --only lint,unit,pty,facts
  assert_success
  run grep -c '^bottle ' "$CALLS"
  assert_output "0"
}

@test "check: --bottle-name picks the bottle and refuses a name the bottle tool would" {
  check --only real --bottle-name t5x
  assert_success
  run cat "$CALLS"
  assert_line "bottle up t5x"
  assert_line "bottle down t5x"
  check --only real --bottle-name "Bad Name"
  assert_failure 2
  check --only real --bottle-name abcdefghijklm
  assert_failure 2
  assert_output --partial "at most 12 characters"
}

@test "check: a bottle name with an upper case letter is refused under a natural-language locale" {
  local loc how
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  for how in LANG LC_ALL; do
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" PATH="$BIN:$PATH" \
      CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd-check" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
      bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real --bottle-name My
    assert_failure 2
    assert_output --partial "--bottle-name takes lowercase letters and digits"
  done
  run grep -c '^bottle ' "$CALLS"
  assert_output "0"
}

@test "check --native on a Mac: the harness runs on this machine's engine with the shipped validated line" {
  echo Darwin > "$STUB/uname"
  check --full --native
  assert_success
  assert_line --regexp '^  real +ok +[0-9]+s +native '
  assert_line --regexp '^  bites +ok +[0-9]+s +native '
  assert_line --regexp '^  engine +ok +[0-9]+s +bottle '
  run cat "$CALLS"
  assert_line "egress-real "
  assert_line "prove-bites "
  refute_line --partial "egress-real.sh --assume-validated"
  assert_line "bottle exec check cd cli && ./test/e2e/egress-engine.sh --assume-validated "
  assert_line "docker version --format {{.Server.Platform.Name}}"
}

@test "check --native off a Mac: the copy under test is told to accept the engine" {
  echo Linux > "$STUB/uname"
  check --native --only real
  assert_success
  run cat "$CALLS"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  refute_line --partial "bottle"
}

@test "check: a signal stops the layer, removes the bottle even with --keep-bottle and ends with FAIL" {
  echo 8 > "$STUB/egress-real.sleep"
  # Descriptor 3 is closed so that bats does not wait for the stand-in's sleep.
  env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real,facts --keep-bottle \
    > "$TEST_TEMP/out" 2>&1 < /dev/null 3>&- &
  pid=$!
  n=0
  while [ ! -e "$STUB/egress-real.started" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
  run echo "$rc"
  assert_output "1"
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
  assert_line --regexp '^  facts +- +- +- +not reached$'
  run tail -n 1 "$TEST_TEMP/out"
  assert_output --regexp '^FAIL: stopped by a signal after '
  run cat "$CALLS"
  assert_line "bottle down check"
}

@test "check --native: a signal is passed on and the verdict waits until the harness has removed what it made" {
  echo Linux > "$STUB/uname"
  : > "$STUB/egress-real.cleans-up"
  env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --native --only real \
    > "$TEST_TEMP/out" 2>&1 < /dev/null 3>&- &
  pid=$!
  n=0
  while [ ! -e "$STUB/egress-real.started" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
  # Read at once: the cleanup's last line must be there when check.sh ends.
  run cat "$CALLS"
  assert_line "egress-real cleanup started"
  assert_line "egress-real cleanup done"
  run echo "$rc"
  assert_output "1"
  run tail -n 1 "$TEST_TEMP/out"
  assert_output --regexp '^FAIL: stopped by a signal after '
}

# A program that runs a command in a pseudo-terminal of its own and types
# Ctrl-C into it: the byte is written to the terminal, which then signals
# every program of its foreground group, as a real one does. The first
# argument names files, separated by commas. One Ctrl-C is typed for each, in
# order, as soon as the file is there. The command starts with the signal of
# a broken pipe at its default, as a terminal starts one: Python ignores it
# and would hand that on. The interrupt gets its default back too. A caller
# of bats that ignores it hands that on (a script's background job does) and
# a shell that was started so can never catch it: the check then did not
# hear the Ctrl-C and every test that types one failed.
ctrl_c_tool() {
  cat > "$TEST_TEMP/ctrl-c.py" <<'PY'
import os, pty, select, signal, sys, time
marks = sys.argv[1].split(",")
pid, fd = pty.fork()
if pid == 0:
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    os.execvp(sys.argv[2], sys.argv[2:])
out = b""
start = time.monotonic()
deadline = start + 60
killed = False
while True:
    ready, _, _ = select.select([fd], [], [], 0.05)
    if ready:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        out += data
    if marks and os.path.exists(marks[0]):
        os.write(fd, b"\x03")
        marks.pop(0)
    if time.monotonic() > deadline:
        os.kill(pid, signal.SIGKILL)
        killed = True
        break
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace").replace("\r\n", "\n"))
if not os.WIFEXITED(status):
    how = "killed at the deadline of 60 s" if killed else "ended by signal %d" % os.WTERMSIG(status)
    sys.stdout.write("ctrl-c: the command %s after %.1f s\n" % (how, time.monotonic() - start))
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 99)
PY
}

@test "check --native: a Ctrl-C typed at a terminal reaches the harness once, so its removal is not cut short and what it started ends too" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  echo Linux > "$STUB/uname"
  : > "$STUB/egress-real.cleans-up"
  # Once the harness has started, the byte a Ctrl-C key sends is written to
  # the terminal check.sh runs in.
  ctrl_c_tool
  run python3 "$TEST_TEMP/ctrl-c.py" "$STUB/egress-real.started" \
    env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --native --only real
  assert_failure 1
  assert_line --partial "stopping: the running layer was told to end"
  assert_line --regexp '^FAIL: stopped by a signal after '
  run cat "$CALLS"
  assert_line "egress-real cleanup started"
  assert_line "egress-real cleanup done"
  # What the harness had started is gone too: the signal went to its group.
  run kill -0 "$(cat "$STUB/egress-real.child")"
  assert_failure
}

@test "check: --only and --skip pick the layers and an unknown one is a usage error" {
  check --only lint,facts
  assert_success
  run last_line
  assert_output --regexp '^PASS: 2 layers ok, 8 not run\.'
  check --skip real --skip pty
  assert_success
  assert_line --regexp '^  real +- +- +- +left out with --skip$'
  run last_line
  assert_output --regexp '^PASS: 3 layers ok, 7 not run\.'
  check --only nosuch
  assert_failure 2
  assert_output --partial "no such layer: nosuch"
  check --frobnicate
  assert_failure 2
}

# ── check.sh: a skip is never a pass ─────────────────────────────────────────

@test "check full: a terminal file whose tests were skipped in the suite fails the pty layer" {
  # The suite's own rows, as test.sh prints them: bats writes a skipped test
  # as an ok line, so the row says passed and then skipped.
  printf '  ✔ egress_alpha  (3 passed)\n  ✔ egress_pty  (44 passed)  (44 skipped)\n  All tests passed\n  47 total  47 passed  44 skipped  (9s)\n' > "$STUB/suite.out"
  check --full --only unit,pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL +[0-9]+s +here +egress_pty: 44 passed, 44 skipped\. A skipped terminal test drove no terminal \(inside the unit run\)$'
  printf '  ✔ egress_alpha  (3 passed)\n  ✔ egress_pty  (0 passed)\n  All tests passed\n  3 total  3 passed  (9s)\n' > "$STUB/suite.out"
  check --full --only unit,pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*egress_pty: no test ran'
}

@test "check full: the rows of the suite read the same whatever TEST_SHOW_TIMES the caller exports" {
  # Asked for its seconds, test.sh ends each row of a file with them. The
  # rows read here would then end in "7s" and not in ")": a file that ran no
  # test would pass the layer. So the suite is run with the variable unset.
  printf '  ✔ egress_alpha  (3 passed)\n  ✔ egress_pty  (0 passed)\n  All tests passed\n  3 total  3 passed  (9s)\n' > "$STUB/suite.out"
  TEST_SHOW_TIMES=1 check --full --only unit,pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*egress_pty: no test ran \(inside the unit run\)$'
  run cat "$STUB/suite.times"
  assert_output "unset"
  TEST_SHOW_TIMES=1 check --only unit,pty
  run cat "$STUB/unit.times"
  assert_output "unset"
  run cat "$STUB/pty.times"
  assert_output "unset"
}

@test "check full: the suite is handed the skip budget of the CI legs, whatever the environment holds, and a suite that fails on it says why" {
  TEST_MAX_SKIPPED=99 check --full --only unit
  assert_success
  run cat "$STUB/suite.budget"
  assert_output "0"
  echo Darwin > "$STUB/uname"
  check --full --only unit
  run cat "$STUB/suite.budget"
  assert_output "1"
  echo Linux > "$STUB/uname"
  printf '  ✔ egress_alpha  (3 passed)  (3 skipped)\n  All tests passed\n  3 total  3 passed  3 skipped  (9s)\n\n  3 tests skipped for a missing tool, budget is 0\n    missing: jq\n' > "$STUB/suite.out"
  echo 1 > "$STUB/suite.rc"
  check --full --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL +[0-9]+s +here +3 total  3 passed  3 skipped  \(9s\)\. 3 tests skipped for a missing tool, budget is 0$'
}

@test "check quick: a unit test skipped for a missing tool fails the unit layer and a skipped test is never counted as passed" {
  printf '1..2\nok 1 first\nok 2 second # skip python3 is not on this host\n' > "$STUB/unit.out"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL +[0-9]+s +here +1 passed, but 1 skipped for a missing tool \(allowed: 0\): python3 is not on this host$'
  # One such skip is allowed on macOS, as on the CI legs. It is shown.
  echo Darwin > "$STUB/uname"
  check --only unit
  assert_success
  assert_line --regexp '^  unit +ok +[0-9]+s +here +1 passed in 3 egress files, 1 skipped and not counted \(python3 is not on this host\)$'
  # A skip for a fact of the host is shown and is no pass either.
  echo Linux > "$STUB/uname"
  printf '1..2\nok 1 first\nok 2 second # skip root reads through mode 000 (WSL2 CI runs as root)\n' > "$STUB/unit.out"
  check --only unit
  assert_success
  assert_line --regexp '^  unit +ok +[0-9]+s +here +1 passed in 3 egress files, 1 skipped and not counted \(root reads through mode 000 \(WSL2 CI runs as root\)\)$'
  # Every test skipped: nothing ran.
  printf '1..1\nok 1 first # skip root reads through mode 000\n' > "$STUB/unit.out"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL .*no test ran, 1 skipped'
}

@test "check: the skips it takes for a missing tool are read out of test.sh, so a tool another hand adds there counts here too" {
  # The real test.sh has the line the list is read from, once. The list in
  # it is the one check.sh falls back on. A rewrite of that line fails here.
  run sed -n 's/^.*file_tool_skip=.*grep -cE "\([^"]*\)".*$/\1/p' "$PROJECT_ROOT/test.sh"
  assert_success
  assert_output "$(sed -n 's/^TOOL_SKIPS_COPY="\(.*\)"$/\1/p' "$PROJECT_ROOT/test/e2e/check.sh")"
  # The stand-in suite has no such line, so the copy decides. dig is a tool
  # no list names yet: a skip for it is a fact of the host there.
  printf '1..2\nok 1 first\nok 2 second # skip needs dig\n' > "$STUB/unit.out"
  check --only unit
  assert_success
  assert_line --regexp '^  unit +ok .*1 skipped and not counted \(needs dig\)$'
  # A suite that counts dig among its tools: the same skip fails the layer.
  printf '%s\n' '# file_tool_skip=$(echo "$output" | grep "# skip" | grep -cE "needs jq|needs dig" || true)' >> "$TREE/test.sh"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL .*1 passed, but 1 skipped for a missing tool \(allowed: 0\): needs dig$'
  # tmux is in the real list since the screen tests draw in it as a second
  # terminal. So a skip for it fails the layer with the copy alone too.
  sed -e '$d' "$TREE/test.sh" > "$TREE/test.sh.new" && mv "$TREE/test.sh.new" "$TREE/test.sh" && chmod +x "$TREE/test.sh"
  printf '1..2\nok 1 first\nok 2 second # skip needs tmux\n' > "$STUB/unit.out"
  check --only unit
  assert_failure 1
  assert_line --regexp '^  unit +FAIL .*1 passed, but 1 skipped for a missing tool \(allowed: 0\): needs tmux$'
}

# ── check.sh: the screen kit ─────────────────────────────────────────────────

@test "check quick: the unit layer runs ui_kit.bats too where the tree has it, the screen kit the egress editor is drawn by" {
  # The tests of the kit's region stood in egress_ui.bats, which the quick
  # check runs, until the kit got a file of its own. A tree without that
  # file is the row of every other test here: three files.
  : > "$TREE/test/unit/ui_kit.bats"
  check --only unit
  assert_success
  assert_line --regexp '^  unit +ok +[0-9]+s +here +2 passed in 4 egress files$'
  run cat "$CALLS"
  assert_line "test.sh egress_alpha.bats egress_beta.bats ui_kit.bats e2e_gamma.bats"
}

# ── check.sh: the golden frames ──────────────────────────────────────────────

@test "check quick: the terminal layer runs pty_screens.bats too where the tree has it and the unit layer leaves it out" {
  : > "$TREE/test/unit/pty_screens.bats"
  check --only unit,pty
  assert_success
  assert_line --regexp '^  pty +ok +[0-9]+s +here +2 passed in egress_pty and pty_screens$'
  run cat "$CALLS"
  assert_line "test.sh egress_alpha.bats egress_beta.bats e2e_gamma.bats"
  assert_line "test.sh egress_pty.bats pty_screens.bats"
}

@test "check full: the suite's row for pty_screens is read too: failed, skipped or missing there fails the pty layer" {
  : > "$TREE/test/unit/pty_screens.bats"
  printf '  ✔ egress_pty  (40 passed)\n  ✔ pty_screens  (9 passed)\n  All tests passed\n  49 total  49 passed  (9s)\n' > "$STUB/suite.out"
  check --full --only unit,pty
  assert_success
  assert_line --regexp '^  pty +ok +[0-9]+s +here +40 passed in egress_pty, 9 passed in pty_screens \(inside the unit run\)$'
  printf '  ✔ egress_pty  (40 passed)\n  ✔ pty_screens  (9 passed)  (1 skipped)\n  All tests passed\n  49 total  49 passed  1 skipped  (9s)\n' > "$STUB/suite.out"
  check --full --only unit,pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*pty_screens: 9 passed, 1 skipped\. A skipped terminal test drove no terminal'
  printf '  ✔ egress_pty  (40 passed)\n  ✖ pty_screens  (8 passed, 1 failed)\n  1 test(s) failed\n  49 total  48 passed  1 failed  (9s)\n' > "$STUB/suite.out"
  check --full --only pty,unit
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*pty_screens: 8 passed, 1 failed'
  printf '  ✔ egress_pty  (40 passed)\n  All tests passed\n  40 total  40 passed  (9s)\n' > "$STUB/suite.out"
  check --full --only unit,pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*the suite printed no row for pty_screens'
}

# ── check.sh: a script that is not there ─────────────────────────────────────

@test "check: a layer whose script is not in the tree fails and never reads as left out" {
  rm "$TREE/test/e2e/egress-real.sh"
  check --full --only lint,real
  assert_failure 1
  assert_line --regexp '^  real +FAIL +[0-9]+s +- +test/e2e/egress-real\.sh is not in this tree, so nothing of this layer was proven$'
  run last_line
  assert_output --regexp '^FAIL: 1 of 2 layers failed: real\. '
  rm "$TREE/test/e2e/prove-bites.sh" "$TREE/test/e2e/egress-login.sh"
  check --full --only bites,login,facts
  assert_failure 1
  assert_line --regexp '^  bites +FAIL .*prove-bites\.sh is not in this tree'
  assert_line --regexp '^  login +FAIL .*egress-login\.sh is not in this tree'
  assert_line --regexp '^  facts +ok '
}

@test "check: a facts layer that read neither fact reads as not run and is never counted as ok" {
  # No settings file, as on every Linux host: the script runs and has
  # nothing to read.
  rm "$TEST_TEMP/dd-check/settings-store.json"
  check --only lint,facts
  assert_success
  assert_line --regexp '^  facts +- +- +here +neither the VM manager nor the file sharing kind could be read here \(no settings-store\.json or settings\.json in .*\), so this layer proved nothing$'
  refute_output --partial "For the validation record"
  # The line of its end says so in words: a dash there would read as a
  # result nobody knows.
  assert_line --regexp '^  ended   facts: not counted after [0-9]+s\. neither the VM manager nor the file sharing kind could be read here '
  run last_line
  assert_output --regexp '^PASS: 1 layers ok, 9 not run\.'
  # Alone it is no layer that ran.
  check --only facts
  assert_failure 1
  run last_line
  assert_output --regexp '^FAIL: no layer ran\.'
  # A file whose keys the script does not know is the same: nothing was read.
  printf '%s\n' '{"Cpus": 8, "MemoryMiB": 8192}' > "$TEST_TEMP/dd-check/settings-store.json"
  check --only lint,facts
  assert_success
  assert_line --regexp '^  facts +- +- +here +neither the VM manager nor the file sharing kind could be read here \(settings-store\.json: UseVirtualizationFramework=absent UseLibkrun=absent\. No process under Docker\.app is one of .*\), so this layer proved nothing$'
}

# ── check.sh: what is still for a person ─────────────────────────────────────
# The list drops an item only when the layer that proves it ran and passed in
# this very run. Only the first item has such a layer.

# What the harness prints on a Mac, as far as the list reads it.
mac_harness_output() {
  printf '%s\n' \
    '  validated line   as shipped (desktop-macos is on it)' \
    'ok    E62   a stop and a start keep the cage                                              31s  (same container)' \
    'ok    E77   the socket is handed to the box user                                          12s' \
    'PASS: 80 ok, 0 failed, 0 known gaps still open. Cases run: 80, in 775s, on desktop-macos' > "$STUB/egress-real.out"
}

@test "check: the list for a person names every item of the coverage map by its number, the Docker Desktop quit among them" {
  check
  assert_success
  assert_line --partial "    1. The harness on the Mac itself, once for a release: ./test/e2e/check.sh --full --native"
  assert_line --partial "    2. A real Claude Code session inside the cage"
  assert_line --partial "    3. A denial in that session and the report when the session ends"
  assert_line --partial "    4. A real sign-in through the cage"
  assert_line --partial "    5. A look at the screens under your own keys"
  assert_line --partial "    6. Docker Desktop quit and reopened under a caged session"
  assert_line --partial "    7. A lid sleep under a caged session"
  assert_line --partial "    8. The VM manager and the file sharing kind for the validation record"
}

@test "check: the Mac run leaves the list only when prove-bites and the harness both passed in this run, full and native on macOS" {
  echo Darwin > "$STUB/uname"
  mac_harness_output
  # The harness passed and prove-bites failed.
  echo 1 > "$STUB/prove-bites.rc"
  printf 'FAIL: 1 broken copy was not caught (5 of 6)\n' > "$STUB/prove-bites.out"
  check --full --native
  assert_failure 1
  assert_line --regexp '^  real +ok +[0-9]+s +native '
  assert_line --partial "    1. The harness on the Mac itself, once for a release"
  rm "$STUB/prove-bites.rc" "$STUB/prove-bites.out"
  # The harness passed and prove-bites was left out.
  check --full --native --only real
  assert_success
  assert_line --partial "    1. The harness on the Mac itself, once for a release"
  # The quick check has no prove-bites and leaves out five cases.
  check --native
  assert_success
  assert_line --partial "    1. The harness on the Mac itself, once for a release"
  # The same full native run on a machine that is not a Mac.
  echo Linux > "$STUB/uname"
  check --full --native
  assert_success
  assert_line --partial "    1. The harness on the Mac itself, once for a release"
  # Both passed, full and native, on a Mac: the run is off the list.
  echo Darwin > "$STUB/uname"
  check --full --native
  assert_success
  refute_line --partial "The harness on the Mac itself, once for a release"
  assert_line --partial "    1. prove-bites and the harness passed on this Mac in this run. Three lines of $TEST_TEMP/logs/real.out are still yours to read:"
}

@test "check: after a Mac run the three lines of the harness a person still reads are printed with what each has to say" {
  echo Darwin > "$STUB/uname"
  mac_harness_output
  check --full --native
  assert_success
  assert_line "         validated line   as shipped (desktop-macos is on it)"
  assert_line "           it has to say: as shipped (desktop-macos is on it)"
  assert_line --regexp '^         ok +E77 +the socket is handed to the box user +12s$'
  assert_line "           it has to carry no remark about the box user being root"
  assert_line --regexp '^         ok +E62 .*\(same container\)$'
  assert_line "           it should say: same container"
  # A harness that printed no such line is said, never passed over.
  printf 'PASS: 80 ok, 0 failed, 0 known gaps still open\n' > "$STUB/egress-real.out"
  check --full --native
  assert_success
  assert_line "         (real.out has no such line: E77)"
}

@test "check: the facts item stays on the list although the settings file gave both facts" {
  echo Darwin > "$STUB/uname"
  check --full --native
  assert_success
  assert_line --regexp '^    vm manager +Apple Virtualization framework$'
  assert_line --regexp '^    file sharing +VirtioFS$'
  assert_line --partial "    8. The VM manager and the file sharing kind for the validation record"
  assert_line --partial "unverified on macOS until a Mac run has checked them against Settings"
}

# ── check.sh: the bottle is seeded and its removal is not cut short ──────────

@test "check: a new bottle is offered the box image this machine's daemon holds, a kept one is not, and a daemon without one changes nothing" {
  check --only real
  assert_success
  refute_output --partial "was copied into the bottle"
  run grep -c '^bottle seed check$' "$CALLS"
  assert_output "1"
  echo 0 > "$STUB/bottle-seed.rc"
  check --only real
  assert_success
  assert_line --partial "the box image this machine's daemon holds was copied into the bottle"
  # The order: up, the tree in, the image in, then the harness.
  run grep -n -E '^bottle (up|push|seed|exec) ' "$CALLS"
  assert_line --index 4 --regexp '^[0-9]+:bottle up check$'
  assert_line --index 5 --regexp '^[0-9]+:bottle push check '
  assert_line --index 6 --regexp '^[0-9]+:bottle seed check$'
  assert_line --index 7 --regexp '^[0-9]+:bottle exec check '
  : > "$CALLS"
  printf 'mtbottle-check  Up 3 minutes\n' > "$STUB/bottle-ls.out"
  check --only real --keep-bottle
  assert_success
  run grep -c '^bottle seed' "$CALLS"
  assert_output "0"
}

@test "check: what the bottle tool says while it starts and copies is shown and not left in a log" {
  echo "bottle: 2 file(s) git does not track stayed behind (git add them to send them): new-case.sh notes.txt" > "$STUB/bottle-push.says"
  echo "bottle: mtbottle-check was made from an older image. It is used as it is" > "$STUB/bottle-up.says"
  check --only real
  assert_success
  assert_line "  the bottle tool: 2 file(s) git does not track stayed behind (git add them to send them): new-case.sh notes.txt"
  assert_line "  the bottle tool: mtbottle-check was made from an older image. It is used as it is"
}

@test "check: a bottle that could not be removed is named with the command that removes it" {
  echo 1 > "$STUB/bottle-down.rc"
  check --only real
  assert_success
  assert_line --partial "! the bottle check could not be removed"
  assert_line --partial "Remove them with: test/e2e/bottle.sh down check"
  rm "$STUB/bottle-down.rc"
  check --only real
  assert_success
  refute_output --partial "could not be removed"
}

@test "check: a Ctrl-C typed while the bottle is removed does not reach the removal and does not turn a verdict that was reached" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  : > "$STUB/bottle-down.slow"
  ctrl_c_tool
  run python3 "$TEST_TEMP/ctrl-c.py" "$STUB/bottle-down.started" \
    env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real
  assert_success
  assert_line --partial "the bottle is being removed. That is not cut short"
  assert_line --regexp '^PASS: 1 layers ok, 9 not run\.'
  refute_output --partial "could not be removed"
  run cat "$CALLS"
  assert_line "bottle down finished"
  refute_line "bottle down interrupted"
}

@test "check: two Ctrl-C, one under the harness and one while the bottle is removed, still leave the removal whole" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  : > "$STUB/bottle-down.slow"
  echo 8 > "$STUB/egress-real.sleep"
  ctrl_c_tool
  run python3 "$TEST_TEMP/ctrl-c.py" "$STUB/egress-real.started,$STUB/bottle-down.started" \
    env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real
  assert_failure 1
  assert_line --regexp '^FAIL: stopped by a signal after '
  refute_output --partial "could not be removed"
  run cat "$CALLS"
  assert_line "bottle down finished"
  refute_line "bottle down interrupted"
}

# ── check.sh: what it says while a layer runs ────────────────────────────────
# Until 2026-11 a run printed one line when a layer started and nothing until
# it ended, half an hour later for the unit layer on a Mac. These tests hold
# what it says in between and that nothing else changed by it: the table,
# the list for a person and the verdict.
#
# A stand-in is held at a place of its output with a line "PAUSE <seconds>"
# (see said in setup). The progress is read off the log every second, so a
# place that is held for three seconds is said at least once: that is what
# bounds each of these tests. Off a terminal CLEAT_E2E_PROGRESS_EVERY=1 asks
# for a line a second where a person gets one every thirty.

# A program that runs a command in a pseudo-terminal of <rows>x<columns> and
# writes what the terminal was sent to a file, one line a line. A carriage
# return alone is written as a line that starts with <CR> and the erase to
# the end of the line as <EL>, so a test reads a status line that was
# rewritten in place as text. A pseudo-terminal by a small program and not
# the driver of test/pty: that one judges every screen by the rules of
# cleat's own screens, which a status line of a test script is not. With
# :ctrl-c behind the size (24x60:ctrl-c) it types one Ctrl-C into the
# terminal as soon as a status line stands there. With a file behind that
# (24x60:ctrl-c:<file>) it types the Ctrl-C as soon as the file is there. It
# is asked for by that word and by no variable, so nothing a caller of bats
# exported can ask. The command starts with the interrupt and the signal of
# a broken pipe at their defaults, as under ctrl_c_tool above.
terminal_tool() {
  cat > "$TEST_TEMP/in-a-terminal.py" <<'PY'
import fcntl, os, pty, select, signal, struct, sys, termios, time
size, _, typed = sys.argv[1].partition(":")
rows, cols = [int(v) for v in size.split("x")]
typed, _, mark = typed.partition(":")
ctrl_c = typed == "ctrl-c"
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    os.environ["TERM"] = "xterm"
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    os.execvp(sys.argv[3], sys.argv[3:])
out = b""
start = time.monotonic()
deadline = start + 120
killed = False
while True:
    ready, _, _ = select.select([fd], [], [], 0.05)
    if ready:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        out += data
    if ctrl_c and (os.path.exists(mark) if mark else b"\r    " in out):
        os.write(fd, b"\x03")
        ctrl_c = False
    if time.monotonic() > deadline:
        os.kill(pid, signal.SIGKILL)
        killed = True
        break
_, status = os.waitpid(pid, 0)
if not os.WIFEXITED(status):
    how = "killed at the deadline of 120 s" if killed else "ended by signal %d" % os.WTERMSIG(status)
    sys.stderr.write("in-a-terminal: the command %s after %.1f s\n" % (how, time.monotonic() - start))
text = out.decode("utf-8", "replace").replace("\r\n", "\n").replace("\r", "\n<CR>").replace("\x1b[K", "<EL>")
with open(sys.argv[2], "w") as f:
    f.write(text)
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 99)
PY
}
# check.sh in a terminal of that size. What the terminal was sent is in
# $TEST_TEMP/terminal.out. A command that did not end by itself is named on
# stderr: the signal that ended it or the deadline, with the seconds it ran.
# The deadline runs on the monotonic clock, so a step of the wall clock never
# ends a run that was well. The system's python3 runs the tool: the one first
# in PATH for check.sh is the stand-in for the lint.
check_in_terminal() {                    # <rows>x<columns>[:ctrl-c] <argument of check.sh>...
  local size="$1" py
  shift
  py="$(command -v python3)"
  terminal_tool
  run "$py" "$TEST_TEMP/in-a-terminal.py" "$size" "$TEST_TEMP/terminal.out" \
    env PATH="$BIN:$PATH" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd-check" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" "$@"
}
# A harness of three cases that stops for three seconds before its setup,
# after its first case and after its second, which fails. The row of its
# setup is no case and the row of the first case comes twice. Its first line
# holds a colour, a bell and a character outside ASCII.
paced_harness() {
  printf 'box image  \033[31mcached\033[0m \007 and \342\234\224 built\n' > "$STUB/egress-real.out"
  printf '%s\n' \
    'PAUSE 3' \
    'ok    setup policy written   1s' \
    'ok    E01   shape   0s' \
    'ok    E01   shape   0s' \
    'PAUSE 3' \
    'FAIL  E20   a denial   1s' \
    'PAUSE 3' \
    'ok    E90   refusing engine   0s' \
    'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' >> "$STUB/egress-real.out"
}
# What a run printed with every time in it replaced by a word, so two runs
# can be held against each other.
without_times() {
  sed -e 's/[0-9][0-9]*m[0-9][0-9]*s/TIME/g' -e 's/ [0-9][0-9]*s / TIME /g' -e 's/ *TIME/ TIME/g'
}

@test "check: off a terminal a case script that runs says the cases done of how many, how many failed and the case that runs, a plain line at each interval" {
  paced_harness
  CLEAT_E2E_PROGRESS_EVERY=1 check --only lint,real
  assert_success
  # Before the first case has ended: the last line the script wrote, with
  # nothing in it but printable ASCII.
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready: box image  cached  and  built$'
  assert_line --regexp '^    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial$'
  assert_line --regexp '^    real [0-9]+s: 2 of 3 cases done, 1 failed, now E90: refusing engine$'
  # The row of the setup was counted as no case and the row that came
  # twice as one: neither line above could read as it does otherwise.
  refute_line --partial " of 4 cases"
  # How each layer ended, as soon as it had.
  assert_line --regexp '^  ended   lint: ok after [0-9]+s\. 9 file\(s\), no finding by the rules'
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed, 0 known gaps still open'
  # Not one carriage return, not one escape sequence and no bell: no byte
  # of a layer's log moves the cursor of whoever reads this.
  run grep -c -e $'\r' -e $'\033' -e $'\007' <<< "$output"
  assert_output 0
  # At the default interval of thirty seconds a run this short says nothing
  # while a layer runs.
  check --only real
  assert_success
  refute_line --regexp '^    real [0-9]+s: '
  assert_line --regexp '^  ended   real: ok after '
}

@test "check: the unit and the terminal layer say the tests done of the plan, how many failed and the file bats is in" {
  # Two tests in the first file, one in each of the others, counted as bats
  # counts them. The stand-in for bats stops before it has printed its plan,
  # while the third test runs, while the fourth does and once more after the
  # last test, before it ends.
  printf '@test "a" {\n}\n  @test "b" {\n}\n# @test "no test" {\n' > "$TREE/test/unit/egress_alpha.bats"
  printf '@test "c" {\n}\n' > "$TREE/test/unit/egress_beta.bats"
  printf '@test "d" {\n}\n' > "$TREE/test/unit/e2e_gamma.bats"
  printf '%s\n' 'PAUSE 3' '1..4' 'ok 1 a' 'not ok 2 b' '# (in test file egress_alpha.bats, line 3)' 'PAUSE 3' 'ok 3 c # skip no such tool' 'PAUSE 3' 'ok 4 d' 'PAUSE 3' > "$STUB/unit.out"
  echo 1 > "$STUB/unit.rc"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only unit
  assert_failure 1
  # Before the plan there is no number to give and after the last test no
  # file to name.
  assert_line --regexp '^    unit [0-9]+s: bats is counting the tests$'
  assert_line --regexp '^    unit [0-9]+s: 4 of 4 tests done, 1 failed, bats is ending$'
  assert_line --regexp '^    unit [0-9]+s: 2 of 4 tests done, 1 failed, in egress_beta\.bats$'
  assert_line --regexp '^    unit [0-9]+s: 3 of 4 tests done, 1 failed, in e2e_gamma\.bats$'
  assert_line --regexp '^  ended   unit: FAIL after [0-9]+s\. 2 passed, 1 failed in 3 egress files'
  # The terminal layer the same way, with its one file.
  printf '@test "p" {\n}\n@test "q" {\n}\n' > "$TREE/test/unit/egress_pty.bats"
  printf '%s\n' '1..2' 'ok 1 p' 'PAUSE 3' 'ok 2 q' > "$STUB/pty.out"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only pty
  assert_success
  assert_line --regexp '^    pty [0-9]+s: 1 of 2 tests done, 0 failed, in egress_pty\.bats$'
  # A plan that is not the sum of the files names no file: a wrong one
  # would be worse than none.
  printf '%s\n' '1..3' 'ok 1 p' 'PAUSE 3' 'ok 2 q' 'ok 3 r' > "$STUB/pty.out"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only pty
  assert_success
  assert_line --regexp '^    pty [0-9]+s: 1 of 3 tests done, 0 failed \(last run: ok after [0-9]+s\)$'
}

@test "check full: the whole suite says the files done of how many, those with a failed test, the tests passed and the file it is in" {
  # The suite prints a row when a file has ended. The stand-in stops after
  # the row of the first file and after the row of the second, which failed
  # and has the name of its failed test under it, which is no row.
  # ESC[2m and ESC[0m stand around a row as in the real suite's output. It
  # stops once before its first line too.
  printf '%s\n' 'PAUSE 3' '  Running 5 test files...' '' \
    "  ✔ e2e_gamma  $(printf '\033[2m')(4 passed)$(printf '\033[0m')" 'PAUSE 3' \
    '  ✖ egress_alpha  (2 passed, 1 failed)' '      ✖ alpha: a test that says 2 passed where 3 passed' 'PAUSE 3' \
    '  ✔ egress_beta  (3 passed)' '  ✔ egress_pty  (40 passed)' '  ✔ other  (1 passed)' \
    '  1 test(s) failed' '  51 total  50 passed  1 failed  (9s)' > "$STUB/suite.out"
  echo 1 > "$STUB/suite.rc"
  CLEAT_E2E_PROGRESS_EVERY=1 check --full --only unit
  assert_failure 1
  assert_line --regexp '^    unit [0-9]+s: the suite is starting$'
  assert_line --regexp '^    unit [0-9]+s: 1 of 5 files done, 0 with a failed test, 4 tests passed, in egress_alpha\.bats$'
  assert_line --regexp '^    unit [0-9]+s: 2 of 5 files done, 1 with a failed test, 6 tests passed, in egress_beta\.bats$'
  assert_line --regexp '^  ended   unit: FAIL after [0-9]+s\. 51 total  50 passed  1 failed  \(9s\)$'
}

@test "check: while the bottle starts and takes the tree and the box image, the progress says which and what the bottle tool said last" {
  echo 3 > "$STUB/bottle-up.sleep"
  echo 3 > "$STUB/bottle-push.sleep"
  echo 3 > "$STUB/bottle-seed.sleep"
  echo 0 > "$STUB/bottle-seed.rc"
  printf 'bottle: building cleat-e2e-engine:abc123 from an engine directory (about a minute)\n' > "$STUB/bottle-up.says"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: starting the bottle\. The bottle tool says: building cleat-e2e-engine:abc123 from an engine directory \(about a minute\)$'
  assert_line --regexp '^    real [0-9]+s: copying this tree into the bottle$'
  assert_line --regexp '^    real [0-9]+s: copying the box image of this machine into the bottle$'
  # The seconds are those of the layer and go on from one command to the next.
  run sed -n 's/^    real \([0-9]*\)s: copying the box image.*/\1/p' <<< "$output"
  run test "$(printf '%s\n' "$output" | head -n 1)" -ge 6
  assert_success
}

@test "check: on a terminal the progress is one line rewritten in place and cut to the window, which gives way to the line that says how the layer ended" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  paced_harness
  check_in_terminal 24x60 --only lint,real
  assert_success
  run cat "$TEST_TEMP/terminal.out"
  # A carriage return, the line, an erase to the end of the line and no
  # line feed. The window has 60 columns and the line 59: it cannot wrap.
  assert_line --regexp '^<CR>    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial<EL>$'
  assert_line --regexp '^<CR>    real [0-9]+s: 2 of 3 cases done, 1 failed, now E90: refusing<EL>$'
  # The line is taken away and the result stands where it was.
  assert_line --regexp '^<CR><EL>  ended   real: ok after [0-9]+s\. 3 ok, 0 failed, 0 known gaps still open'
  # A layer that ended in its first second drew no status line at all.
  assert_line --regexp '^  ended   lint: ok after '
  refute_line --regexp '^<CR>    lint '
  # No line is as wide as the window and nothing but those two sequences
  # was sent: no other escape reached the terminal.
  run awk '/^<CR>    / { sub(/^<CR>/, ""); sub(/<EL>$/, ""); if (length($0) > 59) n++ } END { print n + 0 }' "$TEST_TEMP/terminal.out"
  assert_output 0
  run grep -c $'\033' "$TEST_TEMP/terminal.out"
  assert_output 0
  # The verdict is the last line and the table stands whole under the
  # progress, as off a terminal.
  run tail -n 1 "$TEST_TEMP/terminal.out"
  assert_output --regexp '^PASS: 2 layers ok, 8 not run\. The quick check took '
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^  real +ok +[0-9]+s +bottle +3 ok, 0 failed, 0 known gaps still open'
  # A terminal that says it is dumb gets the plain lines.
  rm -f "$TEST_TEMP/terminal.out"
  sed -i.bak 's/os.environ\["TERM"\] = "xterm"/os.environ["TERM"] = "dumb"/' "$TEST_TEMP/in-a-terminal.py"
  run "$(command -v python3)" "$TEST_TEMP/in-a-terminal.py" 24x60 "$TEST_TEMP/terminal.out" \
    env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real
  assert_success
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial \(last run: ok after [0-9]+s\)$'
  refute_line --partial "<CR>"
  # Nothing is drawn in a command's first second. This harness takes three
  # tenths of one and runs on this machine, so no command of a bottle comes
  # before it. What bounds it: the check looks five times at a command of
  # that length before it has ended and may draw at the seventh look, seven
  # tenths of a second later.
  echo Linux > "$STUB/uname"
  printf '%s\n' 'PAUSE 0.3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  check_in_terminal 24x60 --native --only real
  assert_success
  run grep -c -e '<CR>' -e '<EL>' "$TEST_TEMP/terminal.out"
  assert_output 0
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed'
}

@test "check: --no-progress and CLEAT_E2E_PROGRESS=0 say nothing while a layer runs, off a terminal and on one, with every other line the same" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  paced_harness
  CLEAT_E2E_PROGRESS_EVERY=1 check --only lint,real,facts
  assert_success
  printf '%s\n' "$output" > "$TEST_TEMP/with.out"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only lint,real,facts --no-progress
  assert_success
  printf '%s\n' "$output" > "$TEST_TEMP/without.out"
  refute_line --regexp '^    real [0-9]+s: '
  refute_line --partial "  ended   "
  # The run with progress less its own lines is the run without, to the
  # byte once the times are out: the table, the list and the verdict.
  run grep -c -E '^(    real [0-9]+s: |  ended   )' "$TEST_TEMP/with.out"
  refute_output 0
  grep -v -E '^(    real [0-9]+s: |  ended   )' "$TEST_TEMP/with.out" | without_times > "$TEST_TEMP/with.rest"
  without_times < "$TEST_TEMP/without.out" > "$TEST_TEMP/without.rest"
  run diff "$TEST_TEMP/with.rest" "$TEST_TEMP/without.rest"
  assert_success
  # The variable does what the switch does.
  CLEAT_E2E_PROGRESS=0 CLEAT_E2E_PROGRESS_EVERY=1 check --only lint,real,facts
  assert_success
  refute_line --regexp '^    real [0-9]+s: '
  refute_line --partial "  ended   "
  # On a terminal as well: not one carriage return is sent.
  check_in_terminal 24x60 --only real --no-progress
  assert_success
  run grep -c -e '<CR>' -e '  ended   ' "$TEST_TEMP/terminal.out"
  assert_output 0
  # Nothing of an earlier run's times is kept without progress.
  run test -e "$TEST_TEMP/logs/last-times"
  assert_success
  rm -f "$TEST_TEMP/logs/last-times"
  check --only lint --no-progress
  assert_success
  run test -e "$TEST_TEMP/logs/last-times"
  assert_failure
  # The list of a script's cases is asked for the progress alone. In the
  # full check nothing else asks the harness for it, so without progress
  # nobody does.
  rm -f "$STUB/egress-real.lists"
  check --full --only real --no-progress
  assert_success
  run test -e "$STUB/egress-real.lists"
  assert_failure
  check --full --only real
  assert_success
  run grep -c . "$STUB/egress-real.lists"
  assert_output 1
}

@test "check: the time a layer took is kept beside the runs and shown at the next run of that layer, with how it ended" {
  paced_harness
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  # The first run had no earlier one to name.
  refute_line --partial "last run:"
  run cat "$TEST_TEMP/logs/last-times"
  assert_output --regexp '^quick\|0\|real\|ok\|[0-9]+$'
  # A layer that failed leaves its time too, with the word.
  printf 'quick|0|real|FAIL|2112\nfull|0|real|ok|77\n' > "$TEST_TEMP/logs/last-times"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial \(last run: FAIL after 35m12s\)$'
  # The row of this layer in this kind of check is replaced and no other.
  run cat "$TEST_TEMP/logs/last-times"
  assert_line "full|0|real|ok|77"
  assert_line --regexp '^quick\|0\|real\|ok\|[0-9]+$'
  refute_line --partial "2112"
  # A layer that was left out leaves no row. A file nobody can read as
  # times is passed over.
  printf 'not a row\nquick|0|real|ok|soon\n' > "$TEST_TEMP/logs/last-times"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real --skip lint
  assert_success
  refute_line --partial "last run:"
  run grep -c -E '^quick\|0\|(lint|unit)\|' "$TEST_TEMP/logs/last-times"
  assert_output 0
  # A time that begins with a zero is the decimal number it looks like. bash
  # reads such a number as an octal one: 090 was an error of bash on stderr
  # and 0100 would have been shown as 64 seconds.
  printf '%s\n' 'PAUSE 3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  printf 'quick|0|real|ok|090\n' > "$TEST_TEMP/logs/last-times"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready \(last run: ok after 1m30s\)$'
  refute_output --partial "value too great"
  # A run on this machine's daemon and a run in a bottle keep their times
  # apart: neither shows the other's and neither replaces the other's row.
  # A row whose result is no word a layer ends with shows nothing.
  echo Linux > "$STUB/uname"
  printf 'quick|0|real|ok|77\nquick|1|real|stop|12\n' > "$TEST_TEMP/logs/last-times"
  CLEAT_E2E_PROGRESS_EVERY=1 check --native --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready$'
  refute_line --partial "last run:"
  run cat "$TEST_TEMP/logs/last-times"
  assert_line "quick|0|real|ok|77"
  assert_line --regexp '^quick\|1\|real\|ok\|[0-9]+$'
  refute_line --partial "|stop|"
}

@test "check: nothing of the progress is left when the check has ended, after a run to its end and after a signal" {
  # The check writes into a pipe. Whatever it started that still holds the
  # pipe keeps its reader waiting. The reader has two seconds to see the end
  # after the check itself is gone: no sleep of the progress is longer than
  # one.
  paced_harness
  mkfifo "$TEST_TEMP/pipe"
  cat "$TEST_TEMP/pipe" > "$TEST_TEMP/out" 3>&- &
  reader=$!
  env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real \
    > "$TEST_TEMP/pipe" 2>&1 < /dev/null 3>&- &
  pid=$!
  rc=0
  wait "$pid" || rc=$?
  n=0
  while kill -0 "$reader" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n + 1)); done
  run kill -0 "$reader"
  assert_failure
  run echo "$rc"
  assert_output 0
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^    real [0-9]+s: 1 of 3 cases done'
  # After a signal, sent while the progress watches the harness.
  rm -f "$STUB/egress-real.out" "$TEST_TEMP/out"
  echo 8 > "$STUB/egress-real.sleep"
  cat "$TEST_TEMP/pipe" > "$TEST_TEMP/out" 3>&- &
  reader=$!
  env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real \
    > "$TEST_TEMP/pipe" 2>&1 < /dev/null 3>&- &
  pid=$!
  n=0
  while ! grep -q '^    real [0-9]*s: ' "$TEST_TEMP/out" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
  n=0
  while kill -0 "$reader" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n + 1)); done
  run kill -0 "$reader"
  assert_failure
  run echo "$rc"
  assert_output 1
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready'
  assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
  assert_line --regexp '^  ended   real: stop after [0-9]+s\. stopped by a signal$'
  # A layer that was stopped leaves no time for the next run to show.
  run grep -c '|stop|' "$TEST_TEMP/logs/last-times"
  assert_output 0
  run tail -n 1 "$TEST_TEMP/out"
  assert_output --regexp '^FAIL: stopped by a signal after '
  run cat "$CALLS"
  assert_line "bottle down check"
}

@test "check: with --logs the times of the layers are kept in that directory and nothing is made in the harness's own, without it they stand beside the runs in a directory of the check's own" {
  # The harness refuses its root when it finds it not empty and without its
  # own mark (egress-real.sh). The times once went to ~/.cleat-e2e whatever
  # --logs said, so a check that was told where to write made a later run of
  # the harness on this machine refuse. Until 2026-11-23 the logs went there
  # too when --logs named no place.
  check --only lint
  assert_success
  run cat "$TEST_TEMP/logs/last-times"
  assert_output --regexp '^quick\|0\|lint\|ok\|[0-9]+$'
  run test -e "$HOME/.cleat-e2e"
  assert_failure
  run test -e "$HOME/.cleat-e2e-check"
  assert_failure
  # With no --logs the logs go to a directory of the check's own in the
  # home directory and the times beside them. Nothing is made in the root
  # the harness keeps for itself.
  run env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --only lint
  assert_success
  assert_line --partial "  logs   $HOME/.cleat-e2e-check/"
  run cat "$HOME/.cleat-e2e-check/last-times"
  assert_output --regexp '^quick\|0\|lint\|ok\|[0-9]+$'
  run test -e "$HOME/.cleat-e2e"
  assert_failure
  # CLEAT_E2E_ROOT is the harness's root. It moves nothing of the check and
  # the check makes nothing in it.
  rm -rf "$HOME/.cleat-e2e-check"
  run env PATH="$BIN:$PATH" CLEAT_E2E_ROOT="$TEST_TEMP/a-root" bash "$TREE/test/e2e/check.sh" --only lint
  assert_success
  assert_line --partial "  logs   $HOME/.cleat-e2e-check/"
  run cat "$HOME/.cleat-e2e-check/last-times"
  assert_output --regexp '^quick\|0\|lint\|ok\|[0-9]+$'
  run test -e "$TEST_TEMP/a-root"
  assert_failure
  run test -e "$HOME/.cleat-e2e"
  assert_failure
}

@test "check: the place of its logs is no root of the harness: the real harness takes its own root after a check that was given no --logs" {
  # The real egress-real.sh is started here, with a docker first in PATH
  # that answers nothing. It reads its root before it asks the daemon
  # anything: it gets past the guard of the root, writes its mark and ends
  # at the daemon that does not answer. No daemon is reached.
  # It stands in a tree of its own with an empty file where it looks for
  # the CLI and for the Dockerfile, neither of which it gets to use.
  local h="$TEST_TEMP/harness"
  mkdir -p "$TEST_TEMP/nodocker" "$h/test/e2e/lib" "$h/bin" "$h/docker"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_TEMP/nodocker/docker"
  chmod +x "$TEST_TEMP/nodocker/docker"
  cp "$PROJECT_ROOT/test/e2e/egress-real.sh" "$h/test/e2e/egress-real.sh"
  cp "$PROJECT_ROOT/test/e2e/lib/probe.py" "$h/test/e2e/lib/probe.py"
  : > "$h/bin/cleat"
  : > "$h/docker/Dockerfile"
  run env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --only lint
  assert_success
  run env PATH="$TEST_TEMP/nodocker:$PATH" CLEAT_E2E_CLEAT= bash "$h/test/e2e/egress-real.sh"
  assert_failure 2
  refute_output --partial "was not made by this harness"
  assert_output --partial "the Docker daemon does not answer"
  run test -f "$HOME/.cleat-e2e/.cleat-e2e-root"
  assert_success
  # The same harness beside the logs of a check where they went until
  # 2026-11-23: refused, in these words. A check with --native met them
  # after the whole suite. The test below holds what spares a run that.
  rm -rf "$HOME/.cleat-e2e"
  mkdir -p "$HOME/.cleat-e2e/check/20261122-101500"
  run env PATH="$TEST_TEMP/nodocker:$PATH" CLEAT_E2E_CLEAT= bash "$h/test/e2e/egress-real.sh"
  assert_failure 2
  assert_output --partial "CLEAT_E2E_ROOT exists, is not empty and was not made by this harness: $HOME/.cleat-e2e"
}

@test "check --native: where the logs of earlier checks still stand in the harness's root and the harness never left its mark, the check stops before any layer and names the command that moves them out" {
  echo Linux > "$STUB/uname"
  mkdir -p "$HOME/.cleat-e2e/check/20261122-101500"
  check --native --only real
  assert_failure 2
  assert_output --partial "check: --native: $HOME/.cleat-e2e/check holds the logs of checks before 2026-11-23"
  assert_output --partial "Nothing was run. Move the logs out and start again: mkdir -p \"$HOME/.cleat-e2e-check\" && mv \"$HOME/.cleat-e2e/check\" \"$HOME/.cleat-e2e-check/earlier\""
  # Nothing was started and no directory was made for the logs.
  run cat "$CALLS"
  assert_output ""
  run test -e "$TEST_TEMP/logs"
  assert_failure
  # prove-bites.sh runs the harness under the same root, so a native run of
  # the bites layer alone stops the same way.
  check --native --only bites
  assert_failure 2
  assert_output --partial "check: --native: $HOME/.cleat-e2e/check holds the logs of checks before 2026-11-23"
  run cat "$CALLS"
  assert_output ""
  # The root the caller names for the harness is the one looked at.
  mkdir -p "$TEST_TEMP/a-root/check"
  CLEAT_E2E_ROOT="$TEST_TEMP/a-root" check --native --only real
  assert_failure 2
  assert_output --partial "check: --native: $TEST_TEMP/a-root/check holds the logs of checks before 2026-11-23"
  # In a bottle the harness has a root of its own, inside the bottle. And a
  # native run that starts no harness meets no guard. Neither stops.
  check --only real
  assert_success
  check --native --only lint,facts
  assert_success
  # With the mark of the harness in its root the harness takes the root
  # whatever else is in it, so the check goes on.
  : > "$HOME/.cleat-e2e/.cleat-e2e-root"
  check --native --only real
  assert_success
  rm -f "$HOME/.cleat-e2e/.cleat-e2e-root"
  # The command the stop names, as it names it: the logs are out and the
  # check runs.
  check --native --only real
  assert_failure 2
  mkdir -p "$HOME/.cleat-e2e-check"
  mv "$HOME/.cleat-e2e/check" "$HOME/.cleat-e2e-check/earlier"
  check --native --only real
  assert_success
  run test -d "$HOME/.cleat-e2e-check/earlier/20261122-101500"
  assert_success
}

@test "check: with no --logs the time a layer took is found again at the next run. A time kept at the old place inside the harness's root is not read" {
  # What bounds this test: the harness stops for three seconds before its
  # first case and a progress line is asked for every second.
  printf '%s\n' 'PAUSE 3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  mkdir -p "$HOME/.cleat-e2e/check"
  echo 'quick|0|real|ok|77' > "$HOME/.cleat-e2e/check/last-times"
  run env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready$'
  refute_output --partial "last run:"
  # The file at the old place is as it was.
  run cat "$HOME/.cleat-e2e/check/last-times"
  assert_output 'quick|0|real|ok|77'
  run cat "$HOME/.cleat-e2e-check/last-times"
  assert_output --regexp '^quick\|0\|real\|ok\|[0-9]+$'
  # The second run finds what the first kept.
  run env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready \(last run: ok after [0-9]+s\)$'
}

@test "check: what a progress line quotes from a log is cut to 120 characters, the last line of a script and the last word of the bottle tool" {
  # Off a terminal no window cuts a line. A build step inside a harness
  # writes lines of thousands of characters and each was a progress line of
  # that length every half minute.
  local x y
  x="$(printf '%*s' 3000 '' | tr ' ' x)"
  y="$(printf '%*s' 3000 '' | tr ' ' y)"
  printf '%s\n' "$x" 'PAUSE 3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  echo 3 > "$STUB/bottle-up.sleep"
  printf 'bottle: %s\n' "$y" > "$STUB/bottle-up.says"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: starting the bottle\. The bottle tool says: y{117}\.\.\.$'
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready: x{117}\.\.\.$'
  # No line of the progress is longer than its own words and the quote.
  run awk '/^    real [0-9]+s: / && length($0) > 190 { n++ } END { print n + 0 }' <<< "$output"
  assert_output 0
  # A line that is short enough is quoted whole, with no dots.
  printf '%s\n' "$(printf '%*s' 120 '' | tr ' ' z)" 'PAUSE 3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  rm -f "$STUB/bottle-up.sleep" "$STUB/bottle-up.says"
  CLEAT_E2E_PROGRESS_EVERY=1 check --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready: z{120}( \(last run: ok after [0-9]+s\))?$'
}

@test "check: the status line is cut to a window of any width and a window that says no width at all is taken for 80 columns" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # A window under 20 columns was taken for one of 80: every status line was
  # sent 79 columns wide, wrapped and scrolled the window a line a second.
  printf '%s\n' 'PAUSE 3' 'ok    E01   shape   0s' 'PASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux' > "$STUB/egress-real.out"
  check_in_terminal 24x15 --only real
  assert_success
  run cat "$TEST_TEMP/terminal.out"
  # 14 characters in a window of 15.
  assert_line --regexp '^<CR>    real ([0-9]s: 0|[0-9][0-9]s: )<EL>$'
  run awk '/^<CR>    / { sub(/^<CR>/, ""); sub(/<EL>$/, ""); if (length($0) > 14) n++ } END { print n + 0 }' "$TEST_TEMP/terminal.out"
  assert_output 0
  # A terminal that was never given a size says 0 columns. That is no width
  # to cut to: the line is sent as for 80 columns, which holds it whole.
  rm -f "$TEST_TEMP/logs/last-times"
  check_in_terminal 0x0 --only real
  assert_success
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^<CR>    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready<EL>$'
}

@test "check: a Ctrl-C typed at a status line that stands: the line is taken away before the check says that it stops the layer" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  echo Linux > "$STUB/uname"
  echo 8 > "$STUB/egress-real.sleep"
  check_in_terminal 24x60:ctrl-c --native --only real
  assert_failure 1
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^<CR>    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready<EL>'
  # A carriage return and an erase to the end of the line, then the words:
  # they stand on a row of their own and not behind the status line.
  assert_line --regexp '^<CR><EL>  stopping: the running layer was told to end'
  run tail -n 1 "$TEST_TEMP/terminal.out"
  assert_output --regexp '^FAIL: stopped by a signal after '
}

@test "check: a Ctrl-C typed while a status line is being made: the words of the stop start a clean row and the line drawn after them is taken away before the next line" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # The test above types its Ctrl-C the moment a status line stands. The
  # check had drawn the line by then and marked it as drawn one command
  # later. A signal between the two found no mark, so the words of the stop
  # were written behind the line: that test failed by chance on a busy
  # machine. The mark stands before the draw now and again behind it. This
  # test holds both with no chance in it. The check asks the terminal for
  # its width while it makes a status line, which is after the first mark
  # and before the draw. The stand-in for stty says that the check is there
  # and waits. The Ctrl-C typed then reaches it too and ends it. What bounds
  # the test: the stand-in waits five seconds for a key that is typed within
  # a twentieth of a second after its file is there.
  echo Linux > "$STUB/uname"
  echo 8 > "$STUB/egress-real.sleep"
  cat > "$BIN/stty" <<'SH'
#!/usr/bin/env bash
: > "$STUB/stty.asked"
sleep 5
echo "24 80"
SH
  chmod +x "$BIN/stty"
  check_in_terminal "24x80:ctrl-c:$STUB/stty.asked" --native --only real
  assert_failure 1
  run cat "$TEST_TEMP/terminal.out"
  # The first mark: whatever stands in the row is taken away before the
  # words, here the two characters the terminal echoed for the key.
  assert_line --regexp '^<CR><EL>  stopping: the running layer was told to end'
  # The line was drawn after the words all the same, since the signal came
  # before the draw. The second mark: it is taken away before the line that
  # says how the layer ended and that line stands on a row of its own.
  assert_line --regexp '^<CR>    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready<EL>$'
  assert_line --regexp '^<CR><EL>  ended   real: stop after [0-9]+s\. stopped by a signal$'
  run tail -n 1 "$TEST_TEMP/terminal.out"
  assert_output --regexp '^FAIL: stopped by a signal after '
}

@test "check: a reader of its output that goes away does not end the check: the layer runs to its end, the bottle is removed and nothing is left" {
  # ./test/e2e/check.sh | head -n 5. head has its lines and leaves. The next
  # line of the check is written into a pipe nobody reads, which is a signal
  # that ended the check on the spot: the layer ran on with nobody left to
  # stop it and the bottle stayed on the daemon. The check wrote such a line
  # only between two layers once. Now that it says where a layer is it
  # writes one a second here. What bounds this test: the harness runs four
  # seconds and the reader leaves before it has started.
  echo 4 > "$STUB/egress-real.sleep"
  mkfifo "$TEST_TEMP/pipe"
  head -n 5 "$TEST_TEMP/pipe" > "$TEST_TEMP/out" 3>&- &
  reader=$!
  env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real \
    > "$TEST_TEMP/pipe" 2> "$TEST_TEMP/err" < /dev/null 3>&- &
  pid=$!
  rc=0
  wait "$pid" || rc=$?
  # The reader took five lines, the last of them before the bottle started.
  run kill -0 "$reader"
  assert_failure
  run tail -n 1 "$TEST_TEMP/out"
  assert_output --partial "  starting the bottle check"
  # The check ran to its end and its exit status is its verdict.
  run echo "$rc"
  assert_output 0
  run cat "$CALLS"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  assert_line "bottle down check"
  run grep -c '^PASS: 3 ok' "$TEST_TEMP/logs/real.out"
  assert_output 1
  # Nothing of the layer is left.
  run kill -0 "$(cat "$STUB/egress-real.pid")"
  assert_failure
  # One line on stderr says what happened. Nothing there is from bash.
  run cat "$TEST_TEMP/err"
  assert_output "check: nothing reads the output of this check any more, so no more of it is written. Nothing else changes: its exit status is its verdict and its logs are in $TEST_TEMP/logs"
  # Without the progress the check writes between two layers only, as it
  # always did. It died of the same signal there, at its first line after
  # the layer. That line is written by another line of the script than a
  # line of the progress is. The same holds for it.
  : > "$CALLS"
  echo 1 > "$STUB/egress-real.sleep"
  head -n 5 "$TEST_TEMP/pipe" > "$TEST_TEMP/out" 3>&- &
  # The check is started with a descriptor 9 of the caller's here. While a
  # layer is watched the check keeps its real stderr under that number and
  # at no other time, so it closes one it was started with: the line goes
  # to stderr and not into whatever the caller had there.
  env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real --no-progress \
    > "$TEST_TEMP/pipe" 2> "$TEST_TEMP/err" < /dev/null 3>&- 9> "$TEST_TEMP/nine" &
  pid=$!
  rc=0
  wait "$pid" || rc=$?
  run echo "$rc"
  assert_output 0
  run cat "$CALLS"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  assert_line "bottle down check"
  run cat "$TEST_TEMP/err"
  assert_output "check: nothing reads the output of this check any more, so no more of it is written. Nothing else changes: its exit status is its verdict and its logs are in $TEST_TEMP/logs"
  run cat "$TEST_TEMP/nine"
  assert_output ""
  # Once the reader has left nothing more is written to it. That shows where
  # the check was started with the signal of a broken pipe ignored, as some
  # job runners start their jobs: a shell cannot catch a signal it was
  # started without. The rows of the table are written by a loop in a shell
  # of its own, which lives through a failed write there and says so, a line
  # of bash a row. With the signal at its default that loop dies of it
  # without a word, so only this part can tell whether the check went on
  # writing.
  : > "$CALLS"
  head -n 5 "$TEST_TEMP/pipe" > "$TEST_TEMP/out" 3>&- &
  env PATH="$BIN:$PATH" bash -c 'trap "" PIPE; exec bash "$@"' _ "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real --no-progress \
    > "$TEST_TEMP/pipe" 2> "$TEST_TEMP/err" < /dev/null 3>&- &
  pid=$!
  rc=0
  wait "$pid" || rc=$?
  run echo "$rc"
  assert_output 0
  run cat "$CALLS"
  assert_line "bottle down check"
  run cat "$TEST_TEMP/err"
  assert_output "check: nothing reads the output of this check any more, so no more of it is written. Nothing else changes: its exit status is its verdict and its logs are in $TEST_TEMP/logs"
}

@test "check: a Ctrl-C typed while the output goes through tee, which the Ctrl-C ends first, still stops the layer and removes the bottle" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # ./test/e2e/check.sh 2>&1 | tee log is how a person keeps what a long
  # run said. The Ctrl-C of the terminal goes to tee as well, which dies of
  # it. The first thing the check then did was to write that it stops the
  # layer, into a pipe nobody read any more: it died there, before the layer
  # was told anything and with the bottle on the daemon. Here stderr goes
  # into the same pipe, so the one line that says the reader is gone has
  # nowhere to go either and that too must end nothing.
  echo 8 > "$STUB/egress-real.sleep"
  ctrl_c_tool
  # The shell around the pipeline outlives the Ctrl-C to write down how
  # check.sh ended. A signal it catches is at its default in the two.
  run python3 "$TEST_TEMP/ctrl-c.py" "$STUB/egress-real.started" \
    env PATH="$BIN:$PATH" bash -c 'trap : INT; bash "$1" --logs "$2" --only real 2>&1 | tee "$3" > /dev/null; echo "${PIPESTATUS[0]}" > "$4"' \
    _ "$TREE/test/e2e/check.sh" "$TEST_TEMP/logs" "$TEST_TEMP/tee.out" "$TEST_TEMP/check.rc"
  run cat "$TEST_TEMP/check.rc"
  assert_output 1
  run cat "$CALLS"
  assert_line "bottle down check"
  run kill -0 "$(cat "$STUB/egress-real.pid")"
  assert_failure
}

@test "check: a program a layer starts and a tool the check asks still die of a pipe that breaks, a layer's also where the check was started with that signal ignored" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # The check catches the signal of a broken pipe for itself. What a shell
  # ignores every program under it ignores too and tests of the suite count
  # on a pipe that breaks, so the signal is caught and never ignored.
  cat > "$TREE/test.sh" <<'SH'
#!/usr/bin/env bash
st="$(bash -c 'yes 2>/dev/null | head -n 1 > /dev/null; echo "${PIPESTATUS[0]}"')"
printf '1..1\n'
if [ "$st" = 141 ]; then echo "ok 1 a pipe that broke ended its writer"; else echo "not ok 1 the writer ended with $st"; fi
SH
  : > "$STUB/bottle-ls.probe"
  # The check is started with the signal at its default, as a terminal
  # starts a command, whatever bats itself was started with. A shell cannot
  # give back a signal that was ignored when it started. python3 can.
  cat > "$TEST_TEMP/pipe-default.py" <<'PY'
import os, signal, sys
signal.signal(signal.SIGPIPE, signal.SIG_DFL)
os.execvp(sys.argv[1], sys.argv[1:])
PY
  run "$(command -v python3)" "$TEST_TEMP/pipe-default.py" env PATH="$BIN:$PATH" \
    CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd-check" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only unit,real
  assert_success
  assert_line --regexp '^  unit +ok .* 1 passed'
  run cat "$STUB/bottle-ls.pipe"
  assert_output 141
  # A shell that was started with the signal ignored can never give it back
  # by itself. The launcher of a layer does.
  run env PATH="$BIN:$PATH" bash -c 'trap "" PIPE; exec bash "$@"' _ "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only unit
  assert_success
  assert_line --regexp '^  unit +ok .* 1 passed'
}

@test "check: a layer that a signal killed brings no word of bash: stderr stays empty and the row of the layer says how it ended" {
  # A layer whose own process dies of a signal the check does not catch (a
  # kill -9, a kill for want of memory, a crash) made the check's bash write
  # its notice of a job that ended so: "check.sh: line 544: 2531888 Killed
  # as_own_group ...". Without the progress the wait for the layer takes
  # that notice with its stderr closed. With the progress the shell met the
  # death between two sleeps, with its own stderr open. The watch of a layer
  # now runs with stderr closed too. What bounds this test: the stand-in
  # kills itself three seconds after its first row and a progress line is
  # asked for every second.
  local sig
  echo Linux > "$STUB/uname"
  for sig in KILL USR1; do
    echo "$sig" > "$STUB/egress-real.dies-of"
    run bash -c 'err="$1"; shift; "$@" 2> "$err"' _ "$TEST_TEMP/err" env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 \
      bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --native --only real
    assert_failure 1
    assert_line --regexp '^    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial'
    # 137 is a death by KILL. USR1 is signal 10 on Linux and 30 on macOS.
    assert_line --regexp '^  real +FAIL +[0-9]+s +native +egress-real\.sh ended with (137|138|158) and printed no verdict, see real\.out$'
    run cat "$TEST_TEMP/err"
    assert_output ""
    # The same with no progress, where the wait always took the notice.
    run bash -c 'err="$1"; shift; "$@" 2> "$err"' _ "$TEST_TEMP/err" env PATH="$BIN:$PATH" \
      bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --native --only real --no-progress
    assert_failure 1
    assert_line --regexp '^  real +FAIL +[0-9]+s +native +egress-real\.sh ended with (137|138|158) and printed no verdict, see real\.out$'
    run cat "$TEST_TEMP/err"
    assert_output ""
  done
}

@test "check: on a terminal a layer that a signal killed leaves its status line to the line of its end and no word of bash stands behind it" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # On a terminal the notice of bash was written behind the status line
  # that stood there and both stayed on that row.
  echo Linux > "$STUB/uname"
  echo KILL > "$STUB/egress-real.dies-of"
  check_in_terminal 24x80 --native --only real
  assert_failure 1
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^<CR>    real [0-9]+s: 1 of 3 cases done, 0 failed, now E20: a denial<EL>$'
  assert_line --regexp '^<CR><EL>  ended   real: FAIL after [0-9]+s\. egress-real\.sh ended with 137 and printed no verdict, see real\.out$'
  refute_output --partial "Killed"
  refute_output --partial "as_own_group"
  # Every status line ends at its erase: nothing was written behind one.
  run grep -c -E '^<CR>    real .*<EL>.' "$TEST_TEMP/terminal.out"
  assert_output 0
}

@test "check: started with stderr closed it still says where a layer is" {
  # The watch of a layer keeps the real stderr under descriptor 9 (see the
  # two tests above). A caller that closed stderr (2>&-, some job runners)
  # left nothing to keep. bash 3.2 takes a copy of a closed
  # descriptor for a redirection that failed and does not call the function
  # behind it: the watch never ran and the check said nothing while a layer
  # ran. bash 5 calls it, so only a bash 3.2 fails this test on that line.
  # What bounds it: the harness runs four seconds and a line is asked for
  # every second.
  echo 4 > "$STUB/egress-real.sleep"
  run env PATH="$BIN:$PATH" CLEAT_E2E_PROGRESS_EVERY=1 bash -c 'exec "$@" 2>&-' _ \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real
  assert_success
  assert_line --regexp '^    real [0-9]+s: 0 of 3 cases done, 0 failed, getting ready'
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed'
}

# Two tests below put a probe into the check without a changed line of it.
# bash reads the file BASH_ENV names before it reads a script. A trap on
# DEBUG set there runs before every command of the script. So a test can act
# at one exact place of the check: a signal or a reader that leaves comes
# between two lines that follow each other, where no timing could put it.
# The file takes BASH_ENV away first, so nothing the check starts reads it.

@test "check: a signal acted on in the moment between the start of a command and the note of it is passed on to that command" {
  # run_logged starts nothing once the check was told to stop. A signal that
  # bash acts on behind that guard and before the line that notes the
  # command's process found no command to tell. It marked the stop and the
  # command that was started in that moment ran to its own end: the harness
  # of six minutes behind a Ctrl-C. A hairline, one fork wide, so the probe
  # puts the signal there: before the note of the harness, once the harness
  # has started. With the probe's functrace the trap also runs in the
  # functions of the check.
  echo Linux > "$STUB/uname"
  : > "$STUB/egress-real.cleans-up"
  cat > "$TEST_TEMP/probe.bash" <<'SH'
unset BASH_ENV
set -o functrace
check_probe() {
  [ "$BASH_COMMAND" = 'CHILD=$!' ] || return 0
  case "${log:-}" in */real.out) ;; *) return 0 ;; esac
  [ ! -e "$STUB/probe.fired" ] || return 0
  : > "$STUB/probe.fired"
  local n=0
  while [ ! -e "$STUB/egress-real.started" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  kill -TERM $$
}
trap check_probe DEBUG
SH
  run env PATH="$BIN:$PATH" BASH_ENV="$TEST_TEMP/probe.bash" \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --native --only real
  assert_failure 1
  assert_line --regexp '^  real +stop +[0-9]+s +native +stopped by a signal$'
  run ls "$STUB/probe.fired"
  assert_success
  # The harness was told: its handler ran and it never came to its verdict.
  # Left alone it ends eight seconds later with a line PASS.
  run cat "$CALLS"
  assert_line "egress-real cleanup started"
  assert_line "egress-real cleanup done"
  run cat "$TEST_TEMP/logs/real.out"
  refute_output --partial "PASS: 3 ok"
  run kill -0 "$(cat "$STUB/egress-real.child")"
  assert_failure
}

@test "check: a reader that leaves at the empty line before the table brings no word of bash" {
  # ./test/e2e/check.sh --only lint | head -n 6. The sixth line is the empty
  # one before the table. The head of the table was the one line this shell
  # wrote neither through say nor into /dev/null, so a reader that left just
  # there made bash say "check.sh: line 1255: printf: write error: Broken
  # pipe" on stderr: some runs of thirty, by chance. Here the check holds the
  # reading end of its own output and the probe closes it behind the empty
  # line, before the next line of the script. No chance in it.
  mkfifo "$TEST_TEMP/pipe"
  cat > "$TEST_TEMP/probe.bash" <<'SH'
unset BASH_ENV
PROBE_AT=""
check_probe() {
  case "$PROBE_AT" in
    "") if [ "$BASH_COMMAND" = 'say ""' ]; then PROBE_AT=behind; fi ;;
    behind) PROBE_AT=done; exec 7<&-; : > "$STUB/probe.fired" ;;
  esac
}
trap check_probe DEBUG
SH
  # Descriptor 5 opens the pipe both ways first, so that neither of the two
  # that follow waits for the other. 7 is the reading end, the output goes
  # into the writing end.
  run bash -c 'exec 5<> "$1"; exec 7< "$1" 8> "$1" 5>&-; err="$2"; shift 2; exec "$@" >&8 8>&- 2> "$err"' _ \
    "$TEST_TEMP/pipe" "$TEST_TEMP/err" env PATH="$BIN:$PATH" BASH_ENV="$TEST_TEMP/probe.bash" \
    bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only lint
  assert_success
  run ls "$STUB/probe.fired"
  assert_success
  # One line on stderr says that the reader left. Nothing there is from bash.
  run cat "$TEST_TEMP/err"
  assert_output "check: nothing reads the output of this check any more, so no more of it is written. Nothing else changes: its exit status is its verdict and its logs are in $TEST_TEMP/logs"
}

@test "check: at the default interval a layer of three seconds gets the line of its end and no line before it" {
  echo 3 > "$STUB/egress-real.sleep"
  check --only real
  assert_success
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed'
  refute_line --regexp '^    real [0-9]+s: '
}

@test "check: an interval of 08 seconds is the decimal number it looks like and does not end the check, an interval of nothing but zeros is the default" {
  # bash reads a number that begins with a zero as an octal one and 08 as a
  # broken number. The interval was checked for digits and then added to a
  # time: with 08 that was an error of bash which dropped the whole loop of
  # the layers. The check ended in its first second with FAIL: no layer ran
  # and removed a bottle that was still starting. It is eight seconds. What
  # bounds this test: the harness runs eleven seconds, three more than the
  # interval, so a line of the progress comes while it runs and none can
  # come in the first eight.
  echo 11 > "$STUB/egress-real.sleep"
  CLEAT_E2E_PROGRESS_EVERY=08 check --only real
  assert_success
  refute_output --partial "value too great"
  assert_line --regexp '^    real ([89]|1[0-9])s: 0 of 3 cases done, 0 failed, getting ready$'
  refute_line --regexp '^    real [0-7]s: '
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed'
  run last_line
  assert_output --regexp '^PASS: 1 layers ok, 9 not run\.'
  run cat "$CALLS"
  assert_line "egress-real --assume-validated --only E01,E20,E90"
  # Zeros alone are no interval, as one zero is none: thirty seconds, not a
  # line at every look. A harness of two seconds gets none.
  echo 2 > "$STUB/egress-real.sleep"
  CLEAT_E2E_PROGRESS_EVERY=00 check --only real
  assert_success
  assert_line --regexp '^  ended   real: ok after [0-9]+s\. 3 ok, 0 failed'
  refute_line --regexp '^    real [0-9]+s: '
}

@test "check: a signal while the bottle starts ends the run there: the tree is not copied in and the harness is never started" {
  # A command that was stopped under the progress ends with what a wait
  # that a signal ended says, whatever the command itself goes on to end
  # with. Taken for a success it let the check copy the tree in and run the
  # whole harness before it said that it had been stopped. Without the
  # progress the wait itself says so. Both ways are held. Since 2026-11-23
  # nothing is started behind a stop whatever a command ended with, so the
  # copy and the harness no longer tell the two apart. What does: a start
  # that was stopped is no start that went well, so what the bottle tool
  # had said by then is not passed on as the words of one.
  local how
  for how in "" --no-progress; do
    : > "$CALLS"
    rm -f "$TEST_TEMP/out"
    echo 8 > "$STUB/bottle-up.sleep"
    printf 'bottle: building cleat-e2e-engine:abc123 from an engine directory (about a minute)\n' > "$STUB/bottle-up.says"
    # Descriptor 3 is closed so that bats does not wait for the stand-in's sleep.
    # shellcheck disable=SC2086
    env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real $how \
      > "$TEST_TEMP/out" 2>&1 < /dev/null 3>&- &
    pid=$!
    n=0
    while ! grep -q '^bottle up ' "$CALLS" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    kill -TERM "$pid"
    rc=0
    wait "$pid" || rc=$?
    run echo "$rc"
    assert_output "1"
    run cat "$CALLS"
    assert_line "bottle up check"
    assert_line "bottle down check"
    refute_line --partial "bottle push"
    refute_line --partial "bottle exec"
    refute_line --partial "egress-real"
    run cat "$TEST_TEMP/out"
    assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
    refute_line --partial "the bottle tool:"
    run tail -n 1 "$TEST_TEMP/out"
    assert_output --regexp '^FAIL: stopped by a signal after '
  done
}

@test "check: a signal while the box image is copied into a new bottle ends the run there: the harness is neither started nor asked for its list" {
  # A signal while the bottle tool copies the box image ends the copy. A
  # copy that failed is no failure, so the check went on: it started the
  # harness with nobody left to stop it and the cases ran to their end,
  # six minutes on a Mac behind the line that says the layer was told to
  # end. With the progress and without.
  local how
  for how in "" --no-progress; do
    : > "$CALLS"
    rm -f "$TEST_TEMP/out" "$STUB/egress-real.lists"
    echo 8 > "$STUB/bottle-seed.sleep"
    # Descriptor 3 is closed so that bats does not wait for the stand-in's sleep.
    # shellcheck disable=SC2086
    env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" --only real $how \
      > "$TEST_TEMP/out" 2>&1 < /dev/null 3>&- &
    pid=$!
    n=0
    while ! grep -q '^bottle seed ' "$CALLS" 2>/dev/null && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    kill -TERM "$pid"
    rc=0
    wait "$pid" || rc=$?
    run echo "$rc"
    assert_output "1"
    run cat "$CALLS"
    assert_line "bottle up check"
    assert_line "bottle push check $TREE cli"
    assert_line "bottle seed check"
    assert_line "bottle down check"
    refute_line --partial "bottle exec"
    refute_line --partial "egress-real"
    # The harness was asked for its list once, for the cases of the quick
    # check, before the bottle. Nothing asked it again behind the stop.
    run grep -c asked "$STUB/egress-real.lists"
    assert_output 1
    run cat "$TEST_TEMP/out"
    assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
    run tail -n 1 "$TEST_TEMP/out"
    assert_output --regexp '^FAIL: stopped by a signal after '
  done
}

# check.sh in the background and one TERM for it as soon as <file> is there.
# Its exit status is left in rc and what it wrote in $TEST_TEMP/out.
# Descriptor 3 is closed so that bats does not wait for a stand-in's sleep.
stopped_at() {                           # <file> <argument of check.sh>...
  local mark="$1" pid n=0
  shift
  rm -f "$TEST_TEMP/out"
  env PATH="$BIN:$PATH" bash "$TREE/test/e2e/check.sh" --logs "$TEST_TEMP/logs" "$@" \
    > "$TEST_TEMP/out" 2>&1 < /dev/null 3>&- &
  pid=$!
  while [ ! -e "$mark" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
  kill -TERM "$pid"
  rc=0
  wait "$pid" || rc=$?
}

@test "check: a signal that comes between two commands of a layer starts nothing more: not the tests, not the bottle and not the harness" {
  # A signal that comes while a command of a layer runs ends that command.
  # One that comes while the check itself works (it counts the tests of a
  # file, asks the daemon for its bottles, asks a script for its list)
  # finds no command to tell. The next command was started all the same and
  # nobody was left to stop it: the unit layer of half an hour, a bottle,
  # the harness. What bounds each part: the stand-in the check asks waits
  # two seconds and the signal is sent as soon as its file is there. bash
  # acts on it when that stand-in has ended.
  #
  # 1. While the check counts the tests of the unit files: that grep is the
  # one of the check with -c and -E. The first of them waits.
  cat > "$BIN/grep" <<'SH'
#!/usr/bin/env bash
if [ "$1" = -c ] && [ "$2" = -E ] && [ ! -e "$STUB/grep.asked" ]; then : > "$STUB/grep.asked"; sleep 2; fi
PATH="${PATH#*:}" exec grep "$@"
SH
  chmod +x "$BIN/grep"
  stopped_at "$STUB/grep.asked" --only unit
  rm -f "$BIN/grep"
  run echo "$rc"
  assert_output "1"
  # Nothing at all was started: not the suite's test.sh, no other tool.
  run cat "$CALLS"
  assert_output ""
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^  unit +stop +[0-9]+s +here +stopped by a signal$'
  run cat "$TEST_TEMP/logs/unit.out"
  assert_output "check: not started, the check had been told to stop"
  run tail -n 1 "$TEST_TEMP/out"
  assert_output --regexp '^FAIL: stopped by a signal after '
  # 2. While the daemon is asked for its bottles: none is started, so none
  # is this run's to remove. With the progress and without.
  local how
  echo 2 > "$STUB/bottle-ls.sleep"
  for how in "" --no-progress; do
    : > "$CALLS"
    rm -f "$STUB/bottle-ls.started"
    # shellcheck disable=SC2086
    stopped_at "$STUB/bottle-ls.started" --only real $how
    run echo "$rc"
    assert_output "1"
    # No verb of the bottle tool that changes anything, no harness.
    run cat "$CALLS"
    assert_output ""
    run cat "$TEST_TEMP/out"
    refute_line --partial "starting the bottle"
    assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
    run tail -n 1 "$TEST_TEMP/out"
    assert_output --regexp '^FAIL: stopped by a signal after '
  done
  rm -f "$STUB/bottle-ls.sleep"
  # 3. While the harness is asked for its list, with the bottle up and the
  # tree in it: the harness is not started and no evidence of a run is
  # looked for in the bottle, which is removed.
  : > "$CALLS"
  echo 2 > "$STUB/egress-real.list-sleep"
  stopped_at "$STUB/egress-real.list-started" --full --only real
  run echo "$rc"
  assert_output "1"
  run cat "$CALLS"
  assert_line "bottle up check"
  assert_line "bottle down check"
  refute_line --partial "bottle exec"
  refute_line --partial "bottle pull"
  refute_line --partial "egress-real"
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^  real +stop +[0-9]+s +bottle +stopped by a signal$'
  # 4. The same on this machine's own daemon without the progress: the
  # guard of a command holds whether the progress watches or not.
  : > "$CALLS"
  rm -f "$STUB/egress-real.list-started"
  echo Linux > "$STUB/uname"
  stopped_at "$STUB/egress-real.list-started" --native --no-progress --only real
  run echo "$rc"
  assert_output "1"
  # Nothing was started on the daemon: no harness, no tool of the bottle.
  # The log says so. A harness started after the stop and told at once
  # leaves no line in the calls, but its log holds no such line.
  run cat "$CALLS"
  assert_output ""
  run cat "$TEST_TEMP/logs/real.out"
  assert_output "check: not started, the check had been told to stop"
  run cat "$TEST_TEMP/out"
  assert_line --regexp '^  real +stop +[0-9]+s +native +stopped by a signal$'
}

@test "check: on a terminal what the bottle tool said stands on a row of its own once its command has ended and not behind the status line" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # The words of the bottle tool are printed when its command has ended.
  # They do not go through the function that takes a status line away
  # first, so the watch of a command takes its own line away when it ends.
  echo 3 > "$STUB/bottle-up.sleep"
  printf 'bottle: building cleat-e2e-engine:abc123 from an engine directory (about a minute)\n' > "$STUB/bottle-up.says"
  check_in_terminal 24x120 --only real
  assert_success
  run cat "$TEST_TEMP/terminal.out"
  assert_line --regexp '^<CR>    real [0-9]+s: starting the bottle\. The bottle tool says: building cleat-e2e-engine:abc123 '
  assert_line "<CR><EL>  the bottle tool: building cleat-e2e-engine:abc123 from an engine directory (about a minute)"
}

@test "check: a script whose own text does not name the flag is never asked for its list: it is started once and the progress says the last line it wrote" {
  # The list of a script's cases is asked on this machine, outside the
  # bottle and before the layer. A script that took the word for nothing
  # would run its cases there. So the word goes only to a script whose own
  # text names it, as the two other flags do.
  cat > "$TREE/test/e2e/egress-claude.sh" <<'SH'
#!/usr/bin/env bash
# A case script of another hand that reads no argument at all.
printf 'egress-claude %s\n' "$*" >> "$CALLS"
echo "probing the stand-in model"
sleep 3
echo "PASS: 2 ok, 0 failed, 0 known gaps still open. Cases run: 2, in 3s, on engine-linux"
SH
  chmod +x "$TREE/test/e2e/egress-claude.sh"
  CLEAT_E2E_PROGRESS_EVERY=1 check --full --only claude
  assert_success
  assert_line --regexp '^    claude [0-9]+s: its last line: probing the stand-in model$'
  assert_line --regexp '^  ended   claude: ok after [0-9]+s\. 2 ok, 0 failed'
  run grep -c '^egress-claude' "$CALLS"
  assert_output 1
  run grep -c -e '--list' "$CALLS"
  assert_output 0
}

@test "check: the tests of this file hold whatever the caller of bats exported, the two variables of the progress among them" {
  # check.sh hands its environment to its layers and the unit layer is this
  # file. So CLEAT_E2E_PROGRESS=0 ./test/e2e/check.sh, the variable that
  # does what --no-progress does, once failed every test of the progress
  # here, half an hour into the run. A job of CI that sets the variable
  # failed the same way. setup takes both variables out of the environment
  # of every test. Held as a caller meets it: bats is started again on the
  # test above with both exported, which fails that test under either one.
  run env CLEAT_E2E_PROGRESS=0 CLEAT_E2E_PROGRESS_EVERY=1 \
    "$PROJECT_ROOT/test/bats/bin/bats" -f "at the default interval a layer of three seconds" "$BATS_TEST_FILENAME"
  assert_success
  assert_line "1..1"
  assert_line --regexp '^ok 1 check: at the default interval a layer of three seconds '
}

@test "check: the test of a pipe that breaks holds where bats itself was started with that signal ignored" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # Some CI runners and service managers start their steps with the signal
  # of a broken pipe ignored and every program under them inherits that. The
  # test of a tool the check asks counted on the default: started so it read
  # 1 where it expects 141. It starts its check with the default now. Held
  # as such a caller meets it: bats is started again with the signal ignored.
  run bash -c 'trap "" PIPE; exec "$@"' _ \
    "$PROJECT_ROOT/test/bats/bin/bats" -f "a program a layer starts and a tool the check asks" "$BATS_TEST_FILENAME"
  assert_success
  assert_line "1..1"
  assert_line --regexp '^ok 1 check: a program a layer starts and a tool the check asks '
}

@test "check: the tests that type a Ctrl-C hold where bats itself was started with the interrupt ignored" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # A script's background command starts with the interrupt ignored and
  # every program under it inherits that: a queue of test runs that was
  # detached from its terminal, a step of a service manager. A shell cannot
  # catch a signal it was started without, so under such a caller the check
  # never heard the Ctrl-C a test typed and each of these tests failed. The
  # two small terminal programs give the interrupt its default back before
  # they become the command, as a terminal starts one. Held as such a caller
  # meets it: bats is started again with the interrupt ignored, on one test
  # of each program.
  run bash -c 'trap "" INT; exec "$@"' _ \
    "$PROJECT_ROOT/test/bats/bin/bats" -f "a Ctrl-C typed (while the bottle is removed|at a status line that stands)" "$BATS_TEST_FILENAME"
  assert_success
  assert_line "1..2"
  assert_line --regexp '^ok [12] check: a Ctrl-C typed while the bottle is removed '
  assert_line --regexp '^ok [12] check: a Ctrl-C typed at a status line that stands'
}

# ── the CLI under test never written into a reader that leaves early ────────

# egress-real.sh took the first host of a pack as
# $(cli_eval '_egress_pack_hosts rust' | head -n 1). The head left after one
# line, the CLI's printf went on writing and bash 3.2 said "printf: write
# error: Broken pipe" four times into the log of the macOS runner (E18 and
# E24). The guard of the tree reads these scripts for the writers that run
# the CLI (cli_eval, xeval). Their own printf into a grep -q is not read:
# they run without pipefail, so it risks no wrong answer.
@test "e2e scripts: no function that runs the CLI under test is piped into a reader that leaves early" {
  local awkf="$PROJECT_ROOT/test/fixtures/pipe_into_leaver.awk" f
  local files=()
  for f in "$PROJECT_ROOT"/test/e2e/*.sh "$PROJECT_ROOT"/test/e2e/lib/*.sh "$PROJECT_ROOT"/test/manual/*.sh \
    "$PROJECT_ROOT"/test/manual/egress-release.d/*.sh; do
    files+=("$f")
  done
  assert [ "${#files[@]}" -gt 20 ]
  run env LC_ALL=C awk -v writers='cli_eval|xeval' -f "$awkf" "${files[@]}"
  assert_success
  assert_output ""
  # The guard in that mode finds the shape and passes what reads to the end
  # or is no writer of the CLI.
  cat > "$TEST_TEMP/shape.sh" <<'SH'
  sub="$(cli_eval '_egress_pack_hosts github-objects all' | head -n 1)"
  xeval "label" 'f' | grep -q here || fail "x"
  cli_eval 'g' | sed 3q
  all="$(cli_eval '{ a; b; } | grep -v "^$" | LC_ALL=C sort -u' "$x")"
  sub="$(cli_eval 'f')"
  printf '%s\n' "$OUT" | grep -q there
SH
  run env LC_ALL=C awk -v writers='cli_eval|xeval' -f "$awkf" "$TEST_TEMP/shape.sh"
  assert_failure 1
  assert_line --regexp '^.*shape\.sh:1: head leaves when it has its lines: '
  assert_line --regexp '^.*shape\.sh:2: grep -q and grep -m leave at a match: '
  assert_line --regexp '^.*shape\.sh:3: this sed quits at a line: '
  assert_equal "${#lines[@]}" 3
}

# ── portlint: the tripwire ───────────────────────────────────────────────────

@test "portlint: every script a Mac run executes is free of GNU-only forms and parses under every bash here" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  run python3 "$PORTLINT"
  assert_success
  # The words of a clean run claim no more than the rules can know.
  assert_line --partial "no finding by the rules"
  refute_output --partial "nothing a Mac lacks"
}

@test "portlint: each rule finds the line written for it and leaves the look-alikes alone" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  run python3 "$PORTLINT" --self-test
  assert_success
  assert_line --regexp '^self-test: ok, [0-9]+ rules, '
}

@test "portlint: a GNU-ism planted in a copy of the harness is named with its line" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  cp "$PROJECT_ROOT/test/e2e/prove-bites.sh" "$TEST_TEMP/copy.sh"
  printf '%s\n' 'sed -i "s/a/b/" "$WORK/x"' 'owner="$(stat -c %u "$WORK")"' >> "$TEST_TEMP/copy.sh"
  n="$(grep -c '' "$TEST_TEMP/copy.sh")"
  run python3 "$PORTLINT" "$TEST_TEMP/copy.sh"
  assert_failure 1
  assert_line --partial "copy.sh:$((n - 1)): [sed-in-place]"
  assert_line --partial "copy.sh:$n: [stat-c]"
  assert_line --partial "portlint: 2 finding(s) in 1 file(s)"
}

@test "portlint: a GNU form inside a program inside a quoted command substitution is found, on one line and over several" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  cat > "$TEST_TEMP/subst.sh" <<'SH'
#!/usr/bin/env bash
a="$(awk '{ print gensub(/a/, 1, 2) }' file)"
b="$(awk '{ print gensub(/a/, "b", "g") }' file)"
c="$(sed 's/a\|b/c/' file)"
d="$(awk '
  { n = strtonum($1) }
  END { print n }' file)"
e="$(tail -n +2 file | head -c -1)"
sleep infinity &
f="$(awk -F: '$1 > 3 { n++ } END { print n + 0 }' file)"
SH
  run python3 "$PORTLINT" --no-syntax "$TEST_TEMP/subst.sh"
  assert_failure 1
  assert_line --partial "subst.sh:2: [awk-gnu]"
  assert_line --partial "subst.sh:3: [awk-gnu]"
  assert_line --partial "subst.sh:4: [bre-gnu-repeat]"
  assert_line --partial "subst.sh:6: [awk-gnu]"
  assert_line --partial "subst.sh:8: [head-negative]"
  assert_line --partial "subst.sh:9: [sleep-infinity]"
  refute_output --partial "subst.sh:10:"
  assert_line --partial "portlint: 6 finding(s) in 1 file(s)"
}

@test "portlint: pty_screens.bats is read where the tree has it" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # The lint reads the tree it sits in. A copy of it in a tree of one file.
  mkdir -p "$TEST_TEMP/t/test/e2e/lib" "$TEST_TEMP/t/test/unit"
  cp "$PORTLINT" "$TEST_TEMP/t/test/e2e/lib/portlint.py"
  printf '%s\n' '#!/usr/bin/env bats' '@test "a frame" {' '  n="$(nproc)"' '}' > "$TEST_TEMP/t/test/unit/pty_screens.bats"
  run python3 "$TEST_TEMP/t/test/e2e/lib/portlint.py" --list
  assert_success
  assert_line "checked     test/unit/pty_screens.bats"
  run python3 "$TEST_TEMP/t/test/e2e/lib/portlint.py" --no-syntax
  assert_failure 1
  assert_line --partial "test/unit/pty_screens.bats:3: [gnu-only-tool]"
}

@test "portlint: a script that does not parse is a finding and --no-syntax leaves the parse out" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  printf '%s\n' '#!/usr/bin/env bash' 'if true; then' > "$TEST_TEMP/broken.sh"
  run python3 "$PORTLINT" "$TEST_TEMP/broken.sh"
  assert_failure 1
  assert_line --partial "broken.sh:0: [syntax] does not parse under bash"
  run python3 "$PORTLINT" --no-syntax "$TEST_TEMP/broken.sh"
  assert_success
}

@test "portlint: the linux-only mark leaves a file unchecked and the last line names it" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  printf '%s\n' '#!/usr/bin/env bash' '# portlint: linux-only, it runs inside the bottle' 'nproc' > "$TEST_TEMP/inbottle.sh"
  run python3 "$PORTLINT" "$TEST_TEMP/inbottle.sh"
  assert_success
  assert_line --partial "1 marked linux-only and not checked ($TEST_TEMP/inbottle.sh)"
  printf '%s\n' '#!/usr/bin/env bash' 'nproc' > "$TEST_TEMP/onhost.sh"
  run python3 "$PORTLINT" "$TEST_TEMP/onhost.sh"
  assert_failure 1
  assert_line --partial "onhost.sh:2: [gnu-only-tool] nproc"
}

@test "portlint: host Python newer than 3.9 is a finding" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  printf '%s\n' 'import sys' 'match sys.argv:' '    case [_]:' '        pass' > "$TEST_TEMP/new.py"
  run python3 "$PORTLINT" "$TEST_TEMP/new.py"
  assert_failure 1
  assert_line --partial "[python-3.9] does not parse as Python 3.9"
}

@test "portlint: an unknown argument and a file that is not there are usage errors" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  run python3 "$PORTLINT" --frobnicate
  assert_failure 2
  run python3 "$PORTLINT" "$TEST_TEMP/not-there.sh"
  assert_failure 2
}

# ── host-facts: the engine facts ─────────────────────────────────────────────
# Every settings file below was written by hand from the key names the script
# expects. None was copied from a Mac. So these tests prove what the script
# does with those keys. They do not prove that Docker Desktop writes them:
# the header of host-facts.sh says which key names have a source.

facts() {
  run env PATH="$BIN:$PATH" HOME="$TEST_TEMP/home" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
    bash "$FACTS" "$@"
}

@test "host-facts: a settings-store.json with the keys the script expects gives the VM manager and the file sharing kind" {
  cat > "$TEST_TEMP/dd/settings-store.json" <<'JSON'
{
  "FilesharingDirectories": [
    "/Users",
    "/Volumes"
  ],
  "UseGrpcfuse": false,
  "UseLibkrun": false,
  "UseVirtualizationFramework": true,
  "UseVirtualizationFrameworkVirtioFS": true
}
JSON
  facts --no-docker
  assert_success
  assert_line --regexp '^  vm manager +Apple Virtualization framework$'
  assert_line --regexp '^  file sharing +VirtioFS$'
  assert_line --regexp "^  shared folders +2, not Docker's default list "
  assert_line --partial "read from: settings-store.json: UseVirtualizationFramework=true UseLibkrun=false"
  assert_line --regexp '^  related keys +UseGrpcfuse=false UseLibkrun=false UseVirtualizationFramework=true UseVirtualizationFrameworkVirtioFS=true$'
  assert_line --partial "! the VM manager is read from two keys that Docker's pages do not name"
}

@test "host-facts: the older settings.json with small first letters is read too" {
  printf '%s\n' '{"filesharingDirectories":["/Users"],"useGrpcfuse":true,"useVirtualizationFramework":false,"useVirtualizationFrameworkVirtioFS":false}' > "$TEST_TEMP/dd/settings.json"
  facts --no-docker
  assert_success
  assert_line --regexp '^  vm manager +not the Apple Virtualization framework'
  assert_line --regexp '^  file sharing +gRPC FUSE$'
}

@test "host-facts: Docker VMM is named when its key is on, whatever the framework key says" {
  printf '%s\n' '{"UseLibkrun": true, "UseVirtualizationFramework": true, "UseVirtualizationFrameworkVirtioFS": true, "UseGrpcfuse": true}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_success
  assert_line --regexp '^  vm manager +Docker VMM$'
  assert_line --regexp '^  file sharing +VirtioFS$'
}

@test "host-facts: VirtioFS switched on without a VM manager that carries it is not named" {
  printf '%s\n' '{"UseVirtualizationFramework": false, "UseVirtualizationFrameworkVirtioFS": true, "UseGrpcfuse": true}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_success
  assert_line --regexp '^  file sharing +gRPC FUSE$'
}

@test "host-facts: with no settings file and no app every fact is the word unknown and the exit is 0" {
  facts --no-docker --tsv "$TEST_TEMP/facts.tsv"
  assert_success
  assert_line --regexp '^  engine +unknown$'
  assert_line --regexp '^  docker desktop +unknown$'
  assert_line --regexp '^  vm manager +unknown$'
  assert_line --regexp '^  file sharing +unknown$'
  run grep -c 'unknown' "$TEST_TEMP/facts.tsv"
  assert_output "4"
}

@test "host-facts: a settings file that names neither kind says unknown and guesses nothing" {
  printf '%s\n' '{"Cpus": 8, "MemoryMiB": 8192}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_success
  assert_line --regexp '^  vm manager +unknown$'
  assert_line --regexp '^  file sharing +unknown$'
  refute_output --partial "the VM manager is read from two keys"
}

# What a fresh Docker Desktop wrote on the first CI run (4.96.3, Intel): seven
# keys, none of the VM manager or the file sharing. The process list of that
# run, as a Mac prints it.
fresh_settings() {
  printf '%s\n' '{"AutoStart": false, "DisplayedOnboarding": true, "DockerAppLaunchPath": "/Applications/Docker.app", "LastContainerdSnapshotterEnable": 1, "LicenseTermsVersion": 2, "SettingsVersion": 43, "ShowInstallScreen": false}' \
    > "$TEST_TEMP/dd/settings-store.json"
}
runner_ps() {
  printf '%s\n' \
    " 5578     /Library/PrivilegedHelperTools/com.docker.vmnetd" \
    " 5590     /Applications/Docker.app/Contents/MacOS/com.docker.backend" \
    " 5612     /Applications/Docker.app/Contents/MacOS/com.docker.${1:-virtualization}" \
    " 5614     /Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop" \
    " 5619     /System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine" \
    > "$STUB/facts-ps.out"
}
measuring_docker() {
  cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
case "$1" in
  version) echo "Docker Desktop 4.96.3 (244472)" ;;
  image) exit 0 ;;
  run) printf 'bind_fstype=fakeowner\nvirtiofs_devices=5\n' ;;
esac
exit 0
SH
  chmod +x "$BIN/docker"
  mkdir -p "$TEST_TEMP/home/.cleat-e2e"
}

@test "host-facts: a fresh install names no VM: the VM manager is read from the processes and the file sharing from what --measure measured" {
  fresh_settings
  runner_ps
  measuring_docker
  facts --tsv "$TEST_TEMP/facts.tsv" --measure cleat-mtval
  assert_success
  assert_line --regexp '^  vm manager +Apple Virtualization framework$'
  assert_line --partial "read from: the processes under Docker.app (com.docker.virtualization runs), not the settings. settings-store.json: UseVirtualizationFramework=absent UseLibkrun=absent"
  assert_line --regexp '^  file sharing +VirtioFS$'
  assert_line --partial "read from: measured in the VM (--measure), not the settings. settings-store.json: UseVirtualizationFrameworkVirtioFS=absent UseGrpcfuse=absent"
  assert_line --regexp '^  measured +VirtioFS \(the bind reads as fakeowner, 5 virtio file system devices\)$'
  # Read from the processes, so no warning about the two keys.
  refute_output --partial "the VM manager is read from two keys"
  refute_output --partial "/Applications"
  # The record the workflow step reads: both rows known, no path in it.
  run grep -c -e '^vm manager	Apple Virtualization framework	' -e '^file sharing	VirtioFS	' "$TEST_TEMP/facts.tsv"
  assert_output "2"
  run grep -c -e "/Applications" "$TEST_TEMP/facts.tsv"
  assert_output "0"
  # Docker VMM, HyperKit and QEMU by the names the driver looks for.
  runner_ps krun
  facts --no-docker
  assert_line --regexp '^  vm manager +Docker VMM$'
  runner_ps hyperkit
  facts --no-docker
  assert_line --regexp '^  vm manager +HyperKit$'
  printf '%s\n' " 77 /Applications/Docker.app/Contents/MacOS/qemu-system-x86_64" > "$STUB/facts-ps.out"
  facts --no-docker
  assert_line --regexp '^  vm manager +QEMU$'
  # Without --measure nothing measured the sharing: it stays unknown.
  runner_ps
  facts --no-docker
  assert_line --regexp '^  file sharing +unknown$'
  assert_line --partial "read from: settings-store.json: UseVirtualizationFrameworkVirtioFS=absent UseGrpcfuse=absent"
}

@test "host-facts: a VM program outside Docker.app, none at all or two at once leave the VM manager unknown" {
  fresh_settings
  # Colima's qemu and Apple's own VM process are nobody's word for Docker
  # Desktop's VM manager.
  printf '%s\n' " 61 /opt/homebrew/bin/qemu-system-aarch64" \
    " 62 /System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine" \
    " 63 /Applications/Docker.app/Contents/MacOS/com.docker.backend" > "$STUB/facts-ps.out"
  facts --no-docker
  assert_line --regexp '^  vm manager +unknown$'
  assert_line --partial "read from: settings-store.json: UseVirtualizationFramework=absent UseLibkrun=absent. No process under Docker.app is one of com.docker.virtualization com.docker.krun com.docker.hyperkit qemu-system"
  refute_output --partial "homebrew"
  printf '%s\n' " 64 /Applications/Docker.app/Contents/MacOS/com.docker.virtualization" \
    " 65 /Applications/Docker.app/Contents/MacOS/com.docker.krun" >> "$STUB/facts-ps.out"
  facts --no-docker
  assert_line --regexp '^  vm manager +unknown$'
  assert_line --partial "The processes under Docker.app name more than one VM manager: com.docker.virtualization com.docker.krun"
}

@test "host-facts: a file with the keys is read as before and the processes are not asked" {
  printf '%s\n' '{"UseVirtualizationFramework": true, "UseVirtualizationFrameworkVirtioFS": false, "UseGrpcfuse": true}' > "$TEST_TEMP/dd/settings-store.json"
  runner_ps krun
  measuring_docker
  facts --measure cleat-mtval
  assert_success
  assert_line --regexp '^  vm manager +Apple Virtualization framework$'
  assert_line --partial "read from: settings-store.json: UseVirtualizationFramework=true UseLibkrun=absent"
  assert_line --regexp '^  file sharing +gRPC FUSE$'
  refute_output --partial "the processes under Docker.app"
  refute_output --partial "measured in the VM"
  # The VM said otherwise and the record takes its word, as before.
  assert_line --partial "! the settings file says gRPC FUSE and the VM says VirtioFS"
}

@test "host-facts: with no Docker Desktop at all both facts are unknown and with its VM running and no settings file the processes and --measure still answer" {
  facts --no-docker
  assert_success
  assert_line --regexp '^  vm manager +unknown$'
  assert_line --partial "read from: no settings-store.json or settings.json in Docker Desktop's settings folder (Library/Group Containers/group.com.docker in the home directory). No process under Docker.app is one of"
  assert_line --regexp '^  file sharing +unknown$'
  assert_line --partial "read from: no settings file and nothing measured (--measure)"
  runner_ps
  measuring_docker
  facts --measure cleat-mtval
  assert_success
  assert_line --regexp '^  vm manager +Apple Virtualization framework$'
  assert_line --partial "read from: the processes under Docker.app (com.docker.virtualization runs), not the settings. no settings-store.json"
  assert_line --regexp '^  file sharing +VirtioFS$'
  assert_line --partial "read from: measured in the VM (--measure), not the settings: there is no settings file"
}

@test "host-facts: --no-docker asks the daemon nothing and without it one question is asked" {
  facts --no-docker
  run grep -c '^docker ' "$CALLS"
  assert_output "0"
  facts
  assert_line --regexp '^  engine +Docker Desktop 4\.96\.3 \(244472\)$'
  run grep -c '^docker ' "$CALLS"
  assert_output "1"
}

# ── host-facts: what never reaches the record ────────────────────────────────
# The record is kept and may be published. A folder is a project, a client, a
# volume called after a person or another account's home. A string in the
# settings file or a name the daemon gives itself may be a computer's name.
# Not one of them is printed: a count, a word of the script's own or a version
# of the form of one. Nothing else.

@test "host-facts: the shared folders are a count and never a name, in the output and in the record" {
  cat > "$TEST_TEMP/dd/settings-store.json" <<'JSON'
{
  "UseVirtualizationFramework": true,
  "FilesharingDirectories": ["/Users", "/Volumes", "/private", "/tmp", "/var/folders", "/Users/someone/Workspaces/acme-corp-client", "/Volumes/Firstname-Lastname-Backup", "/Users/another.person/shared"]
}
JSON
  facts --no-docker --tsv "$TEST_TEMP/facts.tsv"
  assert_success
  assert_line --regexp "^  shared folders +8, not Docker's default list \(their names are not printed\)$"
  for word in acme-corp-client Firstname-Lastname another.person someone Workspaces; do
    refute_output --partial "$word"
    run grep -c -e "$word" "$TEST_TEMP/facts.tsv"
    assert_output "0"
    facts --no-docker
  done
  # Docker's own five, in any order, are called the default. Five others are not.
  printf '%s\n' '{"FilesharingDirectories": ["/var/folders", "/Users", "/tmp", "/private", "/Volumes"]}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_line --regexp "^  shared folders +5, Docker's default list$"
  printf '%s\n' '{"FilesharingDirectories": ["/var/folders", "/Users", "/tmp", "/private", "/Volumes/Firstname-Lastname-Backup"]}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_line --regexp "^  shared folders +5, not Docker's default list "
  refute_output --partial "Firstname"
}

@test "host-facts: a settings key the script does not know is counted and never named, with no switch, and a value is one of four words" {
  cat > "$TEST_TEMP/dd/settings-store.json" <<'JSON'
{
  "UseVirtualizationFramework": true,
  "UseLibkrun": "firstname-macbook",
  "UseGrpcfuse": 4711,
  "VirtualMachineName": "firstname-macbook",
  "AcmeCorpVirtualDisk": true,
  "VmmHelperCount": 3
}
JSON
  facts --no-docker --tsv "$TEST_TEMP/facts.tsv"
  assert_success
  assert_line --regexp '^  related keys +UseGrpcfuse=a-number UseLibkrun=a-string UseVirtualizationFramework=true and 3 this script does not know$'
  # The names come from a command the person runs. It is the script's own
  # words: the folder with a tilde, the file by its name.
  assert_line --partial "3 of those keys are not known to this script and their names are not printed"
  assert_line --regexp "^      grep -Eio '.*virtual\\|vmm\\|krun.*' ~/Library/Group\\\\ Containers/group\\.com\\.docker/settings-store\\.json\$"
  for word in VirtualMachineName AcmeCorp VmmHelperCount firstname-macbook 4711; do
    refute_output --partial "$word"
    run grep -c -e "$word" "$TEST_TEMP/facts.tsv"
    assert_output "0"
    facts --no-docker
  done
  # No switch names them. The one there was is refused.
  facts --no-docker --key-names
  assert_failure 2
  refute_output --partial "VirtualMachineName"
  # A file whose keys are all known prints no such command.
  printf '%s\n' '{"UseVirtualizationFramework": true}' > "$TEST_TEMP/dd/settings-store.json"
  facts --no-docker
  assert_success
  assert_line --regexp '^  related keys +UseVirtualizationFramework=true$'
  refute_output --partial "grep -Eio"
}

@test "host-facts: a --tsv file that cannot be written fails without its path" {
  facts --no-docker --tsv "$TEST_TEMP/firstname.lastname/no-such-folder/facts.tsv"
  assert_failure 2
  assert_output --partial "cannot write the file named with --tsv"
  refute_output --partial "firstname"
}

@test "host-facts: no path of this machine is printed, whatever the home directory and the settings folder are called" {
  mkdir -p "$TEST_TEMP/home/firstname.lastname/Library/acme-corp"
  printf '%s\n' '{"UseVirtualizationFramework": true, "UseGrpcfuse": true}' > "$TEST_TEMP/home/firstname.lastname/Library/acme-corp/settings-store.json"
  run env PATH="$BIN:$PATH" HOME="$TEST_TEMP/home/firstname.lastname" CLEAT_FACTS_DD_DIR="$TEST_TEMP/home/firstname.lastname/Library/acme-corp" \
    CLEAT_FACTS_DD_APP="$TEST_TEMP/home/firstname.lastname/Applications/Docker.app" bash "$FACTS" --no-docker --tsv "$TEST_TEMP/facts.tsv"
  assert_success
  assert_line --partial "read from: settings-store.json: UseVirtualizationFramework=true UseLibkrun=absent"
  assert_line --partial "read from: no Docker.app/Contents/Info.plist with a version that defaults can read"
  refute_output --partial "$TEST_TEMP"
  refute_output --partial "firstname"
  refute_output --partial "acme-corp"
  run grep -c -e "$TEST_TEMP" -e "firstname" -e "acme-corp" "$TEST_TEMP/facts.tsv"
  assert_output "0"
  # With no settings file the folder is named in words and not by its path.
  rm "$TEST_TEMP/home/firstname.lastname/Library/acme-corp/settings-store.json"
  run env PATH="$BIN:$PATH" HOME="$TEST_TEMP/home/firstname.lastname" CLEAT_FACTS_DD_DIR="$TEST_TEMP/home/firstname.lastname/Library/acme-corp" \
    CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" bash "$FACTS" --no-docker
  assert_success
  assert_line --partial "read from: no settings-store.json or settings.json in Docker Desktop's settings folder"
  refute_output --partial "firstname"
  refute_output --partial "acme-corp"
}

@test "host-facts: an engine name, a version and a file system type of a form nobody expected are replaced by a fixed phrase" {
  # The daemon names itself after a computer and macOS reports a version with
  # a person's name in it. Neither text is printed.
  cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
printf 'docker %s\n' "$1" >> "$CALLS"
case "$1" in
  version) echo "Docker Engine on firstname-macbook.local" ;;
  image) exit 0 ;;
  run) printf 'bind_fstype=fuse.firstname-share\nvirtiofs_devices=1\n' ;;
esac
exit 0
SH
  printf '#!/usr/bin/env bash\necho "15.1 built by firstname"\n' > "$BIN/sw_vers"
  chmod +x "$BIN/docker" "$BIN/sw_vers"
  echo Darwin > "$STUB/uname"
  mkdir -p "$TEST_TEMP/home/.cleat-e2e"
  facts --measure registry.acme-corp.example/box:latest
  assert_success
  assert_line --regexp '^  engine +an engine whose name has no form this script expects \(not printed\)$'
  assert_line --regexp '^  host +macOS of a version that has no form this script expects \(x86_64\)$'
  assert_line --regexp '^  measured +a kind this script does not know \(the bind reads as a type that is not printed, 1 virtio file system devices\)$'
  refute_output --partial "firstname"
  refute_output --partial "acme-corp"
  # The forms it does expect are printed as they are.
  printf '#!/usr/bin/env bash\necho "15.1"\n' > "$BIN/sw_vers"
  cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
case "$1" in
  version) echo "Docker Desktop 4.96.3 (244472)" ;;
  image) exit 0 ;;
  run) printf 'bind_fstype=fakeowner\nvirtiofs_devices=2\n' ;;
esac
exit 0
SH
  facts --measure cleat-mtval
  assert_success
  assert_line --regexp '^  engine +Docker Desktop 4\.96\.3 \(244472\)$'
  assert_line --regexp '^  host +macOS 15\.1 \(x86_64\)$'
  assert_line --regexp '^  measured +VirtioFS \(the bind reads as fakeowner, 2 virtio file system devices\)$'
}

@test "host-facts: an unknown argument is a usage error and --measure refuses to go with --no-docker" {
  facts --frobnicate
  assert_failure 2
  facts --no-docker --measure cleat-mtval
  assert_failure 2
}

@test "host-facts: --help prints the header whole with what is guessed and nothing of the code" {
  facts --help
  assert_success
  assert_line --partial "UNVERIFIED ON macOS. It ran there once"
  assert_line --partial "neither the VM manager nor the file sharing kind and settled none of the"
  assert_line --partial "GUESSED"
  refute_output --partial "set -u"
}

# ── check.sh and the real bottle tool ────────────────────────────────────────
# Every test above hands check.sh a stand-in for test/e2e/bottle.sh. These two
# hand it the real one, with a docker that records and keeps a list of
# containers and reaches no daemon. They prove the seam: the verbs and
# arguments check.sh uses are the ones the bottle tool takes. What the tool
# prints for ls is what check.sh reads. They do not prove a bottle works
# on an engine: test/unit/e2e_bottle.bats and a real run do that.

# The stand-in tree as a git checkout with every file tracked: the real
# bottle tool copies what git tracks and refuses a tree that is none.
tree_as_checkout() {
  git -C "$TREE" init -q
  git -C "$TREE" add -A
  git -C "$TREE" -c user.name=test -c user.email=test@example.com commit -q -m tree
}

real_bottle_setup() {
  [ -f "$PROJECT_ROOT/test/e2e/bottle.sh" ] || skip "test/e2e/bottle.sh is not in this tree"
  cp "$PROJECT_ROOT/test/e2e/bottle.sh" "$TREE/test/e2e/bottle.sh"
  cp -R "$PROJECT_ROOT/test/e2e/engine" "$TREE/test/e2e/engine"
  tree_as_checkout
  cat > "$BIN/docker" <<'SH'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >> "$CALLS"
last=""; for a in "$@"; do last="$a"; done
case "$1" in
  ps)
    # One line for each container, written the way --format asks for it.
    fmt=""
    while [ $# -gt 0 ]; do if [ "$1" = --format ]; then fmt="$2"; break; fi; shift; done
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      line="${fmt//\{\{.Names\}\}/$name}"
      printf '%s\n' "${line//\{\{.Status\}\}/Up 1 second}"
    done < "$STUB/containers" 2>/dev/null
    exit 0 ;;
  inspect)
    grep -qx "$last" "$STUB/containers" 2>/dev/null || exit 1
    # The label question is answered with 1, the image question with the
    # image the container was made from.
    case "$*" in
      *".Config.Image"*) cat "$STUB/image" 2>/dev/null ;;
      *" -f "*) echo 1 ;;
    esac
    exit 0 ;;
  image) exit 0 ;;
  volume) case "$2" in inspect) exit 1 ;; *) exit 0 ;; esac ;;
  run)
    echo "$last" > "$STUB/image"
    while [ $# -gt 0 ]; do if [ "$1" = --name ]; then echo "$2" >> "$STUB/containers"; break; fi; shift; done
    exit 0 ;;
  rm) grep -vx "$last" "$STUB/containers" > "$STUB/containers.new"; mv "$STUB/containers.new" "$STUB/containers"; exit 0 ;;
  exec)
    case "$*" in
      *"docker info"*) exit 0 ;;
      *"tar --warning"*) cat > /dev/null; exit 0 ;;
      *" tar -C "*)
        mkdir -p "$STUB/inside/$last"
        echo "the evidence of $last" > "$STUB/inside/$last/case.log"
        tar -C "$STUB/inside" -cf - "$last"
        exit 0 ;;
      *"bash -c"*) cd "$BOTTLE_WORK" && exec bash -c "$last" ;;
    esac ;;
esac
exit 0
SH
  chmod +x "$BIN/docker"
}

@test "check with the real bottle tool: up, the tree in, the harness, the evidence of a failed run out, the bottle removed" {
  real_bottle_setup
  echo 1 > "$STUB/egress-engine.rc"
  printf 'FAIL  G01   a quit\n  logs: /home/dev/.cleat-e2e-engine/logs/20261111-130000\nFAIL: 9 ok, 1 failed\n' > "$STUB/egress-engine.out"
  check --full --only real,engine
  assert_failure 1
  assert_line --regexp '^  real +ok +[0-9]+s +bottle '
  assert_line --regexp '^  engine +FAIL +[0-9]+s +bottle +FAIL: 9 ok, 1 failed'
  run cat "$TEST_TEMP/logs/engine-evidence/20261111-130000/case.log"
  assert_output "the evidence of 20261111-130000"
  run cat "$CALLS"
  assert_line --regexp '^docker run -d .*--name mtbottle-check .*--label mt\.bottle=1 '
  assert_line "docker exec -i -u dev -e HOME=/home/dev -w /work mtbottle-check bash -c cd cli && ./test/e2e/egress-real.sh --assume-validated "
  assert_line "egress-real --assume-validated"
  assert_line "egress-engine --assume-validated"
  assert_line "docker rm -f mtbottle-check"
  run cat "$STUB/containers"
  assert_output ""
  # The tool's last word after a removal is the one check.sh reads.
  run cat "$TEST_TEMP/logs/bottle-down.out"
  assert_output "mtbottle-check removed"
}

@test "check with the real bottle tool: a bottle that is already there is read off the tool's own list and left alone" {
  real_bottle_setup
  echo mtbottle-check > "$STUB/containers"
  # It was made from the image this tree asks for, which the tool names.
  PATH="$BIN:$PATH" bash "$TREE/test/e2e/bottle.sh" build > "$STUB/image"
  : > "$CALLS"
  check --only real
  assert_failure 1
  assert_line --regexp '^  real +FAIL .*a bottle named check is already there and was left alone'
  run cat "$CALLS"
  refute_line --partial "docker run"
  refute_line --partial "docker exec"
  refute_line --partial "docker rm"
  : > "$CALLS"
  check --only real --keep-bottle
  assert_success
  refute_output --partial "the bottle tool:"
  run cat "$CALLS"
  assert_line "docker start mtbottle-check"
  refute_line --partial "docker rm"
}

@test "check with the real bottle tool: a kept bottle made from another image is used and the person is told so" {
  real_bottle_setup
  echo mtbottle-check > "$STUB/containers"
  echo "cleat-e2e-engine:000000000000" > "$STUB/image"
  check --only real --keep-bottle
  assert_success
  assert_line --regexp '^  the bottle tool: mtbottle-check was made from cleat-e2e-engine:000000000000, not from cleat-e2e-engine:[0-9a-f]{12} which this tree asks for'
  run cat "$CALLS"
  refute_line --partial "docker rm"
}

@test "check with the real bottle tool: a tree that is no git checkout fails the layer with the tool's own words and copies nothing" {
  real_bottle_setup
  rm -rf "$TREE/.git"
  # A checkout further up, where the temporary directory sits inside one,
  # is not this tree's.
  export GIT_CEILING_DIRECTORIES="$TEST_TEMP"
  check --only real
  assert_failure 1
  assert_line --regexp '^  real +FAIL +[0-9]+s +bottle +this tree could not be copied into the bottle: refused: .* is not a git checkout'
  run cat "$CALLS"
  refute_line --partial "tar "
  refute_line --partial "egress-real"
  # The bottle this run made is removed all the same.
  assert_line "docker rm -f mtbottle-check"
}

@test "check with the real bottle tool: a file git does not track stays behind and the person is told which" {
  real_bottle_setup
  echo "# new" > "$TREE/test/e2e/not-added-yet.sh"
  check --only real
  assert_success
  assert_line --regexp '^  the bottle tool: 1 file\(s\) git does not track stayed behind .*test/e2e/not-added-yet\.sh'
}

# ── checkbites: the list of breaks that proves these tests bite ──────────────

@test "checkbites: every break still finds its text once and one that does not is named" {
  run python3 "$PROJECT_ROOT/test/e2e/lib/checkbites.py" --check
  assert_success
  assert_line --regexp '^PASS: [0-9]+ breaks, each finds its text once$'
  # A rewrite of one guarded line in a copy of the tree leaves its entry behind.
  # The copy holds every file a break is made in: the scripts of test/e2e,
  # the walk tool and this file, whose setup two breaks take back.
  mkdir -p "$TEST_TEMP/copy/test/pty" "$TEST_TEMP/copy/test/unit"
  cp -R "$PROJECT_ROOT/test/e2e" "$TEST_TEMP/copy/test/e2e"
  cp "$PROJECT_ROOT/test/pty/walk.sh" "$TEST_TEMP/copy/test/pty/walk.sh"
  cp "$BATS_TEST_FILENAME" "$TEST_TEMP/copy/test/unit/e2e_check.bats"
  sed 's/^SLOW_CASES=/SLOW_ONES=/' "$PROJECT_ROOT/test/e2e/check.sh" > "$TEST_TEMP/copy/test/e2e/check.sh"
  run python3 "$TEST_TEMP/copy/test/e2e/lib/checkbites.py" --check
  assert_failure 1
  assert_line --regexp '^STALE +M02 .*0 times, not once$'
  assert_line --regexp '^FAIL: 1 of [0-9]+ breaks no longer find their text$'
}

@test "checkbites: a break that only a bash before 4 can show is run under such a bash and left out by name under a newer one" {
  # Q01 puts back a line that only a bash 3.2 answers by saying nothing while
  # a layer runs. Under a newer bash its test passes whatever that line says:
  # run there it would read as MISSED for good. So it is left out there by
  # name and counted as neither. This runs the real list on a copy of the
  # tree, as a person does: one test once and, under a bash 3.2, once more.
  run python3 "$PROJECT_ROOT/test/e2e/lib/checkbites.py" Q01
  assert_success
  assert_line "unbroken: 1 test filter(s) pass"
  if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
    assert_line --regexp '^CAUGHT  Q01 '
    assert_line "PASS: 1 breaks, each caught by its test"
  else
    assert_line --regexp '^LEFT OUT Q01 .*: it bites under a bash before 4 only and the bash here is [0-9]+$'
    assert_line "PASS: 0 breaks, each caught by its test. 1 left out, for a bash before 4"
  fi
}

# ── engine-desktop-mac: the driver that takes Docker Desktop away ────────────
# The driver was written on Linux and has run on the hosted macOS runner of
# CI only, never on a person's Mac. These tests prove
# what it does with the answers it expects. They do not prove a Mac gives
# those answers: the header of the driver says which are guesses.
#
# The stand-ins: the VM is a sleep of the test's own, watched by a shell that
# drops a file when it dies. docker info answers while that file is there.
# osascript, open and docker desktop record how they were called and start or
# end that sleep. Nothing here signals a process the test did not start.

driver_setup() {
  DBIN="$TEST_TEMP/dbin"
  mkdir -p "$DBIN"
  DRIVER="$TEST_TEMP/engine-desktop-mac.sh"
  sed "s|^MARK=.*|MARK=\"$TEST_TEMP/owned-engine-mark\"|" "$PROJECT_ROOT/test/e2e/lib/engine-desktop-mac.sh" > "$DRIVER"
  : > "$TEST_TEMP/owned-engine-mark"
  echo Darwin > "$STUB/uname"
  cp "$BIN/uname" "$DBIN/uname"
  cat > "$DBIN/vm-start" <<'SH'
#!/usr/bin/env bash
# The VM: a sleep with a shell beside it that says when it is gone.
( sleep 300 3>&- & echo $! > "$STUB/vm.pid"; : > "$STUB/vm.alive"; wait $!; rm -f "$STUB/vm.alive" ) > /dev/null 2>&1 3>&- &
n=0
while [ ! -f "$STUB/vm.alive" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
SH
  cat > "$DBIN/vm-end" <<'SH'
#!/usr/bin/env bash
kill -KILL "$(cat "$STUB/vm.pid")" 2>/dev/null
n=0
while [ -f "$STUB/vm.alive" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
SH
  cat > "$DBIN/docker" <<'SH'
#!/usr/bin/env bash
case "$1" in
  info)
    [ -f "$STUB/docker.hangs" ] && sleep 30
    [ -f "$STUB/vm.alive" ]
    exit ;;
  ps)
    # The containers the engine holds, one name a line. None unless a test
    # writes some.
    [ -f "$STUB/docker-ps.fails" ] && exit 1
    cat "$STUB/containers.list" 2>/dev/null
    exit 0 ;;
  desktop)
    # The real CLI finds this command under $HOME/.docker/cli-plugins. A test
    # that names the one home that has it gets the words of any other home.
    if [ -f "$STUB/desktop.home" ] && [ "$HOME" != "$(cat "$STUB/desktop.home")" ]; then
      printf "docker: unknown command: docker desktop\n\nRun 'docker --help' for more information\n" >&2
      exit 1
    fi
    printf 'docker %s\n' "$*" >> "$CALLS"
    case "$2" in
      stop)
        # What a test gives it to say, on stdout and on stderr.
        cat "$STUB/desktop-stop.says" 2>/dev/null
        cat "$STUB/desktop-stop.err" >&2 2>/dev/null
        [ -f "$STUB/desktop-stop.hangs" ] && sleep 30
        [ -f "$STUB/desktop-stop.fails" ] && exit 1; vm-end; rm -f "$STUB/app.running" ;;
      restart) cat "$STUB/desktop-restart.says" 2>/dev/null; vm-end; vm-start; : > "$STUB/app.running" ;;
    esac ;;
esac
exit 0
SH
  cat > "$DBIN/osascript" <<'SH'
#!/usr/bin/env bash
printf 'osascript %s\n' "$*" >> "$CALLS"
[ -f "$STUB/osascript.refused" ] && { echo "execution error: Not authorized to send Apple events" >&2; exit 1; }
[ -f "$STUB/osascript.ignored" ] && exit 0
# The quit the hosted runner showed: the machine goes, the application stays.
[ -f "$STUB/osascript.leaves-app" ] && { vm-end; exit 0; }
vm-end
rm -f "$STUB/app.running"
SH
  cat > "$DBIN/open" <<'SH'
#!/usr/bin/env bash
printf 'open %s\n' "$*" >> "$CALLS"
vm-start
: > "$STUB/app.running"
SH
  cat > "$DBIN/pgrep" <<'SH'
#!/usr/bin/env bash
# pgrep -f <pattern>: the application by its path. The driver finds the VM
# through ps and never through pgrep, so any other pattern finds nothing.
case "$2" in
  Docker*) [ -f "$STUB/app.running" ] && { echo 4242; exit 0; } ;;
esac
exit 1
SH
  cat > "$DBIN/ps" <<'SH'
#!/usr/bin/env bash
# ps as a Mac prints it: the comm column is the whole path of the program.
# The VM is the test's own sleep, shown under the program a test names
# (vm.name inside Docker.app, or the whole path in vm.path). ps.extra holds
# more lines of the same form, for a process that is not Docker Desktop's.
table() {
  if [ -f "$STUB/vm.alive" ]; then
    path="$(cat "$STUB/vm.path" 2>/dev/null || echo "/Applications/Docker.app/Contents/MacOS/$(cat "$STUB/vm.name")")"
    printf '%5s %s\n' "$(cat "$STUB/vm.pid")" "$path"
  fi
  cat "$STUB/ps.extra" 2>/dev/null
  [ -f "$STUB/app.running" ] && printf '%5s %s\n' 4242 "/Applications/Docker.app/Contents/MacOS/com.docker.backend"
  return 0
}
case "$*" in
  "-axo pid=,comm=") table ;;
  "-o comm= -p "*) table | awk -v p="$4" '$1 == p { sub(/^[ \t]*[0-9]+[ \t]+/, ""); print }' ;;
  *) echo "ps stand-in: unexpected arguments: $*" >&2; exit 2 ;;
esac
SH
  chmod +x "$DBIN"/*
  echo com.docker.virtualization > "$STUB/vm.name"
  PATH="$DBIN:$PATH" vm-start
  : > "$STUB/app.running"
}

# The waits a test wants to see run out are short. The ones that end as soon
# as the engine changes are long, so a starved runner does not fail them.
driver() {
  run env PATH="$DBIN:$PATH" CLEAT_E2E_DESKTOP_ANSWER=2 CLEAT_E2E_DESKTOP_QUIT_WAIT=2 CLEAT_E2E_DESKTOP_STOP_WAIT=5 \
    CLEAT_E2E_DESKTOP_DOWN_WAIT=2 CLEAT_E2E_DESKTOP_GONE_WAIT=2 CLEAT_E2E_DESKTOP_CRASH_WAIT=20 CLEAT_E2E_DESKTOP_HEAL_WAIT="${HEAL:-2}" \
    CLEAT_E2E_DESKTOP_START_WAIT=5 bash "$DRIVER" "$@"
}

@test "desktop driver: without the file that marks a throwaway engine every verb but describe refuses and touches nothing" {
  driver_setup
  rm -f "$TEST_TEMP/owned-engine-mark"
  for v in state stop crash start; do
    driver "$v"
    assert_failure 2
    assert_output --partial "refused:"
  done
  run cat "$CALLS"
  assert_output ""
  run test -f "$STUB/vm.alive"
  assert_success
  driver describe
  assert_success
  assert_line "autostart: yes"
  assert_line --partial "never on a person's Mac"
  : > "$TEST_TEMP/owned-engine-mark"
  echo Linux > "$STUB/uname"
  driver stop
  assert_failure 2
  assert_output --partial "macOS only"
}

@test "desktop driver: state is up while docker info answers and down when it fails or never returns" {
  driver_setup
  driver state
  assert_output "up"
  : > "$STUB/docker.hangs"
  driver state
  assert_output "down"
  rm -f "$STUB/docker.hangs"
  PATH="$DBIN:$PATH" vm-end
  driver state
  assert_output "down"
}

@test "desktop driver: stop sends the quit Apple event and says so" {
  driver_setup
  driver stop
  assert_success
  assert_line --index 0 "- osascript: status 0. It said:"
  assert_line --index 1 "    | (nothing)"
  assert_line --index 2 "stopped: by the quit Apple event. Processes that hold a VM afterwards: none"
  assert_equal "${#lines[@]}" 3
  run cat "$CALLS"
  assert_output 'osascript -e tell application id "com.docker.docker" to quit'
  driver stop
  assert_success
  assert_output "the engine was already down"
}

@test "desktop driver: a quit event that is refused or changes nothing falls back to docker desktop stop and says why" {
  driver_setup
  : > "$STUB/osascript.refused"
  driver stop
  assert_success
  assert_output --partial "stopped: by docker desktop stop (osascript ended with 1)"
  PATH="$DBIN:$PATH" vm-start
  rm -f "$STUB/osascript.refused"
  : > "$STUB/osascript.ignored"
  driver stop
  assert_success
  assert_output --partial "stopped: by docker desktop stop (the engine still answered 2 s after the quit Apple event)"
  PATH="$DBIN:$PATH" vm-start
  : > "$STUB/desktop-stop.fails"
  driver stop
  assert_failure 2
  assert_output --partial "the engine still answers after the quit Apple event and after docker desktop stop"
}

@test "desktop driver: its commands run under the home the harness names, where the docker CLI finds its desktop command" {
  # The cases of the harness run under a HOME of their own. Under it every
  # stop and every restart on the hosted macOS runner read "unknown command:
  # docker desktop", so G01 to G06 failed before any of them saw the engine
  # go away.
  driver_setup
  mkdir -p "$TEST_TEMP/own-home"
  echo "$TEST_TEMP/own-home" > "$STUB/desktop.home"
  : > "$STUB/osascript.refused"
  driver stop
  assert_failure 2
  assert_line "    | docker: unknown command: docker desktop"
  CLEAT_E2E_USER_HOME="$TEST_TEMP/own-home" driver stop
  assert_success
  assert_output --partial "stopped: by docker desktop stop (osascript ended with 1)"
  run cat "$CALLS"
  assert_line "docker desktop stop"
  # A home that is no directory is not taken: the driver keeps the one it has.
  PATH="$DBIN:$PATH" vm-start
  echo "$HOME" > "$STUB/desktop.home"
  CLEAT_E2E_USER_HOME="$TEST_TEMP/no-such-home" driver stop
  assert_success
  assert_output --partial "stopped: by docker desktop stop (osascript ended with 1)"
}

@test "desktop driver: its commands run under the PATH the harness names, past the stand-ins for open and osascript the cases run under" {
  # The PATH of a case begins with an open and an osascript that do nothing
  # and end with 1. The driver took those: on the hosted macOS runner its
  # quit event and its open ended with 1 and no word, so G03 could not bring
  # the engine back and five cases after it never ran.
  local quiet="$TEST_TEMP/quiet-bin" t
  driver_setup
  mkdir -p "$quiet"
  for t in open osascript; do
    printf '#!/bin/sh\nexit 1\n' > "$quiet/$t"
    chmod +x "$quiet/$t"
  done
  # Under the PATH of a case the quit event says nothing and the verb falls
  # back. The start cannot open the application at all.
  DBIN="$quiet:$DBIN" driver stop
  assert_success
  assert_line "    | (nothing)"
  assert_output --partial "stopped: by docker desktop stop (osascript ended with 1)"
  DBIN="$quiet:$DBIN" driver start
  assert_failure 2
  assert_output --partial "open could not start com.docker.docker"
  # Under the PATH the harness names both reach the tools of the user.
  CLEAT_E2E_USER_PATH="$DBIN:$PATH" DBIN="$quiet:$DBIN" driver start
  assert_success
  assert_output --partial "started: by open on the application"
  CLEAT_E2E_USER_PATH="$DBIN:$PATH" DBIN="$quiet:$DBIN" driver stop
  assert_success
  assert_output --partial "stopped: by the quit Apple event"
}

@test "desktop driver: a quit event that leaves the application running falls back to docker desktop stop and names what still runs" {
  # On the hosted macOS runner the quit event was taken, the machine went and
  # programs of the application ran on for minutes. A session of cleat stayed
  # open through that (G01) and the next start found an application that ran.
  driver_setup
  : > "$STUB/osascript.leaves-app"
  driver stop
  assert_success
  assert_line "stopped: by docker desktop stop (the application still ran 2 s after the quit Apple event). Processes that hold a VM afterwards: none"
  refute_output --partial "still running of Docker Desktop afterwards"
  run cat "$CALLS"
  assert_line "docker desktop stop"
  # A stop that does not end the application either: the engine is down, so
  # the verb ends well and its last line names what still runs.
  PATH="$DBIN:$PATH" vm-start
  : > "$STUB/app.running"
  : > "$STUB/desktop-stop.fails"
  driver stop
  assert_success
  run last_line
  assert_output --partial "still running of Docker Desktop afterwards: 4242 /Applications/Docker.app/Contents/MacOS/com.docker.backend"
  # What a case reads of this driver before it judges a session that stays
  # open after the machine died.
  driver describe
  assert_line --partial "crash leaves a session: open."
}

@test "desktop driver: crash kills the process that holds the VM and leaves the application running" {
  driver_setup
  vm="$(cat "$STUB/vm.pid")"
  driver crash
  assert_success
  assert_output --partial "crashed: SIGKILL to $vm"
  run test -f "$STUB/vm.alive"
  assert_failure
  run test -f "$STUB/app.running"
  assert_success
  run cat "$CALLS"
  assert_output ""
}

@test "desktop driver: crash finds the VM under the name of each VM manager and fails when no process carries one" {
  driver_setup
  echo com.docker.krun > "$STUB/vm.name"
  driver crash
  assert_success
  PATH="$DBIN:$PATH" vm-start
  echo some.other.name > "$STUB/vm.name"
  driver crash
  assert_failure 2
  assert_output --partial "found no process that holds the VM"
  run test -f "$STUB/vm.alive"
  assert_success
}

@test "desktop driver: crash leaves a process of the same name outside Docker.app alone: another tool's VM is nobody's to kill here" {
  driver_setup
  # A qemu of Colima beside Docker Desktop's own, which is a qemu too here.
  sleep 300 3>&- &
  other=$!
  echo "$other" > "$STUB/other.pid"
  # And a helper inside Docker.app that has the name in a folder of its path
  # only. The name of the program itself is what counts.
  sleep 300 3>&- &
  helper=$!
  echo "$helper" > "$STUB/helper.pid"
  printf '%5s %s\n' "$other" "/opt/homebrew/bin/qemu-system-aarch64" \
    "$helper" "/Applications/Docker.app/Contents/Library/qemu-system-helpers/updater" > "$STUB/ps.extra"
  echo qemu-system-aarch64 > "$STUB/vm.name"
  vm="$(cat "$STUB/vm.pid")"
  driver crash
  assert_success
  assert_output --partial "crashed: SIGKILL to $vm (qemu-system-aarch64)"
  refute_output --partial "$other"
  refute_output --partial "$helper"
  run kill -0 "$other"
  assert_success
  run kill -0 "$helper"
  assert_success
  # With no VM inside Docker.app the verb finds none, says where it looked
  # and signals nothing, though a process of that name runs elsewhere.
  PATH="$DBIN:$PATH" vm-start
  echo "/Users/someone/.lima/bin/qemu-system-aarch64" > "$STUB/vm.path"
  driver crash
  assert_failure 2
  assert_output --partial "found no process that holds the VM (looked inside Docker.app for:"
  run test -f "$STUB/vm.alive"
  assert_success
  run kill -0 "$other"
  assert_success
  kill -KILL "$other" "$helper" 2>/dev/null || true
  wait "$other" "$helper" 2>/dev/null || true
}

@test "desktop driver: stop and crash refuse while Docker Desktop holds a container the caller did not name and send or signal nothing" {
  driver_setup
  printf 'cleat-e2ecage-1\ncleat-e2ecage-1-gw\nsomebodys-database\n' > "$STUB/containers.list"
  export CLEAT_E2E_ENGINE_MINE="cleat-e2ecage-1 cleat-e2ecage-1-gw"
  for v in stop crash; do
    driver "$v"
    assert_failure 2
    assert_line --partial "refused: this Docker Desktop holds a container the caller did not name as its own: somebodys-database"
    assert_line --partial "$v ends every container on the Mac. Nothing was done."
  done
  # A list that cannot be read is no leave either.
  : > "$STUB/docker-ps.fails"
  for v in stop crash; do
    driver "$v"
    assert_failure 2
    assert_line --partial "refused: docker did not answer the container listing"
  done
  rm "$STUB/docker-ps.fails"
  # Nothing was sent and the VM still runs.
  run cat "$CALLS"
  assert_output ""
  run kill -0 "$(cat "$STUB/vm.pid")"
  assert_success
  # With every container named the verb does its work.
  export CLEAT_E2E_ENGINE_MINE="cleat-e2ecage-1 somebodys-database cleat-e2ecage-1-gw"
  driver crash
  assert_success
  assert_line --partial "crashed: SIGKILL to"
}

@test "desktop driver: start opens the application when it does not run" {
  driver_setup
  driver stop
  : > "$CALLS"
  driver start
  assert_success
  assert_line --index 0 "- open: status 0. It said:"
  assert_line --index 1 "    | (nothing)"
  assert_line --index 2 "started: by open on the application"
  assert_equal "${#lines[@]}" 3
  run cat "$CALLS"
  assert_output "open -g -b com.docker.docker"
  driver start
  assert_output "the engine was already up"
}

@test "desktop driver: start after a crash waits for Docker Desktop, then asks for a restart and fails with what runs when nothing answers" {
  driver_setup
  driver crash
  driver start
  assert_success
  assert_output --partial "started: by docker desktop restart (the application ran and the engine did not come back in 2 s)"
  run cat "$CALLS"
  assert_output "docker desktop restart"
  # The engine back by itself inside the wait: nothing is asked of anybody.
  : > "$CALLS"
  driver crash
  ( sleep 1; PATH="$DBIN:$PATH" vm-start ) 3>&- &
  HEAL=30 driver start
  assert_success
  assert_output --partial "brought the engine back by itself"
  run cat "$CALLS"
  assert_output ""
  wait
  # A restart that brings nothing back.
  driver crash
  printf '#!/usr/bin/env bash\nexit 0\n' > "$DBIN/vm-start"
  driver start
  assert_failure 2
  assert_output --partial "the engine did not answer within 5 s of docker desktop restart"
}

# The first run on a runner could not stop the engine and said only
# "osascript ended with 1": the driver sent what each command printed to
# /dev/null. Now each command of stop, crash and start is printed with its
# status and the first twenty lines it said, stdout and stderr together, and
# a verb that fails names them in its last line.
@test "desktop driver: every command of stop, crash and start is printed with its status and what it said. A failed verb names them last" {
  local i long
  driver_setup
  : > "$STUB/osascript.refused"
  : > "$STUB/desktop-stop.fails"
  for i in $(seq 1 25); do echo "stop line $i"; done > "$STUB/desktop-stop.says"
  echo "stop says this on stderr" > "$STUB/desktop-stop.err"
  driver stop
  assert_failure 2
  assert_line "- osascript: status 1. It said:"
  assert_line "    | execution error: Not authorized to send Apple events"
  assert_line "- docker desktop stop: status 1. It said:"
  assert_line "    | stop line 1"
  assert_line "    | stop line 20"
  refute_line "    | stop line 21"
  # Twenty lines of all it said, the line of stderr among the rest.
  assert_line "    | (6 more lines not shown)"
  run last_line
  assert_output "engine-desktop-mac: the engine still answers after the quit Apple event and after docker desktop stop (osascript ended with 1). Commands: osascript (1), docker desktop stop (1)"
  # The stderr of a command is kept, its line cut at 200 characters.
  long="$(printf 'e%.0s' $(seq 1 250))"
  printf 'one\n' > "$STUB/desktop-stop.says"
  printf '%s\n' "$long" > "$STUB/desktop-stop.err"
  driver stop
  assert_failure 2
  assert_line "    | one"
  assert_line "    | ${long:0:200}"
  # A command that outlives its bound says so, still bounded as before.
  rm -f "$STUB/desktop-stop.says" "$STUB/desktop-stop.err"
  : > "$STUB/desktop-stop.hangs"
  driver stop
  assert_failure 2
  assert_line "- docker desktop stop: status 124, ended after 5 s. It said:"
  run last_line
  assert_output --partial "Commands: osascript (1), docker desktop stop (124)"
  rm -f "$STUB/desktop-stop.hangs" "$STUB/desktop-stop.fails" "$STUB/osascript.refused"
  # crash: the kill and its status.
  vm="$(cat "$STUB/vm.pid")"
  driver crash
  assert_success
  assert_line "- kill -KILL $vm: status 0. It said:"
  # start: the restart and what it said, named in the last line when the
  # engine does not come back.
  echo "restarting Docker Desktop" > "$STUB/desktop-restart.says"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$DBIN/vm-start"
  driver start
  assert_failure 2
  assert_line "- docker desktop restart: status 0. It said:"
  assert_line "    | restarting Docker Desktop"
  run last_line
  assert_output --partial "the engine did not answer within 5 s of docker desktop restart (the application ran and the engine did not come back in 2 s). Commands: docker desktop restart (0). What runs of Docker Desktop: "
}

# ── egress-engine.sh: a run whose engine does not come back ─────────────────
# On the first macOS runner the driver could not start the engine after a
# crash and every later case waited for it again: 2732 s to say the same
# thing eight times. Now one failed start ends the run: the cases left are
# marked as not run, the driver's words are printed once and the driver is
# not asked again. The stand-ins: a neighbour that makes the sandbox and
# names a box, a driver whose engine goes down once the cage is made and
# never starts, a docker that answers nothing.
engine_world() {
  local d="$TEST_TEMP/etree/test/e2e"
  mkdir -p "$d/lib" "$TEST_TEMP/ebin" "$TEST_TEMP/ehome"
  sed "s|^OWNED_MARK=.*|OWNED_MARK=\"$TEST_TEMP/owned-engine-mark\"|" "$PROJECT_ROOT/test/e2e/egress-engine.sh" > "$d/egress-engine.sh"
  : > "$TEST_TEMP/owned-engine-mark"
  : > "$d/lib/ptyhold.py"
  : > "$STUB/engine.up"
  cat > "$d/egress-real.sh" <<'SH'
#!/usr/bin/env bash
case " $* " in
  *" --keep "*)
    r="$CLEAT_E2E_ROOT"
    mkdir -p "$r/cli/bin" "$r/sbx/proj/e2ecage" "$r/sbx/home"
    printf '#!/bin/sh\nexit 0\n' > "$r/cli/bin/cleat"; chmod +x "$r/cli/bin/cleat"
    # The sourceable copy the engine script asks where a conversation goes.
    printf 'resolve_project() { pwd; }\n_sessions_key_dir() { printf "%%s" "$HOME/.claude/projects/e2ecage-0123abcd"; }\n' > "$r/cli/bin/cleat-source.sh"
    : > "$r/base-config"
    # The engine goes away once the cage is made.
    rm -f "$STUB/engine.up"
    echo "Kept for debugging: cleat-e2ecage-0123abcd cleat-gw-0123456789ab" ;;
esac
exit 0
SH
  cat > "$d/lib/stand-in-driver.sh" <<'SH'
#!/usr/bin/env bash
echo "driver $1" >> "$CALLS"
case "$1" in
  state) if [ -f "$STUB/engine.up" ]; then echo up; else echo down; fi ;;
  describe) echo "driver: a stand-in" ;;
  start)
    echo "- docker desktop restart: status 0. It said:"
    echo "    | (nothing)"
    echo "engine-stand-in: the engine did not answer within 300 s. Commands: docker desktop restart (0)" >&2
    exit 2 ;;
esac
exit 0
SH
  printf '#!/bin/sh\ncase "$1" in version) echo "29.9.2 on linux/amd64" ;; ps) ;; *) exit 1 ;; esac\n' > "$TEST_TEMP/ebin/docker"
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP/ebin/python3"
  chmod +x "$d/egress-real.sh" "$d/lib/stand-in-driver.sh" "$TEST_TEMP/ebin/docker" "$TEST_TEMP/ebin/python3"
}

@test "engine cases: a start the driver could not make ends the run, marks the cases left as not run and prints the driver's words once" {
  engine_world
  local d="$TEST_TEMP/etree/test/e2e" out
  run env PATH="$TEST_TEMP/ebin:$PATH" HOME="$TEST_TEMP/ehome" CLEAT_E2E_ENGINE_ROOT="$TEST_TEMP/eroot" \
    bash "$d/egress-engine.sh" --driver "$d/lib/stand-in-driver.sh" --only G02,G03,G07,G10
  assert_failure 1
  out="$output"
  # The case whose start failed fails as before.
  assert_line --regexp '^FAIL  G02 '
  # The rest are not run.
  assert_line --regexp '^-     G03   after a quit and reopen'
  assert_line --regexp '^-     G07   the resume after that death'
  assert_line --regexp '^-     G10   a docker read that fails'
  assert_line "The engine did not come back, so the run stopped. The driver said:"
  assert_line "  | - docker desktop restart: status 0. It said:"
  assert_line "  | engine-stand-in: the engine did not answer within 300 s. Commands: docker desktop restart (0)"
  assert_line "  not run for want of an engine: G03 G07 G10"
  run last_line
  assert_output --regexp '^FAIL \(the driver could not start the engine\): 0 ok, 1 failed, 0 known gaps still open\. Cases run: 1, in [0-9]+s$'
  # Each case left is said once and the driver's words once.
  run grep -c '^      not run: no engine, the driver could not start it$' <<< "$out"
  assert_output "3"
  run grep -c 'engine-stand-in: the engine did not answer' <<< "$out"
  assert_output "1"
  # The driver was asked for a start once, by the case. The teardown did not
  # ask again.
  run grep -c '^driver start$' "$CALLS"
  assert_output "1"
}

# The two programs E84 runs in the box, taken out of the harness and run here
# with a fork that is refused after three children. Nothing here fills a pid
# limit of this machine.
hold_programs() {
  eval "$(sed -n "/^EXHAUST_PY='/,/^    pass'\$/p; /^TRAFFIC_PY='/,/^    time.sleep(1)'\$/p" "$PROJECT_ROOT/test/e2e/egress-real.sh")"
  # The fork of the test: three real children a second apart, then a refusal every time, or
  # (never-full) a child that is none and no refusal at all.
  FAKE_FORK='import os, sys, time
_real = os.fork
_n = [0]
def _fork():
    _n[0] += 1
    if os.environ.get("NEVER_FULL"):
        time.sleep(0.02)
        return 99999999
    if _n[0] > 3:
        raise OSError(11, "Resource temporarily unavailable")
    # The filling takes its time, as on a slow engine: a second a child.
    time.sleep(1)
    return _real()
os.fork = _fork
'
}

@test "harness: the exhauster of E84 holds for its seconds from the first refused fork, marks the box while it is full and ends its children" {
  # Its hold was counted from its start. On the hosted macOS runner the
  # filling took thirty-five of sixty seconds and the relay's shell had too
  # little of the hold left to give up on a fork.
  local mark="$TEST_TEMP/hold-mark" t0 t1 kids
  hold_programs
  python3 -c "$FAKE_FORK$EXHAUST_PY" 3 60 "$mark" > /dev/null 2>&1 &
  local pid=$!
  # The mark comes with the first refusal.
  t0=""
  for _ in $(seq 1 100); do [ -e "$mark" ] && { t0=$SECONDS; break; }; sleep 0.1; done
  assert [ -n "$t0" ]
  # Its three children, each a sleep that outlasts the hold and the filling.
  kids="$(pgrep -P "$pid" | tr '\n' ' ')"
  run bash -c 'set -- $1; echo $#' _ "$kids"
  assert_output "3"
  run bash -c 'ps -o args= -p "${1%% *}"' _ "$kids"
  assert_output "sleep 93"
  wait "$pid"
  t1=$SECONDS
  # Three seconds of hold from the first refusal, not from the start.
  assert [ $((t1 - t0)) -ge 2 ]
  assert [ $((t1 - t0)) -le 30 ]
  run test -e "$mark"
  assert_failure
  # Its children are gone with it.
  local k
  for k in $kids; do
    run kill -0 "$k"
    assert_failure
  done
}

@test "harness: the exhauster of E84 leaves within its bound when the box never fills, with no mark" {
  local mark="$TEST_TEMP/hold-mark" t0=$SECONDS
  hold_programs
  NEVER_FULL=1 run python3 -c "$FAKE_FORK$EXHAUST_PY" 60 2 "$mark"
  assert_success
  assert [ $((SECONDS - t0)) -le 30 ]
  run test -e "$mark"
  assert_failure
}

@test "harness: the traffic of E84 ends once the box has been full and is full no longer" {
  local mark="$TEST_TEMP/hold-mark" t0=$SECONDS
  hold_programs
  ( sleep 2; : > "$mark"; sleep 2; rm -f "$mark" ) &
  run python3 -c "$TRAFFIC_PY" 120 "$mark"
  assert_success
  # It ran through the time before the box was full and through the hold.
  assert [ $((SECONDS - t0)) -ge 3 ]
  assert [ $((SECONDS - t0)) -le 60 ]
  wait
  # With no mark ever it runs its seconds out.
  t0=$SECONDS
  run python3 -c "$TRAFFIC_PY" 3 "$mark"
  assert_success
  assert [ $((SECONDS - t0)) -ge 2 ]
}

# The harness called the interpreter in the gateway by a path with a version
# in it. When the base of the gateway image moved from Python 3.11 to 3.13,
# four cases would have run a program the image no longer holds. It reads the
# interpreter from the gateway's Entrypoint now, which comes from its image.
@test "harness: the interpreter in the gateway is read from the container's Entrypoint" {
  local calls="$TEST_TEMP/docker-calls"
  eval "$(sed -n '/^gw_python() {/p' "$PROJECT_ROOT/test/e2e/egress-real.sh")"
  docker() { printf '%s\n' "$*" >> "$calls"; printf '%s\n' "$STUB_EP"; }
  STUB_EP=/usr/bin/python3.13
  run gw_python cleat-gw-a
  assert_success
  assert_output "/usr/bin/python3.13"
  STUB_EP=/usr/bin/python3.11
  run gw_python cleat-gw-b
  assert_output "/usr/bin/python3.11"
  run cat "$calls"
  assert_line --index 0 "inspect -f {{index .Config.Entrypoint 0}} cleat-gw-a"
  assert_line --index 1 "inspect -f {{index .Config.Entrypoint 0}} cleat-gw-b"
}

@test "engine cases: a case reads what the driver says of its engine as a line of its describe" {
  local f="$TEST_TEMP/says.bash"
  sed -n '/^driver_says() {/,/^}$/p' "$PROJECT_ROOT/test/e2e/egress-engine.sh" > "$f"
  printf '#!/bin/sh\necho "driver: a stand-in"\necho "autostart: yes"\necho "a note: crash leaves a session: open"\n' > "$TEST_TEMP/says-driver"
  chmod +x "$TEST_TEMP/says-driver"
  run bash -c '. "$1"; DRIVER="$2"; driver_says "^autostart: *yes"' _ "$f" "$TEST_TEMP/says-driver"
  assert_success
  # The words alone are not the line: G06 lets a session stay open only for a
  # driver whose line begins with them.
  run bash -c '. "$1"; DRIVER="$2"; driver_says "^crash leaves a session: *open"' _ "$f" "$TEST_TEMP/says-driver"
  assert_failure
  printf 'echo "crash leaves a session: open. More words."\n' >> "$TEST_TEMP/says-driver"
  run bash -c '. "$1"; DRIVER="$2"; driver_says "^crash leaves a session: *open"' _ "$f" "$TEST_TEMP/says-driver"
  assert_success
}

@test "engine cases: the open G05 gives cleat passes the one call that starts Docker Desktop to the user's open and refuses every other" {
  # The PATH of the cases begins with an open that does nothing, so that no
  # case opens a browser. Under it cleat could not start the engine itself.
  local o="$TEST_TEMP/pass-open" u="$TEST_TEMP/user-bin"
  mkdir -p "$u"
  awk '/pass\/open" <<.SH.$/ { p = 1; next } p && /^SH$/ { exit } p' "$PROJECT_ROOT/test/e2e/egress-engine.sh" > "$o"
  chmod +x "$o"
  printf '#!/bin/sh\necho "open $* HOME=$HOME TMPDIR=${TMPDIR-unset} XDG=${XDG_CONFIG_HOME-unset}" >> "$OPENED"\n' > "$u/open"
  chmod +x "$u/open"
  export OPENED="$TEST_TEMP/opened"
  : > "$OPENED"
  # An application takes the environment of whoever opens it. Under the home
  # of a case Docker Desktop came up as a new install of its own, so the call
  # goes out under the user's home and without the sandbox's two other names.
  run env HOME="$TEST_TEMP/case-home" TMPDIR="$TEST_TEMP/case-tmp" XDG_CONFIG_HOME="$TEST_TEMP/case-home/.config" \
    CLEAT_E2E_USER_HOME="$TEST_TEMP/user-home" CLEAT_E2E_USER_PATH="$u:$PATH" "$o" -g -a Docker
  assert_success
  run cat "$OPENED"
  assert_output "open -g -a Docker HOME=$TEST_TEMP/user-home TMPDIR=unset XDG=unset"
  : > "$OPENED"
  run env CLEAT_E2E_USER_HOME="$TEST_TEMP/user-home" CLEAT_E2E_USER_PATH="$u:$PATH" "$o" https://example.com/
  assert_failure 1
  run env CLEAT_E2E_USER_HOME="$TEST_TEMP/user-home" CLEAT_E2E_USER_PATH="$u:$PATH" "$o" -a Safari
  assert_failure 1
  run env CLEAT_E2E_USER_HOME="$TEST_TEMP/user-home" CLEAT_E2E_USER_PATH="$u:$PATH" "$o" -g -a Docker https://example.com/
  assert_failure 1
  # With no home named it opens nothing, sooner than under the home of a case.
  run env -u CLEAT_E2E_USER_HOME CLEAT_E2E_USER_PATH="$u:$PATH" "$o" -g -a Docker
  assert_failure 1
  run cat "$OPENED"
  assert_output ""
}

@test "engine cases: the setup seeds one conversation where cleat resume looks and in the shape its picker takes" {
  engine_world
  local d="$TEST_TEMP/etree/test/e2e" sdir="$TEST_TEMP/eroot/sbx/home/.claude/projects/e2ecage-0123abcd"
  run env PATH="$TEST_TEMP/ebin:$PATH" HOME="$TEST_TEMP/ehome" CLEAT_E2E_ENGINE_ROOT="$TEST_TEMP/eroot" \
    bash "$d/egress-engine.sh" --driver "$d/lib/stand-in-driver.sh" --only G02
  assert_line --regexp '^ok    setup '
  run ls "$sdir"
  assert_output "0e2e5eed-c0de-4a11-8e55-000000000001.jsonl"
  # The picker of the CLI under test names it, so cleat resume passes
  # --resume with its id and never --continue.
  sed 's/^set -euo pipefail$/:/' "$PROJECT_ROOT/bin/cleat" > "$TEST_TEMP/cleat-src.bash"
  run bash -c 'source "$1" >/dev/null 2>&1; _resume_pick_session "$2" ""' _ "$TEST_TEMP/cleat-src.bash" "$sdir"
  assert_output "0e2e5eed-c0de-4a11-8e55-000000000001"
}

@test "desktop driver: freeze fails and says the sleep step stays one for a person" {
  driver_setup
  driver freeze 5
  assert_failure 2
  assert_output --partial "freeze is not modelled"
  run test -f "$STUB/vm.alive"
  assert_success
}

# ── gateway-image.sh: the corpus on the gateway image's own interpreter ──────

# A stand-in for docker that answers what gateway-image.sh asks: the
# Entrypoint of the image, the version of its interpreter, the file lists of
# both images and the corpus. Every call is written to $GWSTUB_CALLS.
gwimg_stub() {
  mkdir -p "$TEST_TEMP/gwbin"
  cat > "$TEST_TEMP/gwbin/docker" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GWSTUB_CALLS"
case "$1" in
  info|build|rmi|pull) exit 0 ;;
  image) printf '%s\n' "$GWSTUB_EP"; exit 0 ;;
  run)
    case "$*" in
      *platform.python_version*) printf '3.13.5\n' ;;
      *os-release*) printf '%s\n' "$GWSTUB_RELEASE" ;;
      *" walk") printf 'F\t/usr/bin/python3.13\tabc\n' ;;
      *" same") cat > /dev/null; printf '%s\n' "$GWSTUB_SAME"; exit "${GWSTUB_SAME_RC:-0}" ;;
      *) printf '%s\n' "$GWSTUB_CORPUS"; exit "${GWSTUB_CORPUS_RC:-0}" ;;
    esac ;;
esac
exit 0
SH
  chmod +x "$TEST_TEMP/gwbin/docker"
  export GWSTUB_CALLS="$TEST_TEMP/gw-calls" CLEAT_E2E_GW_ROOT="$TEST_TEMP/gwroot"
  export GWSTUB_EP='["/usr/bin/python3.13","-I","/usr/local/lib/cleat-gw/gateway.py"]'
  export GWSTUB_SAME="files: 1 of 1 the same" GWSTUB_RELEASE=13
  export GWSTUB_CORPUS="gateway corpus: 96 rows, 96 passed, 0 failed"
  : > "$GWSTUB_CALLS"
}

@test "gateway image: the corpus runs on the interpreter the image's Entrypoint names and its verdict is read" {
  gwimg_stub
  GWSTUB_EP='["/usr/bin/python3.99","-I","/usr/local/lib/cleat-gw/gateway.py"]' \
    PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh"
  assert_success
  assert_line "  interpreter      /usr/bin/python3.99 (Python 3.13.5)"
  assert_line "PASS: 96 rows, 96 passed, 0 failed on /usr/bin/python3.99, Python 3.13.5"
  # The corpus runs in the test image and is handed the interpreter, so it can
  # refuse a python3 that is not it. The call's program spans lines.
  run grep -c -- '--entrypoint /bin/bash cleat-e2e-gw-corpus-' "$GWSTUB_CALLS"
  assert_output "1"
  run grep -c 'exec bash test/gateway/run.sh "[$]@" _ /usr/bin/python3.99$' "$GWSTUB_CALLS"
  assert_output "1"
  # Both images it built are removed.
  run grep -c '^rmi -f cleat-e2e-gw-' "$GWSTUB_CALLS"
  assert_output "2"
}

@test "gateway image: a file of the gateway image that reads otherwise in the test image fails before the corpus runs" {
  gwimg_stub
  GWSTUB_SAME_RC=1 GWSTUB_SAME="$(printf 'differs: /usr/bin/python3.13 (F abc, here F def)\nfiles: 0 of 1 the same')" \
    PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh"
  assert_failure 1
  assert_line "    differs: /usr/bin/python3.13 (F abc, here F def)"
  assert_line "FAIL: the test image does not hold the gateway image's files as they are"
  run grep -c 'test/gateway/run.sh' "$GWSTUB_CALLS"
  assert_output "0"
}

@test "gateway image: a corpus that fails or prints no count is a FAIL" {
  gwimg_stub
  GWSTUB_CORPUS_RC=1 GWSTUB_CORPUS="gateway corpus: 96 rows, 95 passed, 1 failed" \
    PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh"
  assert_failure 1
  assert_line "FAIL: the corpus ended with status 1 on /usr/bin/python3.13, Python 3.13.5"
  GWSTUB_CORPUS="gateway corpus (python3 3.13.5)" PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh"
  assert_failure 1
  assert_line "FAIL: the corpus ended with status 0 on /usr/bin/python3.13, Python 3.13.5"
}

@test "gateway image: an image whose Entrypoint names no interpreter stops the run before any build of the test image" {
  gwimg_stub
  GWSTUB_EP='null' PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh" --image some/gateway:tag
  assert_failure 2
  assert_line "FAIL (setup): the gateway image names no interpreter in its Entrypoint: null"
  run grep -c '^build ' "$GWSTUB_CALLS"
  assert_output "0"
  # A given image is never removed.
  run grep -c '^rmi ' "$GWSTUB_CALLS"
  assert_output "0"
}

@test "gateway image: a gateway image of another Debian release than the tools stops the run before any build of the test image" {
  gwimg_stub
  GWSTUB_RELEASE=12 PATH="$TEST_TEMP/gwbin:$PATH" run "$PROJECT_ROOT/test/e2e/gateway-image.sh" --image some/gateway:tag
  assert_failure 2
  assert_line "  the tools stage of test/gateway/image/Dockerfile moves with the base"
  assert_line "FAIL (setup): the gateway is Debian 12, its test tools Debian 13"
  run grep -c '^build ' "$GWSTUB_CALLS"
  assert_output "0"
}

# ── The job of CI that runs the cage on a real engine ───────────────────────

# The job e2e-egress-linux of .github/workflows/test.yml, one line a step:
# "<index> TAB <timeout-minutes or -> TAB <if or -> TAB <run or uses> TAB <name>".
# Before them "job <its timeout-minutes>" and "said <the sum its comment states>".
egress_job_read() {
  awk '
    function flush() {
      if (n) printf "%d\t%s\t%s\t%s\t%s\n", n, lim, cond, kind, name
    }
    /^  e2e-egress-linux:$/ { inj = 1; next }
    inj && /^  [^ #]/ { flush(); n = 0; inj = 0 }
    !inj { next }
    /^    timeout-minutes:/ { v = $0; sub(/^[^:]*: */, "", v); sub(/ .*/, "", v); print "job " v; next }
    /^    # .* add up to [0123456789]+ minutes/ {
      v = $0; sub(/.* add up to /, "", v); sub(/ .*/, "", v); print "said " v; next
    }
    /^      - / {
      flush(); n++; lim = "-"; cond = "-"; kind = "-"; name = $0
      if (name ~ /^      - uses:/) kind = "uses"
      sub(/^      - [a-z]*: */, "", name)
      next
    }
    /^        timeout-minutes:/ { v = $0; sub(/^[^:]*: */, "", v); sub(/ .*/, "", v); lim = v; next }
    /^        if:/ { v = $0; sub(/^[^:]*: */, "", v); cond = v; next }
    /^        run:/ { kind = "run"; next }
    END { if (inj) flush() }
  ' "$1"
}

@test "CI: the step limits of the cage's job add up to what its comment says and to no more than its own limit" {
  run egress_job_read "$PROJECT_ROOT/.github/workflows/test.yml"
  assert_success
  read -r job <<< "$(awk '$1 == "job" { print $2 }' <<< "$output")"
  read -r said <<< "$(awk '$1 == "said" { print $2 }' <<< "$output")"
  read -r sum count <<< "$(awk -F'\t' '$1 ~ /^[0123456789]+$/ && $2 != "-" { s += $2; c++ } END { print s + 0, c + 0 }' <<< "$output")"
  read -r unlimited <<< "$(awk -F'\t' '$4 == "run" && $2 == "-" { c++ } END { print c + 0 }' <<< "$output")"
  run printf '%s %s' "$job" "$said"
  assert_output --regexp '^[0123456789]+ [0123456789]+$'
  # The comment names the sum and the count of the steps that carry a limit.
  assert_equal "$sum" "$said"
  run grep -c "^    # The limits of its $count steps that carry one add up to $said minutes" "$PROJECT_ROOT/.github/workflows/test.yml"
  assert_output "1"
  # Every step that runs a command carries a limit, else it may take 360.
  assert_equal "$unlimited" "0"
  run test "$sum" -le "$job"
  assert_success
}

@test "CI: the corpus on the gateway image's interpreter runs after the cage harness and its bites, whatever they did" {
  run egress_job_read "$PROJECT_ROOT/.github/workflows/test.yml"
  assert_success
  read -r bites <<< "$(awk -F'\t' '$5 ~ /^Prove the harness bites/ { print $1 }' <<< "$output")"
  read -r harness <<< "$(awk -F'\t' '$5 ~ /^Run the egress harness/ { print $1 }' <<< "$output")"
  gw_line="$(awk -F'\t' '$5 == "The gateway corpus on the gateway image'"'"'s own interpreter"' <<< "$output")"
  gw="${gw_line%%$'\t'*}"
  # Read here: the next run takes the output of the job away.
  read -r skippable <<< "$(awk -F'\t' -v g="$gw" '$1 ~ /^[0123456789]+$/ && $1 + 0 > g + 0 && $3 != "success() || failure()" { c++ } END { print c + 0 }' <<< "$output")"
  run printf '%s %s' "$harness" "$bites"
  assert_output --regexp '^[0123456789]+ [0123456789]+$'
  assert_equal "$(printf '%s' "$gw_line" | cut -f3)" "success() || failure()"
  run test "$gw" -gt "$bites"
  assert_success
  run test "$gw" -gt "$harness"
  assert_success
  # A failed download in the corpus step may skip nothing behind it: every
  # later step runs whatever the steps before it did.
  assert_equal "$skippable" "0"
}
