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
