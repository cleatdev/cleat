#!/usr/bin/env bats
# `cleat sessions`: list, rename and delete Claude Code's per-conversation
# transcripts for this project+box.
#
# The Claude Code terminal CLI has no way to delete ONE conversation (only
# `claude project purge`, which takes a whole project, and an age-based sweep),
# and cleat already owns the directory the transcripts land in. See
# concept/43-session-management.md.
#
# Most of what is tested here is refusal. The session directory also holds the
# user's auto-memory, cleat's own bind-mounted history.jsonl and whatever
# scratch directories agents made, so every guard that keeps a delete inside the
# strict UUID allowlist earns a test and a mutation entry.

load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli
  _has_unicode() { return 1; }
  SDIR="$TEST_TEMP/home/.claude/projects/proj-deadbeef"
  mkdir -p "$SDIR"
  # The trash is host-only, outside the session dir the box mounts.
  TRASH="$CLEAT_CONFIG_DIR/session-trash/proj-deadbeef"
}
teardown() { _common_teardown; }

U1="11111111-1111-2222-3333-444444444444"
U2="22222222-1111-2222-3333-444444444444"

# A session with a transcript and, optionally, a title record.
_mk_session() {
  local uuid="$1" title="${2:-}"
  {
    printf '{"type":"mode","mode":"normal","sessionId":"%s"}\n' "$uuid"
    printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid"
    if [[ -n "$title" ]]; then
      printf '{"type":"custom-title","customTitle":"%s","sessionId":"%s"}\n' "$title" "$uuid"
    fi
  } > "$SDIR/${uuid}.jsonl"
}

# The keys of a walk. The session screen is on the screen kit and reads its
# keys through the kit's reader, so this is the seam every screen's tests
# share (ui_keys, test/setup.bash) under the name the tests of this file have
# always used. Once the words are spent every read is answered QUIT and a
# screen that never leaves on it ends its test with the reason.
_tui_keys() { ui_keys "$@"; }

# So many DOWN or UP words, for a walk through a long list.
_downs() { local i; for ((i = 0; i < $1; i++)); do printf 'DOWN '; done; }
_ups() { local i; for ((i = 0; i < $1; i++)); do printf 'UP '; done; }

# A walk whose window changes under it. The word RESIZE:<rows>x<columns> among
# the keys makes the terminal that size, then counts as a key that does
# nothing. No signal tells the screen: it reads the window before every frame.
_tui_keys_resizing() {
  ui_keys "$@"
  eval "_ui_key_plain() $(declare -f _ui_key | sed 1d)"
  _ui_key() {
    _ui_key_plain
    case "$_UI_KEY" in
      RESIZE:*)
        local size="${_UI_KEY#RESIZE:}"
        eval "_term_rows() { echo ${size%x*}; }; _term_cols() { echo ${size#*x}; }"
        _UI_KEY=OTHER ;;
    esac
  }
}

# The list's frame for the rows of a file, one line a frame line, as the
# screen kit would write it: the colours and the erase at each line's end are
# in. The window is the test's own (_term_rows, _term_cols). bats drops the
# empty lines of an output, so in $lines the title is 0, the path 1 and the
# first row 2.
_frame() {   # $1 = the rowfile
  _ui_colours
  # The head of the project every test of this file walks, unless the test
  # set another.
  if [ -z "$_SESS_WHAT" ]; then _sessions_head "$SDIR" "$TEST_TEMP/proj" "main"; fi
  _sessions_load_rows "$1"
  _SESS_GEOM_DIRTY=1
  _sessions_list_frame
  printf '%s\n' "$_UI_F"
}

# The menu's frame for one row of a file, the same way.
_menu_frame() {   # $1 = the rowfile, $2 = the row, $3 = the menu's cursor
  _ui_colours
  _ui_measure
  _sessions_load_rows "$1"
  _SESS_CURSOR="$2"
  _SESS_MENU="$3"
  _sessions_menu_frame
  printf '%s\n' "$_UI_F"
}

# Either frame as a terminal shows it: no escape sequence left.
_frame_text() { _frame "$@" | sed $'s/\033\\[[0-9;]*[A-Za-z]//g'; }
_menu_text() { _menu_frame "$@" | sed $'s/\033\\[[0-9;]*[A-Za-z]//g'; }

# What a walk wrote, as text in the order it was written: a new line where a
# paint ends (its erase below the frame and the return to column 1), then no
# escape sequence and no carriage return left. Each frame's lines stand on
# lines of their own, the first after the way up of the paint before it.
_shown() {   # $1 = the file a walk wrote into
  sed $'s/\033\\[J\r\033\\[[0-9]*A/\\\n/g' "$1" | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' | tr -d '\r'
}

# Widest line of a draw in the columns the screen kit budgets: two for each
# glyph a terminal may draw wide (the arrows, the ellipsis, the dots) and one
# for the cursor's mark and the enter sign. No line a builder makes passes
# the window's last column but one.
_widest_budget() {   # $1 = a file of frame lines
  sed $'s/\033\\[[0-9;]*[A-Za-z]//g' "$1" \
    | sed 's/↑/^^/g; s/↓/vv/g; s/→/>>/g; s/←/<</g; s/…/../g; s/·/../g; s/●/oo/g; s/○/oo/g; s/▸/>/g; s/⏎/E/g; s/✔/v/g; s/✖/x/g' \
    | awk '{ n = length($0); if (n > m) m = n } END { print m + 0 }'
}

# Widest line of a file by the kit's own budget of columns (_ui_width): two
# for a character a terminal may draw wide, a title's CJK among them.
_rows_widest() {   # $1 = a file of plain lines
  local l m=0
  while IFS= read -r l; do
    _ui_width "$l"
    if [ "$_UI_T" -gt "$m" ]; then m="$_UI_T"; fi
  done < "$1"
  echo "$m"
}

# ── the UUID allowlist ─────────────────────────────────────────────────────

@test "sessions: accepts a real session uuid" {
  run _sessions_is_uuid "$U1"
  assert_success
}

@test "sessions: rejects history (the file that shares the directory)" {
  run _sessions_is_uuid "history"
  assert_failure
}

@test "sessions: rejects an uppercase uuid" {
  run _sessions_is_uuid "AAAAAAAA-1111-2222-3333-444444444444"
  assert_failure
}

@test "sessions: rejects a uuid with a path traversal glued on" {
  run _sessions_is_uuid "../../etc/passwd"
  assert_failure
}

@test "sessions: rejects a short hex string" {
  run _sessions_is_uuid "deadbeef"
  assert_failure
}

# ── the scan ───────────────────────────────────────────────────────────────

@test "sessions: scan lists a session" {
  _mk_session "$U1"
  run _sessions_scan "$SDIR"
  assert_success
  assert_output --partial "$U1"
}

@test "sessions: scan never lists history.jsonl" {
  _mk_session "$U1"
  printf '{"display":"/model","sessionId":"x"}\n' > "$SDIR/history.jsonl"
  run _sessions_scan "$SDIR"
  assert_success
  refute_output --partial "history"
}

@test "sessions: scan ignores the auto-memory directory and agent scratch" {
  _mk_session "$U1"
  mkdir -p "$SDIR/memory" "$SDIR/hero-work"
  echo "keep me" > "$SDIR/memory/MEMORY.md"
  run _sessions_scan "$SDIR"
  assert_success
  refute_output --partial "memory"
  refute_output --partial "hero-work"
}

@test "sessions: scan of an empty directory prints nothing" {
  run _sessions_scan "$SDIR"
  assert_success
  assert_output ""
}

@test "sessions: scan of a missing directory prints nothing and succeeds" {
  run _sessions_scan "$TEST_TEMP/nope"
  assert_success
  assert_output ""
}

@test "sessions: scan is sorted newest first" {
  _mk_session "$U1"
  _mk_session "$U2"
  touch -t 202001010000 "$SDIR/${U1}.jsonl"
  run _sessions_scan_sorted "$SDIR"
  assert_success
  [[ "$(printf '%s\n' "$output" | head -1)" == *"$U2"* ]]
}

# ── size ───────────────────────────────────────────────────────────────────

@test "sessions: size is the transcript byte count in KiB" {
  head -c 2048 /dev/zero | tr '\0' 'x' > "$SDIR/${U1}.jsonl"
  run _sessions_size_kb "$SDIR" "$U1"
  assert_success
  assert_output "2"
}

@test "sessions: size of an absent transcript with no fork sidecar is zero" {
  run _sessions_size_kb "$SDIR" "$U1"
  assert_success
  assert_output "0"
}

# ── title resolution ───────────────────────────────────────────────────────

@test "sessions: title comes from a custom-title record" {
  _mk_session "$U1" "my session"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "my session"
}

@test "sessions: the LAST custom-title record wins" {
  _mk_session "$U1" "first"
  printf '{"type":"custom-title","customTitle":"second","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "second"
}

@test "sessions: a transcript custom-title beats a disagreeing sidecar" {
  _mk_session "$U1" "from transcript"
  mkdir -p "$SDIR/$U1"
  printf '{"customTitle":"from sidecar"}\n' > "$SDIR/$U1/custom-title.json"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "from transcript"
}

@test "sessions: the sidecar is used when the transcript has no title" {
  _mk_session "$U1"
  mkdir -p "$SDIR/$U1"
  printf '{"customTitle":"from sidecar"}\n' > "$SDIR/$U1/custom-title.json"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "from sidecar"
}

@test "sessions: ai-title is used when there is no custom title" {
  _mk_session "$U1"
  printf '{"type":"ai-title","aiTitle":"Generated name","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "Generated name"
}

@test "sessions: a custom title outranks an ai-title in the same file" {
  _mk_session "$U1"
  printf '{"type":"ai-title","aiTitle":"Generated name","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  printf '{"type":"custom-title","customTitle":"Mine","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "Mine"
}

@test "sessions: lastPrompt is the fallback below ai-title" {
  _mk_session "$U1"
  printf '{"type":"last-prompt","lastPrompt":"run the thing","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "run the thing"
}

@test "sessions: a session with nothing to name it lists as (no title)" {
  _mk_session "$U1"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "(no title)"
}

@test "sessions: a title past the tail window is not read" {
  # The scan reads a fixed window so a 118 MB transcript costs the same as a
  # small one. A record buried behind more than that window must not be found.
  _mk_session "$U1" "buried"
  head -c 200000 /dev/zero | tr '\0' 'x' | sed 's/^/{"pad":"/; s/$/"}/' >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "(no title)"
}

@test "sessions: a torn final record is dropped, not rendered" {
  # The host and a running box share this inode, so a window can cut a record
  # mid-string. No closing quote means no match, and the next source answers.
  _mk_session "$U1"
  printf '{"type":"ai-title","aiTitle":"good","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  printf '{"type":"custom-title","customTitle":"torn' >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "good"
}

@test "sessions: an escaped quote inside a title survives extraction" {
  _mk_session "$U1"
  printf '{"type":"custom-title","customTitle":"say \\"hi\\" now","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output 'say "hi" now'
}

@test "sessions: an escaped backslash before an n is not turned into a newline" {
  # A global replace of \n would make C:\new two lines. The unescaper walks
  # left to right precisely so it cannot.
  _mk_session "$U1"
  printf '{"type":"custom-title","customTitle":"C:\\\\new","sessionId":"%s"}\n' "$U1" >> "$SDIR/${U1}.jsonl"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output 'C:\new'
  [ "${#lines[@]}" -eq 1 ]
}

# ── render safety ──────────────────────────────────────────────────────────

@test "sessions: a newline in a title cannot split the row" {
  run _sessions_safe_str "$(printf 'one\ntwo')"
  assert_success
  assert_output "onetwo"
  [ "${#lines[@]}" -eq 1 ]
}

@test "sessions: an escape byte is stripped from a title" {
  run _sessions_safe_str "$(printf 'a\033[31mred')"
  assert_success
  refute_output --partial "$(printf '\033')"
}

@test "sessions: a carriage return is stripped so a row cannot overwrite another" {
  run _sessions_safe_str "$(printf 'real\rFAKE')"
  assert_success
  assert_output "realFAKE"
}

@test "sessions: a UTF-8 title survives sanitizing" {
  # The counter-test to _sanitize_repo_str, which strips \200-\237 outside a
  # UTF-8 locale and would eat continuation bytes there.
  run _sessions_safe_str "héllo → 日本"
  assert_success
  assert_output "héllo → 日本"
}

# ── the viewport ───────────────────────────────────────────────────────────
#
# The frame is page + 3 physical lines (rows, counter, blank, hint) and the page
# is min(terminal rows - chrome, total), floored at 1. Tests pin the geometry by
# overriding _term_rows/_term_cols rather than by exporting LINES, because
# ncurses use_env makes an exported LINES override the real ioctl and the helper
# deliberately does not consult it.

_draw_lines() {   # physical line count of a draw, blanks included
  # bats' ${#lines[@]} DROPS empty lines: `run printf 'a\n\n\nb\n'` reports 2,
  # not 4. A frame that emitted a stray blank would therefore pass every
  # line-count test while walking the block down the screen on each keypress,
  # which is the one rendering bug that actually matters here.
  "$@" > "$TEST_TEMP/frame.out" 2>/dev/null
  wc -l < "$TEST_TEMP/frame.out" | tr -d ' '
}

_mk_rows() {   # $1 = how many rows to write into the rowfile
  local n="$1" i=0
  : > "$TEST_TEMP/rows"
  while [[ $i -lt $n ]]; do
    printf '%s\t%s\t%08d-1111-2222-3333-444444444444\trow %s\n' "1789000000" "1024" "$i" "$i" >> "$TEST_TEMP/rows"
    i=$(( i + 1 ))
  done
}

_pin_geom() { _term_rows() { echo "${1:-24}"; }; _term_cols() { echo "${2:-100}"; }; }

@test "sessions: the frame is the rows and six lines for a short list" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 3
  run _frame "$TEST_TEMP/rows"
  assert_success
  # 3 sessions fit well inside 24-8=16, so the page is the list itself. Around
  # it: the title, the path and a blank, then a blank, the status line and
  # the key hints.
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 9 ]
}

@test "sessions: the frame fills the terminal height when the list is longer" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 40
  run _frame "$TEST_TEMP/rows"
  assert_success
  # 24 rows - 8 of chrome = a 16-row viewport, with the six lines around it.
  # With the blank line the screen opens under that is 23 rows: the command
  # line above it stays in a window of 24.
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 22 ]
}

@test "sessions: a taller terminal gets a taller viewport" {
  _term_rows() { echo 50; }; _term_cols() { echo 100; }
  _mk_rows 60
  run _frame "$TEST_TEMP/rows"
  assert_success
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 48 ]
}

@test "sessions: a very short terminal still draws a usable frame" {
  # 8 rows cannot hold the chrome and a row to spare, so the viewport floors
  # at one row rather than going to zero or below: the frame is seven lines,
  # the most a window of 8 rows takes. It says which row of the list it
  # shows.
  _term_rows() { echo 8; }; _term_cols() { echo 100; }
  _mk_rows 40
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 2 --regexp '^  ▸ [0-9]+d ago +1 MB 00000000  row 0$'
  assert_line --index 3 "  1-1 of 40"
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 7 ]
}

@test "sessions: an empty list still draws a well-formed frame" {
  # No row and no second blank line: the head, what the list holds and the
  # key hints.
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  : > "$TEST_TEMP/rows"
  _frame_text "$TEST_TEMP/rows" > "$TEST_TEMP/frame.txt"
  run sed -n '3,$p' "$TEST_TEMP/frame.txt"
  assert_output "
  No sessions
  ↑/↓ move  ⏎ rename or delete  q close"
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 5 ]
}

@test "sessions: the frame never blanks a line before rewriting it" {
  # This is the blink. \033[2K erases the whole line and leaves it empty until
  # the replacement text arrives, so there was always one blank row on screen
  # during a redraw. \033[K after the text clears only the tail of a line that
  # has already been overwritten.
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 5
  run _frame "$TEST_TEMP/rows"
  assert_success
  assert_output --partial "row 4"
  refute_output --partial "$(printf '\033')[2K"
}

@test "sessions: every frame line ends with an erase-to-end-of-line" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 5
  run _frame "$TEST_TEMP/rows"
  assert_success
  assert_equal "${#lines[@]}" 11
  local l
  for l in "${lines[@]}"; do
    [[ "$l" == *"$(printf '\033')[K" ]] || fail "a line does not end in an erase to end of line: $l"
  done
}

@test "sessions: a long title is truncated to the terminal width" {
  _term_rows() { echo 24; }; _term_cols() { echo 80; }
  local long
  long="$(printf 'L%.0s' $(seq 1 400))"
  printf '1789000000\t1024\t%s\t%s\n' "$U1" "$long" > "$TEST_TEMP/rows"
  _frame "$TEST_TEMP/rows" > "$TEST_TEMP/frame.out"
  # The row is cut, with the ellipsis budgeted two columns. It ends before
  # the window's last column, which is never written.
  run grep -c 'LLLL…' "$TEST_TEMP/frame.out"
  assert_output 1
  [ "$(_widest_budget "$TEST_TEMP/frame.out")" -eq 79 ]
}

@test "sessions: a long title is truncated at a narrow terminal too" {
  _term_rows() { echo 24; }; _term_cols() { echo 40; }
  local long
  long="$(printf 'L%.0s' $(seq 1 400))"
  printf '1789000000\t1024\t%s\t%s\n' "$U1" "$long" > "$TEST_TEMP/rows"
  _frame_text "$TEST_TEMP/rows" > "$TEST_TEMP/frame.txt"
  # Four columns of margin and mark, 28 of age, size and id, two between:
  # the title has the five that are left of 39, one of them for the second
  # column an ellipsis may take.
  run sed -n 4p "$TEST_TEMP/frame.txt"
  assert_output --regexp '^  ▸ [0-9]+d ago +1 MB 11111111  LLL…$'
  _frame "$TEST_TEMP/rows" > "$TEST_TEMP/frame.out"
  [ "$(_widest_budget "$TEST_TEMP/frame.out")" -le 39 ]
}

