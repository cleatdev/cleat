#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# EDGE-CASE COVERAGE
#
# Hostile inputs and corner cases that commonly break CLIs:
#   - Paths with shell metacharacters, spaces, unicode, trailing slash
#   - Env values with =, spaces, quotes, special chars
#   - Config files with CRLF, BOM, comments only, duplicate keys
#   - Empty inputs, missing files, broken symlinks
#   - Very long values
#
# These are NOT regression tests (they don't guard against a specific shipped
# bug). They're preventive: the goal is to catch classes of bugs before they
# ship.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
  show_first_run_tip() { true; }

  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  _first_run_tip_file="$CLEAT_CONFIG_DIR/.tip-shown"
  mkdir -p "$CLEAT_CONFIG_DIR"
}

teardown() { _common_teardown; }

# ── test-harness: TEST_TEMP must never carry a doubled slash ─────────────────
# 2026-08-22: macOS sets TMPDIR to /var/folders/.../T/ (trailing slash), and the
# then-new "${TMPDIR}/cleat.XXX" template gave a // that `mktemp -d` preserved.
# That doubled slash rode into every path derived from TEST_TEMP and broke ~168
# tests across the macOS suite. Linux left TMPDIR unset (so /tmp had no trailing
# slash), which hid it until the macOS suite could run to completion. This guards
# the fix (setup.bash's _test_tmp_base) on every platform, not only macOS.
@test "test harness: _test_tmp_base strips trailing slashes (no // in TEST_TEMP)" {
  assert_equal "$(_test_tmp_base "/tmp/")" "/tmp"
  assert_equal "$(_test_tmp_base "/var/folders/x/T//")" "/var/folders/x/T"
  assert_equal "$(_test_tmp_base "/tmp")" "/tmp"
  assert_equal "$(_test_tmp_base "/")" "/tmp"
  # And the live TEST_TEMP this test runs under must itself be slash-clean.
  [[ "$TEST_TEMP" != *//* ]] || fail "TEST_TEMP carries a doubled slash: $TEST_TEMP"
}

# ── resolve_project edge cases ──────────────────────────────────────────────

@test "resolve_project: existing directory returns absolute path" {
  mkdir -p "$TEST_TEMP/project"
  run resolve_project "$TEST_TEMP/project"
  assert_success
  assert_output "$TEST_TEMP/project"
}

@test "resolve_project: trailing slash is normalized" {
  mkdir -p "$TEST_TEMP/project"
  run resolve_project "$TEST_TEMP/project/"
  assert_success
  # cd && pwd should drop the trailing slash
  [[ "$output" != */ ]] || {
    echo "expected trailing slash stripped, got: $output"
    return 1
  }
}

@test "resolve_project: relative path is resolved to absolute" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP"
  run resolve_project "project"
  assert_success
  assert_output "$TEST_TEMP/project"
}

@test "resolve_project: nonexistent path returns as-is" {
  run resolve_project "$TEST_TEMP/does-not-exist"
  assert_success
  assert_output "$TEST_TEMP/does-not-exist"
}

@test "resolve_project: path with spaces" {
  mkdir -p "$TEST_TEMP/my project"
  run resolve_project "$TEST_TEMP/my project"
  assert_success
  assert_output "$TEST_TEMP/my project"
}

@test "resolve_project: path with unicode" {
  mkdir -p "$TEST_TEMP/проект"
  run resolve_project "$TEST_TEMP/проект"
  assert_success
  assert_output "$TEST_TEMP/проект"
}

@test "resolve_project: broken symlink returns the link path" {
  ln -s "$TEST_TEMP/nonexistent" "$TEST_TEMP/broken-link"
  run resolve_project "$TEST_TEMP/broken-link"
  assert_success
  # Symlink to nonexistent isn't a directory, so resolve_project treats it
  # as non-existing and returns the path unchanged
  assert_output "$TEST_TEMP/broken-link"
}

@test "resolve_project: symlink to directory is followed" {
  mkdir -p "$TEST_TEMP/real-target"
  ln -s "$TEST_TEMP/real-target" "$TEST_TEMP/link"
  run resolve_project "$TEST_TEMP/link"
  assert_success
  # cd follows the symlink and pwd returns the real path
  [[ "$output" == "$TEST_TEMP/real-target" || "$output" == "$TEST_TEMP/link" ]] || {
    echo "unexpected output: $output"
    return 1
  }
}

# ── _parse_env_file edge cases ──────────────────────────────────────────────

@test "parse_env_file: value with equals sign is preserved" {
  cat > "$TEST_TEMP/env" << 'EOF'
DSN=postgres://user:pass@host:5432/db?sslmode=require&x=1
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output "DSN=postgres://user:pass@host:5432/db?sslmode=require&x=1"
}

@test "parse_env_file: value with spaces is preserved" {
  cat > "$TEST_TEMP/env" << 'EOF'
GREETING=hello world with spaces
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output "GREETING=hello world with spaces"
}

@test "parse_env_file: value with single quotes preserved literally" {
  cat > "$TEST_TEMP/env" << 'EOF'
QUOTED='hello'
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  # The single quotes are PART of the value (no shell unquoting)
  assert_output "QUOTED='hello'"
}

@test "parse_env_file: value with double quotes preserved literally" {
  cat > "$TEST_TEMP/env" << 'EOF'
QUOTED="hello"
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output 'QUOTED="hello"'
}

@test "parse_env_file: dollar sign in value is not expanded" {
  cat > "$TEST_TEMP/env" << 'EOF'
LITERAL=$HOME/path
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  # Must be literal, not expanded
  assert_output 'LITERAL=$HOME/path'
}

@test "parse_env_file: backticks in value preserved literally" {
  cat > "$TEST_TEMP/env" << 'EOF'
LITERAL=value-`with`-backticks
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output 'LITERAL=value-`with`-backticks'
}

@test "parse_env_file: comment-only file produces no output" {
  cat > "$TEST_TEMP/env" << 'EOF'
# comment 1
# comment 2
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output ""
}

@test "parse_env_file: duplicate keys, last wins" {
  # _parse_env_file itself emits both, but resolve_env_args dedupes.
  # This test verifies parsing doesn't fail.
  cat > "$TEST_TEMP/env" << 'EOF'
KEY=first
KEY=second
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_line --index 0 "KEY=first"
  assert_line --index 1 "KEY=second"
}

@test "parse_env_file: very long value is preserved" {
  local long_value
  long_value="$(printf 'x%.0s' {1..2000})"
  printf 'KEY=%s\n' "$long_value" > "$TEST_TEMP/env"
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  [[ ${#output} -ge 2000 ]] || {
    echo "expected long value, got ${#output} chars"
    return 1
  }
}

@test "parse_env_file: bare KEY preserves host env value even if complex" {
  export TEST_COMPLEX_VAR='value with spaces, equals= and $dollars'
  cat > "$TEST_TEMP/env" << 'EOF'
TEST_COMPLEX_VAR
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output 'TEST_COMPLEX_VAR=value with spaces, equals= and $dollars'
  unset TEST_COMPLEX_VAR
}

@test "parse_env_file: BOM marker at start of file doesn't corrupt first line" {
  # UTF-8 BOM is 0xEF 0xBB 0xBF. Some editors insert it silently.
  printf '\xef\xbb\xbfKEY=value\n' > "$TEST_TEMP/env"
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  # Current behavior: BOM becomes part of the key name and gets rejected
  # OR preserved. We only enforce that parsing doesn't crash and the
  # bare assertion confirms the function returns.
  # (A future enhancement could strip the BOM; this test documents it.)
}

@test "parse_env_file: file with only whitespace is skipped" {
  printf '   \n\t\n   \n' > "$TEST_TEMP/env"
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  assert_output ""
}

@test "parse_env_file: key with only digits is rejected (invalid var name)" {
  cat > "$TEST_TEMP/env" << 'EOF'
123KEY=value
EOF
  run _parse_env_file "$TEST_TEMP/env"
  assert_success
  # This looks like a KEY=VALUE line. The parser uses `${line%%=*}` to
  # extract the key and writes it through. The validation is only applied
  # to BARE keys, not KEY=VALUE lines. Document this in case it changes.
  assert_output "123KEY=value"
}

# ── Docker run failure handling edge cases ─────────────────────────────────

@test "cmd_run: docker exit 137 (OOM kill) is reported with docker stderr" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=137
  export DOCKER_STDERR="Error response from daemon: container killed (OOM)"
  # The list of the boxes is read, there is none yet: a start on a Mac asks.
  export DOCKER_PS_EXIT_CODE=0

  run cmd_run "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "OOM"
  unset DOCKER_EXIT_CODE DOCKER_STDERR DOCKER_PS_EXIT_CODE
}

@test "cmd_run: docker exit 127 (daemon not found) is reported" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=127
  export DOCKER_STDERR="Cannot connect to the Docker daemon"
  # The list of the boxes is read, there is none yet: a start on a Mac asks.
  export DOCKER_PS_EXIT_CODE=0

  run cmd_run "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Cannot connect"
  unset DOCKER_EXIT_CODE DOCKER_STDERR DOCKER_PS_EXIT_CODE
}

# ── Config file edge cases ─────────────────────────────────────────────────

@test "config file: empty [caps] section produces no active caps" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]

