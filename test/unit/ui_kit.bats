#!/usr/bin/env bats
# ── The screen kit ───────────────────────────────────────────────────────────
#
# Every screen of cleat that reads keys is built on the functions named _ui_
# in bin/cleat. This file holds the kit by its bytes and by its widths, with
# no screen in between: the region (open, paint, close, the way to printed
# lines and back), the builders a frame is made of, the width rule, the
# helpers, the loop and the key seam every screen's tests use.
#
# A real terminal sees the same bytes in egress_pty.bats and pty_screens.bats,
# where test/pty/demo-screen.bash is walked: a screen made of nothing but the
# kit. The source guards that keep every other function from drawing or
# reading a key are in regressions.bats.
load "../setup"

setup() {
  _common_setup
  source_cli
  # The kit counts characters, which bash does in the locale it runs in. A
  # person's terminal is UTF-8, so the tests are too, in a locale this host
  # has. A test that holds a character outside ASCII to a width needs it.
  KIT_LOCALE="$(_kit_utf8_locale)"
  if [ -n "$KIT_LOCALE" ]; then
    LC_ALL="$KIT_LOCALE"
    export LC_ALL
  fi
  _window 24 80
}
teardown() { _common_teardown; }

# A UTF-8 locale this host has, the plain ones first, as test/pty/pty.bash
# picks it: Linux ships C.utf8 and a Mac en_US.UTF-8.
_kit_utf8_locale() {
  local all pick
  all="$(locale -a 2>/dev/null || true)"
  for pick in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
    if printf '%s\n' "$all" | grep -x "$pick" >/dev/null; then
      printf '%s' "$pick"
      return 0
    fi
  done
  printf '%s\n' "$all" | grep -iE '\.(utf-?8)$' | head -1 || true
}
# For a test that counts a character outside ASCII: a host with no UTF-8
# locale skips it, as an environment fact.
_utf8() {
  [ -n "$KIT_LOCALE" ] || skip "no UTF-8 locale available on this host"
}

# A window of <rows> by <columns>, measured, with the colours loaded. eval,
# because inside a nested definition $1 is the inner function's own argument.
_window() {
  eval "_term_rows() { echo $1; }; _term_cols() { echo $2; }"
  _ui_measure
  _ui_colours
}

