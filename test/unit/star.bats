#!/usr/bin/env bats
# ── The line that asks for a star (_maybe_ask_for_star) ─────────────────────
#
# Shown once per install: at the clean end of the fourth session of Claude Code
# on a terminal. A clean end is one with a status of 0 and no note of its own
# in exec_claude. The count and the mark are two files of the state folder. The
# mark is made before the first row is written, by an exclusive create. The
# line waits for a later clean end where this launch showed news or an offer
# and where this end printed a warning or an error. In doubt it is silent.
#
# _is_tty is false under bats (output is captured), so a test of the line says
# yes itself. The suite runs on runners that export CI=true, under which the
# line is silent by its own rule, so the setup takes that variable away.
load "../setup"
load "../lib/egress_fixtures"

setup() {
  _common_setup
  unset CI
  use_docker_stub
  source_cli
  _BOX=main
  _host_clip_cmd() { echo ""; }
  _is_tty() { return 0; }
  mkdir -p "$CLEAT_STATE_DIR"
}
teardown() { _common_teardown; }

ROW1="Enjoying Cleat? A star helps others find it: github.com/cleatdev/cleat"

# One session of the stub's Claude Code from its launch to its end.
end_session() { exec_claude "test-ctr" --dangerously-skip-permissions; }

# The count as it stands, without a word where there is none.
count_is() {                             # <text>
  run cat "$STAR_COUNT_FILE"
  assert_output "$1"
}

refute_line_shown() {
  refute_output --partial "A star helps"
  refute_output --partial "github.com/cleatdev/cleat"
}

refute_mark() {
  run test -e "$STAR_SHOWN_FILE"
  assert_failure
}

assert_mark() {
  run test -f "$STAR_SHOWN_FILE"
  assert_success
}

# The function alone in a child of this bash that read a copy without its
# strict mode, for what would hang the test if it broke. The state is the
# test's own.
star_child() {                           # <bound> <code>
  local copy="$TEST_TEMP/star-src.bash"
  [ -f "$copy" ] || sed 's/^set -euo pipefail$/:/' "$CLI" > "$copy"
  _portable_timeout "$1" env STAR_C="$STAR_COUNT_FILE" STAR_S="$STAR_SHOWN_FILE" \
    "$BASH" -c '
      source "$1" || exit 90
      STAR_COUNT_FILE="$STAR_C"
      STAR_SHOWN_FILE="$STAR_S"
      _is_tty() { return 0; }
      eval "$2"' _ "$copy" "$2"
}

# ── The fourth clean end ────────────────────────────────────────────────────

@test "star: three clean ends are counted and say nothing of a star" {
  local i
  for i in 1 2 3; do
    run end_session
    assert_success
    assert_output --partial "Session ended"
    refute_line_shown
    printf '%s\n' "$i" > "$TEST_TEMP/want"
    run cmp "$TEST_TEMP/want" "$STAR_COUNT_FILE"
    assert_success
    refute_mark
  done
}

@test "star: the fourth clean end prints an empty line and one dim row as its last text" {
  local i
  for i in 1 2 3; do run end_session; done
  ( end_session ) > "$TEST_TEMP/out" 2>&1
  tail -n 3 "$TEST_TEMP/out" > "$TEST_TEMP/tail"
  run sed -n 1p "$TEST_TEMP/tail"
  assert_output --partial "Session ended"
  sed 1d "$TEST_TEMP/tail" > "$TEST_TEMP/rows"
  printf '\n    \033[2m%s\033[0m\n' "$ROW1" > "$TEST_TEMP/want"
  run diff "$TEST_TEMP/want" "$TEST_TEMP/rows"
  assert_success
  assert_output ""
  count_is 4
  assert_mark
}

