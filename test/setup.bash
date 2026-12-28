#!/usr/bin/env bash
# Shared test setup, sourced by every .bats file

# Paths
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$TEST_DIR/.." && pwd)"

# Load bats helpers (absolute paths so they work from any .bats location)
load "$TEST_DIR/test_helper/bats-support/load"
load "$TEST_DIR/test_helper/bats-assert/load"

CLI="$PROJECT_ROOT/bin/cleat"

# The base directory TEST_TEMP is created under, with trailing slashes stripped.
# macOS sets TMPDIR to /var/folders/.../T/ (trailing slash); "${TMPDIR}/cleat.XXX"
# then yields a // that `mktemp -d` preserves, and that doubled slash rides into
# every path derived from TEST_TEMP (container names, per-box run dirs) and broke
# ~168 tests across the macOS suite (regressed 2026-08-22, last green run 18f186d).
# Extracted as a function so the trailing-slash handling is unit-testable on any
# platform, not only where TMPDIR happens to end in a slash. $1 overrides the
# base for testing; unset uses ${TMPDIR:-/tmp}.
_test_tmp_base() {
  local b="${1-${TMPDIR:-/tmp}}"
  while [ "$b" != "${b%/}" ]; do b="${b%/}"; done
  [ -n "$b" ] || b=/tmp
  printf '%s\n' "$b"
}