# The frame built so far with a word for each colour and no erase: <b> bold,
# <d> dim, <g> green, <a> amber, <e> red, <c> cyan and <0> the reset.
_shown() {
  local f="$_UI_F" k=$'\033[K' b=$'\033[1m' d=$'\033[2m' r=$'\033[0m' g=$'\033[0;32m' a=$'\033[38;5;214m' e=$'\033[0;31m' c=$'\033[0;36m'
  f="${f//"$k"/}"
  f="${f//"$b"/<b>}"
  f="${f//"$d"/<d>}"
  f="${f//"$r"/<0>}"
  f="${f//"$g"/<g>}"
  f="${f//"$a"/<a>}"
  f="${f//"$e"/<e>}"
  f="${f//"$c"/<c>}"
  printf '%s\n' "$f"
}
# The same with every colour out: the rows as a terminal shows them.
_rows() {
  printf '%s\n' "$_UI_F" | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g'
}
# The columns <line> takes in a terminal, by this file's own table and never
# by the kit's: one a character, two for a CJK character. With wide the eight
# glyphs of ambiguous width take two as well, as in a Terminal.app or an
# iTerm2 that is set to draw them so. Every character outside ASCII a test of
# this file draws is in one of the two lists or is one column everywhere.
_cols() {                                # <line> [wide]
  local t="$1" cjk amb n
  cjk="${t//[!日本語の設定中文字]/}"
  amb="${t//[!·…●○←→↑↓é]/}"
  n=$(( ${#t} + ${#cjk} ))
  if [ "${2:-}" = wide ]; then n=$(( n + ${#amb} )); fi
  echo "$n"
}
# The widest row of the frame built so far into MAXW. Into MAXW_WIDE goes
# what it is where ambiguous glyphs are drawn wide.
_frame_widths() {
  local line cjk amb n
  MAXW=0
  MAXW_WIDE=0
  while IFS= read -r line; do
    cjk="${line//[!日本語の設定中文字]/}"
    amb="${line//[!·…●○←→↑↓é]/}"
    n=$(( ${#line} + ${#cjk} ))
    if [ "$n" -gt "$MAXW" ]; then MAXW="$n"; fi
    n=$(( n + ${#amb} ))
    if [ "$n" -gt "$MAXW_WIDE" ]; then MAXW_WIDE="$n"; fi
  done < <(_rows)
}
# The widest row of the frame built so far, printed.
_widest() {                              # [wide]
  _frame_widths
  if [ "${1:-}" = wide ]; then echo "$MAXW_WIDE"; else echo "$MAXW"; fi
}
# One line of the frame built so far, from 1, as _shown draws it.
_shown_line() { _shown | sed -n "${1}p"; }
# <n> times <character> into RUN: a text of a known length.
_run_of() {                              # <n> <character>
  printf -v RUN '%*s' "$1" ""
  RUN="${RUN// /$2}"
}

# ── The screen kit's region, by its bytes ───────────────────────────────────
# What the kit writes when a region opens, paints, gives way to printed lines
# and closes. A real terminal sees the same bytes in egress_pty.bats.

@test "screen kit: a region opens with one blank line and the cursor hidden and comes back from printed lines the same way" {
  # Echo goes off before the first byte is written. A test has no terminal
  # to turn it off on, so the half that does it says that it ran.
  _ui_echo_off() { printf 'ECHO OFF,'; }
  run _ui_open egress
  assert_output $'ECHO OFF,\n\033[?25l'
  _UI_AT=lines
  _UI_DRAWN=7
  _UI_DRAIN=1
  _ui_resume > "$TEST_TEMP/out"
  run cat "$TEST_TEMP/out"
  assert_output $'ECHO OFF,\n\033[?25l'
  # No frame stands and nothing is left to drop.
  assert_equal "$_UI_AT $_UI_DRAWN $_UI_DRAIN" "none 0 0"
}

@test "screen kit: a region that opens after another starts with no frame standing, nothing to drop and no resize pending" {
  # What the region before left behind is not this one's. A frame's height
  # kept from it would send the first close up over rows this region never
  # drew. No resize is pending because none is caught: the window is read
  # before every frame (_ui_loop), so there is nothing to reset.
  _ui_echo_off() { :; }
  _probe() {
    _UI_AT=top; _UI_DRAWN=7; _UI_DRAIN=1
    _ui_open egress > /dev/null
    echo "$_UI_ON $_UI_AT $_UI_DRAWN $_UI_DRAIN"
    _ui_close keep > /dev/null
  }
  run _probe
  assert_output "1 none 0 0"
}

@test "screen kit: a region holds the interrupt and the resize while it is open and leaves the traps as they were when it closes" {
  # The resize is held by being read, not caught: a region sets no trap on
  # WINCH (_ui_measure says why), so none is in what trap -p prints while it
  # is open.
  # What runs after a screen (a save that talks to Docker, the command that
  # opened the editor from cleat config) must not meet the screen's own
  # traps: they belong to a screen that is gone. Nor may a close leave a
  # signal ignored. Ctrl-C, TERM and a hangup would then be ignored by the
  # rest of the command and by every program it starts: the save, a pull, a
  # session.
  #
  # So what trap -p prints after the close is compared with what it printed
  # before the open. A signal the shell was started with ignored can be
  # neither trapped nor reset, by this shell or by any: a suite started
  # under nohup has the hangup so. Its line (trap -- '' SIGHUP) stands on
  # both sides and is no difference. bash 5 shows such a signal only after a
  # trap command has touched it. bash 3.2 goes on showing the trap of the
  # shell this one was forked from (the test runner's own for the interrupt)
  # until a trap was set here. So the reading before the open follows a trap
  # set and reset, which leaves every signal as it was. Until 2026-11-15 the
  # test took every line of an ignored signal out of the second reading, so
  # a close that left all three ignored passed it. Written to files: bash
  # 3.2 prints no trap from inside a pipe.
  _ui_echo_off() { :; }
  _probe() {
    trap : INT TERM HUP WINCH
    trap - INT TERM HUP WINCH
    trap -p INT TERM HUP WINCH > "$TEST_TEMP/traps.before"
    _ui_open egress > /dev/null
    trap -p INT TERM HUP WINCH
    echo "closed:"
    _ui_close "$1" > /dev/null
    trap -p INT TERM HUP WINCH > "$TEST_TEMP/traps.after"
    if ! cmp -s "$TEST_TEMP/traps.before" "$TEST_TEMP/traps.after"; then
      echo "after the close the traps are not what they were before the open:"
      cat "$TEST_TEMP/traps.after"
    fi
  }
  local how
  for how in keep erase; do
    run _probe "$how"
    assert_output --partial "exit 130"
    refute_output --partial "WINCH"
    assert_equal "${output##*closed:}" ""
  done
}

@test "screen kit: a region that comes back from printed lines holds the interrupt again, whatever ran under them did with it" {
  # A region gives way to printed lines with its traps set, so Ctrl-C at a
  # question still ends the command with status 130. What runs there may
  # take the interrupt for itself and give it back to nobody: a live account
  # switch counts Ctrl-C while it moves a login and ends with trap - INT. The
  # list of accounts then came back under its lines in a region that held
  # the interrupt no more. The way back sets the three traps again, as the
  # region set them when it opened. A hangup the shell was started with
  # ignored cannot be trapped by any shell, so only the other two are read.
  _ui_echo_off() { :; }
  _probe() {
    _ui_open egress > /dev/null
    _ui_handover > /dev/null
    trap - INT TERM HUP
    _ui_resume > /dev/null
    trap -p INT TERM
    _ui_close keep > /dev/null
  }
  # In a subshell, where a test runs it, the interrupt restores by itself.
  run _probe
  assert_line --index 0 --regexp "^trap -- '_ui_restore; exit 130' (SIG)?INT\$"
  assert_line --index 1 --regexp "^trap -- '_ui_restore; exit 130' (SIG)?TERM\$"
  assert_equal "${#lines[@]}" 2
  # At the top level of a shell, where cleat runs it, the interrupt only
  # exits and the EXIT trap restores.
  run bash -c '
    source "$1"
    _ui_echo_off() { :; }
    _ui_open egress > /dev/null
    _ui_handover > /dev/null
    trap - INT TERM HUP
    _ui_resume > /dev/null
    trap -p INT TERM
    _ui_close keep > /dev/null
  ' _ "$CLI"
  assert_line --index 0 --regexp "^trap -- 'exit 130' (SIG)?INT\$"
  assert_line --index 1 --regexp "^trap -- 'exit 130' (SIG)?TERM\$"
  assert_equal "${#lines[@]}" 2
}

@test "screen kit: a printed line without its colour codes is the characters a terminal shows of it" {
  # For whoever folds or counts printed lines, which carry the colours of
  # info, warn and the like: the review of the egress editor folds its lines
  # to the window and the pager counts the rows a line takes. Until the
  # editor's rows moved onto the builders the review took the codes out by
  # its own hand, the last function of the editor that held an escape byte.
  _ui_plain $'  \033[1mSave?\033[0m \033[38;5;214m! two\033[0m words\033[2m\033[0m'
  assert_equal "$_UI_T" "  Save? ! two words"
  # Nothing to take out leaves the text as it is. An empty text is empty.
  _ui_plain "plain words, a [bracket] and an m"
  assert_equal "$_UI_T" "plain words, a [bracket] and an m"
  _ui_plain ""
  assert_equal "$_UI_T" ""
}

@test "screen kit: a frame is its lines, an erase of what is below and the way back to its first line while one taller than the window less a row is never painted" {
  _UI_ROWS=5
  _UI_AT=none
  _UI_DRAWN=0
  _ui_begin
  _ui_line a
  _ui_line b
  _ui_line c
  _ui_line d
  # Four lines in a window of five rows: the most it holds. No newline after
  # the last line and three rows up, never four.
  run _ui_paint
  assert_success
  assert_output $'a\033[K\nb\033[K\nc\033[K\nd\033[K\033[J\r\033[3A'
  # A fifth line would push the first out of the window: nothing is written.
  _ui_line e
  run _ui_paint
  assert_failure
  assert_output ""
  # One line is its own first line: no way up is written, since a terminal
  # reads a zero as one.
  _ui_begin
  _ui_line only
  run _ui_paint
  assert_output $'only\033[K\033[J\r'
  # After a typed field the cursor stands on the last line of the frame
  # before, shown. The paint hides it and goes up that frame's height first.
  _UI_AT=prompt
  _UI_DRAWN=4
  _ui_begin
  _ui_line a
  _ui_line b
  run _ui_paint
  assert_output $'\033[?25l\r\033[3Aa\033[K\nb\033[K\033[J\r\033[1A'
}

@test "screen kit: closing puts the cursor under the frame or erases it, from wherever the cursor waits, as an exit does when the frame is kept" {
  # keep: down to the last line, a blank line, the cursor shown.
  _UI_ON=1; _UI_AT=top; _UI_DRAWN=5
  run _ui_close keep
  assert_output $'\033[4B\r\n\n\033[?25h'
  _UI_ON=1; _UI_AT=top; _UI_DRAWN=1
  run _ui_close keep
  assert_output $'\r\n\n\033[?25h'
  # From a typed field the cursor is on the last line already.
  _UI_ON=1; _UI_AT=prompt; _UI_DRAWN=5
  run _ui_close keep
  assert_output $'\r\n\n\033[?25h'
  # Under printed lines, or before any frame, there is nothing to step over.
  _UI_ON=1; _UI_AT=lines; _UI_DRAWN=0
  run _ui_close keep
  assert_output $'\033[?25h'
  _UI_ON=1; _UI_AT=none; _UI_DRAWN=0
  run _ui_close keep
  assert_output $'\033[?25h'
  # erase: back onto the blank line the region opened with, everything from
  # there down cleared. From a field the cursor is hidden first and goes up
  # the frame's height.
  _UI_ON=1; _UI_AT=top; _UI_DRAWN=5
  run _ui_close erase
  assert_output $'\r\033[1A\033[J\033[?25h'
  _UI_ON=1; _UI_AT=prompt; _UI_DRAWN=5
  run _ui_close erase
  assert_output $'\033[?25l\r\033[5A\033[J\033[?25h'
  _UI_ON=1; _UI_AT=lines; _UI_DRAWN=0
  run _ui_close erase
  assert_output $'\033[?25h'
  # A signal or an exit: the frame stays, as after keep. Under printed lines
  # the cursor may stand after a question, so it gets a line of its own.
  _UI_ON=1; _UI_AT=top; _UI_DRAWN=5
  run _ui_restore
  assert_output $'\033[4B\r\n\n\033[?25h'
  _UI_ON=1; _UI_AT=prompt; _UI_DRAWN=5
  run _ui_restore
  assert_output $'\r\n\n\033[?25h'
  _UI_ON=1; _UI_AT=lines; _UI_DRAWN=0
  run _ui_restore
  assert_output $'\n\033[?25h'
  # Once: with no region open neither writes a byte.
  _UI_ON=0; _UI_AT=top; _UI_DRAWN=5
  run _ui_restore
  assert_output ""
  run _ui_close keep
  assert_output ""
}

@test "screen kit: a frame gives way to printed lines erased, with the cursor shown and what was typed at it marked to be dropped" {
  _UI_ON=1; _UI_AT=top; _UI_DRAWN=5; _UI_DRAIN=0
  _ui_handover > "$TEST_TEMP/out"
  run cat "$TEST_TEMP/out"
  assert_output $'\r\033[1A\033[J\033[?25h'
  assert_equal "$_UI_AT $_UI_DRAWN $_UI_DRAIN $_UI_ON" "lines 0 1 1"
  # A pause under printed lines: a blank line, the text, the key, then the
  # text and the blank line gone again. It drops typed-ahead keys first.
  _ui_drain() { _UI_DRAIN=0; printf 'DRAINED'; }
  ui_keys OTHER
  run _ui_pause "    Press any key to go back."
  assert_output $'\nDRAINED    Press any key to go back.\r\033[K\033[1A'
  # With nothing marked, nothing is dropped: a piped answer is kept.
  _UI_DRAIN=0
  ui_keys OTHER
  run _ui_pause "    Press any key to go back."
  assert_output $'\n    Press any key to go back.\r\033[K\033[1A'
}

@test "screen kit: a restore with no terminal on stdout still clears the kit's flag of its own echo off" {
  # The echo went off with stdout a terminal. A restore called later with
  # stdout elsewhere has no terminal to put back, but the flag must go: a
  # flag left set makes every later read of the terminal's modes refuse.
  _is_tty() { return 0; }
  stty() { case "$1" in -g) echo "SAVED-STATE" ;; esac; }
  _ui_echo_off
  run printf '%s' "$_UI_ECHO_OFF"
  assert_output "1"
  _is_tty() { return 1; }
  _ui_echo_restore
  run printf '%s' "$_UI_ECHO_OFF"
  assert_output "0"
}

@test "screen kit: printed lines get echo back while the region keeps the terminal's saved state for its way out" {
  # Whatever reads a key under printed lines, the way out must put back the
  # whole state the region found and not echo alone. A pause reads one key,
  # for which bash takes the terminal out of line mode. bash 3.2 leaves it
  # so when an interrupt ends that read. Every call of stty is written down
  # in its order, with a word between the steps.
  _is_tty() { return 0; }
  # The terminal device is a file of the test, so the session's own read of
  # the modes (_restore_terminal save, made by the opener) is written down on
  # every host, with a controlling terminal or none.
  _TERM_DEV="$TEST_TEMP/tty"
  : > "$_TERM_DEV"
  stty() {
    echo "stty $*" >> "$TEST_TEMP/stty.log"
    case "$1" in -g) echo "SAVED-STATE" ;; esac
  }
  _say() { echo "$1" >> "$TEST_TEMP/stty.log"; }
  _probe() {
    _ui_open egress
    _ui_handover
    _say "under printed lines the region holds [$_UI_STTY]"
    # A signal's way out, in a shell of its own, twice: the saved state and
    # nothing the second time.
    ( _ui_restore; _ui_restore; _say "after the way out [$_UI_ON] [$_UI_STTY]" )
    # Back to a frame: echo off and no second save, which would take the
    # state of that moment for the terminal's own.
    _ui_resume
    _say "printed lines again, then the close"
    _ui_handover
    _ui_close keep
    _say "closed with [$_UI_STTY]"
  }
  run _probe
  run cat "$TEST_TEMP/stty.log"
  assert_line --index 0 "stty -g"
  assert_line --index 1 "stty -g"
  assert_line --index 2 "stty -echo"
  assert_line --index 3 "stty SAVED-STATE"
  assert_line --index 4 "under printed lines the region holds [SAVED-STATE]"
  assert_line --index 5 "stty SAVED-STATE"
  assert_line --index 6 "after the way out [0] []"
  assert_line --index 7 "stty -echo"
  assert_line --index 8 "printed lines again, then the close"
  assert_line --index 9 "stty SAVED-STATE"
  assert_line --index 10 "stty SAVED-STATE"
  assert_line --index 11 "closed with []"
  assert_equal "${#lines[@]}" 12
}

@test "screen kit: a screen is drawn only for a person at a terminal that takes escape sequences, told its size and is large enough" {
  # The real check, from the file: test/setup.bash answers yes for every
  # other test, which has no terminal. The real size readers too, since this
  # file's setup pins the window.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p; /^_term_cols() {$/,/^}$/p; /^_term_rows() {$/,/^}$/p' "$CLI")"
  _is_interactive() { return 0; }
  stty() { echo "30 100"; }
  TERM=xterm-256color
  run _ui_can_draw 60 22
  assert_success
  # The window is measured on the way.
  _ui_can_draw 60 22
  assert_equal "$_UI_ROWS $_UI_COLS" "30 100"
  # Smaller than asked, by a column or by a row.
  run _ui_can_draw 100 30
  assert_success
  run _ui_can_draw 101 30
  assert_failure
  run _ui_can_draw 100 31
  assert_failure
  # A terminal that prints every escape sequence as text.
  TERM=dumb
  run _ui_can_draw 60 22
  assert_failure
  TERM=""
  run _ui_can_draw 60 22
  assert_failure
  unset TERM
  run _ui_can_draw 60 22
  assert_failure
  TERM=xterm-256color
  # A size that was never told: stty says 0 0, or nothing. _term_size still
  # answers 24 80 for the rows that only cut a line short.
  stty() { echo "0 0"; }
  run _term_measured
  assert_failure
  run _ui_can_draw 60 22
  assert_failure
  run _term_size
  assert_output --regexp '^[1-9][0-9]* [1-9][0-9]*$'
  stty() { return 1; }
  run _ui_can_draw 60 22
  assert_failure
  stty() { echo "30 100"; }
  run _term_measured
  assert_success
  # No person: a pipe on either side.
  _is_interactive() { return 1; }
  run _ui_can_draw 60 22
  assert_failure
}

@test "screen kit: a window too small is said once and only where the size is why no screen is drawn" {
  # The real check, from the file, with a stand-in for stty: test/setup.bash
  # answers yes for every other test.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p; /^_term_cols() {$/,/^}$/p; /^_term_rows() {$/,/^}$/p' "$CLI")"
  _is_interactive() { return 0; }
  stty() { echo "24 80"; }
  TERM=xterm-256color
  # Rows too few, then columns too few: the line once, then nothing.
  local ask
  for ask in "60 25" "81 10"; do
    _ui_can_draw $ask || true
    _ui_too_small > "$TEST_TEMP/out"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 1
    run _ui_too_small
    assert_output ""
  done
  # Under one blank line, with the mark of a note.
  _ui_can_draw 60 25 || true
  run _ui_too_small
  assert_equal "${output:0:1}" $'\n'
  assert_line --index 0 "  $(printf '%b' "$BLUE")▸$(printf '%b' "$RESET") $UI_SMALL_LINE"
  # A yes: a screen that stands falls to its plain form only for a window
  # made too small, which is said once too.
  _ui_can_draw 60 10
  _ui_too_small > "$TEST_TEMP/out"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 1
  # Where the terminal is the reason nothing is said, in a window too small
  # and in one large enough alike: a pipe on either side, a terminal that
  # takes no escape sequence, one with no TERM, one that told no size.
  local why
  for why in pipe dumb empty unsized; do
    _is_interactive() { return 0; }
    stty() { echo "24 80"; }
    TERM=xterm-256color
    case "$why" in
      pipe) _is_interactive() { return 1; } ;;
      dumb) TERM=dumb ;;
      empty) TERM="" ;;
      unsized) stty() { echo "0 0"; } ;;
    esac
    for ask in "60 25" "60 10"; do
      _ui_can_draw $ask || true
      run _ui_too_small
      assert_output ""
    done
  done
}

@test "screen kit: the line of a window too small is folded to a window of 30 columns at its spaces and never cut" {
  _is_tty() { return 0; }
  _term_size() { printf '24 30'; }
  _UI_SAY_SMALL=1
  _ui_too_small > "$TEST_TEMP/out"
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/out"
  # Every row ends before the last column, the rows after the first stand
  # under the words of the first and all the words are there in order.
  local l m=0 words=""
  while IFS= read -r l; do
    _ui_width "$l"
    if [ "$_UI_T" -gt "$m" ]; then m="$_UI_T"; fi
    words="$words ${l#  }"
  done <<< "$output"
  assert [ "$m" -le 29 ]
  assert [ "${#lines[@]}" -ge 3 ]
  local i=1
  while [ "$i" -lt "${#lines[@]}" ]; do
    assert_regex "${lines[$i]}" '^    [^ ]'
    i=$(( i + 1 ))
  done
  words="$(printf '%s' "$words" | tr -s ' ')"
  assert_equal "$words" " ▸ $UI_SMALL_LINE"
}

@test "screen kit: a row of a plain list may take the window less one where a terminal told its size and is whole elsewhere" {
  # The real size readers and the real check of a terminal, from the file:
  # this file's setup pins the window and says yes for the terminal.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p; /^_term_cols() {$/,/^}$/p; /^_term_rows() {$/,/^}$/p' "$CLI")"
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
  TERM=xterm-256color
  _term_size() { printf '24 30'; }
  _ui_room
  assert_equal "$_UI_T" 29
  _term_size() { printf '24 120'; }
  _ui_room
  assert_equal "$_UI_T" 119
  # No size told: whole.
  _term_size() { :; }
  _ui_room
  assert_equal "$_UI_T" 0
  # A terminal that takes no escape sequence: whole.
  _term_size() { printf '24 30'; }
  TERM=dumb
  _ui_room
  assert_equal "$_UI_T" 0
  TERM=""
  _ui_room
  assert_equal "$_UI_T" 0
  TERM=xterm-256color
  # Off a terminal: whole.
  _is_interactive() { return 1; }
  _ui_room
  assert_equal "$_UI_T" 0
}

@test "screen kit: the window is held as the terminal told it, so a screen that asks for 40 columns is refused in a window of 39, as it opens and after a resize" {
  # Through the real size readers, from the file, with a stand-in for stty:
  # this file's setup pins the window by replacing them, with numbers the
  # real ones never answer. They answer no fewer than 40 columns and 5 rows,
  # the least a layout of rows can use. The kit took a window of 30 columns
  # for one of 40 through them: a screen that asked for 40 was drawn there
  # with every row wrapped. cleat config, cleat kit and cleat session are
  # to ask for 40 when they move onto the kit.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p; /^_term_cols() {$/,/^}$/p; /^_term_rows() {$/,/^}$/p' "$CLI")"
  _is_interactive() { return 0; }
  TERM=xterm-256color
  stty() { echo "24 39"; }
  run _ui_can_draw 40 10
  assert_failure
  run _ui_can_draw 39 10
  assert_success
  _ui_measure
  assert_equal "$_UI_ROWS $_UI_COLS" "24 39"
  # The readers themselves still answer the floor to every other caller.
  run _term_cols
  assert_output 40
  run _term_cols real
  assert_output 39
  stty() { echo "24 40"; }
  run _ui_can_draw 40 10
  assert_success
  # The rows the same way: 4 are 4 and not 5.
  stty() { echo "4 100"; }
  run _ui_can_draw 40 5
  assert_failure
  run _ui_can_draw 40 4
  assert_success
  _ui_measure
  assert_equal "$_UI_ROWS $_UI_COLS" "4 100"
  run _term_rows
  assert_output 5
  run _term_rows real
  assert_output 4
  # A window made narrower while a screen stands: the next key measures it
  # as it is, so the screen's frame function can tell and so can the kit.
  stty() { echo "24 80"; }
  _ui_can_draw 40 10
  stty() { echo "24 30"; }
  run _ui_resized
  assert_success
  _ui_resized
  assert_equal "$_UI_ROWS $_UI_COLS" "24 30"
  _ui_begin
  assert_equal "$_UI_W" 29
  # Wider than any layout gains from: 200 at most, in both.
  stty() { echo "900 900"; }
  _ui_measure
  assert_equal "$_UI_ROWS $_UI_COLS" "200 200"
  # A size that was never told still reads as 24 by 80 here. _ui_can_draw
  # refuses such a terminal before it measures.
  stty() { echo "0 0"; }
  tput() { return 1; }
  _ui_measure
  assert_equal "$_UI_ROWS $_UI_COLS" "24 80"
}

@test "screen kit: one reading of the window answers what the two readers answered, for every answer a terminal can give" {
  # The kit reads the window before every frame and after every key of a
  # typed field, by one stty size run by exec: one fork and one exec. Until
  # 2026-11-30 it took two command substitutions, each through _term_size.
  # The one reading must give what _term_rows real and _term_cols real give,
  # and where it gets no two numbers above zero it reads the window as they
  # do. Here the real readers from the file, the terminal's answer by a stub
  # stty in PATH and a tput that answers 33 lines and 77 columns, so a
  # fallback shows in the table.
  eval "$(sed -n '/^_term_cols() {$/,/^}$/p; /^_term_rows() {$/,/^}$/p' "$CLI")"
  tput() { case "$1" in lines) echo 33 ;; cols) echo 77 ;; esac; }
  local row answer want
  for row in "24 80=24 80" "23 60=23 60" "300 500=200 200" "010 080=33 77" "0 0=33 77" "=33 77" "rows cols=33 77" "24=24 77" "24 80 1=24 80"; do
    answer="${row%%=*}"
    want="${row#*=}"
    ui_window "$answer"
    _UI_ROWS=1; _UI_COLS=1
    _ui_measure
    assert_equal "$answer: $_UI_ROWS $_UI_COLS" "$answer: $want"
    assert_equal "$answer: $(_term_rows real) $(_term_cols real)" "$answer: $want"
  done
}

@test "screen kit: no frame is painted in a window narrower than the screen asked for, from its yes until its region closes" {
  # A screen hands its least width to _ui_can_draw once. The kit keeps it:
  # a window narrowed under it while the screen stands gets no frame, the
  # loop ends with status 1 and the caller runs its typed form. Before, a
  # frame function had to remember the columns itself. The demo screen did
  # not: it went on drawing at 53 columns with the key that leaves cut out
  # of its key hints.
  _ui_echo_off() { :; }
  LOOP_N=0
  assert_equal "$_UI_MIN_COLS" 0
  # A no keeps no number: too few columns, too few rows, no terminal.
  _window 24 53
  run _ui_can_draw 54 4
  assert_failure
  _ui_can_draw 54 4 || true
  assert_equal "$_UI_MIN_COLS" 0
  _window 3 80
  _ui_can_draw 54 4 || true
  assert_equal "$_UI_MIN_COLS" 0
  # A yes keeps the columns asked for.
  _window 24 80
  _ui_can_draw 54 4
  assert_equal "$_UI_MIN_COLS" 54
  # A no after a yes that no region followed leaves nothing of that yes:
  # the number is the last answer's or nobody's.
  _ui_terminal() { return 1; }
  _ui_can_draw 60 4 || true
  assert_equal "$_UI_MIN_COLS" 0
  _ui_terminal() { return 0; }
  _ui_can_draw 54 4
  assert_equal "$_UI_MIN_COLS" 54
  _ui_open egress > /dev/null
  # At exactly that many columns the frame is painted.
  _window 24 54
  _loop_frame
  run _ui_paint
  assert_success
  assert_output --partial "A list"
  # One column fewer: nothing is written.
  _window 24 53
  _loop_frame
  run _ui_paint
  assert_failure 1
  assert_output ""
  # The loop ends there with nothing drawn and no key read.
  ui_keys DOWN ENTER
  run _ui_loop _loop_frame _loop_key
  assert_failure 1
  assert_output ""
  run cat "$TEST_TEMP/kp"
  assert_output 0
  # A typed field ends the same way, with nothing typed.
  ui_keys
  run _ui_field "Name >" _loop_frame
  assert_failure 1
  assert_output ""
  # The number goes with the region: the next one is held to its own.
  _ui_close erase > /dev/null
  assert_equal "$_UI_MIN_COLS" 0
  _loop_frame
  run _ui_paint
  assert_success
  assert_output --partial "A list"
}


# ── A region has a name ─────────────────────────────────────────────────────

@test "screen kit: a region opens under a name the list of screens holds and under no other, with nothing written when it is refused" {
  _ui_echo_off() { printf 'ECHO OFF,'; }
  # The editor's name is listed.
  run _ui_open egress
  assert_success
  assert_output $'ECHO OFF,\n\033[?25l'
  # A name that is not: one line that says so, no blank line, no hidden
  # cursor, echo left alone and no trap set.
  _probe() {
    trap -p INT TERM HUP WINCH EXIT > "$TEST_TEMP/traps.before"
    _ui_open "$@"
    echo "rc=$? on=$_UI_ON"
    trap -p INT TERM HUP WINCH EXIT > "$TEST_TEMP/traps.after"
    if cmp -s "$TEST_TEMP/traps.before" "$TEST_TEMP/traps.after"; then echo "the traps are as they were"; else echo "a trap was set"; fi
  }
  run _probe nobody
  assert_line --index 0 --partial "cleat has no screen named 'nobody'."
  assert_line --index 1 "rc=1 on=0"
  assert_line --index 2 "the traps are as they were"
  assert_equal "${#lines[@]}" 3
  refute_output --partial "ECHO OFF"
  refute_output --partial $'\033[?25l'
  # No name at all, the start of a name, a name with its title and a title.
  run _probe
  assert_line --index 1 "rc=1 on=0"
  run _probe egr
  assert_line --index 1 "rc=1 on=0"
  run _probe "egress:Cleat egress"
  assert_line --index 1 "rc=1 on=0"
  run _probe "Cleat egress"
  assert_line --index 1 "rc=1 on=0"
  # A screen adds its line and opens.
  _UI_SCREENS="$_UI_SCREENS"$'\n'"trust:Cleat trust"
  _ui_open trust > /dev/null
  assert_equal "$_UI_ON" 1
  _ui_close keep > /dev/null
  run _ui_open egress
  assert_success
  # A line with no title names no screen, alone or between two others.
  _UI_SCREENS="bare:"
  run _probe bare
  assert_line --index 1 "rc=1 on=0"
  _UI_SCREENS="egress:Cleat egress"$'\n'"bare:"$'\n'"trust:Cleat trust"
  run _probe bare
  assert_line --index 1 "rc=1 on=0"
  run _ui_open trust
  assert_success
  # A line with no name gives no name at all a screen neither.
  _UI_SCREENS="egress:Cleat egress"$'\n'":No name"
  run _probe
  assert_line --index 1 "rc=1 on=0"
  run _probe ""
  assert_line --index 1 "rc=1 on=0"
}

@test "screen kit: a region loads the colours itself, so a screen that never asked for them has every one of them and the erase of a line" {
  unset _UI_B _UI_D _UI_R _UI_G _UI_A _UI_E _UI_C _UI_K
  _ui_open egress > /dev/null
  assert_equal "$_UI_B$_UI_D$_UI_R" $'\033[1m\033[2m\033[0m'
  assert_equal "$_UI_G$_UI_A$_UI_E$_UI_C" $'\033[0;32m\033[38;5;214m\033[0;31m\033[0;36m'
  assert_equal "$_UI_K" $'\033[K'
  _ui_close keep > /dev/null
}

# ── The width rule ──────────────────────────────────────────────────────────
# A character of printable ASCII and six glyphs take one column in every
# terminal. Every other character is budgeted two: a CJK character takes two
# and a glyph of ambiguous width takes two where a terminal is set to draw it
# wide. So what the kit cuts to a width fits that width in any of them.

@test "screen kit: a text is budgeted one column for a character every terminal draws narrow and two for any other" {
  _utf8
  local c i all=' !"#$%&'"'"'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\]^_`abcdefghijklmnopqrstuvwxyz{|}~'
  assert_equal "${#all}" 95
  # Every printable ASCII character, each alone, then all of them.
  for ((i = 0; i < ${#all}; i++)); do
    c="${all:i:1}"
    _ui_width "$c"
    assert_equal "$c $_UI_T" "$c 1"
  done
  _ui_width "$all"
  assert_equal "$_UI_T" 95
  # The six glyphs that are one column everywhere.
  for c in "▸" "✔" "✖" "‹" "›" "⏎"; do
    _ui_width "$c"
    assert_equal "$c $_UI_T" "$c 1"
  done
  # The eight of ambiguous width and a CJK character.
  for c in "·" "…" "●" "○" "←" "→" "↑" "↓" "日" "é"; do
    _ui_width "$c"
    assert_equal "$c $_UI_T" "$c 2"
  done
  # A text is the sum of its characters. An empty one is nothing.
  _ui_width "↑/↓ move  ⏎ save"
  assert_equal "$_UI_T" 18
  _ui_width "日本語 config"
  assert_equal "$_UI_T" 13
  _ui_width ""
  assert_equal "$_UI_T" 0
  # What one text was budgeted beyond its characters is not the next one's.
  _ui_width "日本語"
  _ui_width "config"
  assert_equal "$_UI_T" 6
}

@test "screen kit: a text of ASCII is cut by its characters with the ellipsis in its last column" {
  _utf8
  _ui_fit "Mount ~/.ssh (read-only)" 24
  assert_equal "$_UI_T" "Mount ~/.ssh (read-only)"
  _ui_fit "Mount ~/.ssh (read-only)" 23
  assert_equal "$_UI_T" "Mount ~/.ssh (read-onl…"
  _ui_fit "Mount ~/.ssh (read-only)" 2
  assert_equal "$_UI_T" "M…"
  _ui_fit "Mount ~/.ssh (read-only)" 1
  assert_equal "$_UI_T" "…"
  _ui_fit "Mount ~/.ssh (read-only)" 0
  assert_equal "$_UI_T" ""
  _ui_fit "Mount ~/.ssh (read-only)" -3
  assert_equal "$_UI_T" ""
  _ui_fit "" 5
  assert_equal "$_UI_T" ""
  # A pattern character in the text is a character.
  _ui_fit "a*b?c[d]e\\f" 6
  assert_equal "$_UI_T" "a*b?c…"
}

@test "screen kit: a text with a CJK character or a glyph of ambiguous width is cut by its budget and never through a character" {
  _utf8
  # Six characters and twelve columns.
  _ui_fit "日本語の設定" 12
  assert_equal "$_UI_T" "日本語の設定"
  # One column short: five would leave no room for the ellipsis, so four.
  _ui_fit "日本語の設定" 11
  assert_equal "$_UI_T" "日本語の設…"
  _ui_fit "日本語の設定" 10
  assert_equal "$_UI_T" "日本語の…"
  _ui_fit "日本語の設定" 9
  assert_equal "$_UI_T" "日本語の…"
  _ui_fit "日本語の設定" 3
  assert_equal "$_UI_T" "日…"
  _ui_fit "日本語の設定" 2
  assert_equal "$_UI_T" "…"
  # ASCII and CJK together: each by its own width.
  _ui_fit "Title 日本語 of the walk" 12
  assert_equal "$_UI_T" "Title 日本…"
  # An arrow counts two, so a text of twenty characters needs twenty-one.
  _ui_fit "0 of 5 on. → opens." 20
  assert_equal "$_UI_T" "0 of 5 on. → opens."
  _ui_fit "0 of 5 on. → opens." 19
  assert_equal "$_UI_T" "0 of 5 on. → open…"
  # The six glyphs every terminal draws narrow are one column in a cut as
  # in a count: a text of them that fits its room to the column is whole,
  # whoever cuts it. A cut text keeps as many as its room has columns.
  _ui_fit "✔ saved ⏎" 9
  assert_equal "$_UI_T" "✔ saved ⏎"
  _ui_cut "‹ 8g › ✖" 8
  assert_equal "$_UI_T" "‹ 8g › ✖"
  _ui_fit "▸✔✖‹›⏎ 日本語" 8
  assert_equal "$_UI_T" "▸✔✖‹›⏎ …"
  _ui_fit "日本語 ▸✔✖‹›⏎" 8 left
  assert_equal "$_UI_T" "… ▸✔✖‹›⏎"
  # What one text was budgeted beyond its characters is not the next one's:
  # a text of ASCII that fits to the column after a title in Chinese.
  _ui_fit "日本語の設定" 12
  _ui_fit "ten chars." 10
  assert_equal "$_UI_T" "ten chars."
  _ui_cut "日本語の設定" 12
  _ui_cut "ten chars." 10
  assert_equal "$_UI_T" "ten chars."
  # Whatever the width, what comes back is never wider than it, in a
  # terminal that draws the ambiguous glyphs wide either.
  local w
  for w in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
    _ui_fit "Title 日本語 → of the walk" "$w"
    run _cols "$_UI_T"
    assert_equal "$w $(( output <= w ))" "$w 1"
    _ui_cut "Title 日本語 → of the walk" "$w"
    run _cols "$_UI_T" wide
    assert_equal "$w $(( output <= w ))" "$w 1"
  done
}

@test "screen kit: a path is cut from its left and keeps its last part" {
  _utf8
  _ui_fit "/Users/sam/work/api-server/.cleat" 40 left
  assert_equal "$_UI_T" "/Users/sam/work/api-server/.cleat"
  _ui_fit "/Users/sam/work/api-server/.cleat" 20 left
  assert_equal "$_UI_T" "…k/api-server/.cleat"
  _ui_fit "/Users/sam/work/api-server/.cleat" 1 left
  assert_equal "$_UI_T" "…"
  _ui_fit "/Users/sam/work/api-server/.cleat" 0 left
  assert_equal "$_UI_T" ""
  # By the budget: a CJK directory is two columns a character.
  _ui_fit "/Users/sam/日本語/.cleat" 14 left
  assert_equal "$_UI_T" "…日本語/.cleat"
  _ui_fit "/Users/sam/日本語/.cleat" 13 left
  assert_equal "$_UI_T" "…本語/.cleat"
  _ui_fit "/Users/sam/日本語/.cleat" 12 left
  assert_equal "$_UI_T" "…本語/.cleat"
  _ui_fit "/Users/sam/日本語/.cleat" 11 left
  assert_equal "$_UI_T" "…語/.cleat"
  # A room of more columns than the text has characters: six characters of
  # two columns each in eleven columns keep their last five.
  _ui_fit "日本語の設定" 11 left
  assert_equal "$_UI_T" "…本語の設定"
}

@test "screen kit: a builder's cut leaves one column more for the ellipsis and touches no text that fits" {
  _utf8
  _ui_cut "Mount ~/.ssh (read-only)" 24
  assert_equal "$_UI_T" "Mount ~/.ssh (read-only)"
  # Cut, it ends one column before the room does: where a terminal draws
  # the ellipsis two columns wide the text still ends inside the room.
  _ui_cut "Mount ~/.ssh (read-only)" 23
  assert_equal "$_UI_T" "Mount ~/.ssh (read-on…"
  run _cols "$_UI_T" wide
  assert_output 23
  _ui_cut "/Users/sam/work/api-server/.cleat" 20 left
  assert_equal "$_UI_T" "…/api-server/.cleat"
  # Two columns hold nothing but the ellipsis and one column holds nothing.
  _ui_cut "Mount ~/.ssh (read-only)" 2
  assert_equal "$_UI_T" "…"
  _ui_cut "Mount ~/.ssh (read-only)" 1
  assert_equal "$_UI_T" ""
}

@test "screen kit: a text is padded by its characters, so a name of three characters and seven bytes lines up with a name of ASCII" {
  _utf8
  _ui_pad "git" 9
  assert_equal "$_UI_T" "git      "
  # Three characters, seven bytes: printf pads it by its bytes, two short.
  local name="é日é" bytes
  bytes="$(printf '%s' "$name" | LC_ALL=C wc -c | tr -d ' ')"
  assert_equal "${#name} $bytes" "3 7"
  _ui_pad "$name" 9
  assert_equal "${#_UI_T}" 9
  assert_equal "$_UI_T" "é日é      "
  # A text as wide as the column or wider is left as it is.
  _ui_pad "unsafe-rm" 9
  assert_equal "$_UI_T" "unsafe-rm"
  _ui_pad "unsafe-rm" 4
  assert_equal "$_UI_T" "unsafe-rm"
  _ui_pad "" 3
  assert_equal "$_UI_T" "   "
  _ui_pad "x" 0
  assert_equal "$_UI_T" "x"
}

@test "screen kit: a list's window follows the cursor, stays put while the cursor is inside it and never shows a row past the last" {
  # Nine rows in a room of four, the cursor going down from the first.
  local first=0 cur want
  want="0 0 0 0 1 2 3 4 5"
  for cur in 0 1 2 3 4 5 6 7 8; do
    _ui_window "$cur" 9 4 "$first"
    first="$_UI_FIRST"
    assert_equal "$cur $_UI_FIRST $_UI_PAGE" "$cur ${want%% *} 4"
    want="${want#* }"
  done
  # Back up: the window stays where it is until the cursor leaves it.
  want="5 5 5 5 4 3 2 1 0"
  for cur in 8 7 6 5 4 3 2 1 0; do
    _ui_window "$cur" 9 4 "$first"
    first="$_UI_FIRST"
    assert_equal "$cur $_UI_FIRST $_UI_PAGE" "$cur ${want%% *} 4"
    want="${want#* }"
  done
  # A list that fits is shown whole from its first row.
  _ui_window 2 3 10 0
  assert_equal "$_UI_FIRST $_UI_PAGE" "0 3"
  # A list that got shorter, or a window that got taller: no row past the
  # last, so the window moves back.
  _ui_window 4 5 4 5
  assert_equal "$_UI_FIRST $_UI_PAGE" "1 4"
  _ui_window 8 9 7 5
  assert_equal "$_UI_FIRST $_UI_PAGE" "2 7"
  # One line of room, an empty list and no room at all.
  _ui_window 6 9 1 0
  assert_equal "$_UI_FIRST $_UI_PAGE" "6 1"
  _ui_window 0 0 5 0
  assert_equal "$_UI_FIRST $_UI_PAGE" "0 0"
  _ui_window 3 9 0 0
  assert_equal "$_UI_PAGE" 0
  # A window shorter than the lines that are no rows: less than no room is
  # no room, never a page counted backwards.
  _ui_window 3 9 -2 0
  assert_equal "$_UI_PAGE" 0
  # A cursor before the first row, as a list that lost its last row may
  # leave it: the window starts at the first row, never before it.
  _ui_window -1 3 2 0
  assert_equal "$_UI_FIRST $_UI_PAGE" "0 2"
  # With no first row handed over the window starts at the top.
  _ui_window 1 9 4
  assert_equal "$_UI_FIRST $_UI_PAGE" "0 4"
}

@test "screen kit: a path shows the home directory as a tilde on every bash and no other directory so" {
  HOME=/Users/sam
  _ui_path "/Users/sam/.config/cleat/config"
  assert_equal "$_UI_T" "~/.config/cleat/config"
  _ui_path "/Users/sam"
  assert_equal "$_UI_T" "~"
  # Not a directory that only starts as the home directory does.
  _ui_path "/Users/samantha/.cleat"
  assert_equal "$_UI_T" "/Users/samantha/.cleat"
  _ui_path "/tmp/proj/.cleat"
  assert_equal "$_UI_T" "/tmp/proj/.cleat"
  _ui_path "./.cleat"
  assert_equal "$_UI_T" "./.cleat"
  # A home directory written with a slash at its end.
  HOME=/Users/sam/
  _ui_path "/Users/sam/.cleat"
  assert_equal "$_UI_T" "~/.cleat"
  # No home directory, or the root: every path is then shown whole.
  HOME=/
  _ui_path "/etc/cleat"
  assert_equal "$_UI_T" "/etc/cleat"
  HOME=""
  _ui_path "/etc/cleat"
  assert_equal "$_UI_T" "/etc/cleat"
  # A home directory with a pattern character in its name is that name.
  HOME="/Users/s*m"
  _ui_path "/Users/sam/.cleat"
  assert_equal "$_UI_T" "/Users/sam/.cleat"
  _ui_path "/Users/s*m/.cleat"
  assert_equal "$_UI_T" "~/.cleat"
}

# ── The builders, by their bytes ────────────────────────────────────────────
# _shown prints the frame with a word for each colour: <b> bold, <d> dim,
# <g> green, <a> amber, <e> red, <c> cyan, <0> the reset.

@test "screen kit: the title is its name in bold at column 3 and what the screen edits dim in a parenthesis" {
  _utf8
  _ui_begin
  _ui_title "Cleat trust" "projects whose .cleat you approved"
  run _shown
  assert_output "  <b>Cleat trust<0> <d>(projects whose .cleat you approved)<0>"
  # A second screen about one thing has that thing as its title and may say
  # nothing more.
  _ui_begin
  _ui_title "Title 1 of the walk"
  run _shown
  assert_output "  <b>Title 1 of the walk<0>"
  # In a narrow window the parenthesis is cut, inside its dim.
  _window 24 40
  _ui_begin
  _ui_title "Cleat trust" "projects whose .cleat you approved"
  run _shown
  assert_output "  <b>Cleat trust<0> <d>(projects whose .cleat …<0>"
  run _widest wide
  assert_output 39
  # A name longer than the window is cut and nothing follows it.
  _ui_begin
  _ui_title "A session title that is far longer than a window of forty columns" "proj"
  run _shown
  assert_output "  <b>A session title that is far longer …<0>"
  # A name that leaves the parenthesis two columns: cut to them it would be
  # its ellipsis alone, a dim mark with no parenthesis, so it is left out.
  # With three columns it opens.
  local name="Title of thirty-four characters ok"
  assert_equal "${#name}" 34
  _ui_begin
  _ui_title "$name" "proj"
  run _shown
  assert_output "  <b>Title of thirty-four characters ok<0>"
  _ui_begin
  _ui_title "${name:0:33}" "proj"
  run _shown
  assert_output "  <b>Title of thirty-four characters o<0> <d>(…<0>"
}

@test "screen kit: a context line is dim at column 3, cut at its end or from its left. A warning in the head is amber from its mark to its end" {
  _utf8
  _ui_begin
  _ui_note "Scope: global (~/.config/cleat/config)"
  _ui_note ""
  _ui_warn "Docker is not running. The engine is checked at launch."
  run _shown
  assert_line --index 0 "  <d>Scope: global (~/.config/cleat/config)<0>"
  assert_line --index 1 "  <a>! Docker is not running. The engine is checked at launch.<0>"
  # The empty context line is an empty line of the frame, erased like any.
  assert_equal "$_UI_N" 3
  assert_equal "$_UI_F" $'  \033[2mScope: global (~/.config/cleat/config)\033[0m\033[K\n\033[K\n  \033[38;5;214m! Docker is not running. The engine is checked at launch.\033[0m\033[K'
  _window 24 40
  _ui_begin
  _ui_note "File: /Users/sam/work/api-server/.cleat" left
  _ui_note "Scope: global (~/.config/cleat/config)"
  _ui_warn "Docker is not running. The engine is checked at launch."
  run _shown
  # The word in front of the path stays and the path loses its start.
  assert_line --index 0 "  <d>File: …rs/sam/work/api-server/.cleat<0>"
  assert_line --index 1 "  <d>Scope: global (~/.config/cleat/conf…<0>"
  assert_line --index 2 "  <a>! Docker is not running. The engine…<0>"
  run _widest wide
  assert_output 39
  # A text with no such word is cut from its left as a whole. So is one in
  # a window that would leave the path under five columns.
  _ui_begin
  _ui_note "/Users/sam/work/a-project-with-a-long-name/api-server/.cleat" left
  run _rows
  assert_output "  …-with-a-long-name/api-server/.cleat"
  _window 24 20
  _ui_begin
  _ui_note "A long word here: /Users/sam/.cleat" left
  run _rows
  assert_output "  …sers/sam/.cleat"
  # Five columns for the path keep the word, four do not.
  _window 24 14
  _ui_begin
  _ui_note "File: /Users/sam/.cleat" left
  run _rows
  assert_output "  File: …eat"
  _window 24 13
  _ui_begin
  _ui_note "File: /Users/sam/.cleat" left
  run _rows
  assert_output "  …m/.cleat"
}

@test "screen kit: a section label is dim and its counter ends in one column for every label, two short of the window" {
  _utf8
  _ui_begin
  _ui_label "Projects (space toggles)"
  _ui_label "Projects (space toggles)" "1-4 of 9"
  run _shown
  assert_line --index 0 "  <d>Projects (space toggles)<0>"
  assert_line --index 1 "  <d>Projects (space toggles)                                            1-4 of 9<0>"
  run _widest
  assert_output 78
  # An arrow in the label is budgeted two columns. Its counter ends in the
  # same column all the same, so two lists on one screen show their counters
  # one under the other. Until 2026-11 the counter of a label of ASCII ended
  # one column further right than the counter of a label with an arrow. The
  # column both leave free is the arrow's second where it is drawn wide.
  _ui_begin
  _ui_label "Services (space toggles, → opens)" "1-4 of 5"
  _ui_label "Hosts (space toggles)" "8-8 of 8"
  _ui_label "Services matching \"git\" (space toggles)" "2 of 21"
  run _rows
  assert_equal "${#lines[0]}" 78
  assert_equal "${#lines[1]}" 78
  assert_equal "${#lines[2]}" 78
  run _widest wide
  assert_output 79
  # A label with two such glyphs, which no screen has with a counter, takes
  # the second out of the gap: where they are drawn wide the line still ends
  # one column short of the window.
  _ui_begin
  _ui_label "Resources (←/→ changes the value)" "1-2 of 3"
  run _widest
  assert_output 77
  run _widest wide
  assert_output 79
  # Fewer than two columns between them: the counter is left out.
  _window 24 38
  _ui_begin
  _ui_label "Projects (space toggles)" "1-4 of 9"
  run _shown
  assert_output "  <d>Projects (space toggles)  1-4 of 9<0>"
  _window 24 37
  _ui_begin
  _ui_label "Projects (space toggles)" "1-4 of 9"
  run _shown
  assert_output "  <d>Projects (space toggles)<0>"
  # Narrower than the label itself: it is cut.
  _window 24 20
  _ui_begin
  _ui_label "Projects (space toggles)" "1-4 of 9"
  run _shown
  assert_output "  <d>Projects (space…<0>"
}

@test "screen kit: a label that leaves its counter no room gives way to it in fewer words, the first of them that fits" {
  _utf8
  # The counter is the one sign that a list goes on. A screen hands the
  # label over in fewer words too and the builder draws the first that
  # leaves the counter two columns. So no screen counts that room itself.
  local w
  for w in 54 53 42 41 26 25; do
    _window 24 "$w"
    _ui_begin
    _ui_label "Capabilities (space toggles host access)" "1-3 of 7" "Capabilities (space toggles)" "Capabilities"
    run _rows
    case "$w" in
      54) assert_output "  Capabilities (space toggles host access)  1-3 of 7" ;;
      53) assert_output "  Capabilities (space toggles)             1-3 of 7" ;;
      42) assert_output "  Capabilities (space toggles)  1-3 of 7" ;;
      41) assert_output "  Capabilities                 1-3 of 7" ;;
      26) assert_output "  Capabilities  1-3 of 7" ;;
      # None of them leaves the room: the label as it was handed over, cut,
      # with no counter.
      25) assert_output "  Capabilities (space …" ;;
    esac
  done
}

@test "screen kit: with no counter a label gives way to the window in fewer words, the first of them that fits whole" {
  _utf8
  # A label cut in the middle of a word names its key no better than one
  # that says less. Until 2026-11 the shorter texts were tried only beside a
  # counter: at 40 to 42 columns the label of cleat config's capabilities
  # read (space toggles host ac… where (space toggles) fits whole.
  local w
  for w in 43 42 31 30 23 22; do
    _window 24 "$w"
    _ui_begin
    _ui_label "Capabilities (space toggles host access)" "" "Capabilities (space toggles)" "Capabilities (space)"
    run _rows
    case "$w" in
      43) assert_output "  Capabilities (space toggles host access)" ;;
      42|31) assert_output "  Capabilities (space toggles)" ;;
      30|23) assert_output "  Capabilities (space)" ;;
      # None of them fits: the label as it was handed over, cut.
      22) assert_output "  Capabilities (spa…" ;;
    esac
  done
  # A label handed over alone is whole or cut, as it was.
  _window 24 30
  _ui_begin
  _ui_label "Capabilities (space toggles host access)"
  run _rows
  assert_output "  Capabilities (space toggl…"
  _ui_begin
  _ui_label "Capabilities (space toggles host access)" ""
  run _rows
  assert_output "  Capabilities (space toggl…"
  # The colour is the label's own: one dim run.
  _window 24 30
  _ui_begin
  _ui_label "Capabilities (space toggles host access)" "" "Capabilities (space)"
  run _shown
  assert_output "  <d>Capabilities (space)<0>"
}