@test "sessions: a key writes one frame and forks nothing" {
  trap - DEBUG
  # The first version of this list forked about 115 times a frame and its
  # second ran the key reader in a subshell and read the window three times
  # for every key. The real loop runs over the list and the menu with a
  # DEBUG trap armed from its first key, as the tests of cleat config and
  # cleat kit do. It records any command that is no builtin, keyword or
  # function, any command substitution and anything run in a child. Enter
  # on a session, every key of its menu and esc back to the list are in the
  # walk: the back-out is a paint of the list from the rows it holds. A
  # change of view and an action load rows, which forks. Neither is in it.
  _mk_rows 40
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  ui_window "24 100"
  UI_READS=0
  local words log="$TEST_TEMP/forks" me
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  me="${BASHPID:-}"
  : > "$log"
  _fk_trap() {
    # First, before any command of the trap replaces them.
    [ "${#PIPESTATUS[@]}" -le 1 ] || printf 'pipeline before: %s\n' "$BASH_COMMAND" >> "$log"
    # The one reading of the window before a frame (ui_reading).
    ui_reading "$BASH_COMMAND" "${FUNCNAME[1]:-}" && return 0
    if [ "$BASH_SUBSHELL" -gt 0 ] || { [ -n "$me" ] && [ "${BASHPID:-$me}" != "$me" ]; }; then
      printf 'child: %s\n' "$BASH_COMMAND" >> "$log"
      return 0
    fi
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    if [ "$w" = '"$1"' ] || [ "$w" = '"$2"' ]; then
      [ "${FUNCNAME[1]:-}" = _ui_loop ] && return 0
      [ "${FUNCNAME[2]:-}" = _ui_loop ] && return 0
    fi
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  # Down past the window's last row and back, the keys that do nothing on
  # the sessions, the menu with each of its keys, esc back, the menu's
  # third row, which goes back too, then q.
  K=(DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN UP UP LEFT SPACE OTHER
    ENTER DOWN DOWN UP OTHER RIGHT SPACE ESC DOWN ENTER DOWN DOWN ENTER UP QUIT)
  KI=0
  _ui_key() {
    if [ "$KI" = 0 ]; then
      set -T
      trap '_fk_trap' DEBUG
    fi
    # Once the keys are spent every read is answered q. A screen that never
    # leaves on it ends this shell with the reason, where it would go round
    # until somebody killed the run.
    if [ "$KI" -ge $(( ${#K[@]} + 20 )) ]; then
      echo "the screen read 20 keys after its ${#K[@]} were spent and never left" >&2
      exit 97
    fi
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
  }
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 > "$TEST_TEMP/frames" < /dev/null
  trap - DEBUG
  set +T
  run cat "$log"
  assert_output ""
  # Every key was read and one frame was painted before each: a paint is
  # one write that ends in ESC[J.
  assert_equal "$KI" "${#K[@]}"
  # The window was read once before every frame after the first key.
  assert_equal "$UI_READS" $(( KI - 1 ))
  run grep -o $'\033\\[J' "$TEST_TEMP/frames"
  assert_equal "${#lines[@]}" "${#K[@]}"
  # The walk went where it says: the window followed the cursor down and the
  # menu stood for ten of the keys, seven on its first visit and three on its
  # second.
  run grep -c "3-18 of 40" "$TEST_TEMP/frames"
  assert_output 1
  run grep -c "esc back" "$TEST_TEMP/frames"
  assert_output 10
}

# ── geometry helpers ───────────────────────────────────────────────────────

@test "sessions: _term_size falls back to 24 80 with no terminal" {
  command() { return 1; }
  run _term_size
  assert_output "24 80"
}

@test "sessions: _term_size rejects a zero size from an unsized pty" {
  stty() { echo "0 0"; }
  command() { return 1; }
  run _term_size
  assert_output "24 80"
}

@test "sessions: _term_size rejects a leading-zero value" {
  # A leading zero reaches (( )) as octal and would kill the binary under set -e.
  stty() { echo "024 080"; }
  command() { return 1; }
  run _term_size
  assert_output "24 80"
}

@test "sessions: _term_size prefers the live stty reading over tput" {
  # tput is poisoned by an exported LINES (ncurses use_env), so a resize would
  # never be seen if tput came first.
  stty() { echo "44 133"; }
  run _term_size
  assert_output "44 133"
}

@test "sessions: _term_rows and _term_cols clamp a tiny terminal" {
  stty() { echo "2 10"; }
  run _term_rows
  assert_output "5"
  run _term_cols
  assert_output "40"
}

@test "sessions: _term_rows and _term_cols clamp an enormous terminal" {
  stty() { echo "9000 9000"; }
  run _term_rows
  assert_output "200"
  run _term_cols
  assert_output "200"
}

# ── resize and the cursor clamp ────────────────────────────────────────────

@test "sessions: the viewport shrinks with the terminal" {
  _term_cols() { echo 100; }
  _term_rows() { echo 30; }
  _sessions_measure 50
  [ "$_SESS_PAGE" -eq 22 ]
  _term_rows() { echo 14; }
  _sessions_measure 50
  [ "$_SESS_PAGE" -eq 6 ]
}

@test "sessions: the viewport never exceeds the number of sessions" {
  _term_cols() { echo 100; }
  _term_rows() { echo 60; }
  _sessions_measure 4
  [ "$_SESS_PAGE" -eq 4 ]
}

@test "sessions: a shrunk viewport pulls the cursor back into view" {
  # The dangerous case. Without the clamp a window shrink leaves the cursor
  # below the last drawn row: the highlight is gone, and Enter then opens the
  # delete screen for a session the user never saw selected.
  _term_cols() { echo 100; }
  _term_rows() { echo 30; }
  _sessions_measure 50
  _SESS_CURSOR=21
  _SESS_OFFSET=0
  _sessions_clamp 50
  [ "$_SESS_CURSOR" -lt $(( _SESS_OFFSET + _SESS_PAGE )) ]
  _term_rows() { echo 14; }
  _sessions_measure 50
  _sessions_clamp 50
  [ "$_SESS_CURSOR" -ge "$_SESS_OFFSET" ]
  [ "$_SESS_CURSOR" -lt $(( _SESS_OFFSET + _SESS_PAGE )) ]
}

@test "sessions: a grown viewport never leaves the offset past the end" {
  _term_cols() { echo 100; }
  _term_rows() { echo 14; }
  _sessions_measure 20
  _SESS_CURSOR=19
  _SESS_OFFSET=14
  _sessions_clamp 20
  _term_rows() { echo 40; }
  _sessions_measure 20
  _sessions_clamp 20
  [ "$_SESS_OFFSET" -ge 0 ]
  [ $(( _SESS_OFFSET + _SESS_PAGE )) -le 20 ]
}

@test "sessions: the clamp holds the invariant under a resize fuzz" {
  _term_cols() { echo 100; }
  local total=27 h i=0
  _SESS_CURSOR=0
  _SESS_OFFSET=0
  while [[ $i -lt 60 ]]; do
    h=$(( 6 + (i * 7) % 40 ))
    eval "_term_rows() { echo $h; }"
    _sessions_measure "$total"
    _SESS_CURSOR=$(( (i * 13) % total ))
    _sessions_clamp "$total"
    [ "$_SESS_OFFSET" -ge 0 ]
    [ "$_SESS_CURSOR" -ge "$_SESS_OFFSET" ]
    [ "$_SESS_CURSOR" -lt $(( _SESS_OFFSET + _SESS_PAGE )) ]
    [ "$_SESS_CURSOR" -lt "$total" ]
    i=$(( i + 1 ))
  done
}

@test "sessions: a resize marks the geometry dirty and a measure clears it" {
  _term_cols() { echo 100; }; _term_rows() { echo 24; }
  _SESS_GEOM_DIRTY=1
  _sessions_measure 5
  [ "$_SESS_GEOM_DIRTY" -eq 0 ]
}

# ── the action screen ──────────────────────────────────────────────────────

@test "sessions: the menu is eight lines at every width, the session's title first" {
  local w c
  printf '%s\t1024\t%s\tthe picked one\n' "$(date +%s)" "$U1" > "$TEST_TEMP/rows"
  for w in 40 57 80 120; do
    for c in 0 1 2; do
      eval "_term_cols() { echo $w; }"
      # A LITERAL 8, counted from the frame of spec: the title, the id with
      # the size, a blank, three rows, a blank and the key hints.
      [ "$(_draw_lines _menu_frame "$TEST_TEMP/rows" 0 "$c")" -eq 8 ]
    done
  done
  _term_cols() { echo 80; }
  run _menu_text "$TEST_TEMP/rows" 0 1
  assert_output "  the picked one
  ${U1}  1 MB apparent

    Rename  Give this session a name you will recognise
  ▸ Delete  Move it to the trash (restorable for 30 days)
    Cancel  Leave it alone

  ↑/↓ move  ⏎ choose  esc back  q close"
}

@test "sessions: the menu never passes the window's last column but one" {
  # Its widest row is 57 columns. Below that every row wrapped into two physical
  # lines while the reposition moved up one for each, so the menu walked down
  # the screen exactly the way an over-wide list row does. The rows are the
  # kit's builders now, which cut each to the window less one column.
  local w long
  long="$(printf 'T%.0s' $(seq 1 300))"
  printf '%s\t1024\t%s\t%s\n' "$(date +%s)" "$U1" "$long" > "$TEST_TEMP/rows"
  for w in 40 57 80; do
    eval "_term_cols() { echo $w; }"
    _menu_frame "$TEST_TEMP/rows" 0 0 > "$TEST_TEMP/frame.out"
    run _widest_budget "$TEST_TEMP/frame.out"
    assert_output "$(( w - 1 ))"
  done
  # The key that leaves stays whole in the narrowest window: esc back gives
  # way to it there.
  _term_cols() { echo 40; }
  run _menu_text "$TEST_TEMP/rows" 0 0
  assert_line --index 5 "  ↑/↓ move  ⏎ choose  q close"
}

# ── id resolution ──────────────────────────────────────────────────────────

@test "sessions: a full uuid resolves" {
  _mk_session "$U1"
  run _sessions_resolve_id "$SDIR" "$U1"
  assert_success
  assert_output "$U1"
}

@test "sessions: an 8-character prefix resolves" {
  _mk_session "$U1"
  run _sessions_resolve_id "$SDIR" "11111111"
  assert_success
  assert_output "$U1"
}

@test "sessions: a prefix shorter than 8 is refused" {
  # Not a convenience limit. A short prefix is how you delete the wrong
  # conversation, and the list is re-sorted by mtime so there is no stable
  # short name to fall back on.
  _mk_session "$U1"
  run _sessions_resolve_id "$SDIR" "1111"
  assert_failure
}

@test "sessions: an ambiguous prefix is refused rather than guessed" {
  _mk_session "aaaaaaaa-1111-2222-3333-444444444444"
  _mk_session "aaaaaaaa-1111-2222-3333-555555555555"
  run _sessions_resolve_id "$SDIR" "aaaaaaaa"
  assert_failure
}

@test "sessions: a non-hex id is refused" {
  _mk_session "$U1"
  run _sessions_resolve_id "$SDIR" "../../etc/passwd"
  assert_failure
}

@test "sessions: history is never resolvable as an id" {
  printf 'x\n' > "$SDIR/history.jsonl"
  run _sessions_resolve_id "$SDIR" "history.jsonl"
  assert_failure
}

# ── physical containment ───────────────────────────────────────────────────

@test "sessions: containment accepts a transcript in the key dir" {
  _mk_session "$U1"
  run _sessions_path_under_key "$SDIR/${U1}.jsonl" "$SDIR"
  assert_success
}

@test "sessions: containment refuses a traversal out of the key dir" {
  # The victim must be a REAL sibling of the key dir. Pointing at a path that
  # does not exist would make this pass on the `cd -P` failure instead of on
  # the parent comparison, which is the guard being tested.
  mkdir -p "$SDIR/../victim"
  : > "$SDIR/../victim/prize"
  run _sessions_path_under_key "$SDIR/../victim/prize" "$SDIR"
  assert_failure
}

@test "sessions: containment refuses a symlink" {
  : > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$SDIR/${U1}.jsonl"
  run _sessions_path_under_key "$SDIR/${U1}.jsonl" "$SDIR"
  assert_failure
}

@test "sessions: containment refuses history.jsonl by name" {
  : > "$SDIR/history.jsonl"
  run _sessions_path_under_key "$SDIR/history.jsonl" "$SDIR"
  assert_failure
}

@test "sessions: containment refuses a relative path" {
  run _sessions_path_under_key "${U1}.jsonl" "$SDIR"
  assert_failure
}

@test "sessions: containment refuses a nested path two levels down" {
  # Both objects a session owns sit exactly one level under the key dir, so
  # parent-must-BE-root is the right test, not parent-is-somewhere-below.
  mkdir -p "$SDIR/sub"
  : > "$SDIR/sub/${U1}.jsonl"
  run _sessions_path_under_key "$SDIR/sub/${U1}.jsonl" "$SDIR"
  assert_failure
}

# ── the live gate ──────────────────────────────────────────────────────────

@test "sessions: a down daemon refuses the write rather than assuming idle" {
  # "A delete must never run on a probe that cannot answer." A down daemon
  # cannot say whether the box is running.
  _daemon_up() { return 1; }
  run _sessions_live_gate "cleat-x" "main"
  assert_failure
  assert_output --partial "Docker is not responding"
}

@test "sessions: a box with a live agent refuses the write" {
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  run _sessions_live_gate "cleat-x" "main"
  assert_failure
  assert_output --partial "live Claude session"
}

@test "sessions: a stopped box passes the live gate" {
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 1; }
  _box_has_live_agent() { return 0; }
  run _sessions_live_gate "cleat-x" "main"
  assert_success
}

@test "sessions: no container at all passes the live gate" {
  _daemon_up() { return 0; }
  container_exists() { return 1; }
  run _sessions_live_gate "cleat-x" "main"
  assert_success
}

# ── delete ─────────────────────────────────────────────────────────────────

_pass_gates() {
  _daemon_up() { return 0; }
  container_exists() { return 1; }
  CLEAT_RUN_DIR="$TEST_TEMP/run"
}

@test "sessions: delete moves the transcript AND its sidecar to the trash" {
  # The sidecar holds subagent transcripts and tool results and is several
  # times larger than the transcript, so a .jsonl-only delete would silently
  # leave most of the bytes behind.
  _pass_gates
  _mk_session "$U1" "doomed"
  mkdir -p "$SDIR/$U1/subagents"
  echo "payload" > "$SDIR/$U1/subagents/a.jsonl"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  [ ! -e "$SDIR/${U1}.jsonl" ]
  [ ! -e "$SDIR/$U1" ]
  [ -f "$TRASH/"*"-$U1/${U1}.jsonl" ]
  [ -f "$TRASH/"*"-$U1/$U1/subagents/a.jsonl" ]
}

@test "sessions: delete is a move, not an unlink" {
  _pass_gates
  _mk_session "$U1" "doomed"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  run cat "$TRASH/"*"-$U1/${U1}.jsonl"
  assert_output --partial "doomed"
}

@test "sessions: delete takes a box session's per-box session-env with it" {
  # session-env is a per-box private dir, because the host's own Claude Code
  # runs the hook env files in it. A box session's copy therefore lives under
  # the run dir, and a delete that looked only at the host path left it behind.
  _pass_gates
  _mk_session "$U1"
  mkdir -p "$CLEAT_RUN_DIR/cleat-x/home/session-env/$U1"
  echo "box env" > "$CLEAT_RUN_DIR/cleat-x/home/session-env/$U1/sessionstart-hook-0.sh"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  [ ! -e "$CLEAT_RUN_DIR/cleat-x/home/session-env/$U1" ] || { echo "the per-box session-env was left behind"; return 1; }
  run grep -rl "box env" "$TRASH"
  assert_success
}

@test "sessions: delete leaves the auto-memory and history.jsonl alone" {
  _pass_gates
  _mk_session "$U1"
  mkdir -p "$SDIR/memory"
  echo "PRECIOUS" > "$SDIR/memory/MEMORY.md"
  printf '{"display":"/model"}\n' > "$SDIR/history.jsonl"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  run cat "$SDIR/memory/MEMORY.md"
  assert_output "PRECIOUS"
  [ -f "$SDIR/history.jsonl" ]
}

@test "sessions: delete leaves a sibling session alone" {
  _pass_gates
  _mk_session "$U1"
  _mk_session "$U2" "keep me"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  [ -f "$SDIR/${U2}.jsonl" ]
}

@test "sessions: delete refuses a symlinked transcript and touches the target" {
  _pass_gates
  echo "VICTIM" > "$TEST_TEMP/victim"
  ln -s "$TEST_TEMP/victim" "$SDIR/${U1}.jsonl"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_failure
  run cat "$TEST_TEMP/victim"
  assert_output "VICTIM"
}

@test "sessions: delete refuses when the daemon cannot answer, even with --yes" {
  # --yes skips the PROMPT. It must never skip a gate: this is the flag that
  # turned a bad probe into mass deletion in the 2026-07-31 fork-prune incident.
  _daemon_up() { return 1; }
  _mk_session "$U1"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_failure
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: delete refuses when a live agent holds the box, even with --yes" {
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _mk_session "$U1"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_failure
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: delete with no tty and no --yes discloses and deletes nothing" {
  _pass_gates
  _is_interactive() { return 1; }
  _mk_session "$U1" "safe"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Nothing was deleted. Run it again with --yes to answer yes."
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: a declined confirmation deletes nothing" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 1; }
  _mk_session "$U1"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  assert_success
  assert_output --partial "Kept."
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: a bare Enter at the confirmation deletes nothing" {
  # The question defaults to no: an empty line must mean no. Asked by the
  # real helper of the screen kit, with one empty line on stdin.
  _pass_gates
  _is_interactive() { return 0; }
  _mk_session "$U1"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0 <<< ""
  assert_success
  assert_output --partial "    Delete it? [y/N] "
  assert_output --partial "Kept."
  run test -f "$SDIR/${U1}.jsonl"
  assert_success
}

@test "sessions: the confirmation names the immutable id, not just the title" {
  # A hostile title must not be able to decide which row the user thinks they
  # are confirming.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 1; }
  _mk_session "$U1" "innocent"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  assert_output --partial "11111111"
}

@test "sessions: a transcript that changed since the scan aborts the delete" {
  _pass_gates
  _mk_session "$U1"
  _is_interactive() { return 0; }
  _ui_ask() {
    printf '{"type":"user"}\n' >> "$SDIR/${U1}.jsonl"
    touch -t 203001010000 "$SDIR/${U1}.jsonl"
    return 0
  }
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  assert_failure
  assert_output --partial "changed while you were deciding"
  [ -f "$SDIR/${U1}.jsonl" ]
}

# ── restore ────────────────────────────────────────────────────────────────

@test "sessions: restore puts the transcript and its sidecar back" {
  _pass_gates
  _mk_session "$U1" "oops"
  mkdir -p "$SDIR/$U1"
  echo "payload" > "$SDIR/$U1/custom-title.json"
  _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  run _sessions_restore "$SDIR" "$U1"
  assert_success
  [ -f "$SDIR/${U1}.jsonl" ]
  [ -f "$SDIR/$U1/custom-title.json" ]
}

@test "sessions: restore refuses to clobber a session that came back" {
  _pass_gates
  _mk_session "$U1" "old"
  _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  _mk_session "$U1" "new"
  _sessions_restore "$SDIR" "$U1" || true
  run cat "$SDIR/${U1}.jsonl"
  assert_output --partial "new"
}

# Two deletes of one session in one second name one entry. The second is
# refused as a name that is there, also where mkdir tells its maker yes.
@test "sessions: a second delete into the entry of the first is refused where mkdir tells both yes" {
  yes_mkdir
  date() { if [ "$*" = +%s ]; then echo 1789000000; else command date "$@"; fi; }
  _mk_session "$U1" "first"
  run _sessions_trash "$SDIR" "$U1" "$TEST_TEMP/proj" "cleat-x"
  assert_success
  _mk_session "$U1" "second"
  run _sessions_trash "$SDIR" "$U1" "$TEST_TEMP/proj" "cleat-x"
  assert_failure 2
  run cat "$SDIR/$U1.jsonl"
  assert_output --partial "second"
  run cat "$TRASH/1789000000-$U1/$U1.jsonl"
  assert_output --partial "first"
}

@test "sessions: an entry leaves nothing behind once it is empty: a delete that moved nothing and a restore" {
  run _sessions_trash "$SDIR" "$U1" "$TEST_TEMP/proj" "cleat-x"
  assert_failure 3
  run ls -A "$TRASH"
  assert_output ""
  _mk_session "$U1" "back"
  run _sessions_trash "$SDIR" "$U1" "$TEST_TEMP/proj" "cleat-x"
  assert_success
  run ls -A "$TRASH"
  assert_output --regexp "^[0-9]+-$U1\$"
  run _sessions_restore "$SDIR" "$U1"
  assert_success
  run ls -A "$TRASH"
  assert_output ""
}

@test "sessions: restore fails when there is nothing in the trash" {
  run _sessions_restore "$SDIR" "$U1"
  assert_failure
}

@test "sessions: the trash sweep drops entries past the window" {
  mkdir -p "$TRASH/1-$U1"
  : > "$TRASH/1-$U1/x"
  run _sessions_trash_sweep "$SDIR"
  assert_success
  [ ! -d "$TRASH/1-$U1" ]
}

@test "sessions: the trash sweep keeps a fresh entry" {
  mkdir -p "$TRASH/$(date +%s)-$U1"
  run _sessions_trash_sweep "$SDIR"
  assert_success
  [ -d "$TRASH/$(date +%s)-$U1" ] || [ -d "$TRASH/"*"-$U1" ]
}

@test "sessions: the trash sweep ignores anything not named epoch-uuid" {
  mkdir -p "$TRASH/not-a-session"
  run _sessions_trash_sweep "$SDIR"
  assert_success
  [ -d "$TRASH/not-a-session" ]
}

# ── title validation ───────────────────────────────────────────────────────

@test "sessions: an ordinary title is accepted" {
  run _sessions_title_ok "My session 2"
  assert_success
}

@test "sessions: an empty title is refused" {
  run _sessions_title_ok ""
  assert_failure
}

@test "sessions: a 64-character title is accepted and 65 is refused" {
  run _sessions_title_ok "$(printf 'a%.0s' $(seq 1 64))"
  assert_success
  run _sessions_title_ok "$(printf 'a%.0s' $(seq 1 65))"
  assert_failure
}

@test "sessions: a double quote in a title is refused" {
  # Escaping is not attempted. bash 3.2 has no JSON encoder and jq is optional,
  # so a whitelist is the only way to guarantee the appended record is valid.
  run _sessions_title_ok 'say "hi"'
  assert_failure
}

@test "sessions: a backslash in a title is refused" {
  run _sessions_title_ok 'back\slash'
  assert_failure
}

@test "sessions: a newline in a title is refused" {
  # The injection that matters: a newline would let a title append a second,
  # forged record to the user's own transcript.
  run _sessions_title_ok "$(printf 'one\ntwo')"
  assert_failure
}

@test "sessions: a control byte in a title is refused" {
  run _sessions_title_ok "$(printf 'a\033[31m')"
  assert_failure
}

@test "sessions: a non-ASCII title is refused" {
  run _sessions_title_ok "héllo"
  assert_failure
}

@test "sessions: leading and trailing spaces are refused" {
  run _sessions_title_ok " lead"
  assert_failure
  run _sessions_title_ok "trail "
  assert_failure
}

# ── rename ─────────────────────────────────────────────────────────────────

@test "sessions: rename appends a custom-title record to the transcript" {
  _mk_session "$U1"
  run _sessions_rename_write "$SDIR" "$U1" "renamed"
  assert_success
  run tail -1 "$SDIR/${U1}.jsonl"
  assert_output '{"type":"custom-title","customTitle":"renamed","sessionId":"'"$U1"'"}'
}

@test "sessions: the appended record is compact, matching Claude's own writer" {
  # A space after a colon would still parse, but the transcript is a vendor
  # format and cleat should be indistinguishable from the vendor inside it.
  _mk_session "$U1"
  _sessions_rename_write "$SDIR" "$U1" "renamed"
  run tail -1 "$SDIR/${U1}.jsonl"
  refute_output --partial '": "'
}

@test "sessions: rename writes the sidecar too" {
  # A sidecar-only write is silently shadowed by an in-transcript record, and a
  # transcript-only write leaves the two stores disagreeing. Write both.
  _mk_session "$U1"
  _sessions_rename_write "$SDIR" "$U1" "renamed"
  run cat "$SDIR/$U1/custom-title.json"
  assert_output --partial '"customTitle":"renamed"'
}

@test "sessions: rename shows up in the next scan" {
  _mk_session "$U1" "before"
  _sessions_rename_write "$SDIR" "$U1" "after"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "after"
}

@test "sessions: rename adds a newline first when the file lacks one" {
  printf '{"type":"mode","sessionId":"%s"}' "$U1" > "$SDIR/${U1}.jsonl"
  _sessions_rename_write "$SDIR" "$U1" "renamed"
  run wc -l < "$SDIR/${U1}.jsonl"
  [ "$(printf '%s' "$output" | tr -d ' ')" = "2" ]
}

@test "sessions: rename leaves the transcript mtime alone" {
  # --continue and the /resume picker both order by transcript mtime, so an
  # unrestored rename would silently change which conversation resumes next.
  _mk_session "$U1"
  touch -t 202001010000 "$SDIR/${U1}.jsonl"
  local before
  before="$(_path_mtime "$SDIR/${U1}.jsonl")"
  _sessions_rename_write "$SDIR" "$U1" "renamed"
  run _path_mtime "$SDIR/${U1}.jsonl"
  assert_output "$before"
}

@test "sessions: rename refuses a live box" {
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _mk_session "$U1"
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" "nope"
  assert_failure
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "(no title)"
}

@test "sessions: the hint under a refused title and the count line of the plain list are folded to the window of the person who reads them" {
  # The hint is 91 columns wide and the count line 81 from two sessions on.
  # A window of 80 broke each in the middle of a word. In the session screen
  # the list was then drawn again right under the broken hint. Both are
  # folded at their spaces now, for a person at a window. A pipe gets each
  # on one line as before, since a script reads lines.
  _pass_gates
  _mk_session "$U1" "one"
  _mk_session "$U2" "two"
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  local plain=$'s/\033\\[[0-9;]*m//g'
  # No terminal: one line each.
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" 'bad"title'
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    1-64 characters, printable ASCII, no quotes or backslashes, no leading or trailing space."
  run _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR"
  run sed "$plain" <<< "$output"
  assert_line "  2 sessions. Act on one with cleat session rename <id> or cleat session rm <id>."
  # A person at a window of 80 columns: two rows each, the second under the
  # words of the first, none of them at the last column.
  _is_tty() { return 0; }
  _term_size() { printf '24 80'; }
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" 'bad"title'
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    1-64 characters, printable ASCII, no quotes or backslashes, no leading or"
  assert_line "    trailing space."
  run _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR"
  run sed "$plain" <<< "$output"
  assert_line "  2 sessions. Act on one with cleat session rename <id> or cleat session rm"
  assert_line "  <id>."
  run awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' <<< "$output"
  assert [ "$output" -le 79 ]
  # The pointer to the trash under it, in the window the plain list is for:
  # one of 39 columns, a column too narrow for the drawn screen.
  _mk_trashed "33333333-1111-2222-3333-444444444444" "$(( $(date +%s) - 100 ))" "gone"
  _term_size() { printf '24 39'; }
  run _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR"
  run sed "$plain" <<< "$output"
  assert_line "  1 in the trash. See them with cleat"
  assert_line "  session trash."
  _term_size() { printf '24 80'; }
  # With one session the line is 79 columns: it ends one column short of
  # the window's last and stays whole.
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  rm -f "$SDIR/${U2}.jsonl"
  run _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR"
  run sed "$plain" <<< "$output"
  assert_line "  1 session. Act on it with cleat session rename <id> or cleat session rm <id>."
  # In the window the plain list is for it is folded as the line of two
  # sessions is. The narrow scene has three sessions, so nothing else
  # showed this line folded.
  _term_size() { printf '24 39'; }
  run _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR"
  run sed "$plain" <<< "$output"
  assert_line "  1 session. Act on it with cleat"
  assert_line "  session rename <id> or cleat session"
  assert_line "  rm <id>."
}

@test "sessions: rename refuses a bad title and writes nothing" {
  _pass_gates
  _mk_session "$U1"
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" 'bad"title'
  assert_failure
  assert_output --partial "Not a usable title"
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "(no title)"
}

@test "sessions: rename with no title and no tty refuses instead of prompting" {
  _pass_gates
  _is_interactive() { return 1; }
  _mk_session "$U1"
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" ""
  assert_failure
  assert_output --partial "--title"
}

@test "sessions: every line of a renamed transcript is still valid JSON" {
  _mk_session "$U1"
  _sessions_rename_write "$SDIR" "$U1" "still valid"
  run awk '{ if ($0 !~ /^\{.*\}$/) { print "BAD: " $0; exit 1 } }' "$SDIR/${U1}.jsonl"
  assert_success
}

# ── the picker loop ────────────────────────────────────────────────────────

@test "sessions: q closes the list with nothing printed under it" {
  # Nothing was pending, so there is nothing to call cancelled: the frame
  # stays, one blank line under it. The cursor and echo come back.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  refute_output --partial "Cancelled."
  # The way out, after the one paint: down the frame's seven lines less one,
  # two newlines, the cursor shown. Nothing after it.
  assert_output --regexp $'\033\\[J\r\033\\[6A\033\\[6B\r\n\n\033\\[\\?25h$'
}

@test "sessions: an unknown key is a no-op and does not close the picker" {
  # Every printable key except q collapses to OTHER, and OTHER must fall
  # through to a redraw. Mapping it to cancel is the v1.2.0 bug.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys OTHER OTHER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  # Three keys were read, each after a paint of the list. The screen was
  # closed once, by the third.
  assert_equal "$(_hint_count)" 3
  run cat "$TEST_TEMP/kp"
  assert_output 3
}

@test "sessions: Enter opens the menu in the list's place and q there closes the whole screen" {
  # Ruling R1 of the screen kit's plan: q leaves the whole screen from any
  # depth. Until 2026-11 it went back to the list from the menu.
  _mk_session "$U1" "pick me"
  printf '1\t1\t%s\tpick me\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER QUIT OTHER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Give this session a name you will recognise"
  refute_output --partial "Cancelled."
  # The menu stays, one blank line under it: down its eight lines less one,
  # two newlines, the cursor shown. Nothing after it.
  assert_output --regexp $'\033\\[J\r\033\\[7A\033\\[7B\r\n\n\033\\[\\?25h$'
  # The list was painted once and never again: q in the menu was the last
  # key read.
  assert_equal "$(_hint_count)" 1
  run cat "$TEST_TEMP/kp"
  assert_output 2
}

@test "sessions: the menu's third row goes back to the list and changes nothing" {
  # Every gate is open and a question would be answered yes, so a third row
  # read as any other would delete the session.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  refute_output --partial "Cancelled."
  refute_output --partial "This removes session"
  refute_output --partial "New name"
  # The list stood before the menu and again after it.
  assert_equal "$(_hint_count)" 2
  run cat "$TEST_TEMP/kp"
  assert_output 5
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: in the menu down and up move the cursor between its three rows and stop at both ends" {
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  # Enter, then up on the first row, down three times and up once. The row
  # under the cursor in each of the six frames of the menu.
  _tui_keys ENTER UP DOWN DOWN DOWN UP QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" | grep '^  ▸ [RDC][a-z]*  ' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([A-Za-z]*\)  .*$/\1/' "$TEST_TEMP/marks"
  assert_output "Rename
Rename
Delete
Cancel
Cancel
Delete"
}

@test "sessions: the menu opens on its first row every time, whatever row it was left on" {
  # A menu that came back on Delete because it was left there would have a
  # second enter delete: the row enter takes must be the one a person saw
  # the menu open on.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ESC ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" | grep '^  ▸ [RDC][a-z]*  ' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([A-Za-z]*\)  .*$/\1/' "$TEST_TEMP/marks"
  assert_output "Rename
Delete
Rename"
}

@test "sessions: the action screen can delete the selected session" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  [ ! -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: the cursor cannot leave the list" {
  # Up on the first row and down on the last stay where they are, so enter
  # always acts on a row that is drawn: here the last of three, whose menu
  # opens under its own title.
  local now
  now="$(date +%s)"
  printf '%s\t1\t%s\tfirst\n%s\t1\t%s\tsecond\n%s\t1\t33333333-1111-2222-3333-444444444444\tthird\n' "$now" "$U1" "$now" "$U2" "$now" > "$TEST_TEMP/rows"
  _tui_keys UP UP QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_equal "$(printf '%s\n' "$output" | grep -c '^  ▸ just now       1 KB 11111111  first$')" 3
  refute_output --partial "▸ just now       1 KB 22222222"
  _tui_keys DOWN DOWN DOWN DOWN DOWN ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_equal "$(printf '%s\n' "$output" | grep -c '^  ▸ just now       1 KB 33333333  third$')" 4
  assert_line "  third"
  assert_line "  33333333-1111-2222-3333-444444444444  1 KB apparent"
  # And up moves it one row back: the id under the cursor in each of the
  # four frames of down, down, up.
  _tui_keys DOWN DOWN UP QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" | grep '▸' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ .* \([0-9a-f]\{8\}\)  .*$/\1/' "$TEST_TEMP/marks"
  assert_output "11111111
22222222
33333333
22222222"
}

@test "sessions: the text fallback lists without a tty and offers the verbs" {
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  run _sessions_picker_text "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "11111111"
  assert_output --partial "cleat session rm"
}

# ── terminal state ─────────────────────────────────────────────────────────
#
# The picker suppresses the terminal's own echo for its key loops, because any
# key byte arriving while the loop is not inside `read` is echoed by the tty and
# lands in the middle of the frame as `^[[B`. Restoring is the part that has to
# be right: a cleat that exits leaving the terminal unable to echo what you type
# would be a worse bug than the one being fixed.

@test "sessions: echo-off saves the whole termios state, not just a flag" {
  # Restoring with a bare `stty echo` would discard every other setting the
  # user had. The saved value is what `stty -g` returned.
  _is_tty() { return 0; }
  stty() { case "$1" in -g) echo "SAVED-STATE" ;; *) echo "stty $*" >> "$TEST_TEMP/stty.log" ;; esac; }
  _ui_echo_off
  [ "$_UI_STTY" = "SAVED-STATE" ]
  run cat "$TEST_TEMP/stty.log"
  assert_output --partial "stty -echo"
}

@test "sessions: echo-restore puts the saved state back verbatim" {
  _is_tty() { return 0; }
  _UI_STTY="SAVED-STATE"
  stty() { echo "stty $*" >> "$TEST_TEMP/stty.log"; }
  _ui_echo_restore
  run cat "$TEST_TEMP/stty.log"
  assert_output --partial "stty SAVED-STATE"
  # Cleared, so a second restore cannot re-apply a stale state.
  [ -z "$_UI_STTY" ]
}

@test "sessions: echo-restore falls back to plain echo when nothing was saved" {
  # Belt and braces: if the save failed, the terminal must still end up usable.
  _is_tty() { return 0; }
  _UI_STTY=""
  stty() { echo "stty $*" >> "$TEST_TEMP/stty.log"; }
  _ui_echo_restore
  run cat "$TEST_TEMP/stty.log"
  assert_output --partial "stty echo"
}

@test "sessions: echo handling is a no-op without a terminal" {
  _is_tty() { return 1; }
  stty() { echo "CALLED" >> "$TEST_TEMP/stty.log"; }
  _ui_echo_off
  _ui_echo_restore
  [ ! -f "$TEST_TEMP/stty.log" ]
}

# ── the narrow-terminal fallback ───────────────────────────────────────────

@test "sessions: a window too narrow for a row gets the plain list" {
  # Below the minimum every row would wrap into two physical lines while the
  # redraw moves up one, walking the frame down the window. A plain list is
  # the honest answer, not a broken picker: no frame is painted, no key is
  # read and the head stands above the list.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 39; }
  _tui_keys ENTER ENTER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  refute_output --partial "$(printf '\033')[J"
  refute_output --partial "$(printf '\033')[?25l"
  assert_output --partial "Claude sessions"
  assert_output --partial "1 session. Act on it with"
  run cat "$TEST_TEMP/kp"
  assert_output 0
}

@test "sessions: a window too small says so once before the plain list, at open and when it becomes too small while the list stands" {
  # Until 2026-12 the plain list came with no word and read as a crash.
  _mk_rows 3
  local size
  # At open: too few rows, then too few columns.
  for size in "8 100" "24 39"; do
    eval "_term_rows() { echo ${size% *}; }; _term_cols() { echo ${size#* }; }"
    _tui_keys QUIT
    _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 1
    # Under one blank line, with the mark of a note, before the head.
    run _shown "$TEST_TEMP/tui.out"
    assert_line --index 0 "  ▸ $UI_SMALL_LINE"
    assert_line --index 1 "  Claude sessions (proj)"
  done
  # While the list stands and while the menu stands: once, after the frame
  # was erased and before the head of the plain list.
  for size in "DOWN RESIZE:24x30" "ENTER RESIZE:8x100"; do
    _term_rows() { echo 24; }; _term_cols() { echo 100; }
    _tui_keys_resizing $size DOWN QUIT
    _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 1
    run grep -c $'\r\033\[1A\033\[J\033\[?25h$' "$TEST_TEMP/tui.out"
    assert_output 1
    run awk '/\033\[1A\033\[J/ { e = NR } /The window is too small/ { s = NR } /Claude sessions/ { h = NR } END { print (e < s && s < h) }' "$TEST_TEMP/tui.out"
    assert_output 1
  done
  # A screen that closes for another reason says nothing.
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
  run ui_small_count "$TEST_TEMP/tui.out"
  assert_output 0
}

@test "sessions: where the terminal is why no list is drawn nothing is said and the plain list is the same bytes" {
  _mk_rows 3
  _term_rows() { echo 8; }; _term_cols() { echo 39; }
  # The plain form as a script gets it: setup says yes for the terminal,
  # where the rows would be cut to the window.
  _ui_terminal() { return 1; }
  _sessions_picker_plain "$SDIR" "$TEST_TEMP/proj" "main" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/plain.out"
  local why
  for why in pipe dumb unsized; do
    ui_not_drawn_for "$why"
    _tui_keys QUIT
    _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 0
    run cmp "$TEST_TEMP/plain.out" "$TEST_TEMP/tui.out"
    assert_success
  done
}

@test "sessions: on a terminal the rows of the plain list are cut to the window by columns, off one they are whole" {
  ui_utf8
  _mk_session "$U1"
  _mk_session "$U2"
  # A title of wide characters and one of ASCII, each longer than a window.
  printf '1\t1\t%s\t%s\n2\t1\t%s\t%s\n' "$U1" "漢字のタイトルはとても長いのでこの窓には収まりません" "$U2" "an ascii title that is much longer than the window it is printed in" > "$TEST_TEMP/rows"
  local plain=$'s/\033\\[[0-9;]*m//g'
  # The real check of a terminal, from the file: setup says yes for it.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p' "$CLI")"
  _term_size() { printf '24 30'; }
  TERM=xterm-256color
  # Off a terminal: whole, the bytes of the row as before.
  _is_tty() { return 1; }
  _is_interactive() { return 1; }
  _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR" > "$TEST_TEMP/whole.out"
  run sed "$plain" "$TEST_TEMP/whole.out"
  assert_output --partial "  an ascii title that is much longer than the window it is printed in"
  assert_output --partial "漢字のタイトルはとても長いのでこの窓には収まりません"
  # A terminal that told its size but takes no escape sequence (TERM dumb
  # or empty) gets the rows in the same bytes as off one: no row is cut.
  # The two rows only: the line under them is folded on any terminal that
  # told its size, as it was before the rows were cut.
  head -n 2 "$TEST_TEMP/whole.out" > "$TEST_TEMP/whole.rows"
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
  local term
  for term in dumb ""; do
    TERM="$term"
    _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR" > "$TEST_TEMP/dumb.out"
    head -n 2 "$TEST_TEMP/dumb.out" > "$TEST_TEMP/dumb.rows"
    run cmp "$TEST_TEMP/whole.rows" "$TEST_TEMP/dumb.rows"
    assert_success
  done
  TERM=xterm-256color
  # On a terminal that told its size: each row ends before the last column,
  # by the columns the kit budgets, cut with … and never through a character.
  local cols
  for cols in 60 39 30 20; do
    _term_size() { printf '24 %s' "$cols"; }
    _sessions_picker_text "$TEST_TEMP/rows" 2 "$SDIR" > "$TEST_TEMP/plain.out"
    sed "$plain" "$TEST_TEMP/plain.out" | grep -E '^    [0-9]' > "$TEST_TEMP/rows.out" || true
    run wc -l < "$TEST_TEMP/rows.out"
    assert_output --regexp '^ *2$'
    run _rows_widest "$TEST_TEMP/rows.out"
    assert [ "$output" -le $(( cols - 1 )) ]
    run grep -c '…$' "$TEST_TEMP/rows.out"
    assert_output 2
    # The id stays dim where the row still holds it.
    if [ "$cols" -ge 40 ]; then
      run grep -c $'\033\[2m'"${U1:0:8}"$'\033\[0m' "$TEST_TEMP/plain.out"
      assert_output 1
    fi
  done
  # A row that fits is the same bytes on a terminal as off one.
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _term_size() { printf '24 80'; }
  _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR" > "$TEST_TEMP/on.out"
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR" > "$TEST_TEMP/off.out"
  run cmp "$TEST_TEMP/on.out" "$TEST_TEMP/off.out"
  assert_success
}

@test "sessions: a window of 40 columns and 9 rows gets the drawn list, one row or one column less the plain one" {
  # The two boundaries of the drawn screen, each from both sides.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  local size
  for size in "9 40" "24 40" "9 200"; do
    eval "_term_rows() { echo ${size% *}; }; _term_cols() { echo ${size#* }; }"
    _tui_keys QUIT
    run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
    assert_success
    assert_output --partial "$(printf '\033')[J"
    refute_output --partial "Act on it with"
  done
  for size in "8 40" "9 39" "8 200"; do
    eval "_term_rows() { echo ${size% *}; }; _term_cols() { echo ${size#* }; }"
    _tui_keys QUIT
    run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
    assert_success
    refute_output --partial "$(printf '\033')[J"
    assert_output --partial "Act on it with"
  done
}

@test "sessions: the least width is read from the window as it is, not from the floor of 40 a layout is given" {
  # _term_cols floors at 40 for a renderer's benefit, so asking IT whether the
  # terminal is narrow can never answer yes. The screen kit asks for the real
  # width.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _term_size() { echo "24 20"; }
  run _term_cols
  assert_output "40"
  _tui_keys QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  refute_output --partial "$(printf '\033')[J"
  assert_output --partial "Act on it with"
  # No line of the head is wider than the window it was printed in. The head
  # is the title and the path under it, below the line that says why.
  awk '/Claude sessions/ { f = 2 } f && f--' <<< "$output" > "$TEST_TEMP/head.out"
  run wc -l < "$TEST_TEMP/head.out"
  assert_output --regexp '^ *2$'
  [ "$(_widest_budget "$TEST_TEMP/head.out")" -le 19 ]
}

@test "sessions: the minimum width is the row layout's own budget" {
  # 34 columns of fixed matter plus a title worth reading. If this constant
  # drops below the fixed matter the picker renders rows it cannot fit.
  [ "$_SESSIONS_MIN_COLS" -ge 35 ]
}

# ── the metadata columns ───────────────────────────────────────────────────

@test "sessions: a window made shorter while the list stands shows fewer rows after the next key, the cursor among them" {
  # The kit reads the window again once the terminal said it was resized and
  # the frame then sizes its viewport to it. The clamp follows that measure:
  # a cursor left under the last drawn row would have enter act on a session
  # nobody sees. Each paint ends in an erase to the end of the screen, which
  # takes what the taller frame left below the shorter one.
  _mk_rows 40
  _term_cols() { echo 100; }
  _term_rows() { echo 30; }
  # Down to row 21, the last of the 22 a window of 30 rows shows.
  _tui_keys_resizing DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN RESIZE:14x100 ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  1-22 of 40"
  # 14 rows hold six sessions. The window moved to keep row 21 in it.
  assert_line "  17-22 of 40"
  assert_line --regexp '^  ▸ [0-9]+d ago +1 MB 00000021  row 21$'
  # Enter then opened the menu of that row and of no other.
  assert_line "  row 21"
  assert_line "  00000021-1111-2222-3333-444444444444  1 MB apparent"
  # The shorter frame: its twelve lines, then the erase of what stood below.
  run grep -c $'\033\\[J\r\033\\[11A' "$TEST_TEMP/tui.out"
  assert_output 1
}

# ── hardening: defects found by adversarial audit ──────────────────────────

@test "sessions: rename refuses a symlinked transcript and never writes the target" {
  # The delete path always checked containment; the rename path did not, and a
  # rename APPENDS. A <uuid>.jsonl symlink planted from inside the box (that
  # directory is mounted read-write into the container by design) would have
  # made the host append a record to whatever it pointed at, then restore the
  # victim's mtime so nothing looked disturbed.
  _pass_gates
  echo "VICTIM" > "$TEST_TEMP/victim"
  ln -s "$TEST_TEMP/victim" "$SDIR/${U1}.jsonl"
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" "pwned"
  assert_failure
  # The pre-prompt check is the one that refuses. The writer checks again at
  # write time, and without this line that second check would hide the first.
  assert_output --partial "does not resolve to a file in this project's session directory"
  run cat "$TEST_TEMP/victim"
  assert_output "VICTIM"
}

@test "sessions: an absurd age cannot push the id and the title out of their columns" {
  # printf '%-9s' pads to nine and never truncates to it, so a 1998-or-earlier
  # mtime renders "20707d ago" (ten) and its row stood one column to the right
  # of every other. The age is held to nine columns.
  printf '1\t1024\t%s\told one\n%s\t1024\t%s\tnew one\n' "$U1" "$(date +%s)" "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 60; }
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 2 --regexp '^  ▸ [0-9]{5}d ag      1 MB 11111111  old one$'
  assert_line --index 3 "    just now       1 MB 22222222  new one"
  # The plain list holds its rows to the same columns.
  _sessions_picker_text "$TEST_TEMP/rows" 2 | sed $'s/\033\\[[0-9;]*m//g' > "$TEST_TEMP/plain.txt"
  run sed -n '1,2p' "$TEST_TEMP/plain.txt"
  assert_line --index 0 --regexp '^    [0-9]{5}d ag      1 MB 11111111  old one$'
  assert_line --index 1 "    just now       1 MB 22222222  new one"
}

@test "sessions: an absurd size cannot push the id and the title out of their columns either" {
  # A size that reads 95367431641 GB, fourteen characters.
  printf '%s\t99999999999999999\t%s\thuge one\n%s\t1024\t%s\tsmall one\n' "$(date +%s)" "$U1" "$(date +%s)" "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 60; }
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  # The size is held to nine columns: its row keeps the id in column 25.
  assert_line --index 2 "  ▸ just now  953674316 11111111  huge one"
  assert_line --index 3 "    just now       1 MB 22222222  small one"
}

@test "sessions: the sidecar title is read through the same window as the transcript" {
  # The sidecar is written inside the box, so an unbounded read here is an
  # in-box agent's lever on host memory. The transcript was windowed and this
  # was not.
  _mk_session "$U1"
  mkdir -p "$SDIR/$U1"
  {
    printf '{"pad":"'
    head -c 200000 /dev/zero | tr '\0' 'x'
    printf '","customTitle":"buried"}\n'
  } > "$SDIR/$U1/custom-title.json"
  run _sessions_title_for "$SDIR" "$U1"
  assert_success
  refute_output "buried"
}

@test "sessions: a symlinked sidecar title file is refused, not followed" {
  _mk_session "$U1"
  mkdir -p "$SDIR/$U1"
  printf '{"customTitle":"from elsewhere"}\n' > "$TEST_TEMP/elsewhere.json"
  ln -s "$TEST_TEMP/elsewhere.json" "$SDIR/$U1/custom-title.json"
  run _sessions_title_for "$SDIR" "$U1"
  assert_success
  refute_output "from elsewhere"
}

@test "sessions: a symlinked trash directory is refused" {
  # A symlink at the trash would relocate a deleted session somewhere else
  # while the delete reported success. Every source path is contained, and so
  # is the target, even though the trash is now outside every mount.
  mkdir -p "$TEST_TEMP/outside" "${TRASH%/*}"
  ln -s "$TEST_TEMP/outside" "$TRASH"
  run _sessions_trash_dir "$SDIR"
  assert_failure
}

@test "sessions: a delete refuses rather than trashing through a symlinked trash" {
  _pass_gates
  _mk_session "$U1" "doomed"
  mkdir -p "$TEST_TEMP/outside" "${TRASH%/*}"
  ln -s "$TEST_TEMP/outside" "$TRASH"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_failure
  # The transcript stays put and nothing lands outside the session directory.
  [ -f "$SDIR/${U1}.jsonl" ]
  [ -z "$(ls -A "$TEST_TEMP/outside")" ]
}

@test "sessions: trashed items outside the key dir do not collide with the sidecar" {
  # Six of the ten delete-set paths end in a bare <uuid>. A flat basename made
  # the first land as a directory and every later one get moved INSIDE it, so
  # the bytes were buried rather than trashed and restore could never find them.
  _pass_gates
  _mk_session "$U1"
  mkdir -p "$SDIR/$U1"; echo "sidecar" > "$SDIR/$U1/marker"
  mkdir -p "$HOME/.claude/session-env/$U1"; echo "env" > "$HOME/.claude/session-env/$U1/marker"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_success
  # The sidecar keeps its own name, because that is what restore looks for.
  [ -f "$TRASH/"*"-$U1/$U1/marker" ]
  # The session-env copy must be a SIBLING of the sidecar, not buried inside it.
  # Asserting only that both markers exist proves nothing: under the collision
  # both DO exist, one nested in the other, which is the bug.
  local nested
  nested="$(find "$TRASH" -path "*/$U1/$U1/*" -name marker | wc -l | tr -d ' ')"
  [ "$nested" -eq 0 ]
  local siblings
  siblings="$(find "$TRASH" -mindepth 2 -maxdepth 3 -name marker | wc -l | tr -d ' ')"
  [ "$siblings" -eq 2 ]
}

@test "sessions: restore refuses an ambiguous prefix instead of picking one" {
  # Same rule the delete path follows. A restore that silently picks one of two
  # conversations is the same class of mistake as a delete that does.
  local A="aaaaaaaa-1111-2222-3333-444444444444"
  local B="aaaaaaaa-1111-2222-3333-555555555555"
  mkdir -p "$TRASH/100-$A" "$TRASH/200-$B"
  run _sessions_restore_resolve "$SDIR" "aaaaaaaa"
  [ "$status" -eq 4 ]
}

@test "sessions: restore still resolves an unambiguous prefix" {
  mkdir -p "$TRASH/100-$U1"
  run _sessions_restore_resolve "$SDIR" "11111111"
  assert_success
  assert_output "$U1"
}

@test "sessions: a huge title cannot scroll the delete confirmation off screen" {
  # The frame clamps the title to the row budget; the line-oriented echo sites
  # did not, so a long title wrapped and pushed the line naming the session id
  # and its size off an 80x24 screen. That is the line a user reads before
  # answering a destructive prompt.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 1; }
  _term_cols() { echo 80; }
  local long
  long="$(printf 'T%.0s' $(seq 1 3000))"
  _mk_session "$U1" "$long"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  assert_success
  # Every rendered line fits one row, so the headline stays on screen.
  local l plain
  for l in "${lines[@]}"; do
    plain="$(printf '%s' "$l" | sed 's/'"$(printf '\033')"'\[[0-9;]*[mK]//g; s/…/./g')"
    [ "${#plain}" -le 80 ]
  done
}

@test "sessions: every paint moves up exactly the lines its frame wrote, less the one the cursor ends on" {
  # THE invariant. If the cursor-up count and the frame's physical line count
  # ever disagree, the frame walks down the screen one row per keypress and
  # leaves stale frames behind. A frame of N lines ends no line after its
  # last, so the cursor is N-1 rows under its first. Held here for the list,
  # for its menu and for the trash, each with another height.
  _mk_rows 40
  _mk_trashed "$U1" 1789000000 "gone"
  _term_cols() { echo 100; }
  _term_rows() { echo 24; }
  _tui_keys DOWN DOWN ENTER DOWN ESC RIGHT LEFT QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 \
    > "$TEST_TEMP/tui.out" 2>&1
  # One record a paint: it ends in the erase below the frame, the return to
  # column 1 and the way up. Its lines each end in an erase to the end of
  # the line, so the count of those is the frame's height.
  run awk '
    BEGIN { RS = "\033\\[J\r\033\\["; }
    NR > 1 { up = $0; sub(/A.*/, "", up); print lines - 1 " " up }
    { lines = gsub(/\033\[K/, "") }
  ' "$TEST_TEMP/tui.out"
  assert_success
  # The list is 22 lines at 24 rows, the menu 8 and the trash with its one
  # session 7. Eight keys, so eight paints.
  assert_output "21 21
21 21
21 21
7 7
7 7
21 21
6 6
21 21"
}

@test "sessions: a stray blank line in the frame is caught, not silently counted" {
  # Proves _draw_lines does what the other line-count tests rely on. bats'
  # lines[] would report the same number with or without the blank. The
  # count of the real frame is held too, 9 lines for three rows, so a draw
  # that wrote nothing cannot pass: until 2026-11 this test called a function
  # the screen kit had taken away and compared 1 with 0 + 1.
  _mk_rows 3
  _term_cols() { echo 100; }; _term_rows() { echo 24; }
  run _draw_lines _frame "$TEST_TEMP/rows"
  assert_output 9
  _sessions_frame_with_blank() { _frame "$@"; printf '\n'; }
  run _draw_lines _sessions_frame_with_blank "$TEST_TEMP/rows"
  assert_output 10
}

@test "sessions: a window made too narrow while the list stands gets the plain list in the frame's place" {
  # The gate at the start only runs at the start. A window narrowed below the
  # layout's minimum while the screen is open would otherwise keep drawing
  # rows that wrap. A wrapped row walks the frame one row per keypress with
  # no way to recover its first line. The frame is erased and the plain
  # list is printed where it stood. Until 2026-11 the screen left with the
  # words Window too narrow and no list at all.
  _mk_rows 20
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys_resizing DOWN RESIZE:24x30 ENTER ENTER
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 20 > "$TEST_TEMP/tui.out"
  # The frame was drawn first, which is what proves the loop got there.
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  ↑/↓ move  ⏎ rename or delete  q close"
  assert_line "  20 sessions. Act on one with cleat session rename <id> or cleat session rm <id>."
  refute_output --partial "too narrow"
  # Erased from the blank line the screen opened under, the cursor shown,
  # then the head of the plain list under one blank line.
  run grep -c $'\033\\[21A\r\033\\[1A\033\\[J\033\\[?25h$' "$TEST_TEMP/tui.out"
  assert_output 1
  # Two keys were read and the two enters after them never were.
  run cat "$TEST_TEMP/kp"
  assert_output 2
}

@test "sessions: the frame normalises a hostile cursor and offset instead of aborting" {
  # A negative offset reaches an array subscript, which aborts the shell on
  # bash 3.2 and silently renders the wrong rows on bash 5.
  _mk_rows 5
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  # A negative offset must be clamped to 0, so the first drawn row is row 0.
  # On bash 5 a negative subscript silently indexes from the END of the array,
  # so asserting only "it did not crash" proves nothing: check the content.
  _SESS_CURSOR=-3
  _SESS_OFFSET=-7
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 2 --regexp '^  ▸ [0-9]+d ago +1 MB 00000000  row 0$'
  assert_equal "${#lines[@]}" 9
  _SESS_CURSOR=""
  _SESS_OFFSET=""
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 2 --regexp '^  ▸ [0-9]+d ago +1 MB 00000000  row 0$'
  _SESS_CURSOR=99
  _SESS_OFFSET=99
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 6 --regexp '^  ▸ [0-9]+d ago +1 MB 00000004  row 4$'
}

@test "sessions: a failure during the row load still restores the terminal" {
  # The window between `stty -echo` and the trap going up was not theoretical:
  # the load shells out to du and date, and under set -e a failing pipeline in
  # there exited the CLI with the terminal unable to echo. The region, whose
  # EXIT trap gives the terminal back, has to open before the load, not after.
  #
  # At the top level of a shell of its own, as cleat runs: under `run` the
  # screen would be in a subshell, where the EXIT trap is not the kit's to
  # set. A real `exit`, not a `return`: only an exit proves the EXIT trap is
  # what put the terminal back.
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  : > "$TEST_TEMP/stty.log"
  run bash -c '
    source "$1"
    LOG="$3"
    _ui_terminal() { return 0; }
    _is_tty() { return 0; }
    _term_rows() { echo 24; }
    _term_cols() { echo 80; }
    stty() { case "$1" in -g) echo "SAVED" ;; *) echo "stty $*" >> "$LOG" ;; esac; }
    _sessions_load_rows() { exit 7; }
    _sessions_picker_tui "$2/sdir" "$2/proj" main cleat-x "$2/rows" 1
  ' _ "$CLI" "$TEST_TEMP" "$TEST_TEMP/stty.log"
  assert_equal "$status" 7
  # The cursor is shown again on the way out.
  assert_output --partial "$(printf '\033')[?25h"
  run cat "$TEST_TEMP/stty.log"
  assert_line --index 0 "stty -echo"
  assert_line --index 1 "stty SAVED"
}