@test "star: with the colours off the row is plain text of at most 78 columns" {
  unset CLICOLOR_FORCE
  source_cli
  _is_tty() { return 0; }
  _host_clip_cmd() { echo ""; }
  printf '3\n' > "$STAR_COUNT_FILE"
  ( end_session ) > "$TEST_TEMP/out" 2>&1
  tail -n 2 "$TEST_TEMP/out" > "$TEST_TEMP/rows"
  printf '\n    %s\n' "$ROW1" > "$TEST_TEMP/want"
  run diff "$TEST_TEMP/want" "$TEST_TEMP/rows"
  assert_success
  assert_output ""
  run awk '{ if (length($0) > m) m = length($0) } END { print (m + 0 <= 78 && m > 0) ? "fits" : m }' "$TEST_TEMP/rows"
  assert_output "fits"
}

@test "star: the fifth clean end says nothing of a star" {
  local i
  for i in 1 2 3 4; do run end_session; done
  assert_output --partial "$ROW1"
  run end_session
  assert_success
  assert_output --partial "Session ended"
  refute_line_shown
  assert_mark
  count_is 4
}

@test "star: once the mark stands an end counts nothing any more" {
  printf '2\n' > "$STAR_COUNT_FILE"
  : > "$STAR_SHOWN_FILE"
  run end_session
  assert_success
  refute_line_shown
  count_is 2
}

@test "star: a session with no conversation is counted like any other" {
  run end_session
  assert_output --partial "no conversation to resume"
  count_is 1
}

# ── What is no clean end ────────────────────────────────────────────────────

@test "star: an end with a status other than 0 neither counts nor shows the line" {
  local s
  printf '3\n' > "$STAR_COUNT_FILE"
  for s in 1 130 137 143; do
    export DOCKER_EXIT_CODE="$s"
    run end_session
    refute_line_shown
    count_is 3
    refute_mark
  done
}

@test "star: a refusal that leaves the status at 0 neither counts nor shows the line" {
  printf '3\n' > "$STAR_COUNT_FILE"
  _account_attach_gate() { return 1; }
  run end_session
  assert_failure
  refute_line_shown
  count_is 3
  refute_mark
}

@test "star: a session cancelled before it began neither counts nor shows the line" {
  printf '3\n' > "$STAR_COUNT_FILE"
  _exec_claude_prepare_account() { _EC_INT=1; }
  run end_session
  assert_success
  refute_output --partial "Session ended"
  refute_line_shown
  count_is 3
  refute_mark
}

# A session a live switch can reopen, after the form of rl_setup and
# rl_exec_script of exec_claude.bats. $TEST_TEMP/plan holds one row for each
# exec of Claude Code: its status and the ticket it leaves (ready or req).
switch_setup() {
  CN="cleat-star-01"
  SID="d7b73579-1111-2222-3333-444455556666"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  mkdir -p "$_RESOLVED_PROJECT"
  local sdir
  sdir="$(_sessions_key_dir "$_RESOLVED_PROJECT" main)"
  mkdir -p "$sdir" "$CLEAT_RUN_DIR/$CN"
  printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$sdir/$SID.jsonl"
  mock_docker_ps "$CN"
  _is_interactive() { return 0; }
  _account_sync_out() { return 0; }
  _HANDOFF_T1_WAIT_S=1
  _handoff_t1_pause() { sleep 0.2; }
  export ST_N="$TEST_TEMP/execs" ST_PLAN="$TEST_TEMP/plan" ST_RUN="$CLEAT_RUN_DIR/$CN" ST_BY="$$" ST_SID="$SID" ST_TO=default
  printf '#!/usr/bin/env bash\n' > "$TEST_TEMP/exec.sh"
  cat >> "$TEST_TEMP/exec.sh" <<'SH'
flat="$(printf '%s ' "$@" | tr '\n' ' ')"
case "$flat" in *clip-daemon*) ;; *) exit 0 ;; esac
n=$(cat "$ST_N" 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > "$ST_N"
id=""
for a in "$@"; do
  case "$a" in CLEAT_EXEC_ID=*) id="${a#CLEAT_EXEC_ID=}" ;; esac