@test "screen kit: a row's mark is a tick box at columns 5 to 7, a dot at column 5 or nothing, each in its colour, with the name after it" {
  _utf8
  _ui_begin
  _ui_row 0 on git 0
  _ui_row 0 off git 0
  _ui_row 0 some git 0
  _ui_row 0 no git 0
  _ui_row 0 add "Add a host" 0
  _ui_row 0 find "Find a service" 0
  _ui_row 0 radio-on Custom 0
  _ui_row 0 radio-off Custom 0
  _ui_row 0 none Rename 0
  run _shown
  assert_line --index 0 "    [<g>✔<0>] git"
  assert_line --index 1 "    [<d>·<0>] git"
  assert_line --index 2 "    [<g>-<0>] git"
  assert_line --index 3 "    [<e>✖<0>] git"
  assert_line --index 4 "    [+] Add a host"
  assert_line --index 5 "    [/] Find a service"
  assert_line --index 6 "    <g>●<0> Custom"
  assert_line --index 7 "    <d>○<0> Custom"
  assert_line --index 8 "    Rename"
  assert_equal "$_UI_N" 9
  # The name's column: 9 after a box, 7 after a dot, 5 with no mark.
  run _rows
  assert_line --index 0 "    [✔] git"
  assert_line --index 6 "    ● Custom"
  assert_line --index 8 "    Rename"
}

