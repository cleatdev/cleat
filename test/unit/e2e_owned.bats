#!/usr/bin/env bats
# test/e2e/egress-owned.sh, its bite script and test/e2e/ci-legs.sh, as far as
# a host with no engine of its own can ask them anything: the lists, the
# refusals, which legs a run takes and that the lint leg does not start where
# the machine has not the memory to spare. The cases themselves need a Docker
# engine made for a test. They run in a bottle.
load "../setup"

setup() {
  _common_setup
  export OWNED_CALLS="$TEST_TEMP/docker.calls"
  mkdir -p "$TEST_TEMP/stubbin"
  : > "$OWNED_CALLS"
  local t
  # shellcheck is here too: on a machine that has the real one no test of
  # this file may ever start it on bin/cleat, which takes ten gigabytes.
  for t in docker sudo curl git shellcheck; do
    printf '#!/bin/sh\necho "%s $*" >> "$OWNED_CALLS"\nexit 1\n' "$t" > "$TEST_TEMP/stubbin/$t"
    chmod +x "$TEST_TEMP/stubbin/$t"
  done
  export PATH="$TEST_TEMP/stubbin:$PATH"
}

teardown() {
  _common_teardown
}

# ci-legs.sh runs only on a Linux host with GNU env (--default-signal) and
# setsid: a bottle or a CI runner. Anywhere else it refuses before it does
# anything. This prints the words of that refusal on this host, or nothing
# where the script runs. A Mac is refused for not being Linux. A Linux kernel
# under other tools (the BSD userland leg, an older coreutils) is refused
# for the tool it lacks.
ci_refusal() {
  if [ "$(uname -s)" != Linux ]; then printf 'this script is for a Linux engine host'; return 0; fi
  if ! env --default-signal=INT true 2>/dev/null; then printf 'env has no --default-signal here'; return 0; fi   # portable: a probe, the tests branch on its answer
  if ! command -v setsid >/dev/null 2>&1; then printf 'setsid is not on PATH'; fi
}

@test "owned cases: --list names every case and asks docker nothing" {
  run "$PROJECT_ROOT/test/e2e/egress-owned.sh" --list
  assert_success
  assert_line --index 0 --partial "O01  "
  assert_line --partial "O18  "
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

# The inventory of the teardown, held against lists a test writes: the
# function is taken out of the script and run with no engine. Prints what it
# said and how many objects it counted as left behind.
owned_inventory() {                      # <logs dir>
  bash -c '
    say() { printf "%s\n" "$*"; }
    LOGS="$1"
    E2E_CAND_TAG="cleat-e2e-owned:candidate"
    REL_IMAGE="ghcr.io/cleatdev/cleat:v9.8.6"
    GWIMG="ghcr.io/cleatdev/cleat-gateway@sha256:0123"
    CLI_VERSION="9.8.7"
    eval "$(sed -n "/^INV_BAD=0\$/,/^}\$/p" "$2")"
    inventory_check
    printf "left behind: %s\n" "$INV_BAD"
  ' _ "$1" "$PROJECT_ROOT/test/e2e/egress-owned.sh"
}