@test "sessions: an empty list restores the terminal and clears its traps" {
  _is_tty() { return 0; }
  : > "$TEST_TEMP/stty.log"
  stty() { case "$1" in -g) echo "SAVED" ;; *) echo "stty $*" >> "$TEST_TEMP/stty.log" ;; esac; }
  : > "$TEST_TEMP/rows"
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0
  assert_success
  run cat "$TEST_TEMP/stty.log"
  assert_output --partial "stty SAVED"
}

# ── staying in the tool ────────────────────────────────────────────────────
#
# The first cut of this feature ended the verb on every action: rename one
# session and you were back at a shell prompt, with the list you were reading
# gone. Everything below pins the second pass, where an action redraws the list
# you were already on and leaves the cursor where it was.
#
# "Did it come back?" is asserted by counting the frame's hint line, which is
# printed exactly once per frame and by nothing else.

# Counts LIST frames. Deliberately not "↑/↓ move", which the action screen's
# own hint carries too: counting that made a picker that exits after one rename
# look like a picker that came back.
_hint_count() { printf '%s\n' "$output" | grep -c "⏎ rename or delete"; }

# Widest line of a draw, in COLUMNS. Every multibyte glyph the frame can print
# is folded to one ASCII byte first: awk's length() counts bytes under the C
# locale the suite runs in, so measuring the raw output would report the hint
# line as half again as wide as it paints. BSD sed has no \x1b either, hence the
# $'...' literal for the escape.
_widest_col() {
  sed $'s/\033\\[[0-9;]*[A-Za-z]//g' "$1" \
    | sed 's/↑/^/g; s/↓/v/g; s/⏎/E/g; s/→/>/g; s/←/</g; s/…/./g; s/▸/>/g; s/·/./g' \
    | awk '{ n = length($0); if (n > m) m = n } END { print m + 0 }'
}