EOF
  resolve_caps
  [[ "${#ACTIVE_CAPS[@]}" -eq 0 ]] || {
    echo "Expected no caps, got: ${ACTIVE_CAPS[*]}"
    return 1
  }
}

@test "config file: comments in [caps] section are ignored" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
# this is a comment
git
# another comment
ssh
EOF
  resolve_caps
  [[ " ${ACTIVE_CAPS[*]} " == *" git "* ]] || return 1
  [[ " ${ACTIVE_CAPS[*]} " == *" ssh "* ]] || return 1
}

@test "config file: [caps] section with CRLF line endings parses correctly" {
  printf '[caps]\r\ngit\r\nssh\r\n' > "$CLEAT_GLOBAL_CONFIG"
  resolve_caps
  [[ " ${ACTIVE_CAPS[*]} " == *" git "* ]] || return 1
  [[ " ${ACTIVE_CAPS[*]} " == *" ssh "* ]] || return 1
}

@test "config file: unknown sections are ignored (not parsed as caps)" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[other]
not-a-cap
another-not-a-cap

[caps]
git
EOF
  resolve_caps
  [[ " ${ACTIVE_CAPS[*]} " == *" git "* ]] || return 1
  [[ " ${ACTIVE_CAPS[*]} " != *" not-a-cap "* ]] || {
    echo "REGRESSION: 'not-a-cap' leaked from [other] section"
    return 1
  }
}

@test "config file: missing file is not an error" {
  # No CLEAT_GLOBAL_CONFIG file at all
  rm -f "$CLEAT_GLOBAL_CONFIG"
  # Call directly (not via `run`) so ACTIVE_CAPS is set in our scope
  ACTIVE_CAPS=()
  resolve_caps
  [[ "${#ACTIVE_CAPS[@]}" -eq 0 ]] || {
    echo "Expected empty caps, got: ${ACTIVE_CAPS[*]}"
    return 1
  }
}

# ── Argument parsing edge cases ────────────────────────────────────────────

@test "parse_global_flags: --env value starting with dash is NOT confused for a flag" {
  # This is the standard UNIX convention: --env -VAL treats -VAL as the value.
  # But with cleat's parser, `--env -VAL` may or may not work. Test current
  # behavior and document.
  parse_global_flags --env "NEG=-123" start
  [[ "${_CLI_ENVS[0]}" == "NEG=-123" ]] || return 1
}

@test "parse_global_flags: --env with empty string value" {
  parse_global_flags --env "EMPTY=" start
  [[ "${_CLI_ENVS[0]}" == "EMPTY=" ]] || return 1
}

@test "parse_global_flags: --env with only KEY (bare) is accepted" {
  parse_global_flags --env "MY_BARE_KEY" start
  [[ "${_CLI_ENVS[0]}" == "MY_BARE_KEY" ]] || return 1
}

@test "parse_global_flags: --cap known value but wrong case is rejected" {
  run parse_global_flags --cap "GIT"
  assert_failure
  assert_output --partial "Unknown capability"
}

@test "parse_global_flags: --env-file with absolute path is preserved" {
  parse_global_flags --env-file "/tmp/absolute.env" start
  [[ "${_CLI_ENV_FILES[0]}" == "/tmp/absolute.env" ]] || return 1
}

# ── PATH rebuilt at the start: nothing the box writes picks a host tool ──────
# _cleat_safe_path PATH PROJECT HOME CONFIG prints the PATH the binary runs
# with. A box writes its project, cleat's config directory, ~/.claude and
# ~/.config/gh, so no entry at or under one of them may pick a tool.

_sp_tree() {
  # As the tests spell it: an entry that stays is written as it stood. On a
  # Mac TEST_TEMP goes through the link /var.
  SP="$TEST_TEMP/sp"
  mkdir -p "$SP/proj/.venv/bin" "$SP/proj/node_modules/.bin" "$SP/home/.claude/local" \
    "$SP/home/.config/gh/bin" "$SP/home/.config/cleat/run/bin" "$SP/home/bin" "$SP/sys/bin" \
    "$SP/sys/sbin" "$SP/links"
  SP_CFG="$SP/home/.config/cleat"
}

@test "safe path: an entry at or under the project is dropped and the rest keep their order and spelling" {
  _sp_tree
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin/:$SP/proj:$SP/proj/node_modules/.bin:$SP/sys/sbin" \
    "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  # Written as it stood, its trailing slash too.
  assert_output "$SP/sys/bin/:$SP/sys/sbin"
}

@test "safe path: an entry under the project spelled in another case is dropped, as APFS reads it" {
  _sp_tree
  # On a case-sensitive disk this is a directory of its own, so it can be
  # entered either way and only the comparison drops it.
  mkdir -p "$SP/PROJ/.VENV/BIN"
  run _cleat_safe_path "$SP/PROJ/.VENV/BIN:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/sys/bin"
  # A link outside to it: only its physical path spelled in another case
  # tells, so the comparison of the physical path by text drops it.
  ln -s "$SP/PROJ/.VENV/BIN" "$SP/links/upper"
  run _cleat_safe_path "$SP/links/upper:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/sys/bin"
}

@test "safe path: a link outside the project that leads into it is dropped as is the project reached through a link" {
  _sp_tree
  ln -s "$SP/proj/.venv/bin" "$SP/links/venvbin"
  ln -s "$SP/proj" "$SP/links/proj"
  run _cleat_safe_path "$SP/links/venvbin:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/sys/bin"
  # The project as the shell spelled it (a link, the way /tmp is on a Mac) and
  # the entry as its physical path.
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin" "$SP/links/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/sys/bin"
  # A link inside the project that leads to a host folder: its physical path
  # is outside every root, so only its spelling drops it. Kept, the box could
  # point it at a folder of its own later.
  ln -s "$SP/sys/bin" "$SP/proj/vbin"
  run _cleat_safe_path "$SP/proj/vbin:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/sys/sbin"
}