@test "screen kit: the row under the cursor has the cyan mark at column 3, its name bold and its description without the dim. Nothing moves" {
  _utf8
  _ui_begin
  _ui_row 0 off ssh 9 "Mount ~/.ssh (read-only) and forward SSH agent"
  _ui_row 1 off ssh 9 "Mount ~/.ssh (read-only) and forward SSH agent"
  _ui_row 1 radio-on "Development tools" 20 "GitHub, npm, PyPI"
  _ui_row 1 none Rename 6 "Give this session a name"
  run _shown
  assert_line --index 0 "    [<d>·<0>] ssh      <d>  Mount ~/.ssh (read-only) and forward SSH agent<0>"
  assert_line --index 1 "  <c>▸<0> [<d>·<0>] <b>ssh      <0>  Mount ~/.ssh (read-only) and forward SSH agent"
  assert_line --index 2 "  <c>▸<0> <g>●<0> <b>Development tools   <0>  GitHub, npm, PyPI"
  assert_line --index 3 "  <c>▸<0> <b>Rename<0>  Give this session a name"
  # The same columns on and off the cursor, but for the mark.
  run _rows
  assert_line --index 0 "    [·] ssh        Mount ~/.ssh (read-only) and forward SSH agent"
  assert_line --index 1 "  ▸ [·] ssh        Mount ~/.ssh (read-only) and forward SSH agent"
}

@test "screen kit: a name is padded to the longest of its list and cut to it. With no width it is as long as it is" {
  _utf8
  _ui_begin
  _ui_row 0 off git 9 "Mount ~/.gitconfig"
  _ui_row 0 off unsafe-rm 9 "Disarm the rm prompt"
  _ui_row 0 off "a-name-longer-than-nine" 9 "Its description"
  _ui_row 0 off "Also write these to this project's .cleat" 0
  _ui_row 0 off "a-name-longer-than-nine" 9
  run _rows
  assert_line --index 0 "    [·] git        Mount ~/.gitconfig"
  assert_line --index 1 "    [·] unsafe-rm  Disarm the rm prompt"
  assert_line --index 2 "    [·] a-name-…   Its description"
  assert_line --index 3 "    [·] Also write these to this project's .cleat"
  assert_line --index 4 "    [·] a-name-…"
  # No row ends in spaces: a name is padded only when something follows it.
  run grep -c ' $' <<< "$(_rows)"
  assert_output 0
  # A name outside ASCII is padded by its characters: three characters and
  # seven bytes line up with three of ASCII.
  _ui_begin
  _ui_row 0 none "é日é" 9 "who"
  _ui_row 0 none "abc" 9 "who"
  run _rows
  assert_line --index 0 "    é日é        who"
  assert_line --index 1 "    abc        who"
  # A window too narrow for the name's column: the name is cut to what is
  # left and is still the name, in Chinese and in ASCII, with no room for
  # its description.
  _window 24 20
  _ui_begin
  _ui_row 0 on "日本語の設定" 12 "a description"
  _ui_row 0 on "a-name-longer-than-its-column" 12 "a description"
  run _rows
  assert_line --index 0 --partial "    [✔] 日本語の…"
  assert_line --index 1 "    [✔] a-name-l…"
  refute_output --partial "a description"
  run _widest wide
  assert_output 18
}

@test "screen kit: a tag stands at its column for the whole list, dim or amber after an exclamation mark. The description ends before it" {
  _utf8
  _ui_begin
  _ui_row 0 off npm 8 "the registry" "5 of 5" 40
  _ui_row 0 on github 8 "GitHub's own hosts" "! broad" 40
  _ui_row 1 off npm 8 "the registry" "5 of 5" 40
  _ui_row 1 on github 8 "GitHub's own hosts" "! broad" 40
  _ui_row 0 off npm 8 "a description that is far too long for the room it has" "5 of 5" 40
  _ui_row 0 off example.org 22 "" "blocked" 32
  run _shown
  # Off the cursor the description and a dim tag are one dim run.
  assert_line --index 0 "    [<d>·<0>] npm     <d>  the registry         5 of 5<0>"
  assert_line --index 1 "    [<g>✔<0>] github  <d>  GitHub's own hosts<0>   <a>! broad<0>"
  # Under the cursor the description loses its dim and the tag keeps its colour.
  assert_line --index 2 "  <c>▸<0> [<d>·<0>] <b>npm     <0>  the registry         <d>5 of 5<0>"
  assert_line --index 3 "  <c>▸<0> [<g>✔<0>] <b>github  <0>  GitHub's own hosts   <a>! broad<0>"
  assert_line --index 5 "    [<d>·<0>] example.org            <d>blocked<0>"
  # The tag's column is 40 in every row and a description that would reach
  # it is cut two columns before it.
  run _rows
  assert_line --index 0 "    [·] npm       the registry         5 of 5"
  assert_line --index 1 "    [✔] github    GitHub's own hosts   ! broad"
  assert_line --index 4 "    [·] npm       a description that…  5 of 5"
  assert_line --index 5 "    [·] example.org            blocked"
  # A description that was cut leaves its tag in the same column.
  run bash -c 'while IFS= read -r l; do t="${l%%5 of 5*}"; [ "$t" = "$l" ] || echo "${#t}"; done' < <(_rows)
  assert_output "39
39
39"
  # With no column the tag follows two columns after what stands before it.
  _ui_begin
  _ui_row 0 none work 0 "" "now"
  _ui_row 1 none default 8 "your own ~/.claude login" "now"
  run _shown
  assert_line --index 0 "    work  <d>now<0>"
  assert_line --index 1 "  <c>▸<0> <b>default <0>  your own ~/.claude login  <d>now<0>"
  # The column holds for a name with no width, counted from where that name
  # ends. A column that leaves a description no room draws none.
  _ui_begin
  _ui_row 0 none work 0 "" "now" 20
  _ui_row 0 none work 6 "a description" "now" 14
  _ui_row 0 none work 6 "a description" "now" 18
  run _rows
  assert_line --index 0 "    work           now"
  assert_line --index 1 "    work     now"
  assert_line --index 2 "    work    a …  now"
  # A description too long for the row is cut by what its tag takes, an
  # arrow in the tag counted two columns, so the tag is shown whole.
  _window 24 50
  _ui_begin
  _ui_row 0 none work 8 "a description that is far too long for the room it has" "now"
  _ui_row 1 off work 8 "a description that is far too long for the room it has" "! broad → wide"
  run _rows
  assert_line --index 0 "    work      a description that is far to…  now"
  assert_line --index 1 "  ▸ [·] work      a descripti…  ! broad → wide"
  run _widest wide
  assert_output 49
}

@test "screen kit: a row with a CJK description, a long tag and any mark is never wider than the window less one column, in a terminal that draws ambiguous glyphs wide either" {
  _utf8
  local w mark on
  for w in 20 24 31 40 47 52 60 61 70 79 80 100; do
    _window 24 "$w"
    _ui_begin
    for mark in on off some no add find radio-on radio-off none; do
      for on in 0 1; do
        _ui_row "$on" "$mark" "api-server" 12 "日本語の設定 → a description 中文字 that runs on and on past the edge of any window" "! broad: 日本語" 50
        _ui_row "$on" "$mark" "日本語の設定" 12 "a description that runs on and on past the edge of any window there is to draw it in"
        _ui_row "$on" "$mark" "a name with no width that runs on and on past the edge 日本語 of any window there is" 0
        _ui_row "$on" "$mark" "api-server" 12 "" "a tag with no column that runs on and on → past the edge of any window there is to draw"
        # A name as long as it is takes its own columns out of what follows it.
        _ui_row "$on" "$mark" "api-server" 0 "a description after a name with no width that runs on and on past the edge of any window"
        _ui_row "$on" "$mark" "日本語" 0 "" "a tag after a name with no width that runs on and on → past the edge of any window there is"
      done
    done
    _frame_widths
    assert_equal "$w $(( MAXW <= w - 1 )) $(( MAXW_WIDE <= w - 1 ))" "$w 1 1"
    assert_equal "$_UI_N" 108
  done
}

@test "screen kit: a row with a box keeps one column at the window's edge whatever the box holds, so a tick never changes where its text is cut" {
  _utf8
  # Seventy-one characters after a box would end at column 79 of a window of
  # 80. The dot of an empty box may be drawn two columns wide, so the row is
  # cut for it. A ticked box has no such glyph and keeps the column free all
  # the same: until 2026-11 it did not, so a cut text beside a tick box grew
  # by a character when the box was ticked and lost it again with the tick.
  # Every mark a box can hold cuts the same text at the same column.
  local name="a-name-of-exactly-seventy-one-characters-that-ends-at-the-edge-of-windo" mark
  assert_equal "${#name}" 71
  _ui_begin
  for mark in off on some no add find; do
    _ui_row 0 "$mark" "$name" 0
  done
  _ui_row 0 off "${name:0:70}" 0
  _ui_row 0 on "${name:0:70}" 0
  run _rows
  assert_line --index 0 "    [·] ${name:0:68}…"
  assert_line --index 1 "    [✔] ${name:0:68}…"
  assert_line --index 2 "    [-] ${name:0:68}…"
  assert_line --index 3 "    [✖] ${name:0:68}…"
  assert_line --index 4 "    [+] ${name:0:68}…"
  assert_line --index 5 "    [/] ${name:0:68}…"
  # A name one character shorter is touched by neither.
  assert_line --index 6 "    [·] ${name:0:70}"
  assert_line --index 7 "    [✔] ${name:0:70}"
  run _widest wide
  assert_output 79
  # The same for a description that is cut and for a tag: the row is the
  # same from its name to its end with a tick and without one.
  local d="a description that runs on and on past the edge of the window it is drawn in at 80"
  _ui_begin
  _ui_row 0 off git 9 "$d"
  _ui_row 0 on git 9 "$d"
  _ui_row 0 off git 9 "" "a tag that runs on and on past the edge of the window it is drawn in at 80 columns"
  _ui_row 0 on git 9 "" "a tag that runs on and on past the edge of the window it is drawn in at 80 columns"
  run _rows
  assert_equal "${lines[1]:8}" "${lines[0]:8}"
  assert_equal "${lines[3]:8}" "${lines[2]:8}"
  # Each ends in an ellipsis in column 77: the ellipsis and the dot may both
  # be drawn two columns wide.
  assert_equal "${#lines[0]} ${lines[0]: -1}" "77 …"
  assert_equal "${#lines[2]} ${lines[2]: -1}" "77 …"
  run _widest wide
  assert_output 79
}