_mk_trashed() {   # $1 = uuid, $2 = stamp, $3 = title
  local uuid="$1" stamp="${2:-1789000000}" title="${3:-}"
  mkdir -p "$TRASH/${stamp}-${uuid}"
  {
    printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid"
    if [[ -n "$title" ]]; then
      printf '{"type":"custom-title","customTitle":"%s","sessionId":"%s"}\n' "$title" "$uuid"
    fi
  } > "$TRASH/${stamp}-${uuid}/${uuid}.jsonl"
}

@test "sessions: a rename redraws the list instead of ending the verb" {
  _pass_gates
  _is_interactive() { return 0; }
  _mk_session "$U1" "before"
  _mk_session "$U2" "other"
  printf '1\t1\t%s\tbefore\n2\t1\t%s\tother\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _tui_keys ENTER ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2 <<< "renamed"
  assert_success
  [ "$(_hint_count)" -ge 2 ]
}

@test "sessions: a rename updates the row it came back to" {
  _pass_gates
  _is_interactive() { return 0; }
  _mk_session "$U1" "before"
  printf '1\t1\t%s\tbefore\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 <<< "after"
  assert_success
  run cat "$TEST_TEMP/rows"
  assert_output --partial "after"
  refute_output --partial "before"
}

@test "sessions: a delete redraws the remaining list rather than leaving" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1" "goes"
  _mk_session "$U2" "stays"
  printf '1\t1\t%s\tgoes\n2\t1\t%s\tstays\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2
  assert_success
  [ "$(_hint_count)" -ge 2 ]
  assert_output --partial "stays"
}