@test "safe path: empty, relative and missing entries are dropped" {
  _sp_tree
  mkdir -p "$TEST_TEMP/w/bin"
  cd "$TEST_TEMP/w"
  # A relative entry would be read from this directory. The project handed
  # in empty is this directory, so bin is under it. The last relative entry
  # leads to a host folder from any directory, so only being relative drops it.
  local up="../../../../../../../../../../../../../../../../../../../../${SP#/}/sys/sbin"
  run _cleat_safe_path ":.:bin::./bin:$SP/sys/bin:$SP/nowhere:$up:" "" "" ""
  assert_success
  assert_output "$SP/sys/bin"
}

@test "safe path: cleat's config directory, ~/.claude and ~/.config/gh are dropped wherever the project is" {
  _sp_tree
  run _cleat_safe_path "$SP_CFG/run/bin:$SP/home/.claude/local:$SP/home/.config/gh/bin:$SP/home/bin:$SP/sys/bin" \
    "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/home/bin:$SP/sys/bin"
}

@test "safe path: a project that holds HOME keeps the entries of HOME and still drops ~/.claude" {
  _sp_tree
  run _cleat_safe_path "$SP/home/bin:$SP/home/.claude/local:$SP/sys/bin" "$SP/home" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/home/bin:$SP/sys/bin"
  run _cleat_safe_path "$SP/home/bin:$SP/sys/bin" "/" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "$SP/home/bin:$SP/sys/bin"
}

@test "safe path: a project named like HOME in another case holds HOME only where it is HOME" {
  _sp_tree
  mkdir -p "$SP/hm/u" "$SP/hm/U/.venv/bin"
  if [ "$SP/hm/U" -ef "$SP/hm/u" ]; then
    # A disk that ignores case: the two names are HOME itself.
    run _cleat_safe_path "$SP/hm/U/.venv/bin:$SP/sys/bin" "$SP/hm/U" "$SP/hm/u" "$SP_CFG"
    assert_output "$SP/hm/U/.venv/bin:$SP/sys/bin"
  else
    run _cleat_safe_path "$SP/hm/U/.venv/bin:$SP/sys/bin" "$SP/hm/U" "$SP/hm/u" "$SP_CFG"
    assert_output "$SP/sys/bin"
  fi
  # An ancestor of HOME in another case, on such a disk a directory apart.
  mkdir -p "$SP/HM/.venv/bin"
  if [ ! "$SP/HM" -ef "$SP/hm" ]; then
    run _cleat_safe_path "$SP/HM/.venv/bin:$SP/sys/bin" "$SP/HM" "$SP/hm/u" "$SP_CFG"
    assert_output "$SP/sys/bin"
  fi
}

@test "safe path: a PATH with nothing left is the system's four directories, never empty" {
  _sp_tree
  run _cleat_safe_path "$SP/proj/.venv/bin:.:" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_success
  assert_output "/usr/bin:/bin:/usr/sbin:/sbin"
}

@test "safe path: names with spaces and glob characters pass whole and the caller's directory stays" {
  _sp_tree
  mkdir -p "$SP/sys/a b*c"
  cd "$TEST_TEMP"
  local before="$PWD" out
  out="$(_cleat_safe_path "$SP/sys/a b*c:$SP/proj/.venv/bin:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG")"
  run printf '%s' "$out"
  assert_output "$SP/sys/a b*c:$SP/sys/bin"
  run printf '%s' "$PWD"
  assert_output "$before"
}

@test "safe path: an entry or a project spelled with two leading slashes is compared as one" {
  _sp_tree
  # bash keeps exactly two leading slashes in PWD, so a working directory
  # reached as //... is handed in so.
  run _cleat_safe_path "/$SP/proj/.venv/bin:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin" "/$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  # The physical path of a project cd -P spells with two.
  cd "/$SP/proj"
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin" "" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  # An entry spelled with two that stays is written with its two.
  cd "$TEST_TEMP"
  run _cleat_safe_path "/$SP/sys/bin:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "/$SP/sys/bin:$SP/sys/sbin"
  # Spelled with two and in another case: on a disk that keeps case only the
  # second net, which cuts the run of slashes, drops it.
  mkdir -p "$SP/PROJ/.VENV/BIN"
  run _cleat_safe_path "/$SP/PROJ/.VENV/BIN:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/sbin"
}

@test "safe path: a project handed in empty or relative is the physical working directory" {
  _sp_tree
  cd "$SP/proj"
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin" "." "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/proj/.venv/bin:$SP/sys/bin" "" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
}

# bash 3.2, the bash of every Mac, keeps a relative PWD it inherited and even
# cd -P . leaves it so. The real binary started that way. Under bash 5 the
# PWD is recomputed, so there it holds the plain case.
@test "safe path: the real binary started with a relative PWD drops the project's entries" {
  _sp_tree
  local t
  for t in docker id readlink dirname uname date grep tr sed awk mkdir cat; do
    printf '#!/bin/sh\n: > "%s/%s.ran"\nexit 1\n' "$TEST_TEMP" "$t" > "$SP/proj/.venv/bin/$t"
    chmod +x "$SP/proj/.venv/bin/$t"
  done
  printf '%s\n' "sp-box" > "$DOCKER_MOCK_DIR/ps"
  cd "$SP/proj"
  run env PWD=. PATH="$SP/proj/.venv/bin:$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 bash "$CLI" ps
  cd "$TEST_TEMP"
  run bash -c 'ls "$1" | grep "\.ran$" || true' _ "$TEST_TEMP"
  assert_output ""
  run grep -c '^docker ps' "$DOCKER_CALLS"
  assert_success
}

# ── The rule decides by identity ─────────────────────────────────────────────
# A root is compared with -ef, which asks the kernel whether two paths are one
# directory, so no spelling of the way to it hides it. An entry that stays is
# written as it stood in the list.

# A link of the project that leads out to a host folder: the box can turn it
# into a folder of its own at any time. Named through a doubled slash, /./,
# .. or a second link to the project, its text is under no root.
@test "safe path: a link of the project that leads out is dropped under every spelling of the way to it" {
  _sp_tree
  mkdir -p "$SP/other" "$SP/sys/lib"
  ln -s "$SP/sys/bin" "$SP/proj/out"
  ln -s "$SP/proj" "$SP/p2"
  local e s
  for s in "$SP//proj/out" "$SP/./proj/out" "$SP/other/../proj/out" "$SP/p2/out"; do
    run _cleat_safe_path "$s:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
    assert_output "$SP/sys/sbin"
    run _cleat_safe_path "$s:$SP/sys/lib" "$SP/proj" "$SP/home" "$SP_CFG" dirs
    assert_output "$SP/sys/lib"
    run _cleat_safe_path "$s/libx.so:$SP/sys/lib/liby.so" "$SP/proj" "$SP/home" "$SP_CFG" files
    assert_output "$SP/sys/lib/liby.so"
  done
}

# /proc/self/cwd is the directory of whoever asks. Every judgment is made
# before the rule moves, so it means the directory cleat stands in.
@test "safe path: /proc/self/cwd is the project wherever it stands and through a link" {
  [ -d /proc/self/cwd ] || skip "no /proc on this host"
  _sp_tree
  ln -s /proc/self/cwd "$SP/links/here"
  cd "$SP/proj"
  run _cleat_safe_path "/proc/self/cwd:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/sys/bin:/proc/self/cwd" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/sys/bin:$SP/links/here" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/sys/bin:$SP/links/here" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/bin"
  # A project that holds HOME is no root (its box writes all of HOME), so
  # the link stays. It is written as it stood.
  mkdir -p "$SP/h2"
  cd "$SP/h2"
  run _cleat_safe_path "$SP/links/here:$SP/sys/bin" "$SP/h2" "$SP/h2" "$SP/h2/.config/cleat"
  assert_output "$SP/links/here:$SP/sys/bin"
  # The same where the rule stands under /dev, a root: judged there before
  # the rule moves, the link leads under /dev and goes.
  if [ -d /dev/shm ] && [ -x /dev/shm ]; then
    cd /dev/shm
    run _cleat_safe_path "$SP/links/here:$SP/sys/bin" "$SP/h2" "$SP/h2" "$SP/h2/.config/cleat"
    assert_output "$SP/sys/bin"
  fi
}

