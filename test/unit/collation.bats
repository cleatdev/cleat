#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# The collation pin at the top of bin/cleat.
#
# bash reads a range of a pattern by the collation of the locale. Under a
# natural-language UTF-8 locale bash 3.2 takes an upper case letter and a
# letter with an accent in a range of case, [[ == ]] and an expansion. Every
# bash takes a letter with an accent (and a digit range a superscript two) in
# a range of [[ =~ ]]. The tests of the tree run under C.UTF-8, where
# none of it happens. So every test here runs under a natural-language locale
# the host has (ui_natural_locale), once by LANG and once by LC_ALL. A host
# that has none skips them.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup
  export HOME="$TEST_TEMP/home"
  mkdir -p "$HOME/.claude"
  export XDG_CONFIG_HOME="$TEST_TEMP/xdg-config"
  export CLEAT_CONFIG_DIR="$XDG_CONFIG_HOME/cleat"
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/project"
  NAT="$(ui_natural_locale)"
  [ -n "$NAT" ] || skip "no natural-language UTF-8 locale on this host"
}

teardown() {
  _common_teardown
}

# Every locale variable of POSIX and the ones glibc adds, as options of env
# that take it out of a child's environment: a test that sets one of them
# itself does so after them. Whatever the caller had (a runner with LC_ALL
# set, which test.sh moves into LANG and the five categories, or a Linux
# desktop whose regional formats differ from its language: LC_PAPER,
# LC_MEASUREMENT and their kin, LANGUAGE beside them) then reaches no child,
# so a test that reads the locale of a child reads only what it set.
CL_NO_LOCALE=(-u LANG -u LC_ALL -u LC_COLLATE -u LC_CTYPE -u LC_MESSAGES -u LC_MONETARY -u LC_NUMERIC -u LC_TIME
  -u LC_PAPER -u LC_NAME -u LC_ADDRESS -u LC_TELEPHONE -u LC_MEASUREMENT -u LC_IDENTIFICATION -u LANGUAGE)

# _cl_bin lang|all ARGS...: the real binary with the natural locale in LANG
# (LC_ALL unset) or in LC_ALL, from the project folder, within CL_SECS seconds
# (10).
_cl_bin() {
  local how="$1"
  shift
  local -a loc
  if [ "$how" = lang ]; then
    loc=("${CL_NO_LOCALE[@]}" "LANG=$NAT")
  else
    loc=("${CL_NO_LOCALE[@]}" "LC_ALL=$NAT")
  fi
  (cd "$TEST_TEMP/project" && _portable_timeout "${CL_SECS:-10}" env "${loc[@]}" \
    PATH="$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$CLI" "$@" < /dev/null)
}

# _cl_fn lang|all CODE: CODE in a child of this bash that sourced the CLI
# under the natural locale, the way the binary sees it.
_cl_fn() {
  local how="$1" code="$2" copy="$TEST_TEMP/cleat-src.bash"
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$copy"
  local -a loc
  if [ "$how" = lang ]; then
    loc=("${CL_NO_LOCALE[@]}" "LANG=$NAT")
  else
    loc=("${CL_NO_LOCALE[@]}" "LC_ALL=$NAT")
  fi
  env "${loc[@]}" "$BASH" -c 'source "$1" >/dev/null 2>&1; eval "$2"' _ "$copy" "$code"
}

@test "collation: a box name with an upper case or accented letter is refused under a natural locale" {
  local how w
  for how in lang all; do
    for w in My café; do
      run _cl_bin "$how" start "$w"
      assert_failure
      assert_output --partial "Invalid box name"
    done
  done
  run grep -c '^docker run' "$DOCKER_CALLS"
  assert_output 0
}

@test "collation: an account name with an upper case or accented letter is refused under a natural locale" {
  local how w
  for how in lang all; do
    for w in Work café; do
      run _cl_bin "$how" account "$w"
      assert_failure
      assert_output --partial "Invalid account name"
    done
  done
}

@test "collation: an egress host is folded or refused as in C under a natural locale" {
  local how
  for how in lang all; do
    rm -f "$XDG_CONFIG_HOME/cleat/config"
    run _cl_bin "$how" egress allow bücher.example
    assert_failure
    assert_output --partial "Not a pack or a host name"
    assert_output --partial "NON_ASCII"
    run _cl_bin "$how" egress allow GitHub.example
    assert_success
    run cat "$XDG_CONFIG_HOME/cleat/config"
    assert_output --partial "allow = github.example"
  done
}