@test "sessions: a delete drops the row from the list it comes back to" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  _mk_session "$U2"
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2
  assert_success
  run cat "$TEST_TEMP/rows"
  refute_output --partial "$U1"
  assert_output --partial "$U2"
}

@test "sessions: the header is reprinted under an action's receipt" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  _mk_session "$U2"
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2
  assert_success
  assert_output --partial "Claude sessions"
}

@test "sessions: q after an action does not claim the run was cancelled" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  _mk_session "$U2"
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2
  assert_success
  refute_output --partial "Cancelled."
}

@test "sessions: backing out of the menu prints nothing and paints the list in its place" {
  # Esc and the left arrow go one level back. The list is painted over the
  # menu from the rows it already holds: no line is printed, the frame is
  # never given up to printed lines and the cursor stays hidden until the
  # screen is closed.
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  local key
  for key in ESC LEFT; do
    _tui_keys ENTER "$key" QUIT
    run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
    assert_success
    refute_output --partial "Cancelled."
    assert_equal "$(_hint_count)" 2
    assert_equal "$(printf '%s' "$output" | grep -o "$(printf '\033')\[?25h" | wc -l | tr -d ' ')" 1
    assert_equal "$(printf '%s' "$output" | grep -o "$(printf '\033')\[J" | wc -l | tr -d ' ')" 3
    run cat "$TEST_TEMP/kp"
    assert_output 3
  done
}

# ── the trash view ─────────────────────────────────────────────────────────

@test "sessions: the right arrow opens the trash view" {
  _mk_session "$U1"
  _mk_trashed "$U2" 1789000000 "deleted one"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys RIGHT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "⏎ restore"
  assert_output --partial "deleted one"
}

@test "sessions: the left arrow does nothing on the live list" {
  _mk_session "$U1"
  _mk_trashed "$U2"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys LEFT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  refute_output --partial "⏎ restore"
}

@test "sessions: the left arrow comes back from the trash to the sessions" {
  _mk_session "$U1" "live one"
  _mk_trashed "$U2" 1789000000 "dead one"
  printf '1\t1\t%s\tlive one\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys RIGHT LEFT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "⏎ rename or delete"
  assert_output --partial "live one"
}

@test "sessions: the trash view restores the selected session" {
  _mk_trashed "$U1" 1789000000 "bring me back"
  : > "$TEST_TEMP/rows"
  printf '1\t1\t%s\tkeeper\n' "$U2" > "$TEST_TEMP/rows"
  _mk_session "$U2"
  _tui_keys RIGHT ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Restored"
  [ -f "$SDIR/${U1}.jsonl" ]
}

@test "sessions: a restore's receipt stands under one blank line and the trash comes back under one more, without the session that left it" {
  _mk_session "$U2"
  _mk_trashed "$U1" 1789000000 "bring me back"
  printf '1\t1\t%s\tkeeper\n' "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys RIGHT ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  # The trash gave way to the receipt, which stands under one blank line.
  run sed -n -e '/⏎ restore/,/Restored/p' -e '/Restored/q' "$TEST_TEMP/shown"
  assert_output "  ↑/↓ move  ⏎ restore  esc back  q close

  ✔ Restored 11111111"
  # Under it one blank line and the trash again, listed anew: it is empty.
  run sed -n '/Restored/,$p' "$TEST_TEMP/shown"
  assert_output "  ✔ Restored 11111111

  Claude sessions (proj)
  ~/.claude/projects/proj-deadbeef

  The trash is empty
  ↑/↓ move  ⏎ restore  esc back  q close"
}

@test "sessions: a restored session is back in the live list" {
  _mk_session "$U2"
  _mk_trashed "$U1" 1789000000 "back again"
  printf '1\t1\t%s\tkeeper\n' "$U2" > "$TEST_TEMP/rows"
  _tui_keys RIGHT ENTER LEFT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  run cat "$TEST_TEMP/rows"
  assert_output --partial "$U1"
  assert_output --partial "$U2"
}

@test "sessions: Enter on an empty trash does not close the picker" {
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys RIGHT ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "The trash is empty"
  refute_output --partial "Restored"
  # No action was reached with no session to act on: nothing was printed in
  # the frame's place and the trash was painted once more for the key.
  refute_output --partial "Could not restore"
  assert_equal "$(printf '%s' "$output" | grep -o "$(printf '\033')\[?25h" | wc -l | tr -d ' ')" 1
}

@test "sessions: deleting the last session shows the trash rather than leaving" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1" "the only one"
  printf '1\t1\t%s\tthe only one\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Showing the trash"
  assert_output --partial "⏎ restore"
}

@test "sessions: an empty list with an empty trash says so and leaves" {
  : > "$TEST_TEMP/rows"
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0
  assert_success
  assert_output --partial "No sessions left in this project."
}

@test "sessions: with no session left the trash is the first level: esc and the left arrow close the screen and the key hints name no way back" {
  # There is no list to go back to. Until 2026-11 esc and the left arrow
  # there went back to a list with nothing in it, which showed the trash
  # again under one more copy of the same line, on every press.
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  local key
  for key in ESC LEFT; do
    rm -rf "$TRASH"
    _mk_trashed "$U1" 1789000000 "the last one"
    : > "$TEST_TEMP/rows"
    _tui_keys OTHER "$key" OTHER OTHER
    _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0 > "$TEST_TEMP/tui.out"
    run _shown "$TEST_TEMP/tui.out"
    assert_equal "$(printf '%s\n' "$output" | grep -c "No sessions left. Showing the trash.")" 1
    assert_line "  ↑/↓ move  ⏎ restore  q close"
    refute_output --partial "esc back"
    # Two keys were read: one that does nothing, then the key that closed
    # the screen. Nothing was printed under the frame it left.
    run cat "$TEST_TEMP/kp"
    assert_output 2
    run tail -c 13 "$TEST_TEMP/tui.out"
    assert_output $'\033[6B\r\n\n\033[?25h'
    assert [ -d "$TRASH/1789000000-$U1" ]
  done
}

@test "sessions: a restore from the trash an emptied list opened on gives the list back to esc. One that fails leaves the trash the first level" {
  _pass_gates
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  local now
  now="$(date +%s)"
  _mk_trashed "$U1" "$now" "comes back"
  _mk_trashed "$U2" "$(( now - 100 ))" "stays"
  : > "$TEST_TEMP/rows"
  # Enter restores the first row. Esc then goes back to the sessions, where
  # the restored one stands. Then q closes.
  _tui_keys ENTER ESC OTHER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  ↑/↓ move  ⏎ restore  q close"
  assert_line "  ↑/↓ move  ⏎ restore  esc back  q close"
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ rename or delete")" 2
  assert_equal "$(printf '%s\n' "$output" | grep -c "No sessions left. Showing the trash.")" 1
  run cat "$TEST_TEMP/kp"
  assert_output 4
  # A restore that is refused gave the list nothing to show: the trash
  # stays the first level and esc closes the screen.
  rm -rf "$TRASH" "$SDIR/$U1.jsonl"
  _mk_trashed "$U1" "$now" "stays too"
  : > "$TEST_TEMP/rows"
  _sessions_do_restore() { echo "REFUSED-RESTORE $2"; _SESS_ACTED=""; return 1; }
  _tui_keys ENTER ESC OTHER
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "REFUSED-RESTORE $U1"
  assert_equal "$(printf '%s\n' "$output" | grep -c "No sessions left. Showing the trash.")" 1
  assert_equal "$(printf '%s\n' "$output" | grep -c "^  ↑/↓ move  ⏎ restore  q close\$")" 2
  refute_output --partial "esc back"
  run cat "$TEST_TEMP/kp"
  assert_output 2
}

@test "sessions: a second run of the screen in one shell has a way back from its trash" {
  # The mark of a trash that is the first level is this run's. One left by a
  # run before would take esc back and the left arrow from a trash that has
  # a list behind it.
  _mk_session "$U1" "live one"
  _mk_trashed "$U2" 1789000000 "dead one"
  printf '1\t1\t%s\tlive one\n' "$U1" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _SESS_FORCED=1
  _tui_keys RIGHT LEFT OTHER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  ↑/↓ move  ⏎ restore  esc back  q close"
  run cat "$TEST_TEMP/kp"
  assert_output 4
}

@test "sessions: each view keeps its own cursor across the trash and back, a right arrow in the trash changes nothing" {
  # The row enter acts on must be the row the cursor was left on. A right
  # arrow in the trash that stored the trash's cursor as the list's own would
  # bring the list back with the cursor on another session.
  local now
  now="$(date +%s)"
  _mk_session "$U1" "one"
  _mk_session "$U2" "two"
  printf '%s\t1\t%s\tone\n%s\t1\t%s\ttwo\n' "$now" "$U1" "$(( now - 10 ))" "$U2" > "$TEST_TEMP/rows"
  _mk_trashed "33333333-1111-2222-3333-444444444444" "$(( now - 100 ))" "gone a"
  _mk_trashed "44444444-1111-2222-3333-444444444444" "$(( now - 200 ))" "gone b"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  # Down among the sessions (two), into the trash, down there (gone b), a
  # right arrow that does nothing, back, into the trash again and back. The
  # row under the cursor in each of the eight frames.
  _tui_keys DOWN RIGHT DOWN RIGHT LEFT RIGHT ESC QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" | grep '▸' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ .*  \([a-z ]*\)$/\1/' "$TEST_TEMP/marks"
  assert_output "one
two
gone a
gone b
gone b
two
gone b
two"
  run cat "$TEST_TEMP/kp"
  assert_output 8
}

@test "sessions: the plain list of a list that was emptied says no sessions are left, under one blank line" {
  # The last session deleted and the window then made too small for the
  # trash the screen showed: no row is loaded. Until 2026-11 the plain list
  # then read 0 sessions. Act on one with, under two blank lines.
  _mk_trashed "$U1" 1789000000 "the last one"
  : > "$TEST_TEMP/rows"
  _sessions_picker_plain "$SDIR" "$TEST_TEMP/proj" main "$TEST_TEMP/rows" 0 | sed $'s/\033\\[[0-9;]*m//g' > "$TEST_TEMP/plain.txt"
  run sed -n '2,$p' "$TEST_TEMP/plain.txt"
  assert_output --regexp $'^  Claude sessions \\(proj\\)\n  [^\n]*\n\n  No sessions left in this project\\.\n  1 in the trash\\. See them with cleat session trash\\.$'
  refute_output --partial "0 sessions"
  # Through the screen: the trash an emptied list opened on, in a window
  # made too narrow for it.
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys_resizing RESIZE:24x39 OTHER
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  No sessions left in this project."
  refute_output --partial "0 sessions"
}

# ── the trash scan ─────────────────────────────────────────────────────────

@test "sessions: the trash scan emits one row per trashed session" {
  _mk_trashed "$U1" 1789000000 "gone"
  run _sessions_trash_scan "$SDIR"
  assert_success
  assert_output --partial "$U1"
  assert_output --partial "gone"
}

@test "sessions: the trash scan dates a row by when it was deleted" {
  _mk_trashed "$U1" 1700000000 "old delete"
  run _sessions_trash_scan "$SDIR"
  assert_success
  [ "$(printf '%s' "$output" | cut -f1)" = "1700000000" ]
}

@test "sessions: the trash scan ignores anything not named epoch-uuid" {
  mkdir -p "$TRASH/not-a-session" "$TRASH/abc-$U1" \
           "$TRASH/100-notauuid"
  run _sessions_trash_scan "$SDIR"
  assert_success
  assert_output ""
}

@test "sessions: the trash scan is newest deletion first" {
  _mk_trashed "$U1" 100 "older"
  _mk_trashed "$U2" 200 "newer"
  run _sessions_trash_scan_sorted "$SDIR"
  assert_success
  [ "$(printf '%s\n' "$output" | head -1 | cut -f3)" = "$U2" ]
}

@test "sessions: the trash scan of a missing trash prints nothing" {
  run _sessions_trash_scan "$SDIR"
  assert_success
  assert_output ""
}

@test "sessions: the trash scan refuses a symlinked trash directory" {
  mkdir -p "$TEST_TEMP/outside/1-$U1" "${TRASH%/*}"
  ln -s "$TEST_TEMP/outside" "$TRASH"
  run _sessions_trash_scan "$SDIR"
  assert_success
  assert_output ""
}

@test "sessions: the trash count counts only real entries" {
  _mk_trashed "$U1" 100
  _mk_trashed "$U2" 200
  # not-a-session is rejected by the uuid check, 100-notauuid by the uuid check
  # too, and abc-<uuid> ONLY by the stamp check. All three are needed or one of
  # the two guards can be removed without the count moving.
  mkdir -p "$TRASH/not-a-session" "$TRASH/100-notauuid" \
           "$TRASH/abc-$U1"
  : > "$TRASH/a-file"
  run _sessions_trash_count "$SDIR"
  assert_success
  assert_output "2"
}

@test "sessions: the trash count is zero with no trash at all" {
  run _sessions_trash_count "$SDIR"
  assert_success
  assert_output "0"
}

# ── the counter and hint lines ─────────────────────────────────────────────

@test "sessions: the trash view names itself on the status line" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 1
  _SESS_VIEW="trash"
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 3 "  Trash: 1 item, kept 30 days"
}

@test "sessions: the trash view pluralises and pages" {
  _term_rows() { echo 12; }; _term_cols() { echo 100; }
  _mk_rows 20
  _SESS_VIEW="trash"
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 6 "  Trash: 1-4 of 20, kept 30 days"
  _term_rows() { echo 24; }
  _mk_rows 3
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 5 "  Trash: 3 items, kept 30 days"
}

@test "sessions: an empty trash view says so on the status line and shows no row" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  : > "$TEST_TEMP/rows"
  _SESS_VIEW="trash"
  _frame_text "$TEST_TEMP/rows" > "$TEST_TEMP/frame.txt"
  run sed -n '3,$p' "$TEST_TEMP/frame.txt"
  assert_output "
  The trash is empty
  ↑/↓ move  ⏎ restore  esc back  q close"
}