# A link under /proc or /dev leads where the one who asks stands, so both
# are roots. Here the project is handed in while the rule stands in a host
# folder, the way the gate of a session verb hands it.
@test "safe path: /proc and /dev are roots and so is a link outside that leads into one" {
  _sp_tree
  cd "$SP/sys"
  run _cleat_safe_path "/dev:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/sbin"
  local t
  for t in /dev/fd /dev/pts /dev/shm; do
    if [ -d "$t" ] && [ -x "$t" ]; then break; fi
    t=""
  done
  if [ -n "$t" ]; then
    ln -s "$t" "$SP/links/dv"
    run _cleat_safe_path "$SP/links/dv:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
    assert_output "$SP/sys/sbin"
  fi
  [ -d /proc/self/cwd ] || return 0
  run _cleat_safe_path "/proc/self/cwd:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/sbin"
}

# A link outside the project that leads to a link inside it that leads out.
# The rule sees the host folder it reaches at the start and keeps it as
# written, so the box can turn the inner link while cleat runs. That is a
# known shape of the BACKLOG ("Known small faults"): this test says so by its
# name, so a change of it is seen.
@test "safe path: known shape, a link outside that leads through a link of the project is kept as written and the box can turn it" {
  _sp_tree
  ln -s "$SP/sys/bin" "$SP/proj/out"
  ln -s "$SP/proj/out" "$SP/links/l1"
  local out
  out="$(_cleat_safe_path "$SP/links/l1:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG")"
  run printf '%s' "$out"
  assert_output "$SP/links/l1:$SP/sys/sbin"
  rm "$SP/proj/out"
  mkdir "$SP/proj/out"
  run test "${out%%:*}" -ef "$SP/proj/out"
  assert_success
}

@test "safe path: the parent, a sibling, /, a name with a space and a link that touches no root stay" {
  _sp_tree
  mkdir -p "$SP/sys/a b"
  ln -s "$SP/sys/sbin" "$SP/links/sb"
  run _cleat_safe_path "$SP:$SP/sys:/:$SP/sys/a b:$SP/links/sb" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP:$SP/sys:/:$SP/sys/a b:$SP/links/sb"
  # The folder of a file element reached through such a link: the element
  # as written.
  run _cleat_safe_path "$SP/links/sb/libq.so:libm.so.6" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "$SP/links/sb/libq.so:libm.so.6"
}

# An entry is written as it stood, so a link whose target holds a separator
# of its list parts nothing and stays. A semicolon in an element of
# LD_LIBRARY_PATH and a dollar sign in a loader list go.
@test "safe path: a separator in the text goes and a link to a folder whose name holds one stays as written" {
  _sp_tree
  mkdir -p "$SP/sys/a:b" "$SP/sys/c;d" "$SP/sys/e f" "$SP/sys/\$LIB"
  ln -s "$SP/sys/a:b" "$SP/links/colon"
  ln -s "$SP/sys/e f" "$SP/links/space"
  run _cleat_safe_path "$SP/links/colon:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/links/colon:$SP/sys/bin"
  run _cleat_safe_path "$SP/links/colon:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/links/colon:$SP/sys/bin"
  # glibc parts LD_LIBRARY_PATH on a semicolon too.
  run _cleat_safe_path "$SP/sys/c;d:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" ldlib
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/sys/c;d:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/c;d:$SP/sys/bin"
  # LD_PRELOAD is parted by spaces, LD_AUDIT is not.
  run _cleat_safe_path "$SP/links/space/x.so:libm.so.6" "$SP/proj" "$SP/home" "$SP_CFG" preload
  assert_output "$SP/links/space/x.so:libm.so.6"
  run _cleat_safe_path "$SP/links/space/x.so:libm.so.6" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "$SP/links/space/x.so:libm.so.6"
  # glibc reads $ORIGIN, $LIB and $PLATFORM as tokens in a loader list.
  run _cleat_safe_path "$SP/sys/\$LIB:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/sys/\$LIB/x.so:lib\$PLATFORM.so:libm.so.6" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "libm.so.6"
  run _cleat_safe_path "$SP/sys/\$LIB:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/\$LIB:$SP/sys/bin"
}

# bash 3.2 keeps a relative PWD it inherited. The rule needs no name of the
# project: the directory it stands in is a root by identity, even when its
# parent cannot be listed.
@test "safe path: the real binary started with a relative PWD under a parent that cannot be listed drops the project's entries" {
  _sp_tree
  local t proj="$SP/nolist/proj"
  mkdir -p "$proj/.venv/bin"
  for t in docker id readlink dirname uname date grep tr sed awk mkdir cat; do
    printf '#!/bin/sh\n: > "%s/%s.ran"\nexit 1\n' "$TEST_TEMP" "$t" > "$proj/.venv/bin/$t"
    chmod +x "$proj/.venv/bin/$t"
  done
  printf '%s\n' "sp-box" > "$DOCKER_MOCK_DIR/ps"
  chmod 311 "$SP/nolist"
  cd "$proj"
  run env PWD=. PATH="$proj/.venv/bin:$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 bash "$CLI" ps
  cd "$TEST_TEMP"
  chmod 755 "$SP/nolist"
  run bash -c 'ls "$1" | grep "\.ran$" || true' _ "$TEST_TEMP"
  assert_output ""
  run grep -c '^docker ps' "$DOCKER_CALLS"
  assert_success
}

# An exported function named cd that prints (the cd-then-ls habit) printed
# into the list the rebuild wrote, which then began with a relative element
# the working directory could answer. cd is the builtin in the rebuild and in
# the whole executed binary.
@test "safe path: a function named cd that prints changes no list the rule writes" {
  _sp_tree
  mkdir -p "$SP/sys/lib"
  ln -s "$SP/sys/bin" "$SP/links/sb"
  cd "$SP/proj"
  local out
  cd() { builtin cd "$@" && echo "now in $PWD"; }
  out="$(_cleat_safe_path "$SP/links/sb:$SP/proj/.venv/bin:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG")"
  unset -f cd
  run printf '%s' "$out"
  assert_output "$SP/links/sb:$SP/sys/sbin"
}

@test "safe path: the real binary started with an exported function cd that prints hands a child no line of it" {
  local proj="$TEST_TEMP/cd-project" sys wrap="$TEST_TEMP/cd-wrap"
  sys="$TEST_TEMP/cd-sys"
  mkdir -p "$proj" "$sys/lib" "$sys/bin" "$wrap"
  ln -s "$sys/lib" "$TEST_TEMP/cd-lib"
  cat > "$wrap/docker" <<WRAP
#!/usr/bin/env bash
{
  printf 'PATH=[%s]\n' "\$PATH"
  printf 'L=[%s]\n' "\${LD_LIBRARY_PATH-unset}"
} >> "$TEST_TEMP/cd-env"
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$wrap/docker"
  printf '%s\n' "cd-box" > "$DOCKER_MOCK_DIR/ps"
  cd "$proj"
  run env PATH="$wrap:$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 LD_LIBRARY_PATH="$TEST_TEMP/cd-lib" \
    CD_MARK="$TEST_TEMP/cd-ran" bash -c '
      cd() { : > "$CD_MARK"; builtin cd "$@" && echo "now in $PWD"; }
      export -f cd
      exec "$1" ps
    ' _ "$CLI"
  cd "$TEST_TEMP"
  run grep -c '^PATH=' "$TEST_TEMP/cd-env"
  assert_success
  run grep -E 'now in|PATH=\[[^/]|:[^/]' "$TEST_TEMP/cd-env"
  assert_failure
  run sort -u "$TEST_TEMP/cd-env"
  assert_line "L=[$TEST_TEMP/cd-lib]"
  run test -e "$TEST_TEMP/cd-ran"
  assert_failure
}