@test "screen kit: a name that ends in the last column a line may have is whole after every mark and one character more is cut" {
  _utf8
  # A row that fits is not touched. The name starts in column 9 after a box,
  # 7 after a dot and 5 with no mark. With no mark it may end in column 79
  # of a window of 80. A box and a dot cost the row its last column.
  local spec mark col spare room
  for spec in "on 9 1" "off 9 1" "some 9 1" "no 9 1" "add 9 1" "find 9 1" "radio-on 7 1" "radio-off 7 1" "none 5 0"; do
    set -- $spec
    mark="$1"; col="$2"; spare="$3"
    room=$(( 79 - col + 1 - spare ))
    _run_of "$room" x
    _ui_begin
    _ui_row 0 "$mark" "$RUN" 0
    _ui_row 1 "$mark" "$RUN" 0
    _ui_row 0 "$mark" "${RUN}y" 0
    run _rows
    assert_equal "$mark ${lines[0]:$(( col - 1 ))}" "$mark $RUN"
    assert_equal "$mark ${lines[1]:$(( col - 1 ))}" "$mark $RUN"
    assert_equal "$mark ${lines[2]:$(( col - 1 ))}" "$mark ${RUN:0:$(( room - 2 ))}…"
  done
}

@test "screen kit: a description and a tag that end in the last column a line may have are whole and one character more is cut, the description first" {
  _utf8
  local d67 d68 d66 d62 d63 t67 t68 t61 t62 t55 t56
  _run_of 67 d; d67="$RUN"
  _run_of 68 d; d68="$RUN"
  _run_of 66 d; d66="$RUN"
  _run_of 62 d; d62="$RUN"
  _run_of 63 d; d63="$RUN"
  _run_of 67 t; t67="$RUN"
  _run_of 68 t; t68="$RUN"
  _run_of 61 t; t61="$RUN"
  _run_of 62 t; t62="$RUN"
  _run_of 55 t; t55="$RUN"
  _run_of 56 t; t56="$RUN"
  _ui_begin
  # A description alone: the name's column is 5 to 10, it starts in 13.
  _ui_row 0 none work 6 "$d67"
  _ui_row 0 none work 6 "$d68"
  # A tag whose column is beyond the window takes nothing from it.
  _ui_row 0 none work 6 "$d67" "now" 100
  # A tag whose column is the one after the last: the description ends one
  # column before it, as before any tag.
  _ui_row 0 none work 6 "$d66" "now" 80
  _ui_row 0 none work 6 "$d67" "now" 80
  # A tag with no column, after a description and alone.
  _ui_row 0 none work 6 "$d62" "now"
  _ui_row 0 none work 6 "$d63" "now"
  _ui_row 0 none work 6 "" "$t67"
  _ui_row 0 none work 6 "" "$t68"
  # A long tag takes the room from its description before it is cut itself.
  _ui_row 0 none work 6 "desc" "$t61"
  _ui_row 0 none work 6 "desc" "$t62"
  # A tag at its column.
  _ui_row 0 none work 6 "desc" "$t55" 25
  _ui_row 0 none work 6 "desc" "$t56" 25
  run _rows
  assert_line --index 0 "    work    $d67"
  assert_line --index 1 "    work    ${d68:0:65}…"
  assert_line --index 2 "    work    $d67"
  assert_line --index 3 "    work    $d66"
  assert_line --index 4 "    work    ${d67:0:64}…"
  assert_line --index 5 "    work    $d62  now"
  assert_line --index 6 "    work    ${d63:0:60}…  now"
  assert_line --index 7 "    work    $t67"
  assert_line --index 8 "    work    ${t68:0:65}…"
  assert_line --index 9 "    work    desc  $t61"
  assert_line --index 10 "    work    d…  $t62"
  assert_line --index 11 "    work    desc        $t55"
  assert_line --index 12 "    work    desc        ${t56:0:53}…"
  run _widest wide
  assert_output 79
}

@test "screen kit: a value keeps its column on and off the cursor, with an arrow drawn only where it turns the value and the hint at one column" {
  _utf8
  _ui_begin
  _ui_value 0 memory 6 default 7 "per-box RAM ceiling"
  _ui_value 0 cpus 6 all 7 "core limit; all = no cap"
  _ui_value 1 memory 6 8g 7 "per-box RAM ceiling" 1 1
  _ui_value 1 cpus 6 all 7 "core limit; all = no cap" 0 1
  _ui_value 1 cpus 6 4 7 "core limit; all = no cap" 1 0
  _ui_value 1 cpus 6 4 7 "" 0 0
  _ui_value 0 Mode 4 strict 7 "only the hosts ticked below"
  _ui_value 1 Mode 4 strict 7 "only the hosts ticked below" 0 1
  # The two arrow arguments left out, with a hint and with none: no arrow.
  _ui_value 1 cpus 6 4 7 "core limit"
  _ui_value 1 cpus 6 4 7
  run _shown
  assert_line --index 0 "    memory    default    <d>(per-box RAM ceiling)<0>"
  assert_line --index 1 "    cpus      all        <d>(core limit; all = no cap)<0>"
  assert_line --index 2 "  <c>▸<0> memory  ‹ <b>8g<0> ›       <d>(per-box RAM ceiling)<0>"
  assert_line --index 3 "  <c>▸<0> cpus      <b>all<0> ›      <d>(core limit; all = no cap)<0>"
  assert_line --index 4 "  <c>▸<0> cpus    ‹ <b>4<0>          <d>(core limit; all = no cap)<0>"
  assert_line --index 5 "  <c>▸<0> cpus      <b>4<0>"
  # The editor's Mode row, as it stands today.
  assert_line --index 6 "    Mode    strict     <d>(only the hosts ticked below)<0>"
  assert_line --index 7 "  <c>▸<0> Mode    <b>strict<0> ›   <d>(only the hosts ticked below)<0>"
  assert_line --index 8 "  <c>▸<0> cpus      <b>4<0>          <d>(core limit)<0>"
  assert_line --index 9 "  <c>▸<0> cpus      <b>4<0>"
  # In a narrow window the hint is cut inside its parenthesis and a value
  # longer than its column is cut to it.
  _window 24 40
  _ui_begin
  _ui_value 0 memory 6 default 7 "per-box RAM ceiling"
  _ui_value 1 memory 6 "a-value-far-too-long" 7 "per-box RAM ceiling" 1 1
  run _rows
  assert_line --index 0 "    memory    default    (per-box RA…)"
  assert_line --index 1 "  ▸ memory  ‹ a-val… ›   (per-box R…)"
  run _widest wide
  assert_output 39
  # A window too narrow for the label's column: the label is cut to what is
  # left and is still the label, in ASCII and in Chinese.
  _window 24 20
  _ui_begin
  _ui_value 1 "a-long-label" 12 "a-value" 7 "hint" 1 1
  _ui_value 0 "日本語の設定中文字" 12 "a-value" 7 "hint"
  run _rows
  assert_line --index 0 --partial "  ▸ a-long-…"
  assert_line --index 1 --partial "    日本語…"
  run _widest wide
  assert_output 19
}

@test "screen kit: a table row has its columns dim and its free text last, which is bold under the cursor and the part that is cut" {
  _utf8
  _ui_begin
  _ui_table 0 "2h ago       412 KB 22222222" "Title 2 of the walk"
  _ui_table 1 "just now       0 KB 11111111" "Title 1 of the walk"
  _ui_table 0 "3d ago         9 MB 33333333" ""
  run _shown
  assert_line --index 0 "    <d>2h ago       412 KB 22222222<0>  Title 2 of the walk"
  assert_line --index 1 "  <c>▸<0> just now       0 KB 11111111  <b>Title 1 of the walk<0>"
  assert_line --index 2 "    <d>3d ago         9 MB 33333333<0>"
  # A title in Chinese is cut by two columns a character.
  _window 24 50
  _ui_begin
  _ui_table 1 "just now       0 KB 11111111" "日本語の設定 中文字 日本語の設定"
  _ui_table 0 "just now       0 KB 11111111" "A title of ASCII that is cut by its characters"
  run _rows
  assert_line --index 0 "  ▸ just now       0 KB 11111111  日本語の設定 …"
  assert_line --index 1 "    just now       0 KB 11111111  A title of AS…"
  run _widest wide
  assert_equal "$(( output <= 49 ))" 1
  # Columns that end in the last column a line may have are whole and leave
  # the free text no room. One character more and they are cut.
  _window 24 80
  _run_of 75 c
  _ui_begin
  _ui_table 0 "$RUN" "free"
  _ui_table 0 "${RUN}c" "free"
  run _rows
  assert_line --index 0 "    $RUN"
  assert_line --index 1 "    ${RUN:0:73}…"
}

@test "screen kit: a free line holds its texts one after the other, each in its style. The line is cut where the window ends" {
  _utf8
  _ui_begin
  _ui_text plain "Mode  " bold "strict" dim "  (only the hosts ticked below)"
  _ui_text amber "! " red "✖ " green "ok " cyan "▸ " other "words"
  _ui_text
  run _shown
  assert_line --index 0 "  Mode  <b>strict<0><d>  (only the hosts ticked below)<0>"
  assert_line --index 1 "  <a>! <0><e>✖ <0><g>ok <0><c>▸ <0>words"
  assert_equal "$_UI_N" 3
  _window 24 30
  _ui_begin
  _ui_text plain "Mode  " bold "strict" dim "  (only the hosts ticked below)" bold "never drawn"
  run _shown
  assert_output "  Mode  <b>strict<0><d>  (only the h…<0>"
  run _widest wide
  assert_output 29
  # A text of one character takes the last column a line may have. Nothing
  # is drawn after it.
  _window 24 80
  _run_of 76 a
  _ui_begin
  _ui_text plain "$RUN" bold "b" dim "c"
  run _shown
  assert_output "  $RUN<b>b<0>"
  # A text that was cut is the last one drawn. A cut in front of a character
  # of two columns leaves one column after its ellipsis, where a text of one
  # character would fit and is not drawn.
  _ui_begin
  _ui_text plain "${RUN:0:74}日本語" bold "b"
  run _shown
  assert_output "  ${RUN:0:74}…"
}

@test "screen kit: the pane is a blank line and a fixed number of dim lines at column 5, however many it is handed" {
  _utf8
  _ui_begin
  _ui_pane 4 "GitHub, GitLab, Bitbucket and Azure DevOps." "0 of 5 on."
  run _shown
  assert_line --index 0 "    <d>GitHub, GitLab, Bitbucket and Azure DevOps.<0>"
  assert_line --index 1 "    <d>0 of 5 on.<0>"
  # The blank above and two empty lines below: five lines whatever it says,
  # so the foot does not move when the cursor does.
  assert_equal "$_UI_N" 5
  assert_equal "$_UI_F" $'\033[K\n    \033[2mGitHub, GitLab, Bitbucket and Azure DevOps.\033[0m\033[K\n    \033[2m0 of 5 on.\033[0m\033[K\n\033[K\n\033[K'
  # A line more than its number is not drawn and a pane of no lines is
  # nothing at all, not even the blank.
  _ui_begin
  _ui_pane 2 one two three four
  assert_equal "$_UI_N" 3
  run _rows
  refute_output --partial "three"
  _ui_begin
  _ui_pane 0 one two
  assert_equal "$_UI_N" 0
  # An empty line in the middle stays where it is.
  _ui_begin
  _ui_pane 3 one "" three
  run _rows
  assert_equal "${lines[0]}" "    one"
  assert_equal "${lines[1]}" "    three"
  assert_equal "$_UI_N" 4
  # Cut four columns short of the edge.
  _window 24 30
  _ui_begin
  _ui_pane 1 "GitHub, GitLab, Bitbucket and Azure DevOps."
  run _rows
  assert_line "    GitHub, GitLab, Bitbuck…"
}

@test "screen kit: a warning in the pane is amber on every line of it, a refusal red. An indent under any other line is plain words" {
  _utf8
  _ui_begin
  _ui_pane 7 "Boxes reach GitHub and npm over HTTPS." \
    "! Not a wall for data: a token in the box can still" \
    "  push through them." \
    "  And a third line of the same warning." \
    "Dim again after it." \
    "  An indent under plain words is dim." \
    "!No space after the mark is no warning."
  run _shown
  assert_line --index 0 "    <d>Boxes reach GitHub and npm over HTTPS.<0>"
  assert_line --index 1 "    <a>! Not a wall for data: a token in the box can still<0>"
  assert_line --index 2 "    <a>  push through them.<0>"
  assert_line --index 3 "    <a>  And a third line of the same warning.<0>"
  assert_line --index 4 "    <d>Dim again after it.<0>"
  assert_line --index 5 "    <d>  An indent under plain words is dim.<0>"
  assert_line --index 6 "    <d>!No space after the mark is no warning.<0>"
  # A refusal is red by the same rule and its second line stays red.
  _ui_begin
  _ui_pane 4 "✖ That is no host name: it holds a space." "  Type a name like docs.rs." "Esc goes back." "  ! not a warning: it does not start its line"
  run _shown
  assert_line --index 0 "    <e>✖ That is no host name: it holds a space.<0>"
  assert_line --index 1 "    <e>  Type a name like docs.rs.<0>"
  assert_line --index 2 "    <d>Esc goes back.<0>"
  assert_line --index 3 "    <d>  ! not a warning: it does not start its line<0>"
  # An empty line ends a warning: the indent after it is plain words.
  _ui_begin
  _ui_pane 3 "! A warning of one line." "" "  An indent after a gap."
  run _shown
  assert_line --index 0 "    <a>! A warning of one line.<0>"
  assert_line --index 1 "    <d>  An indent after a gap.<0>"
}

@test "screen kit: the status line says what enter would do after a dim label, or is a dim note with no label" {
  _utf8
  _ui_begin
  _ui_status "On save:" "49 hosts allowed, was no control"
  _ui_status "" "3 sessions  → trash (2)"
  _ui_status "On save:" ""
  _ui_status "" ""
  run _shown
  assert_line --index 0 "  <d>On save:<0> 49 hosts allowed, was no control"
  assert_line --index 1 "  <d>3 sessions  → trash (2)<0>"
  assert_line --index 2 "  <d>On save:<0>"
  assert_equal "$_UI_N" 4
  _window 24 30
  _ui_begin
  _ui_status "On save:" "49 hosts allowed, was no control"
  _ui_status "" "Not saved. Your changes are still here."
  run _shown
  assert_line --index 0 "  <d>On save:<0> 49 hosts allowed…"
  assert_line --index 1 "  <d>Not saved. Your changes a…<0>"
  run _widest wide
  assert_output 29
  # A label that ends in the last column a line may have is whole, with no
  # room for its text. One character more and it is cut.
  _window 24 80
  _run_of 77 L
  _ui_begin
  _ui_status "$RUN" "text"
  _ui_status "${RUN}L" "text"
  _ui_status "${RUN:0:75}" "t"
  run _rows
  assert_line --index 0 "  $RUN"
  assert_line --index 1 "  ${RUN:0:75}…"
  assert_line --index 2 "  ${RUN:0:75} t"
}

@test "screen kit: the key hints are dim items two spaces apart that lose esc back before anything else and give their line to a typed field" {
  _utf8
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "⏎ save" "esc back" "q cancel"
  run _shown
  assert_output "  <d>↑/↓ move  space toggle  ⏎ save  esc back  q cancel<0>"
  # The line is 50 characters and budgeted 52 for its two arrows: it needs a
  # window of 55 columns. One column less and esc back is not named. Esc
  # works all the same.
  _window 24 55
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "⏎ save" "esc back" "q cancel"
  run _rows
  assert_output "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  _window 24 54
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "⏎ save" "esc back" "q cancel"
  run _rows
  assert_output "  ↑/↓ move  space toggle  ⏎ save  q cancel"
  # Too narrow for that as well: it is cut.
  _window 24 40
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "⏎ save" "esc back" "q cancel"
  run _rows
  assert_output "  ↑/↓ move  space toggle  ⏎ save  q…"
  run _widest wide
  assert_output 39
  # While a field is open its label stands there in bold, with one space
  # after it for what is typed.
  _window 24 80
  _UI_FIELD="Find a service >"
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "⏎ save" "esc back" "q cancel"
  _UI_FIELD=""
  run _shown
  assert_output "  <b>Find a service ><0> "
}

