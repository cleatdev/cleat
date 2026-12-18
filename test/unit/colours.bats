#!/usr/bin/env bats
# The colours of cleat (round N of v1.7.0).
#
# Where cleat's standard output is no terminal, or a terminal that says it is
# dumb, cleat writes no escape of colour or attribute. CLICOLOR_FORCE (set,
# not empty and not 0) keeps them there. NO_COLOR (set and not empty) takes
# every colour away, on a terminal too. It wins over the force. Bold, dim,
# underline and the reset stay. The decision is made once, at the top of
# bin/cleat, by builtins. A helper cleat leaves running writes plain text into
# its log whatever the terminal was.
#
# The common setup of the tree forces the colours (test/setup.bash), so every
# test here that wants cleat's own decision takes the force away first.

load "../setup"

setup() {
  _common_setup
  export XDG_CONFIG_HOME="$TEST_TEMP/xdg-config"
  export CLEAT_CONFIG_DIR="$XDG_CONFIG_HOME/cleat"
  mkdir -p "$CLEAT_CONFIG_DIR"
}

teardown() {
  _common_teardown
}

# ── The sweep: every verb into a pipe ──────────────────────────────────────

# The verbs of the dispatch of main (from its branch of start to its branch of
# an unknown verb), the first name of each branch, read from
# the binary itself: a verb that joins the dispatch joins the sweep. The
# names are what the sweep runs. What each prints is the behaviour it holds.
_col_verbs() {
  awk '
    /^    start\) +_set_box / { on = 1 }
    on && /^    \*\)/ { exit }
    on && /^    [a-z-]+(\|[-a-z]+)*\)/ {
      v = $1
      sub(/\).*/, "", v)
      sub(/\|.*/, "", v)
      print v
    }
  ' "$CLI"
}

# The tools a verb may start that would reach the network or the host's own
# folders answer nothing here. ln, rm and sudo stand in only for install and
# uninstall, which write /usr/local/bin.
_col_fakes() {
  mkdir -p "$TEST_TEMP/fakes" "$TEST_TEMP/fsfakes"
  local t
  for t in git curl xclip xdg-open open osascript; do
    printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP/fakes/$t"
    chmod +x "$TEST_TEMP/fakes/$t"
  done
  for t in ln rm sudo; do
    printf '#!/bin/sh\necho "stand-in %s"\n' "$t" > "$TEST_TEMP/fsfakes/$t"
    chmod +x "$TEST_TEMP/fsfakes/$t"
  done
}

# _col_cleat <out> <arg>...: the real binary from the project, its output and
# its error stream into the file <out> (a file: no terminal), stdin empty.
_col_cleat() {
  local out="$1" extra=""
  shift
  case "${1:-}" in install | uninstall) extra="$TEST_TEMP/fsfakes:" ;; esac
  (
    cd "$TEST_TEMP/project" || exit 1
    _portable_timeout 30 env \
      PATH="$extra$TEST_TEMP/fakes:$MOCK_BIN:$PATH" \
      HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
      DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
      DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
      "$BASH" "$CLI" "$@"
  ) > "$out" 2>&1 < /dev/null || true
}

# _col_sweep <dir>: every verb bare and with --help, the three forms of help
# and an unknown verb, each into its own file under <dir>.
_col_sweep() {
  local dir="$1" v i=0
  mkdir -p "$dir"
  for v in help -h --help no-such-verb; do
    i=$((i + 1))
    printf '%s\n' "$v" > "$dir/$i.cmd"
    _col_cleat "$dir/$i.out" "$v"
  done
  while IFS= read -r v; do
    i=$((i + 1))
    printf '%s\n' "$v" > "$dir/$i.cmd"
    _col_cleat "$dir/$i.out" "$v"
    i=$((i + 1))
    printf '%s --help\n' "$v" > "$dir/$i.cmd"
    _col_cleat "$dir/$i.out" "$v" --help
  done <<< "$(_col_verbs)"
}