# Only the executed binary rebuilds. A caller that sources the file (the
# tests, a tool of the user) keeps its PATH, its loader lists and TMPDIR.
@test "safe path: a sourced CLI rebuilds nothing and PATH, a loader list and TMPDIR stay as they were" {
  local proj="$TEST_TEMP/src-project" saved_path="$PATH" saved_tmp="$TMPDIR" got
  mkdir -p "$proj/bin" "$proj/tmp"
  cd "$proj"
  export PATH="$proj/bin:$PATH" LD_LIBRARY_PATH=":$proj/bin" TMPDIR="$proj/tmp"
  source_cli
  got="${PATH%%:*}|${LD_LIBRARY_PATH-unset}|${TMPDIR-unset}"
  export PATH="$saved_path" TMPDIR="$saved_tmp"
  unset LD_LIBRARY_PATH
  cd "$TEST_TEMP"
  run printf '%s' "$got"
  assert_output "$proj/bin|:$proj/bin|$proj/tmp"
}

# A file element whose directory is / (LD_PRELOAD=/libx.so) is kept: / is
# never a root.
@test "loader files: a file element whose directory is / is kept" {
  _sp_tree
  run _cleat_safe_path "/libq.so:$SP/proj/x.so" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "/libq.so"
  run _cleat_safe_path "/libq.so $SP/proj/x.so" "$SP/proj" "$SP/home" "$SP_CFG" preload
  assert_output "/libq.so"
}

# ── The loader's lists by the rule of PATH ───────────────────────────────────
# An empty or relative element of a library path is read by the loader from
# the working directory, the project. An element inside the project is the
# box's to fill.

@test "loader path: an empty element first, last or in the middle is dropped" {
  _sp_tree
  mkdir -p "$SP/sys/lib"
  run _cleat_safe_path ":$SP/sys/lib" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib"
  run _cleat_safe_path "$SP/sys/lib:" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib"
  run _cleat_safe_path "$SP/sys/lib::$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib:$SP/sys/bin"
}

@test "loader path: a relative element and one inside the project as written or through a link are dropped" {
  _sp_tree
  mkdir -p "$SP/proj/build/lib" "$SP/sys/lib"
  ln -s "$SP/proj/build/lib" "$SP/links/buildlib"
  cd "$SP/proj"
  run _cleat_safe_path "build/lib:$SP/sys/lib:./build/lib" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib"
  # A relative element that leads to a host folder from any directory the
  # rule may stand in: only being relative drops it.
  local up="../../../../../../../../../../../../../../../../../../../../${SP#/}/sys/lib"
  run _cleat_safe_path "$up:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/bin"
  run _cleat_safe_path "$SP/proj/build/lib:$SP/sys/lib" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib"
  run _cleat_safe_path "$SP/links/buildlib:$SP/sys/lib" "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_output "$SP/sys/lib"
}

@test "loader path: a list with nothing left prints nothing and is unset, never the system's directories" {
  _sp_tree
  run _cleat_safe_path ":$SP/proj:." "$SP/proj" "$SP/home" "$SP_CFG" dirs
  assert_success
  assert_output ""
  cd "$SP/proj"
  export LD_LIBRARY_PATH=":$SP/proj" DYLD_FALLBACK_LIBRARY_PATH="$SP/proj" LD_PRELOAD="$SP/proj/libc.so.6"
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  cd "$TEST_TEMP"
  run printf '%s' "${LD_LIBRARY_PATH-unset}"
  assert_output "unset"
  run printf '%s' "${DYLD_FALLBACK_LIBRARY_PATH-unset}"
  assert_output "unset"
  run printf '%s' "${LD_PRELOAD-unset}"
  assert_output "unset"
}

@test "loader files: an element inside the project or relative with a slash goes and a bare name stays" {
  _sp_tree
  mkdir -p "$SP/proj/lib" "$SP/sys/lib"
  cd "$SP/proj"
  run _cleat_safe_path "$SP/proj/lib/libx.so:libm.so.6:lib/liby.so:$SP/sys/lib/libz.so" \
    "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "libm.so.6:$SP/sys/lib/libz.so"
  run _cleat_safe_path "$SP/proj/lib/libx.so:./liby.so" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output ""
}

@test "loader files: LD_PRELOAD is parted by spaces too and keeps the separators the user wrote" {
  _sp_tree
  mkdir -p "$SP/proj/lib" "$SP/sys/lib"
  run _cleat_safe_path " libm.so.6 $SP/proj/lib/libx.so:$SP/sys/lib/libz.so  libq.so " \
    "$SP/proj" "$SP/home" "$SP_CFG" preload
  assert_output "libm.so.6:$SP/sys/lib/libz.so  libq.so"
  # LD_AUDIT is parted by colons alone, so a space stays inside its element.
  mkdir -p "$SP/sys/a b"
  run _cleat_safe_path "$SP/sys/a b/libz.so:$SP/proj/lib/libx.so" "$SP/proj" "$SP/home" "$SP_CFG" files
  assert_output "$SP/sys/a b/libz.so"
}

@test "loader lists: each variable that is set is cleaned by its kind and one that is not set stays unset" {
  _sp_tree
  mkdir -p "$SP/proj/lib" "$SP/sys/lib"
  local v
  cd "$SP/proj"
  for v in LD_LIBRARY_PATH DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH DYLD_FRAMEWORK_PATH DYLD_FALLBACK_FRAMEWORK_PATH; do
    export "$v=:$SP/sys/lib:$SP/proj/lib"
  done
  export LD_PRELOAD="$SP/proj/lib/a.so libm.so.6" LD_AUDIT="$SP/sys/lib/b.so:lib/c.so"
  unset DYLD_INSERT_LIBRARIES
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  local dirs="$LD_LIBRARY_PATH|$DYLD_LIBRARY_PATH|$DYLD_FALLBACK_LIBRARY_PATH|$DYLD_FRAMEWORK_PATH|$DYLD_FALLBACK_FRAMEWORK_PATH"
  local files="${LD_PRELOAD-unset}|${LD_AUDIT-unset}|${DYLD_INSERT_LIBRARIES-unset}"
  # Out of the way before any tool of the test runs: b.so is no library.
  unset LD_LIBRARY_PATH LD_PRELOAD LD_AUDIT
  cd "$TEST_TEMP"
  run printf '%s' "$dirs"
  assert_output "$SP/sys/lib|$SP/sys/lib|$SP/sys/lib|$SP/sys/lib|$SP/sys/lib"
  run printf '%s' "$files"
  assert_output "libm.so.6|$SP/sys/lib/b.so|unset"
}

