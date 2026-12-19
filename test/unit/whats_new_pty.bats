#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# THE RELEASE NEWS IN A REAL TERMINAL (round N of v1.7.1)
#
# The real bin/cleat starts a box in a pseudo-terminal, driven by
# test/pty/ptydrive.py with the docker stub. A first start in a fresh home is
# the first use of Cleat there: it shows no news and holds for no key. An
# upgrader sees the news. Its changelog line is a link where the terminal
# draws links. Whether a link is written is decided from the output of the
# cleat process itself (_links_decide), never inside the command substitution
# _hyperlink runs in. The bytes the program wrote are read from PTY_RAW.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"

setup() {
  _common_setup
  _pty_setup
  unset TERM_PROGRAM KITTY_WINDOW_ID WEZTERM_PANE GHOSTTY_BIN_DIR VTE_VERSION
  PTY_RAW="$TEST_TEMP/walk.raw"
}

teardown() { _common_teardown; }

_news_id() { awk -F'"' '/^RELEASE_HIGHLIGHT_NEWS_ID=/ { v = $2 } END { print v }' "$CLI"; }

# An upgrader who saw the news once: the second showing, which holds nothing.
_seen_once() {
  mkdir -p "$(_pty_config_dir)/state"
  printf '%s 1\n' "$(_news_id)" > "$(_pty_config_dir)/state/last_seen_version"
}

# The widest line of the raw output, its escapes taken out.
_raw_widest() {
  LC_ALL=C sed $'s/\033\\]8;;[^\033]*\033\\\\//g; s/\033\\[[0-9;?]*[A-Za-z]//g; s/\r//g' "$PTY_RAW" |
    awk '/Changelog:|New in|See the app|Since v1/ { if (length($0) > m) m = length($0) } END { print m + 0 }'
}

@test "news pty: a first start in a fresh home shows no news, holds for no key and goes on" {
  # The test home holds the planted uid mapping of the engine, which would
  # be a mark of an earlier use: a fresh home has no config folder at all.
  rm -rf "$(_pty_config_dir)"
  run test -e "$(_pty_config_dir)"
  assert_failure
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_frame end
  refute_output --partial "New in"
  refute_output --partial "Press any key"
  assert_output --partial "✔ Image ready"
  assert_output --partial "✔ Claude launched"
  run cat "$(_pty_config_dir)/state/last_seen_version"
  assert_output "$(_news_id) 3"
  # The second start of this user shows nothing either.
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run pty_frame end
  refute_output --partial "New in"
}

@test "news pty: in a terminal that draws links the changelog line is a link with the short text" {
  _seen_once
  export TERM_PROGRAM=iTerm.app
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run grep -c -F $'\033]8;;https://cleat.sh/changelog#v1.7.0\033\\cleat.sh/changelog#v1.7.0\033]8;;\033\\' "$PTY_RAW"
  assert_output "1"
  run pty_frame end
  assert_line "    Changelog: cleat.sh/changelog#v1.7.0"
  run _raw_widest
  run test "$output" -le 76
  assert_success
}

@test "news pty: in a terminal that draws no links the changelog line is the whole address and no link" {
  _seen_once
  export TERM_PROGRAM=Apple_Terminal
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run grep -c -F $'\033]8' "$PTY_RAW"
  assert_output "0"
  run pty_frame end
  assert_line "    Changelog: https://cleat.sh/changelog#v1.7.0"
  run _raw_widest
  run test "$output" -le 76
  assert_success
}

@test "news pty: TERM=dumb from the environment gets no link, NO_COLOR keeps it" {
  _seen_once
  export TERM_PROGRAM=iTerm.app
  PTY_TERM=dumb
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run grep -c -F $'\033]8' "$PTY_RAW"
  assert_output "0"
  _seen_once
  PTY_TERM=""
  export NO_COLOR=1
  run pty_walk 24x80 start -- 'wait:Claude launched' exit
  assert_success
  run grep -c -F $'\033]8;;https://cleat.sh/changelog#v1.7.0\033\\cleat.sh/changelog#v1.7.0' "$PTY_RAW"
  assert_output "1"
}

@test "news pty: off a terminal no escape of a link is written, whatever the terminal says" {
  _seen_once
  export TERM_PROGRAM=iTerm.app CLICOLOR_FORCE=1
  pty_cleat start > "$TEST_TEMP/piped.out" 2>&1 || true
  run grep -c "Claude launched" "$TEST_TEMP/piped.out"
  assert_output "1"
  run grep -c -F $'\033]8' "$TEST_TEMP/piped.out"
  assert_output "0"
}