# A frame of every builder, for what holds for all of them.
_every_builder() {
  _ui_begin
  _ui_title "Cleat trust" "projects whose .cleat you approved 日本語の設定"
  _ui_note "File: /Users/sam/.config/cleat/trusted/日本語の設定/projects" left
  _ui_note "Scope: global → every box · 日本語"
  _ui_warn "A caged box will not start on this engine: an engine cleat could not identify → 日本語"
  _ui_blank
  _ui_label "Projects (space toggles, → opens)" "1-4 of 9"
  _ui_label "Projects (space toggles, → opens) ← ↑ ↓ and more words than any window holds 日本語"
  _ui_row 1 off api-server 12 "~/work/api-server → 日本語の設定 and more words than any window holds" "! changed 日本語" 60
  _ui_row 0 radio-off "Development tools" 20 "GitHub, npm, PyPI, apt and the usual registries · 中文字" "now" 70
  _ui_value 1 memory 6 "8g" 7 "per-box RAM ceiling → 日本語の設定 and more words than any window holds" 1 1
  _ui_value 0 "日本語の設定" 6 "中文字" 7 "a hint"
  _ui_table 0 "just now       0 KB 11111111" "日本語の設定 → a title that runs on past the edge of the window 中文字"
  _ui_text plain "Mode  " bold "strict → 日本語" dim "  (only the hosts ticked below and more words than a window holds)"
  _ui_pane 3 "! Not a wall for data → 日本語の設定: a token in the box can still push through them all" \
    "  push through them · 中文字 and more words than any window holds at any width at all" \
    "✖ That is no host name ← 日本語の設定 and more words than any window holds at any width"
  _ui_blank
  _ui_status "On save:" "49 hosts allowed → 日本語の設定, was no control and more words than any window holds"
  _ui_status "" "3 sessions  → trash (2) 日本語の設定 and more words than any window holds at any width"
  # A label wider than a narrow window leaves it, on a value row and on the
  # status line.
  _ui_value 1 "a-label-longer-than-a-narrow-window-is-wide" 43 "8g → 日本語" 9 "a hint" 1 1
  _ui_status "A label that is far longer than the window it stands in at any width there is to draw it in → 日本語:" "and its text"
  _ui_keys "↑/↓ move" "space toggle" "←/→ change" "→ open" "⏎ rename or delete" "esc back" "q cancel"
}

@test "screen kit: a frame of every builder is never wider than the window less one column, from a window of 11 columns up and in a terminal that draws ambiguous glyphs wide" {
  _utf8
  local w
  for w in 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 \
    51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 \
    90 100 120 160 200; do
    _window 24 "$w"
    _every_builder
    assert_equal "$_UI_W" "$(( w - 1 ))"
    _frame_widths
    assert_equal "$w $(( MAXW <= w - 1 )) $(( MAXW_WIDE <= w - 1 ))" "$w 1 1"
  done
  # Under 11 columns the part of a row that is never cut is wider than the
  # window itself: the margin, the mark, both arrows and their spaces are 10
  # columns on a value row and the margin, the mark and a tick box 8 on a
  # row. No builder can mend that. A screen's own least width, which it
  # hands to _ui_can_draw, keeps a frame out of such a window.
  _window 24 10
  _ui_begin
  _ui_value 1 memory 6 8g 7 "" 1 1
  run _widest
  assert_output 10
  _window 24 8
  _ui_begin
  _ui_row 1 on git 3 "a description"
  run _widest
  assert_output 8
}

# What each helper that counts or cuts makes of a text with glyphs and CJK
# in it, one line a helper: the width, the two cuts, the pad, the fold and
# the rows of a printed line.
_every_helper() {
  local t="↑/↓ move → 日本語の設定 · a text that runs on past the edge…" out=""
  _ui_width "$t"; out+="width $_UI_T"$'\n'
  _ui_fit "$t" 30; out+="fit $_UI_T"$'\n'
  _ui_fit "$t" 30 left; out+="fit left $_UI_T"$'\n'
  _ui_cut "$t" 30; out+="cut $_UI_T"$'\n'
  _ui_pad "é日é" 9; out+="pad $_UI_T|"$'\n'
  _ui_fold "$t" 20 3; out+="fold ${_UI_FOLD[0]}|${_UI_FOLD[1]}|${_UI_FOLD[2]}"$'\n'
  _ui_rows_of "  ✔ ↑↓←→ ··· …… ●○ 日本語の設定日本語の設定日本語の設定日本語の設定日本語の設定 and its words"; out+="rows $_UI_T"
  printf '%s\n' "$out"
}

# A frame of every builder at <columns>, built by a bash that was started
# with no locale variable, into $TEST_TEMP/bare.frame. What that shell said
# of itself goes to bare.out and its stderr to bare.err.
#
# To unset the variables in the shell that runs a test is not the same thing.
# A bash 3.2 that was started under a UTF-8 locale keeps that locale as the
# one it falls back to when LC_ALL, LC_CTYPE and LANG are gone, so it goes on
# counting characters. Found on the first run on a Mac, where a terminal
# starts bats under UTF-8. The Linux bottles start it with no locale at all.
_started_bare() {                        # <columns>
  {
    declare -f source_cli _window _every_builder
    printf '%s\n' \
      'one="…"' \
      'printf "started with %s %s %s, one character is %s\n" "${LC_ALL-unset}" "${LANG-unset}" "${LC_CTYPE-unset}" "${#one}"' \
      'source_cli' \
      "_window 24 $1" \
      '_every_builder' \
      'printf "after every builder LC_ALL is %s, one character is %s\n" "${LC_ALL-unset}" "${#one}"' \
      'printf "%s\n" "$_UI_F" > "$TEST_TEMP/bare.frame"'
  } > "$TEST_TEMP/bare.bash"
  (
    unset LC_ALL LANG LC_CTYPE
    export CLI TEST_TEMP
    exec "$BASH" "$TEST_TEMP/bare.bash"
  ) > "$TEST_TEMP/bare.out" 2> "$TEST_TEMP/bare.err" || true
}

@test "screen kit: every builder counts characters whatever locale the shell runs in, so a frame is the same bytes with no locale set" {
  _utf8
  # bash counts a text by its characters only in a UTF-8 locale. Under
  # LC_ALL=C, or with no locale at all, a glyph is three bytes to it. Until
  # 2026-11 the builders then cut every line with a glyph early. The kit
  # counts under a UTF-8 locale this host has for as long as one of its
  # counting functions runs. bash then puts the shell's own back, where it
  # is a locale this host has.
  local w utf plain utf_60="" one="…" hu hp
  for w in 24 40 60 61 64 80 90 100 120; do
    _window 24 "$w"
    _every_builder
    utf="$_UI_F"
    if [ "$w" = 60 ]; then utf_60="$utf"; fi
    LC_ALL=C
    assert_equal "${#one}" 3
    _every_builder
    plain="$_UI_F"
    # The shell's own locale is back after every builder.
    assert_equal "${#one}" 3
    assert_equal "$LC_ALL" C
    LC_ALL="$KIT_LOCALE"
    assert_equal "$w $(( ${#plain} == ${#utf} ))" "$w 1"
    assert_equal "$plain" "$utf"
  done
  # Each helper a screen may call by itself, with no builder around it.
  _window 24 50
  hu="$(_every_helper)"
  LC_ALL=C
  hp="$(_every_helper)"
  assert_equal "${#one}" 3
  LC_ALL="$KIT_LOCALE"
  assert_equal "$hp" "$hu"
  run printf '%s\n' "$hu"
  assert_line --index 0 "width 65"
  assert_line --index 1 "fit ↑/↓ move → 日本語の設定 ·…"
  assert_line --index 2 "fit left … that runs on past the edge…"
  assert_line --index 3 "cut ↑/↓ move → 日本語の設定 …"
  assert_line --index 4 "pad é日é      |"
  assert_line --index 5 "fold ↑/↓ move → 日本語の設定 ·|a text that runs on|past the edge…"
  assert_line --index 6 "rows 2"
  # With the locale variables taken away in this shell. What bash counts
  # then is not held here, since it depends on how this shell was started:
  # bash 3.2 goes back to the locale it started under, bash 5 counts bytes
  # wherever it started. The frame is the same bytes either way and no
  # builder leaves a locale variable behind.
  unset LC_ALL LANG LC_CTYPE
  _window 24 60
  _every_builder
  assert_equal "${LC_ALL-unset}" unset
  LC_ALL="$KIT_LOCALE"
  export LC_ALL
  assert_equal "$_UI_F" "$utf_60"
  # In a shell that was STARTED with no locale variable, as in a bare
  # container. There every bash counts bytes before a builder ran and after
  # the last one, the frame is the same bytes as under UTF-8 and no builder
  # says a word on stderr.
  _started_bare 60
  run cat "$TEST_TEMP/bare.out"
  assert_line --index 0 "started with unset unset unset, one character is 3"
  assert_line --index 1 "after every builder LC_ALL is unset, one character is 3"
  run cat "$TEST_TEMP/bare.err"
  assert_output ""
  assert_equal "$(cat "$TEST_TEMP/bare.frame")" "$utf_60"
  # The question a locale is put to: does bash count characters under it.
  # A name this host does not have changes nothing and is told so by bash 5
  # on stderr, which is let go: no line of it may reach a frame.
  LC_ALL=C
  run _ui_counts "$KIT_LOCALE"
  assert_success
  assert_output ""
  run _ui_counts "no_SUCH.UTF-8"
  assert_failure
  assert_output ""
  run _ui_counts C
  assert_failure
  LC_ALL="$KIT_LOCALE"
}

@test "screen kit: on a host with no UTF-8 locale the kit looks for one once, switches nothing and cuts early as it did" {
  _utf8
  # The names it looks under are the plain UTF-8 locale and the one every
  # Mac has. With neither, nothing is switched: a glyph is three bytes to
  # every count and a line is cut early, never late, so it cannot wrap.
  local one="…" asked=0 seen=""
  _ui_counts() { asked=$(( asked + 1 )); return 1; }
  # The locale a cut hands its text on under, as the function it calls
  # sees it.
  eval "_ui_fit_real() $(declare -f _ui_fit | sed 1d)"
  _ui_fit() { seen="$seen[$LC_ALL]"; _ui_fit_real "$@"; }
  LC_ALL=C
  _UI_LOCALE=""
  _window 24 60
  _ui_begin
  _ui_keys "↑/↓ move" "space toggle" "→ open" "⏎ save" "q cancel" 2> "$TEST_TEMP/kit.err"
  _ui_keys "↑/↓ move" "space toggle" "→ open" "⏎ save" "q cancel" 2>> "$TEST_TEMP/kit.err"
  assert_equal "$_UI_LOCALE" "-"
  assert_equal "$asked" 2
  assert_equal "$LC_ALL" C
  # Nothing was switched: each of the two cuts ran under the shell's own
  # locale. A switch to the mark of no locale would be a name no host has,
  # which bash 4 and later say on stderr at every counting function, dozens
  # of lines a frame. No builder said a word.
  assert_equal "$seen" "[C][C]"
  LC_ALL="$KIT_LOCALE"
  run cat "$TEST_TEMP/kit.err"
  assert_output ""
  run _rows
  refute_line --index 0 "  ↑/↓ move  space toggle  → open  ⏎ save  q cancel"
  assert_line --index 0 --partial "  ↑/↓ move  space toggle  → open  ⏎ save  q"
  run _widest wide
  assert [ "$output" -le 59 ]
}

@test "screen kit: every builder adds one line that ends in an erase to the end of the line, the pane its lines and a blank. None of them writes a column 1 or 2" {
  _utf8
  _every_builder
  # Twenty calls, one of them a pane of three lines under its blank.
  assert_equal "$_UI_N" 23
  run grep -c '' <<< "$_UI_F"
  assert_output 23
  # Every line ends in ESC[K and no line holds an erase before its text.
  run grep -c $'\033\\[K$' <<< "$_UI_F"
  assert_output 23
  run grep -c $'\033\\[K.' <<< "$_UI_F"
  assert_output 0
  run grep -c $'\033\\[2K' <<< "$_UI_F"
  assert_output 0
  # The margin: no line has a character in its first two columns.
  run bash -c 'grep -v "^  " | grep -c .' < <(_rows)
  assert_output 0
}

@test "screen kit: a frame of every builder runs no subprocess and no command substitution" {
  _utf8
  local words log="$TEST_TEMP/forks"
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  : > "$log"
  _fd_trap() {
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  set -T
  trap '_fd_trap' DEBUG
  _every_builder
  _ui_window 3 9 4 0
  _ui_path "$HOME/.config/cleat/config"
  _ui_pad git 9
  trap - DEBUG
  set +T
  run cat "$log"
  assert_output ""
}

# ── The loop ────────────────────────────────────────────────────────────────

# A screen of three lines for the loop's tests: its frame function and its
# key function, each of which writes down that it ran.
_loop_frame() {
  echo "frame ${_UI_COLS}" >> "$TEST_TEMP/loop.log"
  _ui_begin
  _ui_title "A list" "of $LOOP_N rows"
  _ui_blank
  _ui_keys "↑/↓ move" "⏎ save" "q cancel"
}
_loop_key() {
  echo "key $_UI_KEY" >> "$TEST_TEMP/loop.log"
  case "$_UI_KEY" in
    DOWN) LOOP_N=$(( LOOP_N + 1 )) ;;
    ENTER) _UI_ACT=save ;;
    QUIT|ESC) _UI_ACT=cancel ;;
  esac
}

@test "screen kit: the loop draws a frame, reads a key and hands it to the screen until the screen says how it ends" {
  LOOP_N=0
  # What an earlier screen decided is not this one's.
  _UI_ACT=stale
  ui_keys DOWN DOWN ENTER
  _ui_loop _loop_frame _loop_key > "$TEST_TEMP/out"
  assert_equal "$? $_UI_ACT $LOOP_N" "0 save 2"
  run cat "$TEST_TEMP/loop.log"
  assert_output "frame 80
key DOWN
frame 80
key DOWN
frame 80
key ENTER"
  # Three frames were painted, each whole: its title, the erase of what is
  # below and the way back up its two rows.
  run grep -c $'\033\\[J\r\033\\[2A' "$TEST_TEMP/out"
  assert_output 3
  run cat "$TEST_TEMP/out"
  assert_output --partial "of 0 rows"
  assert_output --partial "of 2 rows"
  # q ends it as well and end of the keys is q.
  ui_keys
  _ui_loop _loop_frame _loop_key > /dev/null
  assert_equal "$_UI_ACT" cancel
}

@test "screen kit: the loop ends with status 1 and nothing drawn when the screen cannot build its frame or the frame is taller than the window less one row" {
  LOOP_N=0
  ui_keys DOWN ENTER
  _no_frame() { return 1; }
  run _ui_loop _no_frame _loop_key
  assert_failure 1
  assert_output ""
  # No key was read: there was no frame to press one at.
  run cat "$TEST_TEMP/kp"
  assert_output 0
  # Three lines in a window of three rows: one too many.
  _window 3 80
  run _ui_loop _loop_frame _loop_key
  assert_failure 1
  assert_output ""
  run cat "$TEST_TEMP/kp"
  assert_output 0
  _window 4 80
  run _ui_loop _loop_frame _loop_key
  assert_success
}

@test "screen kit: the loop measures the window again once after the terminal said it was resized and draws the next frame at that size" {
  # No signal says so: the loop reads the window before every frame. The
  # terminal answers 24 by 80, then 30 by 100 after the first key.
  LOOP_N=0
  ui_window "24 80"
  _ui_measure
  ui_keys DOWN ENTER
  eval "_loop_key_plain() $(declare -f _loop_key | sed 1d)"
  _loop_key() { _loop_key_plain; ui_window "30 100"; }
  _ui_loop _loop_frame _loop_key > /dev/null
  run cat "$TEST_TEMP/loop.log"
  assert_output "frame 80
key DOWN
frame 100
key ENTER"
  assert_equal "$_UI_ROWS $_UI_W" "30 99"
  # Asked alone: yes once the window changed, then no until it changes
  # again.
  ui_window "40 120"
  run _ui_resized
  assert_success
  _ui_resized
  assert_equal "$_UI_ROWS $_UI_COLS" "40 120"
  run _ui_resized
  assert_failure 1
}

