#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# THE LINE THAT ASKS FOR A STAR, IN A REAL TERMINAL
#
# The real bin/cleat runs a session in a pseudo-terminal, driven by
# test/pty/ptydrive.py with the docker stub. The rules of the line are held in
# star.bats by its functions. Here is what a person sees: the one row as the
# last text of a session, once.
#
# The walk asks no network for a newer release and meets no offer, which would
# let the line wait. A runner exports CI=true, under which the line is silent.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"

setup() {
  _common_setup
  _pty_setup
  unset CI
  export CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1
}

teardown() { _common_teardown; }

@test "star pty: the fourth session ends with the one row and the fifth says nothing of a star" {
  pty_news_seen
  local state
  state="$(_pty_config_dir)/state"
  printf '3\n' > "$state/star_count"
  run pty_walk 24x80 start -- 'wait:Session ended' exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # The closing line, an empty row, the one row whole and nothing under it.
  pty_frame end > "$TEST_TEMP/frame"
  run awk '
    { sub(/ +$/, ""); row[NR] = $0; if ($0 != "") last = NR }
    /Session ended/ { at = NR }
    END { for (i = at; i <= last; i++) print "[" row[i] "]" }' "$TEST_TEMP/frame"
  assert_line --index 0 --partial "Session ended"
  assert_line --index 1 "[]"
  assert_line --index 2 "[    If Cleat helps you, a star helps others find it: github.com/cleatdev/cleat]"
  run printf '%s' "${#lines[@]}"
  assert_output "3"
  run test -f "$state/star_shown"
  assert_success
  run cat "$state/star_count"
  assert_output "4"
  # The next session of this install.
  run pty_walk 24x80 start -- 'wait:Session ended' exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_frame end
  assert_output --partial "Session ended"
  refute_output --partial "a star helps"
  refute_output --partial "github.com/cleatdev/cleat"
}
