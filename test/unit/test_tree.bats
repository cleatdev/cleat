#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# The test tree's own speed seams.
#
# source_cli reads the CLI with bats' DEBUG trap lifted and leaves the folder
# of its copy out of bats' trace. The tests here hold what must still be true:
# the trap is back, a failing CLI call still fails its test and names the line
# of the test, a test's own DEBUG trap still sees the CLI, the folder of the
# copy is on the list bats leaves out and a second source_cli behaves as the
# first.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup
  source_cli
}

teardown() {
  _common_teardown
}

# The folder a CLI function was read from, as bats sees it: bats_debug_trap
# compares the folder of BASH_SOURCE with each entry of
# BATS_DEBUG_EXCLUDE_PATHS by its beginning.
_cli_fn_folder() {
  local where
  where="$(shopt -s extdebug; declare -F "$1")"
  where="${where#* }"
  where="${where#* }"
  printf '%s\n' "${where%/*}"
}

_cli_folder_left_out() {
  local dir p
  dir="$(_cli_fn_folder _egress_in_list)"
  for p in ${BATS_DEBUG_EXCLUDE_PATHS[@]+"${BATS_DEBUG_EXCLUDE_PATHS[@]}"}; do
    if [[ "$dir" == "$p"* ]]; then
      printf 'left out: %s\n' "$dir"
      return 0
    fi
  done
  printf 'traced: %s\n' "$dir"
  return 1
}

@test "box of a Linux host: the pin answers one function and the copy of the CLI differs in that one place" {
  local orig="$CLI" os="${OSTYPE:-}"
  source_cli
  _is_macos() { return 0; }
  _box_claude_home_own
  pin_box_linux
  run _box_claude_home_own
  assert_failure
  run _is_macos
  assert_success
  # A change of the harness in the file CLI names is in the copy.
  sed 's/^VERSION=.*/VERSION="9.9.9"/' "$orig" > "$TEST_TEMP/changed"
  CLI="$TEST_TEMP/changed"
  pin_box_linux_cli
  run diff "$TEST_TEMP/changed" "$CLI"
  assert_equal "$(grep -c '^<' <<< "$output")" 1
  assert_line "> _box_claude_home_own() { return 1; }"
  run "$CLI" --version
  assert_output --partial "9.9.9"
  # It finds beside itself what the original finds.
  run test -f "${CLI%/*}/../docker/Dockerfile"
  assert_success
  # A second call takes the copy as it is.
  pin_box_linux_cli
  run test -s "$CLI"
  assert_success
  assert_equal "${OSTYPE:-}" "$os"
  # A function that moved is told, never passed over.
  grep -v '^_box_claude_home_own() {' "$orig" > "$TEST_TEMP/moved"
  run linux_box_cli "$TEST_TEMP/moved" "$TEST_TEMP/moved-box"
  assert_failure
  assert_output --partial "_box_claude_home_own is not where it was"
}

@test "source_cli: the DEBUG trap of bats is back after the CLI is read" {
  local t
  t="$(trap -p DEBUG)"
  run printf '%s\n' "$t"
  assert_output --partial "bats_debug_trap"
}

@test "source_cli: the folder it read the CLI from is on the list bats leaves out of its trace" {
  run _cli_folder_left_out
  assert_success
  assert_output "left out: $TEST_TEMP/repo/bin"
}

@test "source_cli: a second read keeps the trap, lists the folder once and defines the CLI again" {
  _egress_in_list() { return 7; }
  source_cli
  local t n=0 p
  t="$(trap -p DEBUG)"
  run printf '%s\n' "$t"
  assert_output --partial "bats_debug_trap"
  for p in "${BATS_DEBUG_EXCLUDE_PATHS[@]}"; do
    if [[ "$p" == "$TEST_TEMP/repo/bin" ]]; then n=$((n + 1)); fi
  done
  run printf '%s\n' "$n"
  assert_output "1"
  run _egress_in_list b $'a\nb'
  assert_success
}

@test "source_cli: a DEBUG trap of the test's own is kept and still sees the CLI's commands" {
  _own_n=0
  _own() {
    case "$1" in "$TEST_TEMP/repo/bin/"*) _own_n=$((_own_n + 1)) ;; esac
  }
  set -T
  trap '_own "${BASH_SOURCE:-}"' DEBUG
  source_cli
  local t
  t="$(trap -p DEBUG)"
  _egress_in_list b $'a\nb'
  trap - DEBUG
  set +T
  run printf '%s\n' "$t"
  assert_output --partial "_own"
  run printf '%s\n' "$_own_n"
  refute_output "0"
}