@test "screen kit: a key function that ends on a failed test does not end the loop" {
  # The last command of a key function is often a test that is false. Under
  # strict mode that must not end the screen.
  _short_key() { [ "$_UI_KEY" = QUIT ] && _UI_ACT=cancel; }
  LOOP_N=0
  ui_keys DOWN DOWN QUIT
  _ui_loop _loop_frame _short_key > /dev/null
  assert_equal "$_UI_ACT" cancel
  run cat "$TEST_TEMP/kp"
  assert_output 3
}

# ── The key reader and the seam every screen's tests use ────────────────────

@test "screen kit: the key reader names every key by its word and reads the end of input as q, never as enter" {
  _one() { _ui_key; echo "$_UI_KEY"; }
  run _one <<< $'\e[A'
  assert_output UP
  run _one <<< $'\e[B'
  assert_output DOWN
  run _one <<< $'\e[C'
  assert_output RIGHT
  run _one <<< $'\e[D'
  assert_output LEFT
  run _one <<< $'\eOA'
  assert_output UP
  run _one <<< $'\eOD'
  assert_output LEFT
  run _one <<< " "
  assert_output SPACE
  run _one <<< ""
  assert_output ENTER
  run _one <<< "q"
  assert_output QUIT
  run _one <<< "Q"
  assert_output QUIT
  run _one <<< "x"
  assert_output OTHER
  run _one <<< $'\e[5~'
  assert_output OTHER
  # Enter saves on most screens, so the end of input must never read as it.
  run _one < /dev/null
  assert_output QUIT
}

@test "screen kit: the key seam of the tests hands out its words in order, then q. It ends a screen that never leaves on q instead of hanging" {
  ui_keys DOWN SPACE ENTER
  _three() { _ui_key; printf '%s ' "$_UI_KEY"; _ui_key; printf '%s ' "$_UI_KEY"; _ui_key; printf '%s ' "$_UI_KEY"; _ui_key; printf '%s' "$_UI_KEY"; }
  run _three
  assert_output "DOWN SPACE ENTER QUIT"
  # The place in the words is a file, so a screen under run and one in the
  # test's own shell read one stream and a test can ask how many were read.
  run cat "$TEST_TEMP/kp"
  assert_output 4
  # A screen that ignores q: it reads its two words, then q twenty times,
  # and is ended with the reason. The loop here stops by itself after a
  # hundred reads, which the old seam would have answered q a hundred times.
  _deaf() {
    local i=0
    while [ "$i" -lt 100 ]; do _ui_key; i=$(( i + 1 )); done
    echo "read $i keys and is still there"
  }
  ui_keys DOWN DOWN
  run _deaf
  assert_failure 97
  assert_output "ui_keys: the screen read 20 keys after its 2 were spent. Each was answered q and it never left. A screen leaves on q."
  run cat "$TEST_TEMP/kp"
  assert_output 22
  # A screen that leaves on the last spare q is no fault.
  _slow() {
    local i=0
    while [ "$i" -lt 22 ]; do _ui_key; i=$(( i + 1 )); done
    echo "left on $_UI_KEY"
  }
  ui_keys DOWN DOWN
  run _slow
  assert_success
  assert_output "left on QUIT"
}

# ── The drain before a key read ─────────────────────────────────────────────
# On a Mac bash takes the terminal out of line mode as a read of one key
# begins by a change that waits for the terminal to read what the screen
# wrote. A Ctrl-C in that wait was ignored. The kit drains the terminal
# itself first, in a child a Ctrl-C ends (_ui_settle, concept/48 3.6). The
# tool is replaced here through the kit's one seam, _UI_SETTLE_TOOL, by
# test/fixtures/drain_stand_in.py, which writes a line for each call: where
# stdin stood, what its descriptor 1 is and the two variables of perl it got.
# What only a Mac's terminal shows, that the real call waits for a frame
# nobody read yet, is the last test of this part.

# The stand-in in $TEST_TEMP/drain, doing what its arguments say (the words
# of drain.mode, one a line).
_drain_stand_in() {                      # [<step>...]
  cp "$PROJECT_ROOT/test/fixtures/drain_stand_in.py" "$TEST_TEMP/drain"
  chmod +x "$TEST_TEMP/drain"
  : > "$TEST_TEMP/drain.mode"
  if [ "$#" -gt 0 ]; then printf '%s\n' "$@" > "$TEST_TEMP/drain.mode"; fi
  rm -f "$TEST_TEMP/drain.log"
}

# The CLI with its strict mode taken out, for a child shell to source.
_drain_cli() {
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$TEST_TEMP/drain-cli.sh"
}

# A walk of keys through the kit's own reader and its own typed field, in a
# child shell under a time limit, since a broken reader can wait for ever.
# On a host whose OSTYPE is <ostype>, with the tool at <tool>, <regions>
# times over: the region of egress opens, the keys of $TEST_TEMP/k1 are read
# through _ui_key until it says QUIT, the keys of $TEST_TEMP/k2 are typed
# into a field. The words of the keys and what the field took go to
# $TEST_TEMP/words, all the screen writes (stdout and stderr) to
# $TEST_TEMP/screen. PERL5OPT and PERL5LIB hold what a person may have set.
_drain_walk() {                          # <ostype> <tool> [<regions>]
  : > "$TEST_TEMP/words"
  _drain_cli
  _portable_timeout 120 env PERL5OPT=-MNoSuchModule PERL5LIB=/nowhere bash -c '
    source "$1"
    OSTYPE="$2"
    _UI_SETTLE_TOOL="$3"
    _term_rows() { echo 24; }
    _term_cols() { echo 80; }
    _ui_terminal() { return 0; }
    _drain_frame() { _ui_begin; _ui_title "A field"; _ui_keys "q cancel"; }
    r=0
    while [ "$r" -lt "$4" ]; do
      r=$(( r + 1 ))
      _ui_can_draw 40 4
      _ui_open egress
      n=0
      while [ "$n" -lt 20 ]; do
        n=$(( n + 1 ))
        _ui_key
        printf "%s\n" "$_UI_KEY" >> "$5/words"
        [ "$_UI_KEY" = QUIT ] && break
      done < "$5/k1"
      rc=0
      _ui_field "Name >" _drain_frame < "$5/k2" || rc=$?
      printf "field %s [%s]\n" "$rc" "$_UI_IN" >> "$5/words"
      _ui_close keep
    done
  ' _ "$TEST_TEMP/drain-cli.sh" "$1" "$2" "${3:-1}" "$TEST_TEMP" > "$TEST_TEMP/screen" 2>&1
}

# Letters, arrows in both spellings, Space, Enter, an arrow with a modifier,
# Esc alone, then the end of input: nine reads of _ui_key, whose first bytes
# stand at 0 1 4 5 8 9 10 16 and 17. Into the field: two letters, an arrow,
# a paste of 50 characters and Enter, 54 reads from 0 to 55. An arrow in a
# field is read whole and dropped.
_drain_keys() {
  printf 'a\e[Ax\eOD \n\e[1;5C\e' > "$TEST_TEMP/k1"
  printf 'ab\e[D%s\n' "$(printf 'p%.0s' $(seq 1 50))" > "$TEST_TEMP/k2"
}

# Where stdin stood at each call, one line: what the stand-in logged.
_drain_at() {
  awk '$1 == "at" { printf "%s%s", (n++ ? " " : ""), $2 } END { print "" }' "$TEST_TEMP/drain.log"
}

@test "screen kit: on a Mac a key read drains the terminal first, once before each key of the reader and of a typed field, never inside a key's sequence" {
  _drain_stand_in
  _drain_keys
  run _drain_walk darwin19 "$TEST_TEMP/drain"
  assert_success
  # Every key was read and named as it is with no drain.
  run cat "$TEST_TEMP/words"
  assert_output "OTHER
UP
OTHER
LEFT
SPACE
ENTER
OTHER
ESC
QUIT
field 0 [ab$(printf 'p%.0s' $(seq 1 50))]"
  # One call before each read, at the first byte of its key: none for the
  # rest of an arrow's sequence and none after a read.
  local want="0 1 4 5 8 9 10 16 17" i=5
  want+=" 0 1 2"
  while [ "$i" -le 55 ]; do want+=" $i"; i=$(( i + 1 )); done
  run _drain_at
  assert_output "$want"
  run grep -c "^at " "$TEST_TEMP/drain.log"
  assert_output 63
  # Each call drains descriptor 1, where the screen writes. PERL5OPT and
  # PERL5LIB are empty for it whatever the person set. Its words are the
  # spelling measured on two Macs.
  run grep -vc "^at [0-9]* out screen PERL5OPT \[\] PERL5LIB \[\] args -mPOSIX -e POSIX::tcdrain(1) or exit 1$" "$TEST_TEMP/drain.log"
  assert_output 0
  # Nothing it writes reaches the screen.
  run grep -c "drain stand-in" "$TEST_TEMP/screen"
  assert_output 0
}

@test "screen kit: on a host that is no Mac no key read starts the drain, nor any process for it" {
  _drain_stand_in
  _drain_keys
  local os
  for os in linux-gnu linux-musl msys cygwin freebsd14.1; do
    run _drain_walk "$os" "$TEST_TEMP/drain"
    assert_success
    run tail -1 "$TEST_TEMP/words"
    assert_output "field 0 [ab$(printf 'p%.0s' $(seq 1 50))]"
    run test -e "$TEST_TEMP/drain.log"
    assert_failure
  done
}

@test "screen kit: on a Mac with no executable tool no key read starts the drain and every key is read as with none" {
  _drain_stand_in
  _drain_keys
  chmod -x "$TEST_TEMP/drain"
  run _drain_walk darwin19 "$TEST_TEMP/drain"
  assert_success
  run head -2 "$TEST_TEMP/words"
  assert_output "OTHER
UP"
  run tail -1 "$TEST_TEMP/words"
  assert_output "field 0 [ab$(printf 'p%.0s' $(seq 1 50))]"
  run _drain_walk darwin19 "$TEST_TEMP/no-such-tool"
  assert_success
  run tail -1 "$TEST_TEMP/words"
  assert_output "field 0 [ab$(printf 'p%.0s' $(seq 1 50))]"
  # In this shell: the decision is made with no command and says no.
  OSTYPE=darwin19
  _UI_SETTLE_TOOL="$TEST_TEMP/drain"
  _ui_settle arm
  assert_equal "$_UI_SETTLE" 0
  chmod +x "$TEST_TEMP/drain"
  _ui_settle arm
  assert_equal "$_UI_SETTLE" 1
  run test -e "$TEST_TEMP/drain.log"
  assert_failure
}

@test "screen kit: a drain that fails is tried once a screen and a drain a signal ended goes on before every key" {
  _drain_keys
  local st
  # A status of its own, the one of perl's die, one of a command that could
  # not run: one call for each of two regions, every key read.
  for st in 1 2 126 255; do
    _drain_stand_in "rc $st"
    run _drain_walk darwin19 "$TEST_TEMP/drain" 2
    assert_success
    run _drain_at
    assert_output "0 0"
    run grep -c "^field 0 " "$TEST_TEMP/words"
    assert_output 2
  done
  # Ended by a signal that is no Ctrl-C: tried again at the next key. bash
  # writes no notice of the death (Terminated, Killed) onto the screen.
  local sig
  for sig in TERM KILL; do
    _drain_stand_in "kill $sig"
    run _drain_walk darwin19 "$TEST_TEMP/drain"
    assert_success
    run grep -c "^at " "$TEST_TEMP/drain.log"
    assert_output 63
    run tail -1 "$TEST_TEMP/words"
    assert_output "field 0 [ab$(printf 'p%.0s' $(seq 1 50))]"
    run grep -c -E "Terminated|Killed" "$TEST_TEMP/screen"
    assert_output 0
  done
}

@test "screen kit: a key read outside a region decides once whether to drain, as the hold of the release news reads its key" {
  _drain_stand_in
  printf 'xy' > "$TEST_TEMP/k1"
  _drain_cli
  run _portable_timeout 60 bash -c '
    source "$1"
    OSTYPE=darwin19
    _UI_SETTLE_TOOL="$2"
    _ui_pause "Press any key." > /dev/null < "$3/k1"
    printf "%s %s\n" "$_UI_KEY" "$_UI_SETTLE"
    _ui_pause "Press any key." > /dev/null < "$3/k1"
    printf "%s %s\n" "$_UI_KEY" "$_UI_SETTLE"
    OSTYPE=linux-gnu
    _ui_pause "Press any key." > /dev/null < /dev/null
    printf "%s %s\n" "$_UI_KEY" "$_UI_SETTLE"
  ' _ "$TEST_TEMP/drain-cli.sh" "$TEST_TEMP/drain" "$TEST_TEMP"
  assert_success
  assert_output "OTHER 1
OTHER 1
QUIT 1"
  run grep -c "^at " "$TEST_TEMP/drain.log"
  assert_output 3
}

# No registry entry: only a Mac can fail this test. On Linux it skips, so a
# mutant of the call could not be caught here and would read MISSED on every
# Linux shard of the registry. The macOS legs of CI run it.
@test "screen kit: on a Mac the real drain waits for a frame nobody has read yet and returns once it is read" {
  case "${OSTYPE:-}" in
    darwin*) ;;
    *) skip "only the terminal of a Mac waits for a frame to be read before a key read" ;;
  esac
  _drain_cli
  run _portable_timeout 60 python3 "$PROJECT_ROOT/test/pty/drainprobe.py" "$TEST_TEMP/drain-cli.sh"
  assert_success
  assert_output "drained after the read: status 0, drain on"
}

# ── Printed lines a page at a time ──────────────────────────────────────────

@test "screen kit: a printed line takes as many rows as the window's width gives it, colour codes not counted" {
  _window 10 20
  _ui_rows_of "exactly twenty chars"
  assert_equal "$_UI_T" 1
  _ui_rows_of "exactly twenty chars."
  assert_equal "$_UI_T" 2
  _ui_rows_of "forty characters make two rows of twenty"
  assert_equal "$_UI_T" 2
  _ui_rows_of "forty-one characters make three rows of 2"
  assert_equal "$_UI_T" 3
  _ui_rows_of ""
  assert_equal "$_UI_T" 1
  # Twenty characters in colour are twenty columns.
  _ui_rows_of $'\033[2mexactly\033[0m \033[38;5;214mtwenty\033[0m chars'
  assert_equal "$_UI_T" 1
}

@test "screen kit: a long text pauses by the rows its lines take on the screen, so a line wider than the window never pushes the head out before the pause" {
  # A window of ten rows and twenty columns: a page is seven rows. Each line
  # here is 45 characters, three rows. Two lines are six rows and a third
  # would make nine, so the pause comes after two lines and not after seven.
  _window 10 20
  local line="a host name of forty-five characters to wrap." text="" i
  assert_equal "${#line}" 45
  for i in 1 2 3 4 5; do text="${text}${text:+$'\n'}$i $line"; done
  _ui_drain() { _UI_DRAIN=0; }
  ui_keys OTHER OTHER OTHER
  run _ui_page "$text"
  assert_success
  local paged="$output"
  run grep -c "a host name" <<< "${paged%%More below*}"
  assert_output 2
  # Five lines, two a page: two pauses and all five lines printed.
  run grep -o "More below: any key goes on, q goes back." <<< "$paged"
  assert_equal "${#lines[@]}" 2
  run grep -c "a host name" <<< "$paged"
  assert_output 5
  # q at a pause goes back with the rest unprinted.
  ui_keys QUIT
  run _ui_page "$text"
  assert_failure
  refute_output --partial "3 a host name"
}

# ── Questions and typed lines ────────────────────────────────────────────────
# Every yes or no question of cleat is asked by _ui_ask and every typed line
# under printed lines by _ui_ask_line. Where a question stands under its
# headline and what the end of input comes to is in terminal_ux.bats. Here:
# the bytes, the one rule for yes, the drain, the fold and the one hint.

# A window of <columns> that a person sits at, for the fold of printed lines:
# stdout counts as a terminal and the terminal tells its size.
_person_at() {
  _is_tty() { return 0; }
  eval "_term_size() { printf '24 $1'; }"
}
# The widest line of stdin by characters, colour codes taken out.
_widest_plain() {
  sed $'s/\033\\[[0-9;]*m//g' | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }'
}

