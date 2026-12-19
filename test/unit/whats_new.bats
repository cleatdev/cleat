#!/usr/bin/env bats
# ── _maybe_show_release_highlight (bounded on-start release highlight) ─────────
#
# A TTY-only note shown for the first RELEASE_HIGHLIGHT_MAX_SHOWS launches that
# see a piece of news (RELEASE_HIGHLIGHT_NEWS_ID), then quiet for that news.
# Bounded repetition, not once and not forever: people miss a one-time note,
# but a forever-repeating one trains the eye to skip the startup block (where
# the actionable drift/update/security notices also live). It never touches
# the network. State is "<news id> <count>" in $LAST_SEEN_VERSION_FILE. A new
# version of the CLI with the same news shows nothing to a user who is done.
# _is_tty is false under bats (output is captured), so tests that exercise the
# visible path force it true.
load "../setup"
setup() {
  _common_setup
  use_docker_stub
  source_cli
  REPO_DIR="$TEST_TEMP"
  LAST_SEEN_VERSION_FILE="$TEST_TEMP/.last_seen_version"
  # The shipped copy is written for the current VERSION; keep them in sync so the
  # visible-path tests fire. The stale-guard test overrides this to a mismatch.
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  # Pin the cap so these tests don't drift if the shipped default changes.
  RELEASE_HIGHLIGHT_MAX_SHOWS=3
}
teardown() { _common_teardown; }

