#!/usr/bin/env bash
# demo-screen.bash: the worked example of a screen on cleat's screen kit.
#
#   test/pty/demo-screen.bash [<number of projects>]
#
# A list of made-up projects whose .cleat somebody approved. Space takes the
# tick off one, the right arrow opens what its .cleat asks for, the last row
# takes a path that is typed in and enter says what it would save. It reads
# no file and saves nothing. It is no command of cleat: it is here so that
# the suite walks a screen made of nothing but the kit (the demo scenes of
# test/pty/scenes.bash) and so that the next screen has something to copy.
# concept/48-screens.md quotes it and test/pty/README.md says how it is
# walked.
#
# How a screen is added, each step marked below with its number:
#   1  the typed form, for a pipe, for CI and for a window too small
#   2  every row into arrays once: a frame runs no command after that
#   3  the frame function, made of the kit's builders in the order of a screen
#   4  the key function: move, change what is shown or say how it ends
#   5  the screen's name and title in _UI_SCREENS
#   6  its scenes in test/pty/scenes.bash: every state, one walk that ends in
#      Ctrl-C and one in a window too small
#   7  a key hint that test/pty/golden/keys.list does not hold is a decision
#   8  the smoke test and the registry entries any command needs
#
# It sources the real bin/cleat for the kit and runs under the strict mode
# that file sets. bash 3.2 safe.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "${CLEAT_DEMO_CLI:-$HERE/../../bin/cleat}"

# 5. The name the region opens under and the words its title starts with.
# _ui_open refuses a name that is not listed.
_UI_SCREENS="$_UI_SCREENS"$'\n'"trust:Cleat trust"

# The file a real screen would write. Shown, never opened.
TP_FILE="$HOME/.config/cleat/trusted"

# 2. Every row into arrays, once. What a frame shows and what a key changes
# is in these variables and nowhere else.
_trustpick_load() {                      # [<number of projects>]
  local n="${1:-5}" i=0 name
  case "$n" in ''|*[!0-9]*) n=5 ;; esac
  [ "$n" -lt 1 ] && n=1
  TP_NAME=()
  TP_PATH=()
  TP_MARK=()
  TP_TAG=()
  TP_NAMEW=0
  for name in api-server web docs old-site infra mobile data-pipeline design-system playground; do
    [ "$i" -lt "$n" ] || break
    TP_NAME[i]="$name"
    # A path as it is shown, never opened: the tilde is a character here.
    # shellcheck disable=SC2088
    TP_PATH[i]="~/work/$name"
    TP_MARK[i]=on
    TP_TAG[i]=""
    if [ "${#name}" -gt "$TP_NAMEW" ]; then TP_NAMEW="${#name}"; fi
    i=$(( i + 1 ))
  done
  # One that brings setup lines, one whose .cleat changed since it was
  # approved and one whose directory is gone.
  TP_TAG[0]="setup"
  if [ "$n" -ge 3 ]; then TP_TAG[2]="! changed"; fi
  if [ "$n" -ge 4 ]; then TP_MARK[3]=no; TP_TAG[3]="gone"; fi
  TP_N="${#TP_NAME[@]}"
  TP_CUR=0                               # the row under the cursor. TP_N is the last row, which adds one
  TP_FIRST=0                             # the first project the window shows
  TP_VIEW=list                           # list, or project: what one project's .cleat asks for
  TP_MSG=""                              # a note for one frame, in place of the status line
  TP_PP=("" "" "")                       # the pane's three lines
  # What a project's .cleat asks for. The same for each of them here.
  TP_PCUR=0
  TP_MEM=(default 4g 8g)
  TP_MEMI=0
  TP_CPU=(all 2 4)
  TP_CPUI=0
  TP_SETUP=("sudo apt-get update" "sudo apt-get install -y ripgrep")
  return 0
}