done
set -- $(sed -n "${n}p" "$ST_PLAN")
st=""
case "${2:-}" in ready) st=ready ;; req) st=requested ;; esac
if [ -n "$st" ] && [ -n "$id" ]; then
  printf 'v=1\nstate=%s\nby=%s\nat=%s\nsid=%s\nto=%s\n' "$st" "$ST_BY" "$(date +%s)" "$ST_SID" "$ST_TO" > "$ST_RUN/.handoff.$id"
fi
exit "${1:-0}"
SH
  chmod +x "$TEST_TEMP/exec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/exec.sh"
}

switch_plan() { printf '%s\n' "$@" > "$TEST_TEMP/plan"; echo 0 > "$ST_N"; }

@test "star: a session a live switch reopened is one end" {
  switch_setup
  switch_plan "143 ready" "0"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  assert_output --partial "Session ended"
  run cat "$ST_N"
  assert_output "2"
  count_is 1
}

@test "star: a switch that did not reopen the session neither counts nor shows the line" {
  switch_setup
  printf '3\n' > "$STAR_COUNT_FILE"
  # Unfinished: the ticket never got ready.
  ST_TO=work
  switch_plan "143 req"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "The account switch did not finish"
  refute_line_shown
  count_is 3
  ST_TO=default
  # Interrupted: a signal in the wait of the reopened session, status 0.
  switch_plan "143 ready" "0"
  _exec_claude_prepare_account() { if [ "$_ec_relaunch" = 1 ]; then _EC_INT=1; fi; }
  run exec_claude "$CN" --dangerously-skip-permissions
  refute_output --partial "Session ended"
  refute_line_shown
  run cat "$ST_N"
  assert_output "1"
  count_is 3
  _exec_claude_prepare_account() { :; }
  # The egress check of the reopened session refused, status 0.
  switch_plan "143 ready" "0"
  _egress_require() {
    [ "$(cat "$ST_N")" = 1 ] || return 0
    echo "REFUSED BY EGRESS"
    return 1
  }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_failure
  assert_output --partial "REFUSED BY EGRESS"
  refute_line_shown
  run cat "$ST_N"
  assert_output "1"
  count_is 3
  _egress_require() { return 0; }
  # The box went away in the switch.
  switch_plan "143 ready" "0"
  is_running() { return 1; }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "The box stopped during the account switch"
  refute_line_shown
  count_is 3
  refute_mark
}

@test "star: the end of cleat shell and cleat stop count nothing" {
  mkdir -p "$TEST_TEMP/project"
  mock_docker_ps "$(container_name_for "$TEST_TEMP/project")"
  _host_open_cmd() { echo ""; }
  printf '3\n' > "$STAR_COUNT_FILE"
  run cmd_shell "$TEST_TEMP/project"
  assert_success
  refute_line_shown
  count_is 3
  run cmd_stop "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Session ended"
  refute_line_shown
  count_is 3
  refute_mark
}

# ── Who reads ───────────────────────────────────────────────────────────────

@test "star: off a terminal no end counts and no line is shown" {
  source_cli
  _host_clip_cmd() { echo ""; }
  local i
  for i in 1 2 3 4 5; do
    run end_session
    assert_success
    assert_output --partial "Session ended"
    refute_line_shown
  done
  run test -e "$STAR_COUNT_FILE"
  assert_failure
  refute_mark
}

@test "star: in a CI job on a terminal no end counts and no line is shown" {
  local v
  for v in true 1 false; do
    export CI="$v"
    run end_session
    assert_success
    refute_line_shown
    run test -e "$STAR_COUNT_FILE"
    assert_failure
    refute_mark
  done
  printf '3\n' > "$STAR_COUNT_FILE"
  run end_session
  refute_line_shown
  count_is 3
  # An empty one is no CI job.
  export CI=""
  run end_session
  assert_output --partial "$ROW1"
  unset CI
}

# ── It waits ────────────────────────────────────────────────────────────────