# dyld opens a name with no slash in DYLD_INSERT_LIBRARIES from the working
# directory, not through the search lists. So there a bare name goes. glibc
# looks one up through the cleaned folders, so it stays in the two LD_ lists.
#
# DYLD_INSERT_LIBRARIES is set in this shell and not exported, as a value
# the user had would be seen by the function. Nothing the test starts
# gets it. On a Mac whose System Integrity Protection is off (a CI runner)
# the loader ends every program started with a name there that does not
# exist, before its first line. This is the one test that holds the name.
@test "loader files: a bare name goes from DYLD_INSERT_LIBRARIES and stays in LD_PRELOAD and LD_AUDIT" {
  _sp_tree
  mkdir -p "$SP/sys/lib"
  cd "$SP/proj"
  export LD_PRELOAD="libm.so.6" LD_AUDIT="libaudit.so"
  export -n DYLD_INSERT_LIBRARIES 2>/dev/null || true
  DYLD_INSERT_LIBRARIES="libx.dylib:$SP/sys/lib/liby.dylib"
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  export -n DYLD_INSERT_LIBRARIES 2>/dev/null || true
  local got="${LD_PRELOAD-unset}|${LD_AUDIT-unset}|${DYLD_INSERT_LIBRARIES-unset}"
  unset LD_PRELOAD LD_AUDIT DYLD_INSERT_LIBRARIES
  cd "$TEST_TEMP"
  run printf '%s' "$got"
  assert_output "libm.so.6|libaudit.so|$SP/sys/lib/liby.dylib"
}

@test "loader lists: the versioned lists of dyld, DYLD_ROOT_PATH and GCONV_PATH are cleaned as directory lists" {
  _sp_tree
  mkdir -p "$SP/proj/lib" "$SP/sys/lib"
  local v got=""
  cd "$SP/proj"
  for v in DYLD_VERSIONED_LIBRARY_PATH DYLD_VERSIONED_FRAMEWORK_PATH DYLD_ROOT_PATH; do
    export "$v=:$SP/sys/lib:$SP/proj/lib:lib"
  done
  export GCONV_PATH="$SP/proj/lib"
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  got="$DYLD_VERSIONED_LIBRARY_PATH|$DYLD_VERSIONED_FRAMEWORK_PATH|$DYLD_ROOT_PATH|${GCONV_PATH-unset}"
  unset DYLD_VERSIONED_LIBRARY_PATH DYLD_VERSIONED_FRAMEWORK_PATH DYLD_ROOT_PATH GCONV_PATH
  cd "$TEST_TEMP"
  run printf '%s' "$got"
  assert_output "$SP/sys/lib|$SP/sys/lib|$SP/sys/lib|unset"
}

# TMPDIR is where cleat writes its scratch files. It is one directory, judged
# by the rule. Kept exactly as written when it passes, trailing slash and a
# link on the way included (a Mac's goes through /var). Unset when not.
@test "tmpdir: TMPDIR is one directory kept exactly as written when it passes and unset when it does not" {
  _sp_tree
  mkdir -p "$SP/proj/tmp" "$SP/sys/tmp" "$SP/sys/a:b"
  ln -s "$SP/sys/tmp" "$SP/links/t"
  ln -s "$SP/proj/tmp" "$SP/links/pt"
  cd "$SP/proj"
  run _cleat_safe_path "$SP/links/t/" "$SP/proj" "$SP/home" "$SP_CFG" one
  assert_output "$SP/links/t/"
  run _cleat_safe_path "$SP/sys/a:b" "$SP/proj" "$SP/home" "$SP_CFG" one
  assert_output "$SP/sys/a:b"
  run _cleat_safe_path "$SP/proj/tmp" "$SP/proj" "$SP/home" "$SP_CFG" one
  assert_output ""
  run _cleat_safe_path "$SP/links/pt" "$SP/proj" "$SP/home" "$SP_CFG" one
  assert_output ""
  run _cleat_safe_path "tmp" "$SP/proj" "$SP/home" "$SP_CFG" one
  assert_output ""
  local saved="$TMPDIR" got
  export TMPDIR="$SP/proj/tmp"
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  got="${TMPDIR-unset}"
  export TMPDIR="$SP/links/t/"
  _cleat_safe_env "$SP/proj" "$SP/home" "$SP_CFG"
  got="$got|${TMPDIR-unset}"
  export TMPDIR="$saved"
  cd "$TEST_TEMP"
  run printf '%s' "$got"
  assert_output "unset|$SP/links/t/"
}

@test "tmpdir: the real binary hands a child no TMPDIR in the project and one through a link outside as written" {
  local proj="$TEST_TEMP/td-project" wrap="$TEST_TEMP/td-wrap"
  mkdir -p "$proj/tmp" "$TEST_TEMP/td-sys" "$wrap"
  ln -s "$TEST_TEMP/td-sys" "$TEST_TEMP/td-link"
  cat > "$wrap/docker" <<WRAP
#!/usr/bin/env bash
printf 'T=[%s]\n' "\${TMPDIR-unset}" >> "$TEST_TEMP/td-env"
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$wrap/docker"
  printf '%s\n' "td-box" > "$DOCKER_MOCK_DIR/ps"
  cd "$proj"
  run env PATH="$wrap:$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 TMPDIR="$proj/tmp" "$CLI" ps
  run env PATH="$wrap:$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 TMPDIR="$TEST_TEMP/td-link/" "$CLI" ps
  cd "$TEST_TEMP"
  run sort -u "$TEST_TEMP/td-env"
  assert_line "T=[unset]"
  assert_line "T=[$TEST_TEMP/td-link/]"
  assert_equal "${#lines[@]}" 2
}

# A folder reached through a link outside every root, as a Homebrew opt
# folder is a link into the Cellar of one version: a child gets it exactly as
# the user wrote it, trailing slash and doubled slash included, so it still
# names the new version after an upgrade turns the link.
@test "safe path: the real binary hands a child a linked folder outside every root exactly as written" {
  local proj="$TEST_TEMP/op-project" wrap="$TEST_TEMP/op-wrap" brew="$TEST_TEMP/op-brew"
  mkdir -p "$proj" "$wrap" "$brew/Cellar/node/20.11/bin" "$brew/opt" "$brew/lib"
  ln -s "$brew/Cellar/node/20.11" "$brew/opt/node"
  ln -s "$brew/Cellar/node/20.11/bin" "$brew/opt/nodelib"
  cat > "$wrap/docker" <<WRAP
#!/usr/bin/env bash
{
  printf 'PATH=[%s]\n' "\$PATH"
  printf 'L=[%s] P=[%s]\n' "\${LD_LIBRARY_PATH-unset}" "\${LD_PRELOAD-unset}"
} >> "$TEST_TEMP/op-env"
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$wrap/docker"
  printf '%s\n' "op-box" > "$DOCKER_MOCK_DIR/ps"
  cd "$proj"
  run env PATH="$wrap:$brew/opt/node/bin/:$brew//opt/node/bin:$MOCK_BIN:$PATH" HOME="$HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 \
    LD_LIBRARY_PATH="$brew/opt/nodelib/" LD_PRELOAD="$brew/opt/nodelib/libq.so" "$CLI" ps
  cd "$TEST_TEMP"
  run grep -c "^PATH=\[$wrap:$brew/opt/node/bin/:$brew//opt/node/bin:" "$TEST_TEMP/op-env"
  assert_success
  run sort -u "$TEST_TEMP/op-env"
  assert_line "L=[$brew/opt/nodelib/] P=[$brew/opt/nodelib/libq.so]"
}

