#!/usr/bin/env bats
# test/e2e/bsd-leg.sh, the parts that need no engine: its case list, its
# arguments, its refusal off an engine made for a test and the check of its
# two lists against the tree. The suite runs this file on every leg, so the
# Mac legs prove those parts under bash 3.2 with BSD tools.
#
# What no stub can show (FreeBSD's tools and a bash 3.2 built from source in a
# container) is the script's own business, in a bottle. Its case B02 proves
# there that the leg tells a GNU-only line from a portable one.
load "../setup"

setup() {
  _common_setup
  LEG="$PROJECT_ROOT/test/e2e/bsd-leg.sh"
  NOISE="$PROJECT_ROOT/test/e2e/lib/bsd-userland/known-noise.txt"
  # A docker that only records. The refusal must come before any call to it.
  mkdir -p "$TEST_TEMP/stubbin"
  export LEG_DOCKER_CALLS="$TEST_TEMP/leg-docker.calls"
  : > "$LEG_DOCKER_CALLS"
  printf '#!/bin/sh\necho "$*" >> "$LEG_DOCKER_CALLS"\nexit 1\n' > "$TEST_TEMP/stubbin/docker"
  chmod +x "$TEST_TEMP/stubbin/docker"
}

teardown() { _common_teardown; }

# A copy of the tree's parts that --check reads, so a test can break one.
_leg_tree_copy() {
  local t="$TEST_TEMP/tree"
  mkdir -p "$t/bin" "$t/test/unit"
  cp "$PROJECT_ROOT/bin/cleat" "$t/bin/cleat"
  cp "$PROJECT_ROOT"/test/unit/*.bats "$t/test/unit/"
  printf '%s' "$t"
}

@test "bsd leg: --list names ten cases and marks the three that need --full" {
  run "$LEG" --list
  assert_success
  assert_line --index 0 "B01  the userland is FreeBSD tools on bash 3.2.57 and holds nothing a Mac lacks"
  assert_line --partial "B02  a planted GNU-ism fails its test there"
  assert_line --partial "B13  terminal: egress_pty.bats"
  assert_line "B20  unit: every other file of the suite, egress_ui.bats among them  (with --full)"
  assert_line --partial "B30  real engine: egress-real.sh there"
  assert_line --partial "B31  real engine: prove-bites.sh there"
  run bash -c '"$1" --list | grep -c "^B[0-9][0-9]  "' _ "$LEG"
  assert_output "10"
  run bash -c '"$1" --list | grep -c "(with --full)$"' _ "$LEG"
  assert_output "3"
}

@test "bsd leg: --list touches no engine" {
  PATH="$TEST_TEMP/stubbin:$PATH" run "$LEG" --list
  assert_success
  run cat "$LEG_DOCKER_CALLS"
  assert_output ""
}

@test "bsd leg: it refuses off an engine made for a test, before any docker call" {
  [ ! -e /etc/cleat-e2e-owned-engine ] || skip "this machine is an engine made for a test"
  PATH="$TEST_TEMP/stubbin:$PATH" run "$LEG" --only B01
  assert_failure 2
  assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing."
  assert_output --partial "chimeralinux/chimera"
  run cat "$LEG_DOCKER_CALLS"
  assert_output ""
  run test -e "$HOME/.cleat-e2e-bsd"
  assert_failure
}

@test "bsd leg: an unknown case, an unknown argument and a bad job count are usage errors" {
  run "$LEG" --only B99
  assert_failure 2
  assert_output --partial "no such case: B99"
  run "$LEG" --frobnicate
  assert_failure 2
  assert_output --partial "unknown argument: --frobnicate"
  run "$LEG" --jobs 0 --list
  assert_failure 2
  assert_output --partial "--jobs takes a number from 1 to 8"
  run "$LEG" --jobs many --list
  assert_failure 2
}

# Under a natural-language locale bash 3.2 took a superscript two inside
# [1-8]. The script pins the collation.
@test "bsd leg: a job count with a superscript two is refused under a natural-language locale" {
  local loc how
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  for how in LANG LC_ALL; do
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" PATH="$TEST_TEMP/stubbin:$PATH" "$LEG" --jobs ² --list
    assert_failure 2
    assert_output --partial "--jobs takes a number from 1 to 8"
  done
  run cat "$LEG_DOCKER_CALLS"
  assert_output ""
}

@test "bsd leg: --help names the refusal and the last line's promise" {
  run "$LEG" --help
  assert_success
  assert_output --partial "It refuses to run where /etc/cleat-e2e-owned-engine is missing."
  assert_output --partial "The last line starts with PASS: or FAIL:."
}

@test "bsd leg: --check passes on this tree and touches no engine" {
  PATH="$TEST_TEMP/stubbin:$PATH" run "$LEG" --check
  assert_success
  assert_output --regexp '^PASS: [0-9]+ noise lines and 3 seeds fit '
  run cat "$LEG_DOCKER_CALLS"
  assert_output ""
}

@test "bsd leg: --check names a noise line whose test the tree no longer has" {
  local t
  t="$(_leg_tree_copy)"
  # The test is renamed, as a refactor would.
  sed 's/^@test "config draw: every row stays one column short of the window" {$/@test "config draw: renamed" {/' \
    "$PROJECT_ROOT/test/unit/config.bats" > "$t/test/unit/config.bats"
  run "$LEG" --check --tree "$t"
  assert_failure 1
  assert_output --partial "known-noise.txt names a test the tree does not have: config.bats: config draw: every row stays one column short of the window"
  assert_output --partial "FAIL: 1 of the"
}

@test "bsd leg: --check names a planted line that no longer finds its one line of bin/cleat" {
  local t
  t="$(_leg_tree_copy)"
  # The line the stat seed replaces is reshaped, as a refactor would.
  sed 's/^  z="\$(stat -L -c %s "\$1" 2>\/dev\/null || stat -L -f %z /  z="$(stat -L -f %z /' \
    "$PROJECT_ROOT/bin/cleat" > "$t/bin/cleat"
  run cmp -s "$PROJECT_ROOT/bin/cleat" "$t/bin/cleat"
  assert_failure
  run "$LEG" --check --tree "$t"
  assert_failure 1
  assert_output --partial "seed stat: the line it replaces is in bin/cleat 0 times, not once."
}

@test "bsd leg: --check names a seed whose words no longer pick one test" {
  local t
  t="$(_leg_tree_copy)"
  sed 's/the reset clock ignores a file named like the epoch/the reset clock, reworded/' \
    "$PROJECT_ROOT/test/unit/accounts.bats" > "$t/test/unit/accounts.bats"
  run "$LEG" --check --tree "$t"
  assert_failure 1
  assert_output --partial "seed date: its words name 0 tests of accounts.bats, not one"
}

@test "bsd leg: every line of the noise list has its four fields and a kind the script knows" {
  run awk -F'|' '
    /^#/ || /^$/ { next }
    NF != 4 { print "fields: " $0; bad = 1 }
    $1 != "fail" && $1 != "skip" { print "kind: " $0; bad = 1 }
    $2 == "" || $3 == "" || $4 == "" { print "empty: " $0; bad = 1 }
    END { exit bad }' "$NOISE"
  assert_success
  assert_output ""
}

@test "bsd leg: a noise list with a kind the script does not know stops it" {
  local d="$TEST_TEMP/legcopy/test/e2e"
  mkdir -p "$d/lib/bsd-userland"
  cp "$LEG" "$d/bsd-leg.sh"
  printf 'pass|config|some test|a typo for fail\n' > "$d/lib/bsd-userland/known-noise.txt"
  run "$d/bsd-leg.sh" --check --tree "$PROJECT_ROOT"
  assert_failure 2
  assert_output --partial "a line starts with 'pass', not fail or skip"
}
