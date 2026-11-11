#!/usr/bin/env bash
# Helpers for the tests that run the real bin/cleat in a real terminal.
# Sourced by test/unit/egress_pty.bats after test/setup.bash. bash 3.2 safe.
#
# A walk is one run of the binary under a pty. ptydrive.py starts it with the
# docker stub first in PATH and the isolated HOME of _common_setup, sends the
# keys and writes what the screen showed to $PTY_JSON. The pty_* readers
# print parts of that file, so a test asserts on the screen with run and
# assert_*. See test/pty/README.md.

PTYDRIVE="$PROJECT_ROOT/test/pty/ptydrive.py"
PTYCHECK="$PROJECT_ROOT/test/pty/ptycheck.py"

# A UTF-8 locale this host has. The plain ones first, so a walk reads the
# same on every host: the first name locale -a prints on a Mac is Dutch.
_pty_utf8_locale() {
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

# Skips the test when the host cannot run a walk. python3 is a tool the CI
# legs install, so its wording is the one test.sh counts as a tool skip. A
# host with no UTF-8 locale is an environment fact, as in hooks.bats.
_pty_setup() {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  PTY_LOCALE="$(_pty_utf8_locale)"
  [ -n "$PTY_LOCALE" ] || skip "no UTF-8 locale available on this host"
  # An empty project of its own, by its physical path. The checkout's git
  # remote would be evidence for a pack. The box file is named after the path.
  mkdir -p "$TEST_TEMP/proj"
  PROJECT="$(cd "$TEST_TEMP/proj" && pwd -P)"
  PTY_JSON="$TEST_TEMP/walk.json"
  PTY_TAPE="$TEST_TEMP/walk.tape"
  # Every walk is judged by the rules of ptycheck.py frames. A test whose
  # subject breaks one on purpose says which: PTY_RULES=0 for none,
  # PTY_MAX_WRAPS for lines it means to wrap, PTY_LINE_WRAPS=1 for the typed
  # choices and the typed list, whose lines are not folded to the window.
  PTY_RULES=1
  PTY_MAX_WRAPS=0
  PTY_LINE_WRAPS=0
  PTY_CLI="$CLI"
  GLOBAL="$HOME/.config/cleat/config"
  BOX_FILE="$HOME/.config/cleat/egress-boxes/$(_pty_cname "$PROJECT")"
}

# The container name of the project's main box, as container_name_for makes it.
_pty_cname() {
  local dir hash
  dir="$(basename "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed 's/[^a-z0-9-]/-/g')"
  dir="${dir:0:48}"
  dir="${dir%-}"
  hash="$(printf '%s' "$1" | _md5 | head -c 8)"
  printf 'cleat-%s-%s' "$dir" "$hash"
}

# pty_walk <ROWSxCOLS> [<cleat argument>...] -- <step>...
# Runs $PTY_CLI in a window of that size. rc 0 when every step was met and
# every screen the program stopped on kept the rules of ptycheck.py frames.
# A step that was not met prints why and the screen it stopped on (rc 1). A
# broken rule prints the stop, the rule and the row (rc 4).
pty_walk() {
  local size="$1" rc=0
  shift
  local args=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do args+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  rm -f "$PTY_JSON" "$PTY_TAPE"
  env PATH="$MOCK_BIN:$PATH" HOME="$HOME" LC_ALL="$PTY_LOCALE" LANG="$PTY_LOCALE" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    python3 "$PTYDRIVE" run --size "$size" --cwd "$PROJECT" --json "$PTY_JSON" --tape "$PTY_TAPE" \
    -- "$PTY_CLI" ${args[@]+"${args[@]}"} -- "$@" || rc=$?
  [ "$rc" = 0 ] || return "$rc"
  [ "${PTY_RULES:-1}" = 1 ] || return 0
  local lw=()
  if [ "${PTY_LINE_WRAPS:-0}" = 1 ]; then lw=(--line-wraps); fi
  if ! python3 "$PTYCHECK" frames --max-wraps "${PTY_MAX_WRAPS:-0}" ${lw[@]+"${lw[@]}"} "$PTY_TAPE" > "$TEST_TEMP/walk.rules" 2>&1; then
    cat "$TEST_TEMP/walk.rules" >&2
    return 4
  fi
}