# This end is silent with the count at 4 and nothing marked. The next clean
# end, of a launch with no news, prints the line.
line_waited() {
  refute_line_shown
  count_is 4
  refute_mark
}

# The functions of the news are called without run, which would lose the flag
# in its subshell.
@test "star: the line waits where this launch showed the release news" {
  printf '3\n' > "$STAR_COUNT_FILE"
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _maybe_show_release_highlight > "$TEST_TEMP/news" 2>&1
  run cat "$TEST_TEMP/news"
  assert_output --partial "New in v"
  run end_session
  assert_success
  line_waited
  _LAUNCH_NEWS=0
  run end_session
  assert_output --partial "$ROW1"
  assert_mark
}

@test "star: the line waits where this launch offered an update of Cleat" {
  printf '3\n' > "$STAR_COUNT_FILE"
  mkdir -p "$TEST_TEMP/up/.git"
  REPO_DIR="$TEST_TEMP/up"
  _repo_is_clean() { return 0; }
  _is_brew_managed() { return 1; }
  unset CLEAT_SKIP_CLI_UPDATE CLEAT_NO_UPDATE_CHECK
  echo "$(date +%s) 99.0.0" > "$UPDATE_CHECK_FILE"
  _maybe_prompt_cli_update > "$TEST_TEMP/news" 2>&1 <<< "n"
  run cat "$TEST_TEMP/news"
  assert_output --partial "Cleat update available"
  run end_session
  assert_success
  line_waited
  _LAUNCH_NEWS=0
  run end_session
  assert_output --partial "$ROW1"
  assert_mark
}

@test "star: the line waits where this launch offered an update of Claude Code" {
  printf '3\n' > "$STAR_COUNT_FILE"
  image_exists() { return 0; }
  _image_claude_version() { echo "2.1.40"; }
  unset CLEAT_NO_CLAUDE_UPDATE_CHECK
  CLEAT_FORCE_CLAUDE_CHECK=1
  CLEAT_FAKE_REMOTE_CLAUDE="2.1.149"
  _maybe_prompt_claude_update > "$TEST_TEMP/news" 2>&1 <<< "n"
  run cat "$TEST_TEMP/news"
  assert_output --partial "New Claude Code available"
  run end_session
  assert_success
  line_waited
  _LAUNCH_NEWS=0
  run end_session
  assert_output --partial "$ROW1"
  assert_mark
}

@test "star: the line waits under a warning of this end" {
  printf '3\n' > "$STAR_COUNT_FILE"
  mkdir -p "$CLEAT_ACCOUNTS_DIR/work" "$CLEAT_RUN_DIR/test-ctr/auth"
  printf '{"claudeAiOauth":{"accessToken":"at-A","refreshToken":"rt-A","expiresAt":1789028800000}}\n' \
    > "$CLEAT_RUN_DIR/test-ctr/auth/.credentials.json"
  _box_account_write test-ctr work
  _account_sync_out() { return 1; }
  run end_session
  assert_success
  assert_output --partial "was not saved to"
  line_waited
  _account_sync_out() { return 0; }
  run end_session
  assert_output --partial "$ROW1"
  assert_mark
}

# A caged box that runs, after the form of caged_create and caged_running of
# egress_gateway.bats.
caged_session() {
  mock_egress_caged_launch
  mkdir -p "$TEST_TEMP/project"
  CN="$(container_name_for "$TEST_TEMP/project")"
  egress_box_names
  mock_docker_images "cleat"
  caged_box
  mock_docker_ps "$CN"
  mock_docker_ps_a "$CN"
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  _is_interactive() { return 0; }
  _wait_for_coder_remap() { true; }
}

