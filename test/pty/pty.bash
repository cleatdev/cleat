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
PTYGOLD="$PROJECT_ROOT/test/pty/ptygold.py"
PTY_GOLDEN_DIR="$PROJECT_ROOT/test/pty/golden"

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

# ── Golden frames ───────────────────────────────────────────────────────────
# test/pty/scenes.bash names the scenes. A scene is walked once per window in
# a scratch root of its own and its frames are written as text by
# ptygold.py. test/unit/pty_screens.bats compares that text with the files in
# test/pty/golden. test/pty/golden.sh update rewrites those files.

# A scratch root whose path is 23 characters on every host and has no link in
# it. A screen prints paths under it (the saved file, the project), so a
# root of another length would fold a row somewhere else. /tmp is a link to
# /private/tmp on a Mac, which is 8 characters longer, so the name is 8
# shorter there. ptygold.py prints the root as /tmp/cleatgold.XXXXXXXX.
_pty_gold_root() {
  local base
  base="$(cd /tmp 2>/dev/null && pwd -P)" || return 1
  case "$base" in
    /tmp) mktemp -d /tmp/cleatgold.XXXXXXXX ;;
    /private/tmp) mktemp -d /private/tmp/cg.XXXXXXX ;;
    *) return 1 ;;
  esac
}

# Where the walks of this test file leave what they saw. One directory per
# bats file run, so a scene is walked once however many tests read it.
# PTY_GOLD_KEEP names a directory to keep it all in, for a look afterwards:
# the tapes are what ptycheck.py reads. It must be empty at the start.
_pty_gold_out() {
  PTY_GOLD_OUT="${PTY_GOLD_KEEP:-${BATS_FILE_TMPDIR:-$TEST_TEMP}/gold}"
  mkdir -p "$PTY_GOLD_OUT"
}

# The windows of a scene, as its function sets them.
pty_gold_sizes() {                       # <scene>
  _scene_reset
  "scene_${1//-/_}"
  printf '%s\n' "$SCENE_SIZES"
}

# pty_gold_walk <scene> <ROWSxCOLS>
# One walk of a scene. Leaves <scene>.<size>.txt (the golden text), .tape,
# .log (what the walk printed) and .rc (its status) in $PTY_GOLD_OUT.
pty_gold_walk() {
  local scene="$1" size="$2" root rc=0 setup="" line
  local keep_home="$HOME" keep_project="$PROJECT" keep_global="$GLOBAL" keep_box="$BOX_FILE"
  local keep_cli="$PTY_CLI" keep_lw="$PTY_LINE_WRAPS" keep_json="$PTY_JSON" keep_tape="$PTY_TAPE"
  local stem="$PTY_GOLD_OUT/$scene.$size"
  _scene_reset
  "scene_${scene//-/_}"
  if ! root="$(_pty_gold_root)"; then
    echo "no scratch root: /tmp is neither /tmp nor /private/tmp on this host" > "$stem.log"
    echo 9 > "$stem.rc"
    return 0
  fi
  HOME="$root/home"
  PROJECT="$root/proj"
  # The config directory sits beside HOME, not under it. Cleat shortens a
  # path under HOME to ~ with ${path/#${HOME}/~}, which bash 3.2 does and
  # bash 5 undoes (it expands the ~ again), so a path under HOME is drawn
  # two ways and no file could hold both. See the findings of T4.
  export XDG_CONFIG_HOME="$root/xdg"
  GLOBAL="$XDG_CONFIG_HOME/cleat/config"
  mkdir -p "$HOME/.claude" "$XDG_CONFIG_HOME/cleat/state" "$PROJECT"
  # The engine's uid mapping, planted as _common_setup plants it.
  printf '%s\t-\t%s\t%s %s\n' "${DOCKER_HOST:-${DOCKER_CONTEXT:-default}}" \
    "$(id -u)" "$(id -u)" "$(id -g)" > "$XDG_CONFIG_HOME/cleat/state/uidmap"
  BOX_FILE="$XDG_CONFIG_HOME/cleat/egress-boxes/$(_pty_cname "$PROJECT")"
  PTY_JSON="$root/walk.json"
  PTY_TAPE="$root/walk.tape"
  PTY_LINE_WRAPS="$SCENE_LINE_WRAPS"
  PTY_CLI="$CLI"
  if [ "$SCENE_CLI" = validated ]; then pty_validated_cli || rc=8; fi
  if [ "${#SCENE_GLOBAL[@]}" -gt 0 ]; then
    pty_policy "$GLOBAL" "${SCENE_GLOBAL[@]}"
    setup="every box: $(printf '%s, ' "${SCENE_GLOBAL[@]}")"
    setup="${setup%, }"
  fi
  if [ "${#SCENE_BOX[@]}" -gt 0 ]; then
    pty_policy "$BOX_FILE" "${SCENE_BOX[@]}"
    line="box main: $(printf '%s, ' "${SCENE_BOX[@]}")"
    setup="${setup:+$setup. }${line%, }"
  fi
  if [ "$SCENE_CLI" = validated ]; then setup="${setup:+$setup. }a validated engine"; fi
  if [ "$rc" = 0 ]; then
    pty_walk "$size" "${SCENE_CMD[@]}" -- "${SCENE_STEPS[@]}" > "$stem.log" 2>&1 || rc=$?
  fi
  if [ -f "$PTY_JSON" ]; then
    line="$(_pty_cname "$PROJECT")"
    python3 "$PTYGOLD" render --scene "$scene" --about "$SCENE_ABOUT" --setup "$setup" --root "$root" \
      --cksum "${line##*-}" "$PTY_JSON" > "$stem.txt" 2>> "$stem.log" || rc=7
  fi
  if [ -f "$PTY_TAPE" ]; then cp "$PTY_TAPE" "$stem.tape"; fi
  echo "$rc" > "$stem.rc"
  rm -rf "$root"
  unset XDG_CONFIG_HOME
  HOME="$keep_home"; PROJECT="$keep_project"; GLOBAL="$keep_global"; BOX_FILE="$keep_box"
  PTY_CLI="$keep_cli"; PTY_LINE_WRAPS="$keep_lw"; PTY_JSON="$keep_json"; PTY_TAPE="$keep_tape"
  return 0
}