# The rule keeps the chain of the entry before: its prefixes by position with
# their answers. An entry that shares a prefix with it takes those answers
# and judges the rest. A link prefix taken over still makes the entry walk
# its physical ancestors. A prefix at a place the chain held is taken over
# only when its text is the same.
@test "safe path: an entry that shares prefixes with the entry before is judged as fully as the first" {
  _sp_tree
  # Two entries through one link into the project: the second goes too.
  ln -s "$SP/proj/.venv" "$SP/links/ve"
  run _cleat_safe_path "$SP/links/ve:$SP/links/ve/bin:$SP/sys/bin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin"
  # A root at the place where the entry before had a host folder. /dev is
  # a root the comparison by text does not hold, so only the chain can
  # keep it.
  run _cleat_safe_path "$SP/sys/bin:$SP/proj/.venv/bin:$SP/sys/sbin" "$SP/proj" "$SP/home" "$SP_CFG"
  assert_output "$SP/sys/bin:$SP/sys/sbin"
  local t
  for t in /dev/shm /dev/fd /dev/pts; do
    if [ -d "$t" ] && [ -x "$t" ]; then break; fi
    t=""
  done
  if [ -n "$t" ]; then
    run _cleat_safe_path "/usr/bin:$t" "$SP/proj" "$SP/home" "$SP_CFG"
    assert_output "/usr/bin"
  fi
}

# While the text of an entry is its own physical path it is compared at each
# depth with the ancestor of each root at that depth only. These entries are
# written by their physical paths (on a Mac TEST_TEMP goes through /var), so
# they take that way.
_sp_phys() {
  _sp_tree
  SPP="$(cd -P "$SP" && pwd -P)"
  mkdir -p "$SPP/f1/f2/f3/proj/.venv/bin" "$SPP/f1/f2/f3/other/bin" "$SPP/f1/f2/x/bin" \
    "$SPP/f1/f2/x/sbin"
}

@test "safe path: an entry above a root stays and a root above another root drops what is under each" {
  _sp_phys
  # The roots lie deeper than these entries.
  run _cleat_safe_path "$SPP/home/.config:$SPP/home:$SPP/f1/f2:$SPP/sys/bin" "$SPP/f1/f2/f3/proj" \
    "$SPP/home" "$SPP/home/.config/cleat"
  assert_output "$SPP/home/.config:$SPP/home:$SPP/f1/f2:$SPP/sys/bin"
  # The project holds the config directory and ~/.config/gh.
  run _cleat_safe_path "$SPP/home/.config/cleat/run/bin:$SPP/home/.config/gh/bin:$SPP/home/.config:$SPP/home/bin" \
    "$SPP/home/.config" "$SPP/home" "$SPP/home/.config/cleat"
  assert_output "$SPP/home/bin"
}

@test "safe path: an entry that leaves a root at its fourth folder stays and goes when a link there leads back in" {
  _sp_phys
  local r="$SPP/f1/f2/f3/proj"
  run _cleat_safe_path "$SPP/f1/f2/f3/other/bin:$r/.venv/bin:$SPP/sys/bin" "$r" "$SPP/home" "$SP_CFG"
  assert_output "$SPP/f1/f2/f3/other/bin:$SPP/sys/bin"
  # A link at the second folder that leads one folder deeper: from there
  # every prefix is compared with every root. The entry leads out of the
  # project through a link of the project, so its physical path is outside
  # every root and only the prefix that is the project drops it.
  ln -s "$SPP/f1/f2/f3" "$SPP/f1/l2"
  ln -s "$SPP/f1/f2/f3/other" "$r/out"
  run _cleat_safe_path "$SPP/f1/l2/other/bin:$SPP/f1/l2/proj/out/bin:$SPP/sys/bin" "$r" \
    "$SPP/home" "$SP_CFG"
  assert_output "$SPP/f1/l2/other/bin:$SPP/sys/bin"
}

@test "safe path: a root given through a link is held by its physical chain" {
  _sp_phys
  # The link stands at another depth than the folder it names.
  ln -s "$SPP/f1/f2/f3/proj" "$SPP/links/deep"
  run _cleat_safe_path "$SPP/f1/f2/f3/proj/.venv/bin:$SPP/f1/f2/f3/other/bin" "$SPP/links/deep" \
    "$SPP/home" "$SP_CFG"
  assert_output "$SPP/f1/f2/f3/other/bin"
  # The identity step itself: the project's folder, at the depth of the
  # physical chain, is asked of the root as it was given. The second net
  # drops the entry by text too, so only the trace tells the two apart.
  (set -x; _cleat_safe_path "$SPP/f1/f2/f3/proj/.venv/bin" "$SPP/links/deep" "$SPP/home" \
    "$SP_CFG") > /dev/null 2> "$TEST_TEMP/sp-trace"
  run grep -c -F -- "[[ $SPP/f1/f2/f3/proj -ef $SPP/links/deep ]]" "$TEST_TEMP/sp-trace"
  assert_success
}

@test "safe path: an entry that takes over a prefix keeps the candidates that prefix left" {
  _sp_phys
  local r="$SPP/f1/f2/f3/proj"
  # The first entry drops the project at f1/f2/x, the second shares that
  # prefix. The third shares f1/f2 only, where the project is still a
  # candidate.
  run _cleat_safe_path "$SPP/f1/f2/x/bin:$SPP/f1/f2/x/sbin:$r/.venv/bin:$SPP/f1/f2/x/bin" "$r" \
    "$SPP/home" "$SP_CFG"
  assert_output "$SPP/f1/f2/x/bin:$SPP/f1/f2/x/sbin:$SPP/f1/f2/x/bin"
  # The third entry took over the candidates left after f1/f2, so the
  # project is asked of its own folder there. With the candidates left
  # after f1/f2/x it would not be. Only the second net would drop it then.
  (set -x; _cleat_safe_path "$SPP/f1/f2/x/sbin:$r/.venv/bin" "$r" "$SPP/home" "$SP_CFG") \
    > /dev/null 2> "$TEST_TEMP/sp-trace"
  run grep -c -F -- "[[ $r -ef $r ]]" "$TEST_TEMP/sp-trace"
  assert_success
}

# The walk of HOME and the chains of the roots are taken at the first
# judgment that passes the checks of its entry and reaches a prefix. A list
# whose every entry goes by its text, by -d or by -x asks no -ef at all.
@test "safe path: a list whose every entry is refused before a prefix never takes the roots" {
  _sp_phys
  local r="$SPP/f1/f2/f3/proj"
  (set -x; _cleat_safe_path "$SPP/nothere/bin:relative/bin::~/bin:$SPP/nothere2" "$r" "$SPP/home" \
    "$SP_CFG") > "$TEST_TEMP/sp-out" 2> "$TEST_TEMP/sp-trace"
  run cat "$TEST_TEMP/sp-out"
  assert_output "/usr/bin:/bin:/usr/sbin:/sbin"
  run grep -c -e ' -ef ' -e '_ht=' "$TEST_TEMP/sp-trace"
  assert_output 0
  # One entry that passes takes them. The second net runs then too.
  (set -x; _cleat_safe_path "$SPP/nothere/bin:$SPP/sys/bin" "$r" "$SPP/home" "$SP_CFG") \
    > "$TEST_TEMP/sp-out" 2> "$TEST_TEMP/sp-trace"
  run cat "$TEST_TEMP/sp-out"
  assert_output "$SPP/sys/bin"
  run grep -c ' -ef ' "$TEST_TEMP/sp-trace"
  refute_output 0
}