@test "star: the line waits under an error of this end that is no warning" {
  caged_session
  # The gateway refuses one handshake in the session and denies nothing by
  # policy, after the form of session_appends of egress_gateway.bats.
  mkdir -p "$DOCKER_MOCK_DIR/cp/$GW"
  : > "$DOCKER_MOCK_DIR/cp/$GW/denials.log"
  mock_gw_admin log-state "ok log-state 1 0"
  cat > "$TEST_TEMP/sessexec.sh" <<SH
#!/usr/bin/env bash
case " \$* " in
  *" claude "*)
    printf '2026-09-26T10:00:05Z code=sni sub=sni-mismatch origin=box host=github.com port=443 trunc=0\n' >> "$DOCKER_MOCK_DIR/cp/$GW/denials.log" ;;
esac
exec "$TEST_TEMP/gwexec.sh" "\$@"
SH
  chmod +x "$TEST_TEMP/sessexec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/sessexec.sh"
  # The two docker lists name the box alone, so the gateway would read as
  # missing and its own row would let the line wait instead.
  _egress_gateway_state() { printf healthy; }
  printf '3\n' > "$STAR_COUNT_FILE"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  assert_output --partial "Session ended"
  assert_output --partial "1 connection was refused because the handshake did not match the tunnel"
  refute_output --partial "! "
  refute_output --partial "Gateway"
  line_waited
}

@test "star: the line waits under the red row of a gateway that is gone" {
  local st
  caged_session
  # An end with no report but the row, which is written by a plain echo.
  _egress_denials_copy() { return 1; }
  is_running() { return 0; }
  _egress_gateway_state() { printf '%s' "$GW_STATE"; }
  for st in stopped displaced missing; do
    GW_STATE="$st"
    printf '3\n' > "$STAR_COUNT_FILE"
    run exec_claude "$CN" --dangerously-skip-permissions
    assert_success
    assert_output --partial "Session ended"
    assert_output --partial "Gateway $st"
    refute_output --partial "! "
    line_waited
  done
}

@test "star: a warning from before this end does not let the line wait" {
  printf '3\n' > "$STAR_COUNT_FILE"
  warn "something at the start" > "$TEST_TEMP/warned"
  error "something else at the start" >> "$TEST_TEMP/warned"
  run printf '%s' "$_END_WARNED"
  assert_output "1"
  run end_session
  assert_success
  assert_output --partial "$ROW1"
  assert_mark
}

# ── The state ───────────────────────────────────────────────────────────────

@test "star: anything at the name of the mark means the line was shown" {
  local kind
  for kind in file folder fifo link; do
    STAR_COUNT_FILE="$TEST_TEMP/m-$kind/star_count"
    STAR_SHOWN_FILE="$TEST_TEMP/m-$kind/star_shown"
    mkdir -p "$TEST_TEMP/m-$kind"
    printf '2\n' > "$STAR_COUNT_FILE"
    case "$kind" in
      file) : > "$STAR_SHOWN_FILE" ;;
      folder) mkdir "$STAR_SHOWN_FILE" ;;
      fifo) mkfifo "$STAR_SHOWN_FILE" ;;
      link) : > "$TEST_TEMP/elsewhere"; ln -s "$TEST_TEMP/elsewhere" "$STAR_SHOWN_FILE" ;;
    esac
    run star_child 20 '_maybe_ask_for_star "" 0'
    assert_success
    assert_output ""
    count_is 2
  done
}

@test "star: a link that leads nowhere at the name of the mark means the line was shown" {
  printf '2\n' > "$STAR_COUNT_FILE"
  ln -s "$TEST_TEMP/nowhere" "$STAR_SHOWN_FILE"
  run _maybe_ask_for_star "" 0
  assert_success
  assert_output ""
  count_is 2
  run test -e "$TEST_TEMP/nowhere"
  assert_failure
}

@test "star: a count that is a link is neither read nor written" {
  printf '3\n' > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$STAR_COUNT_FILE"
  run end_session
  assert_success
  refute_line_shown
  refute_mark
  run cat "$TEST_TEMP/elsewhere"
  assert_output "3"
  run test -L "$STAR_COUNT_FILE"
  assert_success
}