@test "sessions: the live view advertises the trash only when it holds something" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 2
  _SESS_VIEW="live"
  _SESS_TRASH_N=0
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 4 "  2 sessions"
  _SESS_TRASH_N=3
  run _frame_text "$TEST_TEMP/rows"
  assert_success
  assert_line --index 4 "  2 sessions  → trash (3)"
  _mk_rows 1
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 3 "  1 session  → trash (3)"
  # A list the window cuts says which rows it shows, then the trash.
  _mk_rows 40
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 18 "  1-16 of 40  → trash (3)"
}

@test "sessions: the key hints name what enter does in the view that stands" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 1
  _SESS_VIEW="live"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ rename or delete  q close"
  _SESS_VIEW="trash"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ restore  esc back  q close"
}

@test "sessions: in the narrowest window the key hints of both views fit and name the key that leaves" {
  # _SESSIONS_MIN_COLS is the width below which the screen is not drawn, so a
  # line wider than that wraps on the narrowest SUPPORTED terminal. A wrapped
  # line walks the whole frame down the screen one row per keypress.
  # The kit budgets the two arrows of the first hint two columns each and
  # writes no last column, so the three words of the sessions need 42
  # columns. Under that enter is named by one word. Cut from its end instead
  # the line would lose the key that leaves.
  _term_rows() { echo 24; }
  _mk_rows 1
  _SESS_TRASH_N=9
  local v
  for v in live trash; do
    _SESS_VIEW="$v"
    _term_cols() { echo "$_SESSIONS_MIN_COLS"; }
    _frame "$TEST_TEMP/rows" > "$TEST_TEMP/frame.out"
    run _widest_budget "$TEST_TEMP/frame.out"
    assert_output 39
  done
  _SESS_VIEW="live"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ open  q close"
  _term_cols() { echo 41; }
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ open  q close"
  _term_cols() { echo 42; }
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ rename or delete  q close"
  # The trash at 40 columns: esc back gives way, the key that leaves stays.
  _SESS_VIEW="trash"
  _term_cols() { echo 40; }
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 4 "  ↑/↓ move  ⏎ restore  q close"
}

@test "sessions: the view does not change the frame's height" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 3
  _SESS_VIEW="live"
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 9 ]
  _SESS_VIEW="trash"
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 9 ]
}

@test "sessions: the head names the project, its box when it is not main and the session directory from the home directory" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 1
  _sessions_head "$SDIR" "$TEST_TEMP/myproject" "main"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 0 "  Claude sessions (myproject)"
  assert_line --index 1 "  ~/.claude/projects/proj-deadbeef"
  _sessions_head "$SDIR" "$TEST_TEMP/myproject" "feat"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 0 "  Claude sessions (myproject / feat)"
  # A path longer than the window keeps its end, which is the part that
  # tells one project from another.
  _term_cols() { echo 40; }
  _sessions_head "$TEST_TEMP/home/aaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbb/cccccccccc/proj-deadbeef" "$TEST_TEMP/myproject" "main"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 1 "  …bbbbbbbbbb/cccccccccc/proj-deadbeef"
}

@test "sessions: the title is bold and the parenthesis dim, a row is dim before its title off the cursor and bold in its title alone under it" {
  # The bytes of the frame, as the kit's builders colour them. Until 2026-11
  # the age and the size were bold under the cursor too and in the default
  # colour off it.
  local e now
  e="$(printf '\033')"
  now="$(date +%s)"
  printf '%s\t1\t%s\tfirst\n%s\t1\t%s\tsecond\n' "$now" "$U1" "$now" "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _SESS_TRASH_N=0
  run _frame "$TEST_TEMP/rows"
  assert_line --index 0 "  ${e}[1mClaude sessions${e}[0m ${e}[2m(proj)${e}[0m${e}[K"
  assert_line --index 1 "  ${e}[2m~/.claude/projects/proj-deadbeef${e}[0m${e}[K"
  assert_line --index 3 "  ${e}[0;36m▸${e}[0m just now       1 KB 11111111  ${e}[1mfirst${e}[0m${e}[K"
  assert_line --index 4 "    ${e}[2mjust now       1 KB 22222222${e}[0m  second${e}[K"
  assert_line --index 6 "  ${e}[2m2 sessions${e}[0m${e}[K"
  assert_line --index 7 "  ${e}[2m↑/↓ move  ⏎ rename or delete  q close${e}[0m${e}[K"
}

@test "sessions: a backslash in a title is one backslash in the list, in the menu and in the plain list" {
  # A title is model-written text. The frame is written as it is, so the
  # four characters \033 are four characters there and no escape. The plain
  # list prints them the same way, never through echo -e.
  printf '%s\t1\t%s\t%s\n' "$(date +%s)" "$U1" 'C:\new\033[31m' > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 2 '  ▸ just now       1 KB 11111111  C:\new\033[31m'
  run _menu_text "$TEST_TEMP/rows" 0 0
  assert_line --index 0 '  C:\new\033[31m'
  run _sessions_picker_text "$TEST_TEMP/rows" 1
  assert_line --index 0 "    just now       1 KB $(printf '\033[2m')11111111$(printf '\033[0m')  "'C:\new\033[31m'
}

@test "sessions: an escape byte or a carriage return in a title reaches no frame and no plain row" {
  # A title is model-written text in a file the box can write. The loader
  # runs every title through the sanitizer once, so neither frame nor the
  # plain list ever holds a byte that moves the cursor or sets a colour.
  printf '%s\t1\t%s\ta\033[31mred\rFAKE\n' "$(date +%s)" "$U1" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 2 '  ▸ just now       1 KB 11111111  a[31mredFAKE'
  run _menu_text "$TEST_TEMP/rows" 0 0
  assert_line --index 0 '  a[31mredFAKE'
  _sessions_picker_text "$TEST_TEMP/rows" 1 | sed $'s/\033\\[[0-9;]*m//g' > "$TEST_TEMP/plain.txt"
  run sed -n 1p "$TEST_TEMP/plain.txt"
  assert_output '    just now       1 KB 11111111  a[31mredFAKE'
  run grep -c $'\r' "$TEST_TEMP/plain.txt"
  assert_output 0
}

@test "sessions: a directory name with a newline or an escape in it cannot add a line to the frame or colour it" {
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_rows 1
  _sessions_head "$(printf '%s/home/pro\nj-\033[31mred' "$TEST_TEMP")" "$(printf '%s/my\npro\\ject' "$TEST_TEMP")" "main"
  run _frame_text "$TEST_TEMP/rows"
  assert_line --index 0 '  Claude sessions (mypro\ject)'
  assert_line --index 1 "  ~/proj-[31mred"
  refute_output --partial "$(printf '\033')"
  # Seven lines, as for any list of one session.
  [ "$(_draw_lines _frame "$TEST_TEMP/rows")" -eq 7 ]
}

@test "sessions: each view keeps its own cursor across a change of view" {
  local now
  now="$(date +%s)"
  printf '%s\t1\t%s\tfirst\n%s\t1\t%s\tsecond\n%s\t1\t33333333-1111-2222-3333-444444444444\tthird\n' "$now" "$U1" "$now" "$U2" "$now" > "$TEST_TEMP/rows"
  _mk_trashed "44444444-1111-2222-3333-444444444444" "$(( now - 10 ))" "gone a"
  _mk_trashed "55555555-1111-2222-3333-444444444444" "$(( now - 20 ))" "gone b"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  # Down to the third session, into the trash (its first row), down and up
  # again, back (the third session again), into the trash (its first row
  # again). The two cursors never stand on the same row number, so neither
  # view can show the other's.
  _tui_keys DOWN DOWN RIGHT DOWN UP LEFT RIGHT QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 3 > "$TEST_TEMP/tui.out"
  # The id of the row under the cursor in each of the eight frames.
  _shown "$TEST_TEMP/tui.out" | grep '▸' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ .* \([0-9a-f]\{8\}\)  .*$/\1/' "$TEST_TEMP/marks"
  assert_output "11111111
22222222
33333333
44444444
55555555
44444444
33333333
44444444"
}

@test "sessions: each view keeps its window across a change of view, the rows it showed and the cursor among them" {
  # Both lists longer than the window: 40 sessions and 20 in the trash.
  local i=0 now
  now="$(date +%s)"
  _mk_rows 40
  while [ "$i" -lt 20 ]; do
    _mk_trashed "$(printf '%08d-aaaa-2222-3333-444444444444' "$i")" "$(( now - 100 - i ))" "gone $i"
    i=$(( i + 1 ))
  done
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  # The sessions: down 20, up 5, so row 15 in a window of rows 6 to 21. The
  # trash: down 18, up 4, so its row 14 in a window of rows 4 to 19. Back to
  # the sessions and to the trash once more.
  _tui_keys $(_downs 20) $(_ups 5) RIGHT $(_downs 18) $(_ups 4) LEFT RIGHT QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  # The last two frames: the sessions as they were left, then the trash as
  # it was left. Each by its status line and the row under its cursor.
  grep -E '^  (Trash: )?[0-9]+-[0-9]+ of ' "$TEST_TEMP/shown" | tail -n 2 > "$TEST_TEMP/status"
  run cat "$TEST_TEMP/status"
  assert_output "  6-21 of 40  → trash (20)
  Trash: 4-19 of 20, kept 30 days"
  grep '▸' "$TEST_TEMP/shown" | tail -n 2 > "$TEST_TEMP/marks"
  run sed 's/^  ▸ .* \([0-9a-f]\{8\}\)  .*$/\1/' "$TEST_TEMP/marks"
  assert_output "00000015
00000014"
}

@test "sessions: the trash is listed once for as many visits as it stays the same" {
  # Listing the trash sizes and titles every entry of it, so its rows are
  # kept between two visits and read again only after a delete or a restore.
  _mk_session "$U1"
  _mk_trashed "$U2" 1789000000 "gone"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  eval "_real_scan() $(declare -f _sessions_trash_scan_sorted | sed 1d)"
  _sessions_trash_scan_sorted() { echo s >> "$TEST_TEMP/scans"; _real_scan "$@"; }
  : > "$TEST_TEMP/scans"
  _tui_keys RIGHT LEFT RIGHT LEFT RIGHT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Trash: 1 item"
  run grep -c s "$TEST_TEMP/scans"
  assert_output 1
}

@test "sessions: the trash an emptied list opens on has the cursor on its first row, the session just deleted" {
  # The trash was visited before and left with the cursor on its second row.
  # Then the last session is deleted: the trash that takes the list's place
  # starts on its newest entry, which is the one to bring back.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  local now
  now="$(date +%s)"
  _mk_session "$U1" "the only one"
  printf '%s\t1\t%s\tthe only one\n' "$now" "$U1" > "$TEST_TEMP/rows"
  _mk_trashed "33333333-1111-2222-3333-444444444444" "$(( now - 100 ))" "older a"
  _mk_trashed "44444444-1111-2222-3333-444444444444" "$(( now - 200 ))" "older b"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys RIGHT DOWN LEFT ENTER DOWN ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run sed -n '/No sessions left. Showing the trash./,$p' "$TEST_TEMP/shown"
  assert_line --index 3 --regexp '^  ▸ .* 11111111  the only one$'
  assert_line "  Trash: 3 items, kept 30 days"
}

@test "sessions: in the trash esc goes back to the sessions and q closes the screen. On the sessions esc closes it" {
  _mk_session "$U1" "live one"
  _mk_trashed "$U2" 1789000000 "dead one"
  printf '1\t1\t%s\tlive one\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys RIGHT ESC OTHER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  # The sessions, the trash, the sessions twice more.
  assert_equal "$(_hint_count)" 3
  run cat "$TEST_TEMP/kp"
  assert_output 4
  _tui_keys RIGHT QUIT OTHER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_equal "$(_hint_count)" 1
  run cat "$TEST_TEMP/kp"
  assert_output 2
  _tui_keys ESC OTHER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_equal "$(_hint_count)" 1
  run cat "$TEST_TEMP/kp"
  assert_output 1
}

@test "sessions: a window of 8 rows gets the plain list from the start and one made 8 rows under the list gets it when enter asks for the menu, which is a line taller" {
  _mk_session "$U1"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  # From the start. Until 2026-11 the list was drawn in 8 rows, its key
  # hints offered enter and enter could only print the plain list and end
  # the screen. No frame is drawn there now and no key is read.
  _term_rows() { echo 8; }; _term_cols() { echo 100; }
  _tui_keys ENTER ENTER
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Act on it with"
  refute_output --partial "$(printf '\033')[J"
  run cat "$TEST_TEMP/kp"
  assert_output 0
  # Made 8 rows while the list stands: the list still fits and is drawn
  # again. Enter then asks for the menu, which does not.
  _term_rows() { echo 9; }
  _tui_keys_resizing RESIZE:8x100 ENTER ENTER ENTER
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  1 session. Act on it with cleat session rename <id> or cleat session rm <id>."
  refute_output --partial "Give this session a name"
  refute_output --partial "New name"
  # The list's frame was erased first, from the blank line the screen opened
  # under, with the cursor shown: the plain list stands in its place.
  run grep -c $'\033\\[6A\r\033\\[1A\033\\[J\033\\[?25h$' "$TEST_TEMP/tui.out"
  assert_output 1
  # Two keys were read: the one the resize came with, then enter.
  run cat "$TEST_TEMP/kp"
  assert_output 2
  # In 9 rows the menu stands.
  _term_rows() { echo 9; }
  _tui_keys ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_output --partial "Give this session a name"
  refute_output --partial "Act on it with"
}

@test "sessions: a delete from the menu asks first and a no keeps the session" {
  # The screen hands the delete a 0 for do not assume yes. A 1 there would
  # move the session to the trash on enter with its warning unread. The real
  # question of the screen kit runs here, with a typed n and then with
  # nothing to read at all.
  _pass_gates
  _is_interactive() { return 0; }
  _mk_session "$U1" "stays"
  printf '1\t1\t%s\tstays\n' "$U1" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 <<< "n"
  assert_success
  assert_output --partial "    Delete it? [y/N] "
  assert_output --partial "Kept."
  refute_output --partial "Moved"
  run test -f "$SDIR/${U1}.jsonl"
  assert_success
  # At the end of input too: no answer is a no.
  _tui_keys ENTER DOWN ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 < /dev/null
  assert_success
  assert_output --partial "Kept."
  run test -f "$SDIR/${U1}.jsonl"
  assert_success
}