# The pane of the list, for the row under the cursor: plain text. A line
# that starts with "! " is a warning and one with "✖ " a refusal. The line
# that goes on with either starts two columns further right.
_trustpick_pane() {
  if [ "$TP_CUR" -ge "$TP_N" ]; then
    TP_PP=("Trusts one more project: Cleat then starts it without asking." "" "")
    return 0
  fi
  case "${TP_TAG[TP_CUR]}" in
    "! changed")
      TP_PP=("! Its .cleat changed since you approved it. Cleat asks" "  again at its next start, whatever you choose here." "") ;;
    gone)
      TP_PP=("✖ ${TP_PATH[TP_CUR]} is gone, so its tick cannot be put back." "  The row leaves the list at the next save." "") ;;
    setup)
      TP_PP=("Its .cleat runs ${#TP_SETUP[@]} setup lines once in every new box." "Forgetting a project makes Cleat ask again at its next start." "") ;;
    *)
      TP_PP=("Its .cleat asks for nothing beyond the defaults." "Forgetting a project makes Cleat ask again at its next start." "") ;;
  esac
  return 0
}

# 3. The frame function: the kit's builders in the order of a screen. It
# writes no escape sequence and colours nothing itself. rc 1 when the window
# has too few rows for the view it draws, which sends the caller to the typed
# form. It does not ask about the columns: the kit holds the number the
# screen handed to _ui_can_draw and paints no frame in a window narrower
# than that.
_trustpick_frame() {
  case "$TP_VIEW" in
    project) _trustpick_frame_project ;;
    *) _trustpick_frame_list ;;
  esac
}

_trustpick_frame_list() {
  local i room tagcol kept=0 gone=0
  room=$(( _UI_ROWS - 1 - 13 ))                  # thirteen lines of this frame are no project
  [ "$room" -ge 1 ] || return 1
  # On the last row, which is no project, the window shows the list's end.
  i="$TP_CUR"
  [ "$i" -lt "$TP_N" ] || i=$(( TP_N - 1 ))
  _ui_window "$i" "$TP_N" "$room" "$TP_FIRST"
  TP_FIRST="$_UI_FIRST"
  _ui_begin
  _ui_title "Cleat trust" "projects whose .cleat you approved"
  _ui_path "$TP_FILE"
  _ui_note "File: $_UI_T" left
  _ui_warn "A demo of the screen kit. It reads no file and saves nothing."
  _ui_blank
  if [ "$TP_N" -gt "$_UI_PAGE" ]; then
    _ui_label "Projects (space toggles, → opens)" "$(( TP_FIRST + 1 ))-$(( TP_FIRST + _UI_PAGE )) of $TP_N"
  else
    _ui_label "Projects (space toggles, → opens)"
  fi
  # One column for every tag: after the longest name and a path of 28
  # columns, or nearer in a window too narrow for that.
  tagcol=$(( 9 + TP_NAMEW + 2 + 28 + 2 ))
  [ "$tagcol" -le $(( _UI_W - 10 )) ] || tagcol=$(( _UI_W - 10 ))
  i="$TP_FIRST"
  while [ "$i" -lt $(( TP_FIRST + _UI_PAGE )) ]; do
    _ui_row $(( i == TP_CUR )) "${TP_MARK[i]}" "${TP_NAME[i]}" "$TP_NAMEW" "${TP_PATH[i]}" "${TP_TAG[i]}" "$tagcol"
    i=$(( i + 1 ))
  done
  _ui_row $(( TP_CUR == TP_N )) add "Another project" 0
  # While a path is typed the pane says what to type.
  if [ -z "$_UI_FIELD" ]; then _trustpick_pane; fi
  _ui_pane 3 "${TP_PP[0]}" "${TP_PP[1]}" "${TP_PP[2]}"
  _ui_blank
  if [ -n "$TP_MSG" ]; then
    _ui_status "" "$TP_MSG"
  else
    i=0
    while [ "$i" -lt "$TP_N" ]; do
      case "${TP_MARK[i]}" in on) kept=$(( kept + 1 )) ;; *) gone=$(( gone + 1 )) ;; esac
      i=$(( i + 1 ))
    done
    _ui_status "On save:" "$kept trusted, $gone forgotten"
  fi
  if [ "$TP_CUR" -ge "$TP_N" ]; then
    _ui_keys "↑/↓ move" "space type the name" "⏎ save" "q cancel"
  elif [ "${TP_MARK[TP_CUR]}" = no ]; then
    _ui_keys "↑/↓ move" "⏎ save" "q cancel"
  else
    _ui_keys "↑/↓ move" "space toggle" "→ open" "⏎ save" "q cancel"
  fi
  return 0
}

