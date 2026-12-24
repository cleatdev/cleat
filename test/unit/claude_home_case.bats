#!/usr/bin/env bats
# The parts of test/integration/claude_home.bats and of its workflow steps that
# need no engine. The case runs on a Mac runner alone, where a helper that sees
# nothing would make it green for good.

load "../setup"
load "../integration/claude_home"

setup() {
  _common_setup
  FOLDER="$TEST_TEMP/folder"
}

teardown() { _common_teardown; }

@test "claude home case: the names a box is asked for come once and are none of the list" {
  run ch_more_names settings.json
  assert_output "Settings.json
SETTINGS.JSON
settings.JSON"
  run ch_more_names CLAUDE.md
  assert_output "cLAUDE.md
CLAUDE.MD"
  # None is one of the names themselves and none comes twice.
  run bash -c 'printf "%s\n" $1 | grep -Fx -f <(printf "%s\n" "$2")' _ "$CH_NAMES" "$(ch_all_names)"
  assert_output ""
  run bash -c 'printf "%s\n" "$1" | sort | uniq -d' _ "$(ch_all_names)"
  assert_output ""
}

@test "claude home case: every file Cleat covers at the root of the folder is one of the names" {
  source_cli
  local n
  for n in settings.json CLAUDE.md history.jsonl $_CLAUDE_INSTR_FILES; do
    case " $CH_NAMES " in *" $n "*) ;; *) fail "$n is not tried" ;; esac
  done
  ch_plant "$FOLDER"
  run ls -A "$FOLDER"
  assert_equal "${#lines[@]}" 9
  run cat "$FOLDER/settings.json"
  assert_output '{"model":"canary-settings.json"}'
}

@test "claude home case: a changed, a new and a missing file show in the state of the folder" {
  local before
  ch_plant "$FOLDER"
  before="$(ch_host_state "$FOLDER")"
  # What Cleat makes for the two folders a box still gets is not counted.
  mkdir -p "$FOLDER/plugins/x" "$FOLDER/projects/key"
  echo a > "$FOLDER/plugins/x/f"
  echo a > "$FOLDER/projects/key/f"
  run ch_host_state "$FOLDER"
  assert_output "$before"
  echo written > "$FOLDER/loop.md"
  run ch_host_state "$FOLDER"
  refute_output "$before"
  ch_plant "$FOLDER"
  run ch_host_state "$FOLDER"
  assert_output "$before"
  # A new file under a name of its own: a new file on any disk a test runs on.
  : > "$FOLDER/other.md"
  run ch_host_state "$FOLDER"
  refute_output "$before"
  rm -f "$FOLDER/other.md" "$FOLDER/daemon.json"
  run ch_host_state "$FOLDER"
  refute_output "$before"
  # An empty folder more counts too.
  ch_plant "$FOLDER"
  mkdir "$FOLDER/agents"
  run ch_host_state "$FOLDER"
  refute_output "$before"
}

@test "claude home case: the look in the box names what it finds and writes each name" {
  local probe first
  mkdir -p "$FOLDER"
  probe="${CH_PROBE/\/home\/coder\/.claude/$FOLDER}"
  # The first look asks for nine names, one for each name of the list, so
  # that none is there before its own write on any disk a test runs on.
  first="$(printf '%s\n' $CH_NAMES | LC_ALL=C tr 'abcdefghijklmnopqrstuvwxyz' 'ABCDEFGHIJKLMNOPQRSTUVWXYZ')"
  run sh -c "$probe" <<< "$first"
  assert_success
  assert_output "done"
  # Nine names were asked for and each was written.
  run ls -A "$FOLDER"
  assert_equal "${#lines[@]}" 9
  run cat "$FOLDER/SETTINGS.JSON"
  assert_output "written"
  # A second look sees what stands there.
  run sh -c "$probe" <<< $'SETTINGS.JSON\nnone.md'
  assert_output "SETTINGS.JSON: SEEN
done"
  mkdir "$FOLDER/held.md"
  run sh -c "$probe" <<< "held.md"
  assert_output --partial "held.md: NOT WRITTEN"
}

# The commands of a workflow step, by its name, with the runner's own words.
_step() {                                # <name>
  awk -v want="      - name: $1" '
    $0 == want { on = 1; print; next }
    on && (/^      - / || /^  [a-z]/ || /^      #/) { exit }
    on { print }' "$PROJECT_ROOT/.github/workflows/test.yml"
}

_step_run() {                            # <name>
  _step "$1" | awk 'p { sub(/^          /, ""); print } /^        run: \|$/ { p = 1 }'
}

@test "claude home case: a step passes for the case that passed and for nothing else" {
  local name log want
  mkdir -p "$TEST_TEMP/repo/test/integration" "$TEST_TEMP/runner"
  printf '%s\n' '#!/bin/sh' 'echo "$1" > "$RUNNER_TEMP/file"' 'cat "$RUNNER_TEMP/said"' 'exit "$(cat "$RUNNER_TEMP/rc")"' \
    > "$TEST_TEMP/repo/test/integration/run.sh"
  chmod +x "$TEST_TEMP/repo/test/integration/run.sh"
  for name in "Claude folder of a box on Docker Desktop" "Claude folder of a box on Colima"; do
    _step_run "$name" > "$TEST_TEMP/step.sh"
    while IFS='|' read -r want log; do
      printf '%s\n' "${want#* }" > "$TEST_TEMP/runner/rc"
      printf '%b\n' "$log" > "$TEST_TEMP/runner/said"
      run bash -c 'cd "$1" && RUNNER_TEMP="$2" HOME="$2/home" bash --noprofile --norc -eo pipefail "$3"' _ \
        "$TEST_TEMP/repo" "$TEST_TEMP/runner" "$TEST_TEMP/step.sh"
      assert_equal "$name, $log: $status" "$name, $log: ${want% *}"
    done <<'ROWS'
0 0|1..1\nok 1 integration: the case
1 1|1..1\nnot ok 1 integration: the case
1 0|1..1\nok 1 integration: the case # skip no daemon
1 0|docker daemon not responding, skipping integration tests
1 0|
1 1|1..1\nok 1 integration: the case
ROWS
    run cat "$TEST_TEMP/runner/file"
    assert_output "claude_home.bats"
  done
}

@test "claude home case: a red step is red, also after a step before it failed" {
  local name
  for name in "Claude folder of a box on Docker Desktop" "Claude folder of a box on Colima"; do
    run _step "$name"
    assert_line "        if: success() || failure()"
    refute_output --partial "continue-on-error:"
  done
  # Each name stands once: a reader of the run asks for it by name.
  run grep -c 'name: Claude folder of a box on ' "$PROJECT_ROOT/.github/workflows/test.yml"
  assert_output "2"
}

@test "claude home case: off a Mac the case is skipped and says why" {
  mkdir -p "$TEST_TEMP/bin"
  printf '%s\n' '#!/bin/sh' 'echo Linux' > "$TEST_TEMP/bin/uname"
  chmod +x "$TEST_TEMP/bin/uname"
  PATH="$TEST_TEMP/bin:$PATH" run "$PROJECT_ROOT/test/bats/bin/bats" --formatter tap "$PROJECT_ROOT/test/integration/claude_home.bats"
  assert_success
  assert_output --partial "# skip"
  assert_output --partial "mounts the Claude folder of the host"
}