@test "source_cli: a bats without bats_add_debug_exclude_path reads the CLI as before, without a word" {
  _without_exclude() {
    unset -f bats_add_debug_exclude_path
    BATS_DEBUG_EXCLUDE_PATHS=()
    source_cli
    declare -F _egress_in_list
  }
  run _without_exclude
  assert_success
  assert_output "_egress_in_list"
}

@test "source_cli: a CLI call that fails still fails its test and the report names the line of the test" {
  local probe="$TEST_TEMP/probe/probe.bats"
  mkdir -p "$TEST_TEMP/probe"
  cat > "$probe" << PROBE
load "$PROJECT_ROOT/test/setup"
setup() { _common_setup; source_cli; }
teardown() { _common_teardown; }
@test "probe: a CLI call that fails" {
  _egress_in_list zzz \$'a\\nb'
  true
}
PROBE
  run "$PROJECT_ROOT/test/bats/bin/bats" --formatter tap "$probe" < /dev/null
  assert_failure 1
  assert_line "not ok 1 probe: a CLI call that fails"
  assert_line "# (in test file $probe, line 5)"
  assert_line "#   \`_egress_in_list zzz \$'a\\nb'' failed"
}

# The known loss: a CLI function that calls exit, or reads an unset variable
# under set -u, leaves bats no trace of its call. bats then reports the line
# of the test before the call and names that line's command. The base named
# the line of the call.
@test "source_cli: a CLI function that exits or meets an unset variable is reported at the line before its call" {
  local probe="$TEST_TEMP/probe/probe.bats"
  mkdir -p "$TEST_TEMP/probe"
  {
    printf 'load "%s/test/setup"\n' "$PROJECT_ROOT"
    cat << 'PROBE'
setup() { _common_setup; CLI="$TEST_TEMP/cleat-probe"; cat "$PROJECT_ROOT/bin/cleat" "$BATS_TEST_DIRNAME/fns" > "$CLI"; source_cli; }
teardown() { _common_teardown; }
@test "probe: a CLI function that exits" {
  : the line before the call
  _pz_exit
  true
}
@test "probe: a CLI function that meets an unset variable" {
  set -u
  _pz_unset
  true
}
PROBE
  } > "$probe"
  printf '%s\n' '_pz_exit() { exit 4; }' '_pz_unset() { printf "%s\n" "$_pz_never_set"; }' \
    > "$TEST_TEMP/probe/fns"
  run "$PROJECT_ROOT/test/bats/bin/bats" --formatter tap "$probe" < /dev/null
  assert_failure 1
  assert_line "not ok 1 probe: a CLI function that exits"
  assert_line "# (in test file $probe, line 5)"
  assert_line "#   \`: the line before the call' failed with status 4"
  assert_line "not ok 2 probe: a CLI function that meets an unset variable"
  assert_line "# (in test file $probe, line 10)"
  assert_line "#   \`set -u' failed"
}

# ── The mutation harness runs bats once an entry ────────────────────────────
# run_mutation takes the count of the tests its filter selects from the plan
# line (1..N) the run itself prints, where it once asked `bats --count` before
# every run. The verdicts are what they were. The fixture is the harness's own
# (mutation_harness_tree), with test files of this file's making beside probe.

_verdict_files() {
  local u="$TEST_TEMP/harness/test/unit"
  cat > "$u/verdicts.bats" << 'BATS'
@test "passes" { true; }
@test "some one" { true; }
@test "some two" { false; }
@test "dies" { kill -KILL "$PPID"; }
BATS
  printf '@test "any" {\n  if then\n}\n' > "$u/broken.bats"
  printf 'exit 3\n@test "any" { false; }\n' > "$u/unreadable.bats"
}