@test "star: a count that is a folder or a FIFO holds no prompt and shows nothing" {
  mkfifo "$STAR_COUNT_FILE"
  run star_child 20 '_maybe_ask_for_star "" 0'
  assert_success
  assert_output ""
  run test -p "$STAR_COUNT_FILE"
  assert_success
  refute_mark
  STAR_COUNT_FILE="$TEST_TEMP/folder"
  mkdir "$STAR_COUNT_FILE"
  run star_child 20 '_maybe_ask_for_star "" 0'
  assert_success
  assert_output ""
  refute_mark
}

@test "star: a count the user may not read is silence and stays as it is" {
  [ "$(id -u)" != 0 ] || skip "root reads a file without its read bit"
  printf '3\n' > "$STAR_COUNT_FILE"
  chmod 000 "$STAR_COUNT_FILE"
  run _maybe_ask_for_star "" 0
  assert_success
  assert_output ""
  refute_mark
  chmod 600 "$STAR_COUNT_FILE"
  count_is 3
}

@test "star: a count that is not one digit from 1 to 4 starts again" {
  local long three t
  long="$(printf '3%.0s' {1..5000})"
  # A three of the Arabic script.
  three="$(printf '\331\243')"
  for t in "" 0 5 08 44 x " 3" "3 " "$long" "$three"; do
    printf '%s\n' "$t" > "$STAR_COUNT_FILE"
    run _maybe_ask_for_star "" 0
    assert_success
    assert_output ""
    count_is 1
    refute_mark
  done
}

@test "star: a digit of another script starts the count again under a natural locale" {
  local nat
  nat="$(ui_natural_locale)"
  [ -n "$nat" ] || skip "no natural-language UTF-8 locale on this host"
  printf '\331\243\n' > "$STAR_COUNT_FILE"
  LC_ALL="$nat" run star_child 20 '_maybe_ask_for_star "" 0'
  assert_success
  assert_output ""
  count_is 1
}

@test "star: a state folder that is missing is silence and is not made" {
  STAR_COUNT_FILE="$TEST_TEMP/gone/star_count"
  STAR_SHOWN_FILE="$TEST_TEMP/gone/star_shown"
  run _maybe_ask_for_star "" 0
  assert_success
  assert_output ""
  run test -e "$TEST_TEMP/gone"
  assert_failure
}

@test "star: a mark that cannot be made is silence at every end" {
  local i
  printf '4\n' > "$STAR_COUNT_FILE"
  : > "$TEST_TEMP/plain"
  STAR_SHOWN_FILE="$TEST_TEMP/plain/star_shown"
  for i in 1 2 3; do
    run _maybe_ask_for_star "" 0
    assert_success
    assert_output ""
    count_is 4
  done
}

@test "star: a count that cannot be written is silence though the mark could be made" {
  : > "$TEST_TEMP/plain"
  STAR_COUNT_FILE="$TEST_TEMP/plain/star_count"
  _STAR_AT=1
  run _maybe_ask_for_star "" 0
  assert_success
  assert_output ""
  refute_mark
}

@test "star: of two calls for the mark one alone makes it" {
  run _star_mark
  assert_success
  assert_mark
  run _star_mark
  assert_failure
  assert_output ""
}

@test "star: the mark stands before the first row is written" {
  printf '4\n' > "$STAR_COUNT_FILE"
  echo() {
    if [[ ! -e "$STAR_SHOWN_FILE" ]]; then builtin echo "A ROW BEFORE THE MARK"; fi
    builtin echo "$@"
  }
  run _maybe_ask_for_star "" 0
  unset -f echo
  assert_success
  assert_output --partial "$ROW1"
  refute_output --partial "BEFORE THE MARK"
}