# A second screen about one thing has that thing as its title. It is drawn
# in the same region and esc goes back to the list.
_trustpick_frame_project() {
  local i=0 n="${#TP_SETUP[@]}"
  [ $(( 13 + n )) -le $(( _UI_ROWS - 1 )) ] || return 1
  _ui_begin
  _ui_title "${TP_NAME[TP_CUR]}" "what its .cleat asks for"
  _ui_note "${TP_PATH[TP_CUR]}/.cleat" left
  _ui_blank
  _ui_label "Resources (←/→ changes the value)"
  _ui_value $(( TP_PCUR == 0 )) memory 6 "${TP_MEM[TP_MEMI]}" 7 "per-box RAM ceiling" $(( TP_MEMI > 0 )) $(( TP_MEMI < 2 ))
  _ui_value $(( TP_PCUR == 1 )) cpus 6 "${TP_CPU[TP_CPUI]}" 7 "core limit" $(( TP_CPUI > 0 )) $(( TP_CPUI < 2 ))
  _ui_blank
  _ui_label "Setup (run once in a new box)"
  while [ "$i" -lt "$n" ]; do
    _ui_table $(( TP_PCUR == 2 + i )) "$(( i + 1 ))" "${TP_SETUP[i]}"
    i=$(( i + 1 ))
  done
  case "$TP_PCUR" in
    0)
      if [ "${TP_MEM[TP_MEMI]}" = 8g ]; then
        _ui_pane 2 "! A box that grows to 8g can starve a small Docker VM," "  which then stops processes inside it."
      else
        _ui_pane 2 "The most memory a box of this project may use."
      fi ;;
    1) _ui_pane 2 "How many cores a box of this project may use." ;;
    *) _ui_pane 2 "Runs once as the coder user when a box is made." "Cleat showed this line before it ran it the first time." ;;
  esac
  _ui_blank
  if [ "$TP_PCUR" -lt 2 ]; then
    _ui_keys "↑/↓ move" "←/→ change" "⏎ save" "esc back" "q cancel"
  else
    _ui_keys "↑/↓ move" "⏎ save" "esc back" "q cancel"
  fi
  return 0
}

# A path typed into the last row. The kit's typed field takes the place of
# the key hints while it is open. A refused path says why in the pane, in
# red. Then the field asks again. Esc or an empty line goes back.
_trustpick_add() {
  local path name
  TP_PP=("The path of a project, like ~/work/site. Esc goes back." "" "")
  while :; do
    _ui_field "Project path >" _trustpick_field_frame || return 0
    [ -n "$_UI_IN" ] || return 0
    path="$_UI_IN"
    # shellcheck disable=SC2088
    case "$path" in
      "~/"?*|/?*)
        name="${path%/}"
        name="${name##*/}"
        TP_NAME[TP_N]="$name"
        TP_PATH[TP_N]="$path"
        TP_MARK[TP_N]=on
        TP_TAG[TP_N]=""
        if [ "${#name}" -gt "$TP_NAMEW" ]; then TP_NAMEW="${#name}"; fi
        TP_CUR="$TP_N"
        TP_N=$(( TP_N + 1 ))
        TP_MSG="Added $name."
        return 0 ;;
    esac
    TP_PP=("The path of a project, like ~/work/site. Esc goes back." "✖ $path is no path Cleat can find." "  It starts with neither / nor ~/.")
  done
}