# The files of a sweep that hold an escape byte, each with its command.
_col_with_escape() {
  local f
  for f in "$1"/*.out; do
    if LC_ALL=C grep -q $'\033' "$f"; then
      printf 'cleat %s' "$(cat "${f%.out}.cmd")"
      LC_ALL=C grep -m1 $'\033' "$f" | LC_ALL=C cat -v | cut -c1-120
    fi
  done
}

_col_project() {
  mkdir -p "$TEST_TEMP/project"
  cname="$(cd / && _col_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
}

_col_cname() {
  local dir hash
  dir="$(basename "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  dir="${dir:0:48}"
  dir="${dir%-}"
  hash="$(printf '%s' "$1" | _md5 | head -c 8)"
  printf 'cleat-%s-%s' "$dir" "$hash"
}

@test "colours: the sweep walks every verb of the dispatch" {
  # The list the sweeps walk is the dispatch's, not one of the test's own.
  run _col_verbs
  assert_line "start"
  assert_line "egress"
  assert_line "help"
  assert_line "uninstall"
  run grep -c . <<< "$(_col_verbs)"
  run test "$output" -ge 35
  assert_success
}

@test "colours: no verb writes an escape into a pipe, with no project config" {
  unset CLICOLOR_FORCE
  _col_fakes
  _col_project
  _col_sweep "$TEST_TEMP/sweep"
  run _col_with_escape "$TEST_TEMP/sweep"
  assert_output ""
  # The sweep printed something: help names its verbs.
  run grep -l "QUICK START" "$TEST_TEMP"/sweep/*.out
  assert_success
}

@test "colours: no verb writes an escape into a pipe, with a project config that warns and docker failing" {
  unset CLICOLOR_FORCE
  _col_fakes
  _col_project
  # A cap nobody knows, a setup line, an env file with a variable that is
  # refused: warnings of the door. Docker fails, so the errors print too.
  printf '[caps]\ngit\nno-such-cap\n\n[setup]\ntrue\n' > "$TEST_TEMP/project/.cleat"
  printf 'AWS_PROFILE\nIS_SANDBOX=1\n' > "$TEST_TEMP/project/.cleat.env"
  export CLEAT_TRUST_PROJECT=0
  DOCKER_EXIT_CODE=1 _col_sweep "$TEST_TEMP/sweep"
  run _col_with_escape "$TEST_TEMP/sweep"
  assert_output ""
  run grep -l "Unknown command" "$TEST_TEMP"/sweep/*.out
  assert_success
}

# The same sweep with the colours forced: what is written is the plain
# sweep's text with the escapes in it. The escapes are there.
@test "colours: with CLICOLOR_FORCE the escapes stay in a pipe and help differs from its plain text by them alone" {
  _col_fakes
  _col_project
  printf '[caps]\ngit\n' > "$TEST_TEMP/project/.cleat"
  export CLICOLOR_FORCE=1
  _col_sweep "$TEST_TEMP/forced"
  # The forced sweep holds the colours of help: bold cyan, green, red.
  run grep -c $'\033\\[1m\033\\[0;36m' "$TEST_TEMP/forced/1.out"
  run test "$output" -ge 1
  assert_success
  run grep -c $'\033\\[0;32m' "$TEST_TEMP/forced/1.out"
  run test "$output" -ge 10
  assert_success
  run grep -c $'\033\\[0;31mnuke' "$TEST_TEMP/forced/1.out"
  assert_output 1
  # Every form of help, stripped of its escapes, is the plain text. Help
  # reads no state, so the two runs are the same run.
  local i
  for i in 1 2 3; do
    unset CLICOLOR_FORCE
    _col_cleat "$TEST_TEMP/plain.$i" "$(cat "$TEST_TEMP/forced/$i.cmd")"
    run cmp "$TEST_TEMP/plain.$i" <(LC_ALL=C sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/forced/$i.out")
    assert_success
  done
  # A value of 0 or an empty one is no force.
  for i in 0 ""; do
    export CLICOLOR_FORCE="$i"
    _col_cleat "$TEST_TEMP/zero" help
    run grep -c $'\033' "$TEST_TEMP/zero"
    assert_output 0
  done
}

# ── The decision ───────────────────────────────────────────────────────────

# _col_decide <stdout: tty|pipe> [VAR=value]...: the constants and the kit's
# bytes as the top of the file leaves them, in a child shell whose stdout is
# a terminal (script(1) is not needed: the decision reads [[ -t 1 ]], which a
# test stands in for by a function of the same answer) or a pipe.
_col_decide() {
  local where="$1"
  shift
  (
    unset CLICOLOR_FORCE NO_COLOR
    # A terminal that says what it is, whatever runs the test (a bottle or a
    # runner has no TERM), unless the case names its own.
    if [ "$where" = tty ]; then export TERM=xterm-256color; fi
    local a
    for a in "$@"; do export "${a?}"; done
    # As bash leaves TERM where none was set: there and not exported.
    if [ "${_COL_UNEXPORT_TERM:-}" = 1 ]; then export -n TERM; fi
    source_cli
    if [ "$where" = tty ]; then
      # The decision again, as at the top of the file, with stdout a
      # terminal: the test of -t 1 is the only thing that differs.
      BOLD='\033[1m' DIM='\033[2m' RED='\033[0;31m' GREEN='\033[0;32m'
      YELLOW='\033[0;33m' AMBER='\033[38;5;214m' BLUE='\033[0;34m'
      CYAN='\033[0;36m' UNDERLINE='\033[4m' RESET='\033[0m'
      _col_tty_decide
    fi
    _ui_colours
    printf 'BOLD=%s DIM=%s UNDERLINE=%s RESET=%s\n' "$BOLD" "$DIM" "$UNDERLINE" "$RESET"
    printf 'RED=%s GREEN=%s YELLOW=%s AMBER=%s BLUE=%s CYAN=%s\n' "$RED" "$GREEN" "$YELLOW" "$AMBER" "$BLUE" "$CYAN"
    printf 'UI B=%q D=%q R=%q G=%q A=%q E=%q C=%q\n' "$_UI_B" "$_UI_D" "$_UI_R" "$_UI_G" "$_UI_A" "$_UI_E" "$_UI_C"
  )
}

# _colours_decide with its test of stdout answered yes: the body of the
# function as the file has it, run where -t 1 is replaced by a true test.
_col_tty_decide() {
  local body pat='! -t 1' rep='! -n x'
  body="$(declare -f _colours_decide)"
  body="${body//"$pat"/$rep}"
  eval "${body/_colours_decide/_col_tty_decide_body}"
  _col_tty_decide_body
}

@test "colours: off a terminal every constant and every byte of the kit is empty" {
  run _col_decide pipe
  assert_line "BOLD= DIM= UNDERLINE= RESET="
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
  assert_line "UI B='' D='' R='' G='' A='' E='' C=''"
}

# The kit makes its bytes each time a region asks for them. A colour that
# is empty now is empty there, whatever an earlier call made.
@test "colours: the kit's bytes are emptied with the constants every time they are made" {
  source_cli
  _ui_colours
  run printf '%q' "$_UI_A$_UI_B"
  assert_output "\$'\\E[38;5;214m\\E[1m'"
  _colours_plain
  _ui_colours
  run printf '[%s]' "$_UI_B" "$_UI_D" "$_UI_R" "$_UI_G" "$_UI_A" "$_UI_E" "$_UI_C"
  assert_output "[][][][][][][]"
  run printf '%q' "$_UI_K"
  assert_output "\$'\\E[K'"
}

@test "colours: at a terminal every constant is there and NO_COLOR takes the colours only" {
  run _col_decide tty
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line 'RED=\033[0;31m GREEN=\033[0;32m YELLOW=\033[0;33m AMBER=\033[38;5;214m BLUE=\033[0;34m CYAN=\033[0;36m'
  assert_line "UI B=\$'\\E[1m' D=\$'\\E[2m' R=\$'\\E[0m' G=\$'\\E[0;32m' A=\$'\\E[38;5;214m' E=\$'\\E[0;31m' C=\$'\\E[0;36m'"
  run _col_decide tty NO_COLOR=1
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
  assert_line "UI B=\$'\\E[1m' D=\$'\\E[2m' R=\$'\\E[0m' G='' A='' E='' C=''"
  # An empty NO_COLOR is no NO_COLOR.
  run _col_decide tty NO_COLOR=
  assert_line 'RED=\033[0;31m GREEN=\033[0;32m YELLOW=\033[0;33m AMBER=\033[38;5;214m BLUE=\033[0;34m CYAN=\033[0;36m'
  # A dumb terminal is no terminal for this.
  run _col_decide tty TERM=dumb
  assert_line "BOLD= DIM= UNDERLINE= RESET="
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
}

# X3 (g) of the closing round: with no TERM in its environment bash gives
# itself an unexported TERM=dumb. That says nothing of the terminal, so the
# colours stay. A TERM=dumb the environment gave takes them (the test above).
@test "colours: at a terminal the TERM=dumb bash gives itself where none was set keeps the colours" {
  run _col_decide tty TERM=dumb
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
  run _col_decide tty TERM=dumb _COL_UNEXPORT_TERM=1
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line 'RED=\033[0;31m GREEN=\033[0;32m YELLOW=\033[0;33m AMBER=\033[38;5;214m BLUE=\033[0;34m CYAN=\033[0;36m'
}

@test "colours: CLICOLOR_FORCE keeps every escape off a terminal and NO_COLOR wins over it" {
  run _col_decide pipe CLICOLOR_FORCE=1
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line 'RED=\033[0;31m GREEN=\033[0;32m YELLOW=\033[0;33m AMBER=\033[38;5;214m BLUE=\033[0;34m CYAN=\033[0;36m'
  run _col_decide pipe CLICOLOR_FORCE=yes NO_COLOR=1
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
  run _col_decide pipe CLICOLOR_FORCE=0
  assert_line "BOLD= DIM= UNDERLINE= RESET="
  run _col_decide tty TERM=dumb CLICOLOR_FORCE=1
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
}

@test "colours: an odd value of the three variables costs nothing and prints nothing" {
  local long esc nl
  long="$(printf '%100000s' x)"
  esc=$'\033[2J\033]0;x\007'
  nl=$'1\n0'
  run _col_decide pipe "CLICOLOR_FORCE=$long" "NO_COLOR=$esc"
  assert_line 'BOLD=\033[1m DIM=\033[2m UNDERLINE=\033[4m RESET=\033[0m'
  assert_line "RED= GREEN= YELLOW= AMBER= BLUE= CYAN="
  refute_output --partial $'\033[2J'
  run _col_decide pipe "CLICOLOR_FORCE=$nl" "TERM=$esc"
  assert_line 'RED=\033[0;31m GREEN=\033[0;32m YELLOW=\033[0;33m AMBER=\033[38;5;214m BLUE=\033[0;34m CYAN=\033[0;36m'
  # The real binary with the same values into a pipe prints its version and
  # nothing of them.
  mkdir -p "$TEST_TEMP/project"
  run env "CLICOLOR_FORCE=$esc" "NO_COLOR=$long" PATH="$MOCK_BIN:$PATH" HOME="$HOME" "$BASH" "$CLI" version
  assert_success
  assert_output --partial "cleat"
  refute_output --partial $'\033[2J'
  refute_output --partial $'\033]0'
}

@test "colours: the decision starts no program" {
  standin_setup tput tty stty test env printf echo cat tr sed awk grep id uname
  local real="$PATH"
  (
    unset CLICOLOR_FORCE NO_COLOR
    source_cli
    PATH="$STANDIN_BIN:$real"
    export STANDIN_LOG
    hash -r
    _colours_decide
    TERM=dumb _colours_decide
    CLICOLOR_FORCE=1 NO_COLOR=1 _colours_decide
    _colours_plain
  )
  run cat "$STANDIN_LOG"
  assert_output ""
  # The stand-ins are on the path the calls took: one started by name is
  # logged.
  ( PATH="$STANDIN_BIN:$real"; export STANDIN_LOG; tput cols > /dev/null 2>&1 || true )
  run cat "$STANDIN_LOG"
  assert_output --partial "tput"
}

# Text cleat builds in a command substitution and prints later carries what
# the process decided: the substitution's stdout is a pipe, which must not
# decide again.
@test "colours: text built in a substitution keeps what the process decided" {
  unset CLICOLOR_FORCE NO_COLOR
  source_cli
  BOLD='\033[1m' DIM='\033[2m' RED='\033[0;31m' GREEN='\033[0;32m'
  YELLOW='\033[0;33m' AMBER='\033[38;5;214m' BLUE='\033[0;34m'
  CYAN='\033[0;36m' UNDERLINE='\033[4m' RESET='\033[0m'
  export TERM=xterm-256color
  _col_tty_decide
  local t ESC=$'\033'
  t="$(warn "a ${BOLD}b${RESET} c")"
  run printf '%s' "$t"
  assert_output $'  \033[38;5;214m! a \033[1mb\033[0m\033[38;5;214m c\033[0m'
  t="$(info "x")"
  run printf '%s' "$t"
  assert_output "  ${ESC}[0;34m▸${ESC}[0m x"
  t="$(success "y")"
  run printf '%s' "$t"
  assert_output "  ${ESC}[0;32m✔ y${ESC}[0m"
}

# ── warn with the colours empty (round L) ──────────────────────────────────

@test "colours: warn with the colours empty writes no escape and no text twice" {
  unset CLICOLOR_FORCE
  source_cli
  _colours_plain
  run warn "Run ${BOLD}cleat trust${RESET} first ${DIM}(a note)${RESET}"
  assert_output "  ! Run cleat trust first (a note)"
  run warn_row "one ${RESET}two"
  assert_output "    ! one two"
  # With NO_COLOR the bold stays and the amber goes: no amber is turned on
  # again after the reset inside it.
  BOLD='\033[1m'
  RESET='\033[0m'
  run warn "a ${BOLD}b${RESET} c"
  assert_output $'  ! a \033[1mb\033[0m c\033[0m'
}

# ── The helpers write plain logs ───────────────────────────────────────────

# Each helper cleat leaves running, started as cleat starts it with the
# colours forced, writes a coloured line at its first step (the trap it sets
# first, stood in by a function that prints and ends the helper). Its log
# holds the line with no escape.
_col_helper_log() {
  local log="$1"
  shift
  (
    trap() { echo -e "  ${AMBER}! probe${RESET} ${DIM}aside${RESET}"; exit 0; }
    "$@"
  ) >> "$log" 2>&1 < /dev/null
}

@test "colours: every helper cleat leaves running writes its log plain under the force" {
  source_cli
  local h log
  mkdir -p "$TEST_TEMP/clip"
  for h in "_clipboard_watcher $TEST_TEMP/clip true c" \
           "_clipimg_watcher $TEST_TEMP/clip c" \
           "_browser_watcher $TEST_TEMP/clip true c auto 0" \
           "_hook_bridge_watcher $TEST_TEMP/hooks.jsonl $TEST_TEMP c" \
           "_auth_callback_proxy 1 c $TEST_TEMP/proxy-log" \
           "_open_supervisor"; do
    log="$TEST_TEMP/log.${h%% *}"
    : > "$log"
    # shellcheck disable=SC2086
    _col_helper_log "$log" $h
    run cat "$log"
    assert_output --partial "! probe aside"
    run grep -c $'\033' "$log"
    assert_output 0
  done
  # The CLI around them keeps its colours: the force is in force here.
  run echo -e "${AMBER}x${RESET}"
  assert_output $'\033[38;5;214mx\033[0m'
}

# A session under the stand-in with the colours forced: the logs of its
# helpers hold no escape.
@test "colours: after a session under the force the logs of its helpers hold no escape" {
  _col_fakes
  _col_project
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/fakes/xclip"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/fakes/xdg-open"
  printf '[caps]\ngit\nhooks\n' > "$TEST_TEMP/project/.cleat"
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}\n' > "$HOME/.claude/settings.json"
  export CLICOLOR_FORCE=1
  _col_cleat "$TEST_TEMP/session.out" start
  # The session printed its colours: the force reached it.
  run grep -c $'\033\\[0;32m' "$TEST_TEMP/session.out"
  run test "$output" -ge 1
  assert_success
  local logs
  logs="$(find "$XDG_CONFIG_HOME" "$HOME" -name '*.log' -o -name '*-log' 2>/dev/null)"
  run grep -l $'\033' $logs /dev/null
  assert_output ""
}

# ── At a terminal ──────────────────────────────────────────────────────────
# The walks run at a real pseudo-terminal, where cleat's own decision gives
# the colours. The force of the common setup is taken away in each, so what
# is seen is that decision and nothing of the tree's.

_col_pty() {
  load "../pty/pty"
  _pty_setup
  unset CLICOLOR_FORCE NO_COLOR
}

@test "colours: at a terminal the colours are written by default" {
  _col_pty
  run pty_walk 110x160 help -- exit
  assert_success
  run pty_styles end
  assert_output --partial "[fg=cyan] ┌"
  assert_output --partial "[fg=green] start"
  assert_output --partial "[fg=red] nuke"
  assert_output --partial "[bold] USAGE"
  assert_output --partial "[dim]"
}

@test "colours: at a terminal NO_COLOR takes the colours and keeps bold and dim" {
  _col_pty
  export NO_COLOR=1
  run pty_walk 110x160 help -- exit
  assert_success
  run pty_styles end
  refute_output --partial "fg="
  assert_output --partial "[bold] ┌"
  assert_output --partial "[bold] USAGE"
  assert_output --partial "[dim]"
  run pty_frame end
  assert_output --partial "    start   [box]      Build + run + launch Claude (all-in-one)"
}

@test "colours: a terminal that says it is dumb gets no escape of colour or attribute" {
  _col_pty
  PTY_TERM=dumb
  PTY_LINE_WRAPS=1
  run pty_walk 110x160 help -- exit
  assert_success
  run pty_styles end
  assert_output ""
  run pty_frame end
  assert_output --partial "  USAGE"
}

@test "colours: at a terminal NO_COLOR wins over CLICOLOR_FORCE" {
  _col_pty
  export NO_COLOR=1 CLICOLOR_FORCE=1
  run pty_walk 110x160 help -- exit
  assert_success
  run pty_styles end
  refute_output --partial "fg="
  assert_output --partial "[bold] USAGE"
}

@test "colours: a screen under NO_COLOR keeps its bold and dim and loses every colour" {
  _col_pty
  export NO_COLOR=1
  run pty_walk 24x80 egress -- frame snap:front key:q exit
  assert_success
  run pty_styles front
  refute_output --partial "fg="
  # The title is bold, the parenthesis dim, the row under the cursor bold.
  assert_line "r2 c3-14 [bold] Cleat egress"
  assert_output --partial "[dim] (what every box may reach)"
  run pty_frame front
  assert_line --index 3 "  ▸ ● No limits           any site, nothing blocked                       now"
  assert_line --index 4 "    ○ Development tools   GitHub, npm, PyPI, apt and the usual registries"
}

# --no-colour of ptycheck lets no walk off a rule: a walk with its colours
# held to the grammar with no colour breaks it.
@test "colours: the grammar with no colour refuses a walk that has its colours" {
  _col_pty
  run pty_walk 24x80 egress -- frame snap:front key:q exit
  assert_success
  run pty_check frames --grammar --no-colour
  assert_failure 1
  assert_output --partial "the ▸ at row 6 column 3 is not no colour in column 3"
  run pty_check frames --grammar
  assert_success
}