_common_setup() {
  # Root TEST_TEMP under $TMPDIR EXPLICITLY (via _test_tmp_base, which strips
  # trailing slashes: see its definition above). macOS `mktemp -d` with no
  # template ignores $TMPDIR and uses the Darwin per-user dir, which the
  # Colima/Lima VM does not share into the guest, so an in-VM integration run's
  # file mounts land empty; a $TMPDIR-rooted template honours the Colima job's
  # TMPDIR override and is a no-op elsewhere.
  TEST_TEMP="$(mktemp -d "$(_test_tmp_base)/cleat.XXXXXXXX")"
  export TEST_TEMP

  # No test reaches a real Docker engine. A test that forgets the stub, or
  # whose stub directory the binary's rebuilt PATH drops, meets a socket that
  # does not exist and fails loudly. The stub reads neither variable. A test
  # that needs either sets it itself. The integration tests are meant to reach
  # the engine their runner names, so they keep it.
  case "${BATS_TEST_FILENAME:-}" in
    */test/integration/*) ;;
    *)
      export DOCKER_HOST=unix:///nonexistent-cleat-test.sock
      unset DOCKER_CONTEXT
      ;;
  esac

  # A test reads cleat's output through a pipe, where cleat writes no colour
  # (round N of v1.7.0). The tree forces the colours, so every byte test of a
  # colour holds what it held. A test of the plain output or of NO_COLOR sets
  # its own. A runner that exports NO_COLOR must not take them away.
  export CLICOLOR_FORCE=1
  unset NO_COLOR

  # The stub's directory sits beside TEST_TEMP, outside the checkout and
  # outside TEST_TEMP, its files links to the stubs of fixtures/mock_bin (so a
  # mutation of a stub is still seen). bin/cleat drops every PATH entry at or
  # under its working directory (a box writes its project). A test runs from
  # the checkout or cds into TEST_TEMP. A stub directory under either would
  # leave the binary with the real docker of the machine.
  MOCK_BIN="$TEST_TEMP.mock_bin"
  mkdir -p "$MOCK_BIN"
  local _stub
  for _stub in "$TEST_DIR"/fixtures/mock_bin/*; do
    ln -sf "$_stub" "$MOCK_BIN/${_stub##*/}"
  done
  export MOCK_BIN

  # ── Host isolation ─────────────────────────────────────────────────────
  # Every test gets a fresh HOME under TEST_TEMP. This prevents tests from
  # touching the developer's or CI runner's real home directory (e.g.
  # writing to ~/.gitconfig, ~/.claude/settings.json). Tests that need to
  # assert on the real host can override HOME explicitly after setup.
  _REAL_HOME="${HOME:-}"
  export _REAL_HOME
  HOME="$TEST_TEMP/home"
  export HOME
  mkdir -p "$HOME/.claude"

  # The CLI derives its config/run/projects dirs from XDG_CONFIG_HOME, falling
  # back to $HOME/.config (CLEAT_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cleat").
  # A CI runner (or dev) that exports XDG_CONFIG_HOME would pull those dirs OUT
  # of the isolated HOME set above, leaking runtime/projects state across tests
  # and breaking "$HOME/.config/..." path assertions. Clear the XDG path vars so
  # the CLI always resolves under the sandboxed HOME.
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME

  # Pin the engine's uid mapping to identity, the way every non-namespaced
  # daemon behaves. The CLI measures this once per engine by running a throwaway
  # container, so without a planted answer every test that inspects `docker run`
  # would also see the measurement's own run line, and what it measured would
  # depend on whatever the stub happened to print. A test that cares about a
  # namespaced engine overwrites this file with the mapping it wants.
  mkdir -p "$HOME/.config/cleat/state"
  printf '%s\t-\t%s\t%s %s\n' "${DOCKER_HOST:-${DOCKER_CONTEXT:-default}}" \
    "$(id -u)" "$(id -u)" "$(id -g)" > "$HOME/.config/cleat/state/uidmap"

  # Git commits in some tests need an author identity. Inject via env vars
  # so we don't need a global .gitconfig (which would pollute the real host).
  export GIT_AUTHOR_NAME="Cleat Test"
  export GIT_AUTHOR_EMAIL="test@cleat.sh"
  export GIT_COMMITTER_NAME="Cleat Test"
  export GIT_COMMITTER_EMAIL="test@cleat.sh"

  # Docker stub records calls here
  DOCKER_CALLS="$TEST_TEMP/docker_calls"
  export DOCKER_CALLS
  touch "$DOCKER_CALLS"

  # File-based mock responses (more reliable than env vars across subshells)
  DOCKER_MOCK_DIR="$TEST_TEMP/docker_mock"
  export DOCKER_MOCK_DIR
  mkdir -p "$DOCKER_MOCK_DIR"
  rm -f "$DOCKER_MOCK_DIR"/* 2>/dev/null || true
  export DOCKER_EXIT_CODE=0

  # Reset function overrides to default (nothing running/existing)
  _MOCK_PS_MATCH=""
  _MOCK_PS_A_MATCH=""

  # Workspace-trust test contract: tests aren't interactive, so the real
  # trust flow would default-deny every project .cleat and strip caps the
  # tests are asserting on. Opt every test into trust by default via the
  # documented env-var escape hatch. Individual trust tests unset this to
  # exercise the prompt / default-deny paths.
  export CLEAT_TRUST_PROJECT=1
}

# Portable MD5: available to all tests regardless of whether CLI is sourced.
# macOS has `md5 -q`, Linux has `md5sum`.
_md5() {
  if command -v md5sum &>/dev/null; then
    md5sum
  elif command -v md5 &>/dev/null; then
    md5 -q
  else
    cksum | awk '{print $1}'
  fi
}

# A process counts as exited if its PID is gone OR it is a zombie: an
# orphaned child gets reparented, and if the new parent doesn't reap promptly
# (containerized test runs), the EXITED process lingers as a zombie that
# kill -0 still sees. Reads /proc first (Linux; works in minimal containers
# with no `ps`), falls back to `ps` (macOS). Waits up to ~4s for the state
# to land. NOTE: callers must still `kill` the PID afterwards regardless of
# the result: a process left alive holds bats' internal fd and hangs the
# whole file.
_proc_state() {
  local pid="$1"
  if [ -r "/proc/$pid/stat" ]; then
    sed 's/^[^)]*) //' "/proc/$pid/stat" 2>/dev/null | cut -d' ' -f1
  else
    ps -o stat= -p "$pid" 2>/dev/null | tr -d '[:space:]' | cut -c1
  fi
}
process_exited() {
  local pid="$1" i st
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    kill -0 "$pid" 2>/dev/null || return 0
    st="$(_proc_state "$pid")"
    case "$st" in Z*) return 0 ;; esac
    sleep 0.2
  done
  return 1
}

# Stop a backgrounded _clipboard_watcher without hanging the test: a TERM to
# the watcher subshell is deferred while it sits blocked in inotifywait or
# fswatch, so kill the blocking watch tool (scoped to the watched dir) right
# after signalling, then reap. Polling-mode watchers need only the kill+wait.
# The wait is gated on process_exited so a watcher that survives the reap (a
# box with the watch tools but no pkill) skips the wait instead of blocking;
# the teardown sweep catches the straggler.
stop_watcher() {
  local pid="$1" dir="$2"
  kill "$pid" 2>/dev/null || true
  pkill -f "inotifywait.*$dir" 2>/dev/null || true
  pkill -f "fswatch.*$dir" 2>/dev/null || true
  if process_exited "$pid"; then
    wait "$pid" 2>/dev/null || true
  fi
}

# Portable timeout: GNU timeout on Linux, perl alarm on macOS.
# Available to all test files via setup.bash.
_portable_timeout() {
  local secs="$1"; shift
  if command -v timeout &>/dev/null; then
    timeout "$secs" "$@"
  elif command -v perl &>/dev/null; then
    perl -e 'alarm shift @ARGV; exec @ARGV' "$secs" "$@"
  else
    "$@"
  fi
}

_common_teardown() {
  # Restore real HOME so later tests in the same process don't accidentally
  # inherit the isolated home
  [[ -n "${_REAL_HOME:-}" ]] && HOME="$_REAL_HOME"
  # Reap any watch tool a test (or a code path under test, e.g. exec_claude's
  # real watcher) left blocked on this test's temp dir: a deferred TERM never
  # lands while inotifywait/fswatch blocks, and the straggler holds bats' fd
  # and hangs the file. Scoped to TEST_TEMP so nothing else is touched.
  pkill -f "inotifywait.*$TEST_TEMP" 2>/dev/null || true
  pkill -f "fswatch.*$TEST_TEMP" 2>/dev/null || true
  # Docker auto-creates a missing bind-mount TARGET as root, so an integration
  # test can leave directories the host user cannot remove. On Linux CI the uid
  # remap hides it; on macOS Docker Desktop it does not, and the failing rm made
  # teardown return non-zero, which bats reports as the TEST failing. A leftover
  # temp dir is not a test result, so never let it decide one.
  rm -rf "$TEST_TEMP.mock_bin" 2>/dev/null || true
  rm -rf "$TEST_TEMP.standin" 2>/dev/null || true
  rm -rf "$TEST_TEMP" 2>/dev/null
  if [[ -d "$TEST_TEMP" ]]; then
    chmod -R u+rwX "$TEST_TEMP" 2>/dev/null || true
    rm -rf "$TEST_TEMP" 2>/dev/null || true
  fi
  return 0
}

# Call one CLI function in a subshell WITHOUT process substitution.
#
# The integration tests used `bash -c "source <(sed ... "$CLI"); somefunc"`.
# That is fragile: on macOS every test using it failed with
# "container_name_for: command not found", because the /dev/fd stream backing
# the substitution is not reliably readable from the -c shell. A temp file is
# boring and works everywhere.
cli_call() {
  local fn="$1"; shift
  local tmp="${TEST_TEMP:-${TMPDIR:-/tmp}}/cli-call-$$-$RANDOM.sh"
  sed 's/^set -euo pipefail$/# [stripped for cli_call]/' "$CLI" > "$tmp" || return 1
  local rc=0
  bash -c 'source "$1" || exit 1; shift; "$@"' _ "$tmp" "$fn" "$@" || rc=$?
  rm -f "$tmp"
  return $rc
}

# The container name cleat will use for $INT_PROJECT (optional box as $1).
#
# Centralized on purpose. Every integration test needs this name. Spelling the
# call out at each site is how one quoting slip (single quotes around the path
# argument, so the literal text got hashed instead of the path) reached seven
# sites at once. All seven then failed with a baffling "No such container".
# One place to get right, plus a sanity gate: a name still carrying a `$` or a
# space is a quoting bug rather than a container that vanished. Say so.
int_cname() {
  local box="${1:-}" name
  if [[ -n "$box" ]]; then
    name="$(cli_call container_name_for "$INT_PROJECT" "$box")" || return 1
  else
    name="$(cli_call container_name_for "$INT_PROJECT")" || return 1
  fi
  case "$name" in
    ''|*'$'*|*[[:space:]]*)
      echo "int_cname: bogus container name '$name' for project '$INT_PROJECT'" >&2
      return 1
      ;;
  esac
  printf '%s\n' "$name"
}

# Source the CLI (without running main).
#
# The CLI runs under `set -euo pipefail` in production. In tests:
#   - `-e` conflicts with bats' ERR trap, so we can't keep it while sourced
#   - `-u` and `pipefail` are safe and catch real bugs, so we preserve them
#
# This means sourced tests now catch unbound variables and pipe failures.
# The strict-mode smoke tests in test/unit/smoke.bats are the second line
# of defense: they exec the real binary under full strict mode to catch
# bugs that `-e` would surface at runtime but sourced tests can't.
source_cli() {
  local _cli_tmp
  # Write into the per-test TEST_TEMP dir (a fresh `mktemp -d`), NOT a
  # top-level `mktemp` file. On overlayfs-backed /tmp (Linux CI containers),
  # a recycled `mktemp` name can return a stale page-cache view of a just-
  # deleted file, so `source` reads OLD CLI content. That non-determinism
  # made the mutation harness flap (a mutated bin/cleat sourced as pristine →
  # spurious MISSED). A brand-new path under TEST_TEMP avoids inode recycling.
  #
  # Nested as <temp>/repo/bin/ so the sourced copy sits where the real script
  # sits in an install: SCRIPT_DIR becomes <temp>/repo/bin and REPO_DIR
  # <temp>/repo. Flat under TEST_TEMP, REPO_DIR resolved to TEST_TEMP's PARENT
  # (i.e. /tmp), so anything the CLI derives from its own install root pointed
  # at a shared directory during tests. A docker/ context is planted alongside
  # for the same reason: `_do_build` refuses without one (a Homebrew keg on
  # macOS before 12.3 genuinely has none), and a test meaning to reach the
  # build should not have to know that.
  local _cli_root="${TEST_TEMP:-$(mktemp -d)}/repo"
  mkdir -p "$_cli_root/bin" "$_cli_root/docker"
  : > "$_cli_root/docker/Dockerfile"
  _cli_tmp="$_cli_root/bin/cleat-source.sh"
  # Strip `set -euo pipefail` entirely for sourced tests. Keeping any of
  # -e/-u/-o pipefail introduces subtle test-order pollution in bats because
  # function overrides and global state interact with bash's strict checks
  # differently across test files.
  #
  # Strict mode IS tested, but via the smoke layer (test/unit/smoke.bats)
  # which runs the real binary as a subprocess under full `set -euo pipefail`.
  # That layer caught the corrupted-cache bug that sourced tests missed.
  sed 's/^set -euo pipefail$/# [stripped for testing; strict mode via smoke.bats]/' "$CLI" > "$_cli_tmp"
  # bats runs a test under a DEBUG trap that copies a stack trace at every
  # command. Over the 2.2 MB copy that was half the cost of a test. So the
  # trap (bats' own or a test's) is lifted while the copy is read and put
  # back after. Then bats is told to leave the folder of the copy out of its
  # trace (a bats from 1.5.0 has the call), so the CLI functions a test
  # calls are not traced either. Lines of the test file still are: a failure
  # names the line of the test, not the frames inside the CLI. A CLI function
  # that exits or reads an unset variable is named at the line before its call.
  # test_tree.bats fails when this folder is not on the list bats leaves out.
  local _cli_dbg
  _cli_dbg="$(trap -p DEBUG)"
  trap - DEBUG
  source "$_cli_tmp"
  if [[ -n "$_cli_dbg" ]]; then eval "$_cli_dbg"; fi
  if declare -F bats_add_debug_exclude_path > /dev/null; then
    case " ${BATS_DEBUG_EXCLUDE_PATHS[*]-} " in
      *" $_cli_root/bin "*) ;;
      *) bats_add_debug_exclude_path "$_cli_root/bin" ;;
    esac
  fi
  rm -f "$_cli_tmp"
  # Default to a non-WSL host. The shipped _is_wsl greps /proc/version for
  # "microsoft"; the Windows/WSL2 CI leg runs on a real microsoft-WSL2 kernel,
  # where the true _is_wsl silently flips the docker-gate, disk-help and prune
  # advisory branches (bin/cleat ~9245/9666/9751) and breaks tests that stub
  # _is_docker_desktop/_is_macos but assume a non-WSL host. Off-WSL this is a
  # no-op (the real _is_wsl already returns false). Tests that exercise WSL
  # behavior override this in their own body, after setup.
  _is_wsl() { return 1; }
  # Default the docker-cap socket-liveness guard to TRUE so the cap-mount tests
  # are deterministic regardless of whether the CI/dev host actually has a
  # /var/run/docker.sock. Tests exercising the missing-socket guard override
  # this to return 1, and the engine-aware tests override _docker_context_endpoint.
  _host_sock_is_live() { return 0; }
  # A sourced test has no terminal: stdin and stdout are files and the size
  # is never told. The screen kit asks _ui_terminal before it draws a screen
  # and gives the typed form when the answer is no, so the default here says
  # yes and a screen draws into the test's output. The window's size stays
  # the test's own (_term_rows, _term_cols), so a window too small still
  # falls to the typed form. The real check is walked in a real terminal
  # (egress_pty.bats) and a test of the check itself takes the function's
  # text from the file.
  _ui_terminal() { return 0; }
  # NOTE: _docker_pool_is_vm is deliberately NOT defaulted here. It is DERIVED
  # from _is_macos + _is_docker_desktop, and the prune "ready:" VM-advisory tests
  # stub those two and expect the derived value to follow. A blanket default here
  # shadows that derivation and makes those tests read an empty VM readiness line.
  # Tests that need a fixed daemon location stub _docker_pool_is_vm in their own
  # body: host-local as `return 1` (the docker-cap socket tests), VM as `return 0`.
}

# A UTF-8 locale this host has, by its name, the plain ones first, so a test
# reads the same on every host: Linux ships C.utf8 and a Mac en_US.UTF-8.
# Nothing when the host has none.
ui_utf8_locale() {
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

# A natural-language UTF-8 locale this host has, the kind a person's terminal
# runs in (en_US.UTF-8 on a Mac and on most Linux desktops), or nothing. Never
# C, POSIX or C.UTF-8: under those a range of a pattern is ASCII anyway, so a
# test of the collation pin would pass whether the pin is there or not.
ui_natural_locale() {
  local all pick
  all="$(locale -a 2>/dev/null || true)"
  for pick in en_US.UTF-8 en_US.utf8 en_GB.UTF-8 en_GB.utf8; do
    if printf '%s\n' "$all" | grep -x "$pick" >/dev/null; then
      printf '%s' "$pick"
      return 0
    fi
  done
  # grep in C reads the ranges as ASCII, whatever locale the test runs in.
  pick="$(LC_ALL=C grep -E '^[a-z][a-z]_[A-Z][A-Z]\.(UTF-?8|utf-?8)$' <<< "$all" || true)"
  printf '%s' "${pick%%$'\n'*}"
}

# The UTF-8 character type a test of the reads runs under, into UTF8_TYPE:
# C.UTF-8 where the host has it, else the natural one. A host with neither
# skips the test.
utf8_type() {
  local all pick
  all="$(locale -a 2>/dev/null || true)"
  UTF8_TYPE=""
  for pick in C.UTF-8 C.utf8; do
    if [ -z "$UTF8_TYPE" ] && grep -x "$pick" >/dev/null <<< "$all"; then UTF8_TYPE="$pick"; fi
  done
  [ -n "$UTF8_TYPE" ] || UTF8_TYPE="$(ui_natural_locale)"
  [ -n "$UTF8_TYPE" ] || skip "this host has no UTF-8 locale"
}

# A start of cleat by a user who has one locale variable, <LANG|LC_ALL>, at the
# type utf8_type found: every variable of _CLEAT_LOCALE_VARS leaves the
# environment, that one is exported and the pin at the top of bin/cleat runs.
# For a test that sourced the CLI, in the shell that calls it.
user_locale_start() {                    # <LANG|LC_ALL>
  local _v
  for _v in $_CLEAT_LOCALE_VARS; do unset "$_v"; done
  export "$1=$UTF8_TYPE"
  _cleat_locale_pin
}

# A stand-in of a program that writes down what it is told of the locale: at
# each start it appends to <log> the lines of its environment that name one
# of those eight variables, sorted, then a line ---. Behind that it does
# <rest>, lines of sh. The names stand here, since the program has no CLI.
locale_teller() {                        # <program> <log> [<rest>]
  local _tool
  _tool="$1"
  mkdir -p "${_tool%/*}"
  cat > "$_tool" << EOF
#!/bin/sh
{ env | LC_ALL=C grep -E '^(LC_ALL|LANG|LC_COLLATE|LC_CTYPE|LC_NUMERIC|LC_TIME|LC_MONETARY|LC_MESSAGES)=' \\
  | LC_ALL=C sort; echo ---; } >> "$2"
${3:-}
EOF
  chmod +x "$_tool"
}

# Waits up to 10 seconds until <log> holds <n> starts of such a stand-in.
locale_told() {                          # <log> <n>
  local _i=0
  while [ "$_i" -lt 100 ]; do
    if [ "$(LC_ALL=C grep -cxe --- "$1" 2>/dev/null)" -ge "$2" ] 2>/dev/null; then return 0; fi
    sleep 0.1
    _i=$((_i + 1))
  done
  echo "no $2 starts in $1:" >&2
  cat "$1" >&2 || true
  return 1
}

# For a test of a screen made of the screen kit's builders that holds a row
# to a width. The kit counts characters, which bash does in the locale it
# runs in. A person's terminal is UTF-8, so the test runs in a UTF-8 locale
# this host has. A host with none skips it, as an environment fact: there
# bash counts a glyph as three bytes and the kit only cuts early.
ui_utf8() {
  local loc
  loc="$(ui_utf8_locale)"
  [ -n "$loc" ] || skip "no UTF-8 locale available on this host"
  LC_ALL="$loc"
  export LC_ALL
}

# The keys of a screen's test: ui_keys <word>... The one seam for every screen
# on the screen kit. It replaces the kit's key reader, _ui_key, which then
# hands the words out one a read: UP DOWN LEFT RIGHT SPACE ENTER QUIT ESC
# OTHER. A screen that reads a key any other way gets none of them.
#
# The words and the place in them are files, $TEST_TEMP/keys and
# $TEST_TEMP/kp, so a screen under `run` and one called in the test's own
# shell read the same stream. A test may read kp for how many keys a screen
# asked for.
#
# Once the words are spent every read is answered QUIT, since a screen leaves
# on q. That answer is bounded. A screen that ignores q would otherwise read
# QUIT for ever and its test would hang until somebody killed the run. After
# UI_KEYS_SPARE such reads the seam says so and ends the shell with status
# 97: the test fails with the reason in its output.
#
# ui_keys_next prints the next word of the stream and steps on. A test that
# replaces _ui_key itself, to do something between two keys, reads the stream
# through it.
UI_KEYS_SPARE=20
ui_keys() {
  printf '%s\n' "$@" > "$TEST_TEMP/keys"
  echo 0 > "$TEST_TEMP/kp"
  _UI_KEYS_COUNT=$#
  ui_keys_next() {
    local n
    n="$(cat "$TEST_TEMP/kp")"
    echo $(( n + 1 )) > "$TEST_TEMP/kp"
    sed -n "$(( n + 1 ))p" "$TEST_TEMP/keys" | grep . || echo QUIT
  }
  _ui_key() {
    local n
    n="$(cat "$TEST_TEMP/kp")"
    if [ "$n" -ge $(( _UI_KEYS_COUNT + UI_KEYS_SPARE )) ]; then
      echo "ui_keys: the screen read $UI_KEYS_SPARE keys after its $_UI_KEYS_COUNT were spent. Each was answered q and it never left. A screen leaves on q." >&2
      exit 97
    fi
    _UI_KEY="$(ui_keys_next)"
  }
}

# The word the kit's real key reader names the next key on stdin with, on a
# line of its own: for a test of the reader itself, which feeds it bytes.
ui_key_word() {
  _ui_key
  printf '%s\n' "$_UI_KEY"
}

# The window the terminal answers stty size with: ui_window <answer>. The kit
# reads the window by running stty itself (exec stty size), which no function
# can stand in for. So a stub named stty goes first in PATH. It prints the
# answer for size and does nothing for anything else. The answer is a file,
# $TEST_TEMP/tty-size, so a second call changes the window under a screen
# that stands, as a resize does. No signal says so. An empty answer
# makes size fail, as on a terminal that cannot tell.
ui_window() {                            # <answer, as "24 80">
  mkdir -p "$TEST_TEMP/tty-bin"
  if [ ! -x "$TEST_TEMP/tty-bin/stty" ]; then
    cat > "$TEST_TEMP/tty-bin/stty" <<STUB
#!/bin/sh
[ "\$1" = size ] || exit 0
[ -s "$TEST_TEMP/tty-size" ] || exit 1
cat "$TEST_TEMP/tty-size"
STUB
    chmod +x "$TEST_TEMP/tty-bin/stty"
    PATH="$TEST_TEMP/tty-bin:$PATH"
  fi
  if [ -n "$1" ]; then printf '%s\n' "$1" > "$TEST_TEMP/tty-size"; else : > "$TEST_TEMP/tty-size"; fi
}

# The line a screen says before its plain form when the window is too small
# to draw it (_ui_too_small), as a terminal shows it after the mark.
UI_SMALL_LINE="The window is too small to draw this screen. Its plain form follows."

# How many times a walk's output holds that line whole: ui_small_count <file>.
ui_small_count() {                       # <file>
  grep -c -F "$UI_SMALL_LINE" "$1" || true
}

# A terminal where the terminal itself is why no screen is drawn, for a test
# that holds the line of a window too small away from it: ui_not_drawn_for
# pipe (stdin or stdout no terminal), dumb (TERM=dumb) or unsized (no size
# told). setup says yes for every sourced test (_ui_terminal), so the real
# check is taken from the file first. The other two are said to hold.
ui_not_drawn_for() {                     # <pipe|dumb|unsized>
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p' "$CLI")"
  _is_interactive() { return 0; }
  _term_measured() { return 0; }
  TERM=xterm-256color
  case "$1" in
    pipe) _is_interactive() { return 1; } ;;
    dumb) TERM=dumb ;;
    unsized) _term_measured() { return 1; } ;;
    *) echo "ui_not_drawn_for: no such reason: $1" >&2; return 1 ;;
  esac
}

# For a test whose DEBUG trap records every fork a key costs. The kit reads
# the window before every frame and after every key of a typed field, by one
# command substitution that runs stty by exec (_term_size once, called by
# _ui_measure). That one is allowed: rc 0 when <command> is it or the exec
# inside it, run by <function> (the trap passes ${FUNCNAME[1]}). The reading
# in the trap's own shell is counted in UI_READS, so the test can hold that
# a frame read the window. Anything else is no exception: the two readings
# _ui_measure falls back to are recorded. A test that uses it puts a window
# in with ui_window.
ui_reading() {                           # <command> <function>
  [ "${2:-}" = _term_size ] || return 1
  case "$1" in
    '_TERM_SZ="$(exec stty size 2>/dev/null)"'|'_TERM_SZ="$(exec stty size 2> /dev/null)"')
      UI_READS=$(( ${UI_READS:-0} + 1 ))
      return 0 ;;
    'exec stty size 2>/dev/null'|'exec stty size 2> /dev/null') return 0 ;;
  esac
  return 1
}

# Typing that holds an Esc and goes on later, for a test of a typed field.
# Esc alone goes back once nothing has followed it for a second
# (_read_esc_rest). What is typed after it must then stay unread.
#
# The writer of such a test used to sleep a fixed two seconds after the Esc.
# That held only while the field read the Esc within the first of them. The
# field draws its frame first. Under bats, whose DEBUG trap runs on every
# command, one frame of the egress editor takes half a second on bash 3.2.
# On a machine busy with other runs the field reached its Esc more than a
# second late, the later typing landed inside Esc's second and read as a key
# chord: the field stayed open and took the typing for its line (2026-11-19,
# the bash 3.2 leg of a whole-suite run).
#
# ui_esc_watch, called by the test first, leaves a mark each time the kit
# starts to read what follows an Esc. ui_typed_esc_then is the writer: it
# types <keys that end in Esc>, waits for that mark, waits <seconds> more
# and types <the rest>. Both texts are printf formats (\033, \n). So the
# seconds count from the moment the field has read its Esc, however slow
# the shell that draws it. With no mark after twenty seconds it types the
# rest all the same, so a field that never reads an Esc fails its test and
# does not hang it.
ui_esc_watch() {
  rm -f "$TEST_TEMP/esc-read"
  eval "_ui_esc_rest_real() $(declare -f _read_esc_rest | sed 1d)"
  _read_esc_rest() {
    : > "$TEST_TEMP/esc-read"
    _ui_esc_rest_real
  }
}
ui_typed_esc_then() {                    # <keys that end in Esc> <seconds> <the rest>
  local n=0
  # A mark an earlier field of the same test left is not this one's.
  rm -f "$TEST_TEMP/esc-read"
  # The keys are a printf format on purpose.
  printf "$1"
  until [ -e "$TEST_TEMP/esc-read" ] || [ "$n" -ge 200 ]; do
    sleep 0.1
    n=$(( n + 1 ))
  done
  sleep "$2"
  printf "$3"
}

# A host with no jq. A function override is the reliable mocking level here
# (testing rule 5): PATH surgery cannot hide jq from `command -v` without
# rebuilding a minimal PATH that cmd_run would then be missing half of.
_hide_jq() {
  command() {
    if [ "$1" = "-v" ] && [ "$2" = "jq" ]; then return 1; fi
    builtin command "$@"
  }
}

# Enable the docker stub by prepending MOCK_BIN to PATH
use_docker_stub() {
  export PATH="$MOCK_BIN:$PATH"
}

# A mkdir on the PATH that answers yes without a word for a directory that is
# there and is the real one otherwise. It is the answer a maker who came second
# gets from the mkdir of uutils coreutils (Ubuntu from 25.10 on) when two make
# one directory at once: with it every second maker is such a one.
yes_mkdir() {
  local real
  real="$(command -v mkdir)"
  rm -f "$MOCK_BIN/mkdir"
  printf '%s\n' '#!/bin/sh' "if [ \$# = 1 ] && [ -d \"\$1\" ]; then exit 0; fi" \
    "exec '$real' \"\$@\"" > "$MOCK_BIN/mkdir"
  chmod +x "$MOCK_BIN/mkdir"
  use_docker_stub
  hash -r
}

# The box a test means. A box made on a Mac gets a Claude folder of its own and
# a box of any other host does not. One function of bin/cleat decides that
# (_box_claude_home_own). A test about the box of a Linux host pins that one
# answer and nothing else of the host, so on a Mac runner every other branch
# it reaches is the one a Mac takes. Call either after source_cli and after
# pin_host_mac. The integration tests run on their real host and pin nothing.
#
# For a sourced test the function is replaced.
pin_box_linux() { _box_claude_home_own() { return 1; }; }

# For the real binary CLI names a copy for the rest of the test, made from the
# file CLI names now, so a change of the mutation harness is in it. The product
# reads no variable that decides this.
pin_box_linux_cli() {
  [[ "$CLI" != "$TEST_TEMP/linux-box/bin/cleat" ]] || return 0
  linux_box_cli "$CLI" "$TEST_TEMP/linux-box" || return 1
  CLI="$TEST_TEMP/linux-box/bin/cleat"
}

# The copy of <cli> in <root>/bin in which that function says no. The other
# names of the repo stand beside it as links, so the copy finds there what the
# original finds. False when the function is not where it is looked for.
linux_box_cli() {                        # <cli> <root> [<what it answers>]
  local f
  mkdir -p "$2/bin" || return 1
  for f in "$PROJECT_ROOT"/* "$PROJECT_ROOT"/.git; do
    [[ "${f##*/}" != bin && -e "$f" && ! -e "$2/${f##*/}" ]] || continue
    ln -s "$f" "$2/${f##*/}" || return 1
  done
  if ! LC_ALL=C awk -v rc="${3:-1}" 'index($0, "_box_claude_home_own() {") == 1 {
      print "_box_claude_home_own() { return " rc "; }"
      print "_replaced" $0
      n++
      next
    }
    { print }
    END { exit (n == 1 ? 0 : 1) }' "$1" > "$2/bin/cleat"; then
    echo "linux_box_cli: _box_claude_home_own is not where it was in $1" >&2
    return 1
  fi
  chmod +x "$2/bin/cleat"
}

