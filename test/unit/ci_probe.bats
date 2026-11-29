#!/usr/bin/env bats
# test/ci-probe.sh, the step "What this runner is" of CI: what the shell, the
# locale and awk of a runner do with a range, a byte that is no UTF-8 and a
# rebuild of PATH. A red leg is read by its lines, so each starts with a
# fixed word. A probe that ended a job would hide the leg it describes.
load "../setup"

setup() {
  _common_setup
}

teardown() {
  _common_teardown
}

@test "ci probe: it ends 0 and prints every fixed word" {
  run env PATH="$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" bash "$PROJECT_ROOT/test/ci-probe.sh"
  assert_success
  assert_line --regexp '^uname: '
  assert_line --regexp '^bash-bin: /bin/bash '
  assert_line --regexp '^bash-env: '
  assert_line --regexp '^LANG: '
  assert_line --regexp '^LC_ALL: '
  assert_line --regexp '^LC_COLLATE: '
  assert_line --regexp '^LC_CTYPE: '
  assert_line --regexp '^case-range: /bin/bash runner My='
  assert_line --regexp '^case-range: /bin/bash LC_ALL=C My='
  assert_line --regexp '^case-range: /bin/bash LC_COLLATE=C My='
  assert_line --regexp '^case-range: /bin/bash LC_ALL=en_US.UTF-8 My='
  assert_line --regexp '^regex-range: /bin/bash runner My='
  assert_line --regexp '^awk-ff: runner status='
  assert_line --regexp '^awk-ff: LC_ALL=C status='
  assert_line --regexp '^awk-length: runner '
  assert_line --regexp '^dotdot: '
  assert_line --regexp '^devfd: /bin/bash status=[0-9]+$'
  assert_line --regexp '^path-entries: [0-9]+$'
  assert_line --regexp '^path-mnt: [0-9]+$'
  assert_line --regexp '^rebuild-5: /bin/bash [0-9.]+ seconds$'
  assert_line --regexp '^version: [0-9.]+ seconds$'
}