_verdict_registry() {
  cat > "$TEST_TEMP/registry" << 'REG'
cat > "$SED_TMP" << 'SED'
s/pristine/mutated/
SED
try "v_caught" "probe" "$INSTALLER" "$REPO_ROOT/test/unit/probe.bats"
try "v_missed" "passes" "$INSTALLER" "$REPO_ROOT/test/unit/verdicts.bats"
try "v_nomatch" "no test is named so" "$INSTALLER" "$REPO_ROOT/test/unit/verdicts.bats"
try "v_some_pass" "^some " "$INSTALLER" "$REPO_ROOT/test/unit/verdicts.bats"
try "v_dies" "dies" "$INSTALLER" "$REPO_ROOT/test/unit/verdicts.bats"
try "v_unparsable" "any" "$INSTALLER" "$REPO_ROOT/test/unit/broken.bats"
try "v_unreadable" "any" "$INSTALLER" "$REPO_ROOT/test/unit/unreadable.bats"
cat > "$SED_TMP" << 'SED'
s/never-there/x/
SED
try "v_no_change" "probe" "$INSTALLER" "$REPO_ROOT/test/unit/probe.bats"
cat > "$SED_TMP" << 'SED'
s/.*/if then/
SED
try "v_no_parse" "probe" "$INSTALLER" "$REPO_ROOT/test/unit/probe.bats"
REG
}

_g() { printf '%s' $'\033[0;32m'"$1"$'\033[0m'; }
_r() { printf '%s' $'\033[0;31m'"$1"$'\033[0m'; }
_y() { printf '%s' $'\033[0;33m'"$1"$'\033[0m'; }

@test "harness: every verdict, the totals and the exit are what they were with one bats run an entry" {
  _verdict_registry
  mutation_harness_tree "$TEST_TEMP/registry"
  _verdict_files
  export HARNESS_OBS="$TEST_TEMP/obs" _CLEAT_TEST_LOCK_DIR="$TEST_TEMP/harness/.lock"
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX -u MUTATION_MAX_SKIPPED \
    "$TEST_TEMP/harness/test/mutation_regressions.sh"
  assert_failure 1
  assert_line "$(_g "✔ v_caught: CAUGHT")"
  assert_line --partial "$(_r "✖ v_missed: MISSED")"
  assert_line --partial "$(_r "✖ v_nomatch: NO MATCH")"
  assert_line "$(_g "✔ v_some_pass: CAUGHT")"
  assert_line "$(_g "✔ v_dies: CAUGHT")"
  assert_line --partial "$(_r "✖ v_unparsable: NO MATCH")"
  assert_line --partial "$(_r "✖ v_unreadable: NO MATCH")"
  assert_line --partial "$(_y "~ v_no_change: SKIPPED")"
  assert_line --partial "$(_y "~ v_no_parse: SKIPPED")"
  assert_line "  Total:   9"
  assert_line "  Caught:  $(_g 3)"
  assert_line "  Missed:  $(_r 4)"
  assert_line "  Skipped: $(_y 2)"
  assert_line "  - v_missed → passes"
  assert_line "  - v_nomatch → no test is named so"
  assert_line "  - v_unparsable → any"
  assert_line "  - v_unreadable → any"
  run cat "$TEST_TEMP/harness/install.sh"
  assert_output "pristine install.sh"
}

@test "harness: one entry by its name and one shard read as they did with one bats run an entry" {
  _verdict_registry
  mutation_harness_tree "$TEST_TEMP/registry"
  _verdict_files
  export HARNESS_OBS="$TEST_TEMP/obs" _CLEAT_TEST_LOCK_DIR="$TEST_TEMP/harness/.lock"
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX \
    "$TEST_TEMP/harness/test/mutation_regressions.sh" v_some_pass
  assert_success
  assert_line "$(_g "✔ v_some_pass: CAUGHT")"
  assert_line "  Total:   1"
  run env MUTATION_SHARD_TOTAL=3 MUTATION_SHARD_INDEX=1 MUTATION_MAX_SKIPPED=0 \
    "$TEST_TEMP/harness/test/mutation_regressions.sh"
  assert_failure 1
  assert_line "  Shard:   1/3 (3 of the 9 entries)"
  assert_line --partial "$(_r "✖ v_missed: MISSED")"
  assert_line "$(_g "✔ v_dies: CAUGHT")"
  assert_line --partial "$(_y "~ v_no_change: SKIPPED")"
  assert_line "  Total:   3"
  refute_line --partial "v_caught"
}