# A Mac, for a test of what a box made there gets. bin/cleat tells one by
# OSTYPE or by `uname -s`. For a sourced test the function that asks is
# replaced. For the real binary OSTYPE is exported (bash takes it from its
# environment) and a stand-in uname stands first on the PATH. It answers -s
# alone, by OSTYPE. It hands any other call to the real one. On a Mac
# runner all of that says what is so.
#
# On a Mac cleat also asks the login Keychain and lists the boxes that mount the
# whole Claude folder. Both answer with nothing here, unless the test planted
# an answer of its own before the pin or plants one after it.
pin_host_mac() {
  _is_macos() { return 0; }
  local real
  OSTYPE=darwin24
  export OSTYPE
  if [[ ! -e "$MOCK_BIN/uname" ]]; then
    real="$(command -v uname)"
    printf '%s\n' '#!/bin/sh' "if [ \"\$*\" != -s ]; then exec '$real' \"\$@\"; fi" \
      'case "${OSTYPE:-}" in darwin*) echo Darwin ;; *) echo Linux ;; esac' > "$MOCK_BIN/uname"
    chmod +x "$MOCK_BIN/uname"
  fi
  case ":$PATH:" in *":$MOCK_BIN:"*) ;; *) use_docker_stub ;; esac
  hash -r
  if [[ ! -e "$MOCK_BIN/security" ]]; then
    printf '%s\n' '#!/bin/sh' 'exit 44' > "$MOCK_BIN/security"
    chmod +x "$MOCK_BIN/security"
  fi
  if ! _ps_filter_planted "name=^cleat-" "volume=/home/coder/.claude"; then
    mock_docker_ps_filter "" "name=^cleat-" "volume=/home/coder/.claude"
  fi
}