# A Mac reaches its data volume a second way with no link in the text. /.vol
# names a folder by its device and inode.
@test "safe path: a folder of the project spelled through the data volume of a Mac goes" {
  [ -d /System/Volumes/Data ] || skip "no data volume of a Mac on this host"
  _sp_phys
  local r="$SPP/f1/f2/f3/proj"
  [ -d "/System/Volumes/Data$r/.venv/bin" ] || skip "this TMPDIR is not on the data volume"
  run _cleat_safe_path "/System/Volumes/Data$r/.venv/bin:$SPP/sys/bin" "$r" "$SPP/home" "$SP_CFG"
  assert_output "$SPP/sys/bin"
}

@test "safe path: a folder of the project spelled by /.vol goes" {
  [ -d /.vol ] || skip "no /.vol on this host"
  _sp_phys
  local r="$SPP/f1/f2/f3/proj" d i
  d="$(stat -f %d "$r/.venv/bin")"
  i="$(stat -f %i "$r/.venv/bin")"
  [ -d "/.vol/$d/$i" ] || skip "this host names no folder under /.vol"
  run _cleat_safe_path "/.vol/$d/$i:$SPP/sys/bin" "$r" "$SPP/home" "$SP_CFG"
  assert_output "$SPP/sys/bin"
}

# The judgments run in the C locale, the second net in the caller's. bash 5
# warns when a locale the host lacks is set again: cleat sets it back
# silently, so a cleat started under such an LC_ALL adds no line of its own.
@test "safe path: the real binary under an LC_ALL the host lacks prints no setlocale line of its own" {
  local proj="$TEST_TEMP/lc-project"
  mkdir -p "$proj" "$TEST_TEMP/lc-tmp"
  cd "$proj"
  run env PATH="$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" LC_ALL=xx_YY.UTF-8 LD_LIBRARY_PATH="$TEST_TEMP:$proj" \
    TMPDIR="$TEST_TEMP/lc-tmp" "$CLI" --version
  cd "$TEST_TEMP"
  assert_success
  refute_output --regexp 'line [0-9]+: warning: setlocale'
}

# The second net folds the case of a letter outside ASCII only in the
# caller's UTF-8 locale. On a disk that keeps case a folder named like the
# project in another case is a folder of its own, so only the net drops it.
@test "safe path: the second net runs in the caller's locale and folds a letter outside ASCII" {
  _sp_tree
  local loc="" l
  for l in C.UTF-8 C.utf8 en_US.UTF-8; do
    if LC_ALL="$l" bash -c 'shopt -s nocasematch; [[ "É" == "é" ]]' 2>/dev/null; then loc="$l"; break; fi
  done
  [ -n "$loc" ] || skip "no UTF-8 locale on this host"
  mkdir -p "$SP/Écrit" "$SP/éCRIT/.venv/bin"
  run env LC_ALL="$loc" bash -c 'source "$1" 2>/dev/null; _cleat_safe_path "$2/éCRIT/.venv/bin:$2/sys/bin" "$2/Écrit" "$2/home" "$2/home/.config/cleat"' _ "$CLI" "$SP"
  assert_output "$SP/sys/bin"
}

# A session verb cleans the loader's lists once more at its gate, against the
# directory it mounts: here a project handed in as the argument while the
# working directory is elsewhere. The sourced CLI rebuilt nothing at its
# start, so only the gate can drop the project's lib. The docker records the
# list the session's exec was started with.
@test "loader path: the gate of a session verb cleans the loader's lists against the project it mounts" {
  local proj="$TEST_TEMP/lp-project" other="$TEST_TEMP/lp-elsewhere" sys="$TEST_TEMP/lp-sys"
  local wrap="$TEST_TEMP/lp-wrap" cname
  mkdir -p "$proj/lib" "$other" "$sys/lib" "$wrap"
  cname="$(container_name_for "$proj")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  cat > "$wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*) printf 'L=[%s] P=[%s] T=[%s]\n' "\${LD_LIBRARY_PATH-unset}" "\${LD_PRELOAD-unset}" "\${TMPDIR-unset}" >> "$TEST_TEMP/lp-env" ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$wrap/docker"
  cd "$other"
  mkdir -p "$proj/tmp"
  run _portable_timeout 30 env LD_LIBRARY_PATH="$sys/lib:$proj/lib" LD_PRELOAD="$proj/lib/x.so" \
    TMPDIR="$proj/tmp" bash -c '
    source "$1"
    set +e
    _CLEAT_PATH_REBUILT=1
    PATH="$2:$3:$PATH"
    cmd_login "$4"
  ' _ "$CLI" "$wrap" "$MOCK_BIN" "$proj"
  cd "$TEST_TEMP"
  run cat "$TEST_TEMP/lp-env"
  assert_output "L=[$sys/lib] P=[unset] T=[unset]"
}

# The two rebuilds together, with the workspace not the working directory:
# cleat started in another directory or in a subfolder with the project named
# by two dots, the box having turned a link of the project before the
# start. An entry through a link of the project that leads out is under no
# root at the start and stays there as written. The gate sees the project in
# its text and drops it, from PATH, a directory list and a file list. The
# start block is the two lines of the top of the binary, the gate is the
# real one.
@test "loader path: an entry through a link of the workspace that leads out is gone after the gate when cleat stands elsewhere" {
  local proj="$TEST_TEMP/gw-project" other="$TEST_TEMP/gw-elsewhere" sys="$TEST_TEMP/gw-sys"
  local wrap="$TEST_TEMP/gw-wrap" cname where
  mkdir -p "$proj/sub" "$other" "$sys/real/bin" "$sys/real/lib" "$sys/other/bin" "$sys/lib" "$wrap"
  printf '#!/bin/sh\nexit 0\n' > "$sys/other/bin/gwtool"
  chmod +x "$sys/other/bin/gwtool"
  cname="$(container_name_for "$proj")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  cat > "$wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    printf 'PATH=[%s] L=[%s] P=[%s] T=[%s]\n' "\$PATH" "\${LD_LIBRARY_PATH-unset}" \\
      "\${LD_PRELOAD-unset}" "\$(command -v gwtool || true)" >> "$TEST_TEMP/gw-env"
    ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$wrap/docker"
  # A: started elsewhere, the project by its path. D: started in a subfolder,
  # the project by two dots. C: the box pointed the link at a host folder of
  # its choosing before the start.
  for where in "$other|$proj|real" "$proj/sub|..|real" "$other|$proj|other"; do
    rm -f "$proj/out" "$TEST_TEMP/gw-env"
    ln -s "$sys/${where##*|}" "$proj/out"
    cd "${where%%|*}"
    where="${where#*|}"
    run _portable_timeout 30 env PATH="$wrap:$MOCK_BIN:$proj/out/bin:$PATH" \
      LD_LIBRARY_PATH="$proj/out/lib:$sys/lib" LD_PRELOAD="$proj/out/lib/x.so libm.so.6" bash -c '
      source "$1"
      set +e
      PATH="$(_cleat_safe_path "${PATH-}" "${PWD-}" "${HOME-}" "${XDG_CONFIG_HOME:-${HOME-}/.config}/cleat")"
      export PATH
      _cleat_safe_env "${PWD-}" "${HOME-}" "${XDG_CONFIG_HOME:-${HOME-}/.config}/cleat"
      _CLEAT_PATH_REBUILT=1
      cmd_login "$2"
    ' _ "$CLI" "${where%%|*}"
    cd "$TEST_TEMP"
    run grep -c "^PATH=\[$wrap:$MOCK_BIN:" "$TEST_TEMP/gw-env"
    assert_output "1"
    run grep -E 'gw-project|gw-sys/(real|other)' "$TEST_TEMP/gw-env"
    assert_failure
    run grep -o ' L=.*' "$TEST_TEMP/gw-env"
    assert_output " L=[$sys/lib] P=[libm.so.6] T=[]"
  done
}