@test "whats-new: shows on a fresh install (no state file), recording count 1" {
  _is_tty() { return 0; }
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v1.7.0"
  # "cleat open" carries the cyan accent and each command its bold, all
  # asserted with their colour bytes, so a plain copy of the words fails.
  assert_output --partial "$(printf '%b' "${CYAN}cleat open${RESET}.")"
  assert_output --partial "$(printf '%b' "    ${DIM}See the app a box built: ${RESET}${BOLD}cleat open 3000${RESET}${DIM} puts it in your browser.${RESET}")"
  assert_output --partial "$(printf '%b' "    ${DIM}Since v1.6.0: egress control, the hosts a box may reach: ${RESET}${BOLD}cleat egress${RESET}")"
  # The three dim lines of the v1.5.0 copy are gone. A copy that brings one back fails.
  refute_output --partial "conversations one at a time"
  refute_output --partial "Pin a box to a named Claude login"
  refute_output --partial "Out of usage mid-run?"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

@test "whats-new: copy carries the version-anchored changelog link" {
  _is_tty() { return 0; }
  run _maybe_show_release_highlight
  assert_success
  # Anchored to this release's section (#v1.7.0), not the bare changelog page:
  # the /changelog page IDs each release by its version.
  assert_output --partial "cleat.sh/changelog#v1.7.0"
}

@test "whats-new: the changelog link is a clickable OSC 8 hyperlink in supporting terminals" {
  _is_tty() { return 0; }
  _supports_osc8() { return 0; }   # e.g. iTerm2 / VS Code / WezTerm
  run _maybe_show_release_highlight
  assert_success
  # OSC 8 link target is the full https URL and its visible label the short form,
  # both on this release's anchor.
  assert_output --partial "$(printf '\033]8;;https://cleat.sh/changelog#v1.7.0\033\\cleat.sh/changelog#v1.7.0\033]8;;\033\\')"
}

@test "whats-new: the changelog link sits on its own line, not crammed onto the prose" {
  # The link gets its own labelled "Changelog:" line below the news, so it stays
  # scannable and the URL is unmistakable. Falsify a run-on layout: the changelog
  # line must not also carry the headline or a support-prose sentence.
  _is_tty() { return 0; }
  local out cl_line; out="$(_maybe_show_release_highlight)"
  cl_line="$(printf '%s\n' "$out" | grep -F 'cleat.sh/changelog')"
  printf '%s' "$cl_line" | grep -qF "New in v1.7.0" \
    && { echo "changelog crammed onto the headline line"; return 1; } || true
  printf '%s' "$cl_line" | grep -qF "See the app" \
    && { echo "changelog crammed onto a support line"; return 1; } || true
  printf '%s' "$cl_line" | grep -qF "Since v1.6.0" \
    && { echo "changelog crammed onto a support line"; return 1; } || true
}

@test "whats-new: no printed line of the highlight is wider than 76 columns" {
  _is_tty() { return 0; }
  _supports_osc8() { return 1; }   # the long form: the bare URL is printed
  local out line plain widest=0
  out="$(_maybe_show_release_highlight)"
  while IFS= read -r line; do
    # Colour codes take no column. The one glyph (the info arrow) takes one.
    plain="$(printf '%s' "$line" | sed $'s/\033\\[[0-9;]*m//g')"
    plain="${plain//▸/x}"
    if (( ${#plain} > widest )); then widest=${#plain}; fi
  done <<< "$out"
  # The headline alone is 34 columns, so a narrower widest means nothing printed.
  run echo "$widest"
  assert_output --regexp '^(3[4-9]|[4-6][0-9]|7[0-6])$'
}

@test "whats-new: a trailing blank separates the highlight from the bring-up block" {
  _is_tty() { return 0; }
  # The highlight owns its own separation from the bring-up that follows, so the
  # bring-up needs no leading blank of its own. Append a sentinel: $(...) strips
  # only the FINAL newline, so the trailing `echo ""` survives as an empty line
  # immediately before SENTINEL. Dropping it makes the 'changelog' line sit right
  # against SENTINEL (falsifiable).
  local out
  out="$( { _maybe_show_release_highlight; printf 'SENTINEL\n'; } )"
  local cls
  cls="$(printf '%s\n' "$out" | awk '
    /^SENTINEL$/ { print (p ~ /^[[:space:]]*$/ ? "BLANK" : "NOTBLANK"); f=1; exit }
    { p=$0 }
    END { if (!f) print "NOTFOUND" }
  ')"
  run echo "$cls"
  assert_output "BLANK"
}

@test "whats-new: opens its own blank line above the news when nothing preceded it" {
  # The bug (v0.16.1): the news leaned on the Docker pressure advisory's trailing
  # blank for separation. When that advisory was silent OR its fix block was gated
  # out, the "New in …" line sat flush against whatever was above it (the shell
  # prompt, or a warning). With no preceding on-start notice (_ONSTART_GAP_OPEN
  # unset/0) the highlight must open the gap itself.
  _is_tty() { return 0; }
  _ONSTART_GAP_OPEN=0
  local out; out="$( { printf 'TOP\n'; _maybe_show_release_highlight; } )"
  printf '%s\n' "$out" | awk '
    /New in v/ { print (prev ~ /^[[:space:]]*$/ ? "BLANK" : "FLUSH"); f=1; exit }
    { prev=$0 } END { if (!f) print "NOTFOUND" }' > "$TEST_TEMP/lead.txt"
  run cat "$TEST_TEMP/lead.txt"
  assert_output "BLANK"
}

@test "whats-new: does NOT add a second blank when an on-start notice already opened the gap" {
  # The flip side: when a preceding notice (the Docker pressure block) already
  # printed its own trailing blank it sets _ONSTART_GAP_OPEN=1, and the highlight
  # must NOT add a second: exactly one blank above the news, never two.
  _is_tty() { return 0; }
  _ONSTART_GAP_OPEN=1
  # PREV, one blank (the notice's), then the highlight.
  local out; out="$( { printf 'PREV\n'; printf '\n'; _maybe_show_release_highlight; } )"
  printf '%s\n' "$out" | awk '
    /New in v/ { print (prev2 ~ /^[[:space:]]*$/ ? "DOUBLE" : "SINGLE"); f=1; exit }
    { prev2=prev; prev=$0 } END { if (!f) print "NOTFOUND" }' > "$TEST_TEMP/dbl.txt"
  run cat "$TEST_TEMP/dbl.txt"
  assert_output "SINGLE"
}

@test "whats-new: firing the highlight opens the gap so the next on-start line doesn't double the blank" {
  # The highlight owns a trailing blank, so it must flag _ONSTART_GAP_OPEN like the
  # pressure block does. Without it, a post-upgrade start with a well-sized VM
  # (pressure check silent) doubled the blank before the "Docker tuned"/swap line.
  # Call directly (not `run`) so the global mutation is observable in this shell.
  _is_tty() { return 0; }
  _ONSTART_GAP_OPEN=0
  _maybe_show_release_highlight >/dev/null
  [ "$_ONSTART_GAP_OPEN" = "1" ]
}

@test "whats-new: a silent highlight does NOT open the gap" {
  # If the highlight printed nothing (cap reached), it must not claim a gap it
  # never opened, or the next line would skip a leading blank it actually needs.
  _is_tty() { return 0; }
  echo "$RELEASE_HIGHLIGHT_NEWS_ID $RELEASE_HIGHLIGHT_MAX_SHOWS" > "$LAST_SEEN_VERSION_FILE"
  _ONSTART_GAP_OPEN=0
  _maybe_show_release_highlight >/dev/null
  [ "$_ONSTART_GAP_OPEN" = "0" ]
}

@test "whats-new: exactly one blank separates a real preceding pressure advisory from the news" {
  # End-to-end of the on-start sequence: an undersized-VM advisory, then the
  # highlight: the two functions wired as main() calls them. The advisory's
  # trailing blank + the gap flag must yield ONE blank above "New in", not zero
  # (flush) and not two (double). This is the user-visible bug from img.png.
  _is_tty() { return 0; }
  _cleat_prunable_stats() { printf '0\t0'; }
  _docker_vm_memory() { echo "8589934592"; }            # 8 GiB VM (undersized)
  _host_total_memory() { echo "34359738368"; }          # 32 GiB host
  _running_memory_limits_sum() { echo "0"; }
  _is_docker_desktop() { return 0; }
  PRESSURE_CHECK_FILE="$TEST_TEMP/pressure_check"
  local out; out="$( { _maybe_check_docker_pressure; _maybe_show_release_highlight; } )"
  printf '%s\n' "$out" | awk '
    /New in v/ {
      print (prev  ~ /^[[:space:]]*$/ ? "ONE_BLANK" : "FLUSH")
      print (prev2 ~ /^[[:space:]]*$/ ? "DOUBLE" : "SINGLE")
      f=1; exit
    }
    { prev2=prev; prev=$0 } END { if (!f) print "NOTFOUND" }' > "$TEST_TEMP/sep.txt"
  run cat "$TEST_TEMP/sep.txt"
  assert_line "ONE_BLANK"
  assert_line "SINGLE"
}

@test "whats-new: shows the first 3 launches, then goes silent" {
  _is_tty() { return 0; }
  local i
  for i in 1 2 3; do
    run _maybe_show_release_highlight
    assert_success
    assert_output --partial "New in v"
  done
  # 4th launch: cap reached → silent, count pinned at the cap.
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
}

@test "whats-new: increments the shown count on each visible launch" {
  _is_tty() { return 0; }
  _maybe_show_release_highlight >/dev/null
  run cat "$LAST_SEEN_VERSION_FILE"; assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
  _maybe_show_release_highlight >/dev/null
  run cat "$LAST_SEEN_VERSION_FILE"; assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 2"
}

@test "whats-new: silent once the cap is already recorded" {
  _is_tty() { return 0; }
  echo "$RELEASE_HIGHLIGHT_NEWS_ID $RELEASE_HIGHLIGHT_MAX_SHOWS" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}

@test "whats-new: a state of an older version starts a fresh count for this news" {
  _is_tty() { return 0; }
  echo "0.0.1 9" > "$LAST_SEEN_VERSION_FILE"   # different version, well past the cap
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

@test "whats-new: STALE GUARD, silent when highlight copy is for another version" {
  _is_tty() { return 0; }
  RELEASE_HIGHLIGHT_VERSION="0.0.0"   # copy not refreshed for this VERSION
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
  # Must NOT record anything: a future matching release still shows.
  [[ ! -f "$LAST_SEEN_VERSION_FILE" ]]  || return 1
}

@test "whats-new: silent on a non-interactive (non-TTY) run" {
  # Do NOT override _is_tty, under bats it is false. Scripts/pipes see nothing.
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
  [[ ! -f "$LAST_SEEN_VERSION_FILE" ]]  || return 1
}

@test "whats-new: self-heals a corrupted state file" {
  _is_tty() { return 0; }
  printf 'garbage\nlines\n' > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v"
  # Rewrites it cleanly as a fresh count.
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

@test "whats-new: never reads stdin (would block on a real TTY)" {
  _is_tty() { return 0; }
  # Feed a sentinel on stdin; a non-blocking function must leave it unconsumed.
  # An accidental `read` would swallow SENTINEL and this would fail, falsifiable,
  # unlike asserting on a "[Y/n]" string the function can never emit.
  local rest=""
  { _maybe_show_release_highlight >/dev/null; rest=$(cat); } <<< "SENTINEL"
  assert_equal "$rest" "SENTINEL"
}

@test "whats-new: records the bumped count BEFORE printing (Ctrl-C / under-count safe)" {
  _is_tty() { return 0; }
  # Stub the first visible line to assert the state file ALREADY holds the bumped
  # count when output begins. Moving the write after the print (a plausible
  # refactor) makes this fail, pinning the "record before print" invariant.
  info() { [[ "$(cat "$LAST_SEEN_VERSION_FILE" 2>/dev/null)" == "$RELEASE_HIGHLIGHT_NEWS_ID 1" ]] || echo "ORDER_VIOLATION"; }
  run _maybe_show_release_highlight
  assert_success
  refute_output --partial "ORDER_VIOLATION"
}

@test "whats-new: silent (no permanent nag) when the state can't be persisted" {
  if [ "$(id -u)" -eq 0 ]; then skip "root bypasses the read-only-dir denial, so the write succeeds (WSL2 CI runs as root)"; fi
  _is_tty() { return 0; }
  # Read-only install dir: the bumped count can't be written, so it must NOT
  # print: otherwise the note would re-show on every single launch.
  echo "0.0.1 0" > "$LAST_SEEN_VERSION_FILE"   # stale, older version
  chmod 0444 "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  chmod 0644 "$LAST_SEEN_VERSION_FILE" 2>/dev/null || true
  assert_success
  assert_output ""
}

@test "whats-new: parses \$1 as version and \$2 as count (trailing tokens ignored)" {
  _is_tty() { return 0; }
  # A count below the cap with trailing junk must still show and bump correctly.
  # Mutating `print \$2+0` → `print \$0` would mis-read the count and break this.
  printf '%s 1 extra trailing tokens\n' "$RELEASE_HIGHLIGHT_NEWS_ID" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 2"
}

@test "whats-new: a non-numeric count is treated as zero (shows, records 1)" {
  _is_tty() { return 0; }
  printf '%s xyz\n' "$RELEASE_HIGHLIGHT_NEWS_ID" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

# ── The count per piece of news (2026-12-09) ─────────────────────────────────
# The state names the news, not the version of the CLI. A release with no new
# news keeps RELEASE_HIGHLIGHT_NEWS_ID, so its version bump shows nothing to a
# user who saw the news three times. A state v1.6.0 wrote named its version,
# which is the id of its news, so it reads as it stands.

@test "whats-new: the id of the news is the number its first line says" {
  _is_tty() { return 0; }
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v${RELEASE_HIGHLIGHT_NEWS_ID}$(printf '%b' "${RESET}")."
}

@test "whats-new: a version bump with the same news shows nothing to a user who saw it three times" {
  _is_tty() { return 0; }
  VERSION="9.9.1"
  RELEASE_HIGHLIGHT_VERSION="9.9.1"
  echo "$RELEASE_HIGHLIGHT_NEWS_ID 3" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
}

@test "whats-new: a version bump with the same news goes on with the count a user had" {
  _is_tty() { return 0; }
  VERSION="9.9.1"
  RELEASE_HIGHLIGHT_VERSION="9.9.1"
  echo "$RELEASE_HIGHLIGHT_NEWS_ID 1" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 2"
  run _maybe_show_release_highlight
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  run _maybe_show_release_highlight
  assert_output ""
}

@test "whats-new: the states v1.6.0 wrote read as they stand" {
  _is_tty() { return 0; }
  RELEASE_HIGHLIGHT_NEWS_ID="1.6.0"
  VERSION="9.9.1"
  RELEASE_HIGHLIGHT_VERSION="9.9.1"
  # Seen three times under v1.6.0: nothing after the update.
  echo "1.6.0 3" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_output ""
  # Seen once under v1.6.0: the second showing now.
  echo "1.6.0 1" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "1.6.0 2"
  # A state of an older version: a fresh count of three.
  echo "1.5.4 3" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "1.6.0 1"
}

# The news of v1.7.0 is new news (R44): a user who saw the news of v1.6.0
# three times sees it, three times, the first held for a key.
@test "whats-new: a user who saw the news of v1.6.0 three times sees the news of v1.7.0" {
  _is_tty() { return 0; }
  echo "1.6.0 3" > "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  assert_success
  assert_output --partial "New in v1.7.0"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "1.7.0 1"
}

@test "whats-new: new news starts the count again for a user who saw the old news three times" {
  _is_tty() { return 0; }
  echo "$RELEASE_HIGHLIGHT_NEWS_ID 3" > "$LAST_SEEN_VERSION_FILE"
  RELEASE_HIGHLIGHT_NEWS_ID="9.9.0"
  run _maybe_show_release_highlight
  assert_output --partial "New in v"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "9.9.0 1"
}

@test "whats-new: the gate not equal to VERSION shows nothing to a user with showings left" {
  _is_tty() { return 0; }
  echo "$RELEASE_HIGHLIGHT_NEWS_ID 1" > "$LAST_SEEN_VERSION_FILE"
  RELEASE_HIGHLIGHT_VERSION="0.0.0"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

@test "whats-new: a state nobody can read or write stays silent" {
  if [ "$(id -u)" -eq 0 ]; then skip "root reads and writes a file of mode 000, so the state is no fact of this host"; fi
  _is_tty() { return 0; }
  echo "$RELEASE_HIGHLIGHT_NEWS_ID 1" > "$LAST_SEEN_VERSION_FILE"
  chmod 000 "$LAST_SEEN_VERSION_FILE"
  run _maybe_show_release_highlight
  chmod 0644 "$LAST_SEEN_VERSION_FILE"
  assert_success
  assert_output ""
}

# ── The first showing holds for one key (2026-12-09) ─────────────────────────
# Claude Code draws on the alternate screen from its first moment, so a note
# that never waited was covered at once. The first showing of a piece of news
# now waits for one key through the kit's pause. The second and the third pass.
# One hold a launch: where the Docker gate holds the same launch its hold
# serves both. The keys come through the seam of the kit's tests (ui_keys),
# which counts every key read in $TEST_TEMP/kp.

# The on-start steps of main from the news to the gate, in main's order.
_news_launch() {
  _maybe_show_release_highlight
  _maybe_announce_docker_ready
  _maybe_hold_release_news
  _maybe_gate_on_docker_config
}

# A person at a terminal. What the pause drops first is noted, not read.
_news_at_terminal() {
  _is_tty() { return 0; }
  _is_interactive() { return 0; }
  _ui_drain() { _UI_DRAIN=0; echo drained >> "$TEST_TEMP/drains"; }
  _docker_vm_memory() { echo ""; }
}

@test "whats-new hold: the first showing waits for one key, the second and the third do not" {
  _news_at_terminal
  ui_keys SPACE SPACE SPACE
  _news_launch > "$TEST_TEMP/one.txt" <<< ""
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  run grep -c "Press any key to go on." "$TEST_TEMP/one.txt"
  assert_output "1"
  _news_launch > "$TEST_TEMP/two.txt" <<< ""
  run grep -c "New in v" "$TEST_TEMP/two.txt"
  assert_output "1"
  run grep -c "Press any key" "$TEST_TEMP/two.txt"
  assert_output "0"
  _news_launch > "$TEST_TEMP/three.txt" <<< ""
  run grep -c "New in v" "$TEST_TEMP/three.txt"
  assert_output "1"
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  _news_launch > "$TEST_TEMP/four.txt" <<< ""
  run cat "$TEST_TEMP/four.txt"
  assert_output ""
  run cat "$TEST_TEMP/kp"
  assert_output "1"
}

@test "whats-new hold: the hold stands under the news and drops what was typed before it" {
  _news_at_terminal
  ui_keys SPACE
  _news_launch > "$TEST_TEMP/out.txt" <<< ""
  run awk '/Changelog:/ { c = NR } /Press any key to go on\./ { p = NR } END { print (c && p > c) ? "UNDER" : "NOT UNDER" }' "$TEST_TEMP/out.txt"
  assert_output "UNDER"
  run cat "$TEST_TEMP/drains"
  assert_output "drained"
}

@test "whats-new hold: no hold where the Docker gate holds an undersized VM and the launch takes one key" {
  _news_at_terminal
  _cleat_prunable_stats() { printf '0\t0'; }
  _docker_vm_memory() { echo "8589934592"; }      # 8 GiB VM (undersized)
  _host_total_memory() { echo "34359738368"; }    # 32 GiB host
  _running_memory_limits_sum() { echo "0"; }
  _is_docker_desktop() { return 0; }
  _is_wsl() { return 1; }
  ui_keys SPACE
  local rest=""
  { _maybe_check_docker_pressure; _news_launch; rest="$(cat)"; } > "$TEST_TEMP/out.txt" <<< $'\nLEFT'
  run cat "$TEST_TEMP/kp"
  assert_output "0"
  assert_equal "$rest" "LEFT"
  run grep -c "Docker is not tuned for Cleat" "$TEST_TEMP/out.txt"
  assert_output "1"
  run grep -c "New in v" "$TEST_TEMP/out.txt"
  assert_output "1"
  run grep -c "Press any key to go on." "$TEST_TEMP/out.txt"
  assert_output "0"
}

@test "whats-new hold: no hold where the Docker gate holds a low swap armed after the news" {
  _news_at_terminal
  _cleat_prunable_stats() { printf '0\t0'; }
  _docker_vm_memory() { echo "17179869184"; }     # 16 GiB VM (memory fine)
  _host_total_memory() { echo "34359738368"; }
  _running_memory_limits_sum() { echo "0"; }
  _docker_vm_swap_bytes() { echo "1073741824"; }  # 1 GiB swap (low)
  _docker_pool_is_vm() { return 0; }
  _is_docker_desktop() { return 0; }
  _is_wsl() { return 1; }
  ui_keys SPACE
  local rest=""
  { _maybe_check_docker_pressure; _news_launch; rest="$(cat)"; } > "$TEST_TEMP/out.txt" <<< $'\nLEFT'
  run cat "$TEST_TEMP/kp"
  assert_output "0"
  assert_equal "$rest" "LEFT"
  run grep -c "Docker is not tuned for Cleat" "$TEST_TEMP/out.txt"
  assert_output "1"
  run grep -c "Press any key to go on." "$TEST_TEMP/out.txt"
  assert_output "0"
}

@test "whats-new hold: the news holds by itself where the Docker gate is turned off or stands aside" {
  _news_at_terminal
  _cleat_prunable_stats() { printf '0\t0'; }
  _docker_vm_memory() { echo "8589934592"; }
  _host_total_memory() { echo "34359738368"; }
  _running_memory_limits_sum() { echo "0"; }
  _is_docker_desktop() { return 0; }
  _is_wsl() { return 1; }
  ui_keys SPACE SPACE
  local rest=""
  CLEAT_NO_DOCKER_GATE=1
  { _maybe_check_docker_pressure; _news_launch; rest="$(cat)"; } > "$TEST_TEMP/out.txt" <<< "LEFT"
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  assert_equal "$rest" "LEFT"
  run grep -c "Docker is not tuned for Cleat" "$TEST_TEMP/out.txt"
  assert_output "0"
  # WSL2: the gate stands aside on an elastic VM, so the news holds.
  unset CLEAT_NO_DOCKER_GATE
  _is_wsl() { return 0; }
  rm -f "$LAST_SEEN_VERSION_FILE"
  _DOCKER_GATE_PENDING=0
  { _maybe_check_docker_pressure; _news_launch; } > "$TEST_TEMP/out2.txt" <<< ""
  run cat "$TEST_TEMP/kp"
  assert_output "2"
}

@test "whats-new hold: off a terminal nothing is printed and nothing waits" {
  _ui_drain() { _UI_DRAIN=0; }
  _docker_vm_memory() { echo ""; }
  ui_keys SPACE
  # Neither stdin nor stdout a terminal (bats captures both).
  _news_launch > "$TEST_TEMP/out.txt" <<< "LEFT"
  run cat "$TEST_TEMP/out.txt"
  assert_output ""
  run cat "$TEST_TEMP/kp"
  assert_output "0"
  # stdout a terminal, stdin not one (cleat start </dev/null): the news is
  # printed and counted, nothing waits.
  _is_tty() { return 0; }
  _news_launch > "$TEST_TEMP/out2.txt" <<< "LEFT"
  run grep -c "New in v" "$TEST_TEMP/out2.txt"
  assert_output "1"
  run cat "$TEST_TEMP/kp"
  assert_output "0"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
}

# The words of the news are the maintainer's (R44 of the release job): the
# headline, the two dim lines with their commands bold, the changelog line,
# in that order, with the blank above and below. Both forms of the link.
@test "whats-new: the words of the news are byte for byte those the maintainer gave for v1.7.0" {
  _is_tty() { return 0; }
  _ONSTART_GAP_OPEN=0
  _supports_osc8() { return 1; }
  local out
  out="$(_maybe_show_release_highlight; printf .)"
  assert_equal "${out%.}" $'\n  \E[0;34m\342\226\270\E[0m \E[1mNew in v1.7.0\E[0m. \E[0;36mcleat open\E[0m.\n    \E[2mSee the app a box built: \E[0m\E[1mcleat open 3000\E[0m\E[2m puts it in your browser.\E[0m\n    \E[2mSince v1.6.0: egress control, the hosts a box may reach: \E[0m\E[1mcleat egress\E[0m\n    \E[2mChangelog:\E[0m \E[0;34m\E[4mhttps://cleat.sh/changelog#v1.7.0\E[0m\n\n'
  rm -f "$LAST_SEEN_VERSION_FILE"
  _ONSTART_GAP_OPEN=0
  _supports_osc8() { return 0; }
  out="$(_maybe_show_release_highlight; printf .)"
  assert_equal "${out%.}" $'\n  \E[0;34m\342\226\270\E[0m \E[1mNew in v1.7.0\E[0m. \E[0;36mcleat open\E[0m.\n    \E[2mSee the app a box built: \E[0m\E[1mcleat open 3000\E[0m\E[2m puts it in your browser.\E[0m\n    \E[2mSince v1.6.0: egress control, the hosts a box may reach: \E[0m\E[1mcleat egress\E[0m\n    \E[2mChangelog:\E[0m \E[0;34m\E[4m\E]8;;https://cleat.sh/changelog#v1.7.0\E\\cleat.sh/changelog#v1.7.0\E]8;;\E\\\E[0m\n\n'
}

@test "whats-new: no state file is a fresh count of three with the hold at the first" {
  _news_at_terminal
  ui_keys SPACE
  rm -f "$LAST_SEEN_VERSION_FILE"
  _news_launch > "$TEST_TEMP/out.txt" <<< ""
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 1"
  run cat "$TEST_TEMP/kp"
  assert_output "1"
}

# ── A brand-new install (round N of v1.7.1) ─────────────────────────────────
# The first use of Cleat by this user on this machine counts the news as seen
# in full and prints and holds nothing: news is for someone who upgrades.
# Whether a run is the first use is decided at the top of main from what an
# earlier run of any released version leaves (_first_use_decide). Here the
# run is played by its parts: the decision, the state folder that
# _migrate_state_files makes, then the news at a terminal.
_fresh_machine() {
  CLEAT_CONFIG_DIR="$TEST_TEMP/fresh/.config/cleat"
  CLEAT_STATE_DIR="$CLEAT_CONFIG_DIR/state"
  LAST_SEEN_VERSION_FILE="$CLEAT_STATE_DIR/last_seen_version"
  REPO_DIR="$TEST_TEMP/fresh/install"
  HOME="$TEST_TEMP/fresh"
  mkdir -p "$REPO_DIR"
}
# One run: the decision, the state folder, the news. Prints the news, then
# the hold flag and the decision on a line of their own.
_news_run() {
  _first_use_decide
  mkdir -p "$CLEAT_STATE_DIR"
  _RELEASE_NEWS_HOLD=0
  _maybe_show_release_highlight
  printf 'hold=%s first=%s\n' "$_RELEASE_NEWS_HOLD" "$_CLEAT_FIRST_USE"
}

@test "whats-new: a brand-new install shows no news, holds nothing and counts the news as seen in full" {
  _is_tty() { return 0; }
  _fresh_machine
  run _news_run
  assert_success
  assert_output "hold=0 first=1"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID $RELEASE_HIGHLIGHT_MAX_SHOWS"
  # A config folder that is there with an empty state folder in it is new
  # too: that is what cleat --version leaves before the first start.
  rm -f "$LAST_SEEN_VERSION_FILE"
  run _news_run
  assert_output "hold=0 first=1"
}

@test "whats-new: a second run after a new install shows nothing" {
  _is_tty() { return 0; }
  _fresh_machine
  run _news_run
  assert_output "hold=0 first=1"
  run _news_run
  assert_success
  assert_output "hold=0 first=0"
}

@test "whats-new: a later piece of news shows to a user who began on a new install" {
  _is_tty() { return 0; }
  _fresh_machine
  run _news_run
  assert_output "hold=0 first=1"
  RELEASE_HIGHLIGHT_NEWS_ID="9.9.9"
  run _news_run
  assert_success
  assert_output --partial "New in v1.7.0"
  assert_line "hold=1 first=0"
  run cat "$LAST_SEEN_VERSION_FILE"
  assert_output "9.9.9 1"
}

# Each thing an earlier run of a released version leaves, alone, is an
# upgrader: the news shows as before, its first showing held.
_mark_alone() {                          # <what> <path>
  rm -rf "$TEST_TEMP/fresh"
  _fresh_machine
  case "$1" in
    dir) mkdir -p "$2" ;;
    file) mkdir -p "${2%/*}"; printf 'x\n' > "$2" ;;
  esac
  run _news_run
  assert_success
  assert_output --partial "New in v1.7.0"
  assert_line "hold=1 first=0"
}

@test "whats-new: each mark of an earlier use alone shows the news as before" {
  _is_tty() { return 0; }
  _fresh_machine
  local c="$TEST_TEMP/fresh/.config/cleat"
  # The state of v1.4.0 and later, a file of it alone.
  _mark_alone file "$c/state/last_seen_version"
  _mark_alone file "$c/state/update_check"
  # The run folder with a box, from v0.15.0 on.
  _mark_alone dir "$c/run/cleat-proj-0123abcd"
  # The store of approvals, the older trust file, accounts, a global config.
  _mark_alone dir "$c/approved"
  _mark_alone file "$c/trust"
  _mark_alone dir "$c/accounts"
  _mark_alone file "$c/config"
  # The tip of the first start, a dot file.
  _mark_alone file "$c/.tip-shown"
  # The state of v0.15.0 to v1.3.1 beside the script, in this install and
  # in ~/.cleat.
  _mark_alone file "$TEST_TEMP/fresh/install/.last_seen_version"
  _mark_alone file "$TEST_TEMP/fresh/.cleat/.update_check"
  # A config path that is no folder is no new install. Nothing can be
  # written there, so the news stays silent as it does today.
  rm -rf "$TEST_TEMP/fresh"
  _fresh_machine
  mkdir -p "${c%/*}"
  printf 'x\n' > "$c"
  _first_use_decide
  assert_equal "$_CLEAT_FIRST_USE" 0
}

@test "whats-new: a config folder that cannot be listed is no new install" {
  [ "$(id -u)" != 0 ] || skip "root lists a folder of mode 0"
  _is_tty() { return 0; }
  _fresh_machine
  mkdir -p "$CLEAT_CONFIG_DIR"
  chmod 0 "$CLEAT_CONFIG_DIR"
  _first_use_decide
  chmod 0755 "$CLEAT_CONFIG_DIR"
  assert_equal "$_CLEAT_FIRST_USE" 0
}