@test "sessions: an action's lines stand under one blank line and the list comes back under one more, sized to the rows it has now" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { echo "    Delete it? [y/N] y"; return 0; }
  _mk_session "$U1" "goes"
  _mk_session "$U2" "stays"
  printf '1\t1\t%s\tgoes\n2\t1\t%s\tstays\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys ENTER DOWN ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2 > "$TEST_TEMP/tui.out"
  # The menu gives way: erased from the blank line the screen opened under,
  # the cursor shown. Then one blank line and the first line of the delete.
  run grep -c $'\033\\[J\r\033\\[7A\r\033\\[1A\033\\[J\033\\[?25h$' "$TEST_TEMP/tui.out"
  assert_output 1
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  # Above the first line of the delete: the blank line the screen opened
  # under and no other.
  run sed -n '1,/This removes session/p' "$TEST_TEMP/shown"
  assert_output --regexp $'^\n  Claude sessions.*\n  ↑/↓ move  ⏎ choose  esc back  q close\n\n  ! This removes session 11111111 [^\n]*$'
  # Under the receipt: one blank line, then the list. The cursor is hidden
  # again in the write that leaves that line.
  run sed -n '/^    Undo: /,/^  Claude sessions/p' "$TEST_TEMP/shown"
  assert_output "    Undo: cleat session restore 11111111

  Claude sessions (proj)"
  run grep -c $'^\033\\[?25l  \033\\[1mClaude sessions' "$TEST_TEMP/tui.out"
  assert_output 2
  # The list with the one session that is left, seven lines. It names the
  # trash it can now offer.
  run sed -n '/^    Undo: /,$p' "$TEST_TEMP/shown"
  assert_line --index 3 --regexp '^  ▸ .* 22222222  stays$'
  assert_line --index 4 "  1 session  → trash (1)"
  run grep -c $'\033\\[J\r\033\\[6A' "$TEST_TEMP/tui.out"
  assert_output 1
}

@test "sessions: after the last row of the list is deleted the cursor is on the row that is now last" {
  # The list is loaded again with a row fewer and the cursor still names the
  # row that is gone. The clamp follows the measure of the new list: without
  # it no row is marked and enter does nothing.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1" "one"
  _mk_session "$U2" "two"
  printf '2\t1\t%s\tone\n1\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  # Down to the second session, its menu, Delete. Then enter on what the
  # cursor is on. Then q in the menu that opens.
  _tui_keys DOWN ENTER DOWN ENTER ENTER QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2 > "$TEST_TEMP/tui.out"
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run sed -n '/^    Undo: /,$p' "$TEST_TEMP/shown"
  assert_line --index 3 --regexp '^  ▸ .* 11111111  one$'
  assert_line "  1 session  → trash (1)"
  # The menu of the session that is left.
  assert_line "  one"
  assert_line "  ${U1}  1 KB apparent"
  run cat "$TEST_TEMP/kp"
  assert_output 6
}

@test "sessions: a measure is due after a load and after a window of other rows or columns and at no other time" {
  # A measure reads the window, which forks. The frame asks for one when the
  # list was loaded and when the kit read a window of other rows or other
  # columns than the viewport was sized for. Counted here through the real
  # loop, with a real resize.
  _mk_rows 40
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  eval "_real_measure() $(declare -f _sessions_measure | sed 1d)"
  _sessions_measure() { echo m >> "$TEST_TEMP/measures"; _real_measure "$@"; }
  : > "$TEST_TEMP/measures"
  # Two keys, a narrower window of the same rows, a key, a shorter window of
  # the same columns, a key, the trash, which is loaded. Then q.
  _tui_keys_resizing DOWN DOWN RESIZE:24x60 DOWN RESIZE:20x60 DOWN RIGHT QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 > "$TEST_TEMP/tui.out"
  # As the list opens, for the narrower window, for the shorter one and for
  # the trash. Eight keys, four measures.
  run grep -c m "$TEST_TEMP/measures"
  assert_output 4
  run cat "$TEST_TEMP/kp"
  assert_output 8
  # Each window was drawn as it is: 16 rows at 24, 12 at 20.
  run _shown "$TEST_TEMP/tui.out"
  assert_line "  1-16 of 40"
  assert_line "  1-12 of 40"
}

@test "sessions: the rename's typed line first drops what was typed at the frame and nothing where no frame gave way to it" {
  # Enter, enter and a name typed before New name: was on the screen would
  # have renamed the session without the line being read. The drain is the
  # kit's and is asked for by the frame as it gives way (_UI_DRAIN).
  _pass_gates
  _is_interactive() { return 0; }
  _mk_session "$U1" "before"
  _ui_drain() { _UI_DRAIN=0; echo "DRAINED"; }
  _UI_DRAIN=1
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" "" <<< "after"
  assert_success
  # After the line that shows the current name, before the prompt.
  assert_line --index 0 --partial "Current: before"
  assert_line --index 1 "DRAINED"
  assert_line --index 2 --partial "New name: "
  # From the command line no frame stood, so nothing is dropped.
  _UI_DRAIN=0
  run _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" "" <<< "again"
  assert_success
  refute_output --partial "DRAINED"
  # The screen asks for it: the frame gave way before the rename ran.
  printf '1\t1\t%s\tafter\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys ENTER ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 <<< "third"
  assert_success
  assert_output --partial "DRAINED"
}

@test "sessions: a trash list that cannot be written says so under the frame's place and the sessions come back as they stood" {
  _mk_rows 40
  _mk_trashed "$U2" 1789000000 "gone"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  mktemp() { return 1; }
  # Down twenty rows and up five: the cursor on row 15 in a window that
  # shows rows 6 to 21. Then the trash, which cannot be listed.
  _tui_keys $(_downs 20) $(_ups 5) RIGHT QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 40 > "$TEST_TEMP/tui.out"
  unset -f mktemp
  # The frame gave way to the line: erased from the blank line the screen
  # opened under, right after its paint, with the cursor shown.
  run grep -c $'\033\\[21A\r\033\\[1A\033\\[J\033\\[?25h$' "$TEST_TEMP/tui.out"
  assert_output 1
  _shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run cat "$TEST_TEMP/shown"
  assert_line "  ! Could not create a temporary file for the trash list."
  refute_output --partial "⏎ restore"
  # Under the line the sessions stand again, the same rows in the window and
  # the cursor on the row it was on.
  run sed -n '/Could not create/,$p' "$TEST_TEMP/shown"
  assert_line --index 1 "  Claude sessions (proj)"
  assert_line --index 3 --regexp '^    [0-9]+d ago +1 MB 00000005  row 5$'
  assert_line --regexp '^  ▸ [0-9]+d ago +1 MB 00000015  row 15$'
  assert_line "  6-21 of 40  → trash (1)"
}

@test "sessions: an empty list with a trash that holds something says so and shows the trash under the line" {
  _mk_trashed "$U1" 1789000000 "the last one"
  : > "$TEST_TEMP/rows"
  _tui_keys QUIT
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 0 > "$TEST_TEMP/tui.out"
  run _shown "$TEST_TEMP/tui.out"
  assert_line --index 0 "  ▸ No sessions left. Showing the trash."
  assert_line --index 1 "  Claude sessions (proj)"
  assert_line --partial "the last one"
  assert_line "  Trash: 1 item, kept 30 days"
  # No frame stood yet, so the line takes the place a frame would have had:
  # the cursor steps back onto the blank line the screen opened under and
  # is shown. Then one blank line and the trash, the cursor hidden again.
  run grep -c $'^\033\\[?25l\r\033\\[1A\033\\[J\033\\[?25h$' "$TEST_TEMP/tui.out"
  assert_output 1
  run grep -c $'^\033\\[?25l  \033\\[1mClaude sessions' "$TEST_TEMP/tui.out"
  assert_output 1
}

# ── folding an action into the cached rows ─────────────────────────────────

@test "sessions: a delete is folded out of the cached rows" {
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _SESS_ACTED="delete"
  run _sessions_row_apply "$TEST_TEMP/rows" "$U1"
  assert_success
  run cat "$TEST_TEMP/rows"
  refute_output --partial "$U1"
  assert_output --partial "$U2"
}

@test "sessions: a rename is folded into the cached rows without moving them" {
  printf '9\t7\t%s\tbefore\n1\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _SESS_ACTED="rename"
  _SESS_ACTED_TITLE="after"
  run _sessions_row_apply "$TEST_TEMP/rows" "$U1"
  assert_success
  run head -1 "$TEST_TEMP/rows"
  # Fields 1-3 untouched, only the title replaced: a rename keeps the mtime, so
  # the sort order must not move either.
  assert_output "$(printf '9\t7\t%s\tafter' "$U1")"
}

@test "sessions: nothing is folded in when no action ran" {
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _SESS_ACTED=""
  run _sessions_row_apply "$TEST_TEMP/rows" "$U1"
  assert_success
  run cat "$TEST_TEMP/rows"
  assert_output --partial "$U1"
}

@test "sessions: folding in clears the marker so it cannot be applied twice" {
  printf '1\t1\t%s\tone\n2\t1\t%s\ttwo\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  _SESS_ACTED="delete"
  _sessions_row_apply "$TEST_TEMP/rows" "$U1"
  [ -z "$_SESS_ACTED" ]
  _sessions_row_apply "$TEST_TEMP/rows" "$U2"
  run cat "$TEST_TEMP/rows"
  assert_output --partial "$U2"
}

@test "sessions: a restored session is inserted in its sorted position" {
  _mk_session "$U1"
  # One row in the future and one at the epoch, so the restored session's real
  # mtime has to land BETWEEN them. Appending it would leave it third, which is
  # what a missing sort actually does.
  printf '9999999999\t1\t%s\tnewer\n1\t1\t%s\toldest\n' "$U2" "$U2" > "$TEST_TEMP/rows"
  run _sessions_row_insert "$TEST_TEMP/rows" "$SDIR" "$U1"
  assert_success
  [ "$(sed -n 1p "$TEST_TEMP/rows" | cut -f3)" = "$U2" ]
  [ "$(sed -n 2p "$TEST_TEMP/rows" | cut -f3)" = "$U1" ]
  [ "$(sed -n 3p "$TEST_TEMP/rows" | cut -f3)" = "$U2" ]
}

@test "sessions: inserting a session that is not there fails and writes nothing" {
  printf '1\t1\t%s\tone\n' "$U2" > "$TEST_TEMP/rows"
  run _sessions_row_insert "$TEST_TEMP/rows" "$SDIR" "$U1"
  assert_failure
  run cat "$TEST_TEMP/rows"
  refute_output --partial "$U1"
}

# ── the restore action ─────────────────────────────────────────────────────

@test "sessions: the restore action puts the transcript back and marks the run" {
  _mk_trashed "$U1" 1789000000 "restore me"
  _sessions_do_restore "$SDIR" "$U1"
  [ -f "$SDIR/${U1}.jsonl" ]
  [ "$_SESS_ACTED" = "restore" ]
  run _sessions_do_restore "$SDIR" "$U2"
  assert_failure
}

@test "sessions: the trash view shows a session deleted in the same run" {
  # The trash rows are cached like the live ones, so a delete has to mark them
  # stale. Without that the user deletes something, presses the arrow, and the
  # trash looks empty.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1" "delete me"
  _mk_session "$U2" "keep me"
  printf '1\t1\t%s\tdelete me\n2\t1\t%s\tkeep me\n' "$U1" "$U2" > "$TEST_TEMP/rows"
  # Visit the empty trash FIRST so its rows are cached. Without that the very
  # first visit rescans anyway and a missing invalidation is invisible.
  _tui_keys RIGHT LEFT ENTER DOWN ENTER RIGHT QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 2
  assert_success
  assert_output --partial "⏎ restore"
  # The COUNTER, not the title: the title is also in the list above and in the
  # delete receipt, so asserting on it passes whether or not the trash rescanned.
  assert_output --partial "Trash: 1 item"
}

@test "sessions: the restore action prints a receipt naming the session" {
  _mk_trashed "$U1" 1789000000 "restore me"
  run _sessions_do_restore "$SDIR" "$U1"
  assert_success
  assert_output --partial "Restored"
  assert_output --partial "${U1:0:8}"
}

@test "sessions: the restore action refuses when there is nothing to restore" {
  run _sessions_do_restore "$SDIR" "$U1"
  assert_failure
  assert_output --partial "Could not restore"
}

@test "sessions: the restore action never overwrites a session that came back" {
  _mk_session "$U1" "the live one"
  _mk_trashed "$U1" 1789000000 "the trashed one"
  _sessions_do_restore "$SDIR" "$U1" || true
  run _sessions_title_for "$SDIR" "$U1"
  assert_output "the live one"
}

# ── action markers ─────────────────────────────────────────────────────────

@test "sessions: a rename marks what it changed for the list to fold in" {
  _pass_gates
  _mk_session "$U1"
  _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" "picked name"
  [ "$_SESS_ACTED" = "rename" ]
  [ "$_SESS_ACTED_TITLE" = "picked name" ]
}

@test "sessions: a refused rename marks nothing" {
  _pass_gates
  _mk_session "$U1"
  _sessions_do_rename "$SDIR" "$U1" "main" "cleat-x" 'bad"title' || true
  [ -z "$_SESS_ACTED" ]
}

@test "sessions: a delete marks what it changed for the list to fold in" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  [ "$_SESS_ACTED" = "delete" ]
}

@test "sessions: a delete that was declined marks nothing" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 1; }
  _mk_session "$U1"
  _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 0
  [ -z "$_SESS_ACTED" ]
}

# ── the header ─────────────────────────────────────────────────────────────

@test "sessions: the head of the plain list is four lines" {
  _term_cols() { echo 100; }
  [ "$(_draw_lines _sessions_header "$SDIR" "$TEST_TEMP/myproject" "main")" -eq 4 ]
}

@test "sessions: the header truncates a path too long for the terminal" {
  _term_cols() { echo 40; }
  local deep="$TEST_TEMP/aaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccc/dddddddddddddddddddd"
  _sessions_header "$deep" "$TEST_TEMP/myproject" "main" > "$TEST_TEMP/frame.out"
  run cat "$TEST_TEMP/frame.out"
  assert_output --partial "…"
  [ "$(_widest_col "$TEST_TEMP/frame.out")" -le 40 ]
}

@test "sessions: the header names a non-default box" {
  _term_cols() { echo 100; }
  run _sessions_header "$SDIR" "$TEST_TEMP/myproject" "feat"
  assert_success
  assert_output --partial "myproject / feat"
}

# ── cleat session trash ───────────────────────────────────────────────────

@test "sessions: cleat session trash lists what was deleted" {
  _pass_gates
  resolve_project() { echo "$TEST_TEMP/proj"; }
  _sessions_key_dir() { echo "$SDIR"; }
  container_name_for() { echo "cleat-x"; }
  # Stamped an hour ago, never a fixed date: the verb sweeps the trash first,
  # so a fixed stamp ages out of the thirty days and the list comes up empty.
  _mk_trashed "$U1" "$(( $(date +%s) - 3600 ))" "deleted thing"
  run cmd_sessions trash
  assert_success
  assert_output --partial "Trashed sessions"
  assert_output --partial "deleted thing"
  assert_output --partial "cleat session restore"
}

@test "sessions: cleat session trash says so when there is nothing in it" {
  _pass_gates
  resolve_project() { echo "$TEST_TEMP/proj"; }
  _sessions_key_dir() { echo "$SDIR"; }
  container_name_for() { echo "cleat-x"; }
  run cmd_sessions trash
  assert_success
  assert_output --partial "The trash is empty."
}

@test "sessions: cleat session trash takes no id" {
  _pass_gates
  resolve_project() { echo "$TEST_TEMP/proj"; }
  _sessions_key_dir() { echo "$SDIR"; }
  container_name_for() { echo "cleat-x"; }
  run cmd_sessions trash
  assert_success
  refute_output --partial "Which session?"
}

@test "sessions: the text fallback points at the trash when it holds something" {
  _mk_trashed "$U1" 1789000000 "gone"
  printf '1\t1\t%s\tone\n' "$U2" > "$TEST_TEMP/rows"
  run _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR"
  assert_success
  assert_output --partial "1 in the trash"
  assert_output --partial "cleat session trash"
}

@test "sessions: the text fallback stays quiet about an empty trash" {
  printf '1\t1\t%s\tone\n' "$U2" > "$TEST_TEMP/rows"
  run _sessions_picker_text "$TEST_TEMP/rows" 1 "$SDIR"
  assert_success
  refute_output --partial "in the trash"
}

@test "sessions: the plain list counts the rows it loaded under one blank line and names an age it cannot tell" {
  # What the caller says the list holds is not asked: the number is the
  # rows of the file. A row with no time of its own says so.
  printf '0\t1\t%s\tone\n%s\t1\t%s\ttwo\n' "$U1" "$(date +%s)" "$U2" > "$TEST_TEMP/rows"
  _sessions_picker_text "$TEST_TEMP/rows" 99 | sed $'s/\033\\[[0-9;]*m//g' > "$TEST_TEMP/plain.txt"
  run cat "$TEST_TEMP/plain.txt"
  assert_output "    unknown        1 KB 11111111  one
    just now       1 KB 22222222  two

  2 sessions. Act on one with cleat session rename <id> or cleat session rm <id>."
}

# ── the terminal state across a view switch ────────────────────────────────