# What the last walk looked like on the way: pty_check flicker|glyphs|wide|tmux|stops.
pty_check() { python3 "$PTYCHECK" "$@" "$PTY_TAPE"; }

# What the last walk saw.
pty_frame() { python3 "$PTYDRIVE" get "$PTY_JSON" frame "$1"; }          # every row of a frame
pty_row() { python3 "$PTYDRIVE" get "$PTY_JSON" row "$1" "$2"; }         # one row, from 1
pty_styles() { python3 "$PTYDRIVE" get "$PTY_JSON" styles "$@"; }        # the styled runs of a frame or a row
pty_cursor() { python3 "$PTYDRIVE" get "$PTY_JSON" cursor "$1"; }        # "<row> <col> shown|hidden"
pty_screen() { python3 "$PTYDRIVE" get "$PTY_JSON" screen "$1"; }        # "main|alt <rows>x<cols>"
pty_fits() { python3 "$PTYDRIVE" get "$PTY_JSON" fits "$1"; }            # "fits" or the rows at the edge
pty_verdict() { python3 "$PTYDRIVE" get "$PTY_JSON" verdict; }           # "exit 0, terminal sane"
pty_field() { python3 "$PTYDRIVE" get "$PTY_JSON" field "$1"; }

# The real binary off the terminal, for reading a saved policy back.
pty_cleat() {
  (cd "$PROJECT" && env PATH="$MOCK_BIN:$PATH" HOME="$HOME" LC_ALL="$PTY_LOCALE" LANG="$PTY_LOCALE" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" "$CLI" "$@" < /dev/null)
}

# Every file under HOME with its checksum: equal before and after a walk
# means the walk wrote nothing, created nothing and removed nothing.
pty_home_sum() {
  (cd "$HOME" && find . -type f -exec cksum {} + | sort -k 3)
}

# A copy of the binary whose engine check passes on the stub, so no amber
# line takes a row and the editor's true minimum, 22 rows, can be walked.
# One constant differs. A copy the edit did not change stops the test.
pty_validated_cli() {
  PTY_CLI="$TEST_TEMP/cleat-validated"
  sed 's/^_EGRESS_VALIDATED_ENGINES="desktop-macos"$/_EGRESS_VALIDATED_ENGINES="desktop-macos unknown"/' "$CLI" > "$PTY_CLI"
  chmod +x "$PTY_CLI"
  if cmp -s "$CLI" "$PTY_CLI"; then
    echo "pty_validated_cli: _EGRESS_VALIDATED_ENGINES moved in bin/cleat, so the copy is the original" >&2
    return 1
  fi
}

# Policy files as the editor writes them.
pty_policy() {                           # <file> <line>...
  local f="$1"
  shift
  mkdir -p "${f%/*}"
  printf '%s\n' "[egress]" "$@" > "$f"
}

# The Development tools choice, byte for byte.
pty_dev_lines() {
  printf '%s\n' "[egress]" "mode = strict" \
    "pack = apt-debian" "pack = apt-image-extras" "pack = apt-ubuntu" "pack = astral" \
    "pack = atlassian" "pack = azure-devops" "pack = dotnet" "pack = github" \
    "pack = github-raw" "pack = gitlab" "pack = go" "pack = maven" "pack = npm" \
    "pack = playwright" "pack = pypi" "pack = ruby" "pack = rust" \
    "allow = github-releases.githubusercontent.com" "allow = nodejs.org" \
    "allow = objects.githubusercontent.com" "allow = registry.yarnpkg.com" \
    "allow = release-assets.githubusercontent.com" "allow = sh.rustup.rs"
}