@test "harness: an entry runs bats once and asks for the count alone only when the run printed no plan" {
  _verdict_registry
  mutation_harness_tree "$TEST_TEMP/registry"
  _verdict_files
  local h="$TEST_TEMP/harness"
  rm "$h/test/bats"
  mkdir -p "$h/test/bats/bin"
  cat > "$h/test/bats/bin/bats" << STANDIN
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TEST_TEMP/bats.calls"
exec "$PROJECT_ROOT/test/bats/bin/bats" "\$@"
STANDIN
  chmod +x "$h/test/bats/bin/bats"
  export HARNESS_OBS="$TEST_TEMP/obs" _CLEAT_TEST_LOCK_DIR="$h/.lock"
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX "$h/test/mutation_regressions.sh" v_caught
  assert_success
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX "$h/test/mutation_regressions.sh" v_unreadable
  assert_failure 1
  run cat "$TEST_TEMP/bats.calls"
  assert_output "$(printf '%s\n' \
    "--formatter tap --filter probe $h/test/unit/probe.bats" \
    "--formatter tap --filter any $h/test/unit/unreadable.bats" \
    "--count --filter any $h/test/unit/unreadable.bats")"
}

@test "harness: the output of bats is removed on every way out, a TERM among them" {
  local h="$TEST_TEMP/harness" pid st=0 n=0
  cat > "$TEST_TEMP/registry" << 'REG'
cat > "$SED_TMP" << 'SED'
s/pristine/mutated/
SED
try "w_first" "probe" "$INSTALLER" "$REPO_ROOT/test/unit/probe.bats"
try "w_nomatch" "no test is named so" "$INSTALLER" "$REPO_ROOT/test/unit/probe.bats"
[[ -z "${HARNESS_VANISH:-}" ]] || rm -f "$INSTALLER_BACKUP"
try "w_waits" "waits" "$INSTALLER" "$REPO_ROOT/test/unit/wait.bats"
REG
  mutation_harness_tree "$TEST_TEMP/registry"
  cat > "$h/test/unit/wait.bats" << 'BATS'
@test "waits" {
  : > "$HARNESS_WAIT/started"
  local n=0
  while [ ! -e "$HARNESS_WAIT/go" ] && [ "$n" -lt 600 ]; do sleep 0.1; n=$((n + 1)); done
  false
}
BATS
  mkdir -p "$TEST_TEMP/tmpd" "$TEST_TEMP/wait"
  export HARNESS_OBS="$TEST_TEMP/obs" _CLEAT_TEST_LOCK_DIR="$h/.lock" HARNESS_WAIT="$TEST_TEMP/wait"
  export TMPDIR="$TEST_TEMP/tmpd"
  : > "$TEST_TEMP/wait/go"
  # The end of a run.
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX "$h/test/mutation_regressions.sh"
  assert_failure 1
  assert_line --partial "w_nomatch: NO MATCH"
  run find "$TMPDIR" -name 'cleat-mutation-tap.*'
  assert_output ""
  # A backup gone in the middle of a run.
  run env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX HARNESS_VANISH=1 \
    "$h/test/mutation_regressions.sh"
  assert_failure 2
  run find "$TMPDIR" -name 'cleat-mutation-tap.*'
  assert_output ""
  # A TERM while bats runs an entry. The run before had no backup to put the
  # target back from.
  printf 'pristine install.sh\n' > "$h/install.sh"
  rm -f "$TEST_TEMP/wait/go" "$TEST_TEMP/wait/started"
  env -u MUTATION_SHARD_TOTAL -u MUTATION_SHARD_INDEX "$h/test/mutation_regressions.sh" w_waits \
    > "$TEST_TEMP/term.out" 2>&1 3>&- &
  pid=$!
  while [ ! -e "$TEST_TEMP/wait/started" ] && [ "$n" -lt 600 ]; do sleep 0.1; n=$((n + 1)); done
  run find "$TMPDIR" -name 'cleat-mutation-tap.*'
  assert_output --partial "cleat-mutation-tap."
  kill -TERM "$pid"
  : > "$TEST_TEMP/wait/go"
  wait "$pid" || st=$?
  run printf '%s\n' "$st"
  assert_output "143"
  run find "$TMPDIR" -name 'cleat-mutation-tap.*'
  assert_output ""
  run cat "$h/install.sh"
  assert_output "pristine install.sh"
}