@test "collation: a count with a superscript two is refused where a digit range checks it" {
  local how
  for how in lang all; do
    run _cl_bin "$how" config --cpus 2²
    assert_failure
    assert_output --partial "Invalid cpus value"
    # The range let it on to the arithmetic, which said a raw error of bash.
    refute_output --partial "syntax error"
    run _cl_bin "$how" config --memory 4²g
    assert_failure
    assert_output --partial "Invalid memory value"
    refute_output --partial "syntax error"
  done
}

@test "collation: the checks of what a box writes read ASCII ranges under a natural locale" {
  local how
  for how in lang all; do
    # The event name of a hook, the exec id of a handoff, the model name of a
    # transcript and a session id, each written by the box.
    run _cl_fn "$how" '_hook_event_name_ok Évent'
    assert_failure
    run _cl_fn "$how" '_hook_event_name_ok PreToolUse'
    assert_success
    run _cl_fn "$how" '_handoff_id_ok 0123456789AB'
    assert_failure
    run _cl_fn "$how" '_handoff_id_ok 0123456789ab'
    assert_success
    run _cl_fn "$how" '_sessions_id_shape ABCDEF12'
    assert_failure
    run _cl_fn "$how" '_sessions_id_shape abcdef12'
    assert_success
    printf '%s\n' '{"type":"assistant","role":"assistant","model":"claude-Öpus-5","usage":{}}' \
      '{"claude-Öpus-5[1m]":{}}' > "$TEST_TEMP/t.jsonl"
    run _cl_fn "$how" "_resume_model_carry '$TEST_TEMP/t.jsonl'"
    assert_success
    assert_output ""
    printf '%s\n' '{"type":"assistant","role":"assistant","model":"claude-opus-5","usage":{}}' \
      '{"claude-opus-5[1m]":{}}' > "$TEST_TEMP/t.jsonl"
    run _cl_fn "$how" "_resume_model_carry '$TEST_TEMP/t.jsonl'"
    assert_output "claude-opus-5[1m]"
  done
}

@test "collation: a host of a rendered egress policy reads an ASCII range under a natural locale" {
  local how
  for how in lang all; do
    run _cl_fn "$how" "_egress_policy_dir() { printf '%s' '$TEST_TEMP/pol'; }; _egress_render_policy c strict GitHub.com"
    assert_failure
    run _cl_fn "$how" "_egress_policy_dir() { printf '%s' '$TEST_TEMP/pol'; }; _egress_render_policy c strict github.com"
    assert_success
  done
}

@test "collation: docker gets the pinned collation and a box the locale the user had" {
  local envlog="$TEST_TEMP/docker-env" bin="$TEST_TEMP/envbin"
  mkdir -p "$bin"
  printf '#!/bin/sh\nenv | LC_ALL=C grep -E "^(LANG|LC_[A-Z]+)=" | LC_ALL=C sort >> "%s"\necho --- >> "%s"\nexec "%s/docker" "$@"\n' \
    "$envlog" "$envlog" "$MOCK_BIN" > "$bin/docker"
  chmod +x "$bin/docker"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf 'LANG\nLC_ALL\nLC_COLLATE\n' > "$TEST_TEMP/bare.env"
  cd "$TEST_TEMP/project"
  run _portable_timeout 10 env "${CL_NO_LOCALE[@]}" "LC_ALL=$NAT" LANG=C \
    PATH="$bin:$MOCK_BIN:$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$CLI" --env LANG --env LC_ALL --env LC_COLLATE \
    --env-file "$TEST_TEMP/bare.env" start < /dev/null
  # What every host tool sees: the collation pinned, LC_ALL moved and no
  # character type.
  run grep -c . "$envlog"
  refute_output 0
  run grep -c '^LC_ALL=' "$envlog"
  assert_output 0
  run grep -cv -e '^LC_COLLATE=C$' \
    -e "^LC_NUMERIC=$NAT\$" -e "^LC_TIME=$NAT\$" -e "^LC_MONETARY=$NAT\$" \
    -e '^---$' "$envlog"
  assert_output 0
  run grep -c '^LC_COLLATE=C$' "$envlog"
  refute_output 0
  run grep -cE '^(LANG|LC_CTYPE|LC_MESSAGES)=' "$envlog"
  assert_output 0
  # What the box gets: the values the user had, as before the pin.
  run grep '^docker run' "$DOCKER_CALLS"
  assert_output --partial "-e LANG=C "
  assert_output --partial "-e LC_ALL=$NAT "
  refute_output --partial "LC_COLLATE="
  refute_output --partial "LANG=$NAT"
}