@test "screen kit: one rule for yes in every question: y or yes in any mix of capitals, an empty line where the default is yes. Every other word is a no" {
  local w d
  for d in y n; do
    # Under both defaults. Yes with a capital is what a person types at a
    # question that spells its own Y with one: for a day of 2026-11 it was a
    # no, where the handover and cleat uninstall had taken it.
    for w in y Y yes YES Yes yEs YeS yeS YEs yES; do
      run _ui_ask "$d" "Sure?" <<< "$w"
      assert_success
    done
    # A word that starts with y was a yes in about twenty questions.
    for w in yikes ye yess YESS Ye yy YY "y y" n N no nope x 1 "-" "yes please" "Yes."; do
      run _ui_ask "$d" "Sure?" <<< "$w"
      assert_failure
    done
  done
  # An empty line is the default and nothing else is.
  run _ui_ask y "Sure?" <<< ""
  assert_success
  run _ui_ask n "Sure?" <<< ""
  assert_failure
  # The spaces around an answer are not part of it. A line of spaces is an
  # empty line.
  run _ui_ask n "Sure?" <<< "  yes  "
  assert_success
  run _ui_ask n "Sure?" <<< $'\ty'
  assert_success
  run _ui_ask y "Sure?" <<< "   "
  assert_success
  run _ui_ask n "Sure?" <<< "   "
  assert_failure
  # One line is read and no more: the next one is somebody else's.
  local rest
  rest="$( { _ui_ask n "Sure?" >/dev/null || true; cat; } <<< $'no\nyes' )"
  assert_equal "$rest" "yes"
}

@test "screen kit: a question is four spaces, its words, the bracket of its default and one space, with no newline. A colour by its name works in it" {
  run _ui_ask y "Save?" <<< "y"
  assert_output "    Save? [Y/n] "
  run _ui_ask n "Save?" <<< "y"
  assert_output "    Save? [y/N] "
  # Asked with neither word the default is no, the safe one.
  run _ui_ask "" "Save?" <<< ""
  assert_failure
  assert_output "    Save? [y/N] "
  # Nothing follows the space: the answer is typed on the question's line.
  _ui_ask y "Save?" <<< "y" > "$TEST_TEMP/q"
  run tail -c 6 "$TEST_TEMP/q"
  assert_output "[Y/n] "
  run wc -l < "$TEST_TEMP/q"
  assert_equal "${output// /}" 0
  # Written as echo -e writes it: the colour's name becomes its bytes and a
  # backslash a text was made safe with is one backslash.
  run _ui_ask n "Recreate ${BOLD}box${RESET} now? ${DIM}(a\\\\b)${RESET}" <<< "n"
  assert_output $'    Recreate \033[1mbox\033[0m now? \033[2m(a\\b)\033[0m [y/N] '
}

@test "screen kit: a question and a typed line drop what was typed at a screen that gave way. A question drains where no screen did too, a typed line does not" {
  # P3 of round Q: every question drains before it is drawn (the drain
  # itself does nothing off a terminal, so a piped answer is kept). A typed
  # line drains only after a screen that gave way.
  _ui_drain() { echo drained >> "$TEST_TEMP/drains"; _UI_DRAIN=0; }
  : > "$TEST_TEMP/drains"
  _UI_DRAIN=0
  _ui_ask_line "New name:" <<< "x" >/dev/null
  run cat "$TEST_TEMP/drains"
  assert_output ""
  _ui_ask y "Sure?" <<< "y" >/dev/null
  run cat "$TEST_TEMP/drains"
  assert_output "drained"
  _UI_DRAIN=1
  _ui_ask y "Sure?" <<< "y" >/dev/null
  assert_equal "$_UI_DRAIN" 0
  _ui_ask y "Sure?" <<< "y" >/dev/null
  run grep -c drained "$TEST_TEMP/drains"
  assert_output 3
  _UI_DRAIN=1
  _ui_ask_line "New name:" <<< "x" >/dev/null
  run grep -c drained "$TEST_TEMP/drains"
  assert_output 4
  # The drop comes before the question is on the screen, never after it.
  _ui_drain() { echo "DRAIN"; _UI_DRAIN=0; }
  _UI_DRAIN=1
  run _ui_ask n "Sure?" <<< "n"
  assert_output "DRAIN
    Sure? [y/N] "
  _UI_DRAIN=1
  run _ui_ask_line "New name:" <<< "x"
  assert_output "DRAIN
  New name: "
}

@test "screen kit: a question wider than the window is folded at its spaces for a person at a window, every row at four spaces. A pipe gets it on one line" {
  local q="Refresh the image now? ${DIM}(downloads the prebuilt v1.5.4, or builds it locally; recreates this project's container, discarding its writable layer)${RESET}"
  # No terminal: one line, whatever its width.
  run _ui_ask y "$q" <<< "n"
  assert_equal "${#lines[@]}" 1
  # A terminal that did not tell its size: one line too.
  _is_tty() { return 0; }
  _term_size() { :; }
  run _ui_ask y "$q" <<< "n"
  assert_equal "${#lines[@]}" 1
  local whole="$output"
  # A person at 60 columns: no row reaches the last column, each starts at
  # four spaces and the words are the question's, in their order.
  _person_at 60
  run _ui_ask y "$q" <<< "n"
  local folded="$output"
  assert_line --index 0 $'    Refresh the image now? \033[2m(downloads the prebuilt v1.5.4,'
  assert_line --index 1 "    or builds it locally; recreates this project's"
  assert_line --index 2 $'    container, discarding its writable layer)\033[0m [Y/n] '
  assert_equal "${#lines[@]}" 3
  run _widest_plain <<< "$folded"
  assert [ "$output" -le 59 ]
  run grep -vc '^    [^ ]' <<< "$folded"
  assert_output 0
  run tr -s '\n ' '  ' <<< "$folded"
  local joined="${output% }"
  run tr -s ' ' <<< "$whole"
  assert_equal "$joined " "$output"
  # The bracket and its space end the last row.
  assert_equal "${folded: -6}" "[Y/n] "
  # A question that fits is not touched.
  run _ui_ask n "Delete it?" <<< "n"
  assert_output "    Delete it? [y/N] "
}

@test "screen kit: the fold of a question keeps room on its last row for the space after the bracket and an answer of three columns" {
  # Until 2026-11 the fold counted the question alone. A question whose row
  # ended in the last column but one was left whole, the space written after
  # the bracket took the last column and the answer began on the next row.
  # cleat config --project showed it in a window of 62 columns, where Create
  # .cleat.env in <path>? [Y/n] was 61 wide. A window of 40 columns here:
  # nothing is written in column 40, so a row may end in column 39.
  _person_at 40
  # 25 characters: four spaces, the question, a space and the bracket end in
  # column 35. The space and yes end in column 39. Whole.
  local q25="aaaa bbbb cccc dddd eeeee"
  assert_equal "${#q25}" 25
  run _ui_ask n "$q25" <<< "n"
  assert_output "    aaaa bbbb cccc dddd eeeee [y/N] "
  # One character more and yes would end in the last column: the bracket
  # goes to a row of its own, at the same four spaces.
  run _ui_ask n "${q25}e" <<< "n"
  assert_output "    aaaa bbbb cccc dddd eeeeee
    [y/N] "
  run _ui_ask y "${q25}e" <<< "n"
  assert_output "    aaaa bbbb cccc dddd eeeeee
    [Y/n] "
  # Up to the 29 characters that fitted the window without the room.
  run _ui_ask n "${q25}eeee" <<< "n"
  assert_output "    aaaa bbbb cccc dddd eeeeeeeee
    [y/N] "
  # The room stands behind the last word alone. A row above the last one
  # still reaches column 39, as a row of any printed line does.
  run _ui_ask n "aaaaaa bbbbbb cccccc dddddd eeeeeee gg hh" <<< "n"
  assert_output "    aaaaaa bbbbbb cccccc dddddd eeeeeee
    gg hh [y/N] "
  # A question that is folded anyway keeps the room on its last row too.
  # Here the bracket would have ended in column 37.
  run _ui_ask n "aaaaaa bbbbbb cccccc dddddd eeeeeee gg hh iiiiiiiiii jjjjjjjjjj" <<< "n"
  assert_output "    aaaaaa bbbbbb cccccc dddddd eeeeeee
    gg hh iiiiiiiiii jjjjjjjjjj
    [y/N] "
  # The room is the room of a text's last line. A line above it is a
  # printed line and may be 39 columns wide.
  local l39="  aaaaaa bbbbbb cccccc dddddd eeeeeeeee"
  assert_equal "${#l39}" 39
  _ui_refold "$l39"$'\n'"  short" 4
  assert_equal "$_UI_T" "$l39"$'\n'"  short"
  # With no room asked a last line of 39 columns is whole as well, which is
  # what every printed line gets.
  _ui_refold "$l39"
  assert_equal "$_UI_T" "$l39"
  _ui_refold "$l39" 4
  assert_equal "$_UI_T" "  aaaaaa bbbbbb cccccc dddddd"$'\n'"  eeeeeeeee"
  # Where nobody sits at a window the question is one line, as before.
  _is_tty() { return 1; }
  run _ui_ask n "${q25}eeee" <<< "n"
  assert_output "    aaaa bbbb cccc dddd eeeeeeeee [y/N] "
}

@test "screen kit: a typed line is two spaces, its label and one space. What is typed comes back without the spaces around it and the end of input is no line" {
  run _ui_ask_line "New name:" <<< "work"
  assert_success
  assert_output "  New name: "
  run _ui_ask_line ">" <<< "done"
  assert_output "  > "
  _ui_ask_line "New name:" <<< "  two words  " >/dev/null
  assert_equal "$_UI_IN" "two words"
  # A backslash is a backslash.
  _ui_ask_line "New name:" <<< 'a\b' >/dev/null
  assert_equal "$_UI_IN" 'a\b'
  # An empty line is an answer: rc 0 with nothing in it.
  _UI_IN=before
  run _ui_ask_line "New name:" <<< ""
  assert_success
  _ui_ask_line "New name:" <<< "" >/dev/null
  assert_equal "$_UI_IN" ""
  # The end of input is not: rc 1 and nothing taken, half a line included.
  _UI_IN=before
  run _ui_ask_line "New name:" < /dev/null
  assert_failure
  _ui_ask_line "New name:" < /dev/null >/dev/null || true
  assert_equal "$_UI_IN" ""
  _ui_ask_line "Type 'nuke' to confirm:" < <(printf 'nuke') >/dev/null || true
  assert_equal "$_UI_IN" ""
  run _ui_ask_line "Type 'nuke' to confirm:" < <(printf 'nuke')
  assert_failure
}

@test "screen kit: one line says how to answer yes where nobody can be asked, after what was kept when the caller says it" {
  run _ui_ask_hint
  assert_output $'    \033[2mRun it again with \033[1m--yes\033[0m\033[2m to answer yes.\033[0m'
  run _ui_ask_hint "Nothing was deleted."
  assert_output $'    \033[2mNothing was deleted. Run it again with \033[1m--yes\033[0m\033[2m to answer yes.\033[0m'
}

@test "screen kit: a printed line is folded at its spaces for a person at a window, under its own words. Colour codes take no column and a pipe gets the line whole" {
  local long="    ${DIM}1-64 characters, printable ASCII, no quotes or backslashes, no leading or trailing space.${RESET}"
  # No terminal, then a terminal that did not tell its size: as it is.
  run _ui_say echo -e "$long"
  assert_equal "${#lines[@]}" 1
  local whole="$output"
  _is_tty() { return 0; }
  _term_size() { :; }
  run _ui_say echo -e "$long"
  assert_output "$whole"
  # A terminal that told its size and a stdout that is none (cleat > file).
  _person_at 80
  _is_tty() { return 1; }
  run _ui_say echo -e "$long"
  assert_output "$whole"
  # A person at 80 columns: two rows, the second under the first's words.
  _person_at 80
  run _ui_say echo -e "$long"
  assert_line --index 0 $'    \033[2m1-64 characters, printable ASCII, no quotes or backslashes, no leading or'
  assert_line --index 1 $'    trailing space.\033[0m'
  assert_equal "${#lines[@]}" 2
  # A line of a printer with a mark goes on under its text, not its mark.
  run _ui_say info "Your shared login is not a stored account, so there is nothing to rename or remove."
  assert_line --index 0 $'  \033[0;34m▸\033[0m Your shared login is not a stored account, so there is nothing to rename or'
  assert_line --index 1 "    remove."
  run _ui_say warn "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen"
  # A warning is amber from its mark to its end, its folded rows too: the
  # colour holds across the break the fold puts in.
  assert_line --index 0 $'  \033[38;5;214m! one two three four five six seven eight nine ten eleven twelve thirteen'
  assert_line --index 1 $'    fourteen fifteen sixteen\033[0m'
  # A line that ends in the last column but one is whole and one character
  # more folds it. The codes around its words take no column.
  local w79 w80
  printf -v w79 '%*s' 71 ""
  w79="    ${BOLD}a${RESET} ${w79// /b} c"
  _ui_plain "$(echo -e "$w79")"
  assert_equal "${#_UI_T}" 79
  run _ui_say echo -e "$w79"
  assert_equal "${#lines[@]}" 1
  w80="${w79}c"
  run _ui_say echo -e "$w80"
  assert_equal "${#lines[@]}" 2
  assert_line --index 1 "    cc"
  # A word longer than a row stays whole and no row is left empty for it.
  printf -v w80 '%*s' 90 ""
  run _ui_say echo -e "    see ${w80// /x} there"
  assert_equal "${#lines[@]}" 3
  assert_line --index 0 "    see"
  assert_line --index 2 "    there"
  # A line that begins with such a word has no row of spaces before it.
  run _ui_say echo -e "    ${w80// /x} there"
  assert_equal "${#lines[@]}" 2
  assert_line --index 1 "    there"
  # Several lines: each is folded by itself and a short one is not touched.
  run _ui_say printf '%s\n' "  short" "    a line of many words that goes on and on until it has passed the edge of a window of eighty columns" "  last"
  assert_line --index 0 "  short"
  assert_line --index 3 "  last"
  assert_equal "${#lines[@]}" 4
  run _widest_plain <<< "$output"
  assert [ "$output" -le 79 ]
  # A narrow window folds at twenty columns at the least.
  _person_at 8
  run _ui_say echo "one two three four five six seven eight"
  assert_line --index 0 "one two three four"
}

# Round L (B-26, QL-4): after an Enter on an empty line the kit writes the
# default word after the bracket, so the answer stays on the screen. One
# row up, a carriage return, the bracket's row written again, a space, the
# word, a newline. Only for a person at a terminal on
# stdin and stdout, never while the kit's echo is off.
_asker_at() {                            # <columns>
  _person_at "$1"
  _ui_terminal() { return 0; }
}

@test "screen kit: an Enter on an empty line writes the default word after the bracket, the row written again after a move up" {
  _asker_at 80
  run _ui_ask y "Save?" <<< ""
  assert_success
  assert_output $'    Save? [Y/n] \033[1A\r    Save? [Y/n] yes'
  run _ui_ask n "Save?" <<< ""
  assert_failure
  assert_output $'    Save? [y/N] \033[1A\r    Save? [y/N] no'
  # The row is written again as it was, its colours too.
  run _ui_ask n "Recreate ${BOLD}box${RESET} now?" <<< ""
  assert_output $'    Recreate \033[1mbox\033[0m now? [y/N] \033[1A\r    Recreate \033[1mbox\033[0m now? [y/N] no'
  # A colour an earlier row of a folded question left on is put back first.
  _asker_at 60
  run _ui_ask y "Refresh the image now? ${DIM}(downloads the prebuilt v1.5.4, or builds it locally; recreates this project's container, discarding its writable layer)${RESET}" <<< ""
  assert_line --index 2 $'    container, discarding its writable layer)\033[0m [Y/n] \033[1A\r\033[2m    container, discarding its writable layer)\033[0m [Y/n] yes'
}

@test "screen kit: a typed answer is left as typed and nothing is written off a terminal or with the echo off" {
  _asker_at 80
  run _ui_ask y "Save?" <<< "y"
  assert_output "    Save? [Y/n] "
  run _ui_ask y "Save?" <<< "no"
  assert_output "    Save? [Y/n] "
  # Not a person on stdin and stdout.
  _ui_terminal() { return 1; }
  run _ui_ask y "Save?" <<< ""
  assert_success
  assert_output "    Save? [Y/n] "
  # The kit's echo is off: the Enter was not echoed, so no row to go up.
  _ui_terminal() { return 0; }
  _UI_ECHO_OFF=1
  _restore_terminal() { return 0; }
  run _ui_ask n "Save?" <<< ""
  assert_output "    Save? [y/N] "
}

@test "screen kit: the default word stands after the bracket on the last row of a folded question and a window too small for it gets nothing" {
  # 40 columns: the bracket goes to a row of its own, four spaces in.
  _asker_at 40
  run _ui_ask n "aaaa bbbb cccc dddd eeeeee" <<< ""
  assert_output $'    aaaa bbbb cccc dddd eeeeee\n    [y/N] \033[1A\r    [y/N] no'
  # A window narrower than the row of the bracket and the word: nothing.
  _asker_at 14
  run _ui_ask y "Sure?" <<< ""
  assert_success
  refute_output --partial $'\033[1A'
}