# The frame while the field is open. What the field itself has to say (a
# character outside ASCII was typed) goes into the pane as a refusal.
_trustpick_field_frame() {
  if [ -n "$_UI_NOTE" ]; then
    TP_PP[1]="✖ $_UI_NOTE"
    TP_PP[2]=""
  fi
  _trustpick_frame
}

# 4. The key function. It reads _UI_KEY and moves the cursor, changes what
# is shown or sets _UI_ACT, which ends the loop. It prints nothing.
_trustpick_key() {
  TP_MSG=""
  if [ "$TP_VIEW" = project ]; then
    _trustpick_key_project
    return 0
  fi
  case "$_UI_KEY" in
    UP) if [ "$TP_CUR" -gt 0 ]; then TP_CUR=$(( TP_CUR - 1 )); fi ;;
    DOWN) if [ "$TP_CUR" -lt "$TP_N" ]; then TP_CUR=$(( TP_CUR + 1 )); fi ;;
    SPACE)
      if [ "$TP_CUR" -ge "$TP_N" ]; then
        _trustpick_add
      else
        case "${TP_MARK[TP_CUR]}" in
          on) TP_MARK[TP_CUR]=off ;;
          off) TP_MARK[TP_CUR]=on ;;
        esac
      fi ;;
    RIGHT)
      if [ "$TP_CUR" -lt "$TP_N" ] && [ "${TP_MARK[TP_CUR]}" != no ]; then
        TP_VIEW=project
        TP_PCUR=0
      fi ;;
    ENTER) _UI_ACT=save ;;
    QUIT|ESC) _UI_ACT=cancel ;;
  esac
  return 0
}

# Esc goes one level back and q leaves the whole screen, as on every screen.
# The left arrow goes back where it changes no value.
_trustpick_key_project() {
  case "$_UI_KEY" in
    UP) if [ "$TP_PCUR" -gt 0 ]; then TP_PCUR=$(( TP_PCUR - 1 )); fi ;;
    DOWN) if [ "$TP_PCUR" -lt $(( 1 + ${#TP_SETUP[@]} )) ]; then TP_PCUR=$(( TP_PCUR + 1 )); fi ;;
    RIGHT|SPACE)
      case "$TP_PCUR" in
        0) if [ "$TP_MEMI" -lt 2 ]; then TP_MEMI=$(( TP_MEMI + 1 )); fi ;;
        1) if [ "$TP_CPUI" -lt 2 ]; then TP_CPUI=$(( TP_CPUI + 1 )); fi ;;
      esac ;;
    LEFT)
      case "$TP_PCUR" in
        0) if [ "$TP_MEMI" -gt 0 ]; then TP_MEMI=$(( TP_MEMI - 1 )); fi ;;
        1) if [ "$TP_CPUI" -gt 0 ]; then TP_CPUI=$(( TP_CPUI - 1 )); fi ;;
        *) TP_VIEW=list ;;
      esac ;;
    ESC) TP_VIEW=list ;;
    ENTER) _UI_ACT=save ;;
    QUIT) _UI_ACT=cancel ;;
  esac
  return 0
}

# What a save would keep, for the closing line.
_trustpick_kept() {
  local i=0 kept=0
  while [ "$i" -lt "$TP_N" ]; do
    if [ "${TP_MARK[i]}" = on ]; then kept=$(( kept + 1 )); fi
    i=$(( i + 1 ))
  done
  TP_KEPT="$kept"
}

# A dim line of the typed form, folded at its spaces to the window.
_trustpick_say() {                       # <text>
  local i=0
  _ui_fold "$1" $(( _UI_COLS - 3 )) 4
  # _UI_FOLD is the kit's own name: _ui_fold filled it a line ago.
  # shellcheck disable=SC2153
  while [ "$i" -lt "${#_UI_FOLD[@]}" ]; do
    echo -e "  ${DIM}${_UI_FOLD[i]}${RESET}"
    i=$(( i + 1 ))
  done
}