@test "collation: the screen kit counts a glyph of three bytes as one column under the pin" {
  local how
  for how in lang all; do
    run _cl_fn "$how" '_ui_width "▸ ab"; printf "%s" "$_UI_T"'
    assert_output 4
    # bash itself still counts characters: the shell holds the character type.
    run _cl_fn "$how" 'x="▸ab"; printf "%s" "${#x}"'
    assert_output 3
  done
}

@test "collation: a LC_ALL the host lacks puts no line of cleat on stderr" {
  # bash 5 says its own line at its start, before cleat runs. cleat adds none.
  local own
  own="$(env "${CL_NO_LOCALE[@]}" LC_ALL=xx_NO.UTF-8 "$BASH" -c : 2>&1 | LC_ALL=C grep -c . || true)"
  run env "${CL_NO_LOCALE[@]}" LC_ALL=xx_NO.UTF-8 \
    PATH="$MOCK_BIN:$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$BASH" -c '"$1" --version 2>"$2" >/dev/null' _ "$CLI" "$TEST_TEMP/err"
  assert_success
  run cat "$TEST_TEMP/err"
  refute_output --partial "line "
  run grep -c . "$TEST_TEMP/err"
  assert_output "$own"
}

@test "collation: strict mode holds with no locale variable and with LC_ALL set and empty" {
  run env "${CL_NO_LOCALE[@]}" \
    PATH="$MOCK_BIN:$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" "$CLI" --version
  assert_success
  refute_output --partial "unbound variable"
  run env "${CL_NO_LOCALE[@]}" LC_ALL= \
    PATH="$MOCK_BIN:$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" "$CLI" --version
  assert_success
  refute_output --partial "unbound variable"
  run env "${CL_NO_LOCALE[@]}" LC_ALL= \
    PATH="$MOCK_BIN:$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" "$CLI" start BadName
  assert_failure
  assert_output --partial "Invalid box name"
  refute_output --partial "unbound variable"
}

@test "collation: the locale the user had is put back whole for a tool run as the user ran it" {
  local copy="$TEST_TEMP/cleat-src.bash"
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$copy"
  run env "${CL_NO_LOCALE[@]}" "LC_ALL=$NAT" LANG=C "$BASH" -c \
    'source "$1" >/dev/null 2>&1; (_cleat_locale_user; env) | LC_ALL=C grep -E "^(LANG|LC_[A-Z]+)=" | LC_ALL=C sort' _ "$copy"
  assert_success
  assert_output "LANG=C
LC_ALL=$NAT"
}

@test "collation: no text tool cleat starts is told a UTF-8 type, whatever the locale of the user" {
  local how t real bin="$TEST_TEMP/toolbin" log="$TEST_TEMP/tool-types" P
  P="$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '[caps]\ngit\n[setup]\necho hi\n[box.review.caps]\ngit\n' > "$P/.cleat"
  touch "$HOME/.gitconfig"
  # Each tool writes its name and the character type it is told, C where it
  # is told none, then becomes the real one.
  mkdir -p "$bin"
  for t in awk sed cut tr wc grep sort head tail paste basename dirname; do
    real="$(command -v "$t")"
    printf '#!/bin/sh\nprintf "%%s\\n" "%s ${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}" >> "%s"\nexec "%s" "$@"\n' \
      "$t" "$log" "$real" > "$bin/$t"
    chmod +x "$bin/$t"
  done
  unset CLEAT_TRUST_PROJECT
  CL_SECS=60
  for how in lang all; do
    rm -rf "$CLEAT_CONFIG_DIR/approved"
    printf '[caps]\ngit\n[setup]\necho hi\n[box.review.caps]\ngit\n' > "$P/.cleat"
    run _cl_bin "$how" trust --yes
    assert_success
    : > "$log"
    PATH="$bin:$PATH" run _cl_bin "$how" config --list
    assert_success
    PATH="$bin:$PATH" run _cl_bin "$how" config --disable git review
    assert_success
    PATH="$bin:$PATH" run _cl_bin "$how" --env ALPHA=1 start
    assert_success
    echo "$how"
    for t in awk tr basename; do
      run grep -c "^$t " "$log"
      refute_output 0
    done
    # Two sorts run in the locale of the user on purpose, both of the start:
    # the capabilities and the names of the env lines in the hash of the box.
    run grep -vE ' (C|POSIX)$' "$log"
    assert_output "sort $NAT
sort $NAT"
  done
}