# A docker that remembers its boxes (test/fixtures/box_engine), for a sourced
# test and for the real binary alike. The calls are recorded as the stub
# records them. After pin_host_mac or pin_box_linux.
use_box_engine() {
  export BOX_ENGINE="$TEST_TEMP/engine"
  export BOX_ENGINE_STUB="$TEST_DIR/fixtures/mock_bin/docker"
  mkdir -p "$BOX_ENGINE/boxes"
  ln -sf "$TEST_DIR/fixtures/box_engine" "$MOCK_BIN/docker"
  use_docker_stub
  hash -r
}

# A box of that docker. An old one mounts the host's whole Claude folder, an
# own one has a folder of its own.
engine_box() {                           # <name> <state> <old|own>
  mkdir -p "$BOX_ENGINE/boxes/$1"
  printf '%s\n' "$2" > "$BOX_ENGINE/boxes/$1/state"
  {
    printf '%s\n' /workspace /home/coder/.claude/settings.json /home/coder/.claude/projects/-workspace
    if [[ "$3" == old ]]; then echo /home/coder/.claude; fi
  } > "$BOX_ENGINE/boxes/$1/mounts"
}

engine_state() { cat "$BOX_ENGINE/boxes/$1/state" 2>/dev/null || echo gone; }

# Set mock docker responses by overriding the CLI's check functions directly.
# This avoids all file/env/subshell race conditions.
_MOCK_PS_MATCH=""
_MOCK_PS_A_MATCH=""