# pty_gold_need <scene>...
# Walks every window of the scenes that this file run has not walked yet.
pty_gold_need() {
  local scene size
  _pty_gold_out
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      if [ ! -f "$PTY_GOLD_OUT/$scene.$size.rc" ]; then pty_gold_walk "$scene" "$size"; fi
    done
  done
}

# The tapes of the scenes, one per line, for ptycheck.py.
pty_gold_tapes() {                       # <scene>...
  local scene size
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      printf '%s\n' "$PTY_GOLD_OUT/$scene.$size.tape"
    done
  done
}

# pty_gold_walked <scene> <size>: rc 0 when the walk met every step and kept
# every rule. Otherwise what it printed.
pty_gold_walked() {
  local stem="$PTY_GOLD_OUT/$1.$2" rc
  rc="$(cat "$stem.rc" 2>/dev/null || echo "no walk")"
  if [ "$rc" != 0 ]; then
    echo "scene $1 at $2: the walk ended with status $rc"
    cat "$stem.log" 2>/dev/null
    return 1
  fi
}

# pty_gold_same <scene> <size>: rc 0 when the frames of the walk are the
# golden file byte for byte. Otherwise the diff and how to accept it. With
# PTY_GOLDEN_WRITE set to a directory the frames are written there and
# nothing is compared: that is how test/pty/golden.sh update collects them.
pty_gold_same() {
  local name="$1.$2.txt"
  if [ -n "${PTY_GOLDEN_WRITE:-}" ]; then
    cp "$PTY_GOLD_OUT/$name" "$PTY_GOLDEN_WRITE/$name"
    return 0
  fi
  if [ ! -f "$PTY_GOLDEN_DIR/$name" ]; then
    echo "no golden file test/pty/golden/$name. Write it with: test/pty/golden.sh update"
    return 1
  fi
  if ! diff -u "$PTY_GOLDEN_DIR/$name" "$PTY_GOLD_OUT/$name"; then
    echo ""
    echo "scene $1 at $2 no longer draws its golden frames (- the file, + the screen now)."
    echo "Meant? Then: test/pty/golden.sh update, and read test/pty/golden.sh review before the commit."
    return 1
  fi
}