@test "sessions: neither a change of view nor an action poisons the saved terminal state" {
  # The screen turns echo off once and puts back the state it found. It turns
  # it off again each time it comes back from the printed lines of an action,
  # with the first state still saved. A second `stty -g` there would save
  # whatever the terminal is by then as the original. The account picker
  # still re-arms the terminal on every change of view and rests on the same
  # save.
  _is_tty() { return 0; }
  : > "$TEST_TEMP/stty.log"
  stty() {
    case "$1" in
      -g)
        if [ -f "$TEST_TEMP/echo.off" ]; then echo "NOECHO"; else echo "ORIGINAL"; fi ;;
      -echo)
        : > "$TEST_TEMP/echo.off"
        echo "stty $*" >> "$TEST_TEMP/stty.log" ;;
      *)
        echo "stty $*" >> "$TEST_TEMP/stty.log" ;;
    esac
  }
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_session "$U1"
  _mk_trashed "$U2" 1789000000 "gone"
  printf '1\t1\t%s\tone\n' "$U1" > "$TEST_TEMP/rows"
  _tui_keys RIGHT LEFT RIGHT ENTER QUIT
  run _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1
  assert_success
  assert_output --partial "Restored"
  run cat "$TEST_TEMP/stty.log"
  # Off as the screen opens, back on for the receipt, off again for the list
  # under it, back on as the screen closes. Never the echo-off state.
  assert_output "stty -echo
stty ORIGINAL
stty -echo
stty ORIGINAL"
}

@test "sessions: a window narrowed while an action's lines stood gets the plain list under them, with no key read" {
  # The window can be narrowed while a rename prompt is waiting for a line of
  # input. The list must not come back as a frame of wrapped rows: the plain
  # list is printed under the receipt, one blank line between.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_drain() { _UI_DRAIN=0; }
  _mk_session "$U1" "before"
  printf '1\t1\t%s\tbefore\n' "$U1" > "$TEST_TEMP/rows"
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _tui_keys ENTER ENTER ENTER ENTER
  # The window is 30 columns from the moment the name is typed.
  eval "_real_rename() $(declare -f _sessions_do_rename | sed 1d)"
  _sessions_do_rename() {
    _real_rename "$@"
    _term_cols() { echo 30; }
  }
  _sessions_picker_tui "$SDIR" "$TEST_TEMP/proj" "main" "cleat-x" "$TEST_TEMP/rows" 1 > "$TEST_TEMP/tui.out" <<< "after"
  run _shown "$TEST_TEMP/tui.out"
  assert_line --regexp '^  New name:   ✔ Renamed 11111111 to after$'
  assert_line "  1 session. Act on it with cleat session rename <id> or cleat session rm <id>."
  refute_output --partial "too narrow"
  # The list stood once, before the menu. No frame was painted after the
  # receipt.
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ rename or delete")" 1
  run cat "$TEST_TEMP/kp"
  assert_output 2
}

@test "sessions: deleting a session another window already deleted is refused, not reported as done" {
  # The old path created the trash entry, moved nothing into it, and reported
  # success. The row then sat in the trash view for thirty days restoring
  # nothing.
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_session "$U1"
  # The confirm has already happened; the other window deletes it here.
  _sessions_path_under_key() { return 0; }
  _path_mtime() { echo 1234; }
  rm -f "$SDIR/${U1}.jsonl"
  run _sessions_do_delete "$SDIR" "$U1" "$TEST_TEMP/proj" "main" "cleat-x" 1
  assert_failure
  assert_output --partial "already gone"
  [ -z "$(ls -A "$TRASH" 2>/dev/null)" ]
}

@test "sessions: an empty trash entry is never left behind" {
  _pass_gates
  _mk_session "$U1"
  rm -f "$SDIR/${U1}.jsonl"
  run _sessions_trash "$SDIR" "$U1" "$TEST_TEMP/proj" "cleat-x"
  [ "$status" -eq 3 ]
  [ -z "$(ls -A "$TRASH" 2>/dev/null)" ]
}

@test "session titles: one invalid byte does not kill the picker" {
  # The sanitiser ended in an unpinned sed. BSD sed under a UTF-8 LC_CTYPE
  # refuses a byte sequence that is not valid UTF-8 and exits non-zero, so a
  # single bad byte in a model-written title took the whole list down on a Mac.
  local bad
  bad="$(printf 'ok\xff\xfetitle')"
  LC_ALL=en_US.UTF-8 run _sessions_safe_str "$bad"
  assert_success
  assert_output --partial "ok"
  assert_output --partial "title"

  # A real backslash is still doubled for the echo -e that renders it.
  run _sessions_safe_str 'a\b'
  assert_success
  assert_output 'a\\b'
}

@test "session rename: a link planted at the temp path is never written through" {
  # Both temp paths were $$-named, and this directory is the box's own session
  # tree, mounted read-write. A predictable name is one the box can pre-create
  # as a link to any host file the user can write.
  local sdir="$TEST_TEMP/projects/-workspace"
  local uuid="11111111-2222-4333-8444-555555555555"
  mkdir -p "$sdir/$uuid"
  printf '{"type":"summary"}\n' > "$sdir/$uuid.jsonl"
  local victim="$TEST_TEMP/host-secret.txt"
  printf 'KEEP\n' > "$victim"
  # The two names the old code used.
  ln -s "$victim" "$sdir/.cleat-mtime.$$" 2>/dev/null || true
  ln -s "$victim" "$sdir/$uuid/.custom-title.json.$$" 2>/dev/null || true

  local before
  before="$(stat -c %Y "$victim" 2>/dev/null || stat -f %m "$victim" 2>/dev/null)"
  # Old enough that a stamp through the link is visible.
  touch -t 202001010101 "$victim"
  before="$(stat -c %Y "$victim" 2>/dev/null || stat -f %m "$victim" 2>/dev/null)"

  run _sessions_rename_write "$sdir" "$uuid" "renamed"
  run cat "$victim"
  assert_output "KEEP"
  # Not stamped either: `touch -r` through a planted link would have moved the
  # host file's mtime, twice.
  local after
  after="$(stat -c %Y "$victim" 2>/dev/null || stat -f %m "$victim" 2>/dev/null)"
  assert_equal "$after" "$before"
  # And the rename still did its job.
  run cat "$sdir/$uuid.jsonl"
  assert_output --partial "renamed"
}

@test "session rename: Claude starting during the prompt stops the write" {
  # The live gate runs before the prompt. The box can start Claude while the
  # user types, so who writes is decided again after it.
  _daemon_up() { return 0; }
  mock_docker_ps cleat-x
  mock_docker_ps_a cleat-x
  _is_interactive() { return 0; }
  _box_has_live_agent() { [[ -e "$TEST_TEMP/live" ]]; }
  _sessions_title_for() { : > "$TEST_TEMP/live"; echo old; }
  _mk_session "$U1"
  run _sessions_do_rename "$SDIR" "$U1" main cleat-x "" <<< "newname"
  assert_failure
  assert_output --partial "live Claude session"
  assert_output --partial "Nothing was written"
  run grep -c '^docker exec' "$DOCKER_CALLS"
  assert_output "0"
  run grep -c newname "$SDIR/${U1}.jsonl"
  assert_output "0"
}

@test "session rename: the mtime stamp is kept outside the session folder" {
  # The session folder is the box's tree. The stamp is cleat's own and lives in
  # the host temp dir, so the box never sees a name of cleat's there.
  _mk_session "$U1"
  touch -t 202001010000 "$SDIR/${U1}.jsonl"
  local before
  before="$(_path_mtime "$SDIR/${U1}.jsonl")"
  touch() { printf '%s\n' "$*" >> "$TEST_TEMP/touch.log"; command touch "$@"; }
  run _sessions_rename_write "$SDIR" "$U1" "renamed"
  unset -f touch
  assert_success
  # Taken and put back: two touches, neither of them on a name in the folder.
  run grep -c . "$TEST_TEMP/touch.log"
  assert_output "2"
  run grep -c -F "$SDIR/." "$TEST_TEMP/touch.log"
  assert_output "0"
  run _path_mtime "$SDIR/${U1}.jsonl"
  assert_output "$before"
}

@test "session rename: the in-box writer appends the record, writes the sidecar and keeps the mtime" {
  # The only test that runs the in-box script. The stub hands it the docker
  # argv: exec cname runuser -u coder -- sh -c SCRIPT _ DIR UUID TITLE, and the
  # box's session dir is swapped for this one.
  _daemon_up() { return 0; }
  mock_docker_ps cleat-x
  mock_docker_ps_a cleat-x
  _box_has_live_agent() { return 1; }
  printf '{"type":"mode","sessionId":"%s"}' "$U1" > "$SDIR/${U1}.jsonl"
  touch -t 202001010000 "$SDIR/${U1}.jsonl"
  local before
  before="$(_path_mtime "$SDIR/${U1}.jsonl")"
  cat > "$TEST_TEMP/inbox" <<INBOX
#!/bin/sh
[ "\$3 \$4 \$5 \$6 \$7 \$8 \${11}" = "runuser -u coder -- sh -c /home/coder/.claude/projects/-workspace" ] || exit 9
exec sh -c "\$9" _ "$SDIR" "\${12}" "\${13}"
INBOX
  chmod +x "$TEST_TEMP/inbox"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/inbox"
  run _sessions_do_rename "$SDIR" "$U1" main cleat-x "in box"
  assert_success
  run tail -1 "$SDIR/${U1}.jsonl"
  assert_output '{"type":"custom-title","customTitle":"in box","sessionId":"'"$U1"'"}'
  run head -1 "$SDIR/${U1}.jsonl"
  assert_output '{"type":"mode","sessionId":"'"$U1"'"}'
  run cat "$SDIR/$U1/custom-title.json"
  assert_output '{"customTitle":"in box"}'
  run _path_mtime "$SDIR/${U1}.jsonl"
  assert_output "$before"
}

@test "sessions: a trash left inside the session dir is carried out to the host-only trash" {
  # Before the trash moved out of the session dir, it lived in <key>/.cleat-trash.
  # Its real entries move out. A link, a stray name and an entry that would
  # overwrite one already in the new trash do not, and the old dir is gone.
  mkdir -p "$SDIR/.cleat-trash/100-$U1" "$SDIR/.cleat-trash/300-$U2" "$TRASH/300-$U2" \
    "$SDIR/.cleat-trash/not-a-session" "$SDIR/.cleat-trash/abc-$U1" \
    "$SDIR/.cleat-trash/100-notauuid" "$TEST_TEMP/outside/keep"
  echo "old" > "$SDIR/.cleat-trash/100-$U1/${U1}.jsonl"
  echo "legacy duplicate" > "$SDIR/.cleat-trash/300-$U2/${U2}.jsonl"
  echo "already here" > "$TRASH/300-$U2/${U2}.jsonl"
  ln -s "$TEST_TEMP/outside" "$SDIR/.cleat-trash/200-$U2"
  run _sessions_trash_count "$SDIR"
  assert_output "2"
  run cat "$TRASH/100-$U1/${U1}.jsonl"
  assert_output "old"
  run cat "$TRASH/300-$U2/${U2}.jsonl"
  assert_output "already here"
  run test -e "$TRASH/300-$U2/300-$U2"
  assert_failure
  run ls -A "$TRASH"
  assert_output "$(printf '%s\n' "100-$U1" "300-$U2")"
  run test -e "$SDIR/.cleat-trash"
  assert_failure
  run test -d "$TEST_TEMP/outside/keep"
  assert_success
}

@test "sessions: a session dir with no key gets no trash" {
  run _sessions_trash_dir "$HOME/.claude/projects/.."
  assert_failure
  run _sessions_trash_dir "$HOME/.claude/projects/"
  assert_failure
}

@test "sessions: restore never renames onto a link planted at the session name" {
  # The session dir is the box's own mount, so it can plant a link at the name
  # a restore is about to write, dangling or not.
  mkdir -p "$TRASH/100-$U1" "$TEST_TEMP/outside"
  echo "back" > "$TRASH/100-$U1/${U1}.jsonl"
  ln -s "$TEST_TEMP/outside/nowhere" "$SDIR/${U1}.jsonl"
  run _sessions_restore "$SDIR" "$U1"
  assert_failure
  run test -L "$SDIR/${U1}.jsonl"
  assert_success
  run ls -A "$TEST_TEMP/outside"
  assert_output ""
  run cat "$TRASH/100-$U1/${U1}.jsonl"
  assert_output "back"
}

# ── Every converted read of a transcript, under a swap (Z3, round L) ────────
# Each host read of a transcript (or of the custom title beside it) goes
# through the bounded reader: it opens the file once, checks on the open
# descriptor that it is the regular file the name holds and reads from that.
# swap_standin puts a link to another file, or a FIFO, in place of the file
# while the reader's tail or head runs. A read by name would then read the
# link's target or wait on the FIFO for ever. Each pair of tests below holds
# one read: the original's value with a link, the same within the bound with
# a FIFO.
_swap_two() {                            # <file> <its bytes> <the target's bytes>
  printf '%s' "$2" > "$1"
  printf '%s' "$3" > "$TEST_TEMP/target"
}

_TAILFLAGS_OK='{"type":"assistant","message":{"content":"fine"}}
'
_TAILFLAGS_LIMIT='{"type":"assistant","error":"rate_limit","isApiErrorMessage":true}
'
@test "transcript read under a swap: the tail flags of a handoff never read a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$_TAILFLAGS_OK" "$_TAILFLAGS_LIMIT"
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _handoff_tail_flags "$SDIR/$U1.jsonl"
  assert_success
  assert_output "0 0"
}

@test "transcript read under a swap: the tail flags of a handoff never wait on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$_TAILFLAGS_OK" ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _handoff_tail_flags "$SDIR/$U1.jsonl"
  assert_success
  assert_output "0 0"
}

@test "transcript read under a swap: the title from the tail never reads a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"custom-title","customTitle":"kept"}
' '{"type":"custom-title","customTitle":"stolen"}
'
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

@test "transcript read under a swap: the title from the tail never waits on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"custom-title","customTitle":"kept"}
' ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

@test "transcript read under a swap: the custom title beside a transcript never reads a link in its place" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"user"}
' '{"customTitle":"stolen"}'
  mkdir -p "$SDIR/$U1"
  printf '%s' '{"customTitle":"kept"}' > "$SDIR/$U1/custom-title.json"
  swap_standin head "$SDIR/$U1/custom-title.json" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1/custom-title.json" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

@test "transcript read under a swap: the custom title beside a transcript never waits on a FIFO in its place" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"user"}
' ""
  mkdir -p "$SDIR/$U1"
  printf '%s' '{"customTitle":"kept"}' > "$SDIR/$U1/custom-title.json"
  swap_standin head "$SDIR/$U1/custom-title.json" fifo
  run swap_call 5 "$SDIR/$U1/custom-title.json" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

# The title from the head: a window smaller than the transcript, its title in
# the first record only.
_swap_head_title() {                     # <title>
  local i
  printf '{"type":"summary","aiTitle":"%s"}\n' "$1"
  for i in 1 2 3 4 5 6 7 8; do printf '{"type":"user","message":"filler line %s of the test"}\n' "$i"; done
}
@test "transcript read under a swap: the title from the head never reads a link in place of the transcript" {
  _SESSIONS_TITLE_WINDOW=200
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_head_title kept)" "$(_swap_head_title stolen)"
  swap_standin head "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

@test "transcript read under a swap: the title from the head never waits on a FIFO in place of the transcript" {
  _SESSIONS_TITLE_WINDOW=200
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_head_title kept)" ""
  swap_standin head "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_title_for "$SDIR" "$U1"
  assert_success
  assert_output "kept"
}

_swap_carry() {                          # <model> <input tokens>
  printf '{"type":"assistant","role":"assistant","model":"%s","usage":{"input_tokens":%s,"cache_read_input_tokens":2,"cache_creation_input_tokens":3},"cost":{"%s[1m]":1}}\n' "$1" "$2" "$1"
}
@test "transcript read under a swap: the model a resume carries never comes from a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_carry claude-kept 1)" "$(_swap_carry claude-stolen 50)"
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _resume_model_carry "$SDIR/$U1.jsonl"
  assert_success
  assert_output "claude-kept[1m]"
}

@test "transcript read under a swap: the model a resume carries never waits on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_carry claude-kept 1)" ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _resume_model_carry "$SDIR/$U1.jsonl"
  assert_success
  assert_output "claude-kept[1m]"
}

@test "transcript read under a swap: the last usage never comes from a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_carry claude-kept 1)" "$(_swap_carry claude-stolen 50)"
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _resume_last_usage_tokens "$SDIR/$U1.jsonl"
  assert_success
  assert_output "claude-kept	6"
}

@test "transcript read under a swap: the last usage never waits on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" "$(_swap_carry claude-kept 1)" ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _resume_last_usage_tokens "$SDIR/$U1.jsonl"
  assert_success
  assert_output "claude-kept	6"
}

# A rename reads the last byte to know whether the transcript ends in a line
# break. The target ends without one: read by name it would add a blank line.
@test "transcript read under a swap: a rename never reads the last byte of a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"user"}
' '{"type":"user"}'
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_rename_write "$SDIR" "$U1" "renamed"
  assert_success
  run cat "$SDIR/$U1.jsonl"
  assert_output "{\"type\":\"user\"}
{\"type\":\"custom-title\",\"customTitle\":\"renamed\",\"sessionId\":\"$U1\"}"
}

@test "transcript read under a swap: a rename never waits on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"user"}
' ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _sessions_rename_write "$SDIR" "$U1" "renamed"
  assert_success
  run cat "$SDIR/$U1.jsonl"
  assert_output "{\"type\":\"user\"}
{\"type\":\"custom-title\",\"customTitle\":\"renamed\",\"sessionId\":\"$U1\"}"
}

@test "transcript read under a swap: the last permission mode never comes from a link in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"permission-mode","permissionMode":"plan"}
' '{"type":"permission-mode","permissionMode":"acceptEdits"}
'
  swap_standin tail "$SDIR/$U1.jsonl" "$TEST_TEMP/target"
  run swap_call 5 "$SDIR/$U1.jsonl" _handoff_last_permission_mode "$SDIR/$U1.jsonl"
  assert_success
  assert_output "plan"
}

@test "transcript read under a swap: the last permission mode never waits on a FIFO in place of the transcript" {
  _swap_two "$SDIR/$U1.jsonl" '{"type":"permission-mode","permissionMode":"plan"}
' ""
  swap_standin tail "$SDIR/$U1.jsonl" fifo
  run swap_call 5 "$SDIR/$U1.jsonl" _handoff_last_permission_mode "$SDIR/$U1.jsonl"
  assert_success
  assert_output "plan"
}