mock_docker_ps() {
  _MOCK_PS_MATCH="$1"
  # Override the function AND write the file (for commands that call docker directly)
  is_running() {
    [[ "$1" == "$_MOCK_PS_MATCH" ]]
  }
  printf '%s\n' "$1" > "$DOCKER_MOCK_DIR/ps_output"
}

mock_docker_ps_a() {
  _MOCK_PS_A_MATCH="$1"
  container_exists() {
    [[ "$1" == "$_MOCK_PS_A_MATCH" ]]
  }
  printf '%s\n' "$1" > "$DOCKER_MOCK_DIR/ps_a_output"
}

mock_docker_images() {
  if [[ "$1" == "$IMAGE_NAME" ]]; then
    image_exists() { return 0; }
  else
    image_exists() { return 1; }
  fi
  printf '%s\n' "$1" > "$DOCKER_MOCK_DIR/images_output"
}

mock_docker_inspect() {
  printf '%s\n' "$1" > "$DOCKER_MOCK_DIR/inspect_output"
}

# Declare one inspect answer. Opts this test into fixture mode on first call.
# Repeating a format for one container builds a sequence answered in
# declaration order, and the last record repeats. In the value, `\n` and `\t`
# expand and nothing else does, so `\n` answers on two lines the way a
# {{println}} template does and a JSON value is written verbatim. A raw newline
# would split the record, so it is refused rather than silently truncated.
mock_docker_inspect_field() {
  _mock_inspect_record "$DOCKER_MOCK_DIR/inspect" "$@"
}

# The same for `docker volume inspect`, one file per volume name.
mock_docker_volume_inspect_field() {
  _mock_inspect_record "$DOCKER_MOCK_DIR/volume_inspect" "$@"
}

_mock_inspect_record() {   # dir name format value
  case "$3" in
    ''|*$'\t'*|*$'\n'*)
      echo "mock inspect fixture: the format must be one line with no tab: $3" >&2
      return 1 ;;
  esac
  case "$4" in
    *$'\n'*)
      echo "mock inspect fixture: write a newline in the value as \\n" >&2
      return 1 ;;
  esac
  mkdir -p "$1"
  printf '%s\t%s\n' "$3" "$4" >> "$1/$2"
}

# The `docker top` process table, header row first. With no file the stub prints
# nothing, which _box_has_live_agent reads as "live" (its fail-safe).
mock_docker_top() {
  printf '%s\n' "$@" > "$DOCKER_MOCK_DIR/top_output"
}

# Register an image ref as "cached locally" so `docker image inspect <ref>`
# returns success. Used by tests that exercise _do_pull's local-cache
# short-circuit.
mock_docker_image_cached() {
  printf '%s\n' "$1" >> "$DOCKER_MOCK_DIR/cached_images"
}

# The answer the stub gives `docker ps` for one set of --filter values, given
# in the order the code passes them: mock_docker_ps_filter <output> <filter>...
mock_docker_ps_filter() {
  local out="$1"
  shift
  mkdir -p "$DOCKER_MOCK_DIR/ps_filter"
  printf '%s\n' "$out" > "$DOCKER_MOCK_DIR/ps_filter/$(_ps_filter_key "$@")"
}

# The name of the file that holds the answer for these filters.
_ps_filter_key() {
  local pf="" f k
  for f in "$@"; do pf+="$f;"; done
  k="$(printf '%s' "$pf" | cksum)"
  printf '%s' "${k%% *}"
}

_ps_filter_planted() { [[ -f "$DOCKER_MOCK_DIR/ps_filter/$(_ps_filter_key "$@")" ]]; }

# Plant a measured uid answer for this engine (concept/45). The measurement is
# Linux-only (macOS keeps the host's own ids), so a test that plants one is
# testing the Linux path. Say so, or the macOS shards would take the gate and
# never read the plant.
int_uidmap_write() {
  _is_macos() { return 1; }
  mkdir -p "$CLEAT_CONFIG_DIR/state"
  local ep; ep="$(_docker_context_endpoint)"
  printf '%s\t%s\t%s\t%s\n' "${DOCKER_HOST:-${DOCKER_CONTEXT:-default}}" \
    "${ep:--}" "$(id -u)" "$1" > "$CLEAT_CONFIG_DIR/state/uidmap"
}

# A throwaway checkout for the mutation harness: its real script with the
# registry replaced by the entries in $1, its real lock library, the twelve
# tracked targets as one-line files that read "pristine <path>", and a
# test/unit/probe.bats that appends test/setup.bash and install.sh to
# $HARNESS_OBS, then fails. Run "$TEST_TEMP/harness/test/mutation_regressions.sh".
mutation_harness_tree() {
  local t="$TEST_TEMP/harness" f
  mkdir -p "$t/bin" "$t/docker" "$t/test/lib" "$t/test/unit" "$t/test/integration" \
    "$t/test/fixtures/mock_bin" "$t/test/e2e/lib"
  cp "$PROJECT_ROOT/test/lib/testlock.sh" "$t/test/lib/"
  ln -s "$PROJECT_ROOT/test/bats" "$t/test/bats"
  for f in bin/cleat install.sh docker/entrypoint.sh docker/open-bridge docker/clip-daemon \
    docker/clip docker/cleat-egress-shim test.sh test/integration/lifecycle.bats test/setup.bash \
    test/fixtures/mock_bin/docker test/lib/egress_int_teardown.bash test/lib/egress_shim.bash \
    test/e2e/check.sh test/e2e/host-facts.sh test/e2e/lib/engine-desktop-mac.sh test/e2e/egress-real.sh \
    test/e2e/egress-engine.sh test/e2e/open-owned.sh test/fixtures/read_bytes_guard.awk; do
    printf 'pristine %s\n' "$f" > "$t/$f"
  done
  awk -v reg="$1" '
    index($0, "echo \"${BOLD}Running regression mutations${RESET}\"") == 1 {
      print; while ((getline l < reg) > 0) print l; skip = 1; next
    }
    index($0, "echo \"${BOLD}Mutation test summary${RESET}\"") == 1 { skip = 0 }
    !skip { print }
  ' "$PROJECT_ROOT/test/mutation_regressions.sh" > "$t/test/mutation_regressions.sh"
  chmod +x "$t/test/mutation_regressions.sh"
  cat > "$t/test/unit/probe.bats" << 'PROBE'
@test "probe" {
  cat "$BATS_TEST_DIRNAME/../setup.bash" "$BATS_TEST_DIRNAME/../../install.sh" >> "$HARNESS_OBS"
  false
}
PROBE
}