# No entry of the registry selects this one: it is a race and goes red by
# chance for other breaks too. Each round has a folder of its own.
@test "star: twenty ends at once show the line once" {
  export STAR_ROOT="$TEST_TEMP/rounds"
  mkdir -p "$STAR_ROOT"
  run star_child 120 '
    r=0
    while [ "$r" -lt 10 ]; do
      r=$((r + 1))
      d="$STAR_ROOT/$r"
      mkdir -p "$d"
      printf "3\n" > "$d/star_count"
      STAR_COUNT_FILE="$d/star_count"
      STAR_SHOWN_FILE="$d/star_shown"
      i=0
      while [ "$i" -lt 20 ]; do
        i=$((i + 1))
        _maybe_ask_for_star "" 0 > "$d/out.$i" 2>&1 &
      done
      wait
      cat "$d"/out.* | grep -c "A star helps"
    done'
  assert_success
  assert_output "1
1
1
1
1
1
1
1
1
1"
}

# ── Strict mode ─────────────────────────────────────────────────────────────

# The real file under set -euo pipefail, so a step that fails would end the
# child before its last word.
strict_child() {                         # <code>
  run _portable_timeout 30 env STAR_C="$STAR_COUNT_FILE" STAR_S="$STAR_SHOWN_FILE" \
    "$BASH" -c '
      source "$1"
      STAR_COUNT_FILE="$STAR_C"
      STAR_SHOWN_FILE="$STAR_S"
      _is_tty() { return 0; }
      case "$-" in *e*) ;; *) echo "NOT STRICT" ;; esac
      eval "$2"
      echo "WENT ON" >&2' _ "$CLI" "$1"
  assert_success
  refute_output --partial "NOT STRICT"
}

@test "star: every step that can fail leaves a strict shell going on" {
  # The four ends in one shell, each with the status 0.
  strict_child 'for i in 1 2 3 4 5; do _maybe_ask_for_star "" 0; done'
  assert_line --partial "$ROW1"
  assert_line "WENT ON"
  # The empty line, the row and the last word of the child.
  run grep -c "" <<< "$output"
  assert_output "3"
  # A count with no newline behind its digit counts.
  STAR_COUNT_FILE="$TEST_TEMP/a_count"
  STAR_SHOWN_FILE="$TEST_TEMP/a_shown"
  printf '1' > "$STAR_COUNT_FILE"
  strict_child '_maybe_ask_for_star "" 0'
  assert_output "WENT ON"
  count_is 2
  # A mark that cannot be made.
  : > "$TEST_TEMP/plain"
  printf '4\n' > "$STAR_COUNT_FILE"
  STAR_SHOWN_FILE="$TEST_TEMP/plain/star_shown"
  strict_child '_maybe_ask_for_star "" 0'
  assert_output "WENT ON"
  # A folder that is gone.
  STAR_COUNT_FILE="$TEST_TEMP/gone/star_count"
  STAR_SHOWN_FILE="$TEST_TEMP/gone/star_shown"
  strict_child '_maybe_ask_for_star "" 0'
  assert_output "WENT ON"
  # An end that is not clean.
  strict_child '_maybe_ask_for_star switching 0; _maybe_ask_for_star "" 137; _maybe_ask_for_star'
  assert_output "WENT ON"
}

@test "star: a print to a terminal that went away leaves a strict shell going on" {
  printf '4\n' > "$STAR_COUNT_FILE"
  strict_child '_maybe_ask_for_star "" 0 >&-'
  assert_output "WENT ON"
  assert_mark
}

@test "star: the row is written in a shell of its own" {
  # The bash of a Mac keeps the bytes of a write that failed, so a guard behind
  # the rows is not enough there. No closed output shows that on Linux. So the
  # level of the shell that writes each line is held: one below its caller. The
  # count stands at 4 already, so its own write adds no line here.
  local want=$((BASH_SUBSHELL + 1))
  printf '4\n' > "$STAR_COUNT_FILE"
  echo() { builtin echo "$BASH_SUBSHELL" >> "$TEST_TEMP/levels"; builtin echo "$@"; }
  _maybe_ask_for_star "" 0 > /dev/null
  unset -f echo
  run cat "$TEST_TEMP/levels"
  assert_output "$(printf '%s\n' "$want" "$want")"
}
