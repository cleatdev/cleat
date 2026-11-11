#!/usr/bin/env bats
# test/e2e/egress-owned.sh and test/e2e/ci-legs.sh, as far as a host with no
# engine of its own can ask them anything: the case list and the refusal. The
# cases themselves need a Docker engine made for a test. They run in a bottle.
load "../setup"

setup() {
  _common_setup
  export OWNED_CALLS="$TEST_TEMP/docker.calls"
  mkdir -p "$TEST_TEMP/stubbin"
  : > "$OWNED_CALLS"
  local t
  for t in docker sudo curl git; do
    printf '#!/bin/sh\necho "%s $*" >> "$OWNED_CALLS"\nexit 1\n' "$t" > "$TEST_TEMP/stubbin/$t"
    chmod +x "$TEST_TEMP/stubbin/$t"
  done
  export PATH="$TEST_TEMP/stubbin:$PATH"
}

teardown() {
  _common_teardown
}

@test "owned cases: --list names every case and asks docker nothing" {
  run "$PROJECT_ROOT/test/e2e/egress-owned.sh" --list
  assert_success
  assert_line --index 0 --partial "O01  "
  assert_line --partial "O15  "
  run cat "$OWNED_CALLS"
  assert_output ""
}

# The one switch of the scripts that reach across a daemon. On a host that is
# itself an owned test engine (a bottle, a throwaway CI runner) the file is
# there and nothing can be asked of the refusal, so the test says so and stops.
@test "owned cases: without the owned-engine file the script refuses before docker is asked" {
  if [ -f /etc/cleat-e2e-owned-engine ]; then skip "this host is an owned test engine"; fi
  local a
  for a in "" "--only O09" "--teardown" "--assume-validated"; do
    : > "$OWNED_CALLS"
    # shellcheck disable=SC2086
    run "$PROJECT_ROOT/test/e2e/egress-owned.sh" $a
    assert_failure 2
    assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
    run cat "$OWNED_CALLS"
    assert_output ""
  done
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-owned"
  # Its bite script reaches across the daemon the same way.
  : > "$OWNED_CALLS"
  run "$PROJECT_ROOT/test/e2e/prove-owned-bites.sh"
  assert_failure 2
  assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
  run cat "$OWNED_CALLS"
  assert_output ""
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-owned"
}

@test "owned cases: the bite script and the CI legs script list what they hold and ask docker nothing" {
  run "$PROJECT_ROOT/test/e2e/prove-owned-bites.sh" --list
  assert_success
  assert_line --index 0 --partial "O01 "
  assert_line --partial "must end: FAIL"
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --list
  assert_success
  assert_line --index 0 --partial "lint "
  assert_line --partial "owned "
  run cat "$OWNED_CALLS"
  assert_output ""
}