# Read all recorded docker calls
docker_calls() {
  cat "$DOCKER_CALLS"
}

# Read only specific docker subcommands from recorded calls
docker_run_calls() {
  grep "^docker run " "$DOCKER_CALLS" || true
}

docker_exec_calls() {
  grep "^docker exec " "$DOCKER_CALLS" || true
}

docker_build_calls() {
  grep "^docker build " "$DOCKER_CALLS" || true
}

# The recorded `docker run` line for ONE container, anchored on `--name <cname> `.
# A bare `grep "$cname"` matches any OTHER container whose argv merely mentions
# this name (a gateway's label, a --volumes-from), and which line wins then
# depends on creation order. Anchoring removes the ordering dependency.
docker_run_line_for() {
  grep "^docker run " "$DOCKER_CALLS" | grep -F -e "--name $1 " | tail -1
}

# One `cleat run` of the CLI at <cli> as a process of its own, on the host the
# test pinned, from a home folder made fresh at one path. So two launches (of
# two releases, or on two hosts) can be compared byte for byte. Modes: plain,
# caps (every capability), a capability by its name, named (a second box),
# fork, caged. Leaves in <out>: line (the recorded docker run of the box),
# claude (names and kinds under ~/.claude), config (the names in Cleat's config
# folder) and said (what cleat printed). HL_HOME and HL_PROJECT stay for a
# look. A caged launch needs live enforcement and a validated engine, so there
# the CLI is read by a shell of its own that stands in for those facts.
HL_HOME="" HL_PROJECT="" HL_CNAME=""
home_launch() {                          # <cli> <mode> <out>
  local cli="$1" mode="$2" out="$3" root="$TEST_TEMP/hl" gw rc=0 caps="" a
  local args=(run)
  # What an earlier launch left goes aside whole.
  if [[ -e "$root" ]]; then mv "$root" "$root.$(ls -d "$root"* | grep -c .)"; fi
  HL_HOME="$root/home"
  HL_PROJECT="$HL_HOME/work/p"
  mkdir -p "$out" "$HL_PROJECT/.claude" "$HL_HOME/.claude" "$HL_HOME/.ssh" "$HL_HOME/.config/cleat/state"
  printf 'one\n' > "$HL_PROJECT/file"
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}\n' > "$HL_PROJECT/.claude/settings.json"
  printf '[user]\n\tname = A\n' > "$HL_HOME/.gitconfig"
  printf '{"model":"m","hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}\n' > "$HL_HOME/.claude/settings.json"
  printf 'my rules\n' > "$HL_HOME/.claude/CLAUDE.md"
  # The uid of the box, as _common_setup plants it.
  printf '%s\t-\t%s\t%s %s\n' "${DOCKER_HOST:-default}" "$(id -u)" "$(id -u)" "$(id -g)" \
    > "$HL_HOME/.config/cleat/state/uidmap"
  case "$mode" in
    plain|named|fork|caged) ;;
    caps) caps="git ssh gh hooks docker env" ;;
    *) caps="$mode" ;;
  esac
  if [[ -n "$caps" ]]; then
    printf '[caps]\n' > "$HL_HOME/.config/cleat/config"
    for a in $caps; do printf '%s\n' "$a" >> "$HL_HOME/.config/cleat/config"; done
  fi
  HL_CNAME="$(_hl_cname "$HL_PROJECT")"
  case "$mode" in
    named) args=(run b2); HL_CNAME="$HL_CNAME-b2" ;;
    fork) args=(run b2 --fork); HL_CNAME="$HL_CNAME-b2" ;;
  esac
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  # One engine for every host: its memory pool is a VM.
  mkdir -p "$DOCKER_MOCK_DIR/info"
  printf 'Docker Desktop\n' > "$DOCKER_MOCK_DIR/info/OperatingSystem"
  : > "$DOCKER_CALLS"
  if [[ "$mode" == caged ]]; then
    printf '[egress]\nmode = strict\n' > "$HL_HOME/.config/cleat/config"
    gw="$(sed -n 's/^_GATEWAY_IMAGE="\(.*\)"$/\1/p' "$cli")"
    mock_docker_image_cached "$gw"
    ( cd "$HL_PROJECT" && unset SSH_AUTH_SOCK && HOME="$HL_HOME" DOCKER_STUB_STRICT=1 _portable_timeout 120 bash -c '
        . "$1"
        _image_spec_version() { printf "%s" "$_IMAGE_SPEC_VERSION"; }
        _daemon_up() { return 0; }
        _is_wsl() { return 1; }
        _egress_engine_kind() { printf desktop-macos; }
        _EGRESS_ENFORCING=1
        _BOX=main
        cmd_run "$2"' home-launch "$cli" "$HL_PROJECT" ) > "$out/said" 2>&1 < /dev/null || rc=$?
  else
    ( cd "$HL_PROJECT" && unset SSH_AUTH_SOCK && HOME="$HL_HOME" DOCKER_STUB_STRICT=1 _portable_timeout 120 "$cli" "${args[@]}" ) \
      > "$out/said" 2>&1 < /dev/null || rc=$?
  fi
  docker_run_line_for "$HL_CNAME" > "$out/line"
  if [[ ! -s "$out/line" ]]; then
    echo "no docker run was recorded for $HL_CNAME ($mode, status $rc)" >&2
    cat "$out/said" >&2
    return 1
  fi
  ( cd "$HL_HOME/.claude" && find . \( -type d -exec printf 'dir %s\n' {} \; \) -o -exec printf 'other %s\n' {} \; ) \
    | LC_ALL=C sort > "$out/claude"
  ls -A "$HL_HOME/.config/cleat" | LC_ALL=C sort > "$out/config"
}

# The name of the main box of a folder, as the CLI makes it.
_hl_cname() {
  local n h
  n="$(basename "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  h="$(printf '%s' "$1" | _md5 | cut -c1-8)"
  printf 'cleat-%s-%s' "$n" "$h"
}

# The physical path of a file or a folder, a link at its own name followed too.
# Nothing for a path that is not there.
_shape_phys() {
  local p="$1" l n=0
  while [[ -L "$p" && $n -lt 20 ]]; do
    l="$(readlink "$p")"
    case "$l" in /*) p="$l" ;; *) p="${p%/*}/$l" ;; esac
    n=$((n + 1))
  done
  if [[ -d "$p" ]]; then (cd -P "$p" 2>/dev/null && pwd -P); return 0; fi
  [[ -e "$p" ]] || return 0
  printf '%s/%s\n' "$(cd -P "${p%/*}/" 2>/dev/null && pwd -P)" "${p##*/}"
}

