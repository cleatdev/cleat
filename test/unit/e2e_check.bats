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
  mkdir -p "$TREE/test/e2e/lib" "$TREE/test/unit" "$TREE/test/pty" "$STUB" "$BIN" "$TEST_TEMP/work" "$TEST_TEMP/dd"
  : > "$CALLS"
  export STUB CALLS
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
if [ -f "$STUB/$key.out" ]; then
  cat "$STUB/$key.out"
elif [ "$key" = suite ]; then
  printf '  ✔ egress_alpha  (3 passed)\n  ✔ egress_pty  (40 passed)\n  All tests passed\n  43 total  43 passed  (9s)\n'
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
  for s in egress-real prove-bites egress-engine egress-claude egress-owned; do
    case "$s" in
      egress-claude) flags="# takes no flag of the two" ;;
      egress-owned) flags="# takes --assume-validated and --i-own-this-daemon" ;;
      *) flags="# takes --assume-validated" ;;
    esac
    { printf '#!/usr/bin/env bash\n%s\n' "$flags"; cat <<'SH'
me="$(basename "$0" .sh)"
if [ "${1:-}" = --list ]; then
  printf 'E01  shape\nE20  a denial\nE76  setup commands\nE78  relay death\nE79  orphaned gateway\nE80  gateway crash\nE84  out of pids\nE90  refusing engine\n'
  exit 0
fi
printf '%s %s\n' "$me" "$*" >> "$CALLS"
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
[ -f "$STUB/$me.sleep" ] && { : > "$STUB/$me.started"; sleep "$(cat "$STUB/$me.sleep")"; }
if [ -f "$STUB/$me.out" ]; then cat "$STUB/$me.out"; else printf 'ok    E01   shape\nPASS: 3 ok, 0 failed, 0 known gaps still open. Cases run: 3, in 5s, on engine-linux\n'; fi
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
  cat "$STUB/bottle-ls.out" 2>/dev/null
  exit 0
fi
printf 'bottle %s\n' "$*" >> "$CALLS"
# How many arguments the verb was handed: the line above cannot show whether
# a path with a space came as one.
echo "$#" > "$STUB/bottle-$verb.argc"
rc="$(cat "$STUB/bottle-$verb.rc" 2>/dev/null || echo 0)"
[ "$rc" = 0 ] || { echo "bottle: $verb refused"; exit "$rc"; }
if [ "$verb" = exec ]; then cd "$BOTTLE_WORK" && exec bash -c "$3"; fi
exit 0
SH
  export BOTTLE_WORK="$TEST_TEMP/work"

  # Tools check.sh may call. python3 stands in for the lint, so these tests
  # need no Python. docker only records.
  cat > "$BIN/python3" <<'SH'
#!/usr/bin/env bash
printf 'python3 %s\n' "$(basename "$1")" >> "$CALLS"
if [ -f "$STUB/lint.out" ]; then cat "$STUB/lint.out"; else echo "portlint: 9 file(s), nothing a Mac lacks (bash: 3.2.57(1)-release)"; fi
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
  chmod +x "$BIN"/*
}

teardown() {
  # The stand-in for Docker Desktop's VM is a sleep of this test's own.
  if [ -f "${STUB:-/nonexistent}/vm.pid" ]; then kill -KILL "$(cat "$STUB/vm.pid")" 2>/dev/null || true; fi
  _common_teardown
}

# check.sh from the tree of stand-ins, with the stand-in tools first in PATH
# and Docker Desktop's settings looked for in an empty directory.
check() {
  run env PATH="$BIN:$PATH" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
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
  assert_line --regexp '^  pty +ok +[0-9]+s +here +40 passed \(inside the unit run\)$'
  assert_line --regexp '^  login +- +- +- +no test/e2e/egress-login\.sh in this tree$'
  assert_line --regexp '^PASS: 9 layers ok, 1 not run\. The full check took '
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
  assert_line --regexp '^  lint +ok +[0-9]+s +here +9 file\(s\), nothing a Mac lacks'
  assert_line --regexp '^  unit +ok +[0-9]+s +here +2 passed in 3 egress files$'
  assert_line --regexp '^  pty +ok +[0-9]+s +here +2 passed$'
  assert_line --regexp '^  real +ok +[0-9]+s +bottle +3 ok, 0 failed, 0 known gaps still open'
  assert_line --regexp '^  bites +- +- +- +in the full check only$'
  assert_line --regexp '^  facts +ok +[0-9]+s +here +vm manager: unknown, file sharing: unknown$'
  assert_line "  Still for a person:"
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
  printf '1..2\nok 1 first # skip python3 is not on this host\nok 2 second # skip python3 is not on this host\n' > "$STUB/pty.out"
  check --only pty
  assert_failure 1
  assert_line --regexp '^  pty +FAIL .*tests were skipped'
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
  run env PATH="$BIN:$PATH" CLEAT_FACTS_DD_DIR="$TEST_TEMP/dd" CLEAT_FACTS_DD_APP="$TEST_TEMP/no-app" \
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

@test "check --native: a Ctrl-C typed at a terminal reaches the harness once, so its removal is not cut short and what it started ends too" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  echo Linux > "$STUB/uname"
  : > "$STUB/egress-real.cleans-up"
  # check.sh runs in a pseudo-terminal of its own. Once the harness has
  # started, the byte a Ctrl-C key sends is written to that terminal, which
  # then signals every program of its foreground group, as a real one does.
  cat > "$TEST_TEMP/ctrl-c.py" <<'PY'
import os, pty, select, signal, sys, time
started = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
out = b""
sent = False
deadline = time.time() + 60
while True:
    ready, _, _ = select.select([fd], [], [], 0.1)
    if ready:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        out += data
    if not sent and os.path.exists(started):
        os.write(fd, b"\x03")
        sent = True
    if time.time() > deadline:
        os.kill(pid, signal.SIGKILL)
        break
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace").replace("\r\n", "\n"))
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 99)
PY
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

@test "check: the list for a person drops the Mac run after a full native pass on macOS and the facts once both are read" {
  check
  assert_line --partial "The harness on the Mac itself, once for a release"
  assert_line --partial "The VM manager and the file sharing kind for the validation record"
  echo Darwin > "$STUB/uname"
  printf '{"UseVirtualizationFramework": true, "UseVirtualizationFrameworkVirtioFS": true}\n' > "$TEST_TEMP/dd/settings-store.json"
  check --full --native
  assert_success
  refute_line --partial "The harness on the Mac itself, once for a release"
  refute_line --partial "The VM manager and the file sharing kind for the validation record"
  assert_line --partial "One real Claude Code session in the cage"
  assert_line --regexp '^    vm manager +Apple Virtualization framework$'
}

# ── portlint: the tripwire ───────────────────────────────────────────────────

@test "portlint: every script a Mac run executes is free of GNU-only forms and parses under every bash here" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  run python3 "$PORTLINT"
  assert_success
  assert_line --partial "nothing a Mac lacks"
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
# of the form of one, and nothing else.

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

@test "host-facts: a settings key the script does not know is counted, named only with --key-names and its string value is never printed" {
  cat > "$TEST_TEMP/dd/settings-store.json" <<'JSON'
{
  "UseVirtualizationFramework": true,
  "VirtualMachineName": "firstname-macbook",
  "VmmHelperCount": 3
}
JSON
  facts --no-docker
  assert_success
  assert_line --regexp '^  related keys +UseVirtualizationFramework=true and 2 this script does not know \(--key-names names them\)$'
  refute_output --partial "VirtualMachineName"
  refute_output --partial "VmmHelperCount"
  refute_output --partial "firstname-macbook"
  facts --no-docker --key-names --tsv "$TEST_TEMP/facts.tsv"
  assert_success
  assert_line --partial "keys this script does not know, for your eyes before they go anywhere: VirtualMachineName=a-string VmmHelperCount=3"
  refute_output --partial "firstname-macbook"
  # The names are for the terminal. The record never holds one.
  run grep -c -e "VirtualMachineName" -e "VmmHelperCount" -e "firstname" "$TEST_TEMP/facts.tsv"
  assert_output "0"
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
  assert_line --partial "UNVERIFIED: NEVER RUN ON macOS"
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

real_bottle_setup() {
  [ -f "$PROJECT_ROOT/test/e2e/bottle.sh" ] || skip "test/e2e/bottle.sh is not in this tree"
  cp "$PROJECT_ROOT/test/e2e/bottle.sh" "$TREE/test/e2e/bottle.sh"
  cp -R "$PROJECT_ROOT/test/e2e/engine" "$TREE/test/e2e/engine"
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
    case "$*" in *" -f "*) echo 1 ;; esac
    exit 0 ;;
  image) exit 0 ;;
  volume) case "$2" in inspect) exit 1 ;; *) exit 0 ;; esac ;;
  run)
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
}

@test "check with the real bottle tool: a bottle that is already there is read off the tool's own list and left alone" {
  real_bottle_setup
  echo mtbottle-check > "$STUB/containers"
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
  run cat "$CALLS"
  assert_line "docker start mtbottle-check"
  refute_line --partial "docker rm"
}

# ── checkbites: the list of breaks that proves these tests bite ──────────────

@test "checkbites: every break still finds its text once and one that does not is named" {
  run python3 "$PROJECT_ROOT/test/e2e/lib/checkbites.py" --check
  assert_success
  assert_line --regexp '^PASS: [0-9]+ breaks, each finds its text once$'
  # A rewrite of one guarded line in a copy of the tree leaves its entry behind.
  mkdir -p "$TEST_TEMP/copy/test/pty"
  cp -R "$PROJECT_ROOT/test/e2e" "$TEST_TEMP/copy/test/e2e"
  cp "$PROJECT_ROOT/test/pty/walk.sh" "$TEST_TEMP/copy/test/pty/walk.sh"
  sed 's/^SLOW_CASES=/SLOW_ONES=/' "$PROJECT_ROOT/test/e2e/check.sh" > "$TEST_TEMP/copy/test/e2e/check.sh"
  run python3 "$TEST_TEMP/copy/test/e2e/lib/checkbites.py" --check
  assert_failure 1
  assert_line --regexp '^STALE +M02 .*0 times, not once$'
  assert_line --regexp '^FAIL: 1 of [0-9]+ breaks no longer find their text$'
}

# ── engine-desktop-mac: the driver that takes Docker Desktop away ────────────
# The driver was written on Linux and never run on a Mac. These tests prove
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
  desktop)
    printf 'docker %s\n' "$*" >> "$CALLS"
    case "$2" in
      stop) [ -f "$STUB/desktop-stop.fails" ] && exit 1; vm-end; rm -f "$STUB/app.running" ;;
      restart) vm-end; vm-start; : > "$STUB/app.running" ;;
    esac ;;
esac
exit 0
SH
  cat > "$DBIN/osascript" <<'SH'
#!/usr/bin/env bash
printf 'osascript %s\n' "$*" >> "$CALLS"
[ -f "$STUB/osascript.refused" ] && { echo "execution error: Not authorized to send Apple events" >&2; exit 1; }
[ -f "$STUB/osascript.ignored" ] && exit 0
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
# pgrep -f <pattern>: the VM by the name a test gave it, the application by
# its path.
case "$2" in
  Docker*) [ -f "$STUB/app.running" ] && { echo 4242; exit 0; } ;;
  *) if [ -f "$STUB/vm.alive" ] && [ "$(cat "$STUB/vm.name" 2>/dev/null)" = "$2" ]; then cat "$STUB/vm.pid"; exit 0; fi ;;
esac
exit 1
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
    CLEAT_E2E_DESKTOP_DOWN_WAIT=2 CLEAT_E2E_DESKTOP_CRASH_WAIT=20 CLEAT_E2E_DESKTOP_HEAL_WAIT="${HEAL:-2}" \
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
  assert_line --partial "UNVERIFIED"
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
  assert_output "stopped: by the quit Apple event. Processes that hold a VM afterwards: none"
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

@test "desktop driver: start opens the application when it does not run" {
  driver_setup
  driver stop
  : > "$CALLS"
  driver start
  assert_success
  assert_output "started: by open on the application"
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

@test "desktop driver: freeze fails and says the sleep step stays one for a person" {
  driver_setup
  driver freeze 5
  assert_failure 2
  assert_output --partial "freeze is not modelled"
  run test -f "$STUB/vm.alive"
  assert_success
}
