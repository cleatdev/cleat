#!/usr/bin/env bats
# ── Egress interface: what the editor offers and what arrives ticked ─────────
#
# EGRESS-SPEC.md section 6. One predicate, _egress_pretick_class_ok, decides
# whether a class may arrive ticked: 1 for unaudited before anything else, 0
# only for contained, 2 for every other class. The two named exceptions,
# apt-debian and apt-image-extras, may override a 2 and never a 1.
load "../setup"
load "../lib/egress_fixtures"
setup() {
  _common_setup
  # The stub, never the host's daemon: a session-marker read runs docker inspect.
  use_docker_stub
  source_cli
  PROJECT="$TEST_TEMP/proj"
  mkdir -p "$PROJECT"
  # A clean project, never the repo's own checkout: its git remote is evidence.
  cd "$PROJECT"
}
teardown() { _common_teardown; }

_trusted_setup_project() {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  CLEAT_TRUST_SETUP=1 resolve_caps "$PROJECT" >/dev/null 2>&1
  unset CLEAT_TRUST_SETUP
}

@test "egress ui: a class C pack arrives unticked" {
  : > "$PROJECT/requirements.txt"
  run _egress_detect_packs "$PROJECT"
  assert_output "pypi suggested"
  run _egress_pretick_class_ok shared
  assert_equal "$status" 2
  run _egress_pretick_class_ok "open tenancy"
  assert_equal "$status" 2
  run _egress_pretick_class_ok contained
  assert_success
}

@test "egress ui: an unaudited pack is never pre ticked" {
  # A named exception whose class a maintainer cleared stays unticked: the
  # exception may override a 2 and never a 1.
  _trusted_setup_project
  eval "_real_catalogue() $(declare -f _egress_pack_catalogue | sed 1d)"
  _egress_pack_catalogue() {
    # awk, not sed: BSD sed reads \t in a pattern as a literal t.
    _real_catalogue | awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "apt-debian" { $3 = "unaudited" } { print }'
  }
  run _egress_pack_class apt-debian
  assert_output "unaudited"
  run _egress_detect_packs "$PROJECT"
  assert_output --partial "apt-debian suggested"
  refute_output --partial "apt-debian ticked"
  run _egress_pretick_class_ok unaudited
  assert_equal "$status" 1
}

@test "egress ui: a named exception may override a shared class" {
  _trusted_setup_project
  run _egress_pack_class apt-debian
  assert_output "C"
  run _egress_detect_packs "$PROJECT"
  assert_output --partial "apt-debian ticked"
}

@test "egress ui: the default tick needs contained and a pack" {
  run _egress_default_tick contained github
  assert_success
  run _egress_default_tick contained ""
  assert_failure
  run _egress_default_tick shared github
  assert_failure
  run _egress_default_tick unaudited github
  assert_failure
}

# ── The editor (6.1, 6.4) ────────────────────────────────────────────────────

# A scripted key stream: ui_keys of test/setup.bash, the one seam of every
# screen's tests. The config editor and the egress editor both read through
# _ui_key in their own shell. The place in the stream lives in a file, so a
# screen under run and one called in the test's shell read the same. When the
# stream runs out it answers QUIT, a bounded number of times: a screen that
# ignores q fails its test where it used to hang it.
# Both editors cut their rows to the window, so a test that never set a width
# gets 80 columns rather than whatever terminal bats runs in. 80 is what every
# run without a terminal already measured (./test.sh, the harness and CI).
_keys() {
  ui_keys "$@"
  [ -n "${_WIDTH_SET:-}" ] || _term_cols() { echo 80; }
}
# A window of <rows> rows and 110 columns, or <cols>. eval, because inside a
# nested definition $1 is the inner function's own argument, which is empty.
# It marks the width as set, so a later _keys leaves it alone.
_rows_of() { _WIDTH_SET=1; eval "_term_rows() { echo $1; }; _term_cols() { echo ${2:-110}; }"; }
_row_index() { _egress_editor_rows | grep -nxF -- "$1" | cut -d: -f1 | awk '{ print $1 - 1 }'; }
_downs() { local i; for ((i = 0; i < $1; i++)); do printf 'DOWN '; done; }
_ups() { local i; for ((i = 0; i < $1; i++)); do printf 'UP '; done; }
# A frame as plain text: every escape out and each glyph one ASCII character,
# because some awks count bytes. The tick of a group with some of its packs
# on is an ASCII hyphen already, [-], so it passes through as it is.
_plainw() {
  sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' | sed 's/▸/>/g; s/✔/v/g; s/·/./g; s/‹/</g; s/›/>/g; s/…/~/g; s/✖/x/g; s/↑/^/g; s/↓/v/g; s/←/</g; s/→/>/g; s/⏎/E/g; s/●/o/g; s/○/o/g'
}
# The widest row of what was written. A carriage return starts a row again:
# a frame ends with one and every write of a typed field's row starts with one.
_widest() { tr '\r' '\n' | _plainw | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }'; }
# The widest row of what was written where a terminal draws the characters
# of ambiguous width two columns wide, a setting of Terminal.app and iTerm2:
# the dot of a tick box, the ellipsis, both radio dots and the four arrows
# count two columns, every other glyph one.
_widest_wide() {
  tr '\r' '\n' | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' \
    | sed 's/▸/>/g; s/✔/v/g; s/‹/</g; s/›/>/g; s/✖/x/g; s/⏎/E/g; s/·/../g; s/…/~~/g; s/↑/^^/g; s/↓/vv/g; s/←/<</g; s/→/>>/g; s/●/oo/g; s/○/oo/g' \
    | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }'
}
# The lines of a painted frame. Its last line ends in no newline, so wc -l
# would count one too few.
_frame_lines() { grep -c ''; }
# The most rows any page of a paged review took, its pause line counted. A
# page ends where that line is erased.
_review_page_max() {
  local rest="$1" page m=0 n
  while :; do
    page="${rest%%$'\r\033[K'*}"
    n="$(printf '%s' "$page" | grep -c '')"
    if [ "$n" -gt "$m" ]; then m="$n"; fi
    [ "$page" = "$rest" ] && break
    rest="${rest#*$'\r\033[K'}"
  done
  echo "$m"
}
# The engine the editor probes, validated, so no warning line takes a row.
_validated() { _egress_editor_engine() { _EGE_ENGINE=desktop-macos; }; }

@test "egress measure: 26 packs on a 24 row terminal give a page of 6, not 26" {
  _rows_of 24
  _ui_measure
  _EG_E=0
  _EGE_NHOST=0
  _egress_measure 26
  run echo "$_EG_PAGE"
  assert_output "6"
}

@test "egress measure: 2 packs in a 50 row window give a page of 2, not 33" {
  _rows_of 50
  _ui_measure
  _EG_E=0
  _EGE_NHOST=0
  _egress_measure 2
  run echo "$_EG_PAGE"
  assert_output "2"
}

@test "egress measure: a 21 row terminal refuses the TUI and the text picker runs" {
  _EG_E=0
  _EGE_NHOST=0
  _rows_of 21
  _ui_measure
  run _egress_measure 26
  assert_failure
  _rows_of 22
  _ui_measure
  run _egress_measure 26
  assert_success
  # And it still holds the editor once the first host is added, so adding
  # one never drops to the typed picker.
  _EGE_NHOST=1
  run _egress_measure 26
  assert_success
  # With a host row, 21 rows are too few as well.
  _rows_of 21
  _ui_measure
  run _egress_measure 26
  assert_failure
  _EGE_NHOST=0
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 21
  _keys QUIT
  # The entry asks the choices first, typed. Custom goes on into the picker.
  run _egress_editor "" <<< $'4\nq'
  assert_success
  assert_output --partial "Choose 1 to 4, or q to cancel:"
  assert_output --partial "(what every box may reach)"
  # No frame was drawn: a region hides the cursor as it opens and every
  # frame it paints ends in ESC[J.
  refute_output --partial $'\033[?25l'
  refute_output --partial $'\033[J'
  run _plain "$output"
  assert_output --partial "Mode strict (only the hosts ticked below)"
}

@test "egress measure: a window narrower than 60 columns runs the typed picker" {
  _EG_E=0
  _EGE_NHOST=0
  _rows_of 40 59
  _ui_measure
  run _egress_measure 26
  assert_failure
  _rows_of 40 60
  _ui_measure
  run _egress_measure 26
  assert_success
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 40 59
  _keys QUIT
  run _egress_editor "" <<< $'4\nq'
  assert_output --partial "Choose 1 to 4, or q to cancel:"
  assert_output --partial "done saves. q leaves."
}

@test "egress measure: a window wider than 200 columns is one of 200 to the editor and to the kit's builders alike" {
  # The window's columns are read in one place, which stops at 200: a line
  # shorter than its window wraps nowhere and no layout gains from more.
  # Until 2026-11 the editor capped its own copy a second time, apart from
  # the number the kit's builders drew to. Here a terminal says 250 columns
  # and every part of the frame is drawn for 200: the counter of a label
  # ends two columns short of that and no line is wider than 199.
  trap - DEBUG
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  stty() { echo "40 250"; }
  _ui_measure
  assert_equal "$_UI_COLS" 200
  _egress_editor_load ""
  _egress_measure
  assert_equal "$_EG_COLS" 200
  _egress_frame_build 2
  run _plainw <<< "$_UI_F"
  # 40 rows cut the list of packs to 22, so its label has a counter.
  assert_line --regexp '^  Packs \(space toggles\) +1-22 of 26$'
  _plainw <<< "$_UI_F" | grep '^  Packs (space toggles)' > "$TEST_TEMP/label"
  run awk '{ print length($0) }' "$TEST_TEMP/label"
  assert_output 198
  run _widest <<< "$_UI_F"
  assert [ "$output" -le 199 ]
}

@test "egress measure: host rows give way to pack rows in a short window" {
  _EG_E=0
  _EGE_NHOST=5
  _rows_of 22
  _ui_measure
  _egress_measure 26
  run echo "$_EG_HV $_EG_PAGE"
  assert_output "1 3"
  _rows_of 40
  _ui_measure
  _egress_measure 26
  run echo "$_EG_HV"
  assert_output "3"
}

@test "egress draw: a saturated page draws one line fewer than the terminal has rows" {
  _rows_of 24
  _egress_editor_load ""
  _egress_measure
  run _frame_lines < <(_egress_draw 0)
  assert_output 23
  _rows_of 40
  _ui_measure
  _egress_measure
  run _frame_lines < <(_egress_draw 5)
  assert_output 39
  # With host rows and the engine line, the page gives way and the frame keeps
  # its height.
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\nallow = a.example.com\nallow = b.example.com\nallow = c.example.com\nallow = d.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 24
  _egress_editor_load ""
  _egress_measure
  run _frame_lines < <(_egress_draw 0)
  assert_output 23
  # A pack's hosts, scrolled in a short window, keep the same height.
  _validated
  _rows_of 18
  _egress_editor_load ""
  _egress_ix_of docs
  _egress_hosts_open "$_EGX"
  run _frame_lines < <(_egress_draw)
  assert_output 17
}

@test "egress draw: the frame is the same height whichever row the cursor is on" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  local i n want=""
  i=0
  while [ "$i" -lt "${#_EGR[@]}" ]; do
    n="$(_egress_draw "$i" | _frame_lines)"
    [ -n "$want" ] || want="$n"
    assert_equal "$n" "$want"
    i=$((i + 1))
  done
  assert_equal "$want" 29
}

@test "egress draw: every frame is painted from the row the cursor waits on, clears what is below it and goes back to its first line" {
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 0
  assert_equal "$_UI_N" 29
  # The frame itself is its lines and nothing else: it begins with the
  # title's margin, never with a cursor address. Its last line ends in no
  # newline, so 29 lines take 29 rows.
  run printf '%s' "${_UI_F:0:2}"
  assert_output "  "
  run printf '%s' "${_UI_F: -3}"
  assert_output $'\033[K'
  run grep -c '' <<< "$_UI_F"
  assert_output 29
  # The painter writes it in one piece: the lines, what a taller frame left
  # below erased, a carriage return and 28 rows up, back on the title.
  _egress_draw 0 > "$TEST_TEMP/frame"
  run tail -c 9 "$TEST_TEMP/frame"
  assert_output $'\033[J\r\033[28A'
  run head -c 2 "$TEST_TEMP/frame"
  assert_output "  "
  run grep -c $'\033\\[J' "$TEST_TEMP/frame"
  assert_output 1
  # No cursor address and no whole-screen erase anywhere in it.
  run grep -c $'\033\\[H\\|\033\\[[0-9;]*H\\|\033\\[2J' "$TEST_TEMP/frame"
  assert_output 0
}

@test "egress ui: the editor cache agrees with the catalogue helpers for every pack" {
  # The cache is built in one pass for speed. It must say exactly what the
  # per-pack helpers say, or the editor draws a class the catalogue does not.
  # The reference helpers loop over the catalogue once per pack, which bats'
  # DEBUG trap makes ten times slower, so the trap is off for this test.
  trap - DEBUG
  _egress_editor_cache
  local p i n=0 k
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    i="$(_egress_cache_ix "$p")"
    assert_equal "${_EGC_HOSTS[i]}" "$(_egress_pack_hosts "$p")"
    assert_equal "${_EGC_ALL[i]}" "$(_egress_pack_hosts "$p" all)"
    assert_equal "${_EGC_CNT[i]}" "$(_egress_pack_hosts "$p" | grep -c . || true)"
    assert_equal "${_EGC_FLAGS[i]}" "$(_egress_pack_flags "$p")"
    assert_equal "${_EGC_WORD[i]}" "$(_egress_class_word "$(_egress_pack_class "$p")" "$(_egress_pack_flags "$p")")"
    # The editor's risk is the class word in plain words.
    _egress_risk_of "${_EGC_WORD[i]}"
    assert_equal "${_EGC_RISK[i]}" "$_EGK"
    # Every pack says what it is for.
    _egress_pack_purpose "$p"
    assert_not_equal "$_EGT" ""
    assert_equal "${_EGC_PURP[i]}" "$_EGT"
    n=$((n + 1))
  done < <(_egress_pack_ids)
  assert_equal "$n" "${#_EGC_P[@]}"
  assert_equal "$_EGC_IDS" "$(_egress_pack_ids)"
  # And every host's own risk is its catalogue word.
  k=0
  while [ "$k" -lt "${#_EGK_H[@]}" ]; do
    _egress_risk_of "$(_egress_host_word "${_EGK_H[k]}")"
    assert_equal "${_EGK_R[k]}" "$_EGK"
    k=$((k + 1))
  done
}

@test "egress draw: the detail pane is always _EGRESS_PANE_LINES lines" {
  _egress_editor_load ""
  local r
  for r in mode "$_EGRESS_ROW_FILTER" pack:apt-debian pack:github pack:containers pack:github-objects host:docs.rs "$_EGRESS_ROW_ADD"; do
    run bash -c 'wc -l' < <(_egress_pane_text "$r")
    assert_output --regexp "^ *${_EGRESS_PANE_LINES}\$"
  done
}

@test "egress draw: a pane line longer than the width is cut with an ellipsis and the pane stays 4 lines" {
  ui_utf8
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  local long
  long="$(printf 'x%.0s' $(seq 1 200))"
  _egress_pane_set() { _EGP=("$long" "! $long" "✖ $long" ""); }
  run _widest < <(_egress_draw 0)
  assert [ "$output" -lt 80 ]
  run _widest_wide < <(_egress_draw 0)
  assert [ "$output" -lt 80 ]
  run _frame_lines < <(_egress_draw 0)
  assert_output 29
  run _plain "$(_egress_draw 0)"
  assert_output --partial "x…"
  # The pane starts at column 5, where the name of a row starts. Its width
  # is the window's less its last column and the four columns before it,
  # 75 at 80 columns. A cut line ends one column short of that, in column
  # 78: the kit keeps a column for the ellipsis, which a terminal may draw
  # two columns wide. Until the rows were made by the kit's builders the
  # ellipsis stood in column 79, which is the last column where it is drawn
  # wide. Read with each glyph as one ASCII character: the cut is ~ and the
  # error mark x.
  run _plainw <<< "$(_egress_draw 0)"
  assert_line "    $(printf 'x%.0s' $(seq 1 73))~"
  assert_line "    ! $(printf 'x%.0s' $(seq 1 71))~"
  assert_line "    x $(printf 'x%.0s' $(seq 1 71))~"
}

@test "egress draw: a block of your own shows the error mark every command prints, red on its row and in a service's hosts, plain in the typed list" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  local red=$'\033[0;31m' r=$'\033[0m' npm
  printf '[egress]\nmode = strict\npack = npm\ndeny = api.github.com\ndeny = registry.yarnpkg.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  # A host row of the list. One mark for what is refused, on every screen:
  # the heavy x of error, where the editor alone drew a ballot x.
  _egress_frame_build 0
  run printf '%s' "$_UI_F"
  assert_output --partial "    [${red}✖${r}] api.github.com"
  refute_output --partial "✘"
  # The same host among a service's hosts, where it can be added on its own.
  npm="$(_row_index pack:npm)"
  _egress_hosts_open "${_EGRI[$npm]}"
  _EG_HCUR=0
  _egress_frame_build
  run printf '%s' "$_UI_F"
  assert_output --partial "    [${red}✖${r}] registry.yarnpkg.com"
  refute_output --partial "✘"
  _EG_SCREEN=list
  # The typed list prints the mark too, with a refused name under it.
  run _egress_picker_text "" <<< $'not a host\nq'
  assert_success
  run _plain "$output"
  assert_line "    [✖] api.github.com  blocked"
  assert_line "  >     ✖ Letters, digits, dots and dashes only. No spaces."
  refute_output --partial "✘"
}

@test "egress draw: a refusal keeps its own two lines while each fits the pane beside the mark and is folded once one does not" {
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  local fit over
  # The pane holds 75 columns from column 5 of a window of 80, the mark and
  # its space take two: 73 for the words. One more and the reason is folded.
  fit="$(printf 'y%.0s' $(seq 1 73))"
  over="${fit}y"
  _EG_PP=("" "" "" "")
  _egress_prompt_refusal "$fit"$'\n'"Did you mean:  docs.rs"
  assert_equal "${_EG_PP[2]}" "✖ $fit"
  assert_equal "${_EG_PP[3]}" "  Did you mean:  docs.rs"
  # Drawn, the first line ends on the last column but one and is not cut.
  _egress_cursor_to "$_EGRESS_ROW_ADD"
  _UI_FIELD="Add a host >"
  _egress_frame_build
  _UI_FIELD=""
  run _plainw <<< "$_UI_F"
  assert_line "    x $fit"
  run _widest <<< "$_UI_F"
  assert_output 79
  _egress_prompt_refusal "$over and more words"$'\n'"Did you mean:  docs.rs"
  assert_equal "${_EG_PP[2]}" "✖ $over"
  assert_equal "${_EG_PP[3]}" "  and more words Did you mean: docs.rs"
}

@test "egress draw: the Mode label keeps the default weight under the cursor, as a label of cleat config does. Only its value is bold" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  local b=$'\033[1m' c=$'\033[0;36m' d=$'\033[2m' r=$'\033[0m' k=$'\033[K'
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 0
  run printf '%s' "$_UI_F"
  assert_line "  ${c}▸${r} Mode  ‹ ${b}strict${r} ›   ${d}(only the hosts ticked below)${r}${k}"
  # Off the cursor the row is the same words in the same columns.
  _egress_frame_build 1
  run printf '%s' "$_UI_F"
  assert_line "    Mode    strict     ${d}(only the hosts ticked below)${r}${k}"
}

@test "egress ui: a label carrying a newline draws one physical row" {
  # The box name is cleaned when the editor loads it, and a filter only ever
  # arrives through the find prompt, which reads one line.
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 24
  _egress_editor_load $'x\ny'
  _egress_measure
  _egress_filter_prompt <<< $'a\nb' >/dev/null
  run printf '%s' "$_EGE_FILTER"
  assert_output "a"
  local lines
  lines="$(_egress_draw 0 | _frame_lines)"
  assert_equal "$lines" "$(( _EGRESS_CHROME_LINES - 1 + _EGRESS_PANE_LINES + _EG_PAGE + _EG_HV + _EG_E ))"
}

@test "egress draw: no drawn line is wider than the terminal, so the redraw never drifts" {
  # Hundreds of frames: bats' own DEBUG trap on every command would make this
  # ten times slower, so it is off here, as in the cache test.
  trap - DEBUG
  local c r frames i
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\nallow = a-rather-long-host-name-for-the-host-column.example.com\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  for c in 80 79 78 60; do
    _rows_of 60 "$c"
    _egress_editor_load ""
    _egress_measure
    # Every row's frame, and every listed pack's hosts.
    frames=""
    i=0
    while [ "$i" -lt "${#_EGR[@]}" ]; do
      frames+="$(_egress_draw "$i")"$'\n'
      i=$((i + 1))
    done
    for r in containers atlassian npm huggingface aws; do
      _egress_ix_of "$r"
      _egress_hosts_open "$_EGX"
      frames+="$(_egress_draw)"$'\n'
      _EG_SCREEN=list
    done
    run _widest <<< "$frames"
    assert [ "$output" -lt "$c" ]
  done
  # A box editor with a long box name stays inside the width too.
  _rows_of 60 80
  _egress_editor_load "a-box-with-a-rather-long-name-for-this-screen"
  _egress_measure
  run _widest < <(_egress_draw 1)
  assert [ "$output" -lt 80 ]
}

@test "egress draw: no row passes the last column but one where a terminal draws the dot of a tick box, the ellipsis, a radio dot and the arrows two columns wide" {
  # Until the rows were made by the screen kit's builders the editor cut a
  # row by its characters. In a terminal set to draw the characters of
  # ambiguous width wide, a row with an empty tick box and a cut tag was 81
  # columns in a window of 80 (dev.azure.com among a service's hosts): it
  # wrapped and the frame walked down the window a row on every key. A
  # builder budgets each of those characters two columns, so no row can.
  # Every row of the list, every service's hosts, the choices and the
  # grouped list, at the widths where a layout or a cut changes.
  trap - DEBUG
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  local c i g frames
  printf '[egress]\nmode = strict\npack = npm\nallow = a-rather-long-host-name-for-the-host-column.example.com\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  for c in 60 61 62 64 78 79 80 81 93 120; do
    _rows_of 60 "$c"
    _egress_editor_load ""
    _egress_measure
    frames=""
    i=0
    while [ "$i" -lt "${#_EGR[@]}" ]; do
      frames+="$(_egress_draw "$i")"$'\n'
      i=$((i + 1))
    done
    i=0
    while [ "$i" -lt "${#_EGC_P[@]}" ]; do
      _egress_hosts_open "$i"
      _EG_HCUR=$(( ${#_EGH[@]} - 1 ))
      frames+="$(_egress_draw)"$'\n'
      _EG_SCREEN=list
      i=$((i + 1))
    done
    _egress_front_open
    i=0
    while [ "$i" -lt "${#_EGFR[@]}" ]; do
      _EG_FCUR="$i"
      _egress_front_apply "${_EGFR[i]}"
      frames+="$(_egress_draw)"$'\n'
      i=$((i + 1))
    done
    _grouped_list
    for g in top 0 1 2 3 4; do
      [ "$g" = top ] || _egress_group_open "$g"
      _EG_CUR=0
      while [ "$_EG_CUR" -lt "${#_EGR[@]}" ]; do
        frames+="$(_egress_draw)"$'\n'
        _EG_CUR=$((_EG_CUR + 1))
      done
    done
    run _widest_wide <<< "$frames"
    assert [ "$output" -lt "$c" ]
    # Counted a column a character, the frames reach no further either.
    run _widest <<< "$frames"
    assert [ "$output" -lt "$c" ]
    # Every view was in it.
    run _plain "$frames"
    assert_output --partial "Packs (space toggles)"
    assert_output --partial "dev.azure.com"
    assert_output --partial "● No limits"
    assert_output --partial "More tools (space toggles)"
  done
}

@test "egress draw: a row that fits is drawn whole and a row that is cut keeps a column for its ellipsis, as a label with an arrow does for its counter" {
  # What the kit's count changes on the screen, at 80 columns. A name, a tag
  # or a line that fits is drawn as it always was. One that is cut ends one
  # column earlier than it did: the column is the ellipsis's own, for a
  # terminal that draws it two columns wide. The counter of a label stands
  # one column further left for the same reason: a label may hold an arrow.
  # Every label keeps that column, with an arrow or without one, so two
  # counters on one screen end one under the other.
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  local h47 h48
  h47="$(printf 'h%.0s' $(seq 1 43)).com"
  h48="$(printf 'k%.0s' $(seq 1 44)).com"
  printf '[egress]\nmode = strict\nallow = %s\nallow = %s\nallow = a.example.com\nallow = b.example.com\n' "$h47" "$h48" > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 24 80
  _grouped_list
  _egress_cursor_to "host:$h47"
  _egress_measure
  _egress_frame_build "$_EG_CUR"
  # The warning of the head: one mark and amber from it to its end. It is
  # cut, so it ends in column 78.
  run printf '%s' "$_UI_F"
  assert_line --index 2 "  $(printf '%b' "$AMBER")! A caged box will not start on this engine: an engine cleat could not iden…"$'\033[0m\033[K'
  run _plainw <<< "$_UI_F"
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not iden~"
  # A name of 47 characters is the name column's width: whole. Its tag
  # stands in column 57.
  assert_line "  > [v] $h47 ! not checked"
  _egress_cursor_to "host:$h48"
  _egress_frame_build "$_EG_CUR"
  run _plainw <<< "$_UI_F"
  # One character more and it is cut: 45 characters and the ellipsis, where
  # 46 and the ellipsis stood. The tag keeps its column.
  assert_line "  > [v] ${h48:0:45}~  ! not checked"
  # The two labels with their counters: both end in column 78, one under
  # the other. The one with the arrow keeps that column free for the arrow's
  # second where it is drawn wide and the one without keeps it free too.
  assert_line --regexp '^  Services \(space toggles, > opens\) {35}[0-9]-[0-9] of 5$'
  assert_line --regexp '^  Hosts \(space toggles\) {47}[0-9]-[0-9] of 4$'
}

@test "egress draw: every kind of row keeps its name, its words and its tag in the columns it had before the builders made it, at 80 and at 60 columns" {
  # The editor hands a builder a name, a width for it, the words, a tag and
  # the tag's column. Those numbers are the editor's own layout and each is
  # read here off a row. The golden frames hold the same rows in a real
  # terminal. Read with each glyph as one ASCII character.
  trap - DEBUG
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  # 80 columns, the flat list: a pack's name in column 9, its purpose in
  # column 27 and its tag in column 57, where a host's tag stands too.
  _rows_of 40 80
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 2
  run _plainw <<< "$_UI_F"
  assert_line "  Packs (space toggles)                                             1-20 of 26"
  assert_line "    [/] Find a pack"
  assert_line "  > [v] npm               npm, pnpm and yarn"
  assert_line "    [.] github-objects    LFS and release downloads     ! anyone can upload"
  assert_line "    [.] apt-image-extras  Docker's apt repository"
  assert_line "    [v] docs.rs                                         ! not checked"
  assert_line "    [x] api.github.com                                  blocked"
  assert_line "    [+] Add a host"
  assert_line "  On save: 7 hosts allowed"
  assert_line "  ^/v move  space toggle  > open  E save  q cancel"
  # The head and the foot by their bytes: the name bold with what it edits
  # dim in a parenthesis, the context line dim, the status line's label dim
  # and its words not, the key hints dim. A note takes the status line for
  # one frame, dim.
  local b=$'\033[1m' d=$'\033[2m' r=$'\033[0m' k=$'\033[K'
  run printf '%s' "$_UI_F"
  assert_line --index 0 "  ${b}Cleat egress${r} ${d}(what every box may reach)${r}${k}"
  assert_line --index 1 "  ${d}Claude Code's own 5 hosts are always allowed.${r}${k}"
  assert_line "  ${d}On save:${r} 7 hosts allowed${k}"
  assert_line "  ${d}↑/↓ move  space toggle  → open  ⏎ save  q cancel${r}${k}"
  _EGE_MSG="Added docs.rs as a host of your own."
  _egress_frame_build 2
  run printf '%s' "$_UI_F"
  assert_line "  ${d}Added docs.rs as a host of your own.${r}${k}"
  refute_output --partial "On save:"
  _egress_frame_build 2
  run printf '%s' "$_UI_F"
  assert_line "  ${d}On save:${r} 7 hosts allowed${k}"
  # A service's hosts: the name of the service as a title, a tag in column
  # 49.
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  _EG_HCUR=1
  _egress_frame_build
  run printf '%s' "$_UI_F"
  assert_line "  ${b}npm${r} ${d}(npm, pnpm and yarn)${r}${k}"
  run _plainw <<< "$_UI_F"
  assert_line "  npm (npm, pnpm and yarn)"
  assert_line "    [v] registry.npmjs.org                      comes with the pack"
  assert_line "  > [.] registry.yarnpkg.com                    The yarn registry mirror"
  _EG_SCREEN=list
  # The choices: a label in column 7, its words in column 27, now in column
  # 75.
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "    o Development tools   GitHub, npm, PyPI, apt and the usual registries"
  assert_line "  > o Custom              pick services and sites yourself                now"
  # The groups: a label in column 9, its words in column 29, the count in
  # column 72. Then a filter, eleven columns after the find row's words.
  _grouped_list
  _egress_frame_build "$_EG_CUR"
  run _plainw <<< "$_UI_F"
  assert_line "  > [.] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "    [-] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     1 of 8"
  assert_line "    [.] More tools          Docker Hub, Hugging Face, Playwright, docs 0 of 4"
  _EGE_FILTER=git
  _egress_rows_build
  _egress_measure "$_EGE_NPACK"
  _egress_frame_build 1
  run _plainw <<< "$_UI_F"
  assert_line "  Services matching \"git\" (space toggles)                              4 of 26"
  assert_line "  > [/] Find a service           git"
  # 60 columns, where no words stand beside a name: a pack's and a host's
  # tag in column 27, a group's count in column 29, now in column 28 and a
  # tag among a service's hosts in column 35.
  _rows_of 40 60
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 2
  run _plainw <<< "$_UI_F"
  assert_line "  Packs (space toggles)                         1-20 of 26"
  assert_line "  > [v] npm"
  assert_line "    [.] github-objects    ! anyone can upload"
  assert_line "    [v] docs.rs           ! not checked"
  assert_line "    [x] api.github.com    blocked"
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  _EG_HCUR=1
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "    [v] registry.npmjs.org        comes with the pack"
  assert_line "  > [.] registry.yarnpkg.com      The yarn registry mirror"
  _EG_SCREEN=list
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "    o Development tools"
  assert_line "  > o Custom               now"
  _grouped_list
  _egress_frame_build "$_EG_CUR"
  run _plainw <<< "$_UI_F"
  assert_line "  > [.] Code hosting        0 of 5"
  assert_line "    [-] Package registries  1 of 8"
}

@test "egress draw: at 78 columns the flat list, a host row, a service's hosts and the typed choices draw what 77 columns draws and from 79 the words beside a name" {
  # The window the wide layout begins at is one number, _EGRESS_WIDE_COLS,
  # which six places hold the window against. The front screen and a group
  # row have their own tests. These are the other four. Each stood as a
  # literal 78 until the rows were made by the kit's builders. With one of
  # them left at 78 a window of that width drew the choices and the groups
  # narrow and this list wide, its tags cut.
  trap - DEBUG
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  local w
  for w in 77 78; do
    # The flat list: no words beside a pack, its tag in column 27, where a
    # host's tag stands too.
    _rows_of 40 "$w"
    _egress_editor_load ""
    _egress_measure
    _egress_frame_build 2
    run _plainw <<< "$_UI_F"
    assert_line "  > [v] npm"
    assert_line "    [.] github-objects    ! anyone can upload"
    assert_line "    [v] docs.rs           ! not checked"
    assert_line "    [x] api.github.com    blocked"
    # A service's hosts: a tag in column 35.
    _egress_ix_of npm
    _egress_hosts_open "$_EGX"
    _EG_HCUR=1
    _egress_frame_build
    run _plainw <<< "$_UI_F"
    assert_line "    [v] registry.npmjs.org        comes with the pack"
    assert_line "  > [.] registry.yarnpkg.com      The yarn registry mirror"
    _EG_SCREEN=list
    # The typed choices, which a window too short for the editor gets: a
    # label with no words beside it.
    _rows_of 10 "$w"
    run _egress_picker_tui "" "" front <<< "q"
    assert_success
    run _plain "$output"
    assert_line "    2  Development tools"
    refute_output --partial "the usual registries"
  done
  # One column more and each has its words: a pack's purpose with the tag in
  # column 57, a host's tag there too, a tag among a service's hosts in
  # column 49 and what a choice means.
  _rows_of 40 79
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 2
  run _plainw <<< "$_UI_F"
  assert_line "  > [v] npm               npm, pnpm and yarn"
  assert_line "    [.] github-objects    LFS and release downloads     ! anyone can upload"
  assert_line "    [v] docs.rs                                         ! not checked"
  assert_line "    [x] api.github.com                                  blocked"
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  _EG_HCUR=1
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "    [v] registry.npmjs.org                      comes with the pack"
  assert_line "  > [.] registry.yarnpkg.com                    The yarn registry mirror"
  _EG_SCREEN=list
  _rows_of 10 79
  run _egress_picker_tui "" "" front <<< "q"
  assert_success
  run _plain "$output"
  assert_line "    2  Development tools   GitHub, npm, PyPI, apt and the usual registries"
}

@test "egress draw: among a service's hosts a name as long as its column is whole and one a character longer is cut" {
  # The name's column ends one column before the tag's: 39 columns of name
  # in the wide layout, 25 in the narrow one. One column fewer and a name
  # that fits is cut for nothing.
  trap - DEBUG
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  local n39="a2345678901234567890123456789012345.dev" n25="b23456789012345678901.dev"
  assert_equal "${#n39}" 39
  assert_equal "${#n25}" 25
  _rows_of 40 80
  _egress_editor_load ""
  _egress_measure
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  _EGH=("def:$n39" "def:x$n39")
  _EG_HCUR=0
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  > [v] ${n39} comes with the pack"
  assert_line "    [v] x${n39:0:36}~  comes with the pack"
  _EG_SCREEN=list
  _rows_of 40 60
  _egress_editor_load ""
  _egress_measure
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  _EGH=("def:$n25" "def:x$n25")
  _EG_HCUR=0
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  > [v] ${n25} comes with the pack"
  assert_line "    [v] x${n25:0:22}~  comes with the pack"
}

@test "egress groups: a count of two digits leaves the words a column less, one for an empty tick box and one for their ellipsis" {
  # The count stands in one column for every group, one column after the 42
  # the words may take. A count too long for that leaves the words what
  # remains once it and two columns more have theirs: a terminal may draw
  # the dot of an empty tick box and the ellipsis of cut words two columns
  # wide. No group has ten services today. This one is made up.
  ui_utf8
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  _grouped_list
  _egress_group_state() { _EGN=10; _EGM=12; _EGS=none; _EGGH=0; }
  _ui_begin
  _egress_group_line 4 0
  run _plainw <<< "$_UI_F"
  # 80 columns less the last, less 30 before the words' column ends and the
  # 8 of the count: 41, one less for the ellipsis: 40. The words are 42
  # characters, so 38 of them and the ellipsis.
  assert_output "    [.] More tools          Docker Hub, Hugging Face, Playwright, ~  10 of 12"
  run _widest_wide <<< "$_UI_F"
  assert_output 79
  # With room for all 42 the count stands in column 72, as a short one does.
  _rows_of 40 82
  _ui_measure
  _egress_measure
  _ui_begin
  _egress_group_line 4 0
  run _plainw <<< "$_UI_F"
  assert_output "    [.] More tools          Docker Hub, Hugging Face, Playwright, docs 10 of 12"
}

@test "egress pane: a pack's hosts and a host's purpose fill the pane from column 5, where it is drawn" {
  # The pane moved from column 7 to column 5 in 2026-11 and two of its
  # functions went on counting it from column 7: the first line of a pack
  # named a host fewer than the pane holds and a host's purpose was folded
  # two columns early. At 80 columns the pane holds 75.
  _validated
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  local ix x y z w75 w76
  _egress_ix_of npm
  ix="$_EGX"
  x="$(printf 'x%.0s' $(seq 1 18)).com"
  y="$(printf 'y%.0s' $(seq 1 19)).com"
  z="$(printf 'z%.0s' $(seq 1 19)).com"
  # Three hosts whose line is 75 characters: every one is named.
  _EGC_HOSTS[ix]="$x"$'\n'"$y"$'\n'"$z"
  _EGC_CNT[ix]=3
  _EGP=("" "" "" "")
  _egress_pack_pane "$ix"
  assert_equal "${#_EGP[0]}" 75
  assert_equal "${_EGP[0]}" "$x, $y and $z"
  # Drawn, the line ends in the last column but one and is not cut.
  _ui_begin
  _egress_pane_lines
  run _plainw <<< "$_UI_F"
  assert_line "    $x, $y and $z"
  # One character more is one too many: the last host is counted.
  _EGC_HOSTS[ix]="$x"$'\n'"$y"$'\n'"z$z"
  _egress_pack_pane "$ix"
  assert_equal "${_EGP[0]}" "$x, $y and 1 more"
  # A host's purpose of 75 characters stands on one line, with the risk
  # under it. One more and it is folded onto two.
  _egress_hosts_open "$ix"
  _egress_host_ix registry.npmjs.org
  w75="$(printf 'w%.0s' $(seq 1 37)) $(printf 'v%.0s' $(seq 1 37))"
  w76="${w75}u"
  _EGK_W[_EGX]="$w75"
  _egress_hosts_pane "def:registry.npmjs.org"
  assert_equal "${_EGP[0]}" "$w75"
  assert_equal "${_EGP[1]}" "Reaches this service and nothing else."
  _egress_host_ix registry.npmjs.org
  _EGK_W[_EGX]="$w76"
  _egress_hosts_pane "def:registry.npmjs.org"
  assert_equal "${_EGP[0]}" "$(printf 'w%.0s' $(seq 1 37))"
  assert_equal "${_EGP[1]}" "$(printf 'v%.0s' $(seq 1 37))u"
  assert_equal "${_EGP[2]}" "Reaches this service and nothing else."
}

@test "egress draw: a risk word keeps its colour after the cut" {
  _rows_of 60 120
  _egress_editor_load ""
  _egress_measure
  run bash -c 'cat' < <(_egress_draw 1)
  assert_output --partial "$(printf '%b' "$AMBER")! reaches other sites"
  assert_output --partial "$(printf '%b' "$AMBER")! anyone can upload"
  refute_output --partial '\033'
}

@test "egress draw: every risky pack row carries its risk word and no safe row does" {
  _rows_of 60 120
  _egress_editor_load ""
  _egress_measure
  local i ix p line
  _egress_frame_build 0
  i=0
  while [ "$i" -lt "${#_EGO[@]}" ]; do
    ix="${_EGO[i]}"
    p="${_EGC_P[ix]}"
    line="$(printf '%s\n' "$_UI_F" | _plainw | grep -E "^ {2,4}(> )?\[.\] $p +" || true)"
    case "${_EGC_WORD[ix]}" in
      shared) assert_equal "${line##* ! }" "reaches other sites" ;;
      "open tenancy") assert_equal "${line##* ! }" "anyone can upload" ;;
      unaudited) assert_equal "${line##* ! }" "not checked" ;;
      *)
        case "$line" in *" ! "*) fail "a safe pack carries a risk word: $line" ;; esac ;;
    esac
    i=$((i + 1))
  done
}

@test "egress draw: the mode row names what the mode does for every ring value" {
  trap - DEBUG
  _rows_of 40
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  local m
  _egress_editor_load ""
  _egress_measure
  for m in strict open off; do
    _EGE_MODE="$m"
    run _plain "$(_egress_draw 5)"
    case "$m" in
      strict) assert_output --partial "Mode    strict     (only the hosts ticked below)" ;;
      open) assert_output --partial "Mode    open       (per box only, not saved here)" ;;
      off) assert_output --partial "Mode    off        (no control for new boxes)" ;;
    esac
  done
  _egress_editor_load main
  _egress_measure
  for m in inherit strict open off; do
    _EGE_MODE="$m"
    run _plain "$(_egress_draw 0)"
    case "$m" in
      inherit) assert_output --partial "Mode  ‹ inherit ›  (same as every box: strict)" ;;
      strict) assert_output --partial "Mode  ‹ strict ›   (only the hosts ticked below)" ;;
      open) assert_output --partial "Mode  ‹ open ›     (any host until it stops, logged)" ;;
      off) assert_output --partial "Mode  ‹ off ›      (no control: any host, any port)" ;;
    esac
  done
}

@test "egress picker: a keypress forks nothing and calls docker nothing but the one reading of the window" {
  trap - DEBUG
  # The first editor ran about 300 processes and 3 docker calls on every key,
  # which was its lag. One fork and one exec a frame are what is left: the
  # window is read before every frame (stty size, run by exec in a command
  # substitution), since no signal says it was resized. The terminal here
  # answers 30 by 110, so that one reading is all it takes. It is counted
  # and not recorded (ui_reading). The two readings it replaced are. The real loop runs over every row kind, both editors,
  # with a DEBUG trap armed from its first key. It records any command
  # substitution, any command run in a child process (a subshell, a pipeline,
  # a process substitution) and any command that is not a builtin, a keyword
  # or a function. BASHPID marks a child on bash 4 and later, BASH_SUBSHELL
  # the rest on 3.2. The stub's call log records docker. The kit runs a frame
  # function handed to it by name as "$2". The trap sees those words twice:
  # in _ui_field, where it is given that function's second argument, then on
  # the way into the frame function. Any other "$2" is recorded.
  #
  # A pipeline of builtins (: | :) forks for each of its parts and shows none
  # of those signs: bash runs the trap for each part in the parent before it
  # forks, so the trap is in no subshell there and the command's text holds
  # no bar. It is seen one command later, by the statuses it leaves: more
  # than one in PIPESTATUS means the command before this one was a pipeline.
  # Until 2026-11-15 the test let such a pipeline pass.
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  local words box log="$TEST_TEMP/forks" me i j n fields
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  me="${BASHPID:-}"
  : > "$log"
  UI_READS=0
  ui_window "30 110"
  _fd_trap() {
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
    if [ "$w" = '"$2"' ]; then
      declare -F "${1:-}" >/dev/null 2>&1 && return 0
      [ "${FUNCNAME[2]:-}" = _ui_field ] && return 0
    fi
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  _rows_of 30
  for box in "" main front boxfront; do
    # The keys: the ring both ways, then every row. A pack is ticked and
    # unticked and its hosts opened, keyed and left, a host row is ticked
    # twice. Find and Add are passed by, since a prompt may fork.
    case "$box" in front) _egress_editor_load "" ;; boxfront) _egress_editor_load main ;; *) _egress_editor_load "$box" ;; esac
    K=(RIGHT RIGHT RIGHT RIGHT LEFT LEFT LEFT LEFT OTHER DOWN)
    # The third walk opens on the front screen, on Custom, which this file
    # amounts to. Enter opens the list, which is the grouped one there: the
    # rows it will have are built here to key them. The list opens on its
    # first group, so the walk goes up to the mode row, turns the ring once
    # round with the right arrow and comes back down to that group, where
    # each group's keys land on its own row.
    if [ "$box" = front ]; then
      K=(ENTER UP UP RIGHT RIGHT RIGHT OTHER DOWN DOWN)
      _EGE_GROUPED=1
      _egress_rows_build
    fi
    n="${#_EGR[@]}"
    # Every pack row is walked in the global editor. The box editor keys
    # every third, which still meets each kind of row (on, off, no default
    # host, a part to type) at a third of the cost.
    i=2
    while [ "$i" -lt "$n" ]; do
      case "${_EGR[i]}" in
        pack:*)
          if [ -z "$box" ] || [ $(( i % 3 )) = 0 ]; then
            K+=(SPACE LEFT SPACE LEFT RIGHT DOWN SPACE SPACE UP LEFT DOWN)
          else
            K+=(DOWN)
          fi ;;
        group:*)
          # A group is ticked whole and unticked whole, then opened: each of
          # its packs is ticked twice and its hosts opened, keyed and left.
          # Left from its last pack is the groups again. Opened once more,
          # Esc is the groups too.
          K+=(SPACE SPACE RIGHT)
          _egress_nl_count "${_EGG_PACKS[${_EGRI[i]}]}"
          for j in $(seq 1 "$_EGN"); do K+=(SPACE SPACE RIGHT DOWN SPACE SPACE UP LEFT DOWN); done
          K+=(UP LEFT RIGHT DOWN ESC DOWN) ;;
        host:*) K+=(SPACE SPACE DOWN) ;;
      esac
      i=$((i + 1))
    done
    for i in $(seq 1 $(( n + 2 ))); do K+=(UP); done
    # The fourth walk is a box from its two choices: both rows, the keys
    # that do nothing, the list from Custom, then each group ticked whole
    # and unticked whole (the set a box turns off), opened, a pack of it
    # ticked twice, left. Esc is the choices again, then both rows once more.
    if [ "$box" = boxfront ]; then
      K=(DOWN UP OTHER RIGHT LEFT DOWN RIGHT)
      for j in 1 2 3 4 5; do K+=(SPACE SPACE SPACE RIGHT SPACE SPACE LEFT DOWN); done
      K+=(SPACE SPACE ESC UP DOWN ENTER ESC)
    fi
    # Then Esc back to the choices: every row both ways, the keys that do
    # nothing on No limits, the list from Development tools with its first
    # group unticked and opened, a pack's hosts from inside it, then Esc
    # three times: the group's packs, the groups, the choices. The list
    # again from Custom by space and by enter. Back each time, by Esc and
    # then by the left arrow: from a group row and from the mode row.
    if [ "$box" = front ]; then
      K+=(ESC DOWN UP UP UP UP OTHER LEFT RIGHT SPACE DOWN RIGHT SPACE RIGHT DOWN SPACE ESC ESC ESC)
      K+=(UP UP DOWN DOWN SPACE ESC UP UP UP DOWN DOWN DOWN ENTER DOWN ESC OTHER)
      K+=(ENTER LEFT ENTER UP UP LEFT)
    fi
    K+=(QUIT)
    KI=0
    UI_READS=0
    _ui_key() {
      if [ "$KI" = 0 ]; then
        : > "$DOCKER_CALLS"
        set -T
        trap '_fd_trap "${2:-}"' DEBUG
      fi
      _UI_KEY="${K[$KI]:-QUIT}"
      KI=$((KI + 1))
    }
    # A prompt the walk lands on answers end of input.
    if [ "$box" = front ]; then
      _egress_picker_tui "" "" front > "$TEST_TEMP/frames" < /dev/null
    elif [ "$box" = boxfront ]; then
      _egress_picker_tui main "" front > "$TEST_TEMP/frames" < /dev/null
    else
      _egress_picker_tui "$box" > "$TEST_TEMP/frames" < /dev/null
    fi
    trap - DEBUG
    set +T
    run cat "$log"
    assert_output ""
    run cat "$DOCKER_CALLS"
    assert_output ""
    assert [ "$KI" -gt 30 ]
    # The window was read once before every frame after the first key (the
    # last key leaves with no frame after it) and once more each time a typed
    # field opened (_ui_field reads at its start). Only the walk with no box
    # opens one: the first DOWN puts the cursor on the find row, so the first
    # SPACE of the first pack's keys opens the filter field and the SPACE two
    # keys later opens it again. Each reads end of input at once and closes.
    # No other walk keys a SPACE on that row. Not a floor: a second reading
    # a key is a fork a key nobody asked for.
    if [ -z "$box" ]; then fields=2; else fields=0; fi
    assert_equal "$UI_READS" $(( KI - 1 + fields ))
    # The third walk drew both screens, so its keys landed where they say.
    if [ "$box" = front ]; then
      run _plainw < "$TEST_TEMP/frames"
      assert_output --partial "> o Development tools"
      assert_output --partial "esc back  q cancel"
      # The list it keyed was the grouped one, drilled into and left.
      assert_output --partial "> [-] Code hosting"
      assert_output --partial "  Package registries (space toggles)"
      assert_output --partial "> [.] github-objects"
      assert_equal "$KI" "${#K[@]}"
    fi
    if [ "$box" = boxfront ]; then
      run _plainw < "$TEST_TEMP/frames"
      assert_output --partial "> o Same as every box"
      assert_output --partial "> o Custom"
      assert_output --partial "> [v] Code hosting"
      assert_output --partial "> [.] Code hosting"
      assert_output --partial "  Cloud (space toggles)"
      assert_equal "$KI" "${#K[@]}"
    fi
  done
}

@test "egress picker: the engine is probed once per editor, never per draw" {
  _rows_of 30
  local once
  : > "$DOCKER_CALLS"
  _egress_editor_load ""
  once="$(wc -l < "$DOCKER_CALLS" | tr -d ' ')"
  assert [ "$once" -gt 0 ]
  : > "$DOCKER_CALLS"
  _keys DOWN DOWN SPACE DOWN RIGHT LEFT UP LEFT RIGHT DOWN DOWN SPACE QUIT
  run _egress_picker_tui ""
  assert_success
  run bash -c 'wc -l < "$1" | tr -d " "' _ "$DOCKER_CALLS"
  assert_output "$once"
}

@test "egress picker: the add row is reachable by arrow keys alone" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local add
  add="$(_row_index "$_EGRESS_ROW_ADD")"
  _keys $(_downs "$add") SPACE ENTER
  run _egress_picker_tui "" <<< $'docs.rs\ny'
  assert_success
  run _read_section_all_from_file "$CLEAT_GLOBAL_CONFIG" egress allow
  assert_output "docs.rs"
}

@test "egress picker: the filter row shows the active filter" {
  _rows_of 30
  _egress_editor_load ""
  local f
  f="$(_row_index "$_EGRESS_ROW_FILTER")"
  _keys $(_downs "$f") SPACE QUIT
  run _egress_picker_tui "" <<< "APT"
  run _plain "$output"
  assert_output --partial "[/] Find a pack           apt"
  assert_output --partial "Packs matching \"apt\" (space toggles)"
  assert_output --partial "3 of 26"
}

@test "egress picker: an unknown key is ignored, not a cancel" {
  _rows_of 30
  _keys OTHER OTHER DOWN QUIT
  run _egress_picker_tui ""
  assert_success
  run grep -c "Cancelled" <<< "$output"
  assert_output "1"
  run cat "$TEST_TEMP/kp"
  assert_output "4"
}

@test "egress picker: q and escape write nothing, whatever was ticked" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _keys DOWN DOWN SPACE RIGHT DOWN SPACE LEFT QUIT
  run _egress_picker_tui ""
  assert_success
  assert_output --partial "Cancelled."
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # Esc ends the editor itself, before the stream could run out.
  _keys ESC DOWN DOWN
  run _egress_picker_tui ""
  assert_output --partial "Cancelled."
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "egress picker: enter reviews and saves from any row" {
  trap - DEBUG
  # The maintainer's rule: enter saves from every row, as cleat config does.
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local gh r n
  gh="$(_row_index pack:github)"
  for r in mode "$_EGRESS_ROW_FILTER" pack:npm "$_EGRESS_ROW_ADD"; do
    rm -f "$CLEAT_GLOBAL_CONFIG"
    _egress_editor_load ""
    n="$(_row_index "$r")"
    _keys $(_downs "$gh") SPACE $(_ups 60) $(_downs "$n") ENTER
    run _egress_picker_tui "" <<< "y"
    assert_success
    run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
    assert_output "mode = strict
pack = github"
  done
  # And from a pack's hosts.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _keys $(_downs "$gh") SPACE RIGHT ENTER
  run _egress_picker_tui "" <<< "y"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = github"
}

@test "egress picker: space ticks a pack and the save writes it" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local gh
  gh="$(_row_index pack:github)"
  _keys $(_downs "$gh") SPACE ENTER
  run _egress_picker_tui "" <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = github"
}

@test "egress picker: the containers pack ticks like any pack, for pulls without a Docker daemon" {
  # It once needed the docker cap, which egress control refuses, so it could
  # never be ticked. A registry pull needs no daemon (skopeo, crane, oras).
  # With the cap the host daemon pulls, outside the box's egress anyway.
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 60
  _egress_editor_load ""
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --regexp "\[·\] containers +skopeo, crane and oras +! anyone can upload"
  refute_output --partial "docker cap"
  _egress_toggle pack:containers
  run _egress_is_ticked containers
  assert_success
  # From its hosts too: space on a host that comes with it ticks the pack.
  _egress_toggle pack:containers
  _egress_ix_of containers
  _egress_hosts_open "$_EGX"
  _UI_KEY=SPACE
  _egress_tui_key
  run _egress_is_ticked containers
  assert_success
  _EG_SCREEN=list
  # And from the typed picker, which saves it.
  _egress_editor_load ""
  run _egress_picker_text "" <<< $'containers\ndone\ny'
  refute_output --partial "docker cap"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "pack = containers"
}

@test "egress picker: a pack with no default host cannot be ticked as a pack" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 40
  _egress_editor_load ""
  _egress_toggle pack:github-objects
  run _egress_is_ticked github-objects
  assert_failure
  # Space on its row opens its hosts, to pick one by one.
  _egress_cursor_to pack:github-objects
  _UI_KEY=SPACE
  _egress_tui_key
  run echo "$_EG_SCREEN"
  assert_output "hosts"
  run _egress_picker_text "" <<< $'github-objects\nq'
  assert_output --partial "github-objects has no host that comes with it."
}

@test "egress picker: left and right turn the mode ring, a box's ring starts at inherit" {
  _egress_editor_load ""
  _egress_mode_step 1
  run echo "$_EGE_MODE"
  assert_output "open"
  _egress_mode_step 1
  _egress_mode_step 1
  run echo "$_EGE_MODE"
  assert_output "strict"
  _egress_mode_step -1
  run echo "$_EGE_MODE"
  assert_output "off"
  _egress_editor_load main
  run echo "$_EGE_MODE"
  assert_output "inherit"
  _egress_mode_step 1
  run echo "$_EGE_MODE"
  assert_output "strict"
}

@test "egress picker: left and right do nothing off the mode row" {
  _rows_of 30
  _egress_editor_load ""
  _egress_cursor_to pack:github
  _UI_KEY=LEFT
  _egress_tui_key
  run echo "$_EGE_MODE $_EG_SCREEN"
  assert_output "strict list"
  _egress_cursor_to "$_EGRESS_ROW_ADD"
  _UI_KEY=RIGHT
  _egress_tui_key
  run echo "$_EGE_MODE $_EG_SCREEN"
  assert_output "strict list"
  _EG_CUR=0
  _UI_KEY=LEFT
  _egress_tui_key
  run echo "$_EGE_MODE"
  assert_output "off"
}

@test "egress picker: right on a pack opens its hosts and space there ticks the pack" {
  _rows_of 30
  _egress_editor_load ""
  local go
  go="$(_row_index pack:go)"
  _keys $(_downs "$go") RIGHT SPACE QUIT
  run _egress_picker_tui ""
  run _plain "$output"
  assert_output --partial "go (go get and go mod)"
  assert_output --partial "comes with the pack"
  assert_output --partial "[✔] proxy.golang.org"
  # q on the hosts leaves the whole editor, as it does from any depth: the
  # key after it is never read. It went back to the list until 2026-11.
  _keys $(_downs "$go") RIGHT QUIT DOWN
  run _egress_picker_tui ""
  run grep -c "Cancelled" <<< "$output"
  assert_output "1"
  run cat "$TEST_TEMP/kp"
  assert_output "$(( go + 2 ))"
  # Esc and the left arrow go one level back, to the list, where the editor
  # carries on. q asks to leave from where it stands.
  _egress_hosts_open "${_EGRI[$go]}"
  _UI_KEY=ESC
  _egress_tui_key
  assert_equal "$_EG_SCREEN|$_EG_ACT" "list|"
  _egress_hosts_open "${_EGRI[$go]}"
  _UI_KEY=LEFT
  _egress_tui_key
  assert_equal "$_EG_SCREEN|$_EG_ACT" "list|"
  _egress_hosts_open "${_EGRI[$go]}"
  _UI_KEY=QUIT
  _egress_tui_key
  assert_equal "$_EG_SCREEN|$_EG_ACT" "hosts|cancel"
}

@test "egress picker: the key hints of a service's hosts name Esc and q and say what space asks for on a host with a part to type" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  _egress_editor_load ""
  _egress_measure
  local at i=0
  at="$(_row_index pack:atlassian)"
  _egress_hosts_open "${_EGRI[$at]}"
  # A host that comes with the service: space toggles the service.
  assert_equal "${_EGH[0]%%:*}" def
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  ^/v move  space toggle  E save  esc back  q cancel"
  # A host with a part to type: space asks for it.
  while [ "$i" -lt "${#_EGH[@]}" ]; do
    case "${_EGH[i]}" in tpl:*) _EG_HCUR="$i" ;; esac
    i=$((i + 1))
  done
  assert_equal "${_EGH[$_EG_HCUR]%%:*}" tpl
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  ^/v move  space type the name  E save  esc back  q cancel"
  # Esc is named only where the whole line fits the window by the kit's
  # count, which budgets each arrow of the first item two columns: 57
  # characters are 59 columns and end, after the margin of 2, on column 61.
  # So a window of 62 columns is the first that names it. Until the rows
  # were made by the kit's builders the editor counted characters and named
  # it from 60, where a terminal that draws the arrows wide had the line
  # end in its last column. Esc works where it is not named.
  ui_utf8
  _rows_of 40 62
  _ui_measure
  _egress_measure
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  ^/v move  space type the name  E save  esc back  q cancel"
  _rows_of 40 61
  _ui_measure
  _egress_measure
  _egress_frame_build
  run _plainw <<< "$_UI_F"
  assert_line "  ^/v move  space type the name  E save  q cancel"
  refute_output --partial "esc back"
}

@test "egress picker: a host added on its own from a pack's hosts is saved as a host of yours" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local npm
  npm="$(_row_index pack:npm)"
  _keys $(_downs "$npm") RIGHT DOWN SPACE ENTER
  run _egress_picker_tui "" <<< "y"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
allow = registry.yarnpkg.com"
}

@test "egress picker: a named site is saved as an exact allow and a dot is refused" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  _egress_ix_of atlassian
  _egress_hosts_open "$_EGX"
  _EG_HCUR=$(( ${#_EGH[@]} - 1 ))
  run printf '%s' "${_EGH[$_EG_HCUR]}"
  assert_output "tpl:{site}.atlassian.net"
  _egress_fill_prompt <<< $'acme.evil.com\n-acme\nAcme' > "$TEST_TEMP/out"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "Only letters, digits and dashes, like acme."
  assert_output --partial "A name cannot start or end with a dash."
  run printf '%s' "$_EGE_HOSTS"
  assert_output "acme.atlassian.net"
  run printf '%s' "$_EG_SCREEN ${_EGR[$_EG_CUR]}"
  assert_output "list host:acme.atlassian.net"
}

@test "egress picker: a host typed in the wrong shape is refused with the reason and no lost typing" {
  _rows_of 30
  _egress_editor_load ""
  _egress_add_prompt <<< $'*.acme.internal\nhttps://Docs.RS/\nhttp://deb.debian.org:80\nuser@git.acme.internal/repo\ndocs.rs' > "$TEST_TEMP/out"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "No wildcards"
  assert_output --partial "Did you mean:  docs.rs"
  assert_output --partial "Port 80 carries no ClientHello"
  assert_output --partial "No userinfo and no path"
  run printf '%s' "$_EGE_HOSTS"
  assert_output "docs.rs"
}

@test "egress picker: a prompt draws inside the frame, never under it" {
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_add_prompt <<< $'*.bad\ndocs.rs' > "$TEST_TEMP/out"
  # Everything written is a frame or the field's row: it starts with the
  # title's margin and no cursor address is in it.
  run head -c 2 "$TEST_TEMP/out"
  assert_output "  "
  run grep -c $'\033\\[[0-9;]*H' "$TEST_TEMP/out"
  assert_output 0
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "  Add a host > "
  # The field's row is the frame's last line, 28 rows under its first. The
  # cursor goes down there by a relative move, once for every frame drawn:
  # the prompt as it opens, the refusal, then the prompt again.
  run sort -u < <(grep -ao $'\033''\[[0-9]*B' "$TEST_TEMP/out")
  assert_output $'\033[28B'
  run grep -ac $'\033\\[28B' "$TEST_TEMP/out"
  assert_output 2
  # After a key only that row is written again: a carriage return, the row
  # cleared, the label and the text. Nothing is printed under the frame.
  run grep -ac $'\r\033\\[K  .*Add a host >' "$TEST_TEMP/out"
  refute_output 0
  # Each frame that follows a field first hides the cursor and goes back up
  # the same 28 rows.
  run grep -ac $'\033\\[?25l\r\033\\[28A' "$TEST_TEMP/out"
  assert_output 1
}

@test "egress picker: Esc goes back from every prompt and changes nothing" {
  # Each prompt gets Esc, then more typing two seconds after the prompt has
  # read it, well after Esc has had its second. The prompt must be gone by
  # then and leave that typing unread, so end of input cannot stand in for
  # Esc. The two seconds count from the prompt's own read of the Esc
  # (ui_typed_esc_then, test/setup.bash): counted from the writer's side they
  # were spent while a slow shell still drew the frame. fd 7: bats owns fd 3.
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  ui_esc_watch
  local rest rc
  # Add a host: what was typed is dropped.
  rc=0
  exec 7< <(ui_typed_esc_then 'docs.rs\033' 2 'later.example.com\n')
  _egress_add_prompt <&7 > "$TEST_TEMP/out.add" || rc=$?
  IFS= read -r rest <&7 || true
  exec 7<&-
  assert_equal "$rc" 1
  assert_equal "$rest" "later.example.com"
  run printf '%s' "$_EGE_HOSTS"
  assert_output ""
  run printf '%s' "$_UI_FIELD"
  assert_output ""
  # Find a pack: the filter stays as it was.
  _EGE_FILTER=git
  _egress_rows_build
  exec 7< <(ui_typed_esc_then 'npm\033' 2 'later\n')
  _egress_filter_prompt <&7 > "$TEST_TEMP/out.find"
  IFS= read -r rest <&7 || true
  exec 7<&-
  assert_equal "$rest" "later"
  run printf '%s' "$_EGE_FILTER"
  assert_output "git"
  _EGE_FILTER=""
  _egress_rows_build
  # The part in braces: no host, still on the pack's hosts.
  _egress_ix_of atlassian
  _egress_hosts_open "$_EGX"
  _EG_HCUR=$(( ${#_EGH[@]} - 1 ))
  rc=0
  exec 7< <(ui_typed_esc_then 'acme\033' 2 'later\n')
  _egress_fill_prompt <&7 > "$TEST_TEMP/out.fill" || rc=$?
  IFS= read -r rest <&7 || true
  exec 7<&-
  assert_equal "$rc" 1
  assert_equal "$rest" "later"
  run printf '%s|%s' "$_EGE_HOSTS" "$_EG_SCREEN"
  assert_output "|hosts"
  # Each prompt says so.
  local f
  for f in add find fill; do
    run _plain "$(cat "$TEST_TEMP/out.$f")"
    assert_output --partial "Esc goes back."
  done
}

@test "egress picker: Esc in the add prompt goes back to the list and the editor carries on" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local add
  add="$(_row_index "$_EGRESS_ROW_ADD")"
  # The keys after the prompt come from the list: the prompt reads its own
  # line from stdin, which goes on after Esc has had its second.
  _keys $(_downs "$add") SPACE UP QUIT
  ui_esc_watch
  run _egress_picker_tui "" < <(ui_typed_esc_then 'docs.rs\033' 2 'x\n')
  assert_success
  run _plain "$output"
  refute_output --partial "Added"
  assert_output --partial "Cancelled."
}

@test "egress picker: Esc twice is Esc while Esc with an arrow or a letter types nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  local rest rc=0
  # Esc twice goes back. What is typed later stays unread.
  ui_esc_watch
  exec 7< <(ui_typed_esc_then 'docs.rs\033\033' 2 'x\n')
  _egress_add_prompt <&7 > "$TEST_TEMP/out" || rc=$?
  IFS= read -r rest <&7 || true
  exec 7<&-
  assert_equal "$rc" 1
  assert_equal "$rest" "x"
  run printf '%s' "$_EGE_HOSTS"
  assert_output ""
  # Esc then an arrow inside Esc's second is how some terminals send
  # Option+Down. It is read whole and types nothing: no stray B.
  _egress_add_prompt < <(printf 'docs.rs\033\033[B\n') > "$TEST_TEMP/out"
  run printf '%s' "$_EGE_HOSTS"
  assert_output "docs.rs"
  _egress_editor_load ""
  # Option+Left in Terminal.app sends ESC b. It moves nothing here and must
  # not close the prompt, though no second byte follows within the second:
  # bash 3.2 threw away the b and read it as Esc.
  exec 7< <(printf 'docs.r\033b'; sleep 2; printf 's\n')
  _egress_add_prompt <&7 > "$TEST_TEMP/out"
  exec 7<&-
  run printf '%s' "$_EGE_HOSTS"
  assert_output "docs.rs"
}

@test "egress picker: the key reader tells Esc from arrows, chords and longer sequences" {
  local s want
  for s in $'\e[A:UP' $'\eOA:UP' $'\e[B:DOWN' $'\eOB:DOWN' $'\e[C:RIGHT' $'\eOC:RIGHT' $'\e[D:LEFT' $'\eOD:LEFT' $'\e:ESC' $'\eb:OTHER' $'\e[3~:OTHER' $'\e[1;5C:OTHER' $'\e\e[B:OTHER' $'\e\e:ESC'; do
    want="${s##*:}"
    _ui_key <<< "${s%:*}"
    assert_equal "$_UI_KEY" "$want"
  done
  # A longer sequence is read to its end: the key after it is the next key.
  _ui_key < <(printf '\033[3~q')
  assert_equal "$_UI_KEY" OTHER
  { _ui_key; _ui_key; } < <(printf '\033[3~q')
  assert_equal "$_UI_KEY" QUIT
}

@test "egress picker: a key that is not plain ASCII shows as ? and is never dropped from the line" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30 60
  _egress_editor_load ""
  _egress_measure
  # A paste of bücher.de must not become bcher.de.
  _egress_add_prompt < <(printf 'b\303\274cher.de\n') > "$TEST_TEMP/out" || true
  run printf '%s' "$_EGE_HOSTS"
  assert_output ""
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "Only plain ASCII can be typed here."
  assert_output --regexp "Add a host > b\?+cher\.de"
  # Wide characters never widen the line past the window.
  local o
  _egress_add_prompt < <(printf '%s\033' "$(printf '例%.0s' $(seq 1 40))") > "$TEST_TEMP/out" || true
  # The frame is drawn twice, when the prompt opens and when the refusal
  # first shows, not once a byte: a long paste stays cheap, which bash 3.2
  # needs. Every frame ends in one ESC[J.
  run grep -ao $'\033\\[J' "$TEST_TEMP/out"
  assert_equal "${#lines[@]}" 2
  # Every row written, the field's own after each key among them.
  run _widest < "$TEST_TEMP/out"
  assert [ "$output" -lt 60 ]
  assert [ "$output" -gt 40 ]
}

@test "egress picker: a prompt holds 253 characters, shows the cursor while typing and hides it after" {
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _ui_field "Add a host >" _egress_field_frame < <(printf '%s\n' "$(printf 'a%.0s' $(seq 1 300))") > "$TEST_TEMP/out"
  assert_equal "${#_UI_IN}" 253
  # Shown once, in the one write that takes it down to the field's row and
  # puts it after the label: it never shows on the title.
  run grep -ac $'\033\\[?25h' "$TEST_TEMP/out"
  assert_output "1"
  run grep -ac $'\033\\[28B\r\033\\[K  .*Add a host >.*\033\\[?25h' "$TEST_TEMP/out"
  assert_output "1"
  # The field leaves it on that row. The frame that follows hides it before
  # it goes back up, in the same write.
  assert_equal "$_UI_AT" prompt
  _egress_draw 0 > "$TEST_TEMP/next"
  run head -c 12 "$TEST_TEMP/next"
  assert_output $'\033[?25l\r\033[28A'
  assert_equal "$_UI_AT" top
}

@test "egress picker: a resize while typing ends the prompt when the window is too small and redraws it when not" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  # The resize arrives after the second key, while the prompt waits for the
  # third: the check after that key must see it.
  eval "$(declare -f _ui_field_echo | sed '1s/_ui_field_echo/_eg_echo_real/')"
  _EG_NECHO=0
  _EG_TO=15
  _ui_field_echo() {
    _EG_NECHO=$((_EG_NECHO + 1))
    if [ "$_EG_NECHO" = 3 ]; then
      _rows_of "$_EG_TO"
    fi
    _eg_echo_real
  }
  local rc=0
  _egress_add_prompt < <(printf 'docs.rs\n') > "$TEST_TEMP/out" || rc=$?
  assert_equal "$rc" 1
  run printf '%s' "$_EGE_HOSTS"
  assert_output ""
  # Grown to 40 rows: the frame is drawn again and the line moves to its
  # last row. The name goes in. A region of its own, as the editor's loop
  # closes the one whose prompt ended.
  _UI_AT=none
  _UI_DRAWN=0
  _rows_of 30
  _ui_measure
  _egress_measure
  _EG_NECHO=0
  _EG_TO=40
  _egress_add_prompt < <(printf 'docs.rs\n') > "$TEST_TEMP/out"
  run printf '%s' "$_EGE_HOSTS"
  assert_output "docs.rs"
  # The frame of 39 lines is drawn from the old one's first line, 28 rows up
  # from the field. The field's row is then 38 rows under it.
  run grep -ac $'\033\\[?25l\r\033\\[28A' "$TEST_TEMP/out"
  assert_output "1"
  run grep -ac $'\033\\[38B' "$TEST_TEMP/out"
  assert_output "1"
}

@test "egress picker: a prompt edits its line a key at a time" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  local in
  # Backspace (both bytes), Ctrl-U, arrows and longer key sequences, a tab.
  for in in 'docs.rx\177s' 'docs.rt\bs' 'junk\025docs.rs' 'do\033[Dcs\033[3~.rs\033[1;5C' 'do\tcs.\033OArs' 'docs.r\033bs'; do
    _egress_editor_load ""
    _egress_measure
    _egress_add_prompt < <(printf "$in\n") > "$TEST_TEMP/out"
    run printf '%s' "$_EGE_HOSTS"
    assert_output "docs.rs"
  done
  # Ctrl-D on an empty line goes back, on a typed one it is ignored.
  _egress_editor_load ""
  _egress_measure
  _egress_add_prompt < <(printf '\004docs.rs\n') > "$TEST_TEMP/out" || true
  run printf '%s' "$_EGE_HOSTS"
  assert_output ""
  _egress_add_prompt < <(printf 'docs\004.rs\n') > "$TEST_TEMP/out"
  run printf '%s' "$_EGE_HOSTS"
  assert_output "docs.rs"
}

@test "egress picker: a long typed line keeps its end in view and never wraps" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  local c long o
  long="$(printf 'a%.0s' $(seq 1 150)).example.com"
  for c in 60 80; do
    _rows_of 30 "$c"
    _egress_editor_load ""
    _egress_measure
    _egress_add_prompt < <(printf '%s\033' "$long") > "$TEST_TEMP/out" || true
    # Each write of the field's row starts with a carriage return and
    # clears the row. The last one holds the end of the name.
    o="$(cat "$TEST_TEMP/out")"
    run _plainw <<< "${o##*$'\r\033[K'}"
    assert_output --regexp "Add a host > ~a+\.example\.com$"
    run _widest < "$TEST_TEMP/out"
    assert [ "$output" -lt "$c" ]
    assert [ "$output" -ge $(( c - 2 )) ]
  done
}

@test "egress picker: typing in a prompt forks nothing but the one reading of the window after each key" {
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  local words log="$TEST_TEMP/forks"
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  : > "$log"
  # The field runs its frame function as "$2". The trap sees those words in
  # _ui_field, where it is given that second argument, then on the way into
  # the frame function. Any other "$2" is recorded. The window is read after
  # every key, since no signal says it was resized: one stty size run by
  # exec in a command substitution. The terminal answers 30 by 110, so that
  # reading is all it takes. It is counted and not recorded.
  UI_READS=0
  ui_window "30 110"
  _fd_trap() {
    # The one reading of the window before a frame (ui_reading).
    ui_reading "$BASH_COMMAND" "${FUNCNAME[1]:-}" && return 0
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    if [ "$w" = '"$2"' ]; then
      declare -F "${1:-}" >/dev/null 2>&1 && return 0
      [ "${FUNCNAME[2]:-}" = _ui_field ] && return 0
    fi
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  printf 'docs.rx\177s\033[Dz\025docs.rs\n' > "$TEST_TEMP/in"
  set -T
  trap '_fd_trap "${2:-}"' DEBUG
  _ui_field "Add a host >" _egress_field_frame < "$TEST_TEMP/in" > "$TEST_TEMP/out"
  trap - DEBUG
  set +T
  run cat "$log"
  assert_output ""
  run printf '%s' "$_UI_IN"
  assert_output "docs.rs"
  # Once before the frame and once after each of the 19 keys before the
  # Enter that ends the line (an arrow is one key).
  assert_equal "$UI_READS" 20
}

@test "egress draw: one blank line always sits over the footer, however full the pane" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 40
  local box i out ix
  for box in "" main; do
    _egress_editor_load "$box"
    _egress_measure
    i=0
    while [ "$i" -lt "${#_EGR[@]}" ]; do
      out+="$(_egress_draw "$i")"$'\n'
      i=$((i + 1))
    done
    for ix in "${_EGO[@]}"; do
      _egress_hosts_open "$ix"
      out+="$(_egress_draw)"$'\n'
      _EG_SCREEN=list
    done
  done
  # The line over every "On save:" is blank, even under a full pane (the mode
  # row's is).
  run awk '/On save:/ { n++; if (prev !~ /^[[:space:]]*$/) bad++ } { prev = $0 } END { print n + 0, bad + 0 }' < <(_plainw <<< "$out")
  assert_output --regexp "^[1-9][0-9]* 0$"
}

@test "egress picker: the review takes the frame's place as printed lines and a no brings the frame back under it" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local gh
  gh="$(_row_index pack:github)"
  _keys $(_downs "$gh") SPACE ENTER QUIT
  run _egress_picker_tui "" <<< "n"
  local drawn="$output" review
  run _plain "$drawn"
  assert_output --partial "Save what every box may reach?"
  assert_output --partial "Not saved. Your changes are still here."
  assert_output --partial "Cancelled."
  # No screen is wiped. The frame alone is erased, once, from the blank line
  # it opened under. Then the cursor is shown for the question.
  run grep -c $'\033\\[2J\\|\033\\[H' <<< "$drawn"
  assert_output "0"
  run grep -c $'\r\033\\[1A\033\\[J\033\\[?25h' <<< "$drawn"
  assert_output "1"
  # The review is printed where the frame stood, not under it: what follows
  # the erase begins with the review's own blank line and its first words.
  review="${drawn#*$'\r\033[1A\033[J\033[?25h'}"
  run _plain "${review:0:60}"
  assert_output --partial $'\n'"  Save what every box may reach?"
  refute_output --partial "Cleat egress"
  # After the no: the line that says so, one blank line, the cursor hidden
  # and the frame again under the declined review.
  run _plain "${review#*Save? \[Y/n\] }"
  assert_output --partial "  ▸ Not saved."$'\n\n\033[?25l'"  Cleat egress (what every box may reach)"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "egress picker: a refused save stays on screen until a key, then the list comes back" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _EGRESS_ENFORCING=1
  _validated
  _daemon_up() { return 0; }
  _egress_label_read() { _EG_LABEL_SET=1; return 0; }
  is_running() { return 1; }
  _set_box main
  _rows_of 30
  # The q after the refusal is the wait's key, not a cancel: the editor
  # goes back to the list and reads once more before the stream runs out.
  _keys RIGHT RIGHT ENTER QUIT
  run _egress_picker_tui main
  run _plain "$output"
  assert_output --partial "is not running"
  assert_output --partial "Press any key to go back."
  run cat "$TEST_TEMP/kp"
  assert_output "5"
}

@test "egress picker: the editor is drawn in place under one blank line and leaves its frame above the closing line" {
  _rows_of 30
  _keys DOWN QUIT
  run _egress_picker_tui ""
  # Never the alternate screen, a cursor address or a whole-screen erase.
  refute_output --partial $'\033[?1049'
  refute_output --partial $'\033[H'
  refute_output --partial $'\033[2J'
  # It opens with one blank line and the cursor hidden, then the title.
  run _plain "${output:0:80}"
  assert_output --partial $'\n\033[?25l'"  Cleat egress (what every box may reach)"
  assert_equal "${output:0:7}" $'\n\033[?25l'
  # It closes under its frame of 29 lines: 28 rows down from the title, a
  # blank line, the cursor shown, then the closing line. The frame is not
  # erased.
  _keys DOWN QUIT
  run _egress_picker_tui ""
  local drawn="$output"
  assert_output --partial $'\033[28B\r\n\n\033[?25h'
  run grep -c $'\r\033\\[1A\033\\[J' <<< "$drawn"
  assert_output "0"
  run _plain "${drawn##*$'\033[?25h'}"
  assert_output "  ▸ Cancelled."
}

@test "egress picker: an interrupt restores the cursor, echo and the screen" {
  _rows_of 30
  _ui_echo_restore() { echo "ECHO RESTORED"; }
  _ui_key() { sh -c 'kill -INT $PPID'; sleep 1; _UI_KEY=QUIT; }
  run _egress_picker_tui ""
  assert_equal "$status" 130
  assert_output --partial "ECHO RESTORED"
  # The frame stays where it is and the cursor is put under it, one blank
  # line between, before it is shown: 28 rows down from the title of a frame
  # of 29 lines. Nothing is drawn after that and no closing line is printed.
  assert_output --partial $'\033[28B\r\n\n\033[?25h'
  run grep -c $'\033\\[?25h' <<< "$output"
  assert_output "1"
  run _plain "${output##*$'\033[?25h'}"
  refute_output --partial "Cleat egress"
  refute_output --partial "Cancelled."
}

@test "egress picker: a terminal the kit cannot draw on gets the typed choices and no frame" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _ui_terminal() { return 1; }
  _keys QUIT
  run _egress_picker_tui "" "" front <<< "q"
  assert_success
  assert_output --partial "Choose 1 to 4, or q to cancel:"
  assert_output --partial "Cancelled."
  refute_output --partial $'\033[?25l'
  refute_output --partial $'\033[J'
  # The same terminal with the kit's yes draws the frame.
  _ui_terminal() { return 0; }
  _keys QUIT
  run _egress_picker_tui "" "" front <<< "q"
  assert_output --partial $'\033[?25l'
  refute_output --partial "Choose 1 to 4"
}

@test "egress picker: what was typed at the frame is dropped right before the review asks while nothing is dropped off a terminal" {
  pin_host_linux
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _ui_drain() { _UI_DRAIN=0; printf 'DRAINED\n'; }
  # Development tools from nothing: the question with the default yes.
  _keys DOWN ENTER QUIT
  run _egress_picker_tui "" "" front <<< "n"
  local drawn="$output"
  run _plain "$drawn"
  assert_output --partial "    No box can read or change this file."$'\n'"DRAINED"$'\n'"    Save? [Y/n] "
  run grep -c DRAINED <<< "$drawn"
  assert_output 1
  # No limits over a policy in force: the question with the default no.
  _dev_file
  _keys UP ENTER QUIT
  run _egress_picker_tui "" "" front <<< "n"
  drawn="$output"
  run _plain "$drawn"
  assert_output --partial "DRAINED"$'\n'"    Turn egress control off for every new box? [y/N] "
  run grep -c DRAINED <<< "$drawn"
  assert_output 1
  # A long review in a short window: once before each pause and once before
  # the question, since a key typed at a pause is no answer either.
  _rows_of 23 80
  _dev_file
  _keys UP ENTER OTHER QUIT
  run _egress_picker_tui "" "" front <<< "n"
  drawn="$output"
  run _plain "$drawn"
  assert_output --partial "DRAINED"$'\n'"  More below: any key goes on, q goes back."
  assert_output --partial "DRAINED"$'\n'"    Turn egress control off for every new box? [y/N] "
  # The typed form asks the same questions with no frame before them: a
  # piped answer must reach them, so nothing is dropped. Every question
  # drains (P3 of round Q) and the drain does nothing off a terminal: the
  # stand-in does the same.
  _ui_drain() { _UI_DRAIN=0; _is_interactive || return 0; printf 'DRAINED\n'; }
  _rows_of 15 80
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run _egress_picker_tui "" "" front <<< $'2\nn\nq'
  assert_output --partial "Save? [Y/n]"
  refute_output --partial "DRAINED"
}

@test "egress picker: the editor key reader decodes every sequence as the pickers' reader did" {
  # The words the older reader of the other screens printed for each of
  # these, written out: that reader left the file when the last screen moved
  # onto the kit. The editor's reader is the kit's and names them the same.
  local s
  for s in $'\e[A:UP' $'\e[B:DOWN' $'\e[C:RIGHT' $'\e[D:LEFT' $'\eOA:UP' $'\eOB:DOWN' $'\eOC:RIGHT' $'\eOD:LEFT' $'\e[5~:OTHER' $'\e[1;5C:OTHER' $'\eb:OTHER' $'\e\e:ESC' $'\e\e[B:OTHER' $'\e:ESC' ' :SPACE' 'q:QUIT' 'Q:QUIT' 'x:OTHER'; do
    _UI_KEY=""
    _ui_key < <(printf '%s' "${s%:*}")
    assert_equal "$_UI_KEY" "${s##*:}"
  done
  _ui_key < <(printf '\n')
  assert_equal "$_UI_KEY" "ENTER"
  # End of input is a cancel here, never enter: enter saves.
  _ui_key < /dev/null
  assert_equal "$_UI_KEY" "QUIT"
}

@test "egress picker: the editor never opens when a save would be refused" {
  # The maintainer's rule: no editor for a save the writer would refuse. One
  # message names the capability, where it is on and the command.
  _EGRESS_ENFORCING=1
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  cd "$PROJECT"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys QUIT
  run _egress_editor ""
  assert_failure
  # No frame was drawn: a region hides the cursor as it opens, every frame it
  # paints ends in ESC[J and its first line is the title.
  refute_output --partial $'\033[?25l'
  refute_output --partial $'\033[J'
  run _plain "$output"
  refute_output --partial "Cleat egress ("
  assert_output --partial "Egress control cannot be saved while the docker capability is on."
  assert_output --partial "hands the box your Docker daemon"
  assert_output --partial "It is on in your global config. Turn it off:  cleat config --disable docker"
  # A trusted project's own caps, and a box's own section.
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\nssh\n[box.api.caps]\nhooks\n' > "$PROJECT/.cleat"
  _CLI_TRUST_PROJECT=1
  run _egress_editor ""
  assert_failure
  run _plain "$output"
  assert_output --partial "It is on in this project's .cleat. Turn it off:  cleat config --project --disable ssh"
  _set_box api
  run _egress_editor api
  assert_failure
  run _plain "$output"
  assert_output --partial "It is on for box api in this project's .cleat. Turn it off:  cleat config api --disable hooks"
  # main's own section replaces [caps] for main, so it is the one named.
  printf '[caps]\ngit\n[box.main.caps]\ndocker\n' > "$PROJECT/.cleat"
  _set_box main
  run _egress_editor ""
  assert_failure
  run _plain "$output"
  assert_output --partial "It is on for box main in this project's .cleat. Turn it off:  cleat config main --disable docker"
  # With no such capability it opens.
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  _set_box main
  run _egress_editor ""
  assert_success
  assert_output --partial $'\033[?25l'
  assert_output --partial $'\033[J'
  run _plain "$output"
  assert_output --partial "  Cleat egress (what every box may reach)"
}

@test "egress picker: the config row's off opens the editor even under a refused capability" {
  # Off is never refused, and the row that turns egress off must not be the
  # one door a capability closes.
  _EGRESS_ENFORCING=1
  _validated
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  cd "$PROJECT"
  printf '[caps]\ndocker\n[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_caged_boxes() { :; }
  _rows_of 30
  _keys ENTER
  run _egress_picker_tui "" off <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = npm"
}

# ── What a box shows and gets (M20) ──────────────────────────────────────────

@test "egress box: the box editor shows the global packs ticked for every box" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30
  _egress_editor_load main
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --regexp "\[✔\] github +git, gh and tarballs +every box"
  assert_output --regexp "\[✔\] npm +npm, pnpm and yarn +every box"
  assert_output --partial "[✔] docs.rs"
  assert_output --partial "(same as every box: strict)"
  assert_output --partial "On save: 11 hosts allowed"
}

@test "egress box: the save count equals the resolved count, box and global" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  _counted() {
    _egress_resolve "$1"
    printf '%s\n' "$_EG_HOSTS" | grep -c .
  }
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  assert_equal "$_EGE_COUNT" 11
  assert_equal "$_EGE_COUNT" "$(_counted "$cn")"
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  assert_equal "$_EGE_COUNT" 10
  # Unticking npm in the box: 9, and the resolver agrees after the save.
  _egress_toggle pack:npm
  assert_equal "$_EGE_COUNT" 9
  _egress_save_screen 1 >/dev/null
  assert_equal "$(_counted "$cn")" 9
  # A global pack that shares a host with the box's own: the shared host
  # stays, the other goes.
  rm -f "${_EGRESS_BOXES_DIR:?}/${cn:?}"
  printf '[egress]\nmode = strict\npack = dotnet\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = azure-cli\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  assert_equal "$_EGE_COUNT" 7
  _egress_toggle pack:dotnet
  assert_equal "$_EGE_COUNT" 6
  _egress_save_screen 1 >/dev/null
  assert_equal "$(_counted "$cn")" 6
  # The global editor counts its own blocks.
  printf '[egress]\nmode = strict\npack = github\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  assert_equal "$_EGE_COUNT" 8
  assert_equal "$_EGE_COUNT" "$(_counted "")"
}

@test "egress box: unticking an inherited pack denies only hosts no other tick provides" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = dotnet\npack = azure-cli\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _sorted() { printf '%s\n' "$1" | LC_ALL=C sort; }
  _egress_toggle pack:dotnet
  run _sorted "$_EGE_DENIES"
  assert_output "dot.net"
  run _egress_is_ticked azure-cli
  assert_success
  # Then azure-cli: now nothing else brings packages.microsoft.com.
  _egress_toggle pack:azure-cli
  run _sorted "$_EGE_DENIES"
  assert_output "dot.net
packages.microsoft.com"
  # dotnet back on brings packages.microsoft.com with it. No block stands
  # for azure-cli any more, so it is on again, as the saved file would show
  # it when read again.
  _egress_toggle pack:dotnet
  run printf '%s' "$_EGE_DENIES"
  assert_output ""
  run _egress_is_ticked azure-cli
  assert_success
  assert_equal "$_EGE_OFFBOX" ""
  assert_equal "$_EGE_COUNT" 7
  # A box whose file already blocks a pack's own hosts shows it off, and a
  # save it did not touch writes the blocks back as they were.
  printf '[egress]\ndeny = dot.net\ndeny = packages.microsoft.com\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  run _egress_is_ticked dotnet
  assert_failure
  run _egress_is_ticked azure-cli
  assert_failure
  _egress_host_add extra.example.com
  _egress_save_screen 1 >/dev/null
  run _egress_section_canon "$_EGRESS_BOXES_DIR/$cn"
  assert_output "deny = dot.net
deny = packages.microsoft.com
allow = extra.example.com"
  # Unticking the host an off pack was relying on blocks it again (the
  # review said the pack was off, so the file says so too).
  rm -f "${_EGRESS_BOXES_DIR:?}/${cn:?}"
  printf '[egress]\nmode = strict\npack = homebrew\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nallow = ghcr.io\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  _egress_toggle pack:homebrew
  _egress_toggle host:ghcr.io
  _egress_save_screen 1 >/dev/null
  _egress_resolve "$cn"
  run _egress_in_list ghcr.io "$_EG_HOSTS"
  assert_failure
}

@test "egress box: no row or key changes the core" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\ndeny = claude.ai\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  assert_equal "$_EGE_COUNT" 5
  run _egress_editor_rows
  refute_output --partial "pack:claude"
  refute_output --partial "host:api.anthropic.com"
  _egress_toggle pack:claude
  assert_equal "$_EGE_COUNT" 5
  assert_equal "$_EGE_PACKS" ""
  _egress_resolve ""
  run printf '%s\n' "$_EG_HOSTS"
  assert_output --partial "claude.ai"
}

@test "egress box: a block of the user's own on a ticked pack's host shows as its own row" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = dotnet\npack = azure-cli\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = azure-cli\ndeny = dot.net\ndeny = packages.microsoft.com\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  # dotnet reads as off for this box through dot.net. packages.microsoft.com
  # is azure-cli's only host: that block is the user's, and it shows.
  run _egress_is_ticked dotnet
  assert_failure
  run _egress_editor_rows
  assert_output --partial "host:packages.microsoft.com"
  run _egress_pack_note azure-cli
  assert_output "One of its hosts is blocked, in the hosts below."
  _egress_resolve "$cn"
  run bash -c 'printf "%s\n" "$1" | grep -c .' _ "$_EG_HOSTS"
  assert_output "$_EGE_COUNT"
}

@test "egress box: a host every box blocks that the box's own pack brings back is no blocked row" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\ndeny = registry.npmjs.org\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = npm\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  run _egress_editor_rows
  refute_output --partial "host:registry.npmjs.org"
  assert_equal "$_EGE_COUNT" 6
  # Without the box's own npm, every box's block shows, and holds.
  rm -f "${_EGRESS_BOXES_DIR:?}/${cn:?}"
  _egress_editor_load main
  run _egress_editor_rows
  assert_output --partial "host:registry.npmjs.org"
}

@test "egress box: a pack with no default host already in the file shows ticked and can be unticked" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = github-objects\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 40
  _egress_editor_load ""
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --regexp "\[✔\] github-objects"
  _egress_toggle pack:github-objects
  run printf '%s' "$_EGE_PACKS"
  assert_output ""
  # And, off again, it never ticks back.
  _egress_toggle pack:github-objects
  run printf '%s' "$_EGE_PACKS"
  assert_output ""
}

@test "egress box: host values count as the resolver reads them, and one that is no host goes back as it was" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\ndeny = Registry.npmjs.org\nallow = Docs.RS.\nallow = not_a_host\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  _egress_resolve "$cn" >/dev/null 2>&1
  run bash -c 'printf "%s\n" "$1" | grep -c .' _ "$_EG_HOSTS"
  assert_output "$_EGE_COUNT"
  # The block, read as the resolver reads it, turns npm off for this box.
  run _egress_is_ticked npm
  assert_failure
  run _egress_editor_rows
  assert_output --partial "host:docs.rs"
  refute_output --partial "not_a_host"
  _egress_host_add extra.example.com
  _egress_save_screen 1 >/dev/null
  run _read_section_all_from_file "$_EGRESS_BOXES_DIR/$cn" egress allow
  assert_output --partial "not_a_host"
  assert_output --partial "docs.rs"
  # A value carrying a control sequence is no host: it is never drawn.
  printf '[egress]\nmode = strict\nallow = a\033[2Jb.example.com\nallow = ok.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_frame_build 0
  run printf '%s' "$_UI_F"
  refute_output --partial $'\033[2J'
  assert_equal "$_EGE_COUNT" 6
}

@test "egress save: a pack unticked for a box is named once" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = npm\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  _egress_toggle pack:npm
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "Removed   npm, off for this box only"
  refute_output --partial "npm and npm"
}

@test "egress save: a box that follows every box into off asks, default no" {
  # Stepping a box with a mode of its own back to inherit, while every box
  # is off, turns it off: the off confirmation asks, never Save? [Y/n].
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = off\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nmode = strict\n' > "$_EGRESS_BOXES_DIR/$cn"
  cp "$_EGRESS_BOXES_DIR/$cn" "$TEST_TEMP/before"
  # A box that exists and was made with no cage: off needs no recreate, and
  # the line after the save must not say it refuses to start.
  container_exists() { return 0; }
  _egress_label_read() { _EG_LABEL_SET=0; return 0; }
  _egress_editor_load main
  _egress_mode_step -1
  run echo "$_EGE_MODE"
  assert_output "inherit"
  run _egress_save_screen 0 <<< ""
  assert_failure
  assert_output --partial "Turn it off? [y/N]"
  refute_output --partial "Save? [Y/n]"
  run cmp "$_EGRESS_BOXES_DIR/$cn" "$TEST_TEMP/before"
  assert_success
  run _egress_save_screen 0 <<< "y"
  assert_success
  refute_output --partial "refuses to start"
  run cat "$_EGRESS_BOXES_DIR/$cn"
  assert_output "[egress]"
}

@test "egress save: a box that follows every box into open asks, default no" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  local cn
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nmode = strict\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  _egress_mode_step -1
  run _egress_save_screen 0 <<< ""
  assert_failure
  assert_output --partial "will reach any host, as every box does"
  assert_output --partial "Save? [y/N]"
  run cat "$_EGRESS_BOXES_DIR/$cn"
  assert_output --partial "mode = strict"
}

@test "egress review: a review longer than the window is shown a page at a time" {
  _rows_of 12
  _egress_editor_load ""
  _UI_ON=1
  _UI_ROWS=12
  local text i
  text=""
  for i in $(seq 1 20); do text+="line $i"$'\n'; done
  _keys OTHER OTHER
  run _egress_review_show "$text"
  assert_success
  assert_output --partial "More below: any key goes on, q goes back."
  assert_output --partial "line 1"
  assert_output --partial "line 20"
  # Nothing is wiped between pages: the pause line alone is erased, twice,
  # and the next page goes on under what is already there.
  refute_output --partial $'\033[2J'
  refute_output --partial $'\033[H'
  run grep -c $'More below: any key goes on, q goes back\\..*\r\033\\[K' <<< "$output"
  assert_output "2"
  # No page is taller than the window less the question's rows: nine lines
  # and the pause line.
  run _egress_review_show "$text"
  run _review_page_max "$output"
  assert_output "10"
  # q on a page is a no.
  _keys QUIT
  run _egress_review_show "$text"
  assert_failure
  refute_output --partial "line 20"
  _UI_ON=0
}

@test "egress draw: the global editor on a policy saved as open says every box is open" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = open\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --partial "(any host for every box, logged)"
  assert_output --partial "On save: keeps open, any host for every box"
  assert_output --partial "cleat egress open --always set this."
  refute_output --partial "per box only"
}

@test "egress draw: a box's open session, a caged box under off and a box that cannot open say so" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  _EGRESS_ENFORCING=1
  _validated
  _daemon_up() { return 0; }
  _egress_label_read() { _EG_LABEL_SET=1; return 0; }
  is_running() { return 1; }
  _egress_session_marker_valid() { return 0; }
  _rows_of 30
  _egress_editor_load main
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --partial "(open until it stops, then same as every box: strict)"
  assert_output --partial "This box is open for this session: cleat egress open."
  _EGE_MODE=open
  run _plain "$(_egress_draw 3)"
  assert_output --partial "On save: already open until it stops"
  _egress_save_plan
  run echo "$_EGS_PLAN"
  assert_output "write"
  # No session, and the box stopped: the reason is on the status line.
  _egress_session_marker_valid() { return 1; }
  _egress_editor_load main
  _egress_measure
  _EGE_MODE=open
  run _plain "$(_egress_draw 3)"
  assert_output --partial "On save: cannot open: box main is not running"
  # Every box off, and this box made with a cage.
  printf '[egress]\nmode = off\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_measure
  run _plain "$(_egress_draw 0)"
  assert_output --partial "It was made with a cage, so it refuses to start"
}

@test "egress draw: at 60 columns no pane line of a pack, a mode or a tool row is cut" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _trusted_setup_project
  cd "$PROJECT"
  _rows_of 60 60
  local box r i
  for box in "" main; do
    _egress_editor_load "$box"
    _egress_measure
    i=0
    while [ "$i" -lt "${#_EGR[@]}" ]; do
      r="${_EGR[i]}"
      case "$r" in host:*) i=$((i + 1)); continue ;; esac
      _egress_pane_set "$r" "${_EGRI[i]}"
      _UI_F=""
      _egress_pane_lines
      run _plain "$_UI_F"
      refute_output --partial "…"
      i=$((i + 1))
    done
    for r in inherit strict open off; do
      if [ -z "$box" ] && [ "$r" = inherit ]; then continue; fi
      _EGE_MODE="$r"
      _egress_pane_set mode
      _UI_F=""
      _egress_pane_lines
      run _plain "$_UI_F"
      refute_output --partial "…"
    done
  done
}

@test "egress picker: a refused host names the rule in words, never a reason code" {
  local h
  for h in foo_bar.com a..b.com "exa mple.com" "$(printf 'x%.0s' $(seq 1 260)).com"; do
    run _egress_add_refusal "$h"
    refute_output --regexp "[A-Z_]{6,}"
  done
  run _egress_add_refusal "exa mple.com"
  assert_output --partial "No spaces"
  run _egress_add_refusal foo_bar.com
  assert_output --partial "Each part between dots is letters, digits and dashes."
}

@test "egress picker: a resize during a prompt ends it when the window no longer holds the editor" {
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _rows_of 15 80
  run _egress_add_prompt <<< "docs.rs"
  assert_failure
  refute_output --partial "Add a host >"
}

@test "egress picker: at the top level Ctrl-C only exits and the exit gives the terminal back" {
  # On bash 4 and later an INT trap runs inside the key reader, which puts
  # back its echo-off state after the trap: a restore in the trap was undone.
  # So the interrupt only exits and the EXIT trap restores, after the reader.
  run bash -c 'source "$1"; _ui_open egress >/dev/null; trap -p INT; trap -p EXIT' _ "$CLI"
  assert_output --partial "trap -- 'exit 130' SIGINT"
  assert_output --partial "_ui_exit"
}

@test "egress picker: the key reader itself runs no subprocess" {
  local words log="$TEST_TEMP/forks" s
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
  for s in x q $'\e[B' $'\eOA' $'\eb' $'\e\e[B' $'\e[1;5C'; do
    set -T
    trap '_fd_trap' DEBUG
    _ui_key <<< "$s"
    trap - DEBUG
    set +T
  done
  run cat "$log"
  assert_output ""
}

@test "egress picker: a save closes the region first, so what it did is printed under the answer and stays on the screen" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _egress_editor_load ""
  local gh
  gh="$(_row_index pack:github)"
  _keys $(_downs "$gh") SPACE ENTER
  run _egress_picker_tui "" <<< "y"
  assert_success
  # The saved lines are printed straight after the question: the region
  # closes under printed lines with no move and no erase. The cursor was
  # shown when the review took the frame's place.
  run _plain "${output##*Save? \[Y/n\] }"
  assert_output --regexp $'^\033\\[\\?25h  ✔ Saved to '
  refute_output --partial $'\033[J'
  refute_output --partial "Cleat egress"
  # Nothing changed: that is known while the frame still stands, so the
  # frame stays and the note is printed under it. No review, no erase.
  _keys ENTER
  run _egress_picker_tui ""
  local drawn="$output"
  assert_output --partial $'\033[28B\r\n\n\033[?25h'
  run grep -c $'\r\033\\[1A\033\\[J' <<< "$drawn"
  assert_output "0"
  run _plain "${drawn##*$'\033[?25h'}"
  assert_output "  ▸ Nothing to save."
}

@test "egress picker: a resize to a window too small erases the frame and runs the typed picker under the blank line" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _keys DOWN DOWN SPACE OTHER DOWN
  _ui_key() {
    _UI_KEY="$(ui_keys_next)"
    if [ "$_UI_KEY" = OTHER ]; then _rows_of 15; fi
  }
  run _egress_picker_tui "" <<< "q"
  local drawn="$output"
  # The frame is erased from the blank line it opened under and the cursor
  # is shown, once. The typed picker is all that is printed after it.
  run grep -c $'\r\033\\[1A\033\\[J\033\\[?25h' <<< "$drawn"
  assert_output "1"
  run grep -c $'\033\\[?25h' <<< "$drawn"
  assert_output "1"
  run _plain "${drawn##*$'\033[?25h'}"
  assert_output --partial "  Cleat egress (what every box may reach)"
  refute_output --partial $'\033[J'
  # The tick made in the drawn editor carried over.
  assert_output --regexp "\[✔\] github"
}

@test "egress picker: a window too small says so once before the typed picker, at open and when it becomes too small while the editor stands" {
  # Until 2026-12 the typed picker came with no word and read as a crash.
  mkdir -p "$CLEAT_CONFIG_DIR"
  local size
  # At open: rows too few, then columns too few.
  for size in "10 110" "40 59"; do
    _rows_of $size
    _keys QUIT
    _egress_picker_tui "" > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 1
    # Under one blank line, with the mark of a note, then the typed
    # picker's own blank line and its title.
    run sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' "$TEST_TEMP/out"
    assert_line --index 0 "  ▸ $UI_SMALL_LINE"
    assert_line --index 1 "  Cleat egress (what every box may reach)"
  done
  # While the list stands: once, after the frame was erased.
  _rows_of 30
  _keys DOWN OTHER DOWN
  _ui_key() {
    _UI_KEY="$(ui_keys_next)"
    if [ "$_UI_KEY" = OTHER ]; then _rows_of 15; fi
  }
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< "q"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 1
  run grep -c $'\r\033\[1A\033\[J\033\[?25h$' "$TEST_TEMP/out"
  assert_output 1
  run awk '/\033\[1A\033\[J/ { e = NR } /The window is too small/ { s = NR } /Cleat egress/ { h = NR } END { print (e < s && s < h) }' "$TEST_TEMP/out"
  assert_output 1
  # While a typed field stands: the field ends, then the editor finds no
  # room, erases its frame and says so once.
  _rows_of 30
  _keys DOWN SPACE
  eval "$(declare -f _ui_field_echo | sed '1s/_ui_field_echo/_eg_echo_real/')"
  _ui_field_echo() { _rows_of 15; _eg_echo_real; }
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< $'g\nq'
  run ui_small_count "$TEST_TEMP/out"
  assert_output 1
  run grep -c 'Find a pack >' "$TEST_TEMP/out"
  assert_output 1
  # A screen that closes for another reason says nothing.
  _rows_of 30
  _keys QUIT
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< "q"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 0
}

@test "egress picker: where the terminal is why no editor is drawn nothing is said and the typed picker is the same bytes" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 10 59
  _egress_picker_text "" > "$TEST_TEMP/plain.out" <<< "q"
  local why
  for why in pipe dumb unsized; do
    ui_not_drawn_for "$why"
    _keys QUIT
    _egress_picker_tui "" > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 0
    run cmp "$TEST_TEMP/plain.out" "$TEST_TEMP/out"
    assert_success
  done
}

@test "egress picker: enter after a search with nothing to save keeps the editor and says how a row is ticked, in the flat list and the grouped one" {
  # Enter in the field shows the matches. A second Enter, meant to pick
  # one, is the save key of the list: with nothing to save it closed the
  # editor (the Mac sitting of 2026-12-08). With a search standing it now
  # keeps the frame and says so on the status line for one frame.
  mkdir -p "$CLEAT_CONFIG_DIR"
  # A policy on disk that the editor loads as it is: nothing to save.
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/policy.before"
  local how
  for how in flat grouped; do
    _rows_of 40
    if [ "$how" = flat ]; then
      _keys DOWN SPACE ENTER OTHER QUIT
      _egress_picker_tui "" > "$TEST_TEMP/out" <<< "git"
    else
      _keys DOWN DOWN DOWN ENTER UP SPACE ENTER OTHER QUIT
      _egress_picker_tui "" "" front > "$TEST_TEMP/out" <<< "git"
    fi
    # The frame stood: every key was read and q closed the editor.
    run cat "$TEST_TEMP/kp"
    assert_output "$(( $(wc -l < "$TEST_TEMP/keys") ))"
    run grep -c "Nothing to save yet. Space ticks a row." "$TEST_TEMP/out"
    assert_output 1
    run _plain "$(cat "$TEST_TEMP/out")"
    refute_output --partial "  ▸ Nothing to save."
    assert_output --partial "  ▸ Cancelled."
    # The line stood for the frame after the Enter alone: the next frame
    # carries the On save line again.
    run awk '/Nothing to save yet/ { s = NR } /On save:/ { o = NR } END { print (o > s) }' "$TEST_TEMP/out"
    assert_output 1
    # Nothing was written.
    run cmp "$TEST_TEMP/policy.before" "$CLEAT_GLOBAL_CONFIG"
    assert_success
  done
}

@test "egress picker: enter after a search that matches no row says only that nothing is to save, in the flat list and the grouped one" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/policy.before"
  local how
  for how in flat grouped; do
    _rows_of 40
    if [ "$how" = flat ]; then
      _keys DOWN SPACE ENTER OTHER QUIT
      _egress_picker_tui "" > "$TEST_TEMP/out" <<< "zzzz"
    else
      _keys DOWN DOWN DOWN ENTER UP SPACE ENTER OTHER QUIT
      _egress_picker_tui "" "" front > "$TEST_TEMP/out" <<< "zzzz"
    fi
    # The frame stood and q closed the editor.
    run cat "$TEST_TEMP/kp"
    assert_output "$(( $(wc -l < "$TEST_TEMP/keys") ))"
    run grep -c "Nothing to save yet\." "$TEST_TEMP/out"
    assert_output 1
    run grep -c "Space ticks a row" "$TEST_TEMP/out"
    assert_output 0
    run cmp "$TEST_TEMP/policy.before" "$CLEAT_GLOBAL_CONFIG"
    assert_success
  done
}

@test "egress picker: enter after a search that matches no pack says Space ticks a row where a host row of the file stands" {
  # A host of the file is a row under any search and Space ticks or unticks
  # it. The line named Space only where a pack row was shown.
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\nallow = a.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/policy.before"
  _rows_of 40
  _keys DOWN SPACE ENTER OTHER QUIT
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< "zzzz"
  run cat "$TEST_TEMP/kp"
  assert_output "$(( $(wc -l < "$TEST_TEMP/keys") ))"
  run grep -c "a.example.com" "$TEST_TEMP/out"
  refute_output "0"
  run grep -c "Nothing to save yet. Space ticks a row." "$TEST_TEMP/out"
  assert_output 1
  run cmp "$TEST_TEMP/policy.before" "$CLEAT_GLOBAL_CONFIG"
  assert_success
}

@test "egress picker: enter after a search with something to save brings the review, with no search the screen closes as before" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/policy.before"
  _rows_of 40
  # A match ticked: Enter brings the review as it always did. A no keeps it.
  _keys DOWN SPACE SPACE ENTER QUIT
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< $'git\nn'
  run grep -c "Nothing to save yet" "$TEST_TEMP/out"
  assert_output 0
  run grep -c "Save? \[Y/n\]" "$TEST_TEMP/out"
  assert_output 1
  run cmp "$TEST_TEMP/policy.before" "$CLEAT_GLOBAL_CONFIG"
  assert_success
  # In the grouped list Esc clears the search, then Enter with nothing to
  # save closes the editor with the line it always printed.
  _keys DOWN DOWN DOWN ENTER UP SPACE ESC ENTER
  _egress_picker_tui "" "" front > "$TEST_TEMP/out" <<< "git"
  run grep -c "Nothing to save yet" "$TEST_TEMP/out"
  assert_output 0
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "  ▸ Nothing to save."
  run cat "$TEST_TEMP/kp"
  assert_output 8
  # The hosts of a pack opened from the matches are not the list: Enter
  # there with nothing to save closes the editor as before.
  _keys DOWN SPACE RIGHT ENTER
  _egress_picker_tui "" > "$TEST_TEMP/out" <<< "git"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "  ▸ Nothing to save."
  refute_output --partial "Nothing to save yet"
  assert_output --partial "Hosts (space toggles)"
  # No search at all: the same.
  _keys ENTER
  _egress_picker_tui "" > "$TEST_TEMP/out"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "  ▸ Nothing to save."
  refute_output --partial "Nothing to save yet"
}

@test "egress picker: a resize is measured at the next key, with no signal to say so" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 30
  _keys DOWN RESIZE DOWN QUIT
  _ui_key() {
    _UI_KEY="$(ui_keys_next)"
    if [ "$_UI_KEY" = RESIZE ]; then _rows_of 40; _UI_KEY=OTHER; fi
  }
  _egress_picker_tui "" > "$TEST_TEMP/frames"
  assert_equal "$_UI_ROWS" 40
}

@test "egress picker: an exit from inside the editor gives the terminal back, and the caller's exit trap" {
  # Strict mode can end the editor anywhere. The EXIT trap it sets restores
  # the cursor and echo, then runs the trap the caller had. With a frame
  # standing the cursor is first put under it, one blank line between: here
  # a frame of three lines, so two rows down.
  run bash -c 'source "$1"; trap "echo CALLER-EXIT" EXIT; _ui_open egress >/dev/null; false' _ "$CLI"
  assert_failure
  assert_output $'\033[?25h'"CALLER-EXIT"
  run bash -c 'source "$1"; trap "echo CALLER-EXIT" EXIT; _ui_open egress >/dev/null; _ui_begin; _ui_line a; _ui_line b; _ui_line c; _ui_paint >/dev/null; false' _ "$CLI"
  assert_failure
  assert_output $'\033[2B\r\n\n\033[?25h'"CALLER-EXIT"
  # A clean leave puts the caller's trap back as it was.
  run bash -c 'source "$1"; trap "echo CALLER-EXIT" EXIT; _ui_open egress >/dev/null; _ui_close >/dev/null; trap -p EXIT; trap - EXIT' _ "$CLI"
  assert_output --partial "echo CALLER-EXIT"
  refute_output --partial "_ui_exit"
}

@test "egress picker: the config row's off door opens the editor under a refused capability, and a strict save from it is refused" {
  _EGRESS_ENFORCING=1
  _validated
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  cd "$PROJECT"
  printf '[caps]\ndocker\n[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  _egress_caged_boxes() { :; }
  _egress_have_tty() { return 0; }
  _rows_of 30
  # The ring back to strict and a pack ticked: the save is the writer's to
  # refuse, and nothing is written.
  _keys RIGHT DOWN DOWN SPACE ENTER OTHER QUIT
  run _egress_config_handoff off
  run _plain "$output"
  assert_output --partial "Egress control cannot be saved while the docker capability is on."
  assert_output --partial "Press any key to go back."
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
  # Off itself goes through.
  _keys ENTER
  run _egress_config_handoff off <<< "y"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = npm"
}

@test "egress ring: a caged box's off save keeps the ticks the review showed" {
  status_caged
  _egress_on_terminal() { return 0; }
  cmd_run() { echo "cmd_run" >> "$DOCKER_CALLS"; }
  _egress_teardown() { return 0; }
  _account_wipe_run_dir() { :; }
  _egress_editor_load main
  _egress_toggle pack:npm
  _EGE_MODE=off
  run _egress_save_screen 1 <<< "y"
  assert_success
  run _egress_section_canon "$_EGRESS_BOXES_DIR/$CN"
  assert_output "mode = off
pack = npm"
}

@test "egress ring: done in the typed editor never answers the open for you" {
  status_caged
  _egress_on_terminal() { return 0; }
  mock_docker_inspect_field "$CN" '{{if .State.Running}}{{.State.StartedAt}}{{end}}' "2026-09-28T09:00:00Z"
  _egress_apply_mode() { return 0; }
  _egress_editor_load main
  _EGE_MODE=open
  run _egress_save_screen 1 <<< ""
  assert_failure
  assert_output --partial "Open egress for this box until it stops? [y/N]"
  run test -e "$_EGRESS_BOXES_DIR/$CN.session"
  assert_failure
}

@test "egress draw: no catalogue class word is drawn anywhere in the editor" {
  # The class words stay in cleat egress packs and --list. The editor says
  # the same in plain words (the maintainer's rule 5). Hundreds of frames, so
  # bats' own DEBUG trap is off, as in the cache test.
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\nallow = x.example.com\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 60
  local box i out="" ix
  for box in "" main; do
    _egress_editor_load "$box"
    _egress_measure
    i=0
    while [ "$i" -lt "${#_EGR[@]}" ]; do
      out+="$(_egress_draw "$i")"
      i=$((i + 1))
    done
    for ix in "${_EGO[@]}"; do
      _egress_hosts_open "$ix"
      _EG_HCUR=0
      while [ "$_EG_HCUR" -lt "${#_EGH[@]}" ]; do
        out+="$(_egress_draw)"
        _EG_HCUR=$((_EG_HCUR + 1))
      done
      _EG_SCREEN=list
    done
  done
  # A review that adds one pack of every risk.
  _egress_editor_load ""
  _egress_toggle pack:pypi
  _egress_toggle pack:github-raw
  _egress_host_add unchecked.example.com
  out+="$(_egress_save_review 0 <<< "n" 2>&1 || true)"
  run _plain "$out"
  refute_output --regexp "contained|open tenancy|single origin|unaudited|[^a-z]shared"
}

@test "egress picker: the editor opens under a refused capability when what it loads is off" {
  # The refusal before the editor opens is for a save that would be refused.
  # A box whose own mode is off, or every box off, saves its lists freely:
  # only turning it on is refused, at the review.
  _EGRESS_ENFORCING=1
  _validated
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT" "$_EGRESS_BOXES_DIR"
  cd "$PROJECT"
  printf '[caps]\ndocker\n[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  _set_box main
  _rows_of 30
  _keys QUIT
  run _egress_editor main
  assert_success
  # It drew: the cursor hidden as the region opens, a frame painted, its
  # first line the title.
  assert_output --partial $'\033[?25l'
  assert_output --partial $'\033[J'
  run _plain "$output"
  assert_output --partial "  Cleat egress (what box main may reach)"
  printf '[caps]\ndocker\n[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys QUIT
  run _egress_editor ""
  assert_success
  assert_output --partial $'\033[?25l'
  assert_output --partial $'\033[J'
  run _plain "$output"
  assert_output --partial "  Cleat egress (what every box may reach)"
  # With no policy anywhere the editor is for turning it on: refused.
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_editor ""
  assert_failure
}

@test "egress save: leaving open for strict says what the box had" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = open\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_mode_step -1
  run _egress_save_screen 0 <<< "n"
  run _plain "$output"
  assert_output --partial "Was any host, each one logged."
  refute_output --partial "Was no control"
}

@test "egress ui: a save with nothing to change after the config row turned egress on is no cancel" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _egress_have_tty() { return 0; }
  _rows_of 30
  _keys ENTER
  run _egress_config_handoff on
  run _plain "$output"
  assert_output --partial "Nothing to save."
  assert_output --partial "Egress control is on with the Claude Code hosts only."
  refute_output --partial "Cancelled."
}

# ── The front screen and the tables behind it ────────────────────────────────
# cleat egress opens on a few plain choices. A choice only fills the mode and
# the two lists a save writes, so every test here ends at the file, the
# resolver or the frame, never at a variable alone.

# The file the Development tools choice amounts to, from the two constants.
_dev_file() {
  {
    printf '[egress]\nmode = strict\n'
    printf 'pack = %s\n' $_EGRESS_PRESET_DEV_PACKS
    printf 'allow = %s\n' $_EGRESS_PRESET_DEV_HOSTS
    [ -z "${1:-}" ] || printf '%s\n' "$@"
  } > "$CLEAT_GLOBAL_CONFIG"
}
# The front screen's row under the cursor. Then one key on it.
_front_row() { printf '%s' "${_EGFR[$_EG_FCUR]}"; }
_front_key() { _UI_KEY="$1"; _egress_tui_key; }

@test "egress front: every pack and host of the Development tools set is one the catalogue offers" {
  _egress_editor_load ""
  local p h i found n=0
  for p in $_EGRESS_PRESET_DEV_PACKS; do
    run _egress_ix_of "$p"
    assert_success
    _egress_ix_of "$p"
    # A pack with no default host would be a line that allows nothing.
    assert [ "${_EGC_CNT[_EGX]}" -gt 0 ]
    n=$((n + 1))
  done
  assert_equal "$n" 17
  run bash -c 'printf "%s\n" $1 | sort | uniq -d' _ "$_EGRESS_PRESET_DEV_PACKS $_EGRESS_PRESET_DEV_HOSTS"
  assert_output ""
  # Each host is one a pack offers on its own: never a default host, which a
  # pack line brings. Never one with a part to type.
  n=0
  for h in $_EGRESS_PRESET_DEV_HOSTS; do
    found=0
    i=0
    while [ "$i" -lt "${#_EGC_P[@]}" ]; do
      if _egress_nl_has "$h" "${_EGC_OPT[i]}"; then found=1; fi
      i=$((i + 1))
    done
    assert_equal "$h $found" "$h 1"
    n=$((n + 1))
  done
  assert_equal "$n" 6
  # Left out on purpose: S3 takes an upload from anyone with a link.
  run _egress_nl_has aws "$_EGE_PRE_PACKS"
  assert_failure
  run _egress_nl_has gcp "$_EGE_PRE_PACKS"
  assert_failure
}

@test "egress front: the Development tools count on the status line is what the resolver allows" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key DOWN
  run _front_row
  assert_output "dev"
  run _plain "$(_egress_draw)"
  assert_output --partial "On save: 49 hosts allowed, was no control"
  _dev_file
  _egress_resolve ""
  run bash -c 'printf "%s\n" "$1" | grep -c .' _ "$_EG_HOSTS"
  assert_output "49"
}

@test "egress front: every pack is in exactly one group and every group member is a pack" {
  _egress_editor_load ""
  local i g p n members=0
  run printf '%s\n' "${_EGG_ID[@]}"
  assert_output "code
packages
system
cloud
more"
  run printf '%s\n' "${_EGG_LABEL[@]}"
  assert_output "Code hosting
Package registries
System packages
Cloud
More tools"
  i=0
  while [ "$i" -lt "${#_EGC_P[@]}" ]; do
    p="${_EGC_P[i]}"
    n=0
    g=0
    while [ "$g" -lt "${#_EGG_ID[@]}" ]; do
      if _egress_nl_has "$p" "${_EGG_PACKS[g]}"; then n=$((n + 1)); fi
      g=$((g + 1))
    done
    # The core is always on and never a row, so no group lists it.
    if [ "$p" = claude ]; then assert_equal "$p $n" "$p 0"; else assert_equal "$p $n" "$p 1"; fi
    if [ "$p" != claude ]; then
      run _egress_nl_has "$p" "${_EGG_PACKS[${_EGC_GRP[i]}]}"
      assert_success
    fi
    i=$((i + 1))
  done
  assert_equal "${_EGC_GRP[0]}" ""
  # No group names a pack the catalogue lacks. None names one twice.
  g=0
  while [ "$g" -lt "${#_EGG_ID[@]}" ]; do
    while IFS= read -r p; do
      run _egress_ix_of "$p"
      assert_success
      members=$((members + 1))
    done <<< "${_EGG_PACKS[g]}"
    assert [ -n "${_EGG_ABOUT[g]}" ]
    g=$((g + 1))
  done
  assert_equal "$members" "$(( ${#_EGC_P[@]} - 1 ))"
}

@test "egress front: the editor opens on the row the saved file amounts to" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  local kind want
  for kind in none off claude dev devblocked custom open; do
    rm -f "$CLEAT_GLOBAL_CONFIG"
    want="$kind"
    case "$kind" in
      none) want=nolimits ;;
      off) want=nolimits; printf '[egress]\nmode = off\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG" ;;
      claude) printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG" ;;
      dev) _dev_file ;;
      # A block only narrows, so the row still reads Development tools.
      devblocked) want=dev; _dev_file "deny = api.github.com" ;;
      custom) printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG" ;;
      open) printf '[egress]\nmode = open\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG" ;;
    esac
    _egress_editor_load ""
    assert_equal "$kind $_EGE_NOW" "$kind $want"
    run _front_row
    assert_output "$want"
  done
  # Any site, logged is a row only while the file says so, under No limits.
  run printf '%s ' "${_EGFR[@]}"
  assert_output "nolimits open dev claude custom "
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  run printf '%s ' "${_EGFR[@]}"
  assert_output "nolimits dev claude custom "
  # The real loop draws it: the dot on the saved row with "now" beside it.
  _keys QUIT
  run _egress_picker_tui "" "" front
  assert_success
  run _plain "$output"
  assert_output --partial "  ▸ ● Custom              pick services and sites yourself                now"
  assert_output --partial "    ○ No limits           any site, nothing blocked"
  assert_output --partial "↑/↓ move  ⏎ open  q cancel"
  assert_output --partial "Cancelled."
}

@test "egress front: the global editor and a box's editor both open on the choices" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _keys QUIT
  run _egress_editor ""
  assert_success
  run _plain "$output"
  assert_output --partial "▸ ● No limits"
  refute_output --partial "Mode"
  _keys QUIT
  run _egress_editor main
  assert_success
  run _plain "$output"
  assert_output --partial "▸ ● Same as every box"
  assert_output --partial "○ Custom"
  refute_output --partial "Mode"
  refute_output --partial "○ No limits"
  refute_output --partial "Development tools"
  # The config row's on hands over to the choices, on the row it just wrote.
  _egress_have_tty() { return 0; }
  _keys QUIT
  run _egress_config_handoff on
  run _plain "$output"
  assert_output --partial "▸ ● Claude only"
  # The editor says how it closed, under its frame. The handoff's own line
  # follows it and does not say Cancelled a second time.
  assert_output --partial "  ▸ Cancelled."$'\n'"  Egress control is on with the Claude Code hosts only."
  run grep -c "Cancelled" <<< "$output"
  assert_output "1"
}

@test "egress front: down then enter from a fresh state saves exactly the Development tools lines" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = apt-debian
pack = apt-image-extras
pack = apt-ubuntu
pack = astral
pack = atlassian
pack = azure-devops
pack = dotnet
pack = github
pack = github-raw
pack = gitlab
pack = go
pack = maven
pack = npm
pack = playwright
pack = pypi
pack = ruby
pack = rust
allow = github-releases.githubusercontent.com
allow = nodejs.org
allow = objects.githubusercontent.com
allow = registry.yarnpkg.com
allow = release-assets.githubusercontent.com
allow = sh.rustup.rs"
}

@test "egress front: Claude only saves the mode and nothing else, whatever was found in the project" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  # package.json arrives ticked in the list. The choice says nothing but
  # Claude Code, so it clears that tick too.
  : > "$PROJECT/package.json"
  _keys DOWN DOWN ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict"
  # The tick is still what Custom starts from.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _keys DOWN DOWN DOWN ENTER ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm"
}

@test "egress front: a choice keeps every block the file holds" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _egress_caged_boxes() { :; }
  _rows_of 30
  local keys
  for keys in "UP" "UP UP" "UP UP UP"; do
    printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\ndeny = api.github.com\ndeny = x.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
    _keys $keys ENTER
    run _egress_picker_tui "" "" front <<< "y"
    assert_success
    run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
    assert_output --partial "deny = api.github.com
deny = x.example.com"
    case "$keys" in
      "UP") assert_output "mode = strict
deny = api.github.com
deny = x.example.com" ;;
      "UP UP") assert_output --partial "pack = github-raw" ;;
      # No limits keeps the lists the file holds, as cleat egress off does.
      *) assert_output "mode = off
pack = npm
deny = api.github.com
deny = x.example.com
allow = docs.rs" ;;
    esac
  done
}

@test "egress front: No limits asks with no as the default and enter at the question writes nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _egress_caged_boxes() { :; }
  _rows_of 30
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  _keys UP UP UP ENTER
  run _egress_picker_tui "" "" front <<< ""
  assert_success
  assert_output --partial "[y/N]"
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
  # The no comes back to the choices, on the same row, with the note.
  _keys UP UP UP ENTER
  run _egress_picker_tui "" "" front <<< ""
  run _plain "${output##*y/N}"
  assert_output --partial "▸ ● No limits"
  assert_output --partial "Not saved. Your changes are still here."
  assert_output --partial "Cancelled."
}

@test "egress front: enter on No limits with no policy on disk asks nothing and writes no file" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _keys ENTER DOWN ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  assert_output --partial "Nothing to save."
  refute_output --partial "Save what every box may reach?"
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # A section that says something is a real save: lists with no mode stop
  # every launch. No limits is how this screen repairs it.
  printf '[egress]\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys ENTER
  run _egress_picker_tui "" "" front <<< "y"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = npm"
}

@test "egress front: one pack or one host more or fewer is never Development tools or Claude only" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _egress_editor_load ""
  _egress_front_open
  _egress_front_apply dev
  _egress_front_match
  assert_equal "$_EGFM" dev
  # Order never counts: the file's own order is the sorted one.
  _dev_file
  _egress_editor_load ""
  _egress_front_match
  assert_equal "$_EGFM" dev
  _egress_nl_add _EGE_PACKS aws
  _egress_front_match
  assert_equal "$_EGFM" custom
  _egress_nl_drop _EGE_PACKS aws
  _egress_nl_drop _EGE_PACKS playwright
  _egress_front_match
  assert_equal "$_EGFM" custom
  _egress_nl_add _EGE_PACKS playwright
  _egress_front_match
  assert_equal "$_EGFM" dev
  _egress_nl_add _EGE_HOSTS x.example.com
  _egress_front_match
  assert_equal "$_EGFM" custom
  _egress_nl_drop _EGE_HOSTS x.example.com
  _egress_nl_drop _EGE_HOSTS nodejs.org
  _egress_front_match
  assert_equal "$_EGFM" custom
  # Claude only is nothing at all: one host, or one pack, is Custom.
  _egress_front_apply claude
  _egress_front_match
  assert_equal "$_EGFM" claude
  _egress_nl_add _EGE_HOSTS x.example.com
  _egress_front_match
  assert_equal "$_EGFM" custom
  _EGE_HOSTS=""
  _egress_nl_add _EGE_PACKS npm
  _egress_front_match
  assert_equal "$_EGFM" custom
  # The mode decides first, whatever the lists hold.
  _EGE_MODE=off
  _egress_front_match
  assert_equal "$_EGFM" nolimits
  _EGE_MODE=open
  _egress_front_match
  assert_equal "$_EGFM" open
}

@test "egress front: a file with an entry that is no host name reads as Custom" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _dev_file "allow = not_a_host"
  _egress_editor_load ""
  assert_equal "$_EGE_NOW" custom
  printf '[egress]\nmode = strict\ndeny = not_a_host\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  assert_equal "$_EGE_NOW" custom
}

@test "egress front: right on Development tools opens the list with the set ticked and escape comes back" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" list
  assert_equal "$_EG_ACT" ""
  local p
  for p in $_EGRESS_PRESET_DEV_PACKS; do
    run _egress_is_ticked "$p"
    assert_success
  done
  run _egress_is_ticked aws
  assert_failure
  run _egress_editor_rows
  assert_output --partial "host:nodejs.org"
  run _plain "$(_egress_draw)"
  assert_output --partial "esc back  q cancel"
  # Esc goes back a step at a time: from a pack's hosts to its group's
  # packs, from there to the groups, from the groups to the choices.
  _egress_cursor_to group:code
  _front_key RIGHT
  _egress_cursor_to pack:github
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" hosts
  _front_key ESC
  assert_equal "$_EG_SCREEN" list
  assert_equal "${_EGR[$_EG_CUR]}" pack:github
  _front_key ESC
  assert_equal "$_EG_SCREEN" list
  assert_equal "${_EGR[$_EG_CUR]}" group:code
  _front_key ESC
  assert_equal "$_EG_SCREEN" front
  assert_equal "$_EG_ACT" ""
  run _front_row
  assert_output "dev"
  # Space opens it too. q in the list still ends the whole editor.
  _front_key SPACE
  assert_equal "$_EG_SCREEN" list
  _front_key QUIT
  assert_equal "$_EG_ACT" cancel
  _keys DOWN RIGHT DOWN ESC OTHER QUIT
  run _egress_picker_tui "" "" front
  assert_success
  assert_output --partial "Cancelled."
  run cat "$TEST_TEMP/kp"
  assert_output "6"
  _keys DOWN RIGHT QUIT DOWN
  run _egress_picker_tui "" "" front
  run cat "$TEST_TEMP/kp"
  assert_output "3"
  # A list that is the first screen says nothing of going back.
  _egress_editor_load ""
  run _plain "$(_egress_draw)"
  refute_output --partial "esc back"
}

@test "egress front: what was ticked under Custom is still there when the cursor returns" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  run _front_row
  assert_output "custom"
  _front_key ENTER
  assert_equal "$_EG_SCREEN" list
  _egress_toggle pack:aws
  _egress_host_add docs.rs
  _front_key ESC
  assert_equal "$_EG_SCREEN" front
  run _front_row
  assert_output "custom"
  run _plain "$(_egress_draw)"
  assert_output --partial "Holds: 2 services and 1 site. Not saved yet."
  # Another row replaces the lists. Custom puts them back.
  _front_key UP
  run _front_row
  assert_output "claude"
  assert_equal "$_EGE_COUNT" 5
  run _egress_is_ticked aws
  assert_failure
  _front_key DOWN
  run _egress_is_ticked aws
  assert_success
  run _egress_is_ticked npm
  assert_success
  assert_equal "$_EGE_HOSTS" "docs.rs"
  # A list left exactly as a choice reads as that choice.
  _front_key ENTER
  _egress_toggle pack:aws
  _egress_toggle pack:npm
  _egress_host_toggle docs.rs
  _egress_editor_changed
  _front_key ESC
  run _front_row
  assert_output "claude"
  # The mode ring on off in the list is No limits here. Custom still means
  # the list in force.
  _front_key RIGHT
  _egress_toggle pack:go
  _EGE_MODE=off
  _egress_recount
  _front_key ESC
  run _front_row
  assert_output "nolimits"
  assert_equal "$_EGE_MODE" off
  _front_key DOWN
  _front_key DOWN
  _front_key DOWN
  run _front_row
  assert_output "custom"
  assert_equal "$_EGE_MODE" strict
  run _egress_is_ticked go
  assert_success
}

@test "egress front: the cursor stops at both ends and a key with no meaning changes nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  local k
  run _front_row
  assert_output "nolimits"
  for k in UP LEFT OTHER RIGHT SPACE; do
    _front_key "$k"
    assert_equal "$k $_EG_SCREEN $_EG_FCUR $_EG_ACT" "$k front 0 "
  done
  assert_equal "$_EGE_MODE" off
  for k in DOWN DOWN DOWN DOWN DOWN; do _front_key "$k"; done
  run _front_row
  assert_output "custom"
  assert_equal "$_EG_FCUR" 3
  _front_key ENTER
  assert_equal "$_EG_SCREEN $_EG_ACT" "list "
  _front_key ESC
  _front_key UP
  _front_key ENTER
  assert_equal "$_EG_SCREEN $_EG_ACT" "front save"
  _front_key ESC
  assert_equal "$_EG_ACT" cancel
  _front_key QUIT
  assert_equal "$_EG_ACT" cancel
}

@test "egress front: no line of the front screen is as wide as the window and no pane line is cut" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  local c i file frames front max r
  for file in none dev open; do
    case "$file" in
      none) rm -f "$CLEAT_GLOBAL_CONFIG" ;;
      dev) _dev_file "deny = api.github.com" ;;
      open) printf '[egress]\nmode = open\npack = npm\nallow = a-rather-long-host-name-for-the-host-column.example.com\ndeny = api.github.com\ndeny = x.example.com\n' > "$CLEAT_GLOBAL_CONFIG" ;;
    esac
    for c in 80 79 78 60; do
      _rows_of 60 "$c"
      _egress_editor_load ""
      _egress_measure
      _egress_front_open
      frames=""
      front=""
      max=0
      i=0
      while [ "$i" -lt "${#_EGFR[@]}" ]; do
        _EG_FCUR="$i"
        _egress_front_apply "${_EGFR[i]}"
        front+="$(_egress_draw)"$'\n'
        _egress_front_pane "${_EGFR[i]}"
        for r in 0 1 2 3; do
          if [ "${#_EGP[r]}" -gt "$max" ]; then max="${#_EGP[r]}"; fi
        done
        # The list behind Development tools, every row, with its way back.
        if [ "${_EGFR[i]}" = dev ]; then
          _front_key RIGHT
          while [ "$_EG_CUR" -lt $(( ${#_EGR[@]} - 1 )) ]; do
            frames+="$(_egress_draw)"$'\n'
            _EG_CUR=$((_EG_CUR + 1))
          done
          frames+="$(_egress_draw)"$'\n'
          _front_key ESC
        fi
        i=$((i + 1))
      done
      run _widest <<< "$front$frames"
      assert [ "$output" -lt "$c" ]
      assert [ "$max" -le 53 ]
      run _plain "$front"
      refute_output --partial "…"
    done
  done
  # The mark and the words beside a label, where there is room for them:
  # from 79 columns. The row is 77 columns and its dot may be drawn two
  # columns wide, which the kit budgets. The last column of a window is
  # never written. Until the rows were made by the kit's builders it was
  # drawn from 78.
  _dev_file
  _rows_of 60 79
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries now"
  _rows_of 60 78
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ ● Development tools    now"
  refute_output --partial "the usual registries"
}

@test "egress front: the frame is eleven lines and its rows and fits the smallest window that holds the list" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  _rows_of 22 60
  _validated
  _egress_editor_load ""
  run _egress_measure
  assert_success
  _egress_measure
  _egress_front_open
  assert_equal "${#_EGFR[@]}" 5
  _egress_frame_build
  assert_equal "$_UI_N" 16
  assert [ "$_UI_N" -le $(( _UI_ROWS - 1 )) ]
  # Its lines and nothing else: the title's margin first, no newline after
  # the last line, so 16 lines take 16 rows.
  assert_equal "${_UI_F:0:2}" "  "
  assert_equal "${_UI_F: -3}" $'\033[K'
  run grep -c '' <<< "$_UI_F"
  assert_output 16
  # With the warning line the list needs 23 rows. So does this.
  _egress_editor_engine() { _EGE_ENGINE=down; }
  _rows_of 23 60
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_frame_build
  assert_equal "$_UI_N" 17
  assert [ "$_UI_N" -le $(( _UI_ROWS - 1 )) ]
}

@test "egress front: the words of each choice and the note that a block stays where a list is in force" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30
  printf '[egress]\nmode = strict\npack = npm\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  local i out="" id
  i=0
  while [ "$i" -lt "${#_EGFR[@]}" ]; do
    id="${_EGFR[i]}"
    _EG_FCUR="$i"
    _egress_front_apply "$id"
    run _plain "$(_egress_draw)"
    out+="$output"$'\n'
    case "$id" in
      nolimits)
        assert_output --partial "Nothing is blocked and nothing is logged."
        refute_output --partial "you blocked"
        assert_output --partial "↑/↓ move  ⏎ save  q cancel" ;;
      dev)
        assert_output --partial "! Not a wall for data: a token in the box can still"
        assert_output --partial "1 host you blocked stays blocked."
        assert_output --partial "On save: 48 hosts allowed, was 6"
        assert_output --partial "↑/↓ move  → open  ⏎ save  q cancel" ;;
      claude)
        assert_output --partial "Web search still works. It runs on Anthropic's side."
        assert_output --partial "1 host you blocked stays blocked."
        assert_output --partial "On save: 5 hosts allowed, was 6" ;;
      custom)
        assert_output --partial "Holds: 1 service."
        assert_output --partial "1 host you blocked stays blocked." ;;
    esac
    i=$((i + 1))
  done
  # Hard rule of the screen: none of the list's words and no class word.
  run printf '%s' "$out"
  refute_output --regexp "strict|(^|[^a-z])packs?([^a-z]|$)|egress policy|pinned|contained|open tenancy|single origin|unaudited|[^a-z]shared"
  # With no block the choice has its full two lines. Two blocks are plural.
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_front_open
  _front_key UP
  run _plain "$(_egress_draw)"
  assert_output --partial "other everyday tools over HTTPS. Nothing else."
  refute_output --partial "you blocked"
  _front_key DOWN
  _front_key DOWN
  run _plain "$(_egress_draw)"
  assert_output --partial "Nothing picked yet."
  printf '[egress]\nmode = strict\ndeny = a.example.com\ndeny = b.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_front_open
  run _plain "$(_egress_draw)"
  assert_output --partial "2 hosts you blocked stay blocked."
  # A box follows every box. The row says which choice that is today.
  _dev_file
  _egress_editor_load main
  run printf '%s ' "${_EGFR[@]}"
  assert_output "same custom "
  assert_equal "$_EGE_NOW" same
  _egress_front_pane same
  assert_equal "${_EGP[1]}" "Today that is: Development tools."
}

@test "egress front: the Development tools warning is amber on both of its lines and names no key" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_front_ix dev
  _EG_FCUR="$_EGX"
  _egress_front_apply dev
  _egress_frame_build
  # The bytes of the frame, a line at a time: the colour, the words, the
  # reset, the erase to the end of the line. The second line goes on with
  # the warning, so it is amber too. Grey under amber read as a new sentence
  # that had nothing to do with the line above it.
  local esc=$'\033' amber=$'\033[38;5;214m' r=$'\033[0m' k=$'\033[K'
  run printf '%s' "$_UI_F"
  assert_line "    ${amber}! Not a wall for data: a token in the box can still${r}${k}"
  assert_line "    ${amber}  push through them.${r}${k}"
  # The key that opens the list is the footer's to name. Inside the warning
  # it took the warning's colour and read as a part of it.
  refute_output --partial "shows every service"
  refute_output --regexp "${esc}\\[38;5;214m[^${esc}]*→"
}

# ── The grouped list behind the front screen ────────────────────────────────
# The list the front screen opens shows a row a group where the list opened
# on its own shows a row a pack. A group is only a way to tick its packs, so
# every test here ends at the lists a save writes, the file or the frame.

# The grouped list as the front screen opens it: Custom, then enter.
_grouped_list() {
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_front_ix custom
  _EG_FCUR="$_EGX"
  _egress_front_apply custom
  _front_key ENTER
}
# The row under the list's cursor. Then a list of names, sorted.
_list_row() { printf '%s' "${_EGR[$_EG_CUR]}"; }
_sorted() { printf '%s\n' "$1" | sort; }

@test "egress groups: the list behind the front screen has a row a group and a list opened on its own a row a pack" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  assert_equal "$_EG_SCREEN" list
  run _egress_editor_rows
  assert_output "mode
+filter
group:code
group:packages
group:system
group:cloud
group:more
+add"
  _egress_cursor_to group:code
  run _plain "$(_egress_draw)"
  assert_output --partial "Services (space toggles, → opens)"
  assert_output --partial "    [/] Find a service"
  assert_output --partial "↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"
  refute_output --partial "Packs (space toggles)"
  _egress_cursor_to "$_EGRESS_ROW_FILTER"
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [/] Find a service"
  assert_output --partial "Shows only services whose name contains some text."
  assert_output --partial "↑/↓ move  space find a service  ⏎ save  esc back  q cancel"
  # The next editor in the same shell, opened on its list, is the flat one
  # again: a row a pack, in the words it always had.
  _egress_editor_load ""
  run _egress_editor_rows
  assert_output --partial "pack:github"
  refute_output --partial "group:"
  run _plain "$(_egress_draw 1)"
  assert_output --partial "Packs (space toggles)"
  assert_output --partial "  ▸ [/] Find a pack"
  assert_output --partial "Shows only the packs whose name contains some text."
  assert_output --partial "↑/↓ move  space find a pack  ⏎ save  q cancel"
  refute_output --partial "Services"
  refute_output --partial "service"
  # A box has the same five rows behind its own choices. Opened on its
  # list, as the tests do, it is the flat one.
  _egress_editor_load main
  _egress_front_open
  _front_key DOWN
  _front_key ENTER
  assert_equal "$_EG_SCREEN" list
  run _egress_editor_rows
  assert_output "mode
+filter
group:code
group:packages
group:system
group:cloud
group:more
+add"
  _egress_editor_load main
  run _egress_editor_rows
  assert_output --partial "pack:github"
  refute_output --partial "group:"
}

@test "egress groups: a group row is ticked when all its packs are on, dashed for some and dotted for none" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  printf '[egress]\nmode = strict\npack = github\npack = github-raw\npack = gitlab\npack = atlassian\npack = azure-devops\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_output --partial "    [-] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     1 of 8"
  assert_output --partial "    [·] Cloud               AWS, Google Cloud, Azure CLI               0 of 3"
  # The code group has six packs. The one with no default host cannot be
  # ticked as a pack, so five count and five on is all of them.
  _egress_nl_count "${_EGG_PACKS[0]}"
  assert_equal "$_EGN" 6
  _egress_group_state 0
  assert_equal "$_EGS $_EGN $_EGM" "all 5 5"
  _egress_group_state 1
  assert_equal "$_EGS $_EGN $_EGM" "some 1 8"
  _egress_group_state 3
  assert_equal "$_EGS $_EGN $_EGM" "none 0 3"
  # One short of all is some.
  _egress_toggle pack:gitlab
  _egress_group_state 0
  assert_equal "$_EGS $_EGN $_EGM" "some 4 5"
  # A pack line for the pack that brings no host ticks nothing.
  printf '[egress]\nmode = strict\npack = github-objects\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  _egress_group_state 0
  assert_equal "$_EGS $_EGN $_EGM" "none 0 5"
}

@test "egress groups: space on a group ticks every pack that can be ticked and space again unticks them all" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30
  # From the choices to Custom, whose list opens on the first group. Space,
  # enter, yes.
  _keys DOWN DOWN DOWN ENTER SPACE ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = atlassian
pack = azure-devops
pack = github
pack = github-raw
pack = gitlab"
  # All on: space takes them all off and touches nothing else.
  printf '[egress]\nmode = strict\npack = atlassian\npack = azure-devops\npack = github\npack = github-raw\npack = gitlab\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys ENTER SPACE ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm
deny = api.github.com
allow = docs.rs"
  # Some on: space ticks the rest. A second space unticks every one, the
  # pack that was on before the first as well. The hosts and the block stay.
  _grouped_list
  _egress_cursor_to group:packages
  _front_key SPACE
  assert_equal "$_EG_ACT" ""
  run _sorted "$_EGE_PACKS"
  assert_output "astral
dotnet
go
maven
npm
pypi
ruby
rust"
  _front_key SPACE
  assert_equal "$_EGE_PACKS" ""
  assert_equal "$_EGE_HOSTS" "docs.rs"
  assert_equal "$_EGE_DUSER" "api.github.com"
  assert_equal "$_EGE_COUNT" 6
  # Unticking a group takes a pack line that brings no host with it.
  printf '[egress]\nmode = strict\npack = atlassian\npack = azure-devops\npack = github\npack = github-objects\npack = github-raw\npack = gitlab\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  _egress_cursor_to group:code
  _front_key SPACE
  assert_equal "$_EGE_PACKS" ""
  # Ticking it never writes that line: the pack is picked host by host.
  _front_key SPACE
  run _egress_nl_has github-objects "$_EGE_PACKS"
  assert_failure
  run _egress_nl_has github "$_EGE_PACKS"
  assert_success
}

@test "egress groups: space on a group for a box adds its own packs and turns inherited ones off and on" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  printf '[egress]\nmode = strict\npack = npm\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = go\n' > "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  assert_equal "$(_front_row)" custom
  _front_key ENTER
  # npm comes from every box and go is the box's own: two of eight.
  _egress_group_state 1
  assert_equal "$_EGS $_EGN $_EGM" "some 2 8"
  _egress_cursor_to group:packages
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [-] Package registries"
  assert_output --partial "2 of 8"
  # Space: the rest go on as the box's own. npm stays every box's.
  _front_key SPACE
  run _sorted "$_EGE_PACKS"
  assert_output "astral
dotnet
go
maven
pypi
ruby
rust"
  assert_equal "$_EGE_OFFBOX" ""
  _egress_group_state 1
  assert_equal "$_EGS $_EGN $_EGM" "all 8 8"
  # Space again: its own are dropped and npm is off for this box, through a
  # block of the one host only npm brought.
  _front_key SPACE
  assert_equal "$_EGE_PACKS" ""
  assert_equal "$_EGE_OFFBOX" "npm"
  assert_equal "$_EGE_DENIES" "registry.npmjs.org"
  _egress_group_state 1
  assert_equal "$_EGS $_EGN $_EGM" "none 0 8"
  # The other group was not touched: github is still every box's.
  run _egress_is_ticked github
  assert_success
  # And on again: npm is back as every box's, never a line of its own.
  _front_key SPACE
  assert_equal "$_EGE_OFFBOX" ""
  assert_equal "$_EGE_DENIES" ""
  run _sorted "$_EGE_PACKS"
  refute_line npm
  assert_line go
  _egress_group_state 1
  assert_equal "$_EGS $_EGN $_EGM" "all 8 8"
  # A pack with no host of its own never becomes a line of the box's file,
  # and github, which every box has, is not written a second time.
  _egress_group_toggle 0
  run _sorted "$_EGE_PACKS"
  assert_line gitlab
  assert_line github-raw
  refute_line github-objects
  refute_line github
  _egress_group_state 0
  assert_equal "$_EGS $_EGN $_EGM" "all 5 5"
}

@test "egress groups: a box's group untick turns its packs off as one set, whatever host they share" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local cn base
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = dotnet\npack = azure-cli\n' > "$CLEAT_GLOBAL_CONFIG"
  # One tick after another depends on the order: azure-cli first stays on,
  # because dotnet still brings the host they share.
  _egress_editor_load main
  base="$_EGE_COUNT"
  _egress_toggle pack:azure-cli
  _egress_toggle pack:dotnet
  assert_equal "$_EGE_OFFBOX" "dotnet"
  assert_equal "$_EGE_DENIES" "dot.net"
  # A group holding both, azure-cli first, turns both off in one go.
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key ENTER
  _EGG_PACKS[3]=$'azure-cli\ndotnet'
  _egress_group_state 3
  assert_equal "$_EGS" all
  _egress_group_toggle 3
  run _sorted "$_EGE_OFFBOX"
  assert_output "azure-cli
dotnet"
  run _sorted "$_EGE_DENIES"
  assert_output "dot.net
packages.microsoft.com"
  assert_equal "$_EGE_COUNT" "$(( base - 2 ))"
  assert_equal "$_EGE_MSG" ""
  _egress_group_state 3
  assert_equal "$_EGS" none
  _egress_save_screen 1 >/dev/null
  run _egress_section_canon "$_EGRESS_BOXES_DIR/$cn"
  assert_output "deny = dot.net
deny = packages.microsoft.com"
  _egress_resolve "$cn"
  run _egress_in_list packages.microsoft.com "$_EG_HOSTS"
  assert_failure
  run _egress_in_list dot.net "$_EG_HOSTS"
  assert_failure
  # The groups as they ship hold the two apart. Cloud first: azure-cli
  # cannot go off while dotnet reaches its only host, so it stays on and the
  # line says so. Nothing is shown off that the file leaves on. The first
  # space ticks the rest of the group and the second unticks it whole.
  rm -f "${_EGRESS_BOXES_DIR:?}/${cn:?}"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key ENTER
  _egress_group_toggle 3
  _egress_group_toggle 3
  assert_equal "$_EGE_PACKS" ""
  assert_equal "$_EGE_OFFBOX" ""
  assert_equal "$_EGE_DENIES" ""
  assert_equal "$_EGE_MSG" "Other ticks reach every azure-cli host, so it stays on."
  _egress_group_state 3
  assert_equal "$_EGS $_EGN" "some 1"
  _EGE_MSG=""
  # Package registries next, then Cloud again: now both are off.
  _egress_group_toggle 1
  _egress_group_toggle 1
  assert_equal "$_EGE_OFFBOX" "dotnet"
  assert_equal "$_EGE_DENIES" "dot.net"
  _egress_group_toggle 3
  _egress_group_toggle 3
  run _sorted "$_EGE_DENIES"
  assert_output "dot.net
packages.microsoft.com"
  assert_equal "$_EGE_COUNT" "$(( base - 2 ))"
}

@test "egress groups: after a box's group untick and a save the box no longer reaches what only that group brought" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local cn rest p h r2
  cn="$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = github\npack = gitlab\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  # Same as every box, down to Custom and its list, which opens on the first
  # group. Space ticks the rest of it, space again unticks it whole, enter
  # saves.
  _keys DOWN ENTER SPACE SPACE ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  run _plain "$output"
  assert_output --partial "Choice    Custom"
  assert_output --partial "github, off for this box only"
  run _egress_section_canon "$_EGRESS_BOXES_DIR/$cn"
  assert_output "deny = api.github.com
deny = codeload.github.com
deny = github.com
deny = gitlab.com
deny = uploads.github.com"
  _egress_resolve "$cn"
  _egress_editor_load main
  rest="${_EGG_PACKS[0]}"
  for p in $rest; do
    _egress_ix_of "$p"
    r2="${_EGC_HOSTS[_EGX]}"
    for h in $r2; do
      run _egress_in_list "$h" "$_EG_HOSTS"
      assert_failure
    done
  done
  # What the other group and the host by name bring is still there.
  run _egress_in_list registry.npmjs.org "$_EG_HOSTS"
  assert_success
  run _egress_in_list docs.rs "$_EG_HOSTS"
  assert_success
  # Loaded again, the group reads as off and the box as Custom.
  _egress_group_state 0
  assert_equal "$_EGS $_EGN $_EGM" "none 0 5"
  assert_equal "$_EGE_NOW" custom
}

@test "egress groups: right opens a group as its packs and left or escape comes back to the group" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  _grouped_list
  _egress_cursor_to group:packages
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" list
  run _egress_editor_rows
  assert_output "mode
+filter
pack:npm
pack:pypi
pack:go
pack:rust
pack:ruby
pack:maven
pack:dotnet
pack:astral
+add"
  run _list_row
  assert_output "pack:npm"
  # The pack rows the list always had, under the group's name.
  run _plain "$(_egress_draw)"
  assert_output --partial "  Package registries (space toggles)"
  assert_output --partial "  ▸ [·] npm               npm, pnpm and yarn"
  assert_output --partial "    [·] pypi              pip, uv and poetry            ! reaches other sites"
  refute_output --partial "Code hosting"
  # Space ticks the one pack. Right opens its hosts as it always did. Left
  # from there is the group's packs again.
  _front_key SPACE
  assert_equal "$_EGE_PACKS" "npm"
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" hosts
  _front_key LEFT
  assert_equal "$_EG_SCREEN" list
  run _list_row
  assert_output "pack:npm"
  # Right on the mode row turns the ring and stays in the group.
  _EG_CUR=0
  _front_key RIGHT
  assert_equal "$_EGE_MODE" open
  _front_key RIGHT
  _front_key RIGHT
  assert_equal "$_EGE_MODE" strict
  assert_equal "$_EGE_GROUP" 1
  run _egress_editor_rows
  assert_output --partial "pack:rust"
  # Left from a pack row is the groups, the cursor on the one that was open.
  _egress_cursor_to pack:rust
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EG_ACT" "list "
  run _list_row
  assert_output "group:packages"
  run _egress_editor_rows
  assert_output --partial "group:more"
  refute_output --partial "pack:"
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [-] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     1 of 8"
  # Esc does the same a step at a time: the groups first, then the choices.
  _egress_cursor_to group:cloud
  _front_key RIGHT
  run _list_row
  assert_output "pack:aws"
  _front_key ESC
  assert_equal "$_EG_SCREEN $_EG_ACT" "list "
  run _list_row
  assert_output "group:cloud"
  _front_key ESC
  assert_equal "$_EG_SCREEN" front
  # Left with no group open is the next step back as well: the choices.
  _front_key ENTER
  _egress_cursor_to group:cloud
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EG_ACT" "front "
  # With a filter typed, left drops the filter first, as Esc does.
  _front_key ENTER
  _EGE_FILTER=aws
  _egress_rows_build
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EGE_FILTER" "list "
  run _list_row
  assert_output "$_EGRESS_ROW_FILTER"
}

@test "egress groups: find shows the matching packs of every group and an empty answer brings the groups back" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  _grouped_list
  # Typed inside a group, the filter still reaches every group.
  _egress_cursor_to group:cloud
  _front_key RIGHT
  _egress_filter_prompt <<< "GIT" > "$TEST_TEMP/prompt"
  run _egress_editor_rows
  assert_output "mode
+filter
pack:github
pack:github-objects
pack:github-raw
pack:gitlab
+add"
  run _list_row
  assert_output "pack:github"
  run _plain "$(_egress_draw)"
  assert_output --partial "Services matching \"git\" (space toggles)"
  assert_output --partial "4 of 26"
  assert_output --partial "    [/] Find a service           git"
  assert_output --partial "  ▸ [·] github            git, gh and tarballs"
  run _plain "$(cat "$TEST_TEMP/prompt")"
  assert_output --partial "Find a service >"
  assert_output --partial "An empty line shows the groups again. Esc goes back."
  refute_output --partial "pack"
  # A pack ticked there shows on its group once the filter goes.
  _front_key SPACE
  _egress_filter_prompt <<< "" > /dev/null
  run _egress_editor_rows
  assert_output "mode
+filter
group:code
group:packages
group:system
group:cloud
group:more
+add"
  _egress_group_state 0
  assert_equal "$_EGS $_EGN" "some 1"
  # Esc with a filter typed drops the filter and stays on the list. The
  # next Esc is the choices.
  _egress_filter_prompt <<< "apt" > /dev/null
  run _egress_editor_rows
  assert_output --partial "pack:apt-ubuntu"
  refute_output --partial "group:"
  _front_key ESC
  assert_equal "$_EG_SCREEN $_EG_ACT $_EGE_FILTER" "list  "
  run _egress_editor_rows
  assert_output --partial "group:system"
  refute_output --partial "pack:"
  _front_key ESC
  assert_equal "$_EG_SCREEN" front
}

@test "egress groups: the page is the rows the list has, never padded to the catalogue" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 50 80
  _grouped_list
  _egress_measure
  assert_equal "$_EG_PAGE" 5
  _egress_frame_build
  assert_equal "$_UI_N" "$(( _EGRESS_CHROME_LINES - 1 + _EGRESS_PANE_LINES + 5 ))"
  # Inside a group the page is its packs. Under a filter, the matches.
  _egress_cursor_to group:packages
  _front_key RIGHT
  _egress_measure
  assert_equal "$_EG_PAGE" 8
  _egress_filter_prompt <<< "git" > /dev/null
  _egress_measure
  assert_equal "$_EG_PAGE" 4
  _front_key ESC
  _egress_measure
  assert_equal "$_EG_PAGE" 5
  # The list opened on its own still pages over every pack in that window.
  _egress_editor_load ""
  _egress_measure
  assert_equal "$_EG_PAGE" 26
  # A window of 24 rows shows every group and one row of the six hosts the
  # Development tools set brings. The flat list splits the room three and
  # three. One row less and a group gives way, never the last host row.
  _dev_file
  _rows_of 24 80
  _grouped_list
  _egress_measure
  assert_equal "$_EG_PAGE $_EG_HV" "5 1"
  _egress_frame_build
  assert_equal "$_UI_N" 23
  _egress_editor_load ""
  _egress_measure
  assert_equal "$_EG_PAGE $_EG_HV" "3 3"
  _rows_of 23 80
  _grouped_list
  _egress_measure
  assert_equal "$_EG_PAGE $_EG_HV" "4 1"
  # The smallest window that holds the editor holds every view of this list.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _rows_of 22 60
  _grouped_list
  run _egress_measure
  assert_success
  local g
  for g in top 0 1 2 3 4; do
    if [ "$g" != top ]; then _egress_group_open "$g"; fi
    _egress_measure
    _egress_frame_build
    assert [ "$_UI_N" -le 21 ]
  done
}

@test "egress groups: a group's pane says what it holds, how many are on and the worst its packs carry" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 60
  printf '[egress]\nmode = strict\npack = npm\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  local g r p two one want out=""
  g=0
  while [ "$g" -lt "${#_EGG_ID[@]}" ]; do
    _egress_pane_set "group:${_EGG_ID[g]}" "$g"
    # No line is longer than the pane is wide at 60 columns, so none is cut.
    for r in 0 1 2 3; do
      assert [ "${#_EGP[r]}" -le 53 ]
    done
    _UI_F=""
    _egress_pane_lines
    run _plain "$_UI_F"
    refute_output --partial "…"
    out+="$output"$'\n'
    # What each caution names is what the catalogue's flags say of the packs
    # a group tick takes: the ones that hold anyone's files, then the ones
    # whose server answers for other sites. A class that moves fails here,
    # so the sentence gets read again.
    two=""
    one=""
    while IFS= read -r p; do
      _egress_ix_of "$p"
      if [ "${_EGC_CNT[_EGX]}" = 0 ]; then continue; fi
      case "${_EGC_RISK[_EGX]}" in 2) two+="$p " ;; 1) one+="$p " ;; esac
    done <<< "${_EGG_PACKS[g]}"
    case "${_EGG_ID[g]}" in
      code) want="[github-raw ][]" ;;
      packages) want="[][pypi rust ruby ]" ;;
      system) want="[homebrew ][apt-debian ]" ;;
      cloud) want="[aws ][gcp ]" ;;
      more) want="[containers huggingface docs ][]" ;;
    esac
    assert_equal "${_EGG_ID[g]} [$two][$one]" "${_EGG_ID[g]} $want"
    g=$((g + 1))
  done
  run printf '%s' "$out"
  assert_output --partial "GitHub, GitLab, Bitbucket and Azure DevOps."
  assert_output --partial "0 of 5 on. → picks them one by one."
  assert_output --partial "! Anyone can publish there. A token in the box"
  assert_output --partial "  can push your code out."
  assert_output --partial "npm, PyPI, Go, Rust, Ruby, Maven and .NET."
  assert_output --partial "2 of 8 on. → picks them one by one."
  assert_output --partial "! Anyone can publish a package. Some of these"
  assert_output --partial "  servers also answer for other sites."
  assert_output --partial "apt for Debian and Ubuntu. Homebrew too."
  assert_output --partial "! The Debian server also answers for other sites."
  assert_output --partial "  Homebrew's hosts hold files anyone uploaded."
  assert_output --partial "AWS, Google Cloud and the Azure CLI."
  assert_output --partial "! S3 takes uploads from anyone with a link, no login."
  assert_output --partial "  Google's server also answers for other sites."
  assert_output --partial "Docker Hub, Hugging Face, Playwright and docs."
  assert_output --partial "! Docker Hub, Hugging Face and the docs sites"
  assert_output --partial "  hold files anyone uploaded."
  # The class words stay out of the editor, here as on every other row.
  refute_output --regexp "contained|open tenancy|single origin|unaudited|[^a-z]shared"
  # A group with no words of its own takes its caution from the worst risk
  # its packs carry. One with nothing to warn of says nothing.
  _EGRESS_GROUPS="a|Plain|Vendor downloads|playwright maven
b|Edge|Other servers|maven pypi
c|Files|Files of anyone|pypi aws maven"
  _egress_editor_load ""
  _egress_pane_set group:a 0
  assert_equal "${_EGP[0]}|${_EGP[2]}" "Vendor downloads.|"
  _egress_pane_set group:b 1
  assert_equal "${_EGP[2]}" "! Some of these servers also answer for other sites."
  _egress_pane_set group:c 2
  assert_equal "${_EGP[2]}" "! Some of these hold files anyone uploaded."
}

@test "egress pane: a line indented under a warning or a refusal keeps its colour and no other line takes it" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  _grouped_list
  local amber=$'\033[38;5;214m' red=$'\033[0;31m' dim=$'\033[2m' r=$'\033[0m' k=$'\033[K' g=0 n=0
  # Every group whose caution runs over two lines, in the bytes of its frame.
  while [ "$g" -lt "${#_EGG_ID[@]}" ]; do
    _egress_cursor_to "group:${_EGG_ID[g]}"
    _egress_frame_build
    case "${_EGP[3]}" in
      "  "*)
        assert_equal "${_EGP[2]:0:2}" "! "
        run printf '%s' "$_UI_F"
        assert_line "    ${amber}${_EGP[2]}${r}${k}"
        assert_line "    ${amber}${_EGP[3]}${r}${k}"
        n=$((n + 1)) ;;
    esac
    g=$((g + 1))
  done
  assert_equal "$n" 5
  # A refused host name whose reason runs over two lines: both are red.
  _egress_cursor_to "$_EGRESS_ROW_ADD"
  _UI_FIELD="Add a host >"
  _egress_prompt_refusal "$(_egress_add_refusal foo_bar.com)"
  _egress_frame_build
  run printf '%s' "$_UI_F"
  assert_line "    ${red}✖ Each part between dots is letters, digits and dashes.${r}${k}"
  assert_line "    ${red}  It cannot be empty or start or end with a dash.${r}${k}"
  _UI_FIELD=""
  # The edges of the rule, on made-up lines: an indent alone is no warning
  # and a warning ends where its indent does.
  _egress_pane_set() { _EGP=("Plain words." "  Indented under plain words." "! A warning." "Plain words after it."); }
  _egress_frame_build
  run printf '%s' "$_UI_F"
  assert_line "    ${dim}  Indented under plain words.${r}${k}"
  assert_line "    ${amber}! A warning.${r}${k}"
  assert_line "    ${dim}Plain words after it.${r}${k}"
}

@test "egress groups: no line of the grouped list is as wide as the window, on the groups, in a group and under a filter" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  local c g frames
  _dev_file "allow = a-rather-long-host-name-for-the-host-column.example.com" "deny = api.github.com"
  for c in 80 79 78 60; do
    _rows_of 60 "$c"
    _grouped_list
    frames=""
    for g in top 0 1 2 3 4 find; do
      case "$g" in
        top) ;;
        find) _EGE_GROUP=""; _EGE_FILTER=a; _egress_rows_build ;;
        *) _egress_group_open "$g" ;;
      esac
      _EG_CUR=0
      while [ "$_EG_CUR" -lt "${#_EGR[@]}" ]; do
        frames+="$(_egress_draw)"$'\n'
        _EG_CUR=$((_EG_CUR + 1))
      done
    done
    run _widest <<< "$frames"
    assert [ "$output" -lt "$c" ]
    # Every view was in it.
    run _plain "$frames"
    assert_output --partial "Services (space toggles, → opens)"
    assert_output --partial "More tools (space toggles)"
    assert_output --partial "Services matching \"a\" (space toggles)"
  done
  # The words beside a label are drawn from 79 columns, as a pack's purpose
  # is. The count is drawn at every width.
  _rows_of 60 79
  _grouped_list
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_output --partial "    [-] More tools          Docker Hub, Hugging Face, Playwright, docs 1 of 4"
  _rows_of 60 78
  _grouped_list
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ [✔] Code hosting        5 of 5"
  assert_output --partial "    [-] More tools          1 of 4"
  refute_output --partial "Bitbucket, Azure DevOps"
}

@test "egress box front: a box opens on Same as every box or Custom, by what its file holds" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local bf
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  assert_equal "${_EGFR[*]}" "same custom"
  assert_equal "$(_front_row)" same
  assert_equal "$_EGE_MODE" inherit
  run _plain "$(_egress_draw)"
  assert_output --partial "Cleat egress (what box main may reach)"
  assert_output --partial "  ▸ ● Same as every box   follow what every box may reach"
  assert_output --partial "    ○ Custom              pick services and sites yourself"
  assert_output --partial "This box follows what every box may reach."
  assert_output --partial "Today that is: a list of 6 hosts."
  assert_output --partial "↑/↓ move  ⏎ save  q cancel"
  assert_line --regexp 'Same as every box .* now'
  refute_line --regexp 'Custom .* now'
  refute_output --partial "○ No limits"
  refute_output --partial "Development tools"
  refute_output --partial "Claude only"
  # Right and space open nothing from Same as every box. Enter there saves.
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" front
  _front_key SPACE
  assert_equal "$_EG_SCREEN" front
  _front_key ENTER
  assert_equal "$_EG_ACT" save
  # A pack of its own, a mode of its own or a pack turned off: Custom.
  printf '[egress]\npack = go\n' > "$bf"
  _egress_editor_load main
  _egress_front_open
  assert_equal "$(_front_row)" custom
  run _plain "$(_egress_draw)"
  assert_line --regexp 'Custom .* now'
  assert_output --partial "↑/↓ move  ⏎ open  q cancel"
  assert_output --partial "Holds: 1 service."
  printf '[egress]\nmode = strict\n' > "$bf"
  _egress_editor_load main
  _egress_front_open
  assert_equal "$(_front_row)" custom
  assert_equal "$_EGE_MODE" strict
  printf '[egress]\ndeny = registry.npmjs.org\n' > "$bf"
  _egress_editor_load main
  _egress_front_open
  assert_equal "$_EGE_OFFBOX" npm
  assert_equal "$(_front_row)" custom
  # Off has no row of its own for a box: Custom holds the file as it is.
  printf '[egress]\nmode = off\n' > "$bf"
  _egress_editor_load main
  _egress_front_open
  assert_equal "$(_front_row)" custom
  assert_equal "$_EGE_MODE" off
  # Enter on Custom is the grouped list, the ring on the box's own mode.
  _front_key ENTER
  assert_equal "$_EG_SCREEN" list
  assert_equal "$_EGE_GROUPED" 1
  assert_equal "$_EGE_MODE" off
}

@test "egress box front: enter on Same as every box saves a file with nothing of its own but its blocks" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local bf
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nmode = strict\npack = go\nallow = docs.rs\ndeny = x.example.com\n' > "$bf"
  # It opens on Custom. Up is Same as every box, enter saves it.
  _keys UP ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Same as every box
    Mode      inherit, same as every box: strict"
  assert_output --partial "Removed   go and docs.rs"
  run _egress_section_canon "$bf"
  assert_output "deny = x.example.com"
  _egress_editor_load main
  assert_equal "$_EGE_NOW" same
  assert_equal "$_EGE_MODE" inherit
  # With nothing of its own on disk, enter there has nothing to save.
  rm -f "$bf"
  _keys ENTER
  run _egress_picker_tui main "" front < /dev/null
  assert_success
  assert_output --partial "Nothing to save."
  run test -e "$bf"
  assert_failure
}

@test "egress box front: no line of a box's choices or of its grouped list is as wide as the window" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  local c i frames max r
  printf '[egress]\nmode = strict\npack = github\npack = npm\npack = dotnet\npack = azure-cli\nallow = a-rather-long-host-name-for-the-host-column.example.com\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\npack = go\nallow = docs.rs\ndeny = x.example.com\n' > "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  for c in 80 79 78 60; do
    _rows_of 60 "$c"
    _egress_editor_load main
    _egress_measure
    _egress_front_open
    frames=""
    max=0
    i=0
    while [ "$i" -lt "${#_EGFR[@]}" ]; do
      _EG_FCUR="$i"
      _egress_front_apply "${_EGFR[i]}"
      frames+="$(_egress_draw)"$'\n'
      _egress_front_pane "${_EGFR[i]}"
      for r in 0 1 2 3; do
        if [ "${#_EGP[r]}" -gt "$max" ]; then max="${#_EGP[r]}"; fi
      done
      i=$((i + 1))
    done
    run _plain "$frames"
    refute_output --partial "…"
    # The list behind Custom, every row, then a group unticked whole with a
    # pack that stays on, which puts a note on the status line.
    _front_key ENTER
    assert_equal "$_EG_SCREEN" list
    _EG_CUR=0
    while [ "$_EG_CUR" -lt $(( ${#_EGR[@]} - 1 )) ]; do
      frames+="$(_egress_draw)"$'\n'
      _EG_CUR=$((_EG_CUR + 1))
    done
    frames+="$(_egress_draw)"$'\n'
    _egress_group_toggle 3
    _egress_group_toggle 3
    assert [ -n "$_EGE_MSG" ]
    frames+="$(_egress_draw)"$'\n'
    _egress_cursor_to group:packages
    _front_key RIGHT
    while [ "$_EG_CUR" -lt $(( ${#_EGR[@]} - 1 )) ]; do
      frames+="$(_egress_draw)"$'\n'
      _EG_CUR=$((_EG_CUR + 1))
    done
    run _widest <<< "$frames"
    assert [ "$output" -lt "$c" ]
    assert [ "$max" -le 53 ]
  done
}

@test "egress review: the first line names the choice and Development tools counts what it adds" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  local np=0 nh=0 w
  for w in $_EGRESS_PRESET_DEV_PACKS; do np=$((np + 1)); done
  for w in $_EGRESS_PRESET_DEV_HOSTS; do nh=$((nh + 1)); done
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "n"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Development tools
    Mode      strict, only the hosts ticked
    Added     $np services and $nh hosts (the Development tools set)
    Allowed   "
  # The risk lines still name each pack that carries one.
  assert_output --partial "pypi"
  refute_output --partial "Added     github"
  # No line of the review reaches the edge of an 80 column window: the
  # three above, the risk lines under them and the question.
  run _widest <<< "${output##*Save what every box may reach}"
  assert [ "$output" -gt 60 ]
  assert [ "$output" -lt 80 ]
  # A file that holds part of the set already: the rest is what is added.
  printf '[egress]\nmode = strict\npack = github\npack = docs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_front_ix dev
  _EG_FCUR="$_EGX"
  _egress_front_apply dev
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  assert_output --partial "    Choice    Development tools"
  assert_output --partial "    Added     $(( np - 1 )) services and $nh hosts (the rest of the Development tools set)"
  assert_output --partial "    Removed   docs"
  # Claude only and Custom say so too. A few names stay names.
  _egress_front_ix claude
  _EG_FCUR="$_EGX"
  _egress_front_apply claude
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  assert_output --partial "    Choice    Claude only"
  assert_output --partial "    Removed   github and docs"
  _egress_front_ix custom
  _EG_FCUR="$_EGX"
  _egress_front_apply custom
  _front_key ENTER
  _egress_toggle pack:npm
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  assert_output --partial "    Choice    Custom"
  assert_output --partial "    Added     npm"
  # An editor opened on its list has no choice to name, whatever it holds.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _EGE_PACKS="$_EGE_PRE_PACKS"
  _EGE_HOSTS="$_EGE_PRE_HOSTS"
  _egress_editor_changed
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  refute_output --partial "Choice"
  assert_output --partial "    Added     github, "
  refute_output --partial "the Development tools set"
}

@test "egress typed choices: a window too small for the choices asks them by number, four for every box and two for one" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 21 80
  run _egress_picker_tui "" "" front <<< "q"
  assert_success
  # No frame was drawn: a region hides the cursor as it opens and every
  # frame it paints ends in ESC[J. The typed choices do neither.
  refute_output --partial $'\033[?25l'
  refute_output --partial $'\033[J'
  assert_output --partial "Cancelled."
  refute_output --partial "done saves. q leaves."
  run _plain "$output"
  assert_output --partial "  Cleat egress (what every box may reach)
    1  No limits           any site, nothing blocked
    2  Development tools   GitHub, npm, PyPI, apt and the usual registries
    3  Claude only         nothing but Claude Code itself
    4  Custom              pick services and sites yourself
  Choose 1 to 4, or q to cancel: "
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # End of input leaves the same way, whatever was typed before it.
  run _egress_picker_tui "" "" front < /dev/null
  assert_success
  assert_output --partial "Cancelled."
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # A box has its two rows.
  run _egress_picker_tui main "" front <<< "q"
  assert_success
  assert_output --partial "Cancelled."
  run _plain "$output"
  assert_output --partial "  Cleat egress (what box main may reach)
    1  Same as every box   follow what every box may reach
    2  Custom              pick services and sites yourself
  Choose 1 or 2, or q to cancel: "
  refute_output --partial "No limits"
  # An answer that is no row asks again. Nothing is chosen for it.
  run _egress_picker_tui "" "" front <<< $'5\n0\ndev\n\nq'
  assert_success
  assert_output --partial "Type the number of a row."
  assert_output --partial "Cancelled."
  refute_output --partial "Save what"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # Custom goes on into the typed picker, as it always was.
  run _egress_picker_tui "" "" front <<< $'4\nq'
  assert_success
  run _plain "$output"
  assert_output --partial "Choose 1 to 4, or q to cancel: "
  assert_output --partial "  Cleat egress (what every box may reach)"
  assert_output --partial "Mode strict (only the hosts ticked below)"
  assert_output --partial "done saves. q leaves."
  # Narrower than 79 columns the words beside a label go, as on the screen.
  _rows_of 40 59
  run _egress_picker_tui "" "" front <<< "q"
  run _plain "$output"
  assert_line "    2  Development tools"
  refute_output --partial "the usual registries"
  # Not asked for the choices, the typed picker starts as it always did,
  # under the line that says the window is too small (since 2026-12-08).
  run _egress_picker_tui "" <<< "q"
  assert_success
  refute_output --partial "Choose 1"
  run _plain "$output"
  assert_line --index 0 "  ▸ $UI_SMALL_LINE"
  assert_line --index 1 "  Cleat egress (what every box may reach)"
}

@test "egress typed choices: a typed number saves the same bytes as the same row of the drawn editor" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  local bf full="$TEST_TEMP/full"
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  # Development tools, from nothing on disk.
  _rows_of 30 80
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  cp "$CLEAT_GLOBAL_CONFIG" "$full"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _rows_of 21 80
  run _egress_picker_tui "" "" front <<< $'2\ny'
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Development tools"
  assert_output --partial "Save? [Y/n]"
  run cmp "$full" "$CLEAT_GLOBAL_CONFIG"
  assert_success
  run grep -c '^pack = ' "$CLEAT_GLOBAL_CONFIG"
  assert_output 17
  run grep -c '^allow = ' "$CLEAT_GLOBAL_CONFIG"
  assert_output 6
  # Claude only, over a file with a pack and a block. The block stays.
  printf '[egress]\nmode = strict\npack = npm\ndeny = x.example.com\n' > "$TEST_TEMP/seed"
  cp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30 80
  _keys UP ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  cp "$CLEAT_GLOBAL_CONFIG" "$full"
  cp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  _rows_of 21 80
  run _egress_picker_tui "" "" front <<< $'3\ny'
  assert_success
  run cmp "$full" "$CLEAT_GLOBAL_CONFIG"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
deny = x.example.com"
  # No limits over the same file asks with no as the default, on both.
  cp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  _rows_of 30 80
  _keys UP UP UP ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  cp "$CLEAT_GLOBAL_CONFIG" "$full"
  cp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  _rows_of 21 80
  run _egress_picker_tui "" "" front <<< $'1\ny'
  assert_success
  assert_output --partial "[y/N]"
  run cmp "$full" "$CLEAT_GLOBAL_CONFIG"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_line "mode = off"
  cp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  run _egress_picker_tui "" "" front <<< $'1\n'
  run cmp "$TEST_TEMP/seed" "$CLEAT_GLOBAL_CONFIG"
  assert_success
  # A box, Same as every box over a file of its own.
  printf '[egress]\nmode = strict\npack = go\ndeny = x.example.com\n' > "$TEST_TEMP/bseed"
  cp "$TEST_TEMP/bseed" "$bf"
  _rows_of 30 80
  _keys UP ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  cp "$bf" "$full"
  cp "$TEST_TEMP/bseed" "$bf"
  _rows_of 21 80
  run _egress_picker_tui main "" front <<< $'1\ny'
  assert_success
  run cmp "$full" "$bf"
  assert_success
  run _egress_section_canon "$bf"
  assert_output "deny = x.example.com"
}

@test "egress typed choices: a no at the review asks again and No limits with no policy on disk writes no file" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 21 80
  # No at the question, then the choices again, then q.
  run _egress_picker_tui "" "" front <<< $'2\nn\nq'
  assert_success
  assert_output --partial "Not saved."
  assert_output --partial "Cancelled."
  run bash -c 'printf "%s\n" "$1" | grep -c "Choose 1 to 4"' _ "$output"
  assert_output 2
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # End of input at the question saves nothing either.
  run _egress_picker_tui "" "" front <<< "2"
  assert_success
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # No limits with nothing on disk has nothing to write, yes or no.
  run _egress_picker_tui "" "" front <<< $'1\ny'
  assert_success
  assert_output --partial "Nothing to save."
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # A window that shrank while the list was up carries on with the typed
  # list: the choices are not asked over what was ticked there.
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" list
  run _egress_front_asks
  assert_failure
  _front_key ESC
  assert_equal "$_EG_SCREEN" front
  run _egress_front_asks
  assert_success
  _egress_editor_load ""
  run _egress_front_asks
  assert_failure
}

# ── The front screens after the review of 2026-11-10 ────────────────────────
# Each test here reproduces one finding of that review on the screens above:
# the walk a new user makes, then the file, the frame or the question.

@test "egress front: the list a choice opens starts on the first group and left goes back without turning the mode" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key RIGHT
  assert_equal "$_EG_SCREEN" list
  run _list_row
  assert_output "group:code"
  # Left is the way back from a right arrow.
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EG_ACT" "front "
  assert_equal "$_EGE_MODE" strict
  run _front_row
  assert_output "dev"
  # On the mode row too: it goes back and the ring stays where it was.
  _front_key RIGHT
  _front_key UP
  _front_key UP
  run _list_row
  assert_output "mode"
  _front_key LEFT
  assert_equal "$_EG_SCREEN" front
  assert_equal "$_EGE_MODE" strict
  # Only right turns the ring there. The footer and the row say so.
  _front_key RIGHT
  _EG_CUR=0
  run _plain "$(_egress_draw)"
  assert_output --partial "↑/↓ move  → change  ⏎ save  esc back  q cancel"
  assert_output --partial "▸ Mode    strict ›"
  refute_output --partial "←"
  refute_output --partial "‹"
  _front_key RIGHT
  assert_equal "$_EG_SCREEN $_EGE_MODE" "list open"
  # Back on the choices no row stands for that mode, so Custom takes over
  # with its list in force.
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EGE_MODE" "front strict"
  # Inside a group left is one step back, on the mode row as on any other.
  _egress_front_ix dev
  _EG_FCUR="$_EGX"
  _egress_front_apply dev
  _front_key RIGHT
  _front_key RIGHT
  assert_equal "$_EGE_GROUP" 0
  _EG_CUR=0
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EGE_GROUP $_EGE_MODE" "list  strict"
  run _list_row
  assert_output "group:code"
  # A box's list opens on its first group as well. Left goes back.
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key ENTER
  run _list_row
  assert_output "group:code"
  _EG_CUR=0
  _front_key LEFT
  assert_equal "$_EG_SCREEN" front
  refute [ "$_EGE_MODE" = off ]
  # The walk of the review: right, left, enter. Development tools is saved
  # with its list in force.
  _keys DOWN RIGHT LEFT ENTER
  run _egress_picker_tui "" "" front <<< ""
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_line --index 0 "mode = strict"
  assert_line "pack = github"
  # A list opened on its own keeps its keys: left on the mode row turns the
  # ring and the footer offers both arrows.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  assert_equal "$_EG_CUR $_EGE_MODE" "0 strict"
  run _plain "$(_egress_draw)"
  assert_output --partial "↑/↓ move  ←/→ change  ⏎ save  q cancel"
  assert_output --partial "▸ Mode  ‹ strict ›"
  _front_key LEFT
  assert_equal "$_EG_SCREEN $_EGE_MODE" "list off"
}

@test "egress front: no line under the mode row names the left arrow in a list the front screen opened" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30
  local m
  # Every ring position of the list for every box, over a file that says open.
  printf '[egress]\nmode = open\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _egress_front_list
  for m in strict open off; do
    _EGE_MODE="$m"
    _egress_recount
    run _egress_pane_text mode
    refute_output --partial "Left"
  done
  _EGE_MODE=open
  run _egress_pane_text mode
  assert_line --index 3 "Right arrow moves on: off, then strict."
  # And of a box's list, with its session open too.
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _egress_front_list
  for m in inherit strict open off; do
    _EGE_MODE="$m"
    _egress_recount
    run _egress_pane_text mode
    refute_output --partial "Left"
  done
  _EGE_MODE=strict
  run _egress_pane_text mode
  assert_line --index 3 "Esc goes back. Same as every box is a row there."
  _EGE_SESSION=1
  run _egress_pane_text mode
  assert_line --index 3 "Right arrow changes the mode it goes back to."
  # A list opened on its own still says left, which turns its ring.
  _egress_editor_load main
  _EGE_MODE=strict
  run _egress_pane_text mode
  assert_line --index 3 "Left arrow goes back to the setting for every box."
}

@test "egress review: a save that enforces nothing while services are ticked asks with no as the default and says so" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _egress_caged_boxes() { :; }
  _rows_of 30
  # No policy on disk. Development tools, then the ring turned to off.
  _keys DOWN RIGHT UP UP RIGHT RIGHT ENTER
  run _egress_picker_tui "" "" front <<< ""
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    No limits"
  assert_output --partial "  ! Nothing is limited with the mode off.
    The 17 services and 6 sites ticked are not enforced."
  assert_output --partial "    Save anyway? [y/N] "
  refute_output --partial "[Y/n]"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # A typed yes is the only way through.
  _keys DOWN RIGHT UP UP RIGHT RIGHT ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_line --index 0 "mode = off"
  # Nothing ticked is nothing left unenforced: the plain question.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _EGE_MODE=off
  _egress_recount
  run _egress_save_review 0 <<< ""
  assert_success
  assert_output --partial "Save? [Y/n]"
  refute_output --partial "not enforced"
  # One service, then one site as well: each is counted.
  _egress_toggle pack:npm
  run _egress_save_review 0 <<< ""
  assert_failure
  run _plain "$output"
  assert_output --partial "    The 1 service ticked is not enforced."
  _egress_host_add docs.rs
  run _egress_save_review 0 <<< ""
  run _plain "$output"
  assert_output --partial "    The 1 service and 1 site ticked are not enforced."
  # The typed done answers Save and never this question.
  run _egress_save_review 1 <<< ""
  assert_failure
  assert_output --partial "Save anyway? [y/N]"
  # A file that says open for every box, with one more service ticked.
  printf '[egress]\nmode = open\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  assert_equal "$_EGE_MODE" open
  _egress_toggle pack:github
  run _egress_save_review 0 <<< ""
  assert_failure
  run _plain "$output"
  assert_output --partial "  ! Nothing is limited with the mode open.
    The 2 services ticked are not enforced."
  assert_output --partial "Save anyway? [y/N]"
  # Turning a policy in force off keeps its own question and says it too.
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _EGE_MODE=off
  _egress_recount
  run _egress_save_review 0 <<< ""
  assert_failure
  run _plain "$output"
  assert_output --partial "    The 1 service ticked is not enforced."
  assert_output --partial "Turn egress control off for every new box? [y/N]"
  # A list in force is never asked this way.
  _EGE_MODE=strict
  _egress_recount
  _egress_toggle pack:github
  run _egress_save_review 0 <<< ""
  assert_success
  refute_output --partial "not enforced"
  assert_output --partial "Save? [Y/n]"
  # A box that follows every box into no limits, with a service of its own.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _EGE_MODE=inherit
  _egress_recount
  _egress_toggle pack:npm
  run _egress_save_review 0 <<< ""
  assert_failure
  run _plain "$output"
  assert_output --partial "  ! Nothing is limited: this box follows every box (off).
    The 1 service ticked is not enforced."
  assert_output --partial "Save anyway? [y/N]"
  run test -e "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  assert_failure
}

@test "egress front: Custom over a file that says any site for every box is a list in force" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _egress_caged_boxes() { :; }
  _rows_of 30
  printf '[egress]\nmode = open\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  run _front_row
  assert_output "open"
  # The row carries a list in force before its list is opened.
  _front_key DOWN
  _front_key DOWN
  _front_key DOWN
  run _front_row
  assert_output "custom"
  assert_equal "$_EGE_MODE" strict
  run _plain "$(_egress_draw)"
  assert_output --partial "On save: 7 hosts allowed, was any host"
  _front_key ENTER
  assert_equal "$_EG_SCREEN $_EGE_MODE" "list strict"
  # Any site, logged is still its own row and still the way to keep it. What
  # its pane says of every other row is true of Custom too.
  _front_key ESC
  _front_key UP
  _front_key UP
  _front_key UP
  run _front_row
  assert_output "open"
  assert_equal "$_EGE_MODE" open
  run _plain "$(_egress_draw)"
  assert_output --partial "Saving keeps it. Saving another row ends it."
  # The walk of the review: Custom, a group ticked, enter, the default yes.
  _keys DOWN DOWN DOWN ENTER SPACE ENTER
  run _egress_picker_tui "" "" front <<< ""
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Custom
    Mode      strict, only the hosts ticked"
  assert_output --partial "Was any host, each one logged."
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_line --index 0 "mode = strict"
  assert_line "pack = gitlab"
  assert_line "allow = docs.rs"
}

@test "egress box front: Custom while every box has no limits gives the box a list of its own in force and says so" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local bf
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  # No policy anywhere, the state of a new machine. The row says what it does.
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key DOWN
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "    A list here limits this box alone.
    Every other box stays unlimited."
  # Entering the list is where the box gets a mode of its own.
  assert_equal "$_EGE_MODE" inherit
  _front_key ENTER
  assert_equal "$_EG_SCREEN $_EGE_MODE $_EGE_EFF" "list strict strict"
  # A look and back leaves the row as it was. Nothing is saved by a look.
  _front_key ESC
  assert_equal "$(_front_row) $_EGE_MODE" "custom inherit"
  # The walk of the review: Custom, a group ticked, enter, yes.
  _keys DOWN ENTER SPACE ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Custom
    Mode      strict, only the hosts ticked"
  assert_output --partial "  ! This box will be limited to its own list.
    Every other box stays unlimited."
  assert_output --partial "Allowed   18 hosts, HTTPS only. Was no control."
  run _egress_section_canon "$bf"
  assert_line --index 0 "mode = strict"
  assert_line "pack = github"
  _egress_resolve "$(_egress_target_cname main)"
  assert_equal "$_EG_MODE" strict
  # Every box open to any site is no limit either.
  rm -f "$bf"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_front_open
  _front_key DOWN
  _front_key ENTER
  assert_equal "$_EGE_MODE" strict
  # Under a list in force for every box Custom adds to it and follows it,
  # so nothing is said and no mode is set.
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_front_open
  _front_key DOWN
  run _plain "$(_egress_draw)"
  refute_output --partial "limits this box alone"
  _front_key ENTER
  assert_equal "$_EGE_MODE" inherit
  _egress_toggle pack:go
  _EGE_MODE=strict
  _egress_recount
  _egress_save_plan
  run _plain "$(_egress_save_alone; echo -e "$_EGT")"
  assert_output ""
  # The typed choices give the same list in force.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _rows_of 21 80
  run _egress_picker_tui main "" front <<< $'2\nnpm\ndone'
  assert_success
  run _plain "$output"
  assert_output --partial "Mode strict (only the hosts ticked below)"
  assert_output --partial "  ! This box will be limited to its own list."
  run _egress_section_canon "$bf"
  assert_output "mode = strict
pack = npm"
}

@test "egress front: a look at a choice's list changes nothing and now marks only the row the file amounts to" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  run _front_row
  assert_output "custom"
  # A look at Development tools and back: the cursor is where it was.
  _front_key UP
  _front_key UP
  _front_key RIGHT
  _front_key ESC
  assert_equal "$(_front_row) $_EGE_COUNT" "dev 49"
  # Custom still holds the file.
  _front_key DOWN
  _front_key DOWN
  run _plain "$(_egress_draw)"
  assert_output --partial "  ▸ ● Custom              pick services and sites yourself                now"
  assert_output --partial "Holds: 2 services and 1 site."
  refute_output --partial "Not saved yet."
  assert_output --partial "On save: 11 hosts allowed"
  assert_equal "$(_sorted "$_EGE_PACKS" | tr '\n' ' ')" "github npm "
  # The same after a look at Claude only, left by the left arrow.
  _front_key UP
  _front_key RIGHT
  _front_key LEFT
  assert_equal "$(_front_row)" claude
  _front_key DOWN
  assert_equal "$_EGE_HOSTS" "docs.rs"
  # The walk of the review ends with nothing to save and the file as it was.
  _keys UP UP RIGHT ESC DOWN DOWN ENTER ENTER
  run _egress_picker_tui "" "" front <<< ""
  assert_success
  assert_output --partial "Nothing to save."
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
  # An edit made in a choice's list is what Custom holds from then on. The
  # mark goes: no row is the file any more.
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key UP
  _front_key UP
  _front_key RIGHT
  _egress_toggle pack:aws
  _front_key ESC
  assert_equal "$(_front_row)" custom
  run _plain "$(_egress_draw)"
  assert_output --partial "Holds: 18 services and 6 sites. Not saved yet."
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^  > o Custom '
  refute_line --regexp ' now$'
  # Unticked again in the list, the look left nothing behind.
  _front_key ENTER
  _egress_toggle pack:aws
  _front_key ESC
  assert_equal "$(_front_row)" dev
  # A site added in a choice's list is an edit as well.
  _front_key RIGHT
  _egress_host_add x.example.com
  _front_key ESC
  assert_equal "$(_front_row)" custom
}

@test "egress box front: a box whose own file says off opens on Custom marked now and says it has no limits" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  assert_equal "$(_front_row) $_EGE_MODE" "custom off"
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^  > o Custom .* now$'
  assert_output --partial "This box has no limits today: its mode is off."
  refute_output --partial "Nothing picked yet."
  # With services of its own saved under that mode, both are said.
  printf '[egress]\nmode = off\npack = go\n' > "$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  _egress_editor_load main
  _egress_front_open
  run _plain "$(_egress_draw)"
  assert_output --partial "Holds: 1 service."
  assert_output --partial "This box has no limits today: its mode is off."
}

@test "egress groups: a group never reads empty while a site of its own is allowed and unticking it whole removes those sites" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local h cn
  cn="$(_egress_target_cname main)"
  # The Development tools file: Code hosting is five services and three
  # download sites that anyone can upload to.
  _dev_file
  _grouped_list
  _egress_cursor_to group:code
  _front_key SPACE
  for h in objects.githubusercontent.com release-assets.githubusercontent.com github-releases.githubusercontent.com; do
    run _egress_nl_has "$h" "$_EGE_HOSTS"
    assert_failure
  done
  # The sites of another group stay.
  run _egress_nl_has nodejs.org "$_EGE_HOSTS"
  assert_success
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "> [.] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_output --partial "0 of 5 on. > picks them one by one."
  # The review names the sites that go with the services.
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  assert_line --regexp '^    Removed   .*objects\.githubusercontent\.com'
  assert_line --regexp '^    Removed   .*github-releases\.githubusercontent\.com'
  # The walk of the review, saved: nothing of the group is left reachable.
  _keys RIGHT SPACE ENTER
  run _egress_picker_tui "" "" front <<< "y"
  assert_success
  run grep -c 'githubusercontent' "$CLEAT_GLOBAL_CONFIG"
  assert_output "0"
  _egress_resolve ""
  run grep -c 'github' <<< "$_EG_HOSTS"
  assert_output "0"
  # No service of a group on and one of its sites allowed: a dash, never a
  # dot. The pane counts the site.
  printf '[egress]\nmode = strict\nallow = nodejs.org\nallow = objects.githubusercontent.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  _egress_cursor_to group:packages
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "> [-] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     0 of 8"
  assert_output --partial "    [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_output --partial "    [.] Cloud "
  assert_output --partial "0 of 8 on and 1 site. > picks them one by one."
  # Space on a dash ticks the services. The site stays until the group goes.
  _front_key SPACE
  assert_equal "$_EGE_HOSTS" "nodejs.org
objects.githubusercontent.com"
  _front_key SPACE
  assert_equal "$_EGE_PACKS $_EGE_HOSTS" " objects.githubusercontent.com"
  # Inside its group the service picked site by site reads a dash as well.
  _egress_cursor_to group:code
  _front_key RIGHT
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^    \[-\] github-objects '
  # A box: the sites every box allows are blocked for this box by the untick
  # and its own are dropped. Nothing of the group is left for it.
  printf '[egress]\nmode = strict\npack = github\npack = github-raw\npack = gitlab\npack = atlassian\npack = azure-devops\nallow = objects.githubusercontent.com\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nallow = release-assets.githubusercontent.com\n' > "$_EGRESS_BOXES_DIR/$cn"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key ENTER
  _egress_cursor_to group:code
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "> [v] Code hosting "
  _front_key SPACE
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "> [.] Code hosting "
  assert_equal "$_EGE_DUSER $_EGE_HOSTS" "objects.githubusercontent.com "
  _keys ENTER SPACE ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  run _plain "$output"
  assert_line --regexp '^    Removed   .*release-assets\.githubusercontent\.com'
  assert_line "    Blocked   objects.githubusercontent.com"
  _egress_resolve "$cn"
  run grep -c 'github\|gitlab\|atlassian\|bitbucket' <<< "$_EG_HOSTS"
  assert_output "0"
}

@test "egress groups: no pane behind a choice says Cleat never ticked what the choice ticked" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key DOWN
  _front_key RIGHT
  _front_key RIGHT
  assert_equal "$_EGE_GROUP" 0
  # github-raw is ticked by the choice. What is said is what still holds.
  run _egress_is_ticked github-raw
  assert_success
  run _egress_pane_text pack:github-raw
  refute_output --partial "Cleat never ticks this for you."
  assert_output --partial "Cleat never ticks this from files in a project."
  # The service picked site by site has all three on. It says so.
  run _egress_pane_text pack:github-objects
  assert_line --index 0 "3 of 3 hosts on: right arrow."
  refute_output --partial "No host is on"
  refute_output --partial "Cleat never ticks this for you."
  _egress_host_toggle objects.githubusercontent.com
  _egress_editor_changed
  run _egress_pane_text pack:github-objects
  assert_line --index 0 "2 of 3 hosts on: right arrow."
  # With none on it says how one gets on.
  _front_key ESC
  _front_key ESC
  _front_key UP
  assert_equal "$(_front_row)" claude
  _front_key RIGHT
  run _egress_pane_text pack:github-objects
  assert_line --index 0 "No host is on until you pick one: right arrow."
  # A list opened on its own ticks nothing but what a project's files show,
  # so there the old words are true and stay.
  _egress_editor_load ""
  run _egress_pane_text pack:github-raw
  assert_output --partial "Cleat never ticks this for you."
}

@test "egress groups: the screens behind the choices say service where a list opened on its own says pack" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 100
  local frames="" p
  printf '[egress]\nmode = strict\npack = github\npack = npm\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _grouped_list
  # Every row of the list, of two groups and of two services' hosts.
  for p in "" github npm; do
    if [ -n "$p" ]; then
      _egress_ix_of "$p"
      _egress_hosts_open "$_EGX"
      while [ "$_EG_HCUR" -lt "${#_EGH[@]}" ]; do
        frames+="$(_egress_draw)"$'\n'
        _EG_HCUR=$((_EG_HCUR + 1))
      done
      _EG_SCREEN=list
      continue
    fi
    _EG_CUR=0
    while [ "$_EG_CUR" -lt "${#_EGR[@]}" ]; do
      frames+="$(_egress_draw)"$'\n'
      _EG_CUR=$((_EG_CUR + 1))
    done
  done
  # The word alone, on any line: packages and Package registries are not it.
  run bash -c 'grep -cE "(^|[^A-Za-z])[Pp]acks?([^a-z]|\$)" <<< "$1"' _ "$(_plainw <<< "$frames")"
  assert_output "0"
  run _plainw <<< "$frames"
  assert_line --regexp '  comes with the service$'
  assert_output --partial "It comes with the service: one tick for all "
  assert_output --partial "It is the one host that comes with the service."
  assert_output --partial "Blocked by you, whatever any service allows."
  # The typed list behind the typed choices.
  _rows_of 21 80
  run _egress_picker_tui "" "" front <<< $'4\nq'
  assert_output --partial "A service name ticks it. A host name adds it."
  refute_output --partial "A pack name"
  # A list opened on its own keeps the word it always used.
  run _egress_picker_tui "" <<< "q"
  assert_output --partial "A pack name ticks it. A host name adds it."
  _rows_of 30 100
  _egress_editor_load ""
  _egress_measure
  _egress_ix_of npm
  _egress_hosts_open "$_EGX"
  run _plainw <<< "$(_egress_draw)"
  assert_output --partial "comes with the pack"
  assert_output --partial "It is the one host that comes with the pack."
}

@test "egress review: no line of a review reaches the edge of the window at 60, 78, 80 and 120 columns" {
  trap - DEBUG
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _egress_caged_boxes() { :; }
  local c walk all
  for c in 60 78 80 120; do
    _rows_of 60 "$c"
    all=""
    for walk in dev claude custom nolimits box typed; do
      rm -f "$CLEAT_GLOBAL_CONFIG"
      case "$walk" in
        # Development tools from nothing: the longest risk line there is.
        dev) _keys DOWN ENTER; run _egress_picker_tui "" "" front <<< "n" ;;
        # Claude only over a saved Development tools: the whole set goes.
        claude) _dev_file; _keys DOWN ENTER; run _egress_picker_tui "" "" front <<< "n" ;;
        # Development tools and one more group is Custom: twenty names.
        custom) _keys DOWN RIGHT DOWN DOWN DOWN SPACE ENTER; run _egress_picker_tui "" "" front <<< "n" ;;
        # No limits over a policy in force: the long words of turning it off.
        nolimits) _dev_file; _keys UP ENTER; run _egress_picker_tui "" "" front <<< "" ;;
        # A box given a list of its own.
        box) _keys DOWN ENTER SPACE DOWN SPACE ENTER; run _egress_picker_tui main "" front <<< "n" ;;
        # The typed choices print the same review.
        typed) _rows_of 21 "$c"; run _egress_picker_tui "" "" front <<< $'2\nn\nq'; _rows_of 60 "$c" ;;
      esac
      assert_success
      assert_output --partial "Save what"
      # The line of a window too small before the typed choices is no line
      # of the review. Off a terminal, as here, it is printed whole. A
      # terminal that told its size gets it folded (ui_kit.bats holds that).
      all+="$(grep -vF "$UI_SMALL_LINE" <<< "$output")"$'\n'
    done
    # A question's row also holds what is printed after the answer, which a
    # terminal puts on the next row once enter is pressed. The question
    # itself is counted, cut at its bracket.
    run _widest <<< "$(sed 's/\(\[[yY]\/[nN]\]\) .*/\1/' <<< "$all")"
    assert [ "$output" -lt "$c" ]
    assert [ "$output" -gt 40 ]
  done
  # The shape of a fold: at spaces, each row under the words of its first.
  _rows_of 60 80
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_output --partial "  ! Anyone can upload to github-raw, objects.githubusercontent.com,
    release-assets.githubusercontent.com and
    github-releases.githubusercontent.com."
  _rows_of 60 60
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_output --partial "    Added     17 services and 6 hosts (the Development
              tools set)"
  # The whole set going is counted, as the whole set coming is.
  _rows_of 60 80
  _dev_file
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_output --partial "    Choice    Claude only"
  assert_output --partial "    Removed   17 services and 6 hosts (the Development tools set)"
  # A few names going stay names. So does the set where it fits a row.
  printf '[egress]\nmode = strict\npack = github\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys UP ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_output --partial "    Removed   github and npm"
  # A line that fits is printed as it was, colour and all.
  _egress_review_fold $'  \033[1mSave what every box may reach?\033[0m\n\n    Mode      strict, only the hosts ticked'
  assert_equal "$_EGFOLD" $'  \033[1mSave what every box may reach?\033[0m\n\n    Mode      strict, only the hosts ticked'
  # Colour codes take no column, in a line and in each of its words. A line
  # of 79 characters in two colours is as long as a window of 80 holds and
  # stays whole. Counted with its codes it would be 95 and be folded.
  local w39a w39b w35a w35b w20
  w39a="$(printf 'a%.0s' $(seq 1 39))"
  w39b="$(printf 'b%.0s' $(seq 1 39))"
  _egress_review_fold $'\033[2m'"$w39a"$'\033[0m \033[1m'"$w39b"$'\033[0m'
  assert_equal "$_EGFOLD" $'\033[2m'"$w39a"$'\033[0m \033[1m'"$w39b"$'\033[0m'
  # A line that is folded keeps two words of 35 on its first row: 71
  # columns. Counted with their codes they would be 87 and the second would
  # go to a row of its own.
  w35a="$(printf 'a%.0s' $(seq 1 35))"
  w35b="$(printf 'b%.0s' $(seq 1 35))"
  w20="$(printf 'c%.0s' $(seq 1 20))"
  _egress_review_fold $'\033[2m'"$w35a"$'\033[0m \033[1m'"$w35b"$'\033[0m '"$w20"
  assert_equal "$_EGFOLD" $'\033[2m'"$w35a"$'\033[0m \033[1m'"$w35b"$'\033[0m\n'"$w20"
}

@test "egress review: Development tools names what it adds where the names fit and counts the rest of the set" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 30 80
  local w
  # A file that holds all of the set but one service: the name fits, so it
  # is the name, not a count.
  _dev_file
  grep -v '^pack = playwright$' "$CLEAT_GLOBAL_CONFIG" > "$TEST_TEMP/f"
  cp "$TEST_TEMP/f" "$CLEAT_GLOBAL_CONFIG"
  _keys UP UP ENTER
  run _egress_picker_tui "" "" front <<< "n"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Development tools"
  assert_line "    Added     playwright"
  refute_output --partial "the Development tools set"
  # A file that holds one of the set's sites already: what comes is the rest
  # of the set, never the set.
  printf '[egress]\nmode = strict\nallow = nodejs.org\n' > "$CLEAT_GLOBAL_CONFIG"
  _keys UP UP ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_line "    Added     17 services and 5 hosts (the rest of the Development tools set)"
}

@test "egress box front: Same as every box turns back on a service the box had turned off" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local bf
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  printf '[egress]\nmode = strict\npack = npm\npack = go\n' > "$CLEAT_GLOBAL_CONFIG"
  # npm is off for this box through the block that stands for it. The other
  # block is the user's own.
  printf '[egress]\ndeny = registry.npmjs.org\ndeny = x.example.com\n' > "$bf"
  _egress_editor_load main
  assert_equal "$_EGE_OFFBOX" npm
  _keys UP ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Same as every box"
  assert_output --partial "npm, back on for this box"
  run _egress_section_canon "$bf"
  assert_output "deny = x.example.com"
  _egress_resolve "$(_egress_target_cname main)"
  run grep -c '^registry\.npmjs\.org$' <<< "$_EG_HOSTS"
  assert_output "1"
}

@test "egress typed choices: No limits typed over lists with no mode writes the mode that repairs the file" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 21 80
  # Lists with no mode line stop every launch. No limits is how the choices
  # repair that, typed as in the drawn editor: a real save, never Nothing
  # saved.
  printf '[egress]\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_picker_tui "" "" front <<< $'1\ny'
  assert_success
  assert_output --partial "Save what every box may reach?"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = npm"
}

@test "egress review: a service the chosen row brings is never said to come from files in the project" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _validated
  _rows_of 40 80
  # package.json ticks npm before any choice is made. A trusted [setup]
  # section ticks the two apt services.
  : > "$PROJECT/package.json"
  _trusted_setup_project
  _egress_editor_load ""
  run _egress_is_ticked npm
  assert_success
  run _egress_is_ticked apt-debian
  assert_success
  # Development tools holds all three for its own reasons.
  _keys DOWN ENTER
  run _egress_picker_tui "" "" front <<< "n"
  assert_success
  run _plain "$output"
  assert_output --partial "    Choice    Development tools"
  refute_output --partial "ticked from files in this project"
  refute_output --partial "ticked for your trusted [setup]"
  # Under Custom the ticks are the project's. The review says so.
  _keys DOWN DOWN DOWN ENTER ENTER
  run _egress_picker_tui "" "" front <<< "n"
  run _plain "$output"
  assert_output --partial "    Choice    Custom"
  assert_output --partial "npm was ticked from files in this project too."
  assert_output --partial "were ticked for your trusted [setup]"
}

@test "egress front: every line of a choice's pane is true in the state it is drawn in" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  # No limits over a policy in force is about to end it. Nothing is as before.
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_measure
  _egress_front_open
  _front_key UP
  _front_key UP
  _front_key UP
  assert_equal "$(_front_row)" nolimits
  run _plainw <<< "$(_egress_draw)"
  assert_line "    Boxes reach any site on any port."
  refute_output --partial "as before"
  # With no limits saved, it is as before.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_front_open
  run _plainw <<< "$(_egress_draw)"
  assert_line "    Boxes reach any site on any port, as before."
  # Development tools holds more than registries. It says tools.
  _front_key DOWN
  run _plainw <<< "$(_egress_draw)"
  assert_line "    Boxes reach GitHub, GitLab, npm, PyPI, apt and the"
  assert_line "    other everyday tools over HTTPS. Nothing else."
  refute_output --partial "registries over HTTPS"
  # A box that follows a list of the user's own is told how much that is.
  printf '[egress]\nmode = strict\npack = github\npack = npm\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_front_open
  run _plainw <<< "$(_egress_draw)"
  assert_line "    Today that is: a list of 11 hosts."
  assert_output --partial "On save: 11 hosts allowed"
  refute_output --partial "Today that is: Custom."
  # A choice with a name keeps its name.
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _egress_front_open
  run _plainw <<< "$(_egress_draw)"
  assert_line "    Today that is: Claude only."
}

@test "egress groups: a box's group counts are the same before a save and after it" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  _validated
  _rows_of 30 80
  local bf before
  bf="$_EGRESS_BOXES_DIR/$(_egress_target_cname main)"
  # Every box has azure-cli. This box turned it off: the block on its one
  # host of its own stands for that.
  printf '[egress]\nmode = strict\npack = azure-cli\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\ndeny = packages.microsoft.com\n' > "$bf"
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key ENTER
  assert_equal "$_EGE_OFFBOX" azure-cli
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^    \[\.\] Cloud .* 0 of 3$'
  # Package registries ticked for the box brings dotnet, which reaches that
  # host again. So azure-cli is on again. The row says so before the save.
  _egress_cursor_to group:packages
  _front_key SPACE
  assert_equal "$_EGE_OFFBOX" ""
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^    \[-\] Cloud .* 1 of 3$'
  before="$_EGE_COUNT"
  _egress_save_plan
  run _plain "$(_egress_save_head)"
  assert_output --partial "azure-cli, back on for this box"
  # Saved and opened again, the same rows and the same count.
  _keys ENTER DOWN SPACE ENTER
  run _egress_picker_tui main "" front <<< "y"
  assert_success
  _egress_editor_load main
  _egress_measure
  _egress_front_open
  _front_key ENTER
  run _plainw <<< "$(_egress_draw)"
  assert_line --regexp '^    \[-\] Cloud .* 1 of 3$'
  assert_line --regexp '^    \[v\] Package registries .* 8 of 8$'
  assert_equal "$_EGE_COUNT" "$before"
}

# ── Pre-ticks in the editor (6.4) ────────────────────────────────────────────

@test "egress pretick: a setup section ticks apt-debian and names the exception" {
  _trusted_setup_project
  cd "$PROJECT"
  _egress_editor_load ""
  run _egress_is_ticked apt-debian
  assert_success
  run _egress_pack_note apt-debian
  assert_output "Ticked for [setup], Debian's one security source."
}

@test "egress pretick: an untrusted setup section suggests apt-debian and does not tick it" {
  # The approved copy holds a [setup] whose script changed since: declared,
  # not trusted. A [setup] only in the file is not read at all.
  printf '[setup]\nscript ./p.sh\n' > "$PROJECT/.cleat"
  printf 'echo one\n' > "$PROJECT/p.sh"
  approve_cleat "$PROJECT"
  printf 'echo two\n' > "$PROJECT/p.sh"
  cd "$PROJECT"
  _egress_editor_load ""
  run _egress_is_ticked apt-debian
  assert_failure
  run _egress_pack_note apt-debian
  assert_output "Suggested: this project has a [setup] section."
}

@test "egress pretick: a git remote does not tick the githubusercontent object hosts" {
  mkdir -p "$PROJECT/.git"
  printf '[remote "origin"]\n\turl = https://github.com/acme/app\n' > "$PROJECT/.git/config"
  cd "$PROJECT"
  _egress_editor_load ""
  run _egress_is_ticked github
  assert_success
  run _egress_is_ticked github-objects
  assert_failure
  run _egress_pack_note github
  assert_output "Ticked for you: this project has a GitHub remote."
}

@test "egress pretick: a policy that already carries a pack is never re-detected" {
  mkdir -p "$PROJECT/.git" "$CLEAT_CONFIG_DIR"
  printf '[remote "origin"]\n\turl = https://github.com/acme/app\n' > "$PROJECT/.git/config"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  _egress_editor_load ""
  run _egress_is_ticked github
  assert_failure
}

# ── The save screen (6.4 Screen 5) ───────────────────────────────────────────

@test "egress save: the applies-now line matches the mode transition" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _EGRESS_ENFORCING=0
  _egress_editor_load ""
  run _egress_save_screen 1
  assert_success
  assert_output --partial "Saved. Enforcement lands in a later release. Nothing is filtered today."
}

@test "egress save: the diff names both setup exceptions with their audit date" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _trusted_setup_project
  : > "$PROJECT/package.json"
  cd "$PROJECT"
  _egress_editor_load ""
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "apt-debian and apt-image-extras were ticked for your trusted [setup]"
  assert_output --partial "section, a file the agent can edit."
  assert_output --partial "checked $(_egress_catalogue_records | awk -F'\t' '$1 == "apt-debian" { sub(/^.*, /, "", $5); print $5 }')."
  assert_output --partial "npm was ticked from files in this project too."
  assert_output --partial "! apt-debian also reaches other sites on the same server."
}

@test "egress save: answering no writes nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _egress_editor_load ""
  run _egress_save_screen 0 <<< "n"
  assert_failure
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "egress save: nothing changed saves nothing and says so" {
  mkdir -p "$CLEAT_CONFIG_DIR" "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  _egress_editor_load ""
  run _egress_save_screen 1
  assert_failure
  assert_output --partial "Nothing to save."
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
  # A box with no file of its own gets none for nothing.
  _egress_editor_load main
  run _egress_save_screen 1
  assert_output --partial "Nothing to save."
  run test -e "$_EGE_FILE"
  assert_failure
}

@test "egress save: a box editor writes the box's own file with no mode of its own" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  _set_box main
  _egress_editor_load main
  _egress_host_add extra.example
  run _egress_save_screen 1
  assert_success
  run cat "$_EGE_FILE"
  assert_output "[egress]
allow = extra.example"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[egress]
mode = strict"
}

@test "egress save: a deny the editor loaded survives its save" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = github\ndeny = api.github.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_toggle pack:npm
  run _egress_save_screen 1
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = github
pack = npm
deny = api.github.com"
}

@test "egress save: a successful save moves the baseline" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_toggle pack:npm
  _egress_save_screen 1 >/dev/null
  # A second save from the same editor is not taken for another terminal's.
  _egress_toggle pack:go
  run _egress_save_screen 1
  assert_success
  refute_output --partial "changed in another terminal"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = go
pack = npm"
}

@test "egress save: the writer refuses inherit for the global config, and so does the typed picker" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run _write_egress_to_file "$CLEAT_GLOBAL_CONFIG" inherit "npm" "" ""
  assert_failure
  assert_output --partial "Refusing to write an egress policy without a mode"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  run _egress_picker_text "" <<< $'mode inherit\nq'
  assert_output --partial "Only a box can inherit."
}

# ── The typed picker ────────────────────────────────────────────────────────

@test "egress typed picker: ticks, adds, sets the mode and saves on done" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run _egress_picker_text "" <<< $'npm\ndocs.rs\nmode off\nmode strict\ndone'
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm
allow = docs.rs"
}

@test "egress typed picker: -name drops a pack or a host" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\npack = go\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_picker_text "" <<< $'-npm\n-docs.rs\ndone'
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = go"
}

@test "egress ring: landing on open in the global editor does not write mode open" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run _egress_picker_text "" <<< $'mode open\ndone'
  assert_output --partial "Open is per box and per session"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict"
  # The drawn ring: open says it is set per box, and a save keeps the mode
  # the editor loaded.
  _egress_editor_load ""
  _egress_toggle pack:npm
  _egress_mode_step 1
  run echo "$_EGE_MODE"
  assert_output "open"
  run _egress_pane_text mode
  assert_output --partial "cleat egress open <box>"
  assert_output --partial "Saving here keeps mode strict."
  run _egress_save_screen 1
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm"
}

@test "egress ring: a box's own off asks and writes nothing on a default answer" {
  # A box file turned off for a box that is not caged (none exists yet) has no
  # recreate to run, so the save asks here, and Enter means no.
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load main
  _EGE_MODE=off
  run _egress_save_screen 1 <<< ""
  assert_failure
  assert_output --partial "Turn it off? [y/N]"
  run test -e "$_EGE_FILE"
  assert_failure
  run _egress_save_screen 1 <<< "y"
  assert_success
  run _egress_section_canon "$_EGE_FILE"
  assert_output --partial "mode = off"
}

@test "egress ring: landing on off does not write a policy on a default answer" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_mode_step -1
  run echo "$_EGE_MODE"
  assert_output "off"
  # Enter, even from the typed form's done, never turns it off. Under live
  # enforcement the question is the global off confirmation of 6.6.
  run _egress_save_screen 1 <<< ""
  assert_failure
  assert_output --partial "Turn egress control off for every new box? [y/N]"
  refute_output --partial "Allowed"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm"
  # And nothing claims Saved before the answer.
  run _egress_save_screen 1 <<< "n"
  refute_output --partial "Saved"
  run _egress_save_screen 1 <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = npm"
}

@test "egress ring: an off save keeps the ticks the review showed" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_editor_load ""
  _egress_toggle pack:go
  _egress_host_add docs.rs
  _EGE_MODE=off
  run _egress_save_screen 1 <<< "y"
  assert_success
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = off
pack = go
pack = npm
allow = docs.rs"
}

@test "egress typed picker: q and end of input save nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run _egress_picker_text "" <<< $'npm\nq'
  assert_success
  # The closing line every screen prints after a cancel. No key is echoed
  # off a terminal, so it stands on the prompt's own line.
  run _plain "$output"
  assert_line "  >   ▸ Cancelled."
  refute_output --partial "saved."
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  _EGE_FILE=""
  # The end of input leaves as q does, with the same line under the prompt.
  run _egress_picker_text "" <<< $'npm'
  assert_success
  run _plain "$output"
  assert_line "  ▸ Cancelled."
  refute_output --partial "saved."
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "egress typed picker: the title is the editor's own for every box and for one box, with no word about how it is drawn" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run _egress_picker_text "" <<< "q"
  assert_success
  run _plain "$output"
  assert_line "  Cleat egress (what every box may reach)"
  refute_output --partial "typed"
  _EGE_FILE=""
  run _egress_picker_text main <<< "q"
  assert_success
  run _plain "$output"
  assert_line "  Cleat egress (what box main may reach)"
  refute_output --partial "typed"
}

@test "egress typed picker: a bad host is refused with its reason" {
  run _egress_picker_text "" <<< $'1.2.3.4\nq'
  assert_output --partial "An IP address is never allowed"
}

# ── The verbs (6.2) ──────────────────────────────────────────────────────────

@test "egress ui: an unknown flag is an error, not a box name" {
  run cmd_egress --frobnicate
  assert_failure
  assert_output --partial "Unknown flag"
}

@test "egress ui: an empty positional list does not trip set -u" {
  run bash -c 'set -euo pipefail; source "$1"; set -euo pipefail; cmd_egress status < /dev/null' _ "$CLI"
  assert_success
}

@test "egress allow: with no policy it writes mode strict with the entries" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run cmd_egress allow npm docs.rs
  assert_success
  assert_output --partial "the policy was off"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm
allow = docs.rs"
}

@test "egress deny: with no policy it writes nothing and exits 1" {
  run cmd_egress deny docs.rs
  assert_failure
  assert_output --partial "nothing to deny"
  [ ! -e "$CLEAT_GLOBAL_CONFIG" ] || return 1
}

@test "egress allow: an invalid argument writes nothing at all" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  run cmd_egress allow npm 'not a host'
  assert_failure
  [ ! -e "$CLEAT_GLOBAL_CONFIG" ] || return 1
}

@test "egress allow and deny take each other's names off the list" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  cmd_egress allow a.example >/dev/null
  cmd_egress deny a.example >/dev/null
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
deny = a.example"
  cmd_egress allow a.example >/dev/null
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
allow = a.example"
}

@test "egress deny: a pack the file never listed denies its hosts, and the core refuses" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress deny npm
  assert_success
  run _read_section_all_from_file "$CLEAT_GLOBAL_CONFIG" egress deny
  assert_output "registry.npmjs.org"
  run cmd_egress deny claude
  assert_failure
  run cmd_egress deny api.anthropic.com
  assert_failure
}

@test "egress ui: --inherit removes the per-box file and its pin and nothing else" {
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes" "$CLEAT_CONFIG_DIR/egress-pins"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  local cname
  cname="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nallow = extra.example\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$cname"
  printf '[pin]\n' > "$CLEAT_CONFIG_DIR/egress-pins/$cname"
  printf '[pin]\n' > "$CLEAT_CONFIG_DIR/egress-pins/global"
  run cmd_egress main --inherit < /dev/null
  assert_success
  [ ! -e "$CLEAT_CONFIG_DIR/egress-boxes/$cname" ] || { echo "file kept"; return 1; }
  [ ! -e "$CLEAT_CONFIG_DIR/egress-pins/$cname" ] || { echo "pin kept"; return 1; }
  [ -e "$CLEAT_CONFIG_DIR/egress-pins/global" ] || { echo "global pin removed"; return 1; }
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[egress]
mode = strict"
}

@test "egress ui: --inherit on a pipe refuses when removing the file widens the box" {
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  local cname
  cname="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = strict\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$cname"
  run cmd_egress main --inherit < /dev/null
  assert_failure
  assert_output --partial "would widen"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Run it again with --yes to answer yes."
  [ -e "$CLEAT_CONFIG_DIR/egress-boxes/$cname" ] || return 1
  run cmd_egress main --inherit --yes < /dev/null
  assert_success
  [ ! -e "$CLEAT_CONFIG_DIR/egress-boxes/$cname" ] || return 1
}

@test "egress ui: --inherit on a pipe refuses when a per-box deny kept a host out" {
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  local cname
  cname="$(container_name_for "$PROJECT" main)"
  printf '[egress]\ndeny = registry.npmjs.org\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$cname"
  run cmd_egress main --inherit < /dev/null
  assert_failure
}

@test "egress ui: --inherit on a pipe runs when removing the file narrows the box" {
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  local cname
  cname="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nallow = extra.example\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$cname"
  run cmd_egress main --inherit < /dev/null
  assert_success
}

@test "egress status: the browser residual row prints the session cap and the origin count" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  unset CLEAT_BROWSER_ORIGINS CLEAT_BROWSER_BRIDGE
  run cmd_egress status
  assert_output --partial "<= 30 per session, <= 2048 bytes, 19 listed origins"
  CLEAT_BROWSER_BRIDGE=always run cmd_egress status
  assert_output --partial "<= 30 per session, <= 8192 bytes"
}

@test "egress status: the browser residual row points at cleat browser origins" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  assert_output --partial "cleat browser origins"
}

@test "egress status: the clipboard is enumerated as an uncovered channel" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  run _plain "$output"
  assert_output --partial "    !  clipboard text the box copies is put on your host clipboard with no"
  assert_output --partial "                        prompt, <= 100 KB per copy"
  # The cap it names is the one the watcher enforces.
  _CLIP_MAX_PAYLOAD=51200
  run cmd_egress status
  assert_output --partial "prompt, <= 50 KB per copy"
  # And with no policy at all: the channels print in every state.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  assert_output --partial "text the box copies is put on your host clipboard"
}

@test "egress status: the auth mount is enumerated as an uncovered channel" {
  pin_host_linux
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  assert_output --partial "/home/coder/.cleat-auth"
  assert_output --partial "refresh token"
  # And with no policy at all: the channels print in every state.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  assert_output --partial "Not covered by egress policy"
  assert_output --partial "/home/coder/.cleat-auth"
}

@test "egress status: with enforcement off a saved policy says it is not enforced, in one line" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _EGRESS_ENFORCING=0
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress status
  assert_output --partial "Policy saved. Enforcement lands in a later release."
  # The line on the core pack was removed before the release (2026-12-02).
  refute_output --partial "validated against a real Claude Code session"
  assert_output --partial "pypi.org (shared)"
}

@test "egress status and list: with enforcement off the amber sentence has a blank line under it" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _EGRESS_ENFORCING=0
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  local out
  # The x keeps the blank lines at the end, which a command substitution drops.
  out="$(cmd_egress status 2>&1; printf x)"
  run _plain "$out"
  assert_output --partial $'Policy saved. Enforcement lands in a later release.\n\n'
  refute_output --partial $'\n\n\n'
  out="$(cmd_egress --list 2>&1; printf x)"
  run _plain "$out"
  assert_output --partial $'Policy saved. Enforcement lands in a later release.\n\nx'
  refute_output --partial $'\n\n\n'
}

@test "egress list: a box's list says which file set the mode" {
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  printf '[egress]\nmode = open\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$(container_name_for "$PROJECT" main)"
  run cmd_egress main --list
  assert_output --partial "Egress for box main"
  assert_output --partial "Mode:     open"
  assert_output --partial "own file"
}

# ── The second door: the Egress row in cleat config (6.8) ────────────────────

_ncaps() { echo "${#KNOWN_CAPS[@]}"; }

@test "egress ui: the config editor offers an egress row in global scope" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _box_scope=""
  _keys QUIT
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_output --partial "capabilities + resources + egress"
  assert_output --partial "Egress"
  assert_output --partial "off      new boxes reach your whole network"
}

@test "egress ui: the config editor never offers egress in project scope" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  local b
  for b in "" review; do
    _box_scope="$b"
    _keys QUIT
    run _config_picker_tui "$PROJECT/.cleat" project "$PROJECT"
    refute_output --partial "Egress"
    refute_output --partial "+ egress"
  done
}

@test "egress ui: a project cleat carrying an egress section prints the ignored note" {
  printf '[egress]\nmode = open\n' > "$PROJECT/.cleat"
  _box_scope=""
  _keys QUIT
  run _config_picker_tui "$PROJECT/.cleat" project "$PROJECT"
  # Whole at 80 columns, down to the verb it ends in.
  assert_output --partial "This file's [egress] section is ignored. The policy is global: cleat egress"
  run _config_picker_text "$PROJECT/.cleat" project "$PROJECT" <<< "q"
  assert_output --partial "This file's [egress] section is ignored"
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  run _config_picker_text "$PROJECT/.cleat" project "$PROJECT" <<< "q"
  refute_output --partial "is ignored"
}

@test "egress ui: turning egress on from the config editor writes mode strict and no other key" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  _keys $(_downs $(( $(_ncaps) + 2 ))) SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_success
  assert_output --partial "Egress control is on, with the Claude Code hosts and nothing else."
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict"
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git"
}

@test "egress ui: turning egress on from the config editor hands off to the egress flow" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _box_scope=""
  _egress_have_tty() { return 0; }
  _egress_picker_tui() { echo "EDITOR box=[$1] mode=[$2]"; _EGE_SAVED=1; }
  _keys $(_downs $(( $(_ncaps) + 2 ))) SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_output --partial "EDITOR box=[] mode=[]"
  refute_output --partial "[y/N]"
  refute_output --partial "Cancelled. Egress control is on"
}

@test "egress ui: cancelling the editor after the handoff leaves the core pack policy in place" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _box_scope=""
  _egress_have_tty() { return 0; }
  _egress_picker_tui() { _EGE_SAVED=0; }
  _keys $(_downs $(( $(_ncaps) + 2 ))) SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  # The editor says how it closed. The handoff's line does not say it again.
  assert_output --partial "  Egress control is on with the Claude Code hosts only."
  refute_output --partial "Cancelled. Egress control is on"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict"
}

@test "egress ui: clearing the config egress row opens the editor with the mode ring on off" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  _egress_have_tty() { return 0; }
  _egress_picker_tui() { echo "EDITOR box=[$1] mode=[$2]"; }
  _keys $(_downs $(( $(_ncaps) + 2 ))) SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_output --partial "Turning egress control off. Confirm on the next screen."
  assert_output --partial "EDITOR box=[] mode=[off]"
  # Off writes nothing itself.
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output "mode = strict
pack = npm"
}

@test "egress ui: an untouched config egress row hands off nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  _keys ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  refute_output --partial "Egress control is on"
  refute_output --partial "Turning egress control off"
}

@test "egress ui: an egress section that does not resolve cannot be flipped from the config row" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nallow = a.example\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  run _egress_config_row_state
  assert_output --partial "x|invalid"
  _keys $(_downs $(( $(_ncaps) + 2 ))) SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  refute_output --partial "Egress control is on"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[egress]
allow = a.example"
}

@test "egress ui: the config text picker prints the egress state and writes nothing" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  _box_scope=""
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" global "" <<< $'egress\nq'
  assert_success
  run grep -c "Egress: off (new boxes reach your whole network).  Turn it on: cleat egress" <<< "$output"
  assert_output "2"
  [ ! -e "$CLEAT_GLOBAL_CONFIG" ] || { cat "$CLEAT_GLOBAL_CONFIG"; return 1; }
}

@test "egress ui: the config text picker names a section that does not resolve in the row's own words" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nallow = a.example\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" global "" <<< $'q'
  assert_success
  assert_output --partial "Egress: invalid  [egress] does not resolve.  cleat egress status"
}

@test "egress ui: the config egress row renders the resolved counts" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = npm\npack = github\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_config_row_state
  assert_output "1|strict   11 hosts, 3 packs.  cleat egress edits the list"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_config_row_state
  assert_output "1|open     every TLS host allowed and every one logged"
}

# The drawn config editor loaded from the files as they stand, in a window of
# <rows> rows and 80 columns, with the colours a frame needs.
_config_loaded() {                       # <rows> <scope> <project>
  _box_scope=""
  _rows_of "$1" 80
  _ui_measure
  _ui_colours
  _config_load "$CLEAT_GLOBAL_CONFIG" "$2" "$3"
}

@test "egress ui: the config global block grows by exactly two physical lines" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  local without with
  _config_loaded 40 global ""
  _config_frame
  with="$_UI_N"
  _CFG_SHOW_EG=0
  _config_frame
  without="$_UI_N"
  assert_equal "$(( with - without ))" "2"
  # And the editor budgets exactly what the frame adds. It fits the frame to
  # the window by that number: with a line too many a window that holds the
  # whole frame would show one capability fewer.
  assert_equal "$_EGRESS_CONFIG_ROW_LINES" "$(( with - without ))"
  _config_loaded $(( with + 1 )) global ""
  _config_frame
  assert_equal "$_UI_N" "$with"
  assert_equal "$_CFG_PAGE" "$(_ncaps)"
}

@test "egress ui: the generate row carries the cursor below the egress row" {
  local n
  n="$(_ncaps)"
  mkdir -p "$CLEAT_CONFIG_DIR"
  _config_loaded 30 global "$PROJECT"
  _CFG_CUR=$(( n + 3 ))
  _config_frame
  run grep -c '▸' <<< "$_UI_F"
  assert_output "1"
  run grep '▸' <<< "$_UI_F"
  assert_output --partial "Also write these to this project's .cleat"
  _config_row_kind $(( n + 2 )) 1
  assert_equal "$_CFG_KIND" "egress"
  _config_row_kind $(( n + 3 )) 1
  assert_equal "$_CFG_KIND" "gen"
  _config_row_kind $(( n + 2 ))
  assert_equal "$_CFG_KIND" "gen"
}

@test "egress: two box names are too many arguments" {
  run cmd_egress one two
  assert_failure
  assert_output --partial "Too many arguments"
  run cmd_egress status one two
  assert_failure
  assert_output --partial "Too many arguments"
}

# ── The widening ledger (5.2) and its summary sub-line (6.7) ────────────────


@test "egress ui: a first launch with no recorded digest prints no widening sub-line" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = strict\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  assert_success
  refute_output --partial "since the last launch"
  run grep -c '^host ' "$(_egress_ledger_path "$cn")"
  refute_output "0"
}

@test "egress ui: a policy that widened since the last launch is named in the summary" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_summary_row "$cn" >/dev/null
  printf '[egress]\nmode = strict\nallow = docs.rs\nallow = crates.io\n' > "$CLEAT_GLOBAL_CONFIG"
  # Status names the hosts the summary only counts, and reading it spends nothing.
  run cmd_egress status main
  assert_success
  run _plain "$output"
  assert_output --partial "Added since this box last launched: crates.io, docs.rs"
  run _egress_summary_row "$cn"
  run _plain "$output"
  assert_output --partial "2 hosts added since the last launch.  cleat egress status"
  # The launch that showed it recorded it, so the next one is quiet.
  run _egress_summary_row "$cn"
  refute_output --partial "since the last launch"
}

@test "egress ui: a move to open since the last launch is named in the summary" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_summary_row "$cn" >/dev/null
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  run _plain "$output"
  assert_output --partial "mode widened to open since the last launch."
  refute_output --partial "added since"
  run _egress_summary_row "$cn"
  refute_output --partial "since the last launch"
}

@test "egress ui: a narrowing since the last launch is silent" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = open\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_summary_row "$cn" >/dev/null
  printf '[egress]\nmode = strict\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  refute_output --partial "since the last launch"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  refute_output --partial "since the last launch"
  run cmd_egress status main
  refute_output --partial "Added since"
}

@test "egress ui: the ledger is never written through a link" {
  local cn d
  cn="$(container_name_for "$PROJECT" main)"
  d="$(dirname "$(_egress_ledger_path "$cn")")"
  mkdir -p "$(dirname "$d")" "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$d"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  assert_success
  run ls -A "$TEST_TEMP/elsewhere"
  assert_output ""
  rm -f "$d"
  mkdir -p "$d"
  ln -s "$TEST_TEMP/elsewhere/target" "$d/resolved-digest"
  : > "$TEST_TEMP/elsewhere/target"
  _egress_ledger_read "$cn"
  [ "$_EGL_SET" = 0 ]
}

@test "egress ui: with no policy the summary reads off and records nothing" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  run _egress_summary_row "$cn"
  run _plain "$output"
  assert_output "  Egress:     off  ·  full network egress"
  [ ! -e "$(_egress_ledger_path "$cn")" ]
}

# ── cleat egress audit (7.1, 4.4a) ──────────────────────────────────────────

# A fetch seam answering by the Host header sent. OWN is the host's page,
# REF the probe origin's. FOREIGN_ANSWER is what the host returns for the
# foreign Host header. H2 is the version the h2 leg negotiates, or "fail".
_audit_stub() {
  OWN="${OWN:-200|1.1|93.184.215.14|nginx|1256|aaaaaaaaaaaa|Example Docs}"
  REF="${REF:-200|1.1|151.101.0.193|Varnish|5120|bbbbbbbbbbbb|Imgur: The magic of the Internet}"
  REFUSAL="421|1.1|93.184.215.14|nginx|0|d41d8cd98f00|"
  FOREIGN_ANSWER="${FOREIGN_ANSWER:-$REFUSAL}"
  H2="${H2:-2}"
  _egress_audit_have_curl() { return 0; }
  export AUDIT_LOG="$TEST_TEMP/audit.calls"
  : > "$AUDIT_LOG"
  _egress_audit_fetch() {
    echo "$1 $2 $3" >> "$AUDIT_LOG"
    local v=1.1
    if [ "$3" = h2 ]; then
      [ "$H2" = fail ] && return 1
      v="$H2"
    fi
    if [ "$1" = imgur.com ]; then printf '%s\n' "$REF"; return 0; fi
    [ -n "${OWN_FAILS:-}" ] && return 1
    case "$2" in
      imgur.com) printf '%s\n' "$FOREIGN_ANSWER" | awk -F'|' -v v="$v" 'BEGIN{OFS="|"} {$2=v; print}' ;;
      nonexistent.invalid) printf '%s\n' "$REFUSAL" ;;
      *) printf '%s\n' "$OWN" | awk -F'|' -v v="$v" 'BEGIN{OFS="|"} {$2=v; print}' ;;
    esac
  }
  _egress_audit_cert() { printf 'AB:CD:EF\ndocs.example.test\n*.example.test\nwww.example.test\n'; }
}

_seed_denial() {                         # <host>
  mkdir -p "$CLEAT_RUN_DIR/cleat-seed-1234/egress"
  printf '2026-09-26T00:00:00.000Z code=policy sub=- origin=box host=%s port=443 trunc=0\n' "$1" \
    > "$CLEAT_RUN_DIR/cleat-seed-1234/egress/denials.log"
}

@test "egress audit: the denial match is case and trailing dot blind and reads no link" {
  _seed_denial Exfil.Attacker.Example.
  run _egress_denial_origin exfil.attacker.example
  assert_output "box"
  run _egress_denial_origin other.example
  assert_output ""
  rm -f "$CLEAT_RUN_DIR/cleat-seed-1234/egress/denials.log"
  printf 'x host=exfil.attacker.example\n' > "$TEST_TEMP/elsewhere.log"
  ln -s "$TEST_TEMP/elsewhere.log" "$CLEAT_RUN_DIR/cleat-seed-1234/egress/denials.log"
  run _egress_denial_origin exfil.attacker.example
  assert_output ""
  run _egress_origin_gate exfil.attacker.example
  assert_success
}

@test "egress audit: with no host named it asks for one on a typed line, its label whole at two spaces" {
  # The label was held by no test: Host: in its place passed every one.
  _audit_stub
  run cmd_egress audit <<< "docs.example.test"
  assert_success
  run _plain "$output"
  assert_line --index 0 "  Host to audit: "
  assert_output --partial "Auditing docs.example.test"
}

@test "egress audit: a host that refuses a foreign Host header is contained" {
  _audit_stub
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_success
  assert_output --partial "Verdict:  contained"
  assert_output --partial "h1+h2"
  assert_output --partial "Printed, not saved"
  [ "$(grep -c 'docs.example.test imgur.com' "$AUDIT_LOG")" = 2 ]
  [ "$(grep -c 'docs.example.test www.example.test' "$AUDIT_LOG")" = 2 ]
  [ "$(grep -c 'docs.example.test nonexistent.invalid' "$AUDIT_LOG")" = 2 ]
}

@test "egress audit: a foreign origin's page on either protocol is shared" {
  _audit_stub
  FOREIGN_ANSWER="404|1.1|93.184.215.14|Varnish|5120|bbbbbbbbbbbb|Imgur: The magic of the Internet"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_success
  assert_output --partial "shared"
  assert_output --partial "another origin's page"
  refute_output --partial "Verdict:  contained"
}

@test "egress audit: the foreign title alone is enough, the status never is" {
  _audit_stub
  FOREIGN_ANSWER="500|1.1|93.184.215.14|x|77|cccccccccccc|Imgur: The magic of the Internet"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "shared"
  run _egress_audit_same_page "301|1.1|a|s|0|d41d8cd98f00|" "302|1.1|b|t|0|d41d8cd98f00|"
  assert_failure
  run _egress_audit_same_page "200|1.1|a|s|10|abc|" "200|1.1|b|t|10|abc|"
  assert_success
}

@test "egress audit: a stranger's page for a foreign Host needs a person" {
  _audit_stub
  FOREIGN_ANSWER="200|1.1|93.184.215.14|nginx|900|dddddddddddd|Welcome to someone else"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_success
  assert_output --partial "Verdict:  unaudited"
  assert_output --partial "needs a person"
}

@test "egress audit: an edge with no HTTP/2 is audited on h1 alone and says so" {
  _audit_stub
  H2=1.1
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "Verdict:  contained"
  assert_output --partial "h1 only, no h2 offered"
  [ "$(grep -c 'docs.example.test imgur.com' "$AUDIT_LOG")" = 1 ]
}

@test "egress audit: a failed HTTP/2 request is never contained" {
  _audit_stub
  H2=fail
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "Verdict:  unaudited"
  assert_output --partial "HTTP/2 request failed"
}

@test "egress audit: with no probe origin nothing can be called contained" {
  _audit_stub
  REF=" "
  _egress_audit_fetch_real="$(declare -f _egress_audit_fetch)"
  eval "_egress_stub_inner() ${_egress_audit_fetch_real#*\(\)}"
  _egress_audit_fetch() { [ "$1" = imgur.com ] && return 1; _egress_stub_inner "$@"; }
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "Verdict:  unaudited"
  assert_output --partial "did not answer"
}

@test "egress audit: an unreachable host exits 1" {
  _audit_stub
  OWN_FAILS=1
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_failure
  assert_output --partial "Could not reach docs.example.test"
}

@test "egress audit: a name that is not a host refuses before any dial" {
  _audit_stub
  local bad
  for bad in "https://docs.rs/" "10.0.0.1" "*.example.com" "docs.rs:443" ""; do
    run cmd_egress audit "$bad" < /dev/null
    assert_failure
  done
  run cat "$AUDIT_LOG"
  assert_output ""
  run cmd_egress audit one.example two.example < /dev/null
  output="$(_plain "$output")"
  assert_failure
  assert_output --partial "one host at a time"
}

@test "egress audit: an address the gateway refuses is named" {
  _audit_stub
  OWN="200|1.1|192.168.1.20|nginx|1256|aaaaaaaaaaaa|Example Docs"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "private or special: the gateway refuses to dial it"
  OWN="200|1.1|2606:4700::6810:85e5|cloudflare|1256|aaaaaaaaaaaa|Example Docs"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "IPv6: the gateway dials IPv4 only"
  local a
  # Every range the gateway refuses, at both edges, plus what it does not dial
  # at all: IPv6, and anything that is not four plain decimal octets.
  for a in 0.0.0.0 0.255.255.255 10.0.0.0 10.255.255.255 100.64.0.0 100.127.255.255 \
           127.0.0.1 169.254.169.254 172.16.0.0 172.31.255.255 192.0.0.1 192.0.2.10 \
           192.88.99.1 192.168.0.1 198.18.0.0 198.19.255.255 198.51.100.7 203.0.113.9 \
           224.0.0.1 239.255.255.255 240.0.0.1 255.255.255.255 ::ffff:10.0.0.1 ::FFFF:198.18.0.1 \
           ::1 fd00::1 2606:4700::1111 010.0.0.1 1.2.3 1.2.3.4.5 256.1.1.1 bogus ""; do
    run _egress_address_special "$a"
    assert_success
  done
  for a in 93.184.215.14 9.255.255.255 11.0.0.0 100.63.255.255 100.128.0.0 172.15.255.255 \
           172.32.0.0 192.0.1.255 192.0.3.0 192.88.98.255 192.169.0.0 198.17.255.255 198.20.0.0 \
           198.51.99.255 203.0.112.255 223.255.255.255 ::ffff:93.184.215.14 1.1.1.1; do
    run _egress_address_special "$a"
    assert_failure
  done
}

@test "egress audit: the neighbour is a certificate name that is neither the host nor a wildcard" {
  run _egress_audit_neighbour docs.example.test $'docs.example.test\n*.example.test\nwww.example.test'
  assert_output "www.example.test"
  run _egress_audit_neighbour docs.example.test $'docs.example.test\n*.example.test'
  assert_output ""
}

@test "egress audit: nothing is written to the policy" {
  _audit_stub
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  local before
  before="$(cat "$CLEAT_GLOBAL_CONFIG")"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_success
  [ "$(cat "$CLEAT_GLOBAL_CONFIG")" = "$before" ]
  [ ! -e "$_EGRESS_PINS_DIR/global" ] || false
}

@test "egress audit: certificate names are cut to host name characters before use" {
  mkdir -p "$TEST_TEMP/sslbin"
  cat > "$TEST_TEMP/sslbin/openssl" <<'SH'
#!/usr/bin/env bash
case "$1" in
  s_client) printf -- '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n' ;;
  x509)
    case " $* " in
      *" -fingerprint "*) printf 'sha256 Fingerprint=AB:CD\033[31m:EF\n' ;;
      *) printf 'DNS:good.example.test, DNS:bad\033]0;owned\007.example.test, DNS:*.example.test\n' ;;
    esac ;;
esac
SH
  chmod +x "$TEST_TEMP/sslbin/openssl"
  PATH="$TEST_TEMP/sslbin:$PATH" run _egress_audit_cert docs.example.test
  assert_success
  assert_output "AB:CD31:EF
good.example.test
*.example.test"
}

@test "egress audit: a machine with no curl is told so and nothing is dialled" {
  _audit_stub
  _egress_audit_have_curl() { return 1; }
  run cmd_egress audit docs.example.test < /dev/null
  assert_failure
  assert_output --partial "needs curl"
  run cat "$AUDIT_LOG"
  assert_output ""
}

@test "egress audit: a catalogue host prints the published class beside the verdict" {
  _audit_stub
  run cmd_egress audit github.com < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "The catalogue lists it as contained."
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  refute_output --partial "The catalogue lists it"
}

@test "egress audit: a stranger's page with no title still needs a person" {
  _audit_stub
  FOREIGN_ANSWER="200|1.1|93.184.215.14|AmazonS3|412|eeeeeeeeeeee|"
  run cmd_egress audit docs.example.test < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "Verdict:  unaudited"
  refute_output --partial "Verdict:  contained"
}

@test "egress audit: the probe origin is never audited against itself" {
  _audit_stub
  run cmd_egress audit imgur.com < /dev/null
  assert_failure
  assert_output --partial "cannot audit itself"
  run cat "$AUDIT_LOG"
  assert_output ""
}

@test "egress ui: a launch under off leaves no record for the next launch to widen from" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_summary_row "$cn" >/dev/null
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_summary_row "$cn" >/dev/null
  [ ! -e "$(_egress_ledger_path "$cn")" ]
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row "$cn"
  refute_output --partial "since the last launch"
}

@test "egress: --inherit drops a box file that does not parse, and stands alone" {
  local cn
  cn="$(container_name_for "$PROJECT" main)"
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = strict\nmode = open\n' > "$_EGRESS_BOXES_DIR/$cn"
  run cmd_egress main --inherit < /dev/null
  assert_failure
  assert_output --partial "does not parse"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Run it again with --yes to answer yes."
  [ -e "$_EGRESS_BOXES_DIR/$cn" ]
  run cmd_egress main --inherit --yes < /dev/null
  assert_success
  [ ! -e "$_EGRESS_BOXES_DIR/$cn" ]
  # A verb that reads never deletes on the side.
  printf '[egress]\nallow = docs.rs\n' > "$_EGRESS_BOXES_DIR/$cn"
  run cmd_egress status main --inherit < /dev/null
  assert_failure
  assert_output --partial "stands alone"
  [ -e "$_EGRESS_BOXES_DIR/$cn" ]
  run cmd_egress main --list --inherit < /dev/null
  assert_failure
  [ -e "$_EGRESS_BOXES_DIR/$cn" ]
  run cmd_egress --box= status < /dev/null
  assert_failure
  assert_output --partial "needs a box name"
}

@test "egress: allow under open says every host is allowed, and enable names what it kept" {
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress allow docs.rs < /dev/null
  output="$(_plain "$output")"
  assert_output --partial "Now open: every TLS host is allowed"
  refute_output --partial "port 443 only"
  printf '[egress]\nmode = off\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_config_enable
  assert_output --partial "the packs and hosts already saved"
  refute_output --partial "and nothing else"
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_config_enable
  assert_output --partial "and nothing else"
}

# ── Stage three: the verbs, the reason registry, truthful copy ──────────────

@test "egress ui: a verb flag given to another verb is an error" {
  local pair verb flag owner
  for pair in "status --refused log" "log --shim restart" "open --pull restart" "restart --always open" "why --refused log"; do
    set -- $pair
    verb="$1"; flag="$2"; owner="$3"
    run cmd_egress "$verb" "$flag"
    assert_failure
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "$flag belongs to cleat egress $owner."
  done
}

@test "egress ui: why and test need their argument and take at most a box after it" {
  run cmd_egress why
  assert_failure
  assert_output --partial "Which host or package?"
  run cmd_egress test
  assert_failure
  assert_output --partial "Which host?"
  run cmd_egress why github.com main extra
  assert_failure
  assert_output --partial "Too many arguments"
}

@test "egress ui: fix and tighten name what works today" {
  local v
  for v in fix tighten; do
    run cmd_egress "$v"
    assert_failure
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "cleat egress $v lands in a later release."
    assert_output --partial "cleat egress why <host>"
  done
}

@test "egress ui: the sni subcode list is closed at six and handshake flood is not one of them" {
  run bash -c 'set -f; set -- $1; echo $#' _ "$_EGRESS_SNI_SUBCODES"
  assert_output "6"
  [[ " $_EGRESS_SNI_SUBCODES " != *" handshake-flood "* ]] || fail "handshake-flood is listed as an sni subcode"
  [[ " $_EGRESS_REASON_CODES " == *" handshake-flood "* ]] || fail "handshake-flood is not a reason code"
  # Exactly the three security codes, and no other code is one.
  local c
  # One run per code: a command negated with ! never stops a test, so a loop
  # of them would check only the last code.
  local c n=0
  for c in $_EGRESS_REASON_CODES; do
    run _egress_log_is_security_code "$c"
    case "$c" in
      sni|handshake-flood|address) assert_success ;;
      *) assert_failure ;;
    esac
    n=$((n + 1))
  done
  assert_equal "$n" 7
}

@test "egress ui: a reason code a newer gateway sends prints as itself" {
  run _egress_reason_text "future-code"
  assert_output "future-code"
  run _egress_reason_text $'bad\033[31mcode'
  refute_output --partial $'\033'
  # sni and gateway name no command. gateway says it is not a denial.
  run _egress_reason_text sni
  refute_output --partial "cleat "
  run _egress_reason_text gateway
  assert_output --partial "This is not a policy denial."
}

@test "egress ui: with enforcement live no surface says it lands later" {
  trap - DEBUG
  _EGRESS_ENFORCING=1
  _egress_editor_engine() { _EGE_ENGINE=desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  local out=""
  out+="$(cmd_egress status 2>&1)"
  out+="$(cmd_egress --list 2>&1)"
  out+="$(_egress_help 2>&1)"
  out+="$(cmd_help 2>&1)"
  _rows_of 40
  _egress_editor_load ""
  _egress_measure
  _egress_toggle pack:npm
  out+="$(_egress_save_screen 1 2>&1)"
  out+="$(_egress_draw 0 2>&1)"
  _EGE_MODE=open
  out+="$(_egress_pane_text mode 2>&1)"
  _egress_editor_load main
  _EGE_MODE=open
  out+="$(_egress_pane_text mode 2>&1)"
  out+="$(_egress_config_enable 2>&1)"
  out+="$(cmd_egress allow npm 2>&1)"
  run printf '%s' "$out"
  refute_output --partial "lands with enforcement"
  refute_output --partial "land with enforcement"
  refute_output --partial "Enforcement lands"
  refute_output --partial "not enforced yet"
  refute_output --partial "Nothing is filtered today"
  refute_output --partial "nothing is filtered yet"
  # The line on the core pack was removed before the release (2026-12-02).
  refute_output --partial "validated against a real Claude Code session"
  # The write verb ran and printed its summary.
  assert_output --partial "Now strict, "
}

@test "egress status and list: with enforcement live no two blank lines stand together" {
  _EGRESS_ENFORCING=1
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  local out
  # The x keeps the blank lines at the end, which a command substitution drops.
  out="$(cmd_egress status 2>&1; printf x)"
  run printf '%s' "$out"
  assert_output --partial "Not covered by egress policy"
  refute_output --partial $'\n\n\n'
  out="$(cmd_egress --list 2>&1; printf x)"
  run printf '%s' "$out"
  assert_output --partial "pypi.org"
  refute_output --partial $'\n\n\n'
}

@test "egress require: the editor still opens on a refused engine" {
  # Policy is portable: a user may write one here to run elsewhere. Only a
  # launch refuses, and the editor says so on its engine line.
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf engine-linux; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  _rows_of 40
  _egress_editor_load ""
  _egress_measure
  run _egress_draw 0
  assert_success
  run _plain "$output"
  assert_output --partial "! A caged box will not start on this engine: Docker Engine"
  run _egress_save_screen 1
  assert_success
  run _plain "$output"
  assert_output --partial "    Saved. Boxes on this machine will refuse to start until you switch engine"$'\n'"    or run cleat egress off. Validated:"
  # A validated engine needs no line, and the list gets the row back.
  _egress_engine_kind() { printf desktop-macos; }
  _egress_editor_load ""
  _egress_measure
  run _plain "$(_egress_draw 0)"
  refute_output --partial "A caged box will not start"
  refute_output --partial "Docker is not running"
  assert_equal "$_EG_E" 0
}

# ── cleat egress status (9.3) ───────────────────────────────────────────────

# A caged box, running, with a healthy gateway, as status reads it: its
# inspect fields, the gateway's admin answers and its ps status line.
status_caged() {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$PROJECT"
  CN="$(container_name_for "$PROJECT" main)"
  egress_box_names
  use_gw_admin_stub
  # The box mounts the project it was made for, a folder that is there: a
  # push refuses a workspace this host cannot find.
  F_WS="${F_WS-$PROJECT}" caged_box
  container_exists() { return 0; }
  is_running() { return 0; }
  mock_docker_inspect_field "$GW" '{{.RestartCount}}|{{.State.OOMKilled}}|{{.Config.Image}}' "0|false|$_GATEWAY_IMAGE"
  mock_docker_inspect_field "$GW" '{{.RestartCount}}|{{.State.OOMKilled}}' "3|true"
  mock_docker_ps_filter "Up 4 hours (healthy)" "name=^${GW}$"
  mock_gw_admin counts "ok counts 1284 3"
  mock_gw_admin path_ok "ok path_ok true"
  mkdir -p "$DOCKER_MOCK_DIR/gwadmin"
}
plain_status() { run cmd_egress status; run _plain "$output"; }

@test "egress status: a caged box shows its gateway, relay, policy and counters" {
  status_caged
  plain_status
  assert_output --partial "● Gateway healthy       $GW   up 4 hours   0 restarts"
  assert_output --partial "● Shim listening        127.0.0.1:3128 inside the box   last seen 3s ago"
  assert_output --partial "Mode:      strict  ·  live, read from the gateway"
  assert_output --partial "Box:       $CN   network=none  cap-drop=NET_RAW  verified"
  assert_output --partial "Socket:    $VOL   /run/cleat-egress/proxy.sock   ro in box"
  assert_output --partial "Session:   1,284 allowed · 3 denied    cleat egress log"
  assert_output --partial "Not covered by egress policy"
  assert_output --partial "run on the host, outside this"
  # Read host-side only: never a command in the box.
  run grep -c "^docker exec $CN\b\|^docker exec -[a-z]* [^ ]* $CN " "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress status: status counts hosts from the resolved set and not from a literal" {
  status_caged
  _egress_resolve "$CN"
  local n
  n="$(printf '%s\n' "$_EG_HOSTS" | grep -c .)"
  plain_status
  assert_output --partial "Allowed:   $n hosts, port 443 only"
  printf '[egress]\nmode = strict\npack = pypi\nallow = docs.example.test\n' > "$CLEAT_GLOBAL_CONFIG"
  plain_status
  assert_output --partial "Allowed:   $(( n + 1 )) hosts, port 443 only"
  assert_output --partial "Hosts:     docs.example.test"
}

@test "egress status: the allowed count comes from the counters and not from the log" {
  status_caged
  mock_gw_admin counts "ok counts 7 0"
  mkdir -p "$DOCKER_MOCK_DIR/cp/$GW"
  printf '2026-09-26T10:00:00Z code=policy sub=- origin=box host=x.example port=443 trunc=0\n' > "$DOCKER_MOCK_DIR/cp/$GW/denials.log"
  plain_status
  assert_output --partial "Session:   7 allowed · 0 denied"
}

@test "egress status: a gateway enforcing a stale policy names reload and never rm" {
  status_caged
  mock_gw_admin policy-digest "ok policy-digest v1:0000000000000000"
  plain_status
  assert_output --partial "The gateway enforces a different policy: cleat egress reload"
  refute_output --partial "cleat rm"
}

@test "egress status: each gateway state has its own row, and every anomaly says it is not a policy denial" {
  status_caged
  gw_row() { run _egress_status_gateway_row "$CN" "$GW" "$1"; run _plain "$output"; }
  gw_row missing
  assert_output --partial "✖ Gateway missing       no gateway container for this box"
  assert_output --partial "This is not a policy denial."
  assert_output --partial "Fix:  cleat egress restart"
  gw_row displaced
  assert_output --partial "✖ Gateway displaced"
  assert_output --partial "This is not a policy denial."
  gw_row stopped
  assert_output --partial "✖ Gateway stopped       exited, 3 restarts, out of memory"
  assert_output --partial "This is not a policy denial."
  assert_output --partial "should not run out of memory"
  is_running() { return 1; }
  gw_row stopped
  assert_output --partial "○ Gateway stopped       its box is stopped too"
  assert_output --partial "Fix:  cleat start"
  gw_row orphaned
  assert_output --partial "! Gateway orphaned"
  assert_output --partial "Not a policy denial."
  # A gateway from an older pin says so and names the one remedy.
  is_running() { return 0; }
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  caged_box
  mock_docker_inspect_field "$GW" '{{.RestartCount}}|{{.State.OOMKilled}}|{{.Config.Image}}' "0|false|ghcr.io/cleatdev/cleat-gw@sha256:old"
  gw_row healthy
  assert_output --partial "superseded by this cleat: cleat egress restart"
}

@test "egress status: status on a box with no policy names both ways to turn it on" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  plain_status
  assert_output --partial "○ Egress control is off for this box"
  assert_output --partial "Turn it on:   cleat egress      the editor"
  assert_output --partial "cleat config      the Egress row"
}

@test "egress status: status on a box with no policy runs no engine probe" {
  _EGRESS_ENFORCING=1
  mkdir -p "$CLEAT_CONFIG_DIR"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_info_probe() { echo probed >> "$TEST_TEMP/probed"; }
  _egress_version_probe() { echo probed >> "$TEST_TEMP/probed"; }
  run cmd_egress status
  assert_success
  [ ! -e "$TEST_TEMP/probed" ]
  run grep -c "^docker info" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress status: the hooks escape prints a claim void row in status" {
  status_caged
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HOOKS=1 caged_box
  plain_status
  assert_output --partial "! The claim is void for this box   CLEAT_EGRESS_ALLOW_HOOKS=1 was set at create time"
  assert_output --partial "Drop the flag and recreate to restore it:  cleat rm && cleat"
  # With the box's own egress file, the recreate goes through a launch.
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nallow = docs.example.test\n' > "$_EGRESS_BOXES_DIR/$CN"
  plain_status
  assert_output --partial "Drop the flag and recreate to restore it:  cleat start on a terminal, then accept the recreate"
}

@test "egress status: a box without the hooks escape prints no claim void row" {
  status_caged
  plain_status
  refute_output --partial "claim is void"
  refute_output --partial "Claim cannot be verified"
}

@test "egress status: status on a box created under an older gateway spec says the claim cannot be verified" {
  status_caged
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HOOKS=1 caged_box
  _GATEWAY_SPEC_VERSION=$(( _GATEWAY_SPEC_VERSION + 1 ))
  plain_status
  assert_output --partial "! Claim cannot be verified    this box was created by an older cleat"
  refute_output --partial "claim is void"
}

@test "egress status: open mode status never uses the word allowlist and names the log, not a boundary" {
  status_caged
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  mock_gw_admin policy-digest "ok policy-digest $(current_digest)"
  plain_status
  assert_output --partial "! Open egress: every TLS host is allowed and every destination is logged."
  assert_output --partial "This is a log, not a boundary."
  refute_output --partial "allowlist"
}

@test "egress status: status exits 0 on a refused engine, with the gateway down and with Docker down" {
  status_caged
  _egress_engine_kind() { printf engine-linux; }
  plain_status
  assert_success
  assert_output --partial "✖ Egress control is not available on Docker Engine on Linux (rootful)"
  assert_output --partial "cleat egress off"
  refute_output --partial "Gateway healthy"
  _egress_engine_kind() { printf desktop-macos; }
  container_exists() { [ "$1" != "$GW" ]; }
  plain_status
  assert_success
  assert_output --partial "✖ Gateway missing"
  _daemon_up() { return 1; }
  plain_status
  assert_success
  assert_output --partial "○ Docker is not running, so the gateway cannot be asked."
}

@test "egress status: a label with no policy, and a policy with no label, name their remedies" {
  status_caged
  rm -f "$CLEAT_GLOBAL_CONFIG"
  plain_status
  assert_output --partial "✖ Box main was created under an egress policy that no longer resolves."
  assert_output --partial "Fix:  cleat egress off"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  plain_status
  assert_output --partial "✖ This box was created without egress control"
  assert_output --partial "cleat rm && cleat"
  container_exists() { return 1; }
  plain_status
  assert_output --partial "○ No box yet. Its gateway is created with it on the next launch."
}

@test "egress status: a volume holding a third name is flagged, a silent gateway is not" {
  status_caged
  plain_status
  refute_output --partial "holds something besides"
  printf 'denials.log\nproxy.sock\npolicy.json\n' > "$DOCKER_MOCK_DIR/gwadmin/manifest"
  plain_status
  assert_output --partial "! The socket volume holds something besides the socket and the denial log."
  : > "$DOCKER_MOCK_DIR/gwadmin/manifest"
  plain_status
  refute_output --partial "holds something besides"
}

@test "egress status: the cleat status egress row reads off with no policy and runs no probe" {
  _EGRESS_ENFORCING=1
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _egress_info_probe() { echo probed >> "$TEST_TEMP/probed"; }
  run _egress_status_summary_row "cleat-proj-00000000"
  run _plain "$output"
  assert_output "  Egress:    off  ·  full network egress"
  [ ! -e "$TEST_TEMP/probed" ]
  run grep -c "^docker" "$DOCKER_CALLS"
  assert_output "0"
  # cleat status itself carries the row.
  run cmd_status "$PROJECT"
  run _plain "$output"
  assert_output --partial "Egress:    off  ·  full network egress"
  [ ! -e "$TEST_TEMP/probed" ]
}

@test "egress status: the cleat status egress row says an open box is a log, not a boundary" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_status_summary_row "cleat-proj-00000000"
  run _plain "$output"
  assert_output --partial "open  ·  every TLS host allowed and logged, a log, not a boundary"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_status_summary_row "cleat-proj-00000000"
  run _plain "$output"
  assert_output "  Egress:    strict  ·  5 hosts, 1 pack"
  # A policy that does not parse leaves the status screen standing.
  printf '[egress]\nmode = strict\ndeny =\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_status_summary_row "cleat-proj-00000000"
  assert_success
  run _plain "$output"
  assert_output --partial "the policy does not parse"
}

@test "egress status: the cleat status egress row names a gateway that is not serving" {
  status_caged
  container_exists() { [ "$1" != "$GW" ]; }
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "! gateway missing. This is not a policy denial."
}

@test "egress status: the cleat status egress row names a relay only behind a healthy gateway" {
  status_caged
  # Heard three seconds ago: nothing to say.
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  refute_output --partial "shim"
  # At the staleness bound it is still heard from.
  mock_gw_admin last_shim_seen "ok last_shim_seen $_EGRESS_SHIM_STALE"
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  refute_output --partial "shim"
  # Past it, behind a healthy gateway: the silent failure.
  mock_gw_admin last_shim_seen "ok last_shim_seen $(( _EGRESS_SHIM_STALE + 1 ))"
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "! shim not listening (not a denial)  cleat egress restart --shim"
  # Under the Egress row it fits an 80 column terminal without wrapping.
  run awk 'length($0) > 80' <<<"$output"
  assert_output ""
  # Never heard by this gateway is a gateway that has just started, as the
  # gate reads it. No answer is no reading. The row stays quiet for both.
  mock_gw_admin last_shim_seen "ok last_shim_seen -1"
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "Egress:"
  refute_output --partial "shim"
  mock_gw_admin last_shim_seen "err no answer"
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "Egress:"
  refute_output --partial "shim"
  # A gateway fault gets the gateway's line alone, never the relay's as well.
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  mock_gw_admin path_ok "ok path_ok false"
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "! gateway displaced. This is not a policy denial."
  refute_output --partial "shim"
}

# ── cleat egress why, log and test (6.2, 9.3) ───────────────────────────────

# A caged box with a gateway whose denial log holds <rows>, as docker cp copies
# it out, with a saved mark at the start of the log.
why_box() {                              # <rows>
  status_caged
  mkdir -p "$DOCKER_MOCK_DIR/cp/$GW" "$CLEAT_RUN_DIR/$CN/egress"
  printf '%b' "${1:-}" > "$DOCKER_MOCK_DIR/cp/$GW/denials.log"
  printf '1:0\n' > "$CLEAT_RUN_DIR/$CN/egress/denials-mark"
  mock_gw_admin log-state "ok log-state 1 0"
}
plain() { run _plain "$output"; }

@test "egress why: an argument the host validator rejects is read as a package name" {
  why_box
  run cmd_egress why left-pad
  assert_success
  plain
  assert_output --partial "? left-pad is not a hostname, so this reads as a package name."
  assert_output --partial "npm    registry.npmjs.org"
  refute_output --partial "Denied"
  refute_output --partial "Allowed"
}

@test "egress why: a name that is both a host and a package prints both answers" {
  why_box
  run cmd_egress why zope.interface
  assert_success
  plain
  assert_output --partial "✖ Denied   zope.interface:443"
  assert_output --partial "? zope.interface is also a package name."
  # A host the catalogue ships is a host only.
  run cmd_egress why download.docker.com
  plain
  refute_output --partial "package name"
}

@test "egress why: the package answer reads the denial window and dials nothing" {
  why_box '2026-09-26T10:00:00Z code=policy sub=- origin=box host=registry.npmjs.org port=443 trunc=0\n'
  local real
  real="$(declare -f _egress_denials_window)"
  eval "${real/_egress_denials_window/_egress_denials_window_real}"
  _egress_denials_window() { echo x >> "$TEST_TEMP/windows"; _egress_denials_window_real "$@"; }
  mkdir -p "$TEST_TEMP/bin"
  printf '#!/bin/sh\necho dialled >> "%s/dialled"\n' "$TEST_TEMP" > "$TEST_TEMP/bin/curl"
  chmod +x "$TEST_TEMP/bin/curl"
  PATH="$TEST_TEMP/bin:$PATH" run cmd_egress why left-pad
  assert_success
  plain
  assert_output --partial "1 denials this session"
  run wc -l < "$TEST_TEMP/windows"
  [ "$(printf '%s' "$output" | tr -d ' ')" = 1 ]
  [ ! -e "$TEST_TEMP/dialled" ]
  run grep -c "^docker run" "$DOCKER_CALLS"
  assert_output "0"
  # The installer with denials sorts first.
  run cmd_egress why left-pad
  plain
  run bash -c 'printf "%s\n" "$1" | grep -m1 -E "^    [a-z]+ +[a-z]"' _ "$output"
  assert_output --partial "npm"
}

@test "egress why: an allowed host names its pack, and the core pack is always on" {
  why_box
  run cmd_egress why pypi.org
  plain
  assert_output --partial "v Allowed  pypi.org:443"
  assert_output --partial "via pack  pypi   2 hosts, shared"
  run cmd_egress why api.anthropic.com
  plain
  assert_output --partial "via the core pack claude, always on"
}

@test "egress why: a host in a shared pack gives the command under a caution" {
  why_box
  run cmd_egress why deb.debian.org
  plain
  assert_output --partial "! Allowing apt-debian lets the box reach any tenant behind that terminator"
  assert_output --partial "Allow anyway:     cleat egress allow apt-debian"
  run cmd_egress why github.com
  plain
  assert_output --partial "Allow it:         cleat egress allow github"
  refute_output --partial "Allow anyway"
}

@test "egress why: port 80 is never allowable" {
  why_box
  run cmd_egress why deb.debian.org:80
  plain
  assert_output --partial "✖ Denied   deb.debian.org:80"
  assert_output --partial "Cleat never allows port 80 in any mode."
  assert_output --partial "apt reaches the same mirror over https"
  refute_output --partial "cleat egress allow"
  run cmd_egress why example.test:8443
  plain
  assert_output --partial "Only port 443 is allowed, in every mode."
}

@test "egress why: a refused handshake is never offered as an allow" {
  why_box '2026-09-26T10:00:05Z code=sni sub=sni-mismatch origin=box host=paste.example port=443 trunc=0\n2026-09-26T10:00:06Z code=address sub=- origin=box host=metadata.example port=443 trunc=0\n'
  run cmd_egress why paste.example
  plain
  assert_output --partial "✖ Refused  paste.example:443"
  assert_output --partial "not a policy denial"
  assert_output --partial "Your policy did not cause this."
  assert_output --partial "cleat egress log --refused"
  refute_output --partial "cleat egress allow paste.example"
  refute_output --partial "Allow it:"
  refute_output --partial "Allow anyway:"
  run cmd_egress why metadata.example
  plain
  assert_output --partial "private, loopback or link-local"
  refute_output --partial "cleat egress allow metadata.example"
  refute_output --partial "Allow it:"
}

@test "egress why: an unreachable host never claims the name resolved" {
  # The gateway writes one upstream row for a name that did not resolve and
  # for one whose addresses did not answer, so the words cover both.
  why_box '2026-09-26T10:00:02Z code=upstream sub=- origin=box host=api.anthropic.com port=443 trunc=0\n'
  run cmd_egress why api.anthropic.com
  assert_success
  plain
  assert_output --partial "! Unreachable api.anthropic.com:443   allowed, but the name did not resolve, or none of its addresses from the last 60 seconds answered. Not a policy denial."
  refute_output --partial "allowed, resolved within"
}

@test "egress why: works with the gateway stopped and with Docker down" {
  why_box '2026-09-26T10:00:00Z code=policy sub=- origin=box host=x.example port=443 trunc=0\n'
  container_exists() { [ "$1" != "$GW" ]; }
  run cmd_egress why x.example
  assert_success
  plain
  assert_output --partial "✖ Denied   x.example:443"
  assert_output --partial "The gateway is not serving right now (missing). This is not a policy denial."
  # A row at four spaces, amber from its mark to its end (T15 of round T).
  run cmd_egress why x.example
  assert_output --partial "$(printf '    %b! The gateway is not serving right now (missing). This is not a policy denial.  %b' "$AMBER" "$BOLD")"
  _daemon_up() { return 1; }
  run cmd_egress why x.example
  assert_success
  plain
  assert_output --partial "✖ Denied   x.example:443"
  refute_output --partial "Seen "
}

@test "egress log: an sni row is worded by its subcode" {
  why_box '2026-09-26T10:00:01Z code=sni sub=sni-mismatch origin=box host=a.example port=443 trunc=0\n2026-09-26T10:00:02Z code=sni sub=no-clienthello origin=box host=b.example port=443 trunc=0\n2026-09-26T10:00:03Z code=sni sub=handshake-timeout origin=box host=c.example port=443 trunc=0\n2026-09-26T10:00:04Z code=sni sub=no-sni origin=box host=d.example port=443 trunc=0\n2026-09-26T10:00:05Z code=sni sub=bad-clienthello origin=box host=e.example port=443 trunc=0\n2026-09-26T10:00:06Z code=sni sub=later-subcode origin=box host=f.example port=443 trunc=0\n'
  run cmd_egress log --refused
  assert_success
  plain
  assert_output --partial "x refused   a.example:443   sni sni-mismatch   the TLS handshake asked for a different name than the tunnel. A security event, not a policy denial"
  assert_output --partial "x refused   b.example:443   sni no-clienthello   the client closed the tunnel before its TLS hello, so no name was checked. Not a policy denial"
  assert_output --partial "x refused   c.example:443   sni handshake-timeout   the client went quiet before its TLS hello, so no name was checked. Not a policy denial"
  assert_output --partial "x refused   d.example:443   sni no-sni   the TLS hello named no host, so there was no name to check. Not a policy denial"
  assert_output --partial "x refused   e.example:443   sni bad-clienthello   what the client sent was not a TLS hello, so no name was checked. Not a policy denial"
  # A subcode a newer gateway sends keeps the row and the code's own words.
  assert_output --partial "x refused   f.example:443   sni later-subcode   the TLS handshake asked for a different name than the tunnel."
}

@test "egress log: --refused shows the three security codes and no policy rows" {
  why_box '2026-09-26T10:00:00Z code=policy sub=- origin=box host=a.example port=443 trunc=0\n2026-09-26T10:00:01Z code=port sub=- origin=box host=b.example port=80 trunc=0\n2026-09-26T10:00:02Z code=sni sub=sni-mismatch origin=box host=c.example port=443 trunc=0\n2026-09-26T10:00:03Z code=handshake-flood sub=- origin=box host=d.example port=443 trunc=0\n2026-09-26T10:00:04Z code=address sub=- origin=box host=e.example port=443 trunc=0\n'
  mkdir -p "$DOCKER_MOCK_DIR/logs"
  printf '2026-09-26T10:00:00Z allow host=pypi.org port=443 trunc=0\n' > "$DOCKER_MOCK_DIR/logs/$GW"
  run cmd_egress log --refused
  assert_success
  plain
  assert_output --partial "x refused   c.example:443   sni sni-mismatch"
  assert_output --partial "x refused   d.example:443   handshake-flood"
  assert_output --partial "x refused   e.example:443   address"
  refute_output --partial "a.example"
  refute_output --partial "b.example"
  refute_output --partial "allowed"
}

@test "egress log: plain log shows allowed and denied rows in time order" {
  why_box '2026-09-26T10:00:02Z code=policy sub=- origin=box host=a.example port=443 trunc=0\n2026-09-26T10:00:04Z code=port sub=- origin=box host=b.example port=80 trunc=1\n'
  mkdir -p "$DOCKER_MOCK_DIR/logs"
  printf '2026-09-26T10:00:03Z allow host=pypi.org port=443 trunc=0\n2026-09-26T10:00:01Z allow host=api.anthropic.com port=443 trunc=0\n' > "$DOCKER_MOCK_DIR/logs/$GW"
  run cmd_egress log
  assert_success
  plain
  run bash -c 'printf "%s\n" "$1" | grep -E "^  2026" | awk "{print \$1, \$3, \$4}"' _ "$output"
  assert_output "2026-09-26T10:00:01Z allowed api.anthropic.com:443
2026-09-26T10:00:02Z denied a.example:443
2026-09-26T10:00:03Z allowed pypi.org:443
2026-09-26T10:00:04Z denied b.example:80"
  run cmd_egress log
  plain
  assert_output --partial "b.example:80   not port 443, which is never allowed in any mode   (cut or altered)"
  assert_output --partial "4 rows."
}

@test "egress log: works with the gateway stopped" {
  why_box '2026-09-26T10:00:02Z code=policy sub=- origin=box host=a.example port=443 trunc=0\n'
  is_running() { [ "$1" = "$CN" ]; }
  run cmd_egress log
  assert_success
  plain
  assert_output --partial "x denied    a.example:443"
}

@test "egress log: a down daemon is a daemon error, and a missing gateway says so" {
  why_box
  _daemon_up() { return 1; }
  run cmd_egress log
  assert_failure
  plain
  assert_output --partial "Docker is not running, so the gateway's log cannot be read."
  refute_output --partial "Egress refused"
  _daemon_up() { return 0; }
  container_exists() { [ "$1" != "$GW" ]; }
  run cmd_egress log
  assert_failure
  plain
  assert_output --partial "✖ Gateway missing"
  # No policy and no label: nothing is logged, and that is not an error.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  run cmd_egress log
  assert_success
  plain
  assert_output --partial "Egress control is off for box main, so nothing is logged."
}

@test "egress log: an allowed connection is never written to the shared volume" {
  # An allow is the gateway's stdout. A line shaped like one in the denial
  # copy is not a denial row, and nothing renders it as one.
  why_box '2026-09-26T10:00:00Z allow host=pypi.org port=443 trunc=0\n'
  _egress_denials_copy "$CN"
  run _egress_denials_rows "$CLEAT_RUN_DIR/$CN/egress/denials.log" 0
  assert_output ""
}

@test "egress test: asks the gateway matcher and prints the pack beside the verdict" {
  why_box
  mock_gw_admin match "ok match allow"
  run cmd_egress test pypi.org
  assert_success
  plain
  assert_output --partial "v allow   pypi.org:443   the gateway's matcher, box main"
  assert_output --partial "via pack pypi (shared)"
  run grep -c "^docker exec $GW /usr/local/bin/gw-admin match pypi.org" "$DOCKER_CALLS"
  assert_output "1"
  mock_gw_admin match "ok match deny policy"
  run cmd_egress test github.com
  assert_failure
  plain
  assert_output --partial "✖ deny    github.com:443"
  assert_output --partial "Allow it:  cleat egress allow github"
}

@test "egress test: a denied host that is its pack's own tick is fixed by its name, never by the pack" {
  # Allowing npm never adds the yarn registry, so naming the pack as the fix
  # sent the user to a command that changes nothing.
  why_box
  mock_gw_admin match "ok match deny policy"
  run cmd_egress test registry.yarnpkg.com
  assert_failure
  plain
  assert_output --partial "Allow it:  cleat egress allow registry.yarnpkg.com"
}

@test "egress test: an invalid host refuses before any admin call" {
  why_box
  : > "$DOCKER_CALLS"
  run cmd_egress test 'bad_host!'
  assert_failure
  run grep -c "gw-admin" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress test: a gateway that is not healthy says it is not a policy denial" {
  why_box
  container_exists() { [ "$1" != "$GW" ]; }
  run cmd_egress test pypi.org
  assert_failure
  plain
  assert_output --partial "This is not a policy denial."
  run grep -c "gw-admin match" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress test: a saved allow the gateway denies names reload" {
  why_box
  mock_gw_admin match "ok match deny policy"
  run cmd_egress test pypi.org
  assert_failure
  plain
  assert_output --partial "The saved policy says allow. The gateway enforces a different policy:  cleat egress reload"
}

@test "egress test: off says every host is reachable and exits 0" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress test pypi.org
  assert_success
  plain
  assert_output --partial "every host is reachable and nothing checks it"
}

@test "egress save: under enforcement the final line names what the save does" {
  status_caged
  _egress_editor_engine() { _EGE_ENGINE=desktop-macos; }
  # A running caged box: the global save reaches it now.
  mock_docker_ps_filter "$CN" "label=sh.cleat.egress-hash"
  _egress_editor_load ""
  # A change to the file that leaves the resolved policy as the gateway has it.
  _egress_host_add pypi.org
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "Applied to $CN: its gateway reloaded."
  assert_output --partial "Applies immediately. No restart, no rebuild."
  # No box running: the next box takes it.
  mock_docker_ps_filter "" "label=sh.cleat.egress-hash"
  _egress_editor_load ""
  _egress_host_add files.pythonhosted.org
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "Applies to the next box you start."
  refute_output --partial "recreates"
  refute_output --partial "Enforcement lands"
}

@test "egress save: a first global policy names every box that will refuse" {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  _egress_editor_engine() { _EGE_ENGINE=desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf 'cleat-a-11111111\ncleat-b-22222222\ncleat-c-33333333\ncleat-gw-0123456789ab\n' > "$DOCKER_MOCK_DIR/ps_a_output"
  local fmt='{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}HASH{{end}}{{end}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}|{{index .Config.Labels "sh.cleat.box"}}|{{.Config.Image}}|{{range .Mounts}}{{if ne .Destination "/workspace"}}{{.Source}}{{"\n"}}{{end}}{{end}}'
  mock_docker_inspect_field cleat-a-11111111 "$fmt" "||/work/a|main|cleat|$CLEAT_RUN_DIR/cleat-a-11111111/home\n"
  # A named box's row names that box, whatever box this verb is for.
  mock_docker_inspect_field cleat-b-22222222 "$fmt" "||/work/b|api|cleat|$CLEAT_RUN_DIR/cleat-b-22222222/home\n"
  # A box already caged, and a gateway, are not in the list.
  mock_docker_inspect_field cleat-c-33333333 "$fmt" "|HASH|/work/c|main|cleat|$CLEAT_RUN_DIR/cleat-c-33333333/home\n"
  mock_docker_inspect_field cleat-gw-0123456789ab "$fmt" "ROLE=gateway||||ghcr.io/cleatdev/cleat-gw@sha256:1111|$CLEAT_RUN_DIR/cleat-gw-0123456789ab/home\n"
  _egress_editor_load ""
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "2 boxes were created without egress control. Each refuses to start"
  assert_output --partial "cleat-a-11111111   cleat rm && cleat   /work/a"
  assert_output --partial "cleat-b-22222222   cleat rm api && cleat start api   /work/b"
  refute_output --partial "cleat-c-33333333"
  refute_output --partial "cleat-gw-0123456789ab"
  refute_output --partial "Applies"
}

@test "egress save: the refusing boxes note marks each running box and counts them" {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'cleat-a-11111111\ncleat-b-22222222\ncleat-c-33333333\n' > "$DOCKER_MOCK_DIR/ps_a_output"
  local fmt='{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}HASH{{end}}{{end}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}|{{index .Config.Labels "sh.cleat.box"}}|{{.Config.Image}}|{{range .Mounts}}{{if ne .Destination "/workspace"}}{{.Source}}{{"\n"}}{{end}}{{end}}'
  mock_docker_inspect_field cleat-a-11111111 "$fmt" "||/work/a|main|cleat|$CLEAT_RUN_DIR/cleat-a-11111111/home\n"
  mock_docker_inspect_field cleat-b-22222222 "$fmt" "||/work/b|main|cleat|$CLEAT_RUN_DIR/cleat-b-22222222/home\n"
  mock_docker_inspect_field cleat-c-33333333 "$fmt" "||/work/c|main|cleat|$CLEAT_RUN_DIR/cleat-c-33333333/home\n"
  # Two of the three still run: the policy reaches neither until it stops.
  # A running box that is not in the list is not counted.
  printf 'cleat-a-11111111\ncleat-b-22222222\ncleat-z-99999999\n' > "$DOCKER_MOCK_DIR/ps_output"
  : > "$DOCKER_CALLS"
  run _egress_refusing_boxes_note
  run _plain "$output"
  assert_output --partial "3 boxes were created without egress control. Each refuses to start"
  assert_output --partial "cleat-a-11111111   cleat rm && cleat   /work/a   running"
  assert_output --partial "cleat-b-22222222   cleat rm && cleat   /work/b   running"
  assert_output --partial "cleat-c-33333333   cleat rm && cleat   /work/c"
  refute_output --partial "/work/c   running"
  assert_output --partial "2 of them are running. Each keeps its full network until it stops."
  assert_output --partial "A session already open in one is not caged."
  # The running boxes are read in one docker call, not one a box.
  run grep -cF "docker ps --filter name=^cleat- " "$DOCKER_CALLS"
  assert_output "1"
  run grep -cF 'name=^cleat-a-11111111$' "$DOCKER_CALLS"
  assert_output "0"
  # One of them. A name that only begins like a listed one is not a match.
  printf 'cleat-b-22222222\ncleat-a-11111111-old\n' > "$DOCKER_MOCK_DIR/ps_output"
  run _egress_refusing_boxes_note
  run _plain "$output"
  assert_output --partial "/work/b   running"
  refute_output --partial "/work/a   running"
  assert_output --partial "One of them is running, so it keeps its full network until it stops."
  assert_output --partial "A session already open in it is not caged."
  # None running: every one of them refuses before it reaches anything.
  : > "$DOCKER_MOCK_DIR/ps_output"
  run _egress_refusing_boxes_note
  run _plain "$output"
  assert_output --partial "3 boxes were created without egress control. Each refuses to start"
  refute_output --partial "running"
  refute_output --partial "keeps its full network"
  refute_output --partial "not caged"
}

@test "egress save: the boxes another config directory made are neither named nor printed" {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'cleat-a-11111111\ncleat-o-22222222\ncleat-h-33333333\ncleat-m-44444444\n' > "$DOCKER_MOCK_DIR/ps_a_output"
  : > "$DOCKER_MOCK_DIR/ps_output"
  local fmt='{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}HASH{{end}}{{end}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}|{{index .Config.Labels "sh.cleat.box"}}|{{.Config.Image}}|{{range .Mounts}}{{if ne .Destination "/workspace"}}{{.Source}}{{"\n"}}{{end}}{{end}}'
  local other="$TEST_TEMP/other-xdg/cleat/run"
  mock_docker_inspect_field cleat-a-11111111 "$fmt" "||/work/a|main|cleat|$CLEAT_RUN_DIR/cleat-a-11111111/home\n$CLEAT_RUN_DIR/cleat-a-11111111/auth\n"
  # Made under another XDG_CONFIG_HOME: its run directory is that config's.
  mock_docker_inspect_field cleat-o-22222222 "$fmt" "||/work/private-o|main|cleat|$other/cleat-o-22222222/home\n$other/cleat-o-22222222/auth\n"
  # Docker Desktop reports every source under /host_mnt, or some of them.
  mock_docker_inspect_field cleat-h-33333333 "$fmt" "||/host_mnt/work/h|main|cleat|/host_mnt$CLEAT_RUN_DIR/cleat-h-33333333/home\n/host_mnt$CLEAT_RUN_DIR/cleat-h-33333333/auth\n"
  mock_docker_inspect_field cleat-m-44444444 "$fmt" "||/work/m|main|cleat|$HOME/.gitconfig\n/host_mnt$CLEAT_RUN_DIR/cleat-m-44444444/home\n"
  run _egress_refusing_boxes_note
  run _plain "$output"
  assert_output --partial "3 boxes were created without egress control. Each refuses to start"
  assert_output --partial "cleat-a-11111111   cleat rm && cleat   /work/a"
  assert_output --partial "cleat-h-33333333   cleat rm && cleat   /work/h"
  assert_output --partial "cleat-m-44444444   cleat rm && cleat   /work/m"
  refute_output --partial "cleat-o-22222222"
  refute_output --partial "private-o"
  # The same rule for the boxes made under a policy that egress off lists. A
  # run directory whose name only begins like the box's is not its own.
  fmt='{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}|{{range .Mounts}}{{if ne .Destination "/workspace"}}{{.Source}}{{"\n"}}{{end}}{{end}}'
  mock_docker_ps_filter "$(printf 'cleat-b-55555555\ncleat-p-66666666\ncleat-q-77777777\ncleat-x-88888888')" "name=^cleat-" "label=sh.cleat.egress-hash"
  mock_docker_inspect_field cleat-b-55555555 "$fmt" "|/work/b|/host_mnt$CLEAT_RUN_DIR/cleat-b-55555555/home\n"
  mock_docker_inspect_field cleat-p-66666666 "$fmt" "|/work/private-p|$other/cleat-p-66666666/home\n"
  mock_docker_inspect_field cleat-q-77777777 "$fmt" "|/work/q|$CLEAT_RUN_DIR/cleat-q-77777777-old/home\n"
  mock_docker_inspect_field cleat-x-88888888 "$fmt" "|/work/x|/etc/hosts\n$CLEAT_RUN_DIR/cleat-x-88888888/auth\n"
  run _egress_caged_boxes
  assert_output "cleat-b-55555555 strict /work/b
cleat-x-88888888 strict /work/x"
}

@test "egress save: a box save to a running box made without egress control says it keeps its network" {
  status_caged
  _egress_editor_engine() { _EGE_ENGINE=desktop-macos; }
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  _egress_editor_load main
  _egress_host_add pypi.org
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "was created without egress control and refuses to start until"
  assert_output --partial "It is running, so it keeps its full network until it stops."
  assert_output --partial "A session already open in it is not caged."
  # Stopped, it has no network to keep.
  is_running() { return 1; }
  _egress_editor_load main
  _egress_host_add files.pythonhosted.org
  run _egress_save_screen 1
  run _plain "$output"
  assert_output --partial "was created without egress control and refuses to start until"
  refute_output --partial "keeps its full network"
}

@test "egress ui: --inherit names a box made without egress control that the policy now reaches" {
  status_caged
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  mkdir -p "$_EGRESS_BOXES_DIR"
  # Stopped, it refuses to start and has no network to keep.
  is_running() { return 1; }
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$CN"
  run cmd_egress main --inherit < /dev/null
  assert_success
  run _plain "$output"
  assert_output --partial "Box main was created without egress control and refuses to start until"
  refute_output --partial "keeps its full network"
  # A file that does not parse, dropped, says the same of a running box.
  is_running() { return 0; }
  printf '[egress]\nmode = strict\nmode = open\n' > "$_EGRESS_BOXES_DIR/$CN"
  run cmd_egress main --inherit --yes < /dev/null
  assert_success
  run _plain "$output"
  assert_output --partial "does not parse"
  assert_output --partial "Box main was created without egress control and refuses to start until"
  assert_output --partial "It is running, so it keeps its full network until it stops."
  # A global policy that is off puts no box under a policy.
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nallow = docs.rs\n' > "$_EGRESS_BOXES_DIR/$CN"
  run cmd_egress main --inherit --yes < /dev/null
  assert_success
  run _plain "$output"
  refute_output --partial "created without egress control"
  # A caged box takes the policy at its reload instead.
  printf '[egress]\nmode = strict\npack = pypi\n' > "$CLEAT_GLOBAL_CONFIG"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  caged_box
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$CN"
  run cmd_egress main --inherit < /dev/null
  assert_success
  run _plain "$output"
  refute_output --partial "created without egress control"
  refute_output --partial "keeps its full network"
}

@test "egress writer: a policy write refuses a box with the ssh capability and names the way out" {
  _EGRESS_ENFORCING=1
  mkdir -p "$CLEAT_CONFIG_DIR" "$PROJECT"
  cd "$PROJECT"
  printf '[caps]\nssh\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_egress allow docs.example.test
  assert_failure
  run _plain "$output"
  assert_output --partial "Egress control cannot be saved while the ssh capability is on."
  assert_output --partial "ssh mounts your SSH agent"
  assert_output --partial "It is on in your global config. Turn it off:  cleat config --disable ssh"
  # Nothing was written.
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output ""
  # No policy result, no refusal: a deny that leaves egress off is fine.
  _EGRESS_ENFORCING=0
  run cmd_egress allow docs.example.test
  assert_success
}

@test "egress ring: open in the box editor writes the session marker and not the per-box file" {
  status_caged
  _egress_on_terminal() { return 0; }
  mock_docker_inspect_field "$CN" '{{if .State.Running}}{{.State.StartedAt}}{{end}}' "2026-09-28T09:00:00Z"
  # The reload itself is the apply-mode tests'. Here: what the ring writes.
  _egress_apply_mode() { echo "apply $1 $2" >> "$TEST_TEMP/applied"; return 0; }
  _egress_editor_load main
  _EGE_MODE=open
  run _egress_save_screen 0 <<< $'y\ny'
  run _plain "$output"
  assert_output --partial "Open for this session only. See below."
  assert_output --partial "! Open egress, this session only"
  [ -f "$_EGRESS_BOXES_DIR/$CN.session" ]
  run cat "$TEST_TEMP/applied"
  assert_output "apply $CN open"
  # With no edits there is no file of its own to write, and none is made.
  run test -e "$_EGRESS_BOXES_DIR/$CN"
  assert_failure
  # With an edit, the file keeps the mode it had and never says open.
  rm -f "${_EGRESS_BOXES_DIR:?}/${CN:?}.session" "${TEST_TEMP:?}/applied"
  _egress_editor_load main
  _egress_host_add extra.example.com
  _EGE_MODE=open
  run _egress_save_screen 0 <<< $'y\ny'
  run cat "$_EGRESS_BOXES_DIR/$CN"
  assert_output "[egress]
allow = extra.example.com"
}

@test "egress ring: done in the typed editor never answers the recreate or the open for you" {
  status_caged
  _egress_on_terminal() { return 0; }
  cmd_run() { echo "cmd_run" >> "$DOCKER_CALLS"; }
  _egress_editor_load main
  _EGE_MODE=off
  # The typed editor's done passes 1: that answers Save and nothing else.
  run _egress_save_screen 1 <<< ""
  run _plain "$output"
  assert_output --partial "This recreates the box. See below."
  assert_output --partial "Turn egress control off and recreate the box? [y/N]"
  assert_output --partial "Not changed."
  run grep -cE "^docker rm|^cmd_run" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress ui: the hooks escape prints claim void in the launch summary row" {
  # 9.3: a box created under the hooks escape carries hooks=1 in its create
  # hash, and every surface that names the claim says it is void.
  mock_egress_caged_launch
  CN=cleat-proj-12345678
  egress_box_names
  F_HOOKS=1 caged_box
  ACTIVE_CAPS=(hooks)
  run _egress_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "Egress:     strict, claim void  ·  5 hosts, 1 pack"
  assert_output --partial "              ! hooks runs your host commands with box-supplied stdin"
  # The same box made without the escape: the claim stands.
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  caged_box
  ACTIVE_CAPS=()
  run _egress_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "Egress:     strict  ·  5 hosts, 1 pack"
  refute_output --partial "claim void"
  refute_output --partial "! hooks"
}

# ── The session-end egress report (9.5) ─────────────────────────────────────

# A caged box whose gateway's denial log holds <rows>, and the log-state the
# gateway answers now.
report_box() {                           # <rows> [state]
  status_caged
  mkdir -p "$DOCKER_MOCK_DIR/cp/$GW"
  printf '%b' "${1:-}" > "$DOCKER_MOCK_DIR/cp/$GW/denials.log"
  mock_gw_admin log-state "ok log-state ${2:-1 0}"
}
deny_row() { printf '2026-09-28T14:31:0%sZ code=%s sub=%s origin=box host=%s port=%s trunc=0\\n' "$1" "$2" "${4:--}" "$3" "${5:-443}"; }

@test "egress report: the session end report reads only the bytes appended during the session" {
  local before
  before="$(deny_row 1 policy old1.example)$(deny_row 2 policy old2.example)"
  report_box "$before$(deny_row 3 policy sentry.io)"
  local off
  off="$(printf '%b' "$before" | wc -c | tr -d ' ')"
  run _maybe_report_egress_denials "$CN" 1 "$off"
  assert_success
  run _plain "$output"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  assert_output --partial "sentry.io"
  refute_output --partial "old1.example"
  refute_output --partial "old2.example"
}

@test "egress report: the session end report shows at most three denied hosts and counts the rest" {
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)$(deny_row 3 policy sentry.io)$(deny_row 4 policy four.example)$(deny_row 5 policy five.example)$(deny_row 6 policy sentry.io)"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  # Five distinct hosts, counted here, never read from the log.
  assert_output --partial "! 5 destinations were denied by egress policy this session"
  assert_output --regexp "registry\.npmjs\.org, registry\.yarnpkg\.com +pack npm   contained"
  assert_output --regexp "sentry\.io +no pack      unaudited"
  refute_output --partial "four.example"
  assert_output --partial "      and 2 more"
  assert_output --partial "cleat egress log     every denial with timestamps"
  # fix is a later release: no remedy names a verb that does not exist.
  refute_output --partial "cleat egress fix"
}

@test "egress report: a refused handshake is reported separately and is never offered as a fix" {
  report_box "$(deny_row 7 sni raw.pastebin.example sni-mismatch)$(deny_row 8 policy sentry.io)"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  assert_output --partial "✖ 1 connection was refused because the handshake did not match the tunnel"
  assert_output --regexp "raw\.pastebin\.example +14:31:07"
  assert_output --partial "Your policy did not cause this.       cleat egress log --refused"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  # The refused host is never in the policy list and never beside allow.
  run bash -c 'printf "%s\n" "$1" | sed -n "/destination/,\$p"' _ "$(_plain "$output")"
  refute_output --partial "raw.pastebin.example"
  # The block of the refusals offers no allow. The policy block below names
  # cleat egress allow <host> for the host no pack carries, never this one.
  run _maybe_report_egress_denials "$CN" 1 0
  run bash -c 'printf "%s\n" "$1" | sed -n "1,/destination/p"' _ "$(_plain "$output")"
  refute_output --partial "allow"
  # Anything but sni is the gateway's own checks.
  report_box "$(deny_row 1 address internal.example)$(deny_row 2 sni a.example sni-mismatch)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "✖ 2 connections were refused by the gateway's own checks, not your policy"
  refute_output --partial "destination"
}

@test "egress report: a denied host no pack carries is told where it may come from and how to allow it" {
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy mcp.example.dev)"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  # The amber block keeps every line it had, the three lines come under the
  # line that names the log, after a blank line.
  assert_output --partial "! 2 destinations were denied by egress policy this session
      registry.npmjs.org                           pack npm   contained
      mcp.example.dev                              no pack      unaudited

    cleat egress log     every denial with timestamps

    cleat egress allow <host>   lets one of them through
    A host you never asked for can be an MCP server of your Claude config.
    Claude Code calls each at every start."
  run awk 'length($0) > 78' <<< "$(_plain "$output")"
  assert_output ""
  # Bold command, dim words.
  local esc
  esc="$(printf '\033')"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_line "    ${esc}[1mcleat egress allow <host>${esc}[0m   ${esc}[2mlets one of them through${esc}[0m"
  assert_line "    ${esc}[2mA host you never asked for can be an MCP server of your Claude config.${esc}[0m"
  assert_line "    ${esc}[2mClaude Code calls each at every start.${esc}[0m"
  # With a host of the tools denied too, the log line is the tools' block's
  # to name: the three lines stand under the rows, after a blank line.
  report_box "$(deny_row 1 policy mcp.example.dev)$(deny_row 2 policy downloads.claude.ai)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "      mcp.example.dev                              no pack      unaudited

    cleat egress allow <host>   lets one of them through"
  assert_output --partial "Claude Code calls each at every start.

  ▸ 1 destination the tools in the box call by themselves was denied"
}

@test "egress report: the lines on an unlisted host stay away when every denied host has a pack or only the tools were denied" {
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 2 destinations were denied by egress policy this session"
  refute_output --partial "cleat egress allow"
  refute_output --partial "MCP server"
  report_box "$(deny_row 1 policy downloads.claude.ai)$(deny_row 2 policy cafe.github.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "destinations the tools in the box call by themselves were denied"
  refute_output --partial "cleat egress allow"
  refute_output --partial "MCP server"
  # Refusals on a port name no host.
  report_box "$(deny_row 1 port a.example - 80)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  refute_output --partial "MCP server"
}

@test "egress report: the lines on an unlisted host count a host hidden under and N more" {
  # Three hosts with a pack fill the rows. The one no pack carries is fourth.
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)$(deny_row 3 policy api.github.com)$(deny_row 4 policy mcp.example.dev)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "      and 1 more"
  refute_output --partial "mcp.example.dev"
  assert_output --partial "    cleat egress allow <host>   lets one of them through"
  assert_output --partial "A host you never asked for can be an MCP server of your Claude config."
  # A hidden host whose name was cut has no pack either.
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)$(deny_row 3 policy api.github.com)"'2026-09-28T14:31:09Z code=policy sub=- origin=box host=cut.example port=443 trunc=1\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "      and 1 more"
  assert_output --partial "    cleat egress allow <host>   lets one of them through"
  # Four hosts with a pack, one of them hidden: no lines.
  report_box "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)$(deny_row 3 policy api.github.com)$(deny_row 4 policy github.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "      and 1 more"
  refute_output --partial "cleat egress allow"
}

@test "egress report: the hosts under and N more are looked at for the lines on an unlisted host up to a bound" {
  # A box can have the gateway deny thousands of distinct hosts. Each one
  # past the shown rows cost a lookup in bash (4 seconds for 11,000 under
  # bash 3.2), so at most 200 of them are looked at. The counts stay exact.
  # Every host has a pack but one. Every lookup is counted.
  local rows="" i
  _egress_host_pack() {
    echo x >> "$TEST_TEMP/lookups"
    if [ "$1" = "$UNLISTED" ]; then return 0; fi
    printf 'npm'
  }
  i=1
  while [ "$i" -le 300 ]; do rows="$rows$(deny_row 1 policy "h$i.example")"; i=$((i + 1)); done
  # The unlisted host is the 250th: beyond the bound, so the three lines on
  # an unlisted host are not printed. That is the price of the bound.
  UNLISTED=h250.example
  : > "$TEST_TEMP/lookups"
  report_box "$rows"
  _maybe_report_egress_denials "$CN" 1 0 > "$TEST_TEMP/out"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "! 300 destinations were denied by egress policy this session"
  assert_output --partial "      and 297 more"
  refute_output --partial "cleat egress allow <host>"
  # Three for the shown rows, 200 for the hosts under and N more.
  run wc -l < "$TEST_TEMP/lookups"
  assert_output --regexp '^ *203$'
  # The 150th is inside the bound: the lines are there.
  UNLISTED=h150.example
  : > "$TEST_TEMP/lookups"
  _maybe_report_egress_denials "$CN" 1 0 > "$TEST_TEMP/out"
  run _plain "$(cat "$TEST_TEMP/out")"
  assert_output --partial "    cleat egress allow <host>   lets one of them through"
  run wc -l < "$TEST_TEMP/lookups"
  assert_output --regexp '^ *150$'
}

@test "egress report: a host the policy denies by name is never told it was not asked for" {
  # The policy of the session, resolved after the box is set up: the report
  # reads what the launch resolved.
  _deny_report() {                       # <rows> <global policy> [box policy]
    report_box "$1"
    printf '%b' "$2" > "$CLEAT_GLOBAL_CONFIG"
    rm -f "$_EGRESS_BOXES_DIR/$CN"
    if [ -n "${3:-}" ]; then mkdir -p "$_EGRESS_BOXES_DIR"; printf '%b' "$3" > "$_EGRESS_BOXES_DIR/$CN"; fi
    _egress_resolve "$CN"
  }
  _deny_report "$(deny_row 1 policy tracker.example.dev)" '[egress]\nmode = open\ndeny = tracker.example.dev\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --regexp "tracker\.example\.dev +no pack      unaudited"
  refute_output --partial "cleat egress allow"
  refute_output --partial "MCP server"
  # Hidden under and N more, the same.
  _deny_report "$(deny_row 1 policy registry.npmjs.org)$(deny_row 2 policy registry.yarnpkg.com)$(deny_row 3 policy api.github.com)$(deny_row 4 policy tracker.example.dev)" '[egress]\nmode = open\ndeny = tracker.example.dev\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "      and 1 more"
  refute_output --partial "cleat egress allow"
  # A box's own file denies by name too.
  _deny_report "$(deny_row 1 policy box.example.dev)" '[egress]\nmode = open\n' '[egress]\ndeny = box.example.dev\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "box.example.dev"
  refute_output --partial "cleat egress allow"
  # Beside a host nobody named, the lines stand.
  _deny_report "$(deny_row 1 policy box.example.dev)$(deny_row 2 policy mcp.example.dev)" '[egress]\nmode = open\n' '[egress]\ndeny = box.example.dev\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "    cleat egress allow <host>   lets one of them through"
}

@test "egress report: port refusals are counted on their own line" {
  report_box "$(deny_row 1 port a.example - 80)$(deny_row 2 port b.example - 22)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 2 connections on a port other than 443 were refused this session"
  report_box "$(deny_row 1 policy sentry.io)$(deny_row 2 port a.example - 80)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  assert_output --partial "      1 connection on a port other than 443 was refused."
}

@test "egress report: a truncated host is never looked up and says so" {
  report_box '2026-09-28T14:31:01Z code=policy sub=- origin=box host=registry.npmjs.org port=443 trunc=1\n'
  _egress_host_pack() { echo "looked up" >> "$TEST_TEMP/lookups"; }
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --regexp "registry\.npmjs\.org \(truncated\) +no pack"
  [ ! -f "$TEST_TEMP/lookups" ]
}

# ── The calls the tools in the box make by themselves (T2-1) ──
# Claude Code calls downloads.claude.ai and raw.githubusercontent.com at every
# start of its screen and the GitHub CLI sends cafe.github.com its usage. A
# session nobody asked anything of ended on an amber denial report of them.

@test "egress report: only the hosts the tools call by themselves give no amber line and a block of their own" {
  report_box "$(deny_row 1 policy downloads.claude.ai)$(deny_row 2 policy raw.githubusercontent.com)$(deny_row 3 policy downloads.claude.ai)$(deny_row 4 policy cafe.github.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  refute_output --partial "!"
  refute_output --partial "denied by egress policy"
  assert_output --partial "▸ 3 destinations the tools in the box call by themselves were denied"
  assert_output --regexp "      downloads\.claude\.ai +Claude Code at start"
  assert_output --regexp "      raw\.githubusercontent\.com +Claude Code at start"
  assert_output --regexp "      cafe\.github\.com +GitHub CLI usage report"
  assert_output --partial "      Expected in every session. If you needed one: cleat egress log"
  refute_output --partial "every denial with timestamps"
  # Not a warning: no amber byte anywhere in what it prints.
  run _maybe_report_egress_denials "$CN" 1 0
  refute_output --partial "$(printf '%b' "$AMBER")"
}

@test "egress report: no line of the block of the tools is wider than 78 columns with the longest host in it" {
  report_box "$(deny_row 1 policy raw.githubusercontent.com)$(deny_row 2 policy downloads.claude.ai)$(deny_row 3 policy cafe.github.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "raw.githubusercontent.com"
  assert_output --partial "Expected in every session."
  # The one glyph of the block that is more than a byte counts as one column.
  run bash -c 'printf "%s\n" "$1" | sed "s/▸/>/g" | LC_ALL=C awk "length > 78 { n++ } END { print n + 0 }"' _ "$output"
  assert_output "0"
}

@test "egress report: one host the tools call by themselves is named in the singular" {
  report_box "$(deny_row 1 policy raw.githubusercontent.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "▸ 1 destination the tools in the box call by themselves was denied"
  refute_output --partial "destinations"
}

@test "egress report: with other hosts denied the amber line counts only those and the log is named once" {
  report_box "$(deny_row 1 policy downloads.claude.ai)$(deny_row 2 policy sentry.io)$(deny_row 3 policy raw.githubusercontent.com)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  assert_output --regexp "sentry\.io +no pack      unaudited"
  assert_output --partial "▸ 2 destinations the tools in the box call by themselves were denied"
  # The listed hosts are no rows of the amber block.
  run bash -c 'printf "%s\n" "$1" | sed -n "/denied by egress policy/,/call by themselves/p"' _ "$output"
  refute_output --partial "downloads.claude.ai"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  run grep -c "cleat egress log" <<< "$output"
  assert_output "1"
}

@test "egress report: more other hosts than the cap count the others alone" {
  report_box "$(deny_row 1 policy downloads.claude.ai)$(deny_row 2 policy a.example)$(deny_row 3 policy b.example)$(deny_row 4 policy cafe.github.com)$(deny_row 5 policy c.example)$(deny_row 6 policy d.example)$(deny_row 7 policy e.example)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 5 destinations were denied by egress policy this session"
  assert_output --partial "      and 2 more"
  refute_output --partial "d.example"
  assert_output --partial "▸ 2 destinations the tools in the box call by themselves were denied"
}

@test "egress report: a host is of the list only by its whole name and never on a truncated row" {
  # A name that only ends or only starts with a listed one stays amber.
  report_box "$(deny_row 1 policy evil-downloads.claude.ai)$(deny_row 2 policy x.raw.githubusercontent.com)$(deny_row 3 policy cafe.github.com.evil.example)$(deny_row 4 policy downloads.claude.ai.example)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 4 destinations were denied by egress policy this session"
  refute_output --partial "call by themselves"
  # A truncated row of a listed name stays amber, as today.
  report_box '2026-09-28T14:31:01Z code=policy sub=- origin=box host=downloads.claude.ai port=443 trunc=1\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  assert_output --regexp "downloads\.claude\.ai \(truncated\) +no pack"
  refute_output --partial "call by themselves"
  # A name with a byte the gateway never writes reads as truncated too.
  report_box '2026-09-28T14:31:01Z code=policy sub=- origin=box host=Downloads.claude.ai port=443 trunc=0\n'
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 1 destination was denied by egress policy this session"
  refute_output --partial "call by themselves"
}

@test "egress report: a refused handshake to a listed host is still the red block" {
  report_box "$(deny_row 1 sni downloads.claude.ai sni-mismatch)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "✖ 1 connection was refused because the handshake did not match the tunnel"
  assert_output --regexp "downloads\.claude\.ai +14:31:01"
  refute_output --partial "call by themselves"
}

@test "egress report: port refusals beside the hosts the tools call keep their own amber line" {
  report_box "$(deny_row 1 port a.example - 80)$(deny_row 2 policy downloads.claude.ai)"
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_output --partial "! 1 connection on a port other than 443 was refused this session"
  refute_output --partial "denied by egress policy"
  assert_output --partial "▸ 1 destination the tools in the box call by themselves was denied"
  run grep -c "cleat egress log" <<< "$output"
  assert_output "1"
}

@test "egress report: a silent relay is named at session end behind a healthy gateway only" {
  report_box ""
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  # Nothing was denied. The relay still leads the report.
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  assert_output --partial "! Shim not listening  the in-box relay has not been heard from"
  assert_output --partial "If requests fail, they fail before they reach the policy."
  assert_output --partial "This is not a policy denial."
  assert_output --partial "Fix:  cleat egress restart --shim"
  # A missed heartbeat is all it knows, so it never says requests failed.
  refute_output --partial "Requests fail"
  # A relay heard lately: nothing.
  mock_gw_admin last_shim_seen "ok last_shim_seen 12"
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  # At the staleness bound it is still heard from.
  mock_gw_admin last_shim_seen "ok last_shim_seen $_EGRESS_SHIM_STALE"
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  # A gateway that has not heard the relay since it started (an on-failure
  # restart mid-session) is not a dead relay. Nor is no answer.
  mock_gw_admin last_shim_seen "ok last_shim_seen -1"
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  mock_gw_admin last_shim_seen "err no answer"
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  # A gateway that is not serving is not the relay's fault: its own row
  # speaks then (the next test), never the relay's lines.
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  mock_gw_admin path_ok "ok path_ok false"
  run _maybe_report_egress_relay "$CN"
  refute_output --partial "Shim not listening"
  # Nor is a box that stopped, or a daemon that went away with it.
  mock_gw_admin path_ok "ok path_ok true"
  is_running() { [ "$1" != "$CN" ]; }
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  container_exists() { return 1; }
  is_running() { return 1; }
  run _maybe_report_egress_relay "$CN"
  assert_output ""
}

@test "egress report: a gateway stopped, missing or displaced at the end of a session prints its own row of status" {
  report_box ""
  # Stopped under a running box: the row of cleat egress status, word for word.
  is_running() { [ "$1" != "$GW" ]; }
  run _maybe_report_egress_relay "$CN"
  assert_success
  run _plain "$output"
  assert_line --index 0 "  ✖ Gateway stopped       exited, 3 restarts, out of memory"
  assert_line --index 1 "    The box has no egress at all right now. This is not a policy denial."
  assert_line --index 2 "    Fix:  cleat egress restart      Report this: it should not run out of memory."
  refute_output --partial "Shim not listening"
  # A blank line above it, as above the relay's lines.
  run _maybe_report_egress_relay "$CN"
  assert_equal "${output:0:1}" $'\n'
  # Missing: no gateway container for a box that is still there.
  is_running() { return 0; }
  container_exists() { [ "$1" != "$GW" ]; }
  run _maybe_report_egress_relay "$CN"
  run _plain "$output"
  assert_line --index 0 "  ✖ Gateway missing       no gateway container for this box"
  assert_line --index 2 "    Fix:  cleat egress restart"
  # Displaced: the socket is another gateway's.
  container_exists() { return 0; }
  mock_gw_admin path_ok "ok path_ok false"
  run _maybe_report_egress_relay "$CN"
  run _plain "$output"
  assert_line --index 0 "  ✖ Gateway displaced     socket taken by another gateway (path_ok false)"
  assert_line --index 2 "    Fix:  cleat egress restart"
  # The session end report leads with it.
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  assert_line --index 0 "  ✖ Gateway displaced     socket taken by another gateway (path_ok false)"
}

@test "egress report: a healthy gateway, an orphaned one and a box gone with its gateway say nothing of the gateway" {
  report_box ""
  mock_gw_admin last_shim_seen "ok last_shim_seen 12"
  run _maybe_report_egress_relay "$CN"
  assert_success
  assert_output ""
  # Orphaned: the gateway runs, its box does not.
  is_running() { [ "$1" != "$CN" ]; }
  run _maybe_report_egress_relay "$CN"
  assert_output ""
  # A daemon that went away, or a box removed with its gateway: no fault of
  # the gateway's.
  container_exists() { return 1; }
  is_running() { return 1; }
  run _maybe_report_egress_relay "$CN"
  assert_output ""
}

@test "egress report: a gateway stopped or missing with its box stopped says nothing of the gateway" {
  report_box ""
  # A cleat stop from another terminal: the box first, then its gateway.
  is_running() { return 1; }
  run _maybe_report_egress_relay "$CN"
  assert_success
  assert_output ""
  # The box stopped and its gateway gone: nothing either.
  container_exists() { [ "$1" != "$GW" ]; }
  run _maybe_report_egress_relay "$CN"
  assert_success
  assert_output ""
  # The same gateway stopped under a box that runs is named.
  container_exists() { return 0; }
  is_running() { [ "$1" != "$GW" ]; }
  run _maybe_report_egress_relay "$CN"
  run _plain "$output"
  assert_line --index 0 "  ✖ Gateway stopped       exited, 3 restarts, out of memory"
}

@test "egress report: the session end report is silent with nothing to say or no mark" {
  report_box ""
  : > "$DOCKER_CALLS"
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  assert_output ""
  # No mark: a window without its start would re-report earlier sessions.
  report_box "$(deny_row 1 policy sentry.io)"
  : > "$DOCKER_CALLS"
  run _maybe_report_egress_denials "$CN" "" 0
  assert_output ""
  run grep -c "^docker cp" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress report: the hooks escape prints the claim void line with nothing else to report" {
  report_box ""
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HOOKS=1 caged_box
  run _maybe_report_egress_denials "$CN" 1 0
  assert_success
  run _plain "$output"
  assert_output --partial "! The claim is void for this box"
  refute_output --partial "destination"
  # And first, above anything denied.
  report_box "$(deny_row 1 policy sentry.io)"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HOOKS=1 caged_box
  run _maybe_report_egress_denials "$CN" 1 0
  run _plain "$output"
  local v d
  v="$(printf '%s\n' "$output" | grep -n "claim is void" | cut -d: -f1)"
  d="$(printf '%s\n' "$output" | grep -n "destination was denied" | cut -d: -f1)"
  [ -n "$v" ]
  [ -n "$d" ]
  [ "$v" -lt "$d" ]
}

# ── Review fixes: what status, open and the editor say ─────────────────────

@test "egress status: cleat status stays quiet for a caged box stopped normally and names an uncaged one" {
  status_caged
  is_running() { return 1; }
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "Egress:    strict"
  refute_output --partial "gateway"
  refute_output --partial "!"
  # A box with no label under a policy has no cage, and says so.
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  run _egress_status_summary_row "$CN"
  run _plain "$output"
  assert_output --partial "✖ created without egress control, so it has no cage."
  assert_output --partial "cleat rm && cleat"
}

@test "egress status: a box its own file turned off names that file and never the global remedies" {
  status_caged
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$CN"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  run _egress_status_render "$CN"
  run _plain "$output"
  assert_output --partial "Egress control is off for this box, by its own file"
  assert_output --partial "Other boxes follow the global policy."
  assert_output --partial "cleat egress main --inherit"
  refute_output --partial "every box on this machine has today"
  refute_output --partial "the Egress row, which opens the same editor"
  _egress_engine_kind() { printf engine-linux; }
  run _egress_status_render "$CN"
  run _plain "$output"
  assert_output --partial "This engine is not validated"
}

@test "egress open: --always and the config row refuse a box with the docker capability, and write nothing" {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  run cmd_egress_open_always 1
  assert_failure
  run _plain "$output"
  assert_output --partial "docker hands the box your Docker daemon"
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
  run _egress_config_enable
  assert_failure
  run _plain "$output"
  assert_output --partial "docker hands the box your Docker daemon"
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/before"
  assert_success
}

@test "egress open: --always says the global policy is open and what a refused engine means" {
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf desktop-macos; }
  _egress_apply_now() { :; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  run cmd_egress_open_always 1
  assert_success
  run _plain "$output"
  assert_output --partial "The global policy is open until you change it."
  assert_output --partial "A box with a mode of its own keeps it."
  refute_output --partial "Every box is open"
  refute_output --partial "refuse to start until you switch engine"
  _egress_engine_kind() { printf engine-linux; }
  run cmd_egress_open_always 1
  run _plain "$output"
  assert_output --partial "    Boxes on this machine will refuse to start until you switch engine"
  assert_output --partial "    or run cleat egress off."
  # Folded: the one-line form was 95 columns and wrapped in an 80 column window.
  refute_output --partial "switch engine or run"
}

@test "egress save: an off save on an unvalidated engine warns of no refusal" {
  _EGRESS_ENFORCING=1
  _egress_editor_engine() { _EGE_ENGINE=engine-linux; }
  _daemon_up() { return 0; }
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _EGE_BOX=main
  run _egress_save_consequence off
  refute_output --partial "refuse to start"
  run _egress_save_consequence strict
  assert_output --partial "refuse to start"
}

@test "egress notices: the origin reader survives a byte a UTF-8 tr would refuse" {
  # A tr that refuses a high byte outside the C locale, as BSD tr does in a
  # UTF-8 one. A Latin-1 branch name in .git/config is enough to meet it.
  mkdir -p "$TEST_TEMP/bsdtr" "$PROJECT/.git"
  cat > "$TEST_TEMP/bsdtr/tr" <<'SH'
#!/usr/bin/env bash
if [ "${LC_ALL:-}" != C ]; then
  if LC_ALL=C grep -q $'[\x80-\xff]'; then echo "tr: Illegal byte sequence" >&2; exit 1; fi
fi
exec /usr/bin/tr "$@"
SH
  chmod +x "$TEST_TEMP/bsdtr/tr"
  printf '[branch "caf\xe9"]\n\tremote = origin\n[remote "origin"]\n\turl = git@github.com:o/r.git\n' > "$PROJECT/.git/config"
  PATH="$TEST_TEMP/bsdtr:$PATH" LANG=en_US.UTF-8 run _egress_origin_is_ssh "$PROJECT"
  assert_equal "$status" 0
  refute_output --partial "Illegal byte"
}

# ── cleat egress off a terminal: one write ───────────────────────────────────

@test "egress print whole: --list into head exits 0 with nothing on stderr" {
  # No docker call stands between the lines of the list, so it is long: head
  # has left long before the last host is written.
  local i
  { printf '[egress]\nmode = strict\n'
    for i in $(seq 1 150); do printf 'allow = h%s.example.com\n' "$i"; done
  } > "$TEST_TEMP/xdg-config"
  mkdir -p "$TEST_TEMP/xdg/cleat"
  mv "$TEST_TEMP/xdg-config" "$TEST_TEMP/xdg/cleat/config"
  run egress_real_into_head egress --list
  assert_success
  run cat "$TEST_TEMP/pipe.err"
  assert_output ""
  run cat "$TEST_TEMP/pipe.out"
  assert_output ""
  run wc -l < "$TEST_TEMP/pipe.out"
  assert_output --regexp '^ *1$'
  PIPE_IGNORED=1 run egress_real_into_head egress --list
  assert_success
  run cat "$TEST_TEMP/pipe.err"
  assert_output ""
}

@test "egress print whole: status, --list and the bare verb print the same bytes through a pipe as into a file" {
  mkdir -p "$TEST_TEMP/xdg/cleat"
  printf '[egress]\nmode = strict\npack = github\n' > "$TEST_TEMP/xdg/cleat/config"
  local form
  for form in "egress status" "egress --list" "egress"; do
    # shellcheck disable=SC2086
    run egress_real_file_and_pipe $form
    assert_success
    run cmp "$TEST_TEMP/whole.file" "$TEST_TEMP/whole.pipe"
    assert_success
    run test -s "$TEST_TEMP/whole.file"
    assert_success
  done
  # The bare verb off a terminal ends with the line that says why.
  run tail -n 1 "$TEST_TEMP/whole.pipe"
  assert_output --partial "The egress editor needs a terminal"
}

@test "egress print whole: off a terminal every byte and the status of the function are kept" {
  _pw_lines() { printf 'one\n\ntwo\n\n\n'; return 3; }
  _pw_lines > "$TEST_TEMP/direct" || true
  run _egress_print_whole _pw_lines
  assert_equal "$status" 3
  _egress_print_whole _pw_lines > "$TEST_TEMP/whole" || true
  run cmp "$TEST_TEMP/direct" "$TEST_TEMP/whole"
  assert_success
}

@test "egress print whole: the status render and the list are the same bytes whole as line by line" {
  printf '[egress]\nmode = strict\npack = github\nallow = extra.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  local cn
  cn="$(_egress_target_cname main)"
  _egress_status_render "$cn" > "$TEST_TEMP/direct" 2>/dev/null || true
  _egress_print_whole _egress_status_render "$cn" > "$TEST_TEMP/whole" 2>/dev/null || true
  run cmp "$TEST_TEMP/direct" "$TEST_TEMP/whole"
  assert_success
  _egress_cmd_list "" > "$TEST_TEMP/direct" 2>/dev/null || true
  _egress_print_whole _egress_cmd_list "" > "$TEST_TEMP/whole" 2>/dev/null || true
  run cmp "$TEST_TEMP/direct" "$TEST_TEMP/whole"
  assert_success
  run tail -c 2 "$TEST_TEMP/whole"
  assert_output ""
}

# ── The words of an engine, folded at a window of 80 ─────────────────────────

_EG_KINDS="desktop-macos desktop-windows engine-linux desktop-linux rootless vm-backend wsl-in-distro npipe-endpoint remote-endpoint windows-containers api-too-old unknown"
# Lines of <text> from the first that holds <from> to the first after it that
# holds <to>, both kept, wider than 78 columns. A glyph is one column: awk
# counts bytes under C, so the continuation bytes of UTF-8 are taken off.
_eg_wide() {                             # <text> <from> <to>
  _plain "$1" | LC_ALL=C awk -v f="$2" -v t="$3" '
    index($0, f) { on = 1 }
    on { s = $0; c = gsub(/[\200-\277]/, "", s); if (length($0) - c > 78) print "too wide: " $0 }
    on && index($0, t) { on = 0 }'
}
_eg_words() { _plain "$1" | tr -s ' \n' '  '; }

@test "egress status: the lines that name a refused engine fold inside 78 columns with every word kept" {
  local k out whole
  status_caged
  for k in $_EG_KINDS; do
    _egress_engine_validated "$k" && continue
    eval "_egress_engine_kind() { printf '%s' '$k'; }"
    _is_tty() { return 1; }
    whole="$(_egress_status_render "$CN" 2>&1)"
    _is_tty() { return 0; }
    _term_size() { printf '24 80'; }
    out="$(_egress_status_render "$CN" 2>&1)"
    run _eg_wide "$out" "Egress control is not available" "Run without it"
    assert_output ""
    run _eg_words "$out"
    assert_output "$(_eg_words "$whole")"
    # The remedy stands on a line of its own under the head.
    run _plain "$out"
    assert_line "    Boxes with a policy refuse to start here."
    assert_line "    Run without it:  cleat egress off"
  done
  # A VM engine: the head goes on at the column of its text.
  _egress_engine_kind() { printf vm-backend; }
  run _egress_status_render "$CN"
  run _plain "$output"
  assert_line "  ✖ Egress control is not available on a Docker engine inside a VM (Colima,"
  assert_line "    Lima, OrbStack, Rancher Desktop)"
}

@test "egress status: the dim line of a box whose own file turned it off folds and stays dim on every row" {
  local k out whole esc
  esc="$(printf '\033')"
  status_caged
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/$CN"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  F_HASH="" caged_box
  for k in $_EG_KINDS; do
    _egress_engine_validated "$k" && continue
    eval "_egress_engine_kind() { printf '%s' '$k'; }"
    _is_tty() { return 1; }
    whole="$(_egress_status_render "$CN" 2>&1)"
    _is_tty() { return 0; }
    _term_size() { printf '24 80'; }
    out="$(_egress_status_render "$CN" 2>&1)"
    run _eg_wide "$out" "This engine is not validated" "Full network egress"
    assert_output ""
    run _eg_words "$out"
    assert_output "$(_eg_words "$whole")"
  done
  # Its rows: the first opens the dim, the last closes it, none between.
  run grep -c "This engine is not validated" <<< "$out"
  assert_output "1"
  run awk -v e="$esc" 'index($0, "This engine is not validated") { on = 1 }
    on { n++; if (index($0, e "[0m")) { print n; exit } }' <<< "$out"
  assert_output "2"
  run grep -c "^    ${esc}\[2mThis engine is not validated" <<< "$out"
  assert_output "1"
}

@test "egress editor: the typed head of a refused engine folds inside 78 columns and stays amber" {
  local k out esc
  esc="$(printf '\033')"
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  for k in $_EG_KINDS; do
    _egress_engine_validated "$k" && continue
    eval "_egress_engine_kind() { printf '%s' '$k'; }"
    _EGE_FILE=""
    _EGE_ENGINE=""
    _is_tty() { return 0; }
    _term_size() { printf '24 80'; }
    out="$(_egress_picker_text "" 2>&1 <<< $'q')"
    run _eg_wide "$out" "A caged box will not start" "Mode "
    assert_output ""
    run _plain "$out"
    assert_output --partial "! A caged box will not start on this engine:"
  done
  # The VM engine's words are the longest. Its head takes two rows: the
  # first opens the amber, the second closes it.
  _egress_engine_kind() { printf vm-backend; }
  _EGE_FILE=""
  _EGE_ENGINE=""
  out="$(_egress_picker_text "" 2>&1 <<< $'q')"
  run grep -n "A caged box will not start" <<< "$out"
  assert_output --regexp ":  ${esc}\[38;5;214m! A caged box"
  run _plain "$out"
  assert_line "  ! A caged box will not start on this engine: a Docker engine inside a VM"
  assert_line "    (Colima, Lima, OrbStack, Rancher Desktop)"
}

# P4 of round Q: a warning whose mark was printed by hand (an amber mark,
# then plain text) goes through warn, amber from its mark to its end. The
# open screen, the void claim and the line of a pack that adds no host.
@test "egress warnings: a warning is amber from its mark to its end, a bold part amber again after it" {
  local a=$'\033[38;5;214m' r=$'\033[0m' b=$'\033[1m'
  run _egress_open_screen 1
  assert_line --index 0 "  ${a}! ${b}Open egress for every box, until you change it${r}${a}${r}"
  run _egress_open_screen 0
  assert_line --index 0 "  ${a}! ${b}Open egress, this session only${r}${a}${r}"
  refute_output --partial "${a}!${r} "
}

@test "egress: the question about a shared Claude folder is told while a box shares it" {
  pin_host_mac
  run _egress_off_confirm ""
  assert_success
  assert_output --partial "limits."
  refute_output --partial "Every box shares"
  mock_docker_ps_filter "cleat-x-0f459ff8" "name=^cleat-" "volume=/home/coder/.claude"
  _OLD_BOXES_READ=""
  run _egress_off_confirm ""
  assert_output --partial "Every box shares ~/.claude, so a box with egress off runs any MCP"
  run _egress_off_confirm "cleat-x-0f459ff8"
  assert_output --partial "Every box shares ~/.claude, so this box will run any MCP server"
  pin_host_linux
  run _egress_off_confirm ""
  assert_output --partial "Every box shares ~/.claude, so a box with egress off runs any MCP"
}

@test "egress status: the login row names the folder that holds the login of the box" {
  local cn="cleat-proj-0f459ff8" shared='    !  auth      /home/coder/.cleat-login   rw   holds the login your boxes
                        share, with a refresh token this policy cannot reach'
  local own="    !  auth      /home/coder/.cleat-auth   rw   holds this box's OAuth store,
                        including a refresh token this policy cannot reach"
  _es_rows() { _egress_status_channels "$1" | sed $'s/\033\\[[0-9;]*m//g'; }
  pin_host_mac
  mock_docker_inspect_field "$cn" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' '/workspace\n/home/coder/.claude/settings.json'
  run _es_rows "$cn"
  assert_output --partial "$shared"
  # A box pinned to an account and an old box hold their login elsewhere.
  _account_ensure_dir work
  _box_account_write "$cn" work
  run _es_rows "$cn"
  assert_output --partial "$own"
  _box_account_write "$cn" default
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$cn" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' '/workspace\n/home/coder/.claude'
  run _es_rows "$cn"
  assert_output --partial "$own"
  pin_host_linux
  run _es_rows "$cn"
  assert_output --partial "$own"
}