# 1. The typed form: the same title, the rows as numbered lines and a prompt
# that takes a line. What a pipe, CI and a window too small get. The end of
# input leaves as q does and never saves.
_trustpick_text() {
  local in i mark room w=$(( _UI_COLS - 1 ))
  echo ""
  # Printed lines are cut or folded to the window like the lines of a frame.
  # A typed form is what a window too narrow for the screen gets, so it must
  # not wrap in one. It is walked at 40 columns and at 30.
  _ui_fit "(projects whose .cleat you approved)" $(( w - 14 ))
  echo -e "  ${BOLD}Cleat trust${RESET} ${DIM}${_UI_T}${RESET}"
  while :; do
    i=0
    while [ "$i" -lt "$TP_N" ]; do
      # The dot of an empty box is a glyph of ambiguous width: a row that
      # has one gives up a column for the terminals that draw it wide.
      room=$(( w - 9 ))
      case "${TP_MARK[i]}" in on) mark="[✔]" ;; no) mark="[✖]" ;; *) mark="[·]"; room=$(( w - 10 )) ;; esac
      _ui_pad "${TP_NAME[i]}" "$TP_NAMEW"
      _ui_cut "$_UI_T  ${TP_PATH[i]}" "$room"
      printf '  %2d %s %s\n' $(( i + 1 )) "$mark" "$_UI_T"
      i=$(( i + 1 ))
    done
    _trustpick_say "A number ticks or unticks a row."
    _trustpick_say "done saves. q leaves."
    printf '  > '
    IFS= read -r in || { echo ""; info "Cancelled."; return 0; }
    in="${in#"${in%%[![:space:]]*}"}"
    in="${in%"${in##*[![:space:]]}"}"
    case "$in" in
      q|quit) info "Cancelled."; return 0 ;;
      done)
        _trustpick_kept
        _ui_fit "Kept $TP_KEPT of $TP_N. A demo writes nothing." $(( w - 4 ))
        success "$_UI_T"
        return 0 ;;
      ''|*[!0-9]*) in=0 ;;
      *) in=$(( 10#$in )) ;;
    esac
    if [ "$in" -ge 1 ] && [ "$in" -le "$TP_N" ]; then
      case "${TP_MARK[$(( in - 1 ))]}" in
        on) TP_MARK[$(( in - 1 ))]=off ;;
        off) TP_MARK[$(( in - 1 ))]=on ;;
      esac
    else
      _trustpick_say "Type the number of a row, done or q."
    fi
    echo ""
  done
}

# The screen: its rows, then the typed form or the region and the loop, then
# one closing line under the frame, which stays in the scrollback.
demo_trust_pick() {
  _trustpick_load "${1:-5}"
  # Fifteen lines at most, a project's screen, which need sixteen rows: a
  # frame leaves one row of what was above it. Fifty-four columns hold the
  # widest key hints, which must never be cut: they end in the key that
  # leaves. The kit keeps that number while the region is open, so a window
  # narrowed under it ends the loop below as one too short does. Where the
  # size is why no frame is drawn, the kit says so before the typed form.
  if ! _ui_can_draw 54 16; then
    _ui_too_small
    _trustpick_text
    return 0
  fi
  _ui_open trust || return 1
  if ! _ui_loop _trustpick_frame _trustpick_key; then
    _ui_close erase                              # the window got too small
    _ui_too_small
    _trustpick_text
    return 0
  fi
  _ui_close keep
  if [ "$_UI_ACT" = save ]; then
    _trustpick_kept
    success "Kept $TP_KEPT of $TP_N. A demo writes nothing."
  else
    info "Cancelled."
  fi
  return 0
}

# Only when run, so a test can source this file for the list of screens.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  demo_trust_pick "$@"
fi