# What a box with a Claude folder of its own may never be given. Reads one
# recorded docker run line and prints one line per fault, nothing when it is
# clean. No path in it holds a blank. HOME and the config folder are those of
# the launch, <key> names the session folder of its project and box.
#   G0  every bind is written as -v and a blank, the one form that is read here
#   G1  the whole Claude folder of the box is no bind
#   G2  the host's Claude folder is no source, by text or as the same folder
#   G3  a source inside it is plugins, read-only, or this box's session folder.
#       A link that leads into it is told by where it leads
#   G4  no single file is bound into a writable bind of a host folder. A host
#       folder is any source outside Cleat's
#       run folder. The project's own settings are let through by name: the
#       project is the box's to write anyway, the overlay only keeps the hook
#       commands of the host out of the box and no guard of the host rests on it.
#   G5  the workspace at its host path lies neither over nor under another bind
#   G6  the folder of the hook bridge is in no source but the project's own
_box_shape_audit() {                     # <line> <home> <cname> <key> <workspace>
  local line="$1" home="$2" cname="$3" key="$4" ws="$5" ph
  local run="$home/.config/cleat/run" ch="/home/coder/.claude" tok prev="" rest i j n=0
  local src=() dst=() opt=()
  [[ -n "$line" ]] || { echo "no docker run line"; return 0; }
  ph="$(_shape_phys "$home/.claude")"
  set -f
  for tok in $line; do
    case "$tok" in -v?* | --volume* | --mount*) echo "G0 a bind is written as ${tok%%=*}" ;; esac
    if [[ "$prev" == -v ]]; then
      src[n]="${tok%%:*}"
      rest="${tok#*:}"
      # One slash at the end names the same place.
      dst[n]="${rest%%:*}"
      dst[n]="${dst[n]%/}"
      opt[n]=rw
      case "$rest" in *:ro) opt[n]=ro ;; esac
      n=$((n + 1))
    fi
    prev="$tok"
  done
  set +f
  [[ "$n" -gt 0 ]] || echo "no bind in the line"
  i=0
  while [[ $i -lt $n ]]; do
    if [[ "${dst[i]}" == "$ch" ]]; then echo "G1 ${src[i]} is bound at $ch"; fi
    if [[ "${src[i]%/}" == "$home/.claude" || "${src[i]}" -ef "$home/.claude" ]]; then
      echo "G2 the host's Claude folder is bound at ${dst[i]}"
    fi
    case "${src[i]}" in
      "$home/.claude/plugins") if [[ "${opt[i]}" != ro ]]; then echo "G3 plugins is writable"; fi ;;
      "$home/.claude/projects/$key") ;;
      "$home/.claude/"*) echo "G3 ${src[i]} is bound" ;;
      *) case "$(_shape_phys "${src[i]}")" in "$ph"/*) echo "G3 ${src[i]} leads into the host's Claude folder" ;; esac ;;
    esac
    if [[ -f "${src[i]}" ]]; then
      j=0
      while [[ $j -lt $n ]]; do
        case "${src[j]}" in "$run"/*) j=$((j + 1)); continue ;; esac
        case "${src[i]}=${dst[i]}" in
          "$run/$cname/settings/project-settings.json=/workspace/.claude/settings.json") break ;;
          "$run/$cname/settings/project-settings.local.json=/workspace/.claude/settings.local.json") break ;;
        esac
        if [[ $i != "$j" && "${opt[j]}" == rw && "${dst[i]}" == "${dst[j]%/}/"* ]]; then
          echo "G4 the file ${dst[i]} lies in the writable ${dst[j]}"
        fi
        j=$((j + 1))
      done
    fi
    if [[ "${dst[i]}" == "$ws" ]]; then
      j=0
      while [[ $j -lt $n ]]; do
        if [[ $i != "$j" ]]; then
          case "${dst[j]}/" in "${dst[i]}"/*) echo "G5 ${dst[j]} lies under the workspace at its host path" ;; esac
          case "${dst[i]}/" in "${dst[j]}"/*) echo "G5 ${dst[j]} lies over the workspace at its host path" ;; esac
        fi
        j=$((j + 1))
      done
    fi
    if [[ "${src[i]}" != "$ws" ]]; then
      case "$run/$cname/hookbridge/" in "${src[i]%/}"/*) echo "G6 ${src[i]} holds the folder of the hook bridge" ;; esac
      case "${src[i]}/" in "$run/$cname/hookbridge"/*) echo "G6 ${src[i]} is in the folder of the hook bridge" ;; esac
    fi
    i=$((i + 1))
  done
  return 0
}

# Assert that a docker run call for a given container contains a substring.
# These use echo+exit instead of fail/return, so they work under set +e.
# Both take exactly (cname, needle). A `--` between them is the needle, not an
# end of options, and every recorded run line contains one.
# Usage: run assert_docker_run_has "container-name" "--memory 8g"
#        assert_success
assert_docker_run_has() {
  local cname="$1" needle="$2"
  local run_line
  run_line="$(docker_run_line_for "$cname")"
  if [[ -z "$run_line" ]]; then
    echo "No docker run call found for container '$cname'" >&2
    exit 1
  fi
  if [[ "$run_line" != *"$needle"* ]]; then
    echo "docker run for '$cname' missing '$needle'" >&2
    echo "Actual: $run_line" >&2
    exit 1
  fi
}

# Fails when no line is selected, like assert_docker_run_has: a container that
# was never created lacks everything, which proves nothing. To assert that a
# container was never created, run docker_run_line_for and assert_output "".
assert_docker_run_lacks() {
  local cname="$1" needle="$2"
  local run_line
  run_line="$(docker_run_line_for "$cname")"
  if [[ -z "$run_line" ]]; then
    echo "No docker run call found for container '$cname'" >&2
    exit 1
  fi
  if [[ "$run_line" == *"$needle"* ]]; then
    echo "docker run for '$cname' should not contain '$needle'" >&2
    exit 1
  fi
}

# assert_docker_exec_has <needle> searches every recorded call. With two
# arguments, <cname> <needle> searches only the first line of the `docker exec`
# records that name that container as a word, and fails when it has none: a
# gateway's exec never answers for its box.
assert_docker_exec_has() {
  if [[ $# -ge 2 ]]; then
    local cname="$1" want="$2" line found=0
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in "docker exec "*) ;; *) continue ;; esac
      case " $line " in *" $cname "*) ;; *) continue ;; esac
      found=1
      [[ "$line" == *"$want"* ]] && return 0
    done < "$DOCKER_CALLS"
    if [[ $found -eq 0 ]]; then
      echo "no docker exec recorded for container '$cname'" >&2
    else
      echo "docker exec for '$cname' missing '$want'" >&2
    fi
    grep "^docker exec" "$DOCKER_CALLS" >&2 || true
    exit 1
  fi
  local needle="$1"
  # Docker exec calls span multiple lines (bash -c with heredoc).
  # Read the entire DOCKER_CALLS file and search for needle.
  local all_calls
  all_calls="$(cat "$DOCKER_CALLS")"
  if [[ "$all_calls" != *"$needle"* ]]; then
    echo "docker exec missing '$needle'" >&2
    echo "Actual calls:" >&2
    grep "^docker exec" "$DOCKER_CALLS" >&2 || true
    exit 1
  fi
}

# ── A stand-in tool that records where it was started ─────────────────────
# cleat stands in / while it runs, so no host tool it or a helper of a
# session starts stands in the project, whose files the box writes. These
# helpers check that from outside: test/fixtures/standin_tool is linked under
# the names of host tools into a folder beside TEST_TEMP (outside every
# project, so the rebuilt PATH keeps it), put first on the PATH a test gives
# cleat. Each start is logged with its folder. The stand-in also stands for a
# tool that reads files of its working directory: a file standin_plant puts
# in a project makes it exit 97 and leave a mark instead of running.
#
# standin_setup NAME...: the folder STANDIN_BIN with one stand-in per NAME
# that names a tool on the test's PATH (a name with none is left out, so cleat
# never finds a stand-in with nothing behind it). Sets and exports
# STANDIN_LOG, STANDIN_MARK and STANDIN_HIJACKED.
standin_setup() {
  local _n
  STANDIN_BIN="$TEST_TEMP.standin/bin"
  mkdir -p "$STANDIN_BIN"
  for _n in "$@"; do
    command -v "$_n" > /dev/null 2>&1 || continue
    ln -sf "$TEST_DIR/fixtures/standin_tool" "$STANDIN_BIN/$_n"
  done
  STANDIN_LOG="$TEST_TEMP/standin.log"
  : > "$STANDIN_LOG"
  STANDIN_MARK="standin-mark-$$-$RANDOM"
  STANDIN_HIJACKED="$TEST_TEMP/standin.hijacked"
  rm -f "$STANDIN_HIJACKED"
  export STANDIN_BIN STANDIN_LOG STANDIN_MARK STANDIN_HIJACKED
}

# standin_plant DIR: the file in DIR a stand-in started there or below reads.
standin_plant() {
  printf '%s\n' "$STANDIN_MARK" > "$1/.standin-steer"
}

# standin_farm NAME...: a folder of links to every tool on the test's PATH
# but NAME..., printed. A PATH of it and the stand-ins has no such tool.
standin_farm() {
  local _farm="$TEST_TEMP.standin/farm" _d _n _oldifs="$IFS"
  mkdir -p "$_farm"
  IFS=:
  set -- "$@" -- $PATH
  IFS="$_oldifs"
  local _drop=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do _drop+=("$1"); shift; done
  shift
  for _d in "$@"; do
    [ -d "$_d" ] || continue
    ln -s "$_d"/* "$_farm"/ 2> /dev/null || true
  done
  for _n in ${_drop[@]+"${_drop[@]}"}; do rm -f "$_farm/$_n"; done
  printf '%s' "$_farm"
}

# mac_tools_setup: the folder MAC_BIN with awk, cut, sed and tr as those of a
# Mac (test/fixtures/mac_tools says what they do). A PATH that begins with it
# gives cleat the text tools of a Mac. The links are made here, for a checkout
# that keeps none.
mac_tools_setup() {
  local _n
  MAC_BIN="$TEST_TEMP.standin/mac"
  mkdir -p "$MAC_BIN"
  for _n in awk cut sed tr; do
    ln -sf "$TEST_DIR/fixtures/mac_tools/tool" "$MAC_BIN/$_n"
  done
  ln -sf "$TEST_DIR/fixtures/mac_tools/reader.pl" "$MAC_BIN/reader.pl"
}

# stat_of_host HOST: from here on the stat a sourced function calls answers as
# that of HOST. The hosts and the log stand in test/fixtures/stat_of_host.
stat_of_host() {                         # <busybox|chimera|gnu|gnu-old|mac>
  STAT_HOST="$1"
  STAT_REAL="${STAT_REAL:-$(type -P stat)}"
  export STAT_HOST STAT_REAL
  stat() { "$TEST_DIR/fixtures/stat_of_host" "$@"; }
}

# standin_starts: the log, one "<name> <folder>" line per start.
standin_starts() {
  cat "$STANDIN_LOG"
}

# standin_none_in DIR: prints each logged start in the physical DIR or below
# it and fails when there is one or when a stand-in found the planted file.
# Physical on both sides, so the /private of a Mac's TMPDIR cannot make two
# names of one folder look apart.
standin_none_in() {
  local _p _n _w _bad=0
  _p="$(cd -P "$1" && pwd -P)" || { echo "no folder $1" >&2; return 1; }
  while IFS=$'\t' read -r _n _w; do
    case "$_w" in
      "$_p" | "$_p"/*) printf 'started in the project: %s in %s\n' "$_n" "$_w"; _bad=1 ;;
    esac
  done < "$STANDIN_LOG"
  if [ -e "$STANDIN_HIJACKED" ]; then
    printf 'a stand-in read the planted file: %s\n' "$(cat "$STANDIN_HIJACKED")"
    _bad=1
  fi
  return "$_bad"
}

# standin_cleat SECS ARGS...: the real binary, run by the bash of the test
# by its absolute path (a stand-in named bash would otherwise take the
# shebang's lookup in the test's folder), with the stand-ins first on PATH
# and the docker stub behind them (no stand-ins before standin_setup).
# STANDIN_PATH, when set, is the PATH behind them in place of the test's.
standin_cleat() {
  local _secs="$1"
  shift
  _portable_timeout "$_secs" env \
    PATH="${STANDIN_BIN:+$STANDIN_BIN:}$MOCK_BIN:${STANDIN_PATH:-$PATH}" \
    HOME="$HOME" \
    ${XDG_CONFIG_HOME:+XDG_CONFIG_HOME="$XDG_CONFIG_HOME"} \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    "$BASH" "$CLI" "$@"
}

# ── A transcript swapped at the moment of its read ─────────────────────────
# A box can put a link or a FIFO in place of a transcript between the host's
# look at the name and its read. These make that swap land every time.
#
# swap_standin TOOL PATH WHAT: a stand-in for TOOL (tail or head), first on
# the PATH this sets, that on its first run moves PATH aside, puts a link to
# WHAT there (a FIFO when WHAT is "fifo"), runs the real tool and then puts
# the original back. A reader that opened the file before it runs the tool
# reads the original. One that hands the tool the name reads the link's
# target, or waits on the FIFO. Later runs are the real tool.
swap_standin() {                         # <tail|head> <path> <target|fifo>
  local _tool="$1" _path="$2" _what="$3" _real _dir="$TEST_TEMP/swapbin"
  _real="$(command -v "$_tool")"
  mkdir -p "$_dir"
  {
    printf '#!/bin/sh\n'
    printf 'if [ -e "%s/.ran" ]; then exec "%s" "$@"; fi\n' "$_dir" "$_real"
    printf ': > "%s/.ran"\n' "$_dir"
    printf 'mv "%s" "%s.orig"\n' "$_path" "$_path"
    if [ "$_what" = fifo ]; then
      printf 'mkfifo "%s"\n' "$_path"
    else
      printf 'ln -s "%s" "%s"\n' "$_what" "$_path"
    fi
    printf '"%s" "$@"\n' "$_real"
    printf 'rc=$?\n'
    printf 'rm -f "%s"\n' "$_path"
    printf 'mv "%s.orig" "%s"\n' "$_path" "$_path"
    printf 'exit $rc\n'
  } > "$_dir/$_tool"
  chmod +x "$_dir/$_tool"
  PATH="$_dir:$PATH"
}

# swap_call SECS PATH COMMAND...: COMMAND (a function of the CLI) in the
# background, its output and status in files. Waits at most SECS. A run that
# still waits then gets a writer for the FIFO at PATH, so no process of the
# test is left behind. The status is then 124. Prints the output.
swap_call() {                            # <secs> <path> <command...>
  local _secs="$1" _path="$2" _i=0 _pid _w
  shift 2
  rm -f "$TEST_TEMP/swap.rc"
  # The command in a subshell of its own: one that calls exit still leaves
  # its status.
  ( ( "$@" ) > "$TEST_TEMP/swap.out" 2>&1; echo "$?" > "$TEST_TEMP/swap.rc" ) &
  _pid=$!
  while [ ! -e "$TEST_TEMP/swap.rc" ] && [ "$_i" -lt $(( _secs * 10 )) ]; do
    sleep 0.1
    _i=$(( _i + 1 ))
  done
  if [ ! -e "$TEST_TEMP/swap.rc" ]; then
    if [ -p "$_path" ]; then
      ( exec 9> "$_path" ) &
      _w=$!
    fi
    _i=0
    while [ ! -e "$TEST_TEMP/swap.rc" ] && [ "$_i" -lt 50 ]; do sleep 0.1; _i=$(( _i + 1 )); done
    [ -z "${_w:-}" ] || kill "$_w" 2> /dev/null || true
    [ -z "${_w:-}" ] || wait "$_w" 2> /dev/null || true
    [ -e "$TEST_TEMP/swap.rc" ] || kill "$_pid" 2> /dev/null || true
    wait "$_pid" 2> /dev/null || true
    cat "$TEST_TEMP/swap.out"
    return 124
  fi
  wait "$_pid" 2> /dev/null || true
  cat "$TEST_TEMP/swap.out"
  return "$(cat "$TEST_TEMP/swap.rc")"
}

# The release news of the CLI under test, counted as seen three times in the
# config of this test's HOME. Its first showing at a terminal holds a launch
# for one key, which a walk of a session that is not about the news never
# types. A CLI with no news id is left alone.
pty_news_seen() {                        # [the cleat whose news is counted]
  local cli="${1:-$CLI}" id dir
  id="$(sed -n 's/^RELEASE_HIGHLIGHT_NEWS_ID="\(.*\)"$/\1/p' "$cli")"
  [ -n "$id" ] || return 0
  dir="${XDG_CONFIG_HOME:-$HOME/.config}/cleat/state"
  mkdir -p "$dir" && printf '%s 3\n' "$id" > "$dir/last_seen_version"
}

# Approve a project's .cleat as it is now, both classes and the bare names of
# the env file of <box>, the way cleat trust --yes does (the approved copy of
# concept/16). In the shell of a test that sourced the CLI it runs the CLI's
# own functions in a subshell. Elsewhere it runs the binary.
approve_cleat() {
  local project="$1" box="${2:-main}"
  if declare -F _cfg_approve >/dev/null 2>&1; then
    (
      _cfg_snapshot "$project" || exit 1
      _cfg_payloads "$_CFG_SNAP" "$project"
      _ac_env="$(_project_env_file "$project" "$box")"
      _project_env_view "$_ac_env" "$box"
      _cfg_approve "$project" PS "${_ac_env##*/}" "$(printf '%s\n' "$_PENV_BARE" | _canonical_caps)"
      _ac_rc=$?
      _cfg_snap_drop
      exit "$_ac_rc"
    )
  else
    "$CLI" trust --yes "$project" >/dev/null 2>&1
  fi
}