@test "owned cases: the image the refresh pulls for the version under test is kept for the next run and any other new image is left behind" {
  # From the day v1.6.0 was tagged its image was on the registry. The yes of
  # O05 pulled it and the inventory called it left behind, so a run with 18
  # cases of 18 ok ended FAIL on the runner of CI.
  local inv="$TEST_TEMP/inv" k
  mkdir -p "$inv"
  for k in containers volumes networks images; do
    : > "$inv/inv.$k.before"
    : > "$inv/inv.$k.after"
  done
  printf '%s\n' "cleat:latest" > "$inv/inv.images.before"
  printf '%s\n' "cleat-e2e-owned:candidate" "cleat:latest" "ghcr.io/cleatdev/cleat-gateway:v1" \
    "ghcr.io/cleatdev/cleat:v9.8.6" "ghcr.io/cleatdev/cleat:v9.8.7" > "$inv/inv.images.after"
  run owned_inventory "$inv"
  assert_success
  assert_line "  kept for the next run: image ghcr.io/cleatdev/cleat:v9.8.7"
  assert_line "  kept for the next run: image ghcr.io/cleatdev/cleat:v9.8.6"
  assert_line "left behind: 0"
  # Another version of the same image is nothing this run should have made.
  printf '%s\n' "cleat:latest" "ghcr.io/cleatdev/cleat:v9.8.7" "ghcr.io/cleatdev/cleat:v9.8.8" > "$inv/inv.images.after"
  printf '%s\n' "cleat-e2e-stray" > "$inv/inv.containers.after"
  run owned_inventory "$inv"
  assert_success
  assert_line "  LEFT BEHIND by this run: image ghcr.io/cleatdev/cleat:v9.8.8"
  assert_line "  LEFT BEHIND by this run: containers cleat-e2e-stray"
  assert_line "left behind: 2"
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

# A refactor of bin/cleat that moves or rewords one of the lines the bite
# script breaks would stop that script in its next bottle run. This says so
# at once: each break is applied to a copy. It must change exactly one line
# and leave a script bash can read. No engine is asked.
@test "owned cases: every break of the bite script applies to bin/cleat as one line" {
  local n
  run "$PROJECT_ROOT/test/e2e/prove-owned-bites.sh" --list
  assert_success
  n="${#lines[@]}"
  run "$PROJECT_ROOT/test/e2e/prove-owned-bites.sh" --check
  assert_success
  assert_line --partial "PASS: $n breaks apply to "
  # Two breaks sit on a line the sweep holds twice, each on its own occurrence.
  assert_line --partial "applies  sweep-removes-a-gateway-inside-the-window "
  assert_line --partial "applies  sweep-removes-the-volume-of-a-create-in-flight "
  run cat "$OWNED_CALLS"
  assert_output ""
}

# shellcheck on bin/cleat holds about ten gigabytes. On a developer's machine
# a bottle shares the Docker VM with the boxes he works in, so the lint leg
# must never start unasked: not in the default run and not with --all.
@test "ci legs: the lint leg is in neither the default run nor --all and runs only by name" {
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --which
  assert_success
  assert_output "suite
harness"
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --all --which
  assert_success
  refute_line "lint"
  assert_line "suite"
  assert_line "harness"
  assert_line "integration"
  assert_line "bites"
  assert_line "engine"
  assert_line "owned"
  assert_line "open"
  assert_line "openbites"
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --only lint --which
  assert_success
  assert_output "lint"
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --list
  assert_success
  assert_line --index 0 --partial "(only by name: --only lint)"
  run cat "$OWNED_CALLS"
  assert_output ""
}

# Asked for by name, the leg reads what the machine has available first. The
# reading the test hands in can only be smaller than the real one, so on any
# machine the leg sees 4000 MB at most. It must not start the linter then. On
# a host the script refuses (see ci_refusal) it does not run at all, which
# keeps the linter just as far away.
@test "ci legs: the lint leg named does not start the linter where the machine has too little memory available" {
  local refusal
  refusal="$(ci_refusal)"
  export CLEAT_E2E_CI_ROOT="$TEST_TEMP/ci"
  CLEAT_E2E_LINT_MEM_AVAILABLE_MB=4000 run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --only lint
  assert_failure
  if [ -z "$refusal" ]; then
    assert_output --partial "FAIL  lint"
    assert_output --partial "not run: 4000 MB of memory are available on this machine (MemAvailable). shellcheck on bin/cleat wants 11000 and 2000 must stay"
    assert_line --partial "FAIL: 0 ok, 1 failed, 0 skipped."
  else
    assert_output --partial "$refusal"
  fi
  run grep -c '^shellcheck' "$OWNED_CALLS"
  assert_output "0"
  # The numbers from the environment only ever raise the bar. A need of 1 MB
  # and nothing to leave would let the linter start anywhere.
  : > "$OWNED_CALLS"
  CLEAT_E2E_LINT_NEED_MB=1 CLEAT_E2E_LINT_LEAVE_MB=0 CLEAT_E2E_LINT_MEM_AVAILABLE_MB=4000 run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --only lint
  assert_failure
  run grep -c '^shellcheck' "$OWNED_CALLS"
  assert_output "0"
}

# A digit range of the CI legs script took a superscript two under a
# natural-language locale on bash 3.2. The test of the number behind it then
# said a raw error. The script pins the collation.
@test "ci legs: a need of memory with a superscript two is no number under a natural-language locale" {
  local loc how
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  export CLEAT_E2E_CI_ROOT="$TEST_TEMP/ci"
  for how in LANG LC_ALL; do
    : > "$OWNED_CALLS"
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" CLEAT_E2E_LINT_NEED_MB=2²000 \
      CLEAT_E2E_LINT_MEM_AVAILABLE_MB=4000 "$PROJECT_ROOT/test/e2e/ci-legs.sh" --only lint
    assert_failure
    refute_output --partial "integer expression"
    run grep -c '^shellcheck' "$OWNED_CALLS"
    assert_output "0"
  done
}

# A leg that needs an engine made for a test is skipped where the file is
# missing. A run that skipped a leg it was asked for ends as failed and names
# the leg, so --all on the wrong host never reads as a pass.
@test "ci legs: a leg that was asked for and skipped fails the run" {
  if [ -f /etc/cleat-e2e-owned-engine ]; then skip "this host is an owned test engine"; fi
  local refusal
  refusal="$(ci_refusal)"
  export CLEAT_E2E_CI_ROOT="$TEST_TEMP/ci"
  run "$PROJECT_ROOT/test/e2e/ci-legs.sh" --only integration,owned
  if [ -z "$refusal" ]; then
    assert_failure 1
    assert_line --partial "skip  integration"
    assert_line --partial "skip  owned"
    assert_line --partial "FAIL: 0 ok, 0 failed, 2 skipped."
    assert_line --partial "  skipped: integration owned"
  else
    assert_failure 2
    assert_output --partial "$refusal"
  fi
  run grep -c -e '^docker run' -e '^docker build' -e '^docker rmi' "$OWNED_CALLS"
  assert_output "0"
}
