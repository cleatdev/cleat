#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# REAL-BINARY SMOKE TESTS
#
# Every test here execs `bin/cleat` as a subprocess (never sourced). This
# means `set -euo pipefail` is active, and any unbound-variable / syntax /
# pipefail bug that would crash the real CLI is caught here.
#
# The sourced unit tests strip strict mode to coexist with bats' ERR trap.
# That makes them blind to bugs like:
#   - `echo $undefined_var` when `set -u` is active
#   - `docker ps | grep -q foo` where docker fails and pipefail propagates
#   - Syntax errors that only surface when the script is parsed fresh
#
# These smoke tests are the backstop. Every subcommand must have at least
# one test here that runs the real binary and verifies it exits cleanly.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup

  # Smoke tests exec bin/cleat directly, so we need a fully isolated HOME
  # that the CLI can write to without touching the real host.
  export HOME="$TEST_TEMP/home"
  mkdir -p "$HOME/.claude"

  # CLEAT_CONFIG_DIR is derived from XDG_CONFIG_HOME (or $HOME/.config) at the
  # top of bin/cleat. Force it into our temp dir via XDG_CONFIG_HOME.
  export XDG_CONFIG_HOME="$TEST_TEMP/xdg-config"
  export CLEAT_CONFIG_DIR="$XDG_CONFIG_HOME/cleat"
  mkdir -p "$CLEAT_CONFIG_DIR"

  # Docker stub goes first in PATH so cleat's `docker` calls are captured
  export PATH="$MOCK_BIN:$PATH"
}

# Compute the container name the same way cleat does (via container_name_for).
# We source the CLI in a subshell to call the function without polluting the
# smoke-test process (which must remain a real subprocess caller).
_compute_cname() {
  local project="$1"
  # Reimplement container_name_for inline rather than sourcing the entire CLI
  # (sourcing can fail on bash 3.2 due to strict-mode interactions).
  local dir_name hash
  dir_name="$(basename "$project" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  dir_name="${dir_name:0:48}"
  dir_name="${dir_name%-}"
  hash="$(echo -n "$project" | _md5 | head -c 8)"
  echo "cleat-${dir_name}-${hash}"
}

teardown() {
  _common_teardown
}

# Run cleat as a real subprocess. Signature: cleat_bin [ARGS...]
cleat_bin() {
  env \
    PATH="$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    DOCKER_STDERR="${DOCKER_STDERR:-}" \
    "$CLI" "$@"
}

# Run cleat with a hard timeout (seconds). Used for subcommands that would
# otherwise block on interactive input. Uses _portable_timeout from setup.bash.
cleat_bin_timeout() {
  local secs="$1"; shift
  _portable_timeout "$secs" env \
    PATH="$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    DOCKER_STDERR="${DOCKER_STDERR:-}" \
    "$CLI" "$@"
}

# Run an ARBITRARY cleat binary (a copy of it, or a symlink to one) as a real
# subprocess with the same isolated env cleat_bin uses. Lets a test exercise a
# different INSTALL SHAPE, e.g. a Homebrew keg, where the path the binary is
# reached through is the thing under test.
# Signature: cleat_bin_at PATH [ARGS...]
cleat_bin_at() {
  local bin="$1"; shift
  env \
    PATH="$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    DOCKER_STDERR="${DOCKER_STDERR:-}" \
    "$bin" "$@"
}

# A PATH with every command except jq, for the real binary.
#
# The sourced tests hide jq with a `command` override, which a subprocess never
# sees, and dropping the directory jq lives in would take the coreutils beside
# it. So each PATH directory is mirrored as symlinks into one directory and the
# jq link is dropped. Prints the mirror, or nothing when it could not be built.
_smoke_nojq_path() {
  local farm="$TEST_TEMP/nojq-bin" d oldifs="$IFS"
  mkdir -p "$farm" || return 1
  IFS=:
  set -- $PATH
  IFS="$oldifs"
  for d in "$@"; do
    [ -d "$d" ] || continue
    ln -s "$d"/* "$farm"/ 2>/dev/null || true
  done
  rm -f "$farm/jq"
  [ -x "$farm/sed" ] && [ ! -e "$farm/jq" ] || return 1
  printf '%s' "$farm"
}

# ── Help and version ────────────────────────────────────────────────────────

@test "smoke: cleat --help exits 0 under strict mode" {
  run cleat_bin --help
  assert_success
  assert_output --partial "Cleat"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

@test "smoke: cleat -h exits 0 under strict mode" {
  run cleat_bin -h
  assert_success
  assert_output --partial "Cleat"
}

@test "smoke: cleat help (subcommand form) exits 0" {
  run cleat_bin help
  assert_success
  assert_output --partial "Cleat"
}

@test "smoke: cleat --version exits 0 under strict mode" {
  run cleat_bin --version
  assert_success
  assert_output --partial "cleat"
}

@test "smoke: cleat -v exits 0" {
  run cleat_bin -v
  assert_success
  assert_output --partial "cleat"
}

@test "smoke: cleat version (subcommand form) exits 0" {
  run cleat_bin version
  assert_success
  assert_output --partial "cleat"
}

# ── cleat update on a Homebrew install ──────────────────────────────────────

@test "smoke: cleat update on a real Homebrew keg prints the brew command when brew is missing" {
  # Build the actual install shape a formula produces: the whole tree under
  # libexec inside the keg, the receipt at the keg root, and bin/cleat a
  # RELATIVE symlink into it. The binary is copied (not linked) because the
  # physical file has to live in the Cellar for the detector to be exercised
  # honestly. Then run it through the symlink, which is what a user's PATH
  # hits and what BASH_SOURCE reports.
  #
  # PATH is trimmed to the stub plus the system directories so this leg is the
  # brew-unreachable one on every host. Without that, the suite would find the
  # developer's real brew on a Mac and shell out to it.
  local keg="$TEST_TEMP/hb/Cellar/cleat/9.9.9"
  mkdir -p "$keg/libexec/bin" "$TEST_TEMP/hb/bin"
  cp "$CLI" "$keg/libexec/bin/cleat"
  echo '{}' > "$keg/INSTALL_RECEIPT.json"
  ln -s "../Cellar/cleat/9.9.9/libexec/bin/cleat" "$TEST_TEMP/hb/bin/cleat"

  run env PATH="$MOCK_BIN:/usr/bin:/bin" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$TEST_TEMP/hb/bin/cleat" update
  assert_failure
  assert_output --partial "Installed via Homebrew"
  assert_output --partial "brew upgrade cleatdev/tap/cleat"
  # The generic no-git branch and its curl hint would wreck this install.
  refute_output --partial "not a git installation"
  refute_output --partial "install.sh"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

@test "smoke: cleat update hands a real Homebrew keg to brew" {
  # The delegation leg, end to end and under strict mode: the guard fires, the
  # process is REPLACED by brew, and nothing below the guard ever runs. A stub
  # brew ahead of everything on PATH stands in for the real one.
  local link stub="$TEST_TEMP/brewstub"
  link="$(_make_fake_keg "$TEST_TEMP/hb-delegate")"
  mkdir -p "$stub"
  cat > "$stub/brew" << 'BREWSTUB'
#!/usr/bin/env bash
echo "BREW $*"
BREWSTUB
  chmod +x "$stub/brew"

  run env PATH="$stub:$MOCK_BIN:/usr/bin:/bin" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$link" update
  assert_success
  assert_output --partial "BREW upgrade cleatdev/tap/cleat"
  refute_output --partial "Checking for updates"
  refute_output --partial "not a git installation"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

# ── cleat update on a git install ───────────────────────────────────────────

@test "smoke: cleat update on a git install ends with the row that names the repository" {
  # A copy in an install folder of the test, never the binary of the checkout:
  # its install folder is the checkout, where a fetch and a checkout would act.
  # The stand-in for git is in no folder under the one the test stands in,
  # since cleat drops such an entry of PATH.
  local inst="$TEST_TEMP/inst" stub="$TEST_TEMP/gitstub"
  mkdir -p "$inst/bin" "$inst/.git" "$stub" "$TEST_TEMP/proj"
  cp "$CLI" "$inst/bin/cleat"
  cat > "$stub/git" << GITSTUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TEST_TEMP/git_calls"
case "\$*" in
  *ls-remote*) printf 'abc123\trefs/tags/v99.0.0\n' ;;
esac
exit 0
GITSTUB
  chmod +x "$stub/git"
  export PATH="$stub:$PATH"
  cd "$TEST_TEMP/proj"
  run cleat_bin_at "$inst/bin/cleat" update
  cd "$BATS_TEST_DIRNAME"
  assert_success
  assert_output --partial "Updated to v99.0.0."
  assert_line --index $((${#lines[@]} - 1)) $'  \033[2mCode and issues: github.com/cleatdev/cleat\033[0m'
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
  # Each call of git named the install folder of the test by its real path.
  inst="$(cd "$inst" && pwd -P)"
  run cat "$TEST_TEMP/git_calls"
  assert_output "-C $inst fetch --tags --force --quiet
-C $inst ls-remote --tags --refs origin
-C $inst checkout v99.0.0 --quiet"
}

# Builds the keg shape above and echoes the path of its bin symlink.
_make_fake_keg() {
  local root="${1:-$TEST_TEMP/hb}" keg
  keg="$root/Cellar/cleat/9.9.9"
  mkdir -p "$keg/libexec/bin" "$root/bin"
  cp "$CLI" "$keg/libexec/bin/cleat"
  echo '{}' > "$keg/INSTALL_RECEIPT.json"
  ln -s "../Cellar/cleat/9.9.9/libexec/bin/cleat" "$root/bin/cleat"
  printf '%s\n' "$root/bin/cleat"
}

# cmd_install and cmd_uninstall hardcode /usr/local/bin and shell out to ln, rm
# and sudo. These tests run the REAL binary, so if a guard ever regresses they
# would reach the developer's actual PATH symlink, and on an Intel Mac that
# directory is writable without sudo. Prepend recording stubs so the blast
# radius of a regression is a failed assertion instead of the maintainer's
# machine. Echoes the stub dir, for PATH.
_make_fs_stubs() {
  local d="$TEST_TEMP/fsstubs"
  mkdir -p "$d"
  local c
  for c in ln rm sudo; do
    cat > "$d/$c" << STUB
#!/usr/bin/env bash
echo "STUB-$c \$*"
STUB
    chmod +x "$d/$c"
  done
  printf '%s\n' "$d"
}

@test "smoke: cleat install refuses on a real Homebrew keg layout" {
  # The guard exits before the symlink work. The ln/rm/sudo stubs ahead of PATH
  # are what makes that safe to assert rather than assume: a reverted guard
  # records a STUB line instead of writing to the developer's /usr/local/bin.
  local link stubs
  link="$(_make_fake_keg)"
  stubs="$(_make_fs_stubs)"

  run env PATH="$stubs:$MOCK_BIN:$PATH" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$link" install
  assert_failure
  assert_output --partial "Installed via Homebrew"
  assert_output --partial "brew upgrade cleatdev/tap/cleat"
  refute_output --partial "Installing CLI symlink"
  refute_output --partial "STUB-ln"
  refute_output --partial "STUB-sudo"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

@test "smoke: cleat uninstall refuses on a real Homebrew keg layout" {
  local link stubs
  link="$(_make_fake_keg)"
  stubs="$(_make_fs_stubs)"

  run env PATH="$stubs:$MOCK_BIN:$PATH" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    "$link" uninstall
  assert_failure
  assert_output --partial "Installed via Homebrew"
  assert_output --partial "brew uninstall cleatdev/tap/cleat"
  refute_output --partial "Removing CLI symlinks"
  refute_output --partial "STUB-rm"
  refute_output --partial "STUB-sudo"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

# ── Release highlight (strict-mode body coverage) ────────────────────────────
# The sourced unit tests run with strict mode stripped, and the highlight is
# TTY-gated so a normal smoke subprocess returns before its body. Source the real
# binary in a subprocess under full `set -euo pipefail`, force the TTY path, and
# run the body, proving it's free of set -u / pipefail crashes on the real code.
@test "smoke: release highlight body is strict-mode (set -euo pipefail) safe" {
  local seen="$TEST_TEMP/.last_seen_version"
  run env HOME="$HOME" CLI="$CLI" RDIR="$TEST_TEMP" SEEN="$seen" PATH="$MOCK_BIN:$PATH" \
    bash -uo pipefail -c '
      source "$CLI"
      REPO_DIR="$RDIR"
      LAST_SEEN_VERSION_FILE="$SEEN"
      RELEASE_HIGHLIGHT_VERSION="$VERSION"
      _is_tty() { return 0; }
      _maybe_show_release_highlight
    '
  assert_success
  assert_output --partial "New in v"
  [[ -f "$seen" ]]  || return 1
}

# ── The line that asks for a star ────────────────────────────────────────────
# Four sessions in a pipe never lead to it. CI is taken out of the environment
# of the binary, or a runner would be silent by the rule of CI and not by the
# one of the terminal.
@test "smoke: four sessions off a terminal ask for no star and write nothing of it (strict mode)" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$TEST_TEMP/project"
  unset CI
  local i
  for i in 1 2 3 4; do
    run cleat_bin_timeout 60 start </dev/null
    assert_success
    assert_output --partial "Session ended"
    refute_output --partial "A star helps"
    refute_output --partial "github.com/cleatdev/cleat"
  done
  run test -d "$XDG_CONFIG_HOME/cleat/state"
  assert_success
  run test -e "$XDG_CONFIG_HOME/cleat/state/star_count"
  assert_failure
  run test -e "$XDG_CONFIG_HOME/cleat/state/star_shown"
  assert_failure
}

# TTY-gated as well, so its steps that fail run here: a count with no newline,
# a folder that is missing, a mark that cannot be made and an output that is
# closed. Then the line itself.
@test "smoke: the body of the star line is strict-mode (set -euo pipefail) safe" {
  mkdir -p "$TEST_TEMP/st"
  printf '3' > "$TEST_TEMP/st/count"
  : > "$TEST_TEMP/st/plain"
  run env -u CI HOME="$HOME" CLI="$CLI" ST="$TEST_TEMP/st" PATH="$MOCK_BIN:$PATH" \
    bash -uo pipefail -c '
      source "$CLI"
      _is_tty() { return 0; }
      STAR_COUNT_FILE="$ST/gone/count"
      STAR_SHOWN_FILE="$ST/gone/shown"
      _maybe_ask_for_star "" 0
      STAR_COUNT_FILE="$ST/count"
      STAR_SHOWN_FILE="$ST/plain/shown"
      _maybe_ask_for_star "" 0
      STAR_SHOWN_FILE="$ST/shown1"
      _maybe_ask_for_star "" 0 >&-
      echo "SILENT SO FAR"
      STAR_SHOWN_FILE="$ST/shown2"
      _maybe_ask_for_star "" 0
      _maybe_ask_for_star "" 0
      echo "WENT ON"
    '
  assert_success
  assert_line --index 0 "SILENT SO FAR"
  assert_line --index 1 --partial "Enjoying Cleat? A star helps others find it: github.com/cleatdev/cleat"
  assert_line --index 2 "WENT ON"
  run cat "$TEST_TEMP/st/count"
  assert_output "4"
}

# TTY-gated like the highlight, so a normal start smoke returns before this body.
# Source the real binary under full strict mode, force the TTY path and a
# two-install scan, and run the notice body: proves it's free of set -u /
# pipefail crashes on the real code.
@test "smoke: multiple-install notice body is strict-mode (set -euo pipefail) safe" {
  run env HOME="$HOME" CLI="$CLI" PATH="$MOCK_BIN:$PATH" \
    bash -uo pipefail -c '
      source "$CLI"
      _is_tty() { return 0; }
      _resolve_physical_path() { echo /b/phys; }
      _find_cleat_installs() {
        printf "%s\t%s\n" /a/bin/cleat /a/Cellar/cleat
        printf "%s\t%s\n" /b/bin/cleat /b/phys
      }
      _maybe_warn_multiple_installs
    '
  assert_success
  assert_output --partial "installs found"
}

# ── Unknown command handling ────────────────────────────────────────────────

@test "smoke: cleat unknown-command exits 1 without unbound variable" {
  run cleat_bin nonsense-command
  assert_failure
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
}

# ── Status ───────────────────────────────────────────────────────────────────

@test "smoke: cleat status with no container exits cleanly" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$TEST_TEMP/project"
  run cleat_bin status "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Project:"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat status with running container exits cleanly" {
  mkdir -p "$TEST_TEMP/project"
  # container_name_for uses $(pwd)/basename; mock will match any name.
  local cname="cleat-project-12345678"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '%s\n' "cleat" > "$DOCKER_MOCK_DIR/images_output"
  run cleat_bin status "$TEST_TEMP/project"
  assert_success
  refute_output --partial "unbound variable"
}

# ── ps ───────────────────────────────────────────────────────────────────────

@test "smoke: cleat ps with no containers exits cleanly" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  run cleat_bin ps
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat storage with no boxes exits cleanly" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  run cleat_bin storage
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Docker storage"
}

@test "smoke: cleat storage exits with a friendly error when the daemon is down" {
  export DOCKER_EXIT_CODE=1
  run cleat_bin storage
  refute_output --partial "unbound variable"
  assert_output --partial "not running"
}

@test "smoke: cleat clean with the daemon down removes no box state and says so" {
  # Every prune asks docker whether a box still exists, and a down daemon
  # answers no for every box.
  export DOCKER_EXIT_CODE=1
  mkdir -p "$CLEAT_CONFIG_DIR/run/cleat-live-aaaa1111/settings" "$CLEAT_CONFIG_DIR/boxes"
  printf 'a box that still exists\n' > "$CLEAT_CONFIG_DIR/boxes/cleat-live-aaaa1111"
  run cleat_bin clean
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Docker is not running"
  run test -d "$CLEAT_CONFIG_DIR/run/cleat-live-aaaa1111/settings"
  assert_success
  run test -f "$CLEAT_CONFIG_DIR/boxes/cleat-live-aaaa1111"
  assert_success
}

@test "smoke: cleat session with no sessions exits cleanly and says where it looked" {
  run cleat_bin_timeout 10 session
  assert_success
  refute_output --partial "unbound variable"
  # The directory is the whole diagnostic: the key is hashed from the path as
  # typed, so a differently-cased cwd on a Mac reads as data loss without it.
  assert_output --partial "Looked in"
}

@test "smoke: cleat session still lists when the Docker daemon is down" {
  # Listing is pure host filesystem and `session` is deliberately absent from
  # the preflight allowlist, because reclaiming disk is exactly when a user is
  # likely to have Docker off.
  export DOCKER_EXIT_CODE=1
  run cleat_bin_timeout 10 session
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "not running"
}

@test "smoke: cleat session with a session lists it when no terminal can draw the screen" {
  # The bare verb asks the screen kit whether it can draw and prints the
  # plain list itself where it cannot: a pipe, here. The two tests above end
  # at the line for a project with no session and never reach that choice.
  # The real binary under strict mode, with one session and the end of input.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  local proj="$TEST_TEMP/project" uuid="0123abcd-1111-2222-3333-444455556666" key sdir
  key="project-$(echo -n "$proj" | _md5 | head -c 8)"
  sdir="$HOME/.claude/projects/$key"
  mkdir -p "$sdir"
  printf '{"type":"custom-title","customTitle":"the one of the walk","sessionId":"%s"}\n' "$uuid" > "$sdir/$uuid.jsonl"
  run cleat_bin_timeout 10 session < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "$(printf '\033')[?25l"
  # The head, the row and the count line, as a pipe gets them.
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  Claude sessions (project)"
  assert_line --index 1 "  ~/.claude/projects/$key"
  assert_line --index 2 --regexp '^    just now +[0-9]+ KB 0123abcd  the one of the walk$'
  assert_line --index 3 "  1 session. Act on it with cleat session rename <id> or cleat session rm <id>."
  assert_equal "${#lines[@]}" 4
}

@test "smoke: cleat session rm with no id asks which one" {
  run cleat_bin_timeout 10 session rm
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Which session"
}

@test "smoke: cleat session rm refuses a too-short id" {
  run cleat_bin_timeout 10 session rm dead
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Too short"
}

@test "smoke: cleat session rm refuses a non-hex id" {
  run cleat_bin_timeout 10 session rm ../../etc/passwd
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Not a session id"
}

@test "smoke: cleat session rm --yes trashes a box session's per-box session-env under strict mode" {
  # session-env joined the per-box private dirs, so the delete set gained a path
  # under the run dir. Run on the real binary, where set -u would catch a name
  # the sourced tests cannot see.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  local proj="$TEST_TEMP/project" uuid="0123abcd-1111-2222-3333-444455556666"
  local key cname sdir envdir
  key="project-$(echo -n "$proj" | _md5 | head -c 8)"
  cname="$(_compute_cname "$proj")"
  sdir="$HOME/.claude/projects/$key"
  envdir="$CLEAT_CONFIG_DIR/run/$cname/home/session-env/$uuid"
  mkdir -p "$sdir" "$envdir"
  printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid" > "$sdir/$uuid.jsonl"
  echo "box env" > "$envdir/sessionstart-hook-0.sh"
  run cleat_bin_timeout 10 session rm "$uuid" --yes
  refute_output --partial "unbound variable"
  assert_success
  [ ! -e "$envdir" ] || { echo "the per-box session-env survived: $output"; return 1; }
  [ ! -e "$sdir/$uuid.jsonl" ] || { echo "the transcript was not trashed: $output"; return 1; }
}

@test "smoke: cleat session refuses an unknown flag" {
  run cleat_bin_timeout 10 session --wat
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Unknown flag"
}

@test "smoke: cleat session refuses a stray positional like every box-aware verb" {
  run cleat_bin_timeout 10 session main extra
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Unexpected argument"
}

@test "smoke: cleat session rename needs a value for --title" {
  run cleat_bin_timeout 10 session rename deadbeef01 --title
  assert_failure
  refute_output --partial "unbound variable"
}

@test "smoke: cleat session rename on a stopped box writes the title under strict mode" {
  # Docker answers that the box is not running, so the host writes, with its
  # checks made at write time.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  local proj="$TEST_TEMP/project" uuid="0123abcd-1111-2222-3333-444455556666" key sdir
  key="project-$(echo -n "$proj" | _md5 | head -c 8)"
  sdir="$HOME/.claude/projects/$key"
  mkdir -p "$sdir"
  printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid" > "$sdir/$uuid.jsonl"
  run cleat_bin_timeout 10 session rename "$uuid" --title "smoke title"
  refute_output --partial "unbound variable"
  assert_success
  run tail -1 "$sdir/$uuid.jsonl"
  assert_output --partial '"customTitle":"smoke title"'
}

@test "smoke: cleat session rename on a running box hands the write to the box" {
  # A running box with no Claude in it passes the live gate, and the rename is
  # then written by the box through one bounded docker exec, not by the host.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  local proj="$TEST_TEMP/project" uuid="0123abcd-1111-2222-3333-444455556666" key sdir cname
  key="project-$(echo -n "$proj" | _md5 | head -c 8)"
  cname="$(_compute_cname "$proj")"
  sdir="$HOME/.claude/projects/$key"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'UID PID PPID C STIME TTY TIME CMD\nroot 1 0 0 10:00 ? 00:00:00 /sbin/docker-init -- sleep infinity\n' \
    > "$DOCKER_MOCK_DIR/top_output"
  mkdir -p "$sdir"
  printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid" > "$sdir/$uuid.jsonl"
  run cleat_bin_timeout 10 session rename "$uuid" --title "box title"
  refute_output --partial "unbound variable"
  assert_success
  run grep -c "box title" "$sdir/$uuid.jsonl"
  assert_output "0"
  run grep -c "^docker exec $cname runuser -u coder" "$DOCKER_CALLS"
  assert_output "1"
}

@test "smoke: cleat account with no accounts exits cleanly and says how to make one" {
  run cleat_bin_timeout 10 account
  assert_success
  assert_output --partial "cleat account"
}

@test "smoke: cleat account with an account lists it when no terminal can draw the screen" {
  # The bare verb asks the screen kit whether it can draw and prints the
  # plain list itself where it cannot: a pipe, here. The real binary under
  # strict mode, with one stored account and the end of input.
  mkdir -p "$CLEAT_CONFIG_DIR/accounts/work"
  chmod 700 "$CLEAT_CONFIG_DIR/accounts" "$CLEAT_CONFIG_DIR/accounts/work"
  printf 'who\t%s\n' "a@example.com" > "$CLEAT_CONFIG_DIR/accounts/work/meta"
  run cleat_bin_timeout 10 account < /dev/null
  assert_success
  assert_output --partial "Claude accounts"
  assert_output --partial "work"
  assert_output --partial "a@example.com"
  assert_output --partial "Switch with"
  refute_output --partial "unbound variable"
  refute_output --partial "$(printf '\033')[?25l"
}

@test "smoke: cleat account list survives strict mode" {
  run cleat_bin_timeout 10 account list
  assert_success
}

@test "smoke: cleat account still works when the Docker daemon is down" {
  # Deliberately absent from the preflight allowlist, for the same reason
  # `sessions` is: a store operation must not need a daemon.
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 10 account list
  assert_success
}

@test "smoke: cleat browser origins survives strict mode" {
  run cleat_bin_timeout 10 browser origins
  assert_success
  assert_output --partial "claude.ai"
}

@test "smoke: cleat browser allow writes an origin and refuses a bad one" {
  run cleat_bin_timeout 10 browser allow auth.example.com
  assert_success
  run cleat_bin_timeout 10 browser origins
  assert_output --partial "auth.example.com"
  run cleat_bin_timeout 10 browser allow "not a host"
  assert_failure
}

@test "smoke: cleat browser allow keeps earlier origins and origins splits without globbing" {
  # The real binary under set -euo pipefail: a second allow rewrites the section
  # the first one wrote, an upper-case scheme goes through the one entry parser,
  # a numeric loopback is refused, and CLEAT_BROWSER_ORIGINS is split with
  # globbing off from a folder where `*` would match a file.
  run cleat_bin_timeout 10 browser allow first.example.com
  assert_success
  run cleat_bin_timeout 10 browser allow HTTPS://second.example.com
  assert_success
  run cleat_bin_timeout 10 browser allow 2130706433
  assert_failure
  mkdir -p "$TEST_TEMP/globcwd"
  : > "$TEST_TEMP/globcwd/evil.example"
  cd "$TEST_TEMP/globcwd"
  CLEAT_BROWSER_ORIGINS="*" run cleat_bin_timeout 10 browser origins
  assert_success
  assert_output --partial "    first.example.com"
  assert_output --partial "    second.example.com"
  assert_output --partial "    claude.com"
  assert_output --partial "    platform.claude.com"
  refute_output --partial "evil.example"
}

@test "smoke: cleat browser needs no Docker daemon" {
  # A destination allowlist is host-side policy. It must answer with the daemon
  # down, for the same reason cleat session and cleat account do.
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 10 browser origins
  assert_success
}

@test "smoke: cleat browser rejects an unknown subcommand" {
  run cleat_bin_timeout 10 browser frobnicate
  assert_failure
}

@test "smoke: cleat account trash runs with nothing in it" {
  run cleat_bin_timeout 10 account trash
  assert_success
  assert_output --partial "trash"
}

@test "smoke: cleat account refuses a name that is not the box charset" {
  run cleat_bin_timeout 10 account "Bad Name"
  assert_failure
  assert_output --partial "Invalid account name"
}

@test "smoke: cleat account refuses an unknown flag" {
  run cleat_bin_timeout 10 account --wat
  assert_failure
}

@test "smoke: cleat account rename needs both names" {
  run cleat_bin_timeout 10 account rename only-one
  assert_failure
}

@test "smoke: cleat account switch drops a stored identity under strict mode" {
  # Strict-mode cover for the rc-3 plumbing: without the `local _id_rc=0` in
  # each branch, the real binary dies with "_id_rc: unbound variable".
  command -v jq >/dev/null || skip "needs jq"
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  local project key f
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  key="$(cli_call _derive_project_session_key "$project" main)"
  f="$CLEAT_CONFIG_DIR/projects/$key/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"x@example.com"},"userID":"abc"}\n' > "$f"
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account work
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "is now on account"
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
  run jq -r '.userID' "$f"
  assert_output "abc"
}

@test "smoke: cleat account on a never-started box prints no raw bash error" {
  # The stale-identity flag is written beside the box's per-project claude.json,
  # which a box that never started does not have. The redirect failed and bash
  # printed "line N: ...identity-stale: No such file or directory" above the
  # success line, because a failed redirect reports before 2>/dev/null applies.
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account work
  assert_success
  assert_output --partial "is now on account"
  refute_output --partial "No such file"
  refute_output --partial "identity-stale"
}

@test "smoke: cleat account switch on a host with no jq flags the box for the next launch" {
  # The jq-less half of the identity drop. With the box down it cannot edit the
  # file at all, so it leaves a flag next to it and the next launch clears it
  # through the box own jq. All of that runs under set -euo pipefail here,
  # which is where the sourced tests are blind.
  command -v jq >/dev/null || skip "needs jq on the host to hide it from the binary"
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  local project key f nojq
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  key="$(cli_call _derive_project_session_key "$project" main)"
  f="$CLEAT_CONFIG_DIR/projects/$key/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"x@example.com"},"userID":"abc"}\n' > "$f"
  nojq="$(_smoke_nojq_path)" || skip "could not mirror PATH without jq"
  # The mirror goes to the BINARY only. Putting it on this shell PATH would
  # leave bats running commands out of a directory the teardown deletes.
  run _portable_timeout 15 env \
    PATH="$MOCK_BIN:$nojq" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    DOCKER_STUB_DAEMON_DOWN=1 \
    "$CLI" account work
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "is now on account"
  [ -e "${f}.identity-stale" ] || { echo "no flag was left for the next launch"; return 1; }
  # Nothing was written into the file itself: a hand-rolled JSON edit is what
  # the box own jq exists to avoid.
  run jq -r '.oauthAccount.emailAddress' "$f"
  assert_output "x@example.com"
}

@test "smoke: cleat account rm unpins a box and drops the name it carried" {
  # The remove reaches the file through the key the pin carries, so this runs
  # the whole pin-write, key-read and in-place edit under set -euo pipefail.
  command -v jq >/dev/null || skip "needs jq"
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  run cleat_bin_timeout 15 account work
  assert_success
  local project key f
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  key="$(cli_call _derive_project_session_key "$project" main)"
  f="$CLEAT_CONFIG_DIR/projects/$key/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"work@example.com"},"userID":"abc"}\n' > "$f"
  run cleat_bin_timeout 15 account rm work --yes
  assert_success
  refute_output --partial "unbound variable"
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
  # The flag the remove writes before it unpins is cleared by the finished drop.
  run test -e "${f}.identity-stale"
  assert_failure
}

@test "smoke: cleat account rm with no name asks which one" {
  run cleat_bin_timeout 10 account rm
  assert_failure
  assert_output --partial "Which account"
}

@test "smoke: cleat account refuses a stray positional like every box-aware verb" {
  run cleat_bin_timeout 10 account work main extra
  assert_failure
}

@test "smoke: cleat account takes over a lock a dead command left, then switches and renames under strict mode" {
  # The lock, its steal, the read-once snapshot, the harvest and the staging all
  # run under set -euo pipefail here. The sourced unit tests strip strict mode.
  local accts="$CLEAT_CONFIG_DIR/accounts" pins="$CLEAT_CONFIG_DIR/box-accounts"
  mkdir -p "$accts/old" "$accts/.lock"
  chmod 700 "$accts" "$accts/old"
  # Expired, so the usage poll stays offline.
  printf '{"claudeAiOauth":{"accessToken":"at-O1","refreshToken":"rt-O","expiresAt":1000,"subscriptionType":"max"}}\n' > "$accts/old/.credentials.json"
  printf 'host %s pid 2147483646 at %s\n' "${HOSTNAME:-unknown}" "$(date +%s)" > "$accts/.lock/owner"
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account old
  assert_success
  refute_output --partial "unbound variable"
  run grep -rl "at-O1" "$CLEAT_CONFIG_DIR/run"
  assert_success
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account new
  assert_success
  refute_output --partial "unbound variable"
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account rename old older
  assert_success
  refute_output --partial "unbound variable"
  # Two lines now: the account, then the box's per-project key, which is how a
  # remove finds the claude.json of a box in another project.
  run cat "$pins"/*
  assert_line --index 0 "new"
  assert_line --index 1 --regexp '^[a-z0-9_-]+$'
  run test -e "$accts/.lock"
  assert_failure
  run test -d "$accts/older"
  assert_success
}

@test "smoke: cleat account default keeps a staged login its account does not have" {
  # The release, the snapshot, the hold and its notice run under set -euo
  # pipefail here. The staged login is a different one and not newer, which the
  # harvest declines.
  local accts="$CLEAT_CONFIG_DIR/accounts" pins="$CLEAT_CONFIG_DIR/box-accounts" f cn="" staged
  run cleat_bin_timeout 15 account work
  assert_success
  for f in "$pins"/*; do cn="${f##*/}"; done
  run test -n "$cn"
  assert_success
  # Expired both, so nothing reaches the network.
  printf '{"claudeAiOauth":{"accessToken":"at-W1","refreshToken":"rt-W","expiresAt":2000,"subscriptionType":"max"}}\n' > "$accts/work/.credentials.json"
  staged="$CLEAT_CONFIG_DIR/run/$cn/auth/.credentials.json"
  mkdir -p "${staged%/*}"
  printf '{"claudeAiOauth":{"accessToken":"at-B0","refreshToken":"rt-boxlogin","expiresAt":1000,"subscriptionType":"max"}}\n' > "$staged"
  run cleat_bin_timeout 15 account default
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Kept a login from"
  run test -e "$staged"
  assert_failure
  run grep -rl "rt-boxlogin" "$accts/.held"
  assert_success
  # Listed, then saved under a new name, in strict mode too.
  local d id=""
  for d in "$accts/.held"/*; do id="${d##*/}"; done
  run cleat_bin_timeout 15 account held
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "$id"
  # Saved into the account the box is pinned to again. The box's staged copy of
  # the old login is released and dropped. The old login is held.
  run cleat_bin_timeout 15 account work
  assert_success
  run grep -c "rt-W" "$staged"
  assert_output "1"
  run cleat_bin_timeout 15 account adopt "$id" work
  assert_success
  refute_output --partial "unbound variable"
  run grep -c "rt-boxlogin" "$accts/work/.credentials.json"
  assert_output "1"
  run test -e "$staged"
  assert_failure
  # And the login it replaced, saved under a new name.
  id=""
  for d in "$accts/.held"/*; do id="${d##*/}"; done
  run cleat_bin_timeout 15 account adopt "$id" saved
  assert_success
  refute_output --partial "unbound variable"
  run grep -c "rt-W" "$accts/saved/.credentials.json"
  assert_output "1"
}

@test "smoke: cleat account moves a box between two named logins under strict mode" {
  # The forced staging, the key-scoped merge (the awk splitter) and the harvest's
  # projection into the store run under set -euo pipefail here. Both logins are
  # expired, so the usage poll stays offline.
  local accts="$CLEAT_CONFIG_DIR/accounts" pins="$CLEAT_CONFIG_DIR/box-accounts" a f cn="" staged
  mkdir -p "$accts"
  chmod 700 "$accts"
  for a in old new; do
    mkdir -p "$accts/$a"
    chmod 700 "$accts/$a"
    printf '{"claudeAiOauth":{"accessToken":"at-%s","refreshToken":"%s-rt","expiresAt":1000,"subscriptionType":"max"}}\n' \
      "$a" "$a" > "$accts/$a/.credentials.json"
  done
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account old
  assert_success
  refute_output --partial "unbound variable"
  for f in "$pins"/*; do cn="${f##*/}"; done
  run test -n "$cn"
  assert_success
  staged="$CLEAT_CONFIG_DIR/run/$cn/auth/.credentials.json"
  # The box refreshed its login and signed into an MCP server of its own.
  printf '{"mcpOAuth":{"s|1":{"accessToken":"MCP-box","expiresAt":1500}},"claudeAiOauth":{"accessToken":"at-old2","refreshToken":"old-rt","expiresAt":2000,"subscriptionType":"max"}}\n' \
    > "$staged"
  DOCKER_STUB_DAEMON_DOWN=1 run cleat_bin_timeout 15 account new
  assert_success
  refute_output --partial "unbound variable"
  run cat "$staged"
  assert_output --partial "new-rt"
  assert_output --partial "MCP-box"
  refute_output --partial "old-rt"
  run cat "$accts/old/.credentials.json"
  assert_output --partial "at-old2"
  refute_output --partial "MCP-box"
}

@test "smoke: cleat account held runs with nothing held" {
  run cleat_bin_timeout 10 account held
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "No held logins"
}

@test "smoke: cleat account adopt with no id asks which one" {
  run cleat_bin_timeout 10 account adopt
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Which one"
}

# The renderer and the save, on the real binary. Both walk the held tree and
# the save then removes the entry it took, all of it under set -euo pipefail.
_smoke_plant_held() {
  local hdir="$CLEAT_CONFIG_DIR/accounts/.held" entry
  mkdir -p "$hdir"
  chmod 700 "$CLEAT_CONFIG_DIR/accounts" "$hdir"
  entry="$(mktemp -d "$hdir/$(date +%s)-XXXXXX")"
  chmod 700 "$entry"
  # Expired, so no path here reaches the network.
  printf '{"claudeAiOauth":{"accessToken":"at-H1","refreshToken":"rt-held","expiresAt":1000,"subscriptionType":"max"}}\n' \
    > "$entry/.credentials.json"
  chmod 600 "$entry/.credentials.json"
  printf 'acct\twork\nbox\tcleat-smoke-abcdef12\nreason\tunsaved\nuuid\t\nwho\theld@example.com\norg\t\n' \
    > "$entry/meta"
  chmod 600 "$entry/meta"
  HELD_ID="${entry##*/}"
}

@test "smoke: cleat account held describes a held login" {
  local HELD_ID=""
  _smoke_plant_held
  run cleat_bin_timeout 10 account held
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "$HELD_ID"
  assert_output --partial "its account did not save it"
  assert_output --partial "held@example.com"
  assert_output --partial "cleat account adopt"
}

@test "smoke: cleat account adopt saves a held login as a new account" {
  local HELD_ID="" store mode
  _smoke_plant_held
  store="$CLEAT_CONFIG_DIR/accounts/saved/.credentials.json"
  run cleat_bin_timeout 15 account adopt "$HELD_ID" saved
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Saved held login"
  assert_output --partial "saved"
  run grep -c "rt-held" "$store"
  assert_output "1"
  mode="$(stat -c '%a' "$store" 2>/dev/null || stat -f '%Lp' "$store")"
  assert_equal "$mode" "600"
  # The entry it took is gone, and the list says so.
  run test -e "$CLEAT_CONFIG_DIR/accounts/.held/$HELD_ID"
  assert_failure
  run cleat_bin_timeout 10 account held
  assert_success
  assert_output --partial "No held logins"
  run cleat_bin_timeout 10 account list
  assert_success
  assert_output --partial "saved"
}

@test "smoke: cleat account holds a newer login the server says is another account's" {
  # The identity check (the scoped readers, the profile request through curl's
  # stdin config, the status line, the parse and the hold) runs under set -euo
  # pipefail here. curl is a stub on PATH that answers for another account.
  local accts="$CLEAT_CONFIG_DIR/accounts" pins="$CLEAT_CONFIG_DIR/box-accounts" f cn="" staged now d id=""
  run cleat_bin_timeout 15 account work
  assert_success
  for f in "$pins"/*; do cn="${f##*/}"; done
  run test -n "$cn"
  assert_success
  now="$(date +%s)"
  # The store's token has expired, so the list's usage poll stays offline.
  printf '{"claudeAiOauth":{"accessToken":"at-W1","refreshToken":"rt-W","expiresAt":%s,"subscriptionType":"max"}}\n' \
    "$(( (now - 60) * 1000 ))" > "$accts/work/.credentials.json"
  printf 'uuid\t11111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa\nwho\twork@example.com\n' > "$accts/work/meta"
  staged="$CLEAT_CONFIG_DIR/run/$cn/auth/.credentials.json"
  mkdir -p "${staged%/*}"
  printf '{"claudeAiOauth":{"accessToken":"at-B1","refreshToken":"rt-B","expiresAt":%s,"subscriptionType":"max"}}\n' \
    "$(( (now + 3600) * 1000 ))" > "$staged"
  mkdir -p "$TEST_TEMP/curlbin"
  cat > "$TEST_TEMP/curlbin/curl" <<'CURL'
#!/bin/sh
cat > "${0%/*}/stdin"
printf '{\n  "account": {"uuid": "22222222-bbbb-4bbb-8bbb-bbbbbbbbbbbb", "email": "other@example.com"},\n  "organization": {"uuid": "org-2", "name": "Other Org", "cc_onboarding_flags": {}}\n}\n200'
CURL
  chmod +x "$TEST_TEMP/curlbin/curl"
  PATH="$TEST_TEMP/curlbin:$PATH" run cleat_bin_timeout 20 account list
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "1 held login"
  run cat "$TEST_TEMP/curlbin/stdin"
  assert_output --partial "api/oauth/profile"
  run grep -c "rt-W" "$accts/work/.credentials.json"
  assert_output "1"
  for d in "$accts/.held"/*; do id="${d##*/}"; done
  run grep -c "rt-B" "$accts/.held/$id/.credentials.json"
  assert_output "1"
  run cleat_bin_timeout 15 account held
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "other@example.com"
}

# The live gate reads `docker top` through the array-and-slice column reader,
# which only the real binary runs under `set -u`. A bare `${f[@]}` there would
# die with "unbound variable" on the first blank row.
@test "smoke: cleat account switches a box whose only leftover is a dev server" {
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  local project cn
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  cn="$(_compute_cname "$project")"
  mock_docker_ps "$cn"
  mock_docker_ps_a "$cn"
  mock_docker_inspect "/home/coder/.cleat-auth"
  mock_docker_top \
    'UID    PID   PPID  C  STIME  TTY  TIME      CMD' \
    'root   1     0     0  09:14  ?    00:00:00  /sbin/docker-init -- /entrypoint.sh bash' \
    '' \
    'claude 91    1     0  09:40  ?    00:00:04  node /workspace/node_modules/.bin/vite --host'
  run cleat_bin_timeout 15 account work
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "live Claude session"
  assert_output --partial "is now on account"
}

@test "smoke: cleat account refuses a live box that has no account mount" {
  # No account mount: a switch cannot take effect, so a live session is refused
  # rather than handed over (the live switch needs the mount).
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  local project cn
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  cn="$(_compute_cname "$project")"
  mock_docker_ps "$cn"
  mock_docker_ps_a "$cn"
  mock_docker_top \
    'UID    PID   PPID  C  STIME  TTY   TIME      CMD' \
    'claude 91    1     0  09:40  pts/0 00:00:09  claude --dangerously-skip-permissions --continue'
  run cleat_bin_timeout 15 account work
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "has a live Claude session"
}

@test "smoke: cleat account hands a live mounted box to the switch and refuses safely on an unreadable probe" {
  # A running, mounted box with a live agent routes to the live switch. The
  # docker stub's exec is a no-op, so the probe reads nothing and the switch
  # refuses without crashing under strict mode.
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  local project cn
  project="$(cli_call resolve_project "$TEST_TEMP/proj")"
  cn="$(_compute_cname "$project")"
  mock_docker_ps "$cn"
  mock_docker_ps_a "$cn"
  mock_docker_inspect "/home/coder/.cleat-auth"
  mock_docker_top \
    'UID    PID   PPID  C  STIME  TTY   TIME      CMD' \
    'claude 91    1     0  09:40  pts/0 00:00:09  claude --dangerously-skip-permissions --continue'
  run cleat_bin_timeout 15 account work
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "could not tell what the Claude session"
}

@test "smoke: cleat account rejects --now on a non-switch verb" {
  run cleat_bin_timeout 10 account list --now
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "--now only applies when switching a box"
}

@test "smoke: cleat account help names the live-switch flags" {
  run cleat_bin_timeout 10 account --help
  assert_success
  assert_output --partial "--now"
  assert_output --partial "restarts on it and reopens its conversation"
}

@test "smoke: cleat account appears in help" {
  run cleat_bin_timeout 10 help
  assert_success
  assert_output --partial "account"
}

@test "smoke: cleat session trash runs with nothing in it" {
  run cleat_bin_timeout 10 session trash
  assert_success
  assert_output --partial "trash"
}

@test "smoke: cleat session trash takes no id and refuses a stray positional" {
  run cleat_bin_timeout 10 session trash main extra
  assert_failure
}

@test "smoke: cleat session trash carries an old in-mount trash out under strict mode" {
  # The trash moved out of the session dir. The first trash command carries the
  # old <key>/.cleat-trash out, and that code runs here on the real binary,
  # where set -u would catch a name the sourced tests cannot see.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  local proj="$TEST_TEMP/project" uuid="0123abcd-1111-2222-3333-444455556666"
  local key sdir entry
  key="project-$(echo -n "$proj" | _md5 | head -c 8)"
  sdir="$HOME/.claude/projects/$key"
  # A fresh stamp, so the sweep that runs first keeps it.
  entry="$sdir/.cleat-trash/$(date +%s)-$uuid"
  mkdir -p "$entry"
  printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}\n' "$uuid" > "$entry/$uuid.jsonl"
  run cleat_bin_timeout 10 session trash
  refute_output --partial "unbound variable"
  assert_success
  assert_output --partial "0123abcd"
  run test -e "$sdir/.cleat-trash"
  assert_failure
}

@test "smoke: the plural and the short form still reach the session verb" {
  # Nothing has shipped under either name, so this is courtesy rather than
  # compatibility. `cleat sessions` is what fingers type.
  local alias
  for alias in sessions ses; do
    run cleat_bin_timeout 10 "$alias"
    assert_success
    assert_output --partial "Looked in"
  done
}

@test "smoke: cleat session appears in help under its singular name" {
  # `sessions` also appears in that same line as prose, so the assertion has to
  # be on the VERB column or it passes whatever the verb is called. The colour
  # escapes sit between the verb and its argument, hence the strip.
  run cleat_bin help
  assert_success
  local plain
  plain="$(printf '%s\n' "$output" | sed $'s/\033\\[[0-9;]*m//g')"
  [[ "$plain" == *"session [box]"* ]] || fail "the usage line has no session [box]"
  [[ "$plain" != *"sessions [box]"* ]]
}

@test "smoke: CLEAT_NO_CLIPBOARD_IMAGE=1 start path does not crash" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  run cleat_bin_timeout 5 status
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

@test "smoke: cleat start with a host clipboard keeps watcher markers out of the clip mount (strict mode)" {
  # A fake pbcopy first on PATH, so the real binary takes the clipboard watcher
  # branch on every host and never reaches a real clipboard.
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/fakeclip"
  printf '#!/bin/sh\ncat >/dev/null\n' > "$TEST_TEMP/fakeclip/pbcopy"
  chmod +x "$TEST_TEMP/fakeclip/pbcopy"
  export PATH="$TEST_TEMP/fakeclip:$PATH"
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  local cname rd
  cname="$(_compute_cname "$TEST_TEMP/project")"
  rd="$CLEAT_CONFIG_DIR/run/$cname"
  run test -d "$rd/clipwatch"
  assert_success
  run bash -c "ls -a '$rd/clip' | grep -c '^[.]watcher[.]'"
  assert_output "0"
  run grep -s "unbound variable" "$rd/logs/watcher.log"
  assert_failure
}

@test "smoke: cleat prune --cache --yes runs non-interactively without crashing" {
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  run cleat_bin prune --cache --yes
  assert_success
  refute_output --partial "unbound variable"
}

# ── config ──────────────────────────────────────────────────────────────────

@test "smoke: cleat config --list exits cleanly on fresh config" {
  run cleat_bin config --list
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat config --enable git persists to config file" {
  run cleat_bin config --enable git
  assert_success
  assert_output --partial "git"
  [[ -f "$CLEAT_CONFIG_DIR/config" ]] || {
    echo "config file not created"
    return 1
  }
  grep -q "^git$" "$CLEAT_CONFIG_DIR/config" || {
    echo "git cap not persisted"
    cat "$CLEAT_CONFIG_DIR/config"
    return 1
  }
}

@test "smoke: cleat config --enable gh persists to config file" {
  run cleat_bin config --enable gh
  assert_success
  assert_output --partial "gh"
  grep -q "^gh$" "$CLEAT_CONFIG_DIR/config" || {
    echo "gh cap not persisted"
    cat "$CLEAT_CONFIG_DIR/config"
    return 1
  }
}

@test "smoke: cleat config --enable docker persists to config file" {
  run cleat_bin config --enable docker
  assert_success
  assert_output --partial "docker"
  grep -q "^docker$" "$CLEAT_CONFIG_DIR/config" || {
    echo "docker cap not persisted"
    cat "$CLEAT_CONFIG_DIR/config"
    return 1
  }
}

@test "smoke: cleat config --list includes docker as a known cap" {
  run cleat_bin config --list
  assert_success
  assert_output --partial "docker"
}

@test "smoke: cleat config --list prints the Resources block cleanly" {
  run cleat_bin config --list
  assert_success
  assert_output --partial "Resources"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat config --enable unsafe-rm persists the capability under its new name" {
  run cleat_bin config --enable unsafe-rm
  assert_success
  assert_output --partial "even-more-dangerous enabled"
  run cat "$CLEAT_CONFIG_DIR/config"
  assert_output "[caps]
even-more-dangerous"
}

@test "smoke: cleat --cap unsafe-rm and --cap even-more-dangerous are the one valid capability" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$TEST_TEMP/project"
  local name
  for name in unsafe-rm even-more-dangerous; do
    run cleat_bin --cap "$name" status "$TEST_TEMP/project"
    assert_success
    refute_output --partial "Unknown capability"
    refute_output --partial "unbound variable"
  done
  run cleat_bin --cap unsafe-rm-x status "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Unknown capability"
}

@test "smoke: cleat config --memory persists to config file" {
  run cleat_bin config --memory 4g
  assert_success
  grep -q "^memory = 4g$" "$CLEAT_CONFIG_DIR/config" || {
    echo "memory not persisted"
    cat "$CLEAT_CONFIG_DIR/config"
    return 1
  }
}

@test "smoke: cleat config --cpus then --memory keeps both keys" {
  cleat_bin config --cpus 2 >/dev/null
  run cleat_bin config --memory 6g
  assert_success
  grep -q "^cpus = 2$" "$CLEAT_CONFIG_DIR/config" || { echo "cpus lost"; cat "$CLEAT_CONFIG_DIR/config"; return 1; }
  grep -q "^memory = 6g$" "$CLEAT_CONFIG_DIR/config" || { echo "memory missing"; cat "$CLEAT_CONFIG_DIR/config"; return 1; }
}

# A memory value above the old fixed 8g ceiling now reaches the VM-relative
# warning path (docker info reads, awk comparisons, the arithmetic tiers). Those
# are exactly the pipelines that abort a strict-mode binary on a no-match, so the
# real subprocess has to walk them.
@test "smoke: cleat config --memory above the project cap exits cleanly" {
  run cleat_bin config --memory 24g
  assert_success
  refute_output --partial "unbound variable"
  grep -q "^memory = 24g$" "$CLEAT_CONFIG_DIR/config" || {
    echo "memory not persisted"; cat "$CLEAT_CONFIG_DIR/config"; return 1; }
}

@test "smoke: cleat config --project --memory above the cap warns and still writes" {
  # A project folder of its own: one that holds Cleat's config folder has a
  # store a box can write. Its edits are refused (Y12).
  local d="$TEST_TEMP/proj-cap"
  mkdir -p "$d"
  cd "$d"
  run cleat_bin config --project --memory 32g
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "caps memory at"
}

@test "smoke: cleat config --project --list returns when the project .cleat is a FIFO" {
  # The box can put a FIFO at /workspace/.cleat. Every reader opened it and
  # blocked until something wrote to it. Now it reads as absent, under the real
  # binary's strict mode.
  mkdir -p "$TEST_TEMP/fifo-project"
  mkfifo "$TEST_TEMP/fifo-project/.cleat"
  cd "$TEST_TEMP/fifo-project"
  run cleat_bin_timeout 20 config --project --list
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Resources"
}

@test "smoke: cleat config --list shows a hostile resources value without its control bytes" {
  # A project .cleat is repo- or box-written. Its list shows the approved
  # copy, which never holds an invalid value, so none of the file's bytes.
  # The list of a scope shows its file's values through echo -e. The
  # sanitizer's C1 loop runs here on the global one under the real binary's
  # strict mode (bash 3.2 on the macOS legs).
  local esc bel
  esc="$(printf '\033')"; bel="$(printf '\007')"
  mkdir -p "$TEST_TEMP/hostile-project"
  printf '[resources]\nmemory = m%s]0;PWN%s\n' "$esc" "$bel" > "$TEST_TEMP/hostile-project/.cleat"
  cd "$TEST_TEMP/hostile-project"
  run cleat_bin config --project --list
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "PWN"
  printf '[resources]\nmemory = m%s]0;PWN%s\n' "$esc" "$bel" > "$CLEAT_CONFIG_DIR/config"
  run cleat_bin config --list
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "memory  m]0;PWN"
  refute_output --partial "${esc}]0;PWN"
}

@test "smoke: cleat config --project refuses a symlinked .cleat under strict mode" {
  # The edit used to read through the link and rename a copy of the target
  # into the workspace. Refused now, with no success line after it.
  mkdir -p "$TEST_TEMP/link-project"
  printf 'HOSTSECRET\n' > "$TEST_TEMP/secret"
  ln -s "$TEST_TEMP/secret" "$TEST_TEMP/link-project/.cleat"
  cd "$TEST_TEMP/link-project"
  run cleat_bin config --project --enable git
  assert_failure
  assert_output --partial "Refusing to edit"
  refute_output --partial "git enabled"
  refute_output --partial "unbound variable"
  [ -L "$TEST_TEMP/link-project/.cleat" ] || { echo ".cleat is no longer the link"; return 1; }
  run cat "$TEST_TEMP/secret"
  assert_output "HOSTSECRET"
}

@test "smoke: cleat config --cpus above the core count exits cleanly" {
  run cleat_bin config --cpus 512
  assert_success
  refute_output --partial "unbound variable"
  grep -q "^cpus = 512$" "$CLEAT_CONFIG_DIR/config" || {
    echo "cpus not persisted"; cat "$CLEAT_CONFIG_DIR/config"; return 1; }
}

@test "smoke: cleat config --memory with a bad value exits 1" {
  run cleat_bin config --memory lots
  assert_failure
  assert_output --partial "Invalid memory value"
}

@test "smoke: cleat config with no flags and closed stdin exits, never hangs" {
  # Drives the interactive editor with no TTY (text fallback) and EOF stdin: it
  # must fail open and return, not spin on 'Unknown capability' forever.
  run cleat_bin_timeout 10 config < /dev/null
  assert_success
  assert_output --partial "Cancelled"
}

@test "smoke: cleat trust --list shows no projects initially" {
  run cleat_bin trust --list
  assert_success
  assert_output --partial "No trusted projects"
}

@test "smoke: cleat trust records a project's .cleat and --list shows it" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  run cleat_bin trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Nothing was approved. Run it again with"
  assert_output --partial "to answer yes."
  run cleat_bin trust --yes "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Trusted"
  run cleat_bin trust --list
  assert_success
  assert_output --partial "$TEST_TEMP/proj"
}

@test "smoke: cleat trust ignores an unknown project cap and records the known ones" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\nfoo,bar\n' > "$TEST_TEMP/proj/.cleat"
  run cleat_bin trust --yes "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Approved caps: git"
  assert_output --partial "Ignoring unknown capability"
}

@test "smoke: cleat untrust removes a project's trust entry" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cleat_bin trust --yes "$TEST_TEMP/proj" >/dev/null
  run cleat_bin untrust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Removed trust"
}

@test "smoke: cleat trust fails cleanly when .cleat is missing" {
  mkdir -p "$TEST_TEMP/proj"
  run cleat_bin trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "No .cleat file"
}

@test "smoke: cleat trust <box> approves the whole project with one dim line" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  printf '[box.web.caps]\ndocker\n'   >> "$TEST_TEMP/proj/.cleat"
  cd "$TEST_TEMP/proj"
  run cleat_bin trust --yes web
  assert_success
  assert_output --partial "An approval covers the whole project now, every box of it."
  run cleat_bin trust --list
  assert_success
  assert_output --partial "$TEST_TEMP/proj"
}

@test "smoke: cleat untrust <box> removes the approval of the project" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  printf '[box.web.caps]\ndocker\n'   >> "$TEST_TEMP/proj/.cleat"
  cd "$TEST_TEMP/proj"
  cleat_bin trust --yes >/dev/null
  run cleat_bin untrust web
  assert_success
  assert_output --partial "Removed trust"
  run cleat_bin trust --list
  assert_success
  assert_output --partial "No trusted projects"
}

@test "smoke: cleat trust --show prints the approved copy and what waits" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cleat_bin trust --yes "$TEST_TEMP/proj" >/dev/null
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  run cleat_bin trust --show "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "The approved .cleat of"
  assert_output --partial "Waiting in .cleat, not applied"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat trust --revert needs --yes off a terminal and then writes the copy back" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cleat_bin trust --yes "$TEST_TEMP/proj" >/dev/null
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  run cleat_bin trust --revert "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Kept .cleat as it is."
  run cleat_bin trust --revert --yes "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Wrote the approved version back to .cleat"
  run cat "$TEST_TEMP/proj/.cleat"
  assert_output "$(printf '[caps]\ngit')"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat trust refuses an unknown option" {
  run cleat_bin trust --frobnicate
  assert_failure
  assert_output --partial "Unknown trust option"
}

# Round Q: the one question of a project config, off a terminal, under the
# real binary's strict mode. Each verb that asks says what it would have
# asked about in one warning, asks nothing and approves nothing.
@test "smoke: each verb that asks about a project .cleat says off a terminal what it did not apply" {
  local verb
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n[setup]\necho hi\n' > "$TEST_TEMP/proj/.cleat"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  unset CLEAT_TRUST_PROJECT CLEAT_TRUST_SETUP
  cd "$TEST_TEMP/proj"
  for verb in start resume run claude shell login setup; do
    # cleat claude, shell, login and setup need the box running. Its name is
    # the hash of the folder as the caller typed it (the logical PWD), as the
    # CLI makes it. On a Mac TMPDIR goes through the link /var, so the hash
    # of pwd -P would name a box the CLI never looks for.
    case "$verb" in
      claude|shell|login|setup) printf 'cleat-proj-%s\n' "$(printf '%s' "$PWD" | _md5 | head -c 8)" > "$DOCKER_MOCK_DIR/ps_output" ;;
      *) printf '' > "$DOCKER_MOCK_DIR/ps_output" ;;
    esac
    run cleat_bin_timeout 20 "$verb" < /dev/null
    refute_output --partial "unbound variable"
    refute_output --partial "Apply it"
    run printf '%s %s' "$verb" "$(sed $'s/\033\\[[0-9;]*m//g' <<< "$output" | grep -c 'Not applied from .cleat, no terminal to ask: docker, setup')"
    assert_output "$verb 1"
  done
  run cleat_bin trust --list
  assert_output --partial "No trusted projects"
}

@test "smoke: cleat start with --trust-project auto-approves project .cleat" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\nenv\n' > "$TEST_TEMP/proj/.cleat"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  # Override the auto-trust env var from setup so we genuinely test the flag.
  unset CLEAT_TRUST_PROJECT

  cd "$TEST_TEMP/proj"
  run cleat_bin_timeout 5 --trust-project start
  # env cap should be respected (env vars would flow into docker run when
  # .cleat.env exists; if not, no crash either way)
  refute_output --partial "Not applied from .cleat"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat config --enable unknown-cap exits 1" {
  run cleat_bin config --enable totally-not-a-cap
  assert_failure
  refute_output --partial "unbound variable"
}

@test "smoke: cleat config --disable env is idempotent on fresh config" {
  run cleat_bin config --disable env
  assert_success
  refute_output --partial "unbound variable"
}

# ── rm / stop-all / clean / nuke (safe variants) ────────────────────────────

@test "smoke: cleat rm with no container exits cleanly" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin rm
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat stop-all with no containers exits cleanly" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  run cleat_bin stop-all
  assert_success
  refute_output --partial "unbound variable"
}

# ── Argument parsing (global flags) ─────────────────────────────────────────

@test "smoke: cleat --cap git --help does not error on flag parsing" {
  run cleat_bin --cap git --help
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat --env KEY=VAL --help parses global flags cleanly" {
  run cleat_bin --env "FOO=bar" --help
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat --env-file /nonexistent --help does not crash on flag parsing" {
  # Flag parsing happens before the file is validated; --help short-circuits.
  run cleat_bin --env-file "$TEST_TEMP/noexist.env" --help
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: cleat --cap without value exits 1 cleanly" {
  run cleat_bin --cap
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Missing"
}

@test "smoke: cleat --env without value exits 1 cleanly" {
  run cleat_bin --env
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "Missing"
}

# ── start / run (main lifecycle) ────────────────────────────────────────────
# These exercise the full startup path, which is where strict-mode bugs
# are most likely to surface. Mock docker always succeeds.

@test "smoke: cleat start with fresh image path exits cleanly" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  # start → reaches exec_claude which would docker exec; our docker stub
  # accepts it. We use a short timeout via a wrapper so interactive bits
  # don't hang.
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  # The test must either succeed or fail with a clear message. It must
  # NOT hang, and must NOT emit strict-mode errors.
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

# A running box whose mounts are the masks of ~/.claude and the ssh keys, as
# every inspect of the stub answers, for the launch paths of the section.
_section_box() {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  SECTION_CN="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$SECTION_CN" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$SECTION_CN" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '/workspace\n/home/coder/.claude/CLAUDE.md\n/home/coder/.ssh\n' > "$DOCKER_MOCK_DIR/inspect_output"
  SECTION_KIT="$XDG_CONFIG_HOME/cleat/run/$SECTION_CN/kit"
}

@test "smoke: each launch path writes the section for Claude and composes it under strict mode" {
  local verb
  for verb in start resume claude; do
    _section_box
    rm -rf "$SECTION_KIT"
    run cleat_bin_timeout 30 "$verb" </dev/null
    refute_output --partial "unbound variable"
    refute_output --partial "syntax error"
    run cat "$SECTION_KIT/.cleat-section"
    assert_output --partial "named main: a Linux Docker container on the"
    assert_output --partial "settings, and: their SSH keys (~/.ssh, read only)."
    run grep -c "^# ── Cleat session context ──$" "$SECTION_KIT/CLAUDE.md"
    assert_output "1"
  done
}

@test "smoke: no verb of the host writes, makes or removes anything under .cleat.work. cleat shell writes no .gitignore" {
  _section_box
  local p="$TEST_TEMP/project" v
  mkdir -p "$p/.cleat.work/main"
  printf 'scratch\n' > "$p/.cleat.work/main/notes.txt"
  ln -s /nonexistent-target "$p/.cleat.work/main/dangling"
  find "$p/.cleat.work" -exec touch -h -t 202001010000 {} + 2>/dev/null || find "$p/.cleat.work" ! -type l -exec touch -t 202001010000 {} +
  touch -t 202001010001 "$TEST_TEMP/ref"
  for v in start resume claude shell stop rm stop-all clean prune nuke; do
    : > "$DOCKER_CALLS"
    run cleat_bin_timeout 30 "$v" </dev/null
    refute_output --partial "unbound variable"
    if [ "$v" = shell ]; then
      run grep -c 'cleat.work' "$DOCKER_CALLS"
      assert_output "0"
    fi
  done
  run find "$p/.cleat.work" -newer "$TEST_TEMP/ref"
  assert_output ""
  run bash -c 'find "$1" | LC_ALL=C sort' _ "$p/.cleat.work"
  assert_output "$p/.cleat.work
$p/.cleat.work/main
$p/.cleat.work/main/dangling
$p/.cleat.work/main/notes.txt"
}

@test "smoke: cleat run writes the section from the mounts it made under strict mode" {
  mkdir -p "$TEST_TEMP/project" "$HOME/.ssh"
  cd "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '[caps]\ngit\n' > "$XDG_CONFIG_HOME/cleat/config"
  printf '[user]\nname = a\n' > "$HOME/.gitconfig"
  local cn
  cn="$(_compute_cname "$TEST_TEMP/project")"
  run cleat_bin_timeout 30 run </dev/null
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  run cat "$XDG_CONFIG_HOME/cleat/run/$cn/kit/.cleat-section"
  assert_output --partial "settings, and: their git identity (~/.gitconfig, read only)."
  run grep -c "^# ── Cleat session context ──$" "$XDG_CONFIG_HOME/cleat/run/$cn/kit/CLAUDE.md"
  assert_output "1"
}

@test "smoke: a directory the box plants in the clip dir does not abort the session end (strict mode)" {
  # The real binary runs under set -euo pipefail from line 2, which is where the
  # teardown died: rm -f on a box-planted directory exits 1. The stub plays the
  # box and plants one at the .clipboard.* glob and at .host-ready.
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  local stub="$TEST_TEMP/plantstub"
  mkdir -p "$stub"
  cat > "$stub/docker" << STUB
#!/usr/bin/env bash
case " \$* " in
  *" exec "*" runuser "*)
    for d in "$XDG_CONFIG_HOME"/cleat/run/*/clip; do
      mkdir -p "\$d/.clipboard.planted"
      rm -f "\$d/.host-ready"; mkdir -p "\$d/.host-ready"
    done ;;
esac
exec "$MOCK_BIN/docker" "\$@"
STUB
  chmod +x "$stub/docker"
  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env PATH="$stub:$MOCK_BIN:$PATH" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 \
    "$CLI" start </dev/null
  assert_success
  assert_output --partial "Session ended"
  refute_output --partial "rm: "
}

@test "smoke: cleat run into existing image exits cleanly" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 run
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
}

@test "smoke: cleat run builds isolated .claude.json from a valid host file (strict mode)" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '{"oauthAccount":{"emailAddress":"a@b.com"},"projects":{"/workspace":{"hasTrustDialogAccepted":true}}}' > "$HOME/.claude.json"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 run
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
}

@test "smoke: cleat run survives a corrupt host .claude.json (strict mode)" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '{"oauthAccount": {' > "$HOME/.claude.json"   # truncated / invalid

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 run
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  # The corruption is handled gracefully: host file backed up, not a crash.
  assert_output --partial "backed up to"
  [[ -f "$HOME/.claude.json.bak" ]]
}

@test "smoke: cleat run copies the user's rules into the box overlay and drops every link under strict mode" {
  # The instruction-surface pass-through runs cp, find and chmod on content the
  # user controls. Strict mode on the real binary is where a failing one would
  # take the whole launch down.
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude/rules/lang" "$TEST_TEMP/outside"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  echo "Prefer small diffs." > "$HOME/.claude/rules/lang/style.md"
  echo "SECRET" > "$TEST_TEMP/outside/key"
  ln -s "$TEST_TEMP/outside/key" "$HOME/.claude/rules/key.md"
  mkfifo "$HOME/.claude/rules/pipe"
  printf '{"bindings":[]}\n' > "$HOME/.claude/keybindings.json"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 run
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  local cname o
  cname="$(_compute_cname "$TEST_TEMP/project")"
  o="$CLEAT_CONFIG_DIR/run/$cname/home/instr"
  run cat "$o/rules/lang/style.md"
  assert_output "Prefer small diffs."
  run find "$o" ! -type d ! -type f
  assert_output ""
  grep -q ":/home/coder/.claude/rules:ro" "$DOCKER_CALLS"
}

@test "smoke: cleat run stops before docker run on a wrong-type instruction-surface target" {
  pin_box_linux_cli
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$HOME/.claude/daemon.json"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 run
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "daemon.json is a directory"
  run grep -c "^docker run " "$DOCKER_CALLS"
  assert_output "0"
}

@test "smoke: cleat start names a host ~/.claude/.config.json under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '{"mcpServers":{}}\n' > "$HOME/.claude/.config.json"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  assert_output --partial "~/.claude/.config.json"
}

@test "smoke: cleat start with a linked project settings file warns and starts under strict mode" {
  mkdir -p "$TEST_TEMP/project/.claude" "$TEST_TEMP/outside"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf 'FAKE-HOST-SECRET\n' > "$TEST_TEMP/outside/secret"
  ln -s "$TEST_TEMP/outside/secret" "$TEST_TEMP/project/.claude/settings.json"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  assert_output --partial "is a link or unreadable"
  run grep -c ':/workspace/.claude/settings.json' "$DOCKER_CALLS"
  assert_output "0"
  run grep -rl FAKE-HOST-SECRET "$XDG_CONFIG_HOME/cleat/run"
  assert_failure
}

@test "smoke: cleat start fails cleanly when docker run errors" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  export DOCKER_EXIT_CODE=125
  export DOCKER_STDERR="Error: something went wrong"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  # Either the docker error surfaces, or a retry message: both OK
  [[ "$status" -ne 0 ]] || true
}

@test "smoke: cleat start off a terminal names a box made from an older image under strict mode" {
  load "../lib/egress_fixtures"
  mkdir -p "$TEST_TEMP/project"
  local cname spec
  cname="$(cli_call container_name_for "$TEST_TEMP/project")"
  spec="$(awk -F= '/^_IMAGE_SPEC_VERSION=/ { v = $2 } END { print v + 0 }' "$CLI")"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  # The one inspect of the launch for the box and the image's spec label.
  mock_docker_inspect_field "$cname" "$T_CFGHASH" "legacy-hash\negress=\nspec=$(( spec - 1 ))"
  mock_docker_inspect_field cleat '{{index .Config.Labels "sh.cleat.image-spec"}}' "$spec"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 20 start < /dev/null
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  run _plain "$output"
  assert_line --index 0 "  ▸ $cname runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat"
  refute_output --partial "Recreate $cname now?"
}

# ── Boxes: named per-project sandboxes (see concept/20-boxes.md) ────────────

@test "smoke: cleat start <box> creates a box-suffixed container" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start az
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  grep -qE 'cleat-project-[0-9a-f]{8}-az' "$DOCKER_CALLS" || {
    echo "expected an -az suffixed container in docker calls"
    grep '^docker run' "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: a path argument is rejected as an invalid box name" {
  mkdir -p "$TEST_TEMP/project"
  run cleat_bin start "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Invalid box name"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat describe sets and shows a box description" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  cleat_bin describe az "cloud box" >/dev/null
  run cleat_bin describe az
  assert_success
  assert_output --partial "cloud box"
  refute_output --partial "unbound variable"
}

# ── Kits ────────────────────────────────────────────────────────────────────

@test "smoke: bare cleat kit (non-TTY text picker) cancels cleanly on EOF" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit < /dev/null
  assert_success
  assert_output --partial "Cleat kits"
  assert_output --partial "Cancelled"
  refute_output --partial "unbound variable"
  # The end of input leaves with nothing written: no selection, no models.
  run test -e "$XDG_CONFIG_HOME/cleat/kits"
  assert_failure
  run test -e "$XDG_CONFIG_HOME/cleat/config"
  assert_failure
}

@test "smoke: cleat kit text picker enables end to end under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit <<< $'plan-big-execute-small\nworker=haiku\ndone'
  assert_success
  assert_output --partial "enabled for box"
  refute_output --partial "unbound variable"
  run cleat_bin kit list
  assert_success
  assert_output --partial "This project:"
}

@test "smoke: cleat kit picker 'done' with DEFAULT models survives strict mode (F35)" {
  # The exact input that once killed the real binary: enabling with both
  # models at the default drives _write_kits_to_file down the both-default
  # branch, whose trailing && list used to return 1 and abort under set -e.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit <<< $'plan-big-execute-small\ndone'
  assert_success
  assert_output --partial "enabled for box"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit list exits 0 and shows the library" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit list
  assert_success
  assert_output --partial "Cleat kits"
  assert_output --partial "plan-big-execute-small"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit show prints the kit contents" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit show plan-big-execute-small
  assert_success
  assert_output --partial "kit-worker.md"
  assert_output --partial "model: sonnet"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit enable + kit list reflect the selection end to end" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "enabled for box"
  run cleat_bin kit list
  assert_success
  assert_output --partial "This project:"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit off with no selection exits 0" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit off
  assert_success
  assert_output --partial "No kit enabled"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit rejects an unknown kit with exit 1" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin kit definitely-not-a-kit
  assert_failure
  assert_output --partial "Unknown kit"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat kit --help exits 0" {
  run cleat_bin kit --help
  assert_success
  assert_output --partial "cleat kit <name> [box]"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat status exits 0 even when the docker daemon is unavailable" {
  # Box discovery must not abort status under set -euo pipefail when docker errs
  # (regression guard for the bare command-substitution strict-mode crash).
  mkdir -p "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  cd "$TEST_TEMP/project"
  run cleat_bin status
  assert_success
  # Autopilot's status honesty: a down daemon is named, not "not created".
  assert_output --partial "Docker isn't running"
  refute_output --partial "unbound variable"
}

# ── Docker autopilot ────────────────────────────────────────────────────────

@test "smoke: a session verb with the daemon down fails clean, no raw docker error" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  run cleat_bin start
  assert_failure
  assert_output --partial "Docker isn't running"
  # The remedy phrasing depends on what engine the real host detects:
  # a copy-pasteable command gets "Start it with:", an instruction-only
  # environment (e.g. a macOS runner with no Docker.app) gets "To fix:".
  # Both are the clean-failure contract this smoke test guards.
  assert_output --regexp "Start it with:|To fix:"
  refute_output --partial "unbound variable"
}

@test "smoke: a remote DOCKER_HOST is refused with a clear message" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  export DOCKER_HOST="tcp://ci-runner:2376"
  run cleat_bin start
  assert_failure
  assert_output --partial "Remote Docker daemon unreachable"
  unset DOCKER_HOST
}

@test "smoke: resume also autopilots a down daemon (F33: hook membership)" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  run cleat_bin resume
  assert_failure
  assert_output --partial "Docker isn't running"
  refute_output --partial "Cannot connect to the Docker daemon"
  refute_output --partial "unbound variable"
}

@test "smoke: shell also autopilots a down daemon (F33: hook membership)" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  run cleat_bin shell
  assert_failure
  assert_output --partial "Docker isn't running"
  refute_output --partial "unbound variable"
}

@test "smoke: autopilot is a no-op when the daemon is up (exit-code gate)" {
  # A session verb against an up daemon must never claim Docker is down. With
  # no container, `cleat claude` fails at require_running, NOT at autopilot;
  # a stderr-string-matching _daemon_up would misread the stub's silence as
  # down and flip this output.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin claude
  assert_failure
  refute_output --partial "Docker isn't running"
  assert_output --partial "is not running"
}

@test "smoke: stop with the daemon down is not gated by autopilot" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  export DOCKER_EXIT_CODE=1
  run cleat_bin stop
  assert_success
  refute_output --partial "Docker isn't running"
  refute_output --partial "unbound variable"
}

@test "smoke: a box-aware verb rejects a stray second positional" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin stop az dev
  assert_failure
  assert_output --partial "Unexpected argument"
  refute_output --partial "unbound variable"
}

# ── Env passthrough end-to-end ─────────────────────────────────────────────
# The real binary + docker stub: confirm env vars make it into the docker
# exec args. This is the test that would have caught v0.6.3 at smoke level.

@test "smoke: cleat --env KEY=VAL start passes to docker run" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 --env "SMOKE_TEST_VAR=hello" start
  # Check the docker stub recorded our env var
  grep -q 'SMOKE_TEST_VAR=hello' "$DOCKER_CALLS" || {
    echo "SMOKE_TEST_VAR not passed to docker run"
    echo "Docker calls:"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: .cleat.env in project dir is loaded when env cap active" {
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
DATABASE_URL=postgres://smoke-test/db
EOF
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
env
EOF
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -q 'DATABASE_URL=postgres://smoke-test/db' "$DOCKER_CALLS" || {
    echo "DATABASE_URL from .cleat.env not passed to docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat shell with .cleat.env passes env to docker exec" {
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
SHELL_TEST_VAR=shell-value
EOF
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
env
EOF
  # Compute the exact cname cleat will look for so the mock ps can return it
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  [[ -n "$cname" ]] || { echo "cname computation failed"; return 1; }
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 shell
  grep -q 'SHELL_TEST_VAR=shell-value' "$DOCKER_CALLS" || {
    echo "SHELL_TEST_VAR not in docker exec args"
    echo "Expected cname: $cname"
    echo "Status: $status"
    echo "Output: $output"
    echo "Docker calls:"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: a bare key in an untrusted .cleat.env warns once and stays out of docker run" {
  unset CLEAT_TRUST_PROJECT
  mkdir -p "$TEST_TEMP/project" "$CLEAT_CONFIG_DIR"
  printf '[caps]\nenv\n' > "$CLEAT_CONFIG_DIR/config"
  printf 'SMOKE_R154\nSMOKE_LITERAL=1\n' > "$TEST_TEMP/project/.cleat.env"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$TEST_TEMP/project"
  export SMOKE_R154=smoke-host-value
  run cleat_bin_timeout 5 start
  unset SMOKE_R154
  refute_output --partial "unbound variable"
  assert_output --partial "Not applied from .cleat, no terminal to ask: host variables"
  refute_output --partial "Not passing the host variables"
  run grep -q 'SMOKE_LITERAL=1' "$DOCKER_CALLS"
  assert_success
  run grep -q 'smoke-host-value' "$DOCKER_CALLS"
  assert_failure
}

@test "smoke: cleat trust approves the host variables a .cleat.env asks for" {
  unset CLEAT_TRUST_PROJECT
  mkdir -p "$TEST_TEMP/proj"
  printf 'SMOKE_R154_TRUST\n' > "$TEST_TEMP/proj/.cleat.env"
  run cleat_bin trust --yes "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Approved host variables: SMOKE_R154_TRUST"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat start with gh cap mounts ~/.config/gh" {
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.config/gh"
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
gh
EOF
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -qF ".config/gh:/home/coder/.config/gh" "$DOCKER_CALLS" || {
    echo "gh config mount missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat start with docker cap mounts socket and host path" {
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
docker
EOF
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  # The engine-aware cap binds the REAL socket and guards on it being live.
  # Provide a real live host socket via DOCKER_HOST so this passes
  # deterministically even on a runner without Docker (macOS CI has no
  # /var/run/docker.sock, so the guard would correctly skip the mount there).
  local fake_sock="$TEST_TEMP/docker.sock"
  python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$fake_sock"
  export DOCKER_HOST="unix://$fake_sock"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  # Assert the DEST is bound (a socket is mounted). Source differs by daemon
  # location: host-local (Linux) binds $fake_sock; a VM-backed daemon (macOS
  # runner) binds the in-VM /var/run/docker.sock. Both end at :/var/run/docker.sock.
  grep -qF ":/var/run/docker.sock" "$DOCKER_CALLS" || {
    echo "docker socket mount missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
  grep -qF "$TEST_TEMP/project:$TEST_TEMP/project" "$DOCKER_CALLS" || {
    echo "host-path identity mount missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
  grep -qF "CLEAT_HOST_PROJECT=$TEST_TEMP/project" "$DOCKER_CALLS" || {
    echo "CLEAT_HOST_PROJECT env missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat --cap hooks start runs a host hook through a live bridge" {
  # The bridge is spawned in exec_claude, AFTER cmd_run has returned, and it was
  # handed cmd_run's `local _workspace`. Under the real binary's set -u the
  # backgrounded spawn died on "unbound variable" before its log redirect, so the
  # hooks cap forwarded nothing in every session while the sourced tests (strict
  # mode stripped) stayed green. Proven end to end: the docker stub plays the
  # box and appends Stop events until the user's host hook has run.
  command -v jq >/dev/null 2>&1 || skip "the bridge needs jq on the host"
  mkdir -p "$TEST_TEMP/project/sub/src"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  local got="$TEST_TEMP/hook_stdin"
  cat > "$HOME/.claude/settings.json" << EOF
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"{ pwd -P; cat; } > $got.part && mv $got.part $got"}]}]}}
EOF
  # Only the claude launch is intercepted. The bound keeps a dead bridge a
  # failed assertion after ~15s, never a hung file.
  local stub="$TEST_TEMP/hookstub"
  mkdir -p "$stub"
  cat > "$stub/docker" << EOF
#!/usr/bin/env bash
case " \$* " in
  *" exec "*" runuser "*)
    i=0
    while [ ! -s "$got" ] && [ "\$i" -lt 60 ]; do
      for d in "$XDG_CONFIG_HOME"/cleat/run/*/hooks; do
        [ -d "\$d" ] && printf '%s\n' '{"hook_event_name":"Stop","cwd":"/workspace/sub","tool_input":{"path":"src"}}' >> "\$d/events.jsonl"
      done
      sleep 0.25
      i=\$((i + 1))
    done
    ;;
esac
exec "$MOCK_BIN/docker" "\$@"
EOF
  chmod +x "$stub/docker"

  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env PATH="$stub:$MOCK_BIN:$PATH" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 \
    "$CLI" --cap hooks start
  refute_output --partial "unbound variable"
  refute_output --partial "jq is not installed"
  [ -s "$got" ] || { echo "the host hook never ran, so the bridge was not alive"; echo "$output"; return 1; }
  # A session that runs a host hook says so, on the real start path (H4).
  assert_output --partial "Host hooks enabled. The box chooses when they run"
  # A plain box translates /workspace/sub to the project's own sub folder, keeps
  # the relative path it judged from there, and runs the hook in that folder.
  run cat "$got"
  assert_line --index 0 "$(cd -P "$TEST_TEMP/project/sub" && pwd -P)"
  assert_output --partial "\"cwd\":\"$TEST_TEMP/project/sub\""
  assert_output --partial '"path":"src"'
}

@test "smoke: a hooks session reports this box's dropped event and logs the one that ran" {
  # The per-box drop report, the bounded spool read and the run log all run on
  # the real start path, where set -u applies and the sourced suites cannot see
  # an unbound name. The stub box appends one event naming a host path outside
  # the workspace beside each Stop event, until the user's host hook has run.
  command -v jq >/dev/null 2>&1 || skip "the bridge needs jq on the host"
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  local got="$TEST_TEMP/hook_stdin"
  cat > "$HOME/.claude/settings.json" << EOF
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"cat > $got.part && mv $got.part $got"}]}]}}
EOF
  local stub="$TEST_TEMP/hookstub"
  mkdir -p "$stub"
  cat > "$stub/docker" << EOF
#!/usr/bin/env bash
case " \$* " in
  *" exec "*" runuser "*)
    i=0
    while [ ! -s "$got" ] && [ "\$i" -lt 60 ]; do
      for d in "$XDG_CONFIG_HOME"/cleat/run/*/hooks; do
        [ -d "\$d" ] && printf '%s\n%s\n' '{"hook_event_name":"Stop","cwd":"/etc"}' \
          '{"hook_event_name":"Stop","cwd":"/workspace"}' >> "\$d/events.jsonl"
      done
      sleep 0.25
      i=\$((i + 1))
    done
    ;;
esac
exec "$MOCK_BIN/docker" "\$@"
EOF
  chmod +x "$stub/docker"

  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env PATH="$stub:$MOCK_BIN:$PATH" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 \
    "$CLI" --cap hooks start
  refute_output --partial "unbound variable"
  [ -s "$got" ] || { echo "the host hook never ran, so the bridge was not alive"; echo "$output"; return 1; }
  assert_output --partial "hook event"
  assert_output --partial "could not map to its own files"
  run grep -c "RAN-EVENT" "$XDG_CONFIG_HOME/cleat/state/hook-runs.log"
  assert_success
}

@test "smoke: a host hook still runs through a live bridge on a host with no timeout, gtimeout or perl" {
  # The hook is bounded through an argv prefix, and with none of the three the
  # prefix is an EMPTY array. bash 3.2 under set -u calls an empty "${a[@]}"
  # unbound, which would kill the bridge's hook run on exactly the host the
  # fallback exists for, while the sourced suites (strict mode stripped) stayed
  # green. The PATH here is the test's own with those three taken out.
  command -v jq >/dev/null 2>&1 || skip "the bridge needs jq on the host"
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  local farm="$TEST_TEMP/nobound" d
  mkdir -p "$farm"
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] && [ "$d" != "$MOCK_BIN" ] || continue
    ln -s "$d"/* "$farm"/ 2>/dev/null || true
  done < <(printf '%s\n' "$PATH" | tr ':' '\n')
  rm -f "$farm/timeout" "$farm/gtimeout" "$farm/perl"
  local got="$TEST_TEMP/hook_stdin"
  cat > "$HOME/.claude/settings.json" << EOF
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"cat > $got.part && mv $got.part $got"}]}]}}
EOF
  local stub="$TEST_TEMP/hookstub"
  mkdir -p "$stub"
  cat > "$stub/docker" << EOF
#!/usr/bin/env bash
case " \$* " in
  *" exec "*" runuser "*)
    i=0
    while [ ! -s "$got" ] && [ "\$i" -lt 60 ]; do
      for d in "$XDG_CONFIG_HOME"/cleat/run/*/hooks; do
        [ -d "\$d" ] && printf '%s\n' '{"hook_event_name":"Stop","cwd":"/workspace"}' >> "\$d/events.jsonl"
      done
      sleep 0.25
      i=\$((i + 1))
    done
    ;;
esac
exec "$MOCK_BIN/docker" "\$@"
EOF
  chmod +x "$stub/docker"

  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env PATH="$stub:$MOCK_BIN:$farm" HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 \
    "$CLI" --cap hooks start
  refute_output --partial "unbound variable"
  [ -s "$got" ] || { echo "the host hook never ran, so the bridge was not alive"; echo "$output"; return 1; }
  run cat "$got"
  assert_output --partial '"hook_event_name":"Stop"'
}

@test "smoke: cleat start names a non-default browser bridge mode under strict mode" {
  # B7: the launch summary names the bridge mode when it is not auto. The row
  # reads CLEAT_BROWSER_BRIDGE on the real start path, where set -u applies.
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$TEST_TEMP/project"
  export CLEAT_BROWSER_BRIDGE=always
  run cleat_bin_timeout 5 start
  unset CLEAT_BROWSER_BRIDGE
  refute_output --partial "unbound variable"
  assert_output --partial "Browser:"
  assert_output --partial "destination check off"
}

# ── Config drift and version label ──────────────────────────────────────────

# ── Session isolation ──────────────────────────────────────────────────────

@test "smoke: cleat start mounts per-project session overlay" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  local _bn _h project_key
  _bn="$(basename "$TEST_TEMP/project" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  _h="$(echo -n "$TEST_TEMP/project" | _md5 | head -c 8)"
  project_key="${_bn}-${_h}"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -q "projects/-workspace" "$DOCKER_CALLS" || {
    echo "Session overlay mount missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
  # Use -F for literal match (project_key starts with - which grep reads as a flag)
  grep -qF -- "${project_key}:/home/coder/.claude/projects/-workspace" "$DOCKER_CALLS" || {
    echo "Session overlay source doesn't match project key"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat start mounts per-project history overlay" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  local _bn _h project_key
  _bn="$(basename "$TEST_TEMP/project" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  _h="$(echo -n "$TEST_TEMP/project" | _md5 | head -c 8)"
  project_key="${_bn}-${_h}"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -qF -- "history.jsonl:/home/coder/.claude/history.jsonl" "$DOCKER_CALLS" || {
    echo "History overlay mount missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
  # The source is the host-only store, keyed by the project, never a name
  # inside the session dir the box mounts read-write.
  grep -qF -- "$CLEAT_CONFIG_DIR/history/${project_key}/history.jsonl:/home/coder/.claude/history.jsonl" "$DOCKER_CALLS" || {
    echo "History overlay source is not the project's host-only store"
    cat "$DOCKER_CALLS"
    return 1
  }
  [ -f "$CLEAT_CONFIG_DIR/history/${project_key}/history.jsonl" ] || {
    echo "The history store was not created"
    return 1
  }
}

@test "smoke: cleat start recreates a box whose history bind is in its session dir" {
  mkdir -p "$TEST_TEMP/project"
  local cname _bn _h project_key s
  cname="$(_compute_cname "$TEST_TEMP/project")"
  _bn="$(basename "$TEST_TEMP/project" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]/-/g')"
  _h="$(echo -n "$TEST_TEMP/project" | _md5 | head -c 8)"
  project_key="${_bn}-${_h}"
  s="$HOME/.claude/projects/$project_key"
  mkdir -p "$s" "$CLEAT_CONFIG_DIR/run/$cname/settings"
  echo '{}' > "$CLEAT_CONFIG_DIR/run/$cname/settings/settings.json"
  printf '{"display":"old-line"}\n' > "$s/history.jsonl"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf 'H%s\nS%s\n' "$s/history.jsonl" "$s" > "$DOCKER_MOCK_DIR/inspect_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  assert_output --partial "Recreating container"
  grep -qF -- "docker rm -f $cname" "$DOCKER_CALLS" || {
    echo "The legacy box was not removed"
    cat "$DOCKER_CALLS"
    return 1
  }
  grep -qF -- "$CLEAT_CONFIG_DIR/history/${project_key}/history.jsonl:/home/coder/.claude/history.jsonl" "$DOCKER_CALLS" || {
    echo "The recreated box does not mount the host-only store"
    cat "$DOCKER_CALLS"
    return 1
  }
  run cat "$CLEAT_CONFIG_DIR/history/${project_key}/history.jsonl"
  assert_output '{"display":"old-line"}'
}

# ── Config drift and version label ──────────────────────────────────────────

@test "smoke: cleat start stores config-hash label on run" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -q 'sh.cleat.config-hash=' "$DOCKER_CALLS" || {
    echo "config-hash label missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat start stores version label on run" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  grep -q 'sh.cleat.version=' "$DOCKER_CALLS" || {
    echo "version label missing from docker run"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat upgrade-claude runs installer + commit under strict mode" {
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  run cleat_bin_timeout 10 upgrade-claude latest
  [ "$status" -eq 0 ]
  grep -q 'install.sh' "$DOCKER_CALLS" || {
    echo "installer not invoked"; cat "$DOCKER_CALLS"; return 1
  }
  grep -q '^docker commit' "$DOCKER_CALLS" || {
    echo "commit not invoked"; cat "$DOCKER_CALLS"; return 1
  }
}

@test "smoke: cleat upgrade-claude rejects a bogus version under strict mode" {
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  run cleat_bin upgrade-claude not-a-version
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid version"* ]]
}

@test "smoke: on-start update check never blocks a non-interactive start" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"

  # Force the check and pretend a much newer Claude Code exists. A
  # non-interactive run (smoke output is piped, so not a TTY) must skip the
  # prompt entirely and start the container: never hang waiting on input.
  export CLEAT_FORCE_CLAUDE_CHECK=1
  export CLEAT_FAKE_REMOTE_CLAUDE=2.1.999

  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 5 start
  refute_output --partial "Update the image before starting?"
  # The container actually started: proves cmd_run got past the check rather
  # than blocking on the prompt (which would have tripped the 5s timeout).
  grep -q 'sh.cleat.version=' "$DOCKER_CALLS" || {
    echo "container never started; the update check may have blocked"
    cat "$DOCKER_CALLS"
    return 1
  }
}

@test "smoke: cleat prune exits 0 under strict mode" {
  # No prunable artifacts in the stub world, must report cleanly, not crash
  # on set -u / pipefail in the stats plumbing.
  run cleat_bin prune
  assert_success
  assert_output --partial "Nothing to prune"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

@test "smoke: cleat status survives the new arch/zombie/VM probes under strict mode" {
  run cleat_bin status
  assert_success
  assert_output --partial "Status:"
  refute_output --partial "unbound variable"
}

@test "smoke: the on-start Docker-tuned confirmation survives strict mode" {
  # The on-start sequence isn't reachable through a stubbed `cleat start`, so
  # drive _maybe_announce_docker_ready (and its per-URL marker sweep) directly in
  # a subprocess with the binary's REAL `set -euo pipefail` intact, the condition
  # macOS users run under. Catches set -e trips (e.g. _path_mtime's stat probe on
  # a vanished marker) and set -u unbound vars that the sourced unit tests, which
  # strip strict mode, can't see.
  cat > "$TEST_TEMP/ready_strict.sh" <<EOF
set -euo pipefail
source "$CLI"
_is_tty() { return 0; }
_is_docker_desktop() { return 0; }            # VM-backed engine (the noun is engine-aware)
_docker_vm_memory() { echo 17179869184; }     # 16 GiB VM
_host_total_memory() { echo 34359738368; }    # 32 GiB host → rec 16 (met)
_ONSTART_GAP_OPEN=0
_maybe_announce_docker_ready
# Native-engine reading of the same nod (small host, no VM): exercises the
# engine predicate and the headroom-floor arithmetic under real strict mode.
_is_macos() { return 1; }
_is_docker_desktop() { return 1; }
_docker_vm_memory() { echo 4294967296; }      # a 4 GB native host
_host_total_memory() { echo 4294967296; }
_maybe_announce_docker_ready
# Exercise the debounce sweep over a stale marker via the real if-condition call.
clip="\$(mktemp -d)"
mkdir -p "\$clip/.open.stale"; touch -t 200001010000 "\$clip/.open.stale"
if _browser_recently_opened "\$clip" "https://example.com/z"; then :; fi
rm -rf "\$clip"
EOF
  run bash "$TEST_TEMP/ready_strict.sh"
  assert_success
  assert_output --partial "Docker tuned for Cleat"
  assert_output --partial "4 GB RAM available to boxes"  # the native reading, no VM claim
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

@test "smoke: VM swap detection + advisory survive strict mode" {
  # The swap scrape is a grep pipeline + bash arithmetic, exactly the shape that
  # trips set -e/pipefail (a no-match grep) and set -u (unbound _DD_* seams).
  # Exercise both the empty (no-match) path and the live advisory under the
  # binary's REAL strict mode, the condition macOS users run under.
  cat > "$TEST_TEMP/swap_strict.sh" <<EOF
set -euo pipefail
source "$CLI"
_is_tty() { return 0; }
# Docker Desktop is the premise of the whole scrape: the settings file is only
# read when Desktop is the running engine, so a host that moved to OrbStack or
# Colima is not described by a file it left behind.
_is_docker_desktop() { return 0; }
_docker_vm_memory() { echo 17179869184; }     # 16 GiB VM (memory is fine)
_host_total_memory() { echo 34359738368; }    # 32 GiB host
dd="\$(mktemp -d)"
export _DD_SETTINGS_DIR="\$dd"
# 1. SwapMiB absent → the no-match grep must NOT abort (the || true guard).
printf '{ "MemoryMiB": 16384 }\n' > "\$dd/settings-store.json"
empty="\$(_docker_vm_swap_bytes)"; echo "empty=[\$empty]"
# 2. A leading-zero value must read base-10, never abort on invalid octal.
printf '{ "SwapMiB": 08 }\n' > "\$dd/settings-store.json"
octal="\$(_docker_vm_swap_bytes)"; echo "octal=[\$octal]"
# 3. No settings file at all (the common non-Docker-Desktop case) must not abort.
rm -f "\$dd/settings-store.json"
nofile="\$(_docker_vm_swap_bytes)"; echo "nofile=[\$nofile]"
# 4. Low SwapMiB → the advisory branch runs end to end.
printf '{ "SwapMiB": 1024 }\n' > "\$dd/settings-store.json"
_ONSTART_GAP_OPEN=0
_maybe_announce_docker_ready
rm -rf "\$dd"
EOF
  run bash "$TEST_TEMP/swap_strict.sh"
  assert_success
  assert_output --partial "empty=[]"
  assert_output --partial "octal=[8388608]"              # "08" read as base-10 (8 MiB), no abort
  assert_output --partial "nofile=[]"                    # no settings file, clean empty
  assert_output --partial "Swap ≥ 2 GB"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "value too great for base"     # the octal arithmetic error must not leak
}

@test "smoke: VM configured-size read + bridge policy survive strict mode" {
  # The configured-slider read is a grep pipeline + 10# arithmetic (the set -e /
  # pipefail / set -u shape), and the bridge policy helpers run on every session
  # start. Exercise them under the binary's REAL strict mode, the condition macOS
  # users run under, including the no-settings and unset-env-var paths.
  cat > "$TEST_TEMP/vmbridge_strict.sh" <<EOF
set -euo pipefail
source "$CLI"
_is_tty() { return 0; }
_is_docker_desktop() { return 0; }             # Docker Desktop (the slider read is DD by nature)
_docker_vm_memory() { echo 25125558681; }      # ~23.4 GiB MemTotal (a 24 GB slider)
_host_total_memory() { echo 68719476736; }     # 64 GiB host
dd="\$(mktemp -d)"
export _DD_SETTINGS_DIR="\$dd"
# 1. Configured slider read from settings: a 24 GB slider must display 24, not 23.
printf '{ "MemoryMiB": 24576, "SwapMiB": 4096 }\n' > "\$dd/settings-store.json"
_ONSTART_GAP_OPEN=0
_maybe_announce_docker_ready
# 2. No settings file: the resolver must fall back to MemTotal rounding, no abort.
rm -f "\$dd/settings-store.json"
fb="\$(_docker_vm_display_gb 17179869184)"; echo "fallback=[\$fb]"
# 3. Bridge policy with the env var UNSET (set -u) and on a typo.
unset CLEAT_BROWSER_BRIDGE
echo "mode=[\$(_browser_bridge_mode)]"
if _browser_should_open auto 1 0 1; then echo "plain=open"; else echo "plain=defer"; fi
if _browser_should_open auto 1 1 1; then echo "auth=open"; else echo "auth=defer"; fi
# 3b. The destination gate itself, under strict mode: _bridge_url_host runs a
#     tr pipeline and _bridge_origin_allowed reads a here-doc in a while loop,
#     both of which are the pipefail / set -u shape.
if _bridge_dest_allowed "https://claude.ai/oauth/authorize"; then echo "listed=open"; else echo "listed=deny"; fi
if _bridge_dest_allowed "https://evil.example.com/x"; then echo "unlisted=open"; else echo "unlisted=deny"; fi
echo "origins=[$(_bridge_origins_effective | grep -c .)]"
# 4. Auth classification under strict mode: the code-paste login URL (no
#    loopback callback) is auth; a plain link is not; neither aborts set -e.
if _is_auth_url "https://claude.ai/oauth/authorize?code=true&redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Fcb"; then echo "codepaste=auth"; else echo "codepaste=plain"; fi
if _is_auth_url "https://example.com/docs"; then echo "docs=auth"; else echo "docs=plain"; fi
rm -rf "\$dd"
EOF
  run bash "$TEST_TEMP/vmbridge_strict.sh"
  assert_success
  assert_output --partial "24 GB VM"                     # configured slider drives the display
  refute_output --partial "23 GB VM"
  assert_output --partial "fallback=[16]"                # MemTotal rounding when settings are gone
  assert_output --partial "mode=[auto]"                  # unset env var defaults to auto, no unbound-var
  assert_output --partial "plain=defer"                  # no duplicate tab on an interactive terminal
  assert_output --partial "auth=open"                    # login URLs still open
  assert_output --partial "codepaste=auth"               # code-paste login URL counts as auth
  assert_output --partial "listed=open"                  # the destination gate allows a shipped origin
  assert_output --partial "unlisted=deny"                # and refuses one the box chose
  assert_output --partial "docs=plain"                   # plain links still defer
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

@test "smoke: the Docker-config gate survives strict mode and never hangs" {
  # The gate holds an interactive launch on a `read`; that read (and its `|| true`
  # fail-open) is exactly the shape that trips set -e on EOF, and the whole
  # function runs bare in main's dispatch under real `set -euo pipefail`. Drive it
  # directly (a stubbed `cleat start` can't reach the on-start sequence), armed and
  # with _is_interactive forced true, feeding EOF via </dev/null: it must print the
  # banner, fall through the read, and exit 0 without hanging or aborting. Also
  # prove the escape hatch and the non-interactive path stay silent under strict mode.
  cat > "$TEST_TEMP/gate_strict.sh" <<EOF
set -euo pipefail
source "$CLI"
_is_interactive() { return 0; }
# Force non-WSL: the gate early-returns on a real WSL kernel (bin/cleat ~9666),
# and the Windows/WSL2 CI leg sources this under one, which would suppress the
# banner this test asserts.
_is_wsl() { return 1; }
_DOCKER_GATE_PENDING=1
_DOCKER_GATE_SUMMARY="Docker VM memory is 8 GB (aim for 16 GB)."
# 1. Armed + interactive + EOF stdin: banner prints, read fails open, rc 0.
_maybe_gate_on_docker_config </dev/null
echo "after-block=[\$?]"
# 2. Escape hatch: silent, no hold.
CLEAT_NO_DOCKER_GATE=1 _maybe_gate_on_docker_config </dev/null && echo "hatch=ok"
# 3. Non-interactive: silent even when armed.
_is_interactive() { return 1; }
_maybe_gate_on_docker_config </dev/null && echo "noninteractive=ok"
EOF
  run bash "$TEST_TEMP/gate_strict.sh"
  assert_success
  assert_output --partial "Docker is not tuned for Cleat"
  assert_output --partial "after-block=[0]"
  assert_output --partial "hatch=ok"
  assert_output --partial "noninteractive=ok"
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
}

# ── [setup] provisioning (concept/16) ───────────────────────────────────────

@test "smoke: cleat setup reports no [setup] section" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cd "$TEST_TEMP/proj"
  run cleat_bin setup
  assert_success
  assert_output --partial "No [setup] section"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat setup --show previews an approved payload" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\necho hello-from-setup\n' > "$TEST_TEMP/proj/.cleat"
  run cleat_bin trust --yes "$TEST_TEMP/proj"
  assert_success
  cd "$TEST_TEMP/proj"
  run cleat_bin setup --show
  assert_success
  assert_output --partial "Source:"
  assert_output --partial "Hash:"
  assert_output --partial "Trust:"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat setup refuses an unapproved payload non-interactively" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\necho hello-from-setup\n' > "$TEST_TEMP/proj/.cleat"
  unset CLEAT_TRUST_SETUP
  local cname
  cname="$(_compute_cname "$TEST_TEMP/proj")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  cd "$TEST_TEMP/proj"
  run cleat_bin setup
  assert_failure
  assert_output --partial "not approved"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat help lists the setup verb" {
  run cleat_bin help
  assert_success
  assert_output --partial "Run this project's [setup] provisioning now"
  refute_output --partial "unbound variable"
}

@test "smoke: --fork is accepted and does not crash the real binary" {
  # Strict-mode coverage for the flag path: _FORK_REQUESTED is read in cmd_run
  # under set -euo pipefail, and an unbound-variable slip there would only show
  # up as a subprocess failure, never in a sourced test.
  run cleat_bin --fork --help
  assert_success
  assert_output --partial "cleat"
}

@test "smoke: --fork on a directory under the forks dir refuses cleanly" {
  run cleat_bin run --fork nonexistent-box-name-that-is-fine
  # Either it refuses for a real reason or it fails on docker being stubbed
  # out, but it must never emit a bash trace or an unbound-variable error.
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
}

@test "smoke: cleat fork with no copies exits 0" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork
  assert_success
  assert_output --partial "No fork workspaces"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork list survives strict mode with a copy present" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  mkdir -p "$CLEAT_CONFIG_DIR/forks/cleat-smoke-11112222-main"
  run cleat_bin fork list
  assert_success
  assert_output --partial "cleat-smoke-11112222-main"
  assert_output --partial "apparent"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork prune with nothing to do exits 0" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork prune
  assert_success
  assert_output --partial "Nothing to prune"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork path with no copy exits 1 and prints nothing on stdout" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork path main
  assert_failure
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork rejects an unknown subcommand with exit 1" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork definitely-not-a-subcommand
  assert_failure
  assert_output --partial "Unknown subcommand"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork --help exits 0" {
  run cleat_bin fork --help
  assert_success
  assert_output --partial "cleat fork prune"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork run creates a fork box under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run
  assert_success
  assert_output --partial "Workspace copied"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork run rejects an invalid box name with exit 1" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run "Bad Name"
  assert_failure
  assert_output --partial "Invalid box name"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork run rejects a stray second positional with exit 1" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run feat-a extra
  assert_failure
  assert_output --partial "Unexpected argument"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat fork run then cleat fork list shows the copy" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run feat-a
  assert_success
  run cleat_bin fork list
  assert_success
  assert_output --partial "feat-a"
  refute_output --partial "unbound variable"
}

@test "smoke: fork refresh pauses a running box on the same folder under strict mode" {
  # The copy runs over the live tree, so every running box that can write it is
  # paused around the copy and resumed after. That is two new docker pipelines
  # on this path, which only the real binary runs under set -euo pipefail.
  mkdir -p "$TEST_TEMP/project/src"
  echo code > "$TEST_TEMP/project/src/app.js"
  cd "$TEST_TEMP/project"
  local main_cname
  main_cname="$(_compute_cname "$TEST_TEMP/project")"
  mkdir -p "$CLEAT_CONFIG_DIR/forks/${main_cname}-feat-a"
  printf '%s\n' "$main_cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$TEST_TEMP/project" > "$DOCKER_MOCK_DIR/inspect_output"
  run cleat_bin fork refresh feat-a <<< "y"
  assert_success
  assert_output --partial "Workspace copied"
  assert_output --partial "Paused for the copy and resumed"
  refute_output --partial "unbound variable"
  run grep -nE "^docker (pause|unpause) " "$DOCKER_CALLS"
  assert_output --regexp "^[0-9]+:docker pause ${main_cname}
[0-9]+:docker unpause ${main_cname}\$"
  [ -f "$CLEAT_CONFIG_DIR/forks/${main_cname}-feat-a/src/app.js" ]
}

@test "smoke: cleat fork path output is capturable, no trailing escapes" {
  # THE bug this subcommand exists to avoid, and it only shows through a real
  # subprocess. `tput cnorm` writes its escape to STDOUT whether or not stdout
  # is a terminal, so every command ended with a cursor-restore sequence.
  # Invisible to a human, fatal to `cd "$(cleat fork path feat-a)"`: the
  # captured value was the path, a newline, then \033[?12l\033[?25h, and cd
  # failed with "no such file or directory". Host run, 2026-07-31.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run
  assert_success
  local out
  # A terminal is named for tput on purpose. With none (CI, a container) tput
  # prints nothing, so a cursor sequence written off a terminal would not
  # show here at all.
  out="$(TERM=xterm cleat_bin fork path 2>/dev/null)"
  case "$out" in
    *$'\033'*) echo "escape on stdout:"; printf '%s' "$out" | od -c | tail -4; return 1 ;;
  esac
  [ -d "$out" ] || { echo "captured value is not a directory: [$out]"; return 1; }
  ( cd "$out" ) || { echo "cd into the captured path failed"; return 1; }
}

@test "smoke: no cursor escapes reach stdout when it is not a terminal" {
  # Same defect, wider surface: any scriptable output would have been corrupted.
  # Narrowed to the CURSOR sequences on purpose; colour codes on stdout are a
  # separate question and are not what broke command substitution.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  local out
  # A terminal is named for tput, as in the test above.
  out="$(TERM=xterm cleat_bin fork list 2>/dev/null)"
  case "$out" in
    *$'\033'"[?25h"*|*$'\033'"[?12l"*|*$'\033'"[?25l"*)
      echo "cursor escape on stdout:"; printf '%s' "$out" | od -c | tail -4; return 1 ;;
  esac
}

@test "smoke: cleat fork run gets the session preflights, like start --fork" {
  # `cleat fork start|run` was dispatched without the preflight block that
  # every other session verb gets, so with the daemon down it skipped Docker
  # autostart and died on a raw daemon error while `cleat start --fork` from
  # the same shell brought Docker up. The two are documented as the same
  # command. Asserted through the real binary because it is a main() dispatch
  # question, not a cmd_fork one.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork run feat-a
  assert_success
  refute_output --partial "unbound variable"
}

@test "smoke: a read-only fork subcommand still never boots the daemon" {
  # The other half: stop/status/nuke and the read-only fork verbs must not
  # start a VM. If `fork path` ever runs _ensure_daemon, this catches it.
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin fork path feat-a
  assert_failure
  refute_output --partial "Starting Docker"
  refute_output --partial "unbound variable"
}

# Run `cleat <verb>` against a running stub box whose interactive exec does what
# a login inside the box does: it hands the watcher an authorize URL at an
# unlisted origin, then returns once the watcher has refused it. A wrapper
# ahead of the stub in PATH, because cleat_bin puts the stub first. The binary
# runs under its own set -euo pipefail, which is what a sourced test cannot see.
_smoke_refused_open() {
  local verb="$1"
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/wrap"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  local clip="$XDG_CONFIG_HOME/cleat/run/$cname/clip"
  # The watcher logs to the host-only bridge dir beside the clip dir.
  local blog="$XDG_CONFIG_HOME/cleat/run/$cname/bridge/proxy-log"
  cat > "$TEST_TEMP/wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    printf '%s' 'https://auth.example.com/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback' > "$clip/.browser-open"
    i=0
    while [ "\$i" -lt 100 ]; do
      grep -q 'BLOCKED-ORIGIN origin=auth.example.com' "$blog" 2>/dev/null && break
      sleep 0.1
      i=\$((i + 1))
    done ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TEMP/wrap/xdg-open"
  chmod +x "$TEST_TEMP/wrap/docker" "$TEST_TEMP/wrap/xdg-open"
  cd "$TEST_TEMP/project"
  _portable_timeout 30 env \
    PATH="$TEST_TEMP/wrap:$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE=0 \
    "$CLI" "$verb"
}

@test "smoke: cleat shell reports a refused browser open under strict mode" {
  run _smoke_refused_open shell
  assert_success
  assert_output --partial "cleat browser allow auth.example.com"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat login reports a refused browser open under strict mode" {
  run _smoke_refused_open login
  assert_success
  assert_output --partial "cleat browser allow auth.example.com"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat shell reports a rate-capped browser open under strict mode" {
  # The box's minute ledger already holds six fresh opens, so the next URL is
  # held back by the cap and the report prints it when the shell ends. always
  # mode, so no origin check stands in front of the cap.
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/wrap"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  local clip="$XDG_CONFIG_HOME/cleat/run/$cname/clip"
  local blog="$XDG_CONFIG_HOME/cleat/run/$cname/bridge/proxy-log"
  local ledger="$XDG_CONFIG_HOME/cleat/run/$cname/clipclaim/.opens"
  cat > "$TEST_TEMP/wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    mkdir -p "\$(dirname "$ledger")"
    now=\$(date +%s); : > "$ledger"
    for k in 1 2 3 4 5 6; do echo "\$now" >> "$ledger"; done
    printf '%s' 'https://docs.example.org/capped-page' > "$clip/.browser-open"
    i=0
    while [ "\$i" -lt 100 ]; do
      grep -q 'RATE-CAPPED limit=' "$blog" 2>/dev/null && break
      sleep 0.1
      i=\$((i + 1))
    done ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TEMP/wrap/xdg-open"
  chmod +x "$TEST_TEMP/wrap/docker" "$TEST_TEMP/wrap/xdg-open"
  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env \
    PATH="$TEST_TEMP/wrap:$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE=0 \
    CLEAT_BROWSER_BRIDGE=always \
    "$CLI" shell
  assert_success
  assert_output --partial "Did not open"
  assert_output --partial "https://docs.example.org/capped-page"
  refute_output --partial "unbound variable"
}

# Recording stubs for both host openers, first on PATH, so whichever one
# _host_open_cmd picks (a Linux runner can carry an `open` too) writes its
# argument to opened.log and nothing reaches a real browser.
_smoke_record_openers() {
  local o
  for o in open xdg-open; do
    printf '#!/usr/bin/env bash\necho "$1" >> "%s"\n' "$TEST_TEMP/opened.log" > "$1/$o"
    chmod +x "$1/$o"
  done
}

@test "smoke: cleat shell keeps the browser bridge off under strict mode when clipclaim cannot be made" {
  # A regular file where the host-only claim dir goes, so it cannot be made.
  # The watcher turns the bridge off instead of claiming inside the clip mount,
  # and that branch has to hold under set -euo pipefail. always mode, so no
  # origin check stands between a claim in the mount and an open.
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/wrap"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  local rd="$XDG_CONFIG_HOME/cleat/run/$cname"
  mkdir -p "$rd/clip"
  : > "$rd/clipclaim"
  cat > "$TEST_TEMP/wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    printf '%s' 'https://x.example/no-claim-dir' > "$rd/clip/.browser-open"
    i=0
    while [ "\$i" -lt 30 ]; do
      grep -q 'browser bridge off this session' "$rd/logs/watcher.log" 2>/dev/null && break
      sleep 0.1
      i=\$((i + 1))
    done
    sleep 0.6 ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$TEST_TEMP/wrap/docker"
  _smoke_record_openers "$TEST_TEMP/wrap"
  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env \
    PATH="$TEST_TEMP/wrap:$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE=0 \
    CLEAT_BROWSER_BRIDGE=always \
    "$CLI" shell
  assert_success
  refute_output --partial "unbound variable"
  run grep -c 'browser bridge off this session' "$rd/logs/watcher.log"
  assert_output "1"
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
}

@test "smoke: a session keeps both bridges off and still ends cleanly under strict mode when clipclaim cannot be made" {
  # The session path: a fake pbcopy so the clipboard watcher runs, recording
  # openers so the browser watcher runs, and a regular file at clipclaim. Both
  # watchers turn their bridge off, readiness is never announced, and the
  # teardown still reaches the end. BSD rm -f fails on a path under a regular
  # file (ENOTDIR is not ENOENT) where GNU rm -f does not, so the rm below
  # brings every runner to the macOS behaviour.
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/wrap"
  printf '#!/bin/sh\ncat >/dev/null\n' > "$TEST_TEMP/wrap/pbcopy"
  chmod +x "$TEST_TEMP/wrap/pbcopy"
  _smoke_record_openers "$TEST_TEMP/wrap"
  local real_rm; real_rm="$(command -v rm)"
  cat > "$TEST_TEMP/wrap/rm" <<RM
#!/bin/sh
for a in "\$@"; do
  case "\$a" in -*) continue ;; esac
  p="\${a%/*}"
  if [ "\$p" != "\$a" ] && [ -e "\$p" ] && [ ! -d "\$p" ]; then
    echo "rm: \$a: Not a directory" >&2
    exit 1
  fi
done
exec "$real_rm" "\$@"
RM
  chmod +x "$TEST_TEMP/wrap/rm"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  local rd="$XDG_CONFIG_HOME/cleat/run/$cname"
  mkdir -p "$rd/clip"
  : > "$rd/clipclaim"
  cat > "$TEST_TEMP/wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    i=0
    while [ "\$i" -lt 30 ]; do
      grep -q 'clipboard bridge off this session' "$rd/logs/watcher.log" 2>/dev/null \
        && grep -q 'browser bridge off this session' "$rd/logs/watcher.log" 2>/dev/null && break
      sleep 0.1
      i=\$((i + 1))
    done ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$TEST_TEMP/wrap/docker"
  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env \
    PATH="$TEST_TEMP/wrap:$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE=0 \
    CLEAT_NO_CLIPBOARD_IMAGE=1 \
    "$CLI" start
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "Not a directory"
  run grep -c 'bridge off this session' "$rd/logs/watcher.log"
  assert_output "2"
  run grep -c '/tmp/cleat-clip/.host-ready$' "$DOCKER_CALLS"
  assert_output "0"
  run test -e "$rd/clip/.host-ready"
  assert_failure
}

@test "smoke: cleat shell claims an oversized hook spool under strict mode" {
  # The session-entry pass of the spool cap runs at statement position in the
  # real binary, so a set -e slip in it would end the shell before it opens.
  # The spool is sparse, so the 64 MiB costs no disk.
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '[caps]\nhooks\n' > "$CLEAT_CONFIG_DIR/config"
  local spool="$CLEAT_CONFIG_DIR/run/$cname/hooks/events.jsonl"
  mkdir -p "${spool%/*}"
  dd if=/dev/zero of="$spool" bs=1 count=0 seek=67108864 2>/dev/null
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 20 shell
  assert_success
  assert_output --partial "Discarded"
  refute_output --partial "unbound variable"
  run test -e "$spool"
  assert_failure
}

@test "smoke: a hooks box with no spool yet prints no shell error at session entry" {
  # A box that has not forwarded an event has no spool. The entry pass sizes
  # it without opening it, so nothing reaches the terminal.
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '[caps]\nhooks\n' > "$CLEAT_CONFIG_DIR/config"
  mkdir -p "$CLEAT_CONFIG_DIR/run/$cname/hooks"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 20 shell
  assert_success
  refute_output --partial "No such file"
  refute_output --partial "unbound variable"
}

@test "smoke: cleat claude reports a rate-capped image paste under strict mode" {
  # A refused image request leaves one line in the host-only watcher log. The
  # session-end reader counts this session's lines under strict mode.
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/wrap"
  local cname; cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  local wlog="$CLEAT_CONFIG_DIR/run/$cname/logs/watcher.log"
  cat > "$TEST_TEMP/wrap/docker" <<WRAP
#!/usr/bin/env bash
case "\$*" in
  "exec -it "*)
    mkdir -p "\$(dirname "$wlog")"
    echo "[clipimg-watcher 12:00:00] IMAGE-RATE-CAPPED limit=12/min" >> "$wlog" ;;
esac
exec "$MOCK_BIN/docker" "\$@"
WRAP
  chmod +x "$TEST_TEMP/wrap/docker"
  cd "$TEST_TEMP/project"
  run _portable_timeout 30 env \
    PATH="$TEST_TEMP/wrap:$MOCK_BIN:$PATH" \
    HOME="$HOME" \
    XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" \
    DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE=0 \
    "$CLI" claude
  refute_output --partial "unbound variable"
  assert_output --partial "Did not paste"
  assert_output --partial "12 a minute"
}

@test "smoke: cleat browser origins lists a loopback entry as ignored under strict mode" {
  CLEAT_BROWSER_ORIGINS="localhost auth.example.com" run cleat_bin_timeout 10 browser origins
  assert_success
  assert_output --partial "Ignored"
  assert_output --partial "    auth.example.com"
}

@test "smoke: cleat login with no container runs the real binary without a strict-mode crash" {
  # House rule 13: every subcommand gets a smoke test. login was the one verb
  # with none, and it is the verb that drives the browser bridge and the
  # callback proxy, so a set -u slip here strands a login on a real host.
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/images_output"
  run cleat_bin_timeout 10 login
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  refute_output --partial "syntax error"
}

@test "smoke: every docker call of a session verb and of cleat login goes without Docker Desktop's hint" {
  # The user's own shell asks for the hint. cleat turns it off for itself.
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  export DOCKER_CLI_HINTS=true
  export DOCKER_STUB_HINTS_LOG="$TEST_TEMP/hints.log"
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  run grep -c $'^false\trun$' "$DOCKER_STUB_HINTS_LOG"
  assert_success
  run grep -vc $'^false\t' "$DOCKER_STUB_HINTS_LOG"
  assert_output "0"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  : > "$DOCKER_STUB_HINTS_LOG"
  run cleat_bin_timeout 10 login
  refute_output --partial "unbound variable"
  run grep -c $'^false\texec$' "$DOCKER_STUB_HINTS_LOG"
  assert_success
  run grep -vc $'^false\t' "$DOCKER_STUB_HINTS_LOG"
  assert_output "0"
}

@test "smoke: cleat login on a pinned box harvests the new login under strict mode" {
  # The pin read, the store override, the staging, the exec and the harvest all
  # run under set -euo pipefail here. Store and staged share a refreshToken (the
  # same grant, refreshed), so the harvest never reaches the network.
  mkdir -p "$TEST_TEMP/project"
  local cname now_ms
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '%s\n' "/home/coder/.cleat-auth" > "$DOCKER_MOCK_DIR/inspect_output"
  now_ms=$(( $(date +%s) * 1000 ))
  mkdir -p "$CLEAT_CONFIG_DIR/box-accounts" "$CLEAT_CONFIG_DIR/accounts/work" \
    "$CLEAT_CONFIG_DIR/run/$cname/auth"
  printf 'work\n' > "$CLEAT_CONFIG_DIR/box-accounts/$cname"
  printf '{"claudeAiOauth":{"accessToken":"a-old","refreshToken":"r-same","expiresAt":%s,"subscriptionType":"max"}}\n' \
    "$(( now_ms + 3600000 ))" > "$CLEAT_CONFIG_DIR/accounts/work/.credentials.json"
  # What `claude auth login` leaves in the relocated store: a newer credential.
  printf '{"claudeAiOauth":{"accessToken":"a-new","refreshToken":"r-same","expiresAt":%s,"subscriptionType":"max"}}\n' \
    "$(( now_ms + 28800000 ))" > "$CLEAT_CONFIG_DIR/run/$cname/auth/.credentials.json"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 20 login
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Auth saved to account"
  run grep -c "a-new" "$CLEAT_CONFIG_DIR/accounts/work/.credentials.json"
  assert_output "1"
}

@test "smoke: cleat resume names a saved conversation and its 1M model under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  local cname key sdir id="11111111-1111-4111-8111-111111111111"
  cname="$(_compute_cname "$TEST_TEMP/project")"
  key="${cname#cleat-}"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  sdir="$HOME/.claude/projects/$key"
  mkdir -p "$sdir"
  printf '%s\n' \
    '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"hi"},"entrypoint":"cli","sessionId":"'"$id"'"}' \
    '{"parentUuid":"u1","isSidechain":false,"message":{"id":"m1","type":"message","role":"assistant","model":"claude-opus-5","content":[]},"type":"assistant","sessionId":"'"$id"'"}' \
    '{"type":"cost-state","sessionId":"'"$id"'","modelUsage":{"claude-opus-5[1m]":{"inputTokens":12}}}' > "$sdir/$id.jsonl"

  run cleat_bin_timeout 10 resume
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  run grep -F -- "--resume $id --model claude-opus-5[1m]" "$DOCKER_CALLS"
  assert_success
}

# Resolve a project the way the CLI does and print "CNAME<TAB>SDIR". Sources a
# strict-mode-stripped copy in a subshell (main() is guarded behind a
# BASH_SOURCE check, so sourcing runs no command).
_smoke_resolve() {
  local proj="$1"
  sed 's/^set -euo pipefail$/ /' "$CLI" > "$TEST_TEMP/cli-src.sh"
  env HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" bash -c '
    cd "$3" || exit 1
    source "$1" >/dev/null 2>&1 || true
    p="$(resolve_project "")"
    printf "%s\t%s" "$(container_name_for "$p" main)" "$(_sessions_key_dir "$p" main)"
  ' _ "$TEST_TEMP/cli-src.sh" "$proj" "$proj"
}

@test "smoke: cleat relaunches once on a ready switch ticket under strict mode" {
  # The relaunch loop, on the REAL binary under set -euo pipefail and a pty (so
  # the session is interactive and relaunchable). The exec fixture returns 143
  # with a ready ticket the first time and 0 the second, so the loop reopens
  # once. See concept/44 5.6.
  command -v script >/dev/null 2>&1 || skip "no script(1) for a pty (handover 9.2)"
  script -qec true /dev/null >/dev/null 2>&1 || skip "script(1) -qec form unavailable"

  mkdir -p "$TEST_TEMP/project"
  local cname sdir sid resolved
  sid="d7b73579-1111-2222-3333-444455556666"
  resolved="$(_smoke_resolve "$TEST_TEMP/project")"
  cname="${resolved%%$'\t'*}"; sdir="${resolved#*$'\t'}"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$sdir"
  printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$sdir/$sid.jsonl"

  local rundir="$XDG_CONFIG_HOME/cleat/run/$cname"
  mkdir -p "$rundir"
  # The release news was seen three times: its first showing would wait for
  # a key on this pty, which nobody types here.
  mkdir -p "$XDG_CONFIG_HOME/cleat/state"
  printf '%s 3\n' "$(sed -n 's/^RELEASE_HIGHLIGHT_NEWS_ID="\(.*\)"$/\1/p' "$CLI")" > "$XDG_CONFIG_HOME/cleat/state/last_seen_version"
  cat > "$TEST_TEMP/exec.sh" <<SH
#!/usr/bin/env bash
flat="\$(printf '%s ' "\$@" | tr '\n' ' ')"
case "\$flat" in *clip-daemon*) : ;; *) exit 0 ;; esac
n=\$(cat "$TEST_TEMP/n" 2>/dev/null || echo 0); n=\$((n+1)); printf '%s' "\$n" > "$TEST_TEMP/n"
id=""; for a in "\$@"; do case "\$a" in CLEAT_EXEC_ID=*) id="\${a#CLEAT_EXEC_ID=}";; esac; done
if [ "\$n" -eq 1 ] && [ -n "\$id" ]; then
  { printf 'v=1\n'; printf 'state=ready\n'; printf 'by=%s\n' "\$PPID"; printf 'at=%s\n' "\$(date +%s)"; printf 'sid=%s\n' "$sid"; printf 'to=default\n'; } > "$rundir/.handoff.\$id"
  exit 143
fi
exit 0
SH
  chmod +x "$TEST_TEMP/exec.sh"

  local cmd
  cmd="cd '$TEST_TEMP/project' && env PATH='$MOCK_BIN:$PATH' HOME='$HOME' XDG_CONFIG_HOME='$XDG_CONFIG_HOME' DOCKER_CALLS='$DOCKER_CALLS' DOCKER_MOCK_DIR='$DOCKER_MOCK_DIR' DOCKER_STUB_EXEC_SCRIPT='$TEST_TEMP/exec.sh' CLEAT_TRUST_PROJECT=1 '$CLI' claude"
  run script -qec "$cmd" /dev/null
  refute_output --partial "unbound variable"
  refute_output --partial "syntax error"
  # The reopen is transparent, so the real binary prints no dialog hint.
  refute_output --partial "answer that before you type continue"
  # Two session execs: the original and the reopen.
  run grep -c "docker exec -it" "$DOCKER_CALLS"
  assert_output "2"
  # The reopen carries the resume id exactly once.
  run grep -c -- "--resume $sid" "$DOCKER_CALLS"
  assert_output "1"
  # Both dialog thresholds ride on the reopen and on nothing else.
  run grep -c -- "CLAUDE_CODE_RESUME_THRESHOLD_MINUTES=" "$DOCKER_CALLS"
  assert_output "1"
  run grep -c -- "CLAUDE_CODE_RESUME_TOKEN_THRESHOLD=" "$DOCKER_CALLS"
  assert_output "1"
  # And that one exec is the reopen: the variable is recorded after the second
  # session exec starts (the stub writes each call across several lines).
  local second var
  second="$(grep -n "docker exec -it" "$DOCKER_CALLS" | sed -n '2p' | cut -d: -f1)"
  var="$(grep -n -- "CLAUDE_CODE_RESUME_THRESHOLD_MINUTES=" "$DOCKER_CALLS" | head -1 | cut -d: -f1)"
  run test "${var:-0}" -ge "${second:-999999}"
  assert_success
}

# ── cleat egress (stage two: writes and reads a policy, enforces nothing) ────

@test "smoke: a start from another config directory refuses a stopped caged box and removes nothing" {
  # FO-03. The box carries the egress label, and this shell's config directory
  # holds no policy and rendered nothing for it. The start used to take the
  # host-paths-changed recreate, unprompted, and bring the box back uncaged.
  local project="$TEST_TEMP/project" cn
  mkdir -p "$project" "$TEST_TEMP/otherxdg"
  cn="$(_compute_cname "$project")"
  printf '%s\n' "$cn" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf 'LABEL=v1:0123456789abcdef\n' > "$DOCKER_MOCK_DIR/inspect_output"
  cd "$project"
  XDG_CONFIG_HOME="$TEST_TEMP/otherxdg" run cleat_bin_timeout 30 start < /dev/null
  assert_failure
  assert_output --partial "it was caged from another config directory."
  refute_output --partial "Recreating container"
  run grep -cE "^docker (rm|run) " "$DOCKER_CALLS"
  assert_output "0"
}

@test "smoke: a start refuses a near-miss of the egress header and asks Docker for no box" {
  # FO-07. The file reads fine and resolved to off: the box came up uncaged.
  local project="$TEST_TEMP/project"
  mkdir -p "$project" "$XDG_CONFIG_HOME/cleat"
  printf '[Egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  cd "$project"
  run cleat_bin_timeout 30 start < /dev/null
  assert_failure
  assert_output --partial "looks like the [egress] header and is not one cleat reads:"
  assert_output --partial "[Egress]"
  run grep -cE "^docker (run|exec) " "$DOCKER_CALLS"
  assert_output "0"
}

@test "smoke: cleat egress with no arguments does not hang on a non-TTY" {
  run cleat_bin_timeout 20 egress < /dev/null
  assert_success
  assert_output --partial "Egress control is off for this box"
  assert_output --partial "needs a terminal"
}

@test "smoke: the egress editor walks every row under strict mode" {
  # The editor's keys and frames run no subshell, so strict mode reaches all of
  # them: an empty array under set -u on bash 3.2, a failed test at the end of
  # a function under set -e. Source the real binary under set -euo pipefail
  # and, in both editors, key every row by its index, every host of every
  # pack, every ring value into a review and every prompt at end of input,
  # then the full loop and the typed picker.
  mkdir -p "$XDG_CONFIG_HOME/cleat" "$TEST_TEMP/project"
  printf '[egress]\nmode = strict\npack = npm\nallow = docs.rs\ndeny = api.github.com\n' > "$XDG_CONFIG_HOME/cleat/config"
  cd "$TEST_TEMP/project"
  run env HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" CLI="$CLI" PATH="$MOCK_BIN:$PATH" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    bash -euo pipefail -c '
      source "$CLI"
      _term_rows() { echo 30; }
      _term_cols() { echo 100; }
      walked=0
      for box in "" main; do
        _egress_editor_load "$box"
        _egress_measure
        n="${#_EGR[@]}"
        i=0
        while [ "$i" -lt "$n" ]; do
          for k in SPACE SPACE RIGHT LEFT OTHER DOWN UP; do
            _EG_SCREEN=list
            [ "$i" -lt "${#_EGR[@]}" ] && _EG_CUR="$i"
            _UI_KEY="$k"
            _egress_tui_key
            _egress_measure || true
            _egress_frame_build
          done
          walked=$((walked + 1))
          i=$((i + 1))
        done
        for ix in "${_EGO[@]}"; do
          _egress_hosts_open "$ix"
          j=0
          while [ "$j" -lt "${#_EGH[@]}" ]; do
            for k in SPACE SPACE DOWN UP OTHER; do
              _EG_SCREEN=hosts
              _EG_HCUR="$j"
              _UI_KEY="$k"
              _egress_hosts_key
              _egress_frame_build
            done
            case "${_EGH[$j]}" in tpl:*) _egress_fill_prompt < /dev/null || true ;; esac
            j=$((j + 1))
          done
        done
        _EG_SCREEN=list
        _egress_add_prompt < /dev/null || true
        _egress_filter_prompt < /dev/null || true
        for m in inherit strict open off; do
          if [ -z "$box" ] && [ "$m" = inherit ]; then continue; fi
          _EGE_MODE="$m"
          _egress_recount
          _egress_frame_build 0
          _egress_save_review 0 < /dev/null > /dev/null || true
        done
        [ "$walked" -ge "$n" ]
      done
      K=(RIGHT RIGHT RIGHT LEFT DOWN DOWN SPACE RIGHT DOWN SPACE LEFT ENTER QUIT)
      KI=0
      _ui_key() { _UI_KEY="${K[$KI]:-QUIT}"; KI=$((KI + 1)); }
      # No terminal here, so the kit would hand the typed picker. The loop of
      # the drawn editor is what strict mode must reach: say yes for it. The
      # real answer runs under strict mode in every walk of egress_pty.bats.
      _ui_terminal() { return 0; }
      _egress_picker_tui "" < /dev/null
      # The keys were read by the loop, so it ran: the typed picker reads none.
      [ "$KI" -ge 12 ]
      KI=0
      _egress_picker_tui main < /dev/null
      [ "$KI" -ge 12 ]
      _EGE_FILE=""
      _egress_picker_text "" <<< "$(printf "npm\n-npm\ngo\nmode off\nmode strict\n-docs.rs\nx.example.com\ndone\n")"
      echo "WALKED $walked"
    '
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "WALKED"
  run cat "$XDG_CONFIG_HOME/cleat/config"
  assert_output "[egress]
mode = strict
pack = go
deny = api.github.com
allow = x.example.com"
}

@test "smoke: cleat egress quits cleanly from the front screen under strict mode" {
  # What cleat egress runs on a terminal, sourced under set -euo pipefail:
  # the entry, the front screen with every choice walked both ways, the list
  # behind a choice and back, then q. After it enter on the first row with
  # nothing on disk, then a save of a choice, a box from its two choices and
  # the choices typed in a small window. An unset variable or a failed test
  # at the end of a function would end the shell before DONE.
  mkdir -p "$XDG_CONFIG_HOME/cleat" "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run env HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" CLI="$CLI" PATH="$MOCK_BIN:$PATH" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    bash -euo pipefail -c '
      source "$CLI"
      _term_rows() { echo 30; }
      _term_cols() { echo 100; }
      _ui_key() { _UI_KEY="${K[$KI]:-QUIT}"; KI=$((KI + 1)); }
      # No terminal here, so the kit would hand the typed choices. The drawn
      # front screen is what strict mode must reach: say yes for it.
      _ui_terminal() { return 0; }
      # Every row the screen can have, drawn and keyed: a file that says open
      # and holds a block has the fifth row. A box has its own two.
      printf "[egress]\nmode = open\npack = npm\ndeny = a.example.com\n" > "$XDG_CONFIG_HOME/cleat/config"
      drawn=0
      for box in "" main; do
        _egress_editor_load "$box"
        _egress_measure
        _egress_front_open
        i=0
        while [ "$i" -lt "${#_EGFR[@]}" ]; do
          for k in OTHER RIGHT ESC SPACE ESC UP DOWN ENTER; do
            _EG_SCREEN=front
            _EG_FCUR="$i"
            _egress_front_apply "${_EGFR[$i]}"
            _UI_KEY="$k"
            _egress_tui_key
            _egress_frame_build
          done
          drawn=$((drawn + 1))
          i=$((i + 1))
        done
      done
      [ "$drawn" = 7 ]
      rm -f "$XDG_CONFIG_HOME/cleat/config"
      K=(UP DOWN DOWN DOWN DOWN UP UP UP OTHER LEFT RIGHT SPACE DOWN RIGHT DOWN DOWN SPACE RIGHT ESC ESC DOWN DOWN ENTER ESC QUIT)
      KI=0
      _egress_editor "" < /dev/null
      [ ! -e "$XDG_CONFIG_HOME/cleat/config" ]
      echo "QUIT at key $KI of ${#K[@]}"
      K=(ENTER)
      KI=0
      _egress_editor "" < /dev/null
      [ ! -e "$XDG_CONFIG_HOME/cleat/config" ]
      K=(DOWN DOWN ENTER)
      KI=0
      _egress_editor "" <<< "y"
      # A box, from its two choices: the list behind Custom, a group ticked
      # whole, unticked whole and ticked again, opened, a pack of it ticked
      # twice, back to the groups, back to the choices, then q.
      K=(DOWN UP DOWN ENTER DOWN DOWN SPACE SPACE SPACE RIGHT SPACE SPACE LEFT ESC UP DOWN QUIT)
      KI=0
      _egress_editor main < /dev/null
      echo "BOX QUIT at key $KI of ${#K[@]}"
      # The choices typed, in a window too small to draw them: q, Custom and
      # on to q, end of input, a number no row has, then a box: its first
      # row, which has nothing to save here, then Custom.
      _term_rows() { echo 21; }
      _egress_editor "" <<< "q"
      _egress_editor "" <<< "4
q"
      _egress_editor "" < /dev/null
      _egress_editor "" <<< "9
q"
      _egress_editor main <<< "1"
      _egress_editor main <<< "2
q"
      echo "DONE"
    '
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "QUIT at key 25 of 25"
  assert_output --partial "BOX QUIT at key 17 of 17"
  assert_output --partial "Choose 1 to 4, or q to cancel:"
  assert_output --partial "Choose 1 or 2, or q to cancel:"
  assert_output --partial "mode strict, off or inherit sets it."
  assert_output --partial "DONE"
  run cat "$XDG_CONFIG_HOME/cleat/config"
  assert_output "[egress]
mode = strict"
}

@test "smoke: cleat egress status on a machine with no policy says off" {
  run cleat_bin egress status < /dev/null
  assert_success
  assert_output --partial "Egress control is off for this box"
  assert_output --partial "Full network egress"
  assert_output --partial "Not covered by egress policy"
}

@test "smoke: cleat egress allow a pack that is not the catalogue's last line" {
  # A pipe into grep -q under pipefail read github as unknown in the real
  # binary and as a pack in every sourced test.
  run cleat_bin egress allow github registry.npmjs.org < /dev/null
  assert_success
  assert_output --partial "Saved to"
  run cat "$XDG_CONFIG_HOME/cleat/config"
  assert_output "[egress]
mode = strict
pack = github
allow = registry.npmjs.org"
}

@test "smoke: cleat egress status and --list after a save do not trip set -u" {
  printf '[egress]\nmode = strict\npack = npm\ndeni = typo.example\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress status < /dev/null
  assert_success
  assert_output --partial "Unknown key"
  # The stub's engine is none cleat can identify, so status says a policy
  # refuses here, and never that enforcement is still to come.
  assert_output --partial "Egress control is not available on an engine cleat could not identify"
  refute_output --partial "Enforcement lands"
  run cleat_bin egress --list < /dev/null
  assert_success
  assert_output --partial "registry.npmjs.org"
}

@test "smoke: cleat egress packs lists every pack" {
  run cleat_bin egress packs < /dev/null
  assert_success
  assert_output --partial "apt-image-extras"
  assert_output --partial "docs"
}

@test "smoke: cleat egress deny with no policy writes nothing and exits 1" {
  run cleat_bin egress deny github.com < /dev/null
  assert_failure
  [ ! -e "$XDG_CONFIG_HOME/cleat/config" ] || { cat "$XDG_CONFIG_HOME/cleat/config"; return 1; }
}

@test "smoke: cleat egress status on a box named status resolves the bareword" {
  run cleat_bin egress status < /dev/null
  assert_success
  refute_output --partial "needs a terminal"
}

@test "smoke: cleat egress --box status targets the box" {
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress --box status --list < /dev/null
  assert_success
  assert_output --partial "Egress for box status"
}

@test "smoke: cleat egress --fork is refused with a message rather than silently accepted" {
  run cleat_bin egress --fork < /dev/null
  assert_failure
  assert_output --partial "--fork"
}

@test "smoke: cleat egress a box inherit on a pipe" {
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress allow --box main extra.example < /dev/null
  assert_success
  run cleat_bin egress main --inherit < /dev/null
  assert_success
  assert_output --partial "now inherits"
}

@test "smoke: cleat egress with an unknown flag exits 1" {
  run cleat_bin egress --bogus < /dev/null
  assert_failure
  assert_output --partial "Unknown flag"
}

@test "smoke: cleat egress why with no argument names its form" {
  run cleat_bin egress why < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "cleat egress why <host|package> [box]"
}

@test "smoke: cleat egress --help prints the verbs" {
  run cleat_bin egress --help < /dev/null
  assert_success
  assert_output --partial "--inherit"
  # Every verb this release dispatches has its line (7.10).
  local v
  for v in status packs allow deny audit why test log reload restart review open off; do
    assert_output --partial "egress $v"
  done
  assert_output --partial "--shim"
  assert_output --partial "--refused"
  assert_output --partial "--always"
}

@test "smoke: cleat config --project prints no egress row" {
  mkdir -p "$TEST_TEMP/proj"
  cd "$TEST_TEMP/proj"
  run cleat_bin config --project <<< "q"
  assert_success
  refute_output --partial "Egress"
  run cleat_bin config <<< "q"
  assert_success
  assert_output --partial "Egress: off"
}

@test "smoke: an egress refusal exits 1 under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  # A box created under a policy with no policy behind it now: the one gate
  # refusal a build that enforces nothing can still reach. The policy this
  # config directory rendered for it is what says it was caged from here.
  mkdir -p "$XDG_CONFIG_HOME/cleat/egress-rendered/$(printf '%s' "$cname" | _md5 | head -c 12)"
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  printf '%s\t%s\n' '{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}LABEL={{$v}}{{end}}{{end}}' \
    'LABEL=v1:0123456789abcdef' > "$DOCKER_MOCK_DIR/inspect/$cname"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 shell < /dev/null
  assert_equal "$status" 1
  assert_output --partial "Egress refused box"
  refute_output --partial "unbound variable"
  run grep -E '^docker exec' "$DOCKER_CALLS"
  assert_failure
}

@test "smoke: a saved egress policy refuses a shell on an unvalidated engine under strict mode" {
  mkdir -p "$TEST_TEMP/project" "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\npack = github\n' > "$XDG_CONFIG_HOME/cleat/config"
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 shell < /dev/null
  assert_equal "$status" 1
  refute_output --partial "unbound variable"
  assert_output --partial "Egress control is not available on this Docker engine"
  assert_output --partial "cleat egress off"
  # Nothing ran in the box.
  run grep -E '^docker exec' "$DOCKER_CALLS"
  assert_failure
}

@test "smoke: cleat egress audit classifies a host under strict mode" {
  # A curl and an openssl on PATH answer like a host that refuses a foreign
  # Host header, so the whole audit runs with no network.
  mkdir -p "$TEST_TEMP/netbin"
  cat > "$TEST_TEMP/netbin/curl" <<'SH'
#!/usr/bin/env bash
out="" hdr="" host="" ver=1.1 url=""
printf '%s\n' "$*" >> "${CURL_ARGS_LOG:-/dev/null}"
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    -D) hdr="$2"; shift 2 ;;
    -H) host="${2#Host: }"; shift 2 ;;
    -w|--max-time|--proto|--max-filesize) shift 2 ;;
    --http2) ver=2; shift ;;
    --http1.1) ver=1.1; shift ;;
    https://*) url="$1"; shift ;;
    *) shift ;;
  esac
done
case "$url|$host" in
  https://imgur.com/*) body='<html><title>Imgur: The magic</title>probe</html>'; code=200 ;;
  *"|docs.example.test"|*"|www.example.test") body='<html><title>Example Docs</title>own</html>'; code=200 ;;
  *) body=''; code=421 ;;
esac
printf 'HTTP/%s %s\r\nServer: nginx\r\n\r\n' "$ver" "$code" > "$hdr"
printf '%s' "$body" > "$out"
printf '%s|%s|93.184.215.14' "$code" "$ver"
SH
  cat > "$TEST_TEMP/netbin/openssl" <<'SH'
#!/usr/bin/env bash
case "$1" in
  s_client) printf -- '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n' ;;
  x509)
    case " $* " in
      *" -fingerprint "*) echo "sha256 Fingerprint=AB:CD:EF" ;;
      *) echo "X509v3 Subject Alternative Name: DNS:docs.example.test, DNS:www.example.test" ;;
    esac ;;
esac
SH
  chmod +x "$TEST_TEMP/netbin/curl" "$TEST_TEMP/netbin/openssl"
  export CURL_ARGS_LOG="$TEST_TEMP/curl.args"
  PATH="$TEST_TEMP/netbin:$PATH" run cleat_bin egress audit docs.example.test < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "contained"
  assert_output --partial "h1+h2"
  assert_output --partial "www.example.test"
  # A remote body is bounded before it is read into one line.
  run grep -c -- "--max-filesize 1048576" "$CURL_ARGS_LOG"
  refute_output "0"
}

@test "smoke: cleat status names a silent relay on a caged box under strict mode" {
  load "../lib/egress_fixtures"
  mkdir -p "$TEST_TEMP/project" "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  CN="$(_smoke_resolve "$TEST_TEMP/project")"
  CN="${CN%%$'\t'*}"
  source_cli
  egress_box_names
  use_gw_admin_stub
  caged_box
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  printf '%s\n%s\n' "$CN" "$GW" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n%s\n' "$CN" "$GW" > "$DOCKER_MOCK_DIR/ps_a_output"
  run cleat_bin status "$TEST_TEMP/project" < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  run _plain "$output"
  assert_output --partial "! shim not listening (not a denial)  cleat egress restart --shim"
}

@test "smoke: cleat egress status runs on a refused engine" {
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress status < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Not covered by egress policy"
}

@test "smoke: cleat egress why, test and log run on the real binary" {
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress why github.com < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "github.com:443"
  run cleat_bin egress why left-pad < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  run cleat_bin egress test github.com < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  run cleat_bin egress log < /dev/null
  refute_output --partial "unbound variable"
  run cleat_bin egress log --refused < /dev/null
  refute_output --partial "unbound variable"
}

@test "smoke: cleat egress reload runs on the real binary" {
  run cleat_bin egress reload < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "no gateway to reload"
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress reload < /dev/null
  refute_output --partial "unbound variable"
}

@test "smoke: cleat egress on a box with ssh exits nonzero with a named reason" {
  # The writer refuses at the write, not only at the next launch (5.7
  # assertion 16): a policy over a box that mounts the ssh agent is no cage.
  mkdir -p "$TEST_TEMP/project" "$XDG_CONFIG_HOME/cleat"
  printf '[caps]\nssh\n' > "$XDG_CONFIG_HOME/cleat/config"
  cp "$XDG_CONFIG_HOME/cleat/config" "$TEST_TEMP/before"
  cd "$TEST_TEMP/project"
  run cleat_bin egress allow github < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "the ssh capability is on"
  assert_output --partial "cleat config --disable ssh"
  run cmp "$XDG_CONFIG_HOME/cleat/config" "$TEST_TEMP/before"
  assert_success
}

@test "smoke: cleat ps survives a row removed between the listing and its inspect" {
  # A teardown in another terminal removes a gateway between docker ps and
  # the per-row inspect. Under set -e that inspect ended the whole list.
  printf 'cleat-gw-0123456789ab\tUp 2 minutes\ncleat-demo-3f2a9104\tUp 2 minutes\n' > "$DOCKER_MOCK_DIR/ps_a_output"
  # The combined inspect cmd_ps makes (the fixtures' T_PSMETA).
  local fmt='{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.role"}}ROLE={{$v}}{{end}}{{end}}|{{index .Config.Labels "sh.cleat.box"}}|{{.State.Running}}|{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}'
  mock_docker_inspect_field cleat-demo-3f2a9104 "$fmt" "ROLE=box|main|true|/Users/x/demo"
  run cleat_bin ps < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "cleat-demo-3f2a9104"
}

@test "smoke: cleat egress review runs on the real binary" {
  run cleat_bin egress review < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "There is no pin to review."
  mkdir -p "$XDG_CONFIG_HOME/cleat/egress-pins"
  printf '[egress]\nmode = strict\n' > "$XDG_CONFIG_HOME/cleat/config"
  run cleat_bin egress review < /dev/null
  assert_success
  assert_output --partial "There is no pin yet"
  # A pin from an older catalogue that lacks hosts the shipped one carries.
  printf '[pin]\ncatalogue_rev = 0\npinned_at = 2026-09-01\ndigest = v1:0000000000000000\nhost = api.anthropic.com B\n' \
    > "$XDG_CONFIG_HOME/cleat/egress-pins/global"
  run cleat_bin egress review < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "claude.ai"
  assert_output --partial "needs a terminal"
  run cleat_bin egress review --yes < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  assert_output --partial "Re-pinned at catalogue rev"
  run cleat_bin egress review < /dev/null
  assert_success
  assert_output --partial "Nothing is held. Pinned at catalogue rev"
}

@test "smoke: cleat egress restart and restart --shim on a box with no policy exit 1 cleanly" {
  run cleat_bin egress restart < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "so it has no gateway"
  run cleat_bin egress restart --shim < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
}

@test "smoke: cleat egress open and off on a non-TTY exit without hanging" {
  run cleat_bin_timeout 20 egress off < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  assert_output --partial "needs a terminal"
  run cleat_bin_timeout 20 egress open < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
  run cleat_bin_timeout 20 egress open --always < /dev/null
  assert_failure
  refute_output --partial "unbound variable"
}

@test "smoke: a config that cannot be read refuses the launch and the egress verbs under strict mode" {
  mkdir -p "$TEST_TEMP/project" "$XDG_CONFIG_HOME/cleat"
  ln -s "$TEST_TEMP/not-there" "$XDG_CONFIG_HOME/cleat/config"
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 20 run < /dev/null
  assert_equal "$status" 1
  assert_output --partial "Cannot read"
  assert_output --partial "it is a link to a file that is not there"
  refute_output --partial "unbound variable"
  # No box was made, with a network or without one.
  run grep -F -- "--name $cname" "$DOCKER_CALLS"
  assert_failure
  run cleat_bin_timeout 20 egress status < /dev/null
  assert_equal "$status" 1
  assert_output --partial "Cannot read"
  refute_output --partial "unbound variable"
  run cleat_bin_timeout 20 egress allow npm < /dev/null
  assert_equal "$status" 1
  assert_output --partial "Cannot read"
  refute_output --partial "unbound variable"
  run cleat_bin_timeout 20 egress --list < /dev/null
  assert_equal "$status" 1
  assert_output --partial "Cannot read"
}

@test "smoke: a shell with no egress policy asks Docker nothing about egress under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 shell < /dev/null
  assert_success
  refute_output --partial "unbound variable"
  refute_output --partial "Egress"
  # The gate ran and the verb went on to its exec.
  run grep -cE '^docker exec -it ' "$DOCKER_CALLS"
  assert_output "1"
  run grep -c 'egress' "$DOCKER_CALLS"
  assert_output "0"
}

# ── The screen kit under strict mode ────────────────────────────────────────

@test "smoke: the screen kit's demo screen gets its typed form off a terminal and leaves at the end of input with nothing written" {
  # test/pty/demo-screen.bash is a screen made of nothing but the kit. It
  # sources the real bin/cleat and runs under the strict mode that file
  # sets, so an unbound variable in the kit ends it here. With no terminal
  # it prints its typed form, where the end of input is q and never done.
  local before
  before="$(cd "$TEST_TEMP" && find . -type f | LC_ALL=C sort)"
  run cleat_bin_at "$PROJECT_ROOT/test/pty/demo-screen.bash" < /dev/null
  assert_success
  assert_line --partial "Cleat trust"
  assert_line "   1 [✔] api-server  ~/work/api-server"
  assert_line --partial "Cancelled."
  refute_output --partial "Kept"
  refute_output --partial $'\033[?25l'
  refute_output --partial "unbound variable"
  run bash -c 'cd "$1" && find . -type f | LC_ALL=C sort' _ "$TEST_TEMP"
  assert_output "$before"
  # A tick taken off and done on a pipe: what a save would keep, in words.
  run cleat_bin_at "$PROJECT_ROOT/test/pty/demo-screen.bash" <<< $'2\ndone'
  assert_success
  assert_line "   2 [·] web         ~/work/web"
  assert_line --partial "Kept 3 of 5. A demo writes nothing."
  # More projects than it has made up, a count that is no number.
  run cleat_bin_at "$PROJECT_ROOT/test/pty/demo-screen.bash" 40 < /dev/null
  assert_success
  assert_line "   9 [✔] playground     ~/work/playground"
  run cleat_bin_at "$PROJECT_ROOT/test/pty/demo-screen.bash" many < /dev/null
  assert_success
  assert_line "   5 [✔] infra       ~/work/infra"
}

# ── docker left out of cleat's PATH ──────────────────────────────────────────
# Started from a directory that holds the folder of docker (/usr/local/bin,
# /opt/homebrew), cleat leaves that folder out of its PATH because a box of
# that directory could write there. It says so instead of calling Docker not
# installed. The farm holds every tool of the suite's PATH but docker, so the
# docker of the project's folder is the only one. It notes when it runs.
_dk_setup() {
  DK="$TEST_TEMP/dk"
  DK_FARM="$TEST_TEMP/dk-farm"
  mkdir -p "$DK/bin" "$DK_FARM"
  printf '#!/bin/sh\n: > "%s/dk-docker.ran"\nexit 0\n' "$TEST_TEMP" > "$DK/bin/docker"
  chmod +x "$DK/bin/docker"
  local d f n rest="$PATH"
  while [ -n "$rest" ]; do
    d="${rest%%:*}"
    if [ "$rest" = "${rest#*:}" ]; then rest=""; else rest="${rest#*:}"; fi
    [ -n "$d" ] && [ "$d" != "$MOCK_BIN" ] && [ -d "$d" ] || continue
    for f in "$d"/*; do
      n="${f##*/}"
      [ "$n" != docker ] && [ -f "$f" ] && [ -x "$f" ] && [ ! -e "$DK_FARM/$n" ] || continue
      ln -s "$f" "$DK_FARM/$n"
    done
  done
}

_dk_run() {                              # <PATH> <args...>
  local p="$1"
  shift
  _portable_timeout 30 env PATH="$p" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 "$CLI" "$@"
}

@test "smoke: docker left out of cleat's PATH is named by ps and by a session verb, never called not installed" {
  _dk_setup
  cd "$DK"
  run _dk_run "$DK/bin:$DK_FARM" ps
  assert_line --index 0 --partial "cleat cannot reach Docker: its folder is left out of cleat's PATH."
  assert_line --index 1 --partial "    "$'\e'"[2m$DK/bin"
  assert_line --index 2 --partial "A box could write there. Start cleat from another directory."
  run _dk_run "$DK/bin:$DK_FARM" start
  cd "$TEST_TEMP"
  assert_failure 1
  assert_line --index 0 --partial "cleat cannot reach Docker: its folder is left out of cleat's PATH."
  assert_line --index 1 --partial "    "$'\e'"[2m$DK/bin"
  assert_line --index 2 --partial "A box could write there. Start cleat from another directory."
  assert_equal "${#lines[@]}" 3
  refute_output --partial "isn't installed"
  refute_output --partial "Install"
  run test -e "$TEST_TEMP/dk-docker.ran"
  assert_failure
}

# bash reads a PATH entry written as ~ or ~/folder as HOME, so a user who wrote
# one ran that docker. The rebuild drops it on purpose: it is not absolute.
# cleat names the folder as written with the line of its own.
@test "smoke: docker behind a PATH entry written with a tilde is named as written, never called not installed" {
  _dk_setup
  mkdir -p "$HOME/dkt" "$HOME/proj"
  cp "$DK/bin/docker" "$HOME/dkt/docker"
  # A project folder under HOME: TEST_TEMP holds HOME. cleat refuses to
  # start a box of a folder that holds the home folder.
  cd "$HOME/proj"
  run _dk_run "~/dkt:$DK_FARM" ps
  assert_line --index 0 --partial "cleat cannot reach Docker: its folder is left out of cleat's PATH."
  assert_line --index 1 --partial "    "$'\e'"[2m~/dkt"$'\e'
  assert_line --index 2 --partial "Only bash reads a tilde in PATH. Write the folder as a full path."
  refute_output --partial "A box could write there"
  run _dk_run "~/dkt:$DK_FARM" start
  assert_failure 1
  assert_line --index 0 --partial "cleat cannot reach Docker: its folder is left out of cleat's PATH."
  assert_line --index 2 --partial "Only bash reads a tilde in PATH. Write the folder as a full path."
  assert_equal "${#lines[@]}" 3
  refute_output --partial "isn't installed"
  refute_output --partial "Install"
  # A lone tilde is HOME itself.
  rm "$HOME/dkt/docker"
  cp "$DK/bin/docker" "$HOME/docker"
  run _dk_run "~:$DK_FARM" ps
  assert_line --index 1 --partial "    "$'\e'"[2m~"$'\e'
  assert_line --index 2 --partial "Only bash reads a tilde in PATH. Write the folder as a full path."
  # A HOME that is not absolute stops cleat before any PATH is read, even
  # where a folder of that relative name holds a docker. The tilde read of
  # such a HOME is held on the function in regressions.bats.
  mkdir -p "$TEST_TEMP/dk-rel/relhome/dkt"
  cp "$DK/bin/docker" "$TEST_TEMP/dk-rel/relhome/dkt/docker"
  cd "$TEST_TEMP/dk-rel"
  run _portable_timeout 30 env PATH="~/dkt:$DK_FARM" HOME=relhome XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" DOCKER_EXIT_CODE=0 "$CLI" ps
  cd "$TEST_TEMP"
  assert_failure 1
  assert_output --partial "HOME is not an absolute path"
  refute_output --partial "Only bash reads a tilde"
  refute_output --partial "cannot reach Docker"
  run test -e "$TEST_TEMP/dk-docker.ran"
  assert_failure
}

# The note goes to stderr whole: a script that reads the output of cleat ps
# gets none of it.
@test "smoke: the three lines of the docker note go to stderr and none to stdout" {
  _dk_setup
  cd "$DK"
  local out err
  out="$(_dk_run "$DK/bin:$DK_FARM" ps 2>/dev/null)" || true
  err="$(_dk_run "$DK/bin:$DK_FARM" ps 2>&1 >/dev/null)" || true
  cd "$TEST_TEMP"
  run printf '%s' "$out"
  refute_output --partial "cannot reach Docker"
  refute_output --partial "$DK/bin"
  refute_output --partial "A box could write there"
  run printf '%s\n' "$err"
  assert_line --index 0 --partial "cleat cannot reach Docker: its folder is left out of cleat's PATH."
  assert_line --index 1 --partial "$DK/bin"
  assert_line --index 2 --partial "A box could write there. Start cleat from another directory."
}

@test "smoke: status with docker left out of cleat's PATH says out of reach, not isn't installed" {
  _dk_setup
  cd "$DK"
  run _dk_run "$DK/bin:$DK_FARM" status
  cd "$TEST_TEMP"
  assert_output --partial "Docker out of reach"
  refute_output --partial "isn't installed"
}

@test "smoke: docker left out of cleat's PATH prints nothing for --version or help" {
  _dk_setup
  cd "$DK"
  run _dk_run "$DK/bin:$DK_FARM" --version
  assert_success
  refute_output --partial "cannot reach Docker"
  run _dk_run "$DK/bin:$DK_FARM" help
  cd "$TEST_TEMP"
  assert_success
  refute_output --partial "cannot reach Docker"
}

@test "smoke: a docker on the rebuilt PATH beside the one left out prints no note" {
  _dk_setup
  printf '%s\n' "dk-box" > "$DOCKER_MOCK_DIR/ps"
  cd "$DK"
  run _dk_run "$DK/bin:$MOCK_BIN:$DK_FARM" ps
  cd "$TEST_TEMP"
  assert_success
  refute_output --partial "cannot reach Docker"
  run grep -c '^docker ps' "$DOCKER_CALLS"
  assert_success
}

# ── cleat open ──────────────────────────────────────────────────────────────
# The verb under strict mode. A box that does not exist is an inspect the
# stub answers with an error while docker info answers (fixture mode).

@test "smoke: cleat open with no port and no box running names the command that starts one" {
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  cd "$TEST_TEMP"
  run cleat_bin_timeout 30 open
  assert_failure
  assert_output "  ✖ No box is running for this project. Start one with: cleat"
  run grep -c "docker exec" "$DOCKER_CALLS"
  assert_output "0"
}

@test "smoke: cleat open with no port lists what listens in a running box" {
  local proj="$TEST_TEMP/proj" cname fmt cid
  cid="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  mkdir -p "$proj" "$TEST_TEMP/pids"
  cname="$(_smoke_resolve "$proj")"
  cname="${cname%%$'\t'*}"
  fmt='{{.State.Running}}|{{.Id}}|{{.State.StartedAt}}|{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}caged{{end}}{{end}}'
  mock_docker_inspect_field "$cname" "$fmt" "true|$cid|2026-12-08T10:00:00Z|"
  export DOCKER_STUB_EXEC_SCRIPT="$PROJECT_ROOT/test/fixtures/open_exec" OPEN_EXEC_ID="$cid"
  export OPEN_EXEC_PIDS="$TEST_TEMP/pids" OPEN_EXEC_PROC="$PROJECT_ROOT/test/fixtures/open_proc/wildcard"
  cd "$proj"
  run cleat_bin_timeout 30 open < /dev/null
  assert_success
  assert_output '  ▸ Listening in box "main":
      cleat open 4000
      cleat open 5173
      cleat open 8000
      cleat open 8001
    A forward needs a session in the box: cleat resume, or cleat shell'
}

@test "smoke: cleat open 3000 with no box running names the command that starts one" {
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  cd "$TEST_TEMP"
  run cleat_bin_timeout 30 open 3000
  assert_failure
  assert_output "  ✖ No box is running for this project. Start one with: cleat"
}

@test "smoke: cleat open --box x 3000 with no such box names the command that creates it" {
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  cd "$TEST_TEMP"
  run cleat_bin_timeout 30 open --box x 3000
  assert_failure
  assert_line --index 0 '  ✖ Box "x" does not exist here.'
  assert_line --index 1 "    Create it with: cleat start x"
}

@test "smoke: cleat open of a link says what it takes and calls no docker" {
  cd "$TEST_TEMP"
  run cleat_bin_timeout 30 open https://x
  assert_failure
  assert_line --index 0 "  ✖ cleat open takes a port in the box, such as cleat open 3000."
  assert_line --index 1 "    Links from the box reach your browser through the browser bridge."
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "smoke: cleat open --help prints the grammar and names egress open mode apart" {
  cd "$TEST_TEMP"
  run cleat_bin_timeout 30 open --help
  assert_success
  assert_output --partial "cleat open --close"
  assert_output --partial "Not egress open mode: that is cleat egress open."
}

@test "smoke: every cleat command the section for Claude names is one the binary takes" {
  # Each command in backquotes of every render the goldens hold, its <...>
  # parts dropped, run with --help: an unknown verb or flag refuses.
  cd "$TEST_TEMP"
  local g cmds="" c n=0
  for g in "$PROJECT_ROOT"/test/fixtures/cleat_section/*.txt; do
    [[ "${g##*/}" != approved.txt ]] || continue
    cmds+="$(grep -o '`cleat [^`]*`' "$g" | tr -d '`')"$'\n'
  done
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    c="$(printf '%s' "$c" | sed 's/ <[^>]*>//g')"
    n=$((n + 1))
    # shellcheck disable=SC2086
    run cleat_bin_timeout 30 ${c#cleat } --help
    assert_success
    assert_output --partial "cleat open --box"
  done <<< "$(printf '%s' "$cmds" | sort -u)"
  assert_equal "$n" 4
}

@test "smoke: cleat open --list and --close --all with Docker down need no docker" {
  cd "$TEST_TEMP"
  DOCKER_EXIT_CODE=1 run cleat_bin_timeout 30 open --list
  assert_success
  assert_output '  ▸ No forward is open for this project.'
  DOCKER_EXIT_CODE=1 run cleat_bin_timeout 30 open --close --all
  assert_success
  assert_output '  ▸ No forward is open for box "main".'
  DOCKER_EXIT_CODE=1 run cleat_bin_timeout 30 open --list 3000
  assert_failure
  assert_output '  ✖ cleat open --list takes nothing more.'
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "smoke: cleat open --close 3000 with Docker down needs no docker" {
  cd "$TEST_TEMP"
  DOCKER_EXIT_CODE=1 run cleat_bin_timeout 30 open --close 3000
  assert_success
  assert_output '  ▸ No forward of port 3000 is open for box "main".'
  run cat "$DOCKER_CALLS"
  assert_output ""
}

# ── No tool of any verb stands in the project ───────────────────────────────
# cleat leaves the folder the command was typed in before any program starts,
# so no host tool it starts reads files the box wrote there. Every verb runs
# here as the real binary from the project with a stand-in tool that records
# where it was started (standin_* in setup.bash) under the name of every tool
# a verb may start. A file in the project is what a stand-in started there
# would read. Each verb also shows it still acts on this project: its box's
# name is in the docker calls or in what it printed, or the project's path is.

# The names a stand-in takes: the tools of every verb.
_SMOKE_WD_TOOLS="docker jq perl timeout gtimeout git bash python3 curl date sleep mkdir rm cat awk sed grep stat id readlink dirname basename uname head tail tr cksum md5sum md5 mv cp chmod touch wc cut sort mktemp ps env ls find du df od tput stty socat openssl"

_smoke_wd_setup() {
  local cname
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/fakes"
  printf '[caps]\ngit\n\n[setup]\ntrue\n' > "$TEST_TEMP/project/.cleat"
  cname="$(_compute_cname "$TEST_TEMP/project")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  # No verb reaches the network: git and curl answer nothing here.
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP/fakes/git"
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP/fakes/curl"
  chmod +x "$TEST_TEMP/fakes/git" "$TEST_TEMP/fakes/curl"
  standin_setup $_SMOKE_WD_TOOLS
  standin_plant "$TEST_TEMP/project"
  STANDIN_PATH="$TEST_TEMP/fakes:$PATH"
  SMOKE_WD_CNAME="$cname"
  # The clipboard and browser watchers start only where a tool of their kind
  # is found: one of each that does nothing, on every runner, behind a
  # stand-in. One host hook and the hooks cap, so the hook bridge starts too.
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/fakes/xclip"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/fakes/xdg-open"
  chmod +x "$TEST_TEMP/fakes/xclip" "$TEST_TEMP/fakes/xdg-open"
  ln -sf "$TEST_DIR/fixtures/standin_tool" "$STANDIN_BIN/xclip"
  ln -sf "$TEST_DIR/fixtures/standin_tool" "$STANDIN_BIN/xdg-open"
  printf '[caps]\ngit\nhooks\n\n[setup]\ntrue\n' > "$TEST_TEMP/project/.cleat"
  mkdir -p "$HOME/.claude"
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"true"}]}]}}\n' > "$HOME/.claude/settings.json"
  # The docker of a session waits, bounded, until the helpers have started
  # tools: three more starts of sleep after it began, their poll loops. A
  # helper that stood in the project has by then logged a start there. It
  # records where it was started like the stand-in it replaces and runs
  # only tools named by absolute paths, so it logs no start of its own.
  local _grep _sleep
  _grep="$(command -v grep)"
  _sleep="$(command -v sleep)"
  rm -f "$STANDIN_BIN/docker"
  cat > "$STANDIN_BIN/docker" << EOF
#!/bin/sh
here=\$(pwd -P 2>/dev/null) || here="?"
printf 'docker\t%s\n' "\$here" >> "\$STANDIN_LOG"
case " \$* " in
  *" exec -it "*)
    n0=\$("$_grep" -c '^sleep	' "\$STANDIN_LOG")
    i=0
    while :; do
      n=\$("$_grep" -c '^sleep	' "\$STANDIN_LOG")
      [ "\$n" -ge \$((n0 + 3)) ] && break
      i=\$((i + 1))
      if [ "\$i" -ge 150 ]; then
        printf '%s\n' "\$*" >> "$TEST_TEMP/helpers-not-seen"
        break
      fi
      "$_sleep" 0.1
    done
    ;;
esac
exec "$MOCK_BIN/docker" "\$@"
EOF
  chmod +x "$STANDIN_BIN/docker"
}

# _smoke_wd_verb NAMES ARGS...: runs one verb from the project. NAMES is 1
# when the verb acts on a project and must show it did, ~TEXT when what it
# prints must hold TEXT and 0 for a verb of no project.
_smoke_wd_verb() {
  local names="$1"
  shift
  : > "$DOCKER_CALLS"
  : > "$STANDIN_LOG"
  cd "$TEST_TEMP/project"
  run standin_cleat 20 "$@" < "${SMOKE_WD_IN:-/dev/null}"
  local out="$output" st="$status"
  cd "$TEST_TEMP"
  if [ "$st" -eq 124 ] || [ "$st" -eq 142 ]; then
    echo "cleat $* did not end in 20 seconds"
    return 1
  fi
  if ! standin_none_in "$TEST_TEMP/project"; then
    echo "cleat $*: a tool stood in the project"
    return 1
  fi
  if [ ! -s "$STANDIN_LOG" ]; then
    echo "cleat $*: no stand-in started, so the check proves nothing"
    return 1
  fi
  if [ -e "$TEST_TEMP/helpers-not-seen" ]; then
    echo "cleat $*: the helpers of its session started no tool"
    return 1
  fi
  if [ "${names#\~}" != "$names" ] && [[ "$out" != *"${names#\~}"* ]]; then
    echo "cleat $*: it did not print ${names#\~}. It printed:"
    printf '%s\n' "$out"
    return 1
  fi
  if [ "$names" = 1 ]; then
    if ! grep -qF "$SMOKE_WD_CNAME" "$DOCKER_CALLS" \
      && [[ "$out" != *"$SMOKE_WD_CNAME"* ]] && [[ "$out" != *"$TEST_TEMP/project"* ]]; then
      echo "cleat $*: nothing names this project. It printed:"
      printf '%s\n' "$out"
      return 1
    fi
  fi
  return 0
}

@test "smoke: no verb starts a tool in the project folder and each still acts on it" {
  _smoke_wd_setup
  run _smoke_wd_verb 0 version
  assert_success
  run _smoke_wd_verb 0 help
  assert_success
  run _smoke_wd_verb 1 start
  assert_success
  run _smoke_wd_verb 1 resume
  assert_success
  run _smoke_wd_verb 1 run
  assert_success
  run _smoke_wd_verb 1 claude
  assert_success
  run _smoke_wd_verb 1 shell
  assert_success
  run _smoke_wd_verb 1 login
  assert_success
  run _smoke_wd_verb 1 logs
  assert_success
  run _smoke_wd_verb 1 status
  assert_success
  run _smoke_wd_verb 1 status "$TEST_TEMP/project"
  assert_success
  run _smoke_wd_verb 0 describe main wd-probe
  assert_success
  run grep -rlF wd-probe "$CLEAT_CONFIG_DIR/boxes"
  assert_output --partial "$SMOKE_WD_CNAME"
  run _smoke_wd_verb "~/projects/project-" session
  assert_success
  run _smoke_wd_verb 0 account
  assert_success
  # A stopped box takes the switch at once.
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  run _smoke_wd_verb 0 account work
  assert_success
  printf '%s\n' "$SMOKE_WD_CNAME" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$SMOKE_WD_CNAME" > "$DOCKER_MOCK_DIR/ps_a_output"
  run cat "$CLEAT_CONFIG_DIR/box-accounts/$SMOKE_WD_CNAME"
  assert_line "work"
  run _smoke_wd_verb 1 egress status
  assert_success
  run _smoke_wd_verb 1 config --project --list
  assert_success
  # The list names the kit this project's box has.
  mkdir -p "$CLEAT_CONFIG_DIR/kits"
  printf 'plan-big-execute-small\n' > "$CLEAT_CONFIG_DIR/kits/$SMOKE_WD_CNAME"
  run _smoke_wd_verb "~main:" kit list
  assert_success
  # A kit turned on and off for this project's box, made later: its
  # selection file is the box's, written and then removed.
  rm -f "$CLEAT_CONFIG_DIR/kits/$SMOKE_WD_CNAME"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'y\n' > "$TEST_TEMP/yes"
  SMOKE_WD_IN="$TEST_TEMP/yes" run _smoke_wd_verb 0 kit plan-big-execute-small
  assert_success
  run cat "$CLEAT_CONFIG_DIR/kits/$SMOKE_WD_CNAME"
  assert_output --partial "plan-big-execute-small"
  SMOKE_WD_IN="$TEST_TEMP/yes" run _smoke_wd_verb 0 kit off
  assert_success
  run test -e "$CLEAT_CONFIG_DIR/kits/$SMOKE_WD_CNAME"
  assert_failure
  printf '%s\n' "$SMOKE_WD_CNAME" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$SMOKE_WD_CNAME" > "$DOCKER_MOCK_DIR/ps_a_output"
  # Egress turned off for this project's caged box, which is stopped: the
  # box is made again for this project.
  mkdir -p "$CLEAT_CONFIG_DIR/egress-boxes"
  printf '[egress]\nmode = strict\n' > "$CLEAT_CONFIG_DIR/egress-boxes/$SMOKE_WD_CNAME"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  run _smoke_wd_verb 1 egress off --yes
  assert_success
  run grep -E "^docker run .*--name $SMOKE_WD_CNAME .*-v $TEST_TEMP/project:/workspace" "$DOCKER_CALLS"
  assert_success
  printf '%s\n' "$SMOKE_WD_CNAME" > "$DOCKER_MOCK_DIR/ps_output"
  run _smoke_wd_verb 0 fork
  assert_success
  run _smoke_wd_verb "~to answer yes." trust
  assert_success
  run _smoke_wd_verb 1 trust --yes
  assert_success
  # After the approval: setup runs only what was approved.
  run _smoke_wd_verb 1 setup
  assert_success
  run _smoke_wd_verb 1 trust --show
  assert_success
  run _smoke_wd_verb 1 trust --list
  assert_success
  printf '[caps]\ngit\n' > "$TEST_TEMP/project/.cleat"
  run _smoke_wd_verb "~Wrote the approved version back to .cleat" trust --revert --yes
  assert_success
  run _smoke_wd_verb 1 untrust
  assert_success
  run _smoke_wd_verb 1 upgrade-claude
  assert_success
  run _smoke_wd_verb 0 ps
  assert_success
  run _smoke_wd_verb 0 storage
  assert_success
  # cleat open in each of its forms: the forward, the listing, the list of
  # forwards and the two closes.
  run _smoke_wd_verb 1 open 3000
  assert_success
  run _smoke_wd_verb 1 open
  assert_success
  run _smoke_wd_verb "~No forward is open for this project." open --list
  assert_success
  run _smoke_wd_verb "~No forward of port 3000 is open" open --close 3000
  assert_success
  run _smoke_wd_verb "~No forward is open for box" open --close --all
  assert_success
  run _smoke_wd_verb 0 browser origins
  assert_success
  run _smoke_wd_verb 0 clean
  assert_success
  run _smoke_wd_verb 0 prune
  assert_success
  run _smoke_wd_verb 0 build
  assert_success
  run _smoke_wd_verb 0 update
  assert_success
  run _smoke_wd_verb 1 stop
  assert_success
  run _smoke_wd_verb 1 rm
  assert_success
  run _smoke_wd_verb 0 stop-all
  assert_success
}

# A folder cleat cannot tell: PWD unset and the folder gone. Every verb of a
# project says so and stops. None goes on to name the box of an empty
# project, cleat--d41d8cd9 (the hash of nothing), or to write a file of it.
@test "smoke: with no folder it can tell no verb of a project goes on with an empty project" {
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$TEST_TEMP/gone"
  cd "$TEST_TEMP/gone"
  rmdir "$TEST_TEMP/gone"
  local v
  while IFS= read -r v; do
    : > "$DOCKER_CALLS"
    echo "cleat $v"
    # shellcheck disable=SC2086
    run _portable_timeout 20 env -u PWD PATH="$MOCK_BIN:$PATH" HOME="$HOME" \
      XDG_CONFIG_HOME="$XDG_CONFIG_HOME" DOCKER_CALLS="$DOCKER_CALLS" \
      DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" "$BASH" "$CLI" $v < /dev/null
    assert_failure 1
    assert_output --partial "cleat cannot tell which folder it was started in."
    run grep -F 'cleat--d41d8cd9' "$DOCKER_CALLS"
    assert_failure
  done << 'VERBS'
start
run
shell
login
logs
status
describe main x
session
account
egress
egress status
egress why example.com
egress off --yes
config
config --project --list
kit list
kit off
fork path
setup
trust
trust --yes
trust --show
trust --revert --yes
untrust
upgrade-claude
stop
rm
VERBS
  run find "$XDG_CONFIG_HOME" -name '*d41d8cd9*'
  assert_output ""
  cd "$TEST_TEMP"
}

@test "smoke: from the home folder cleat and cleat shell refuse and cleat stop stops its box" {
  local cname
  cname="$(_compute_cname "$HOME")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$HOME"
  run cleat_bin_timeout 20
  assert_failure 1
  assert_output --partial "Not starting a box of your home folder: it would write every file in it."
  assert_output --partial "Remove the box that is there with:"
  run cleat_bin_timeout 20 shell
  assert_failure 1
  assert_output --partial "Not starting a box of your home folder: it would write every file in it."
  run grep -E '^docker (run|create|start|exec) ' "$DOCKER_CALLS"
  assert_failure
  run cleat_bin_timeout 20 stop
  cd "$TEST_TEMP"
  assert_success
  run grep -E "^docker stop .*$cname" "$DOCKER_CALLS"
  assert_success
  # The folder that holds it, written with a doubled leading slash.
  cd "/$TEST_TEMP"
  run cleat_bin_timeout 20 run
  cd "$TEST_TEMP"
  assert_failure 1
  assert_output --partial "Not starting a box of a folder that holds your home folder."
  run grep -E '^docker (run|create|start|exec) ' "$DOCKER_CALLS"
  assert_failure
}

@test "smoke: from Cleat's config folder cleat refuses and cleat rm removes its box" {
  local x="$TEST_TEMP/xdgs" cname saved="$XDG_CONFIG_HOME"
  mkdir -p "$x/cleat"
  XDG_CONFIG_HOME="$x"
  cname="$(_compute_cname "$x")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$x"
  run cleat_bin_timeout 20
  assert_failure 1
  assert_output --partial "Not starting a box here: the box would write Cleat's own config."
  assert_output --partial "Run cleat from a project folder."
  run grep -E '^docker (run|create|start|exec) ' "$DOCKER_CALLS"
  assert_failure
  run cleat_bin_timeout 20 rm
  cd "$TEST_TEMP"
  XDG_CONFIG_HOME="$saved"
  assert_success
  run grep -E "^docker rm .*$cname" "$DOCKER_CALLS"
  assert_success
}

@test "smoke: from a folder that is gone stop still finds its box and run refuses" {
  local cname
  mkdir -p "$TEST_TEMP/gone"
  cname="$(_compute_cname "$TEST_TEMP/gone")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  standin_setup docker
  cd "$TEST_TEMP/gone"
  rmdir "$TEST_TEMP/gone"
  run standin_cleat 20 stop
  run grep -F "$cname" "$DOCKER_CALLS"
  assert_success
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  : > "$DOCKER_CALLS"
  run standin_cleat 20 run
  cd "$TEST_TEMP"
  assert_failure
  run grep -c '^docker run ' "$DOCKER_CALLS"
  assert_output "0"
}

@test "smoke: cleat start reaches the exec of claude with the host's --session-id under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 start
  refute_output --partial "unbound variable"
  refute_output --partial "command not found"
  run grep -E -e '--dangerously-skip-permissions --session-id [0123456789abcdef]{8}-[0123456789abcdef]{4}-4' "$DOCKER_CALLS"
  assert_success
}

@test "smoke: cleat resume --id zz and a bare --id end with status 1 under strict mode" {
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  run cleat_bin_timeout 10 resume --id zz
  assert_failure 1
  assert_output --partial "Not a session id"
  refute_output --partial "unbound variable"
  run cleat_bin_timeout 10 resume --id
  assert_failure 1
  assert_output --partial "needs a session id"
  refute_output --partial "unbound variable"
  run cleat_bin_timeout 10 resume --id 3f2a9c1e
  assert_failure 1
  assert_output --partial "No conversation of this box matches"
  refute_output --partial "unbound variable"
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "smoke: from the Claude folder cleat refuses and cleat rm removes its box" {
  local cname dir="$HOME/.claude"
  cname="$(_compute_cname "$dir")"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
  printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  cd "$dir"
  run cleat_bin_timeout 20
  assert_failure 1
  assert_output --partial "Not starting a box of your Claude folder: it would write every file in it."
  assert_output --partial "Remove the box that is there with: "
  run cleat_bin_timeout 20 rm
  cd "$TEST_TEMP"
  assert_success
  run grep -E "^docker rm .*$cname" "$DOCKER_CALLS"
  assert_success
}

# The real binary on a Mac: a box with a Claude folder of its own.
@test "smoke: cleat run, start, status and login run through on a Mac under strict mode" {
  local v cname
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  printf '{"statusLine":{"command":"~/.claude/line.sh"}}\n' > "$HOME/.claude/settings.json"
  pin_host_mac
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  cname="$(_compute_cname "$TEST_TEMP/project")"
  cd "$TEST_TEMP/project"
  for v in run start status login; do
    if [ "$v" = status ]; then
      # The box is there now.
      printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_output"
      printf '%s\n' "$cname" > "$DOCKER_MOCK_DIR/ps_a_output"
      mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' '/workspace\n/home/coder/.claude/settings.json'
    fi
    run cleat_bin_timeout 30 "$v"
    assert_success
    refute_output --partial "unbound variable"
    refute_output --partial "command not found"
    refute_output --partial "syntax error"
    if [ "$v" = run ]; then assert_output --partial "Your Claude settings name a file"; fi
  done
  run grep -c '^docker run .*/home/coder/.cleat-login' "$DOCKER_CALLS"
  assert_output "2"
  run grep -E '^docker run .*:/home/coder/[.]claude( |$)' "$DOCKER_CALLS"
  assert_failure 1
}

# The real binary against a box of an older Cleat on a Mac: every verb that
# enters or shows a box, with the box stopped, running and unread.
@test "smoke: a box of an older Cleat on a Mac ends no verb in a fault of the shell" {
  local cname v st how want
  pin_host_mac
  use_box_engine
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  printf '[setup]\ntrue\n' > "$TEST_TEMP/project/.cleat"
  export CLEAT_TRUST_SETUP=1
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mock_docker_top "UID PID CMD" "501 1 bash"
  cname="$(cd "$TEST_TEMP/project" && source "$CLI" >/dev/null 2>&1; container_name_for "$TEST_TEMP/project" main)"
  while read -r st how v want; do
    rm -rf "${BOX_ENGINE:?}/boxes" "$BOX_ENGINE/fail-inspect"
    engine_box "$cname" "$st" old
    echo "$TEST_TEMP/project" > "$BOX_ENGINE/boxes/$cname/project"
    [ "$how" = old ] || : > "$BOX_ENGINE/fail-inspect"
    run bash -c 'cd "$1" && shift && "$@" < /dev/null' _ "$TEST_TEMP/project" \
      env PATH="$MOCK_BIN:$PATH" "$CLI" "$v"
    echo "$st $how $v: $status"
    assert_equal "$status" "$want"
    refute_output --partial "unbound variable"
    refute_output --partial "command not found"
    refute_output --partial "syntax error"
  done << 'ROWS'
exited old start 0
exited old resume 0
exited old run 0
exited old claude 1
exited old shell 1
exited old login 1
exited old setup 1
exited old status 0
exited old ps 0
running old start 0
running old resume 0
running old run 0
running old claude 0
running old shell 0
running old login 0
running old setup 0
running old status 0
running old ps 0
exited unread start 1
exited unread resume 1
exited unread run 1
exited unread claude 1
exited unread shell 1
exited unread login 1
exited unread setup 1
exited unread status 0
exited unread ps 0
running unread start 0
running unread resume 0
running unread run 0
running unread claude 0
running unread shell 0
running unread login 0
running unread setup 0
running unread status 0
running unread ps 0
ROWS
}

@test "smoke: a launch refuses a name of the Claude folder that is a link under strict mode" {
  pin_box_linux_cli
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/dots" "$HOME/.claude"
  printf '' > "$DOCKER_MOCK_DIR/ps_output"
  printf '' > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  echo '{}' > "$TEST_TEMP/dots/settings.json"
  rm -rf "$HOME/.claude/settings.json" "$HOME/.claude/agents"
  ln -s "$TEST_TEMP/dots/settings.json" "$HOME/.claude/settings.json"
  ln -s "$TEST_TEMP/dots" "$HOME/.claude/agents"

  cd "$TEST_TEMP/project"
  local v
  for v in run start resume; do
    run cleat_bin_timeout 10 "$v"
    assert_failure 1
    refute_output --partial "unbound variable"
    refute_output --partial "syntax error"
    assert_output --partial "~/.claude/settings.json is a link. A box could replace it."
    assert_output --partial "Links there too: agents"
    assert_output --partial "then rerun."
  done
  run grep -c "^docker run " "$DOCKER_CALLS"
  assert_output "0"
}

# cleat_bin in a child shell that may write no file longer than <blocks>. The
# signal of that limit is ignored, so a write past it fails like any other
# write that is refused. 99 is a limit that could not be set.
_cleat_bin_write_limit() {               # <blocks> <args...>
  (
    trap '' XFSZ
    ulimit -f "$1" || exit 99
    shift
    cleat_bin "$@"
  )
}

@test "smoke: cleat egress deny says so where the config cannot be written" {
  local conf="$CLEAT_CONFIG_DIR/config" i
  {
    for i in {1000..2499}; do echo "# line $i of a config larger than what may be written"; done
    printf '[egress]\nmode = strict\ndeny = a.example.com\n'
  } > "$conf"
  cp "$conf" "$TEST_TEMP/before"
  # 64 blocks of 1024 bytes let every here-document of the verb through (bash
  # 3.2 keeps one in a file) and stop the config.
  run test "$(wc -c < "$conf")" -gt 65536
  assert_success
  run _cleat_bin_write_limit 64 egress deny b.example.com < /dev/null
  assert_failure 1
  assert_output --partial "Could not write"
  refute_output --partial "Saved"
  refute_output --partial "Now off"
  refute_output --partial "unbound variable"
  run cmp "$conf" "$TEST_TEMP/before"
  assert_success
  # The same call with no limit saves, so the limit alone was the reason.
  run cleat_bin egress deny b.example.com < /dev/null
  assert_success
  assert_output --partial "Saved"
  run grep -c '^deny = b.example.com$' "$conf"
  assert_output "1"
}

@test "smoke: cleat config says so where the config cannot be written" {
  local conf="$CLEAT_CONFIG_DIR/config" i
  # The new value is shorter than the old one, so an edit made from the first
  # 64 blocks of this file would fit the limit.
  {
    printf '[resources]\nmemory = 4096m\n[caps]\ngit\n'
    for i in {1000..2499}; do echo "# line $i of a config larger than what may be written"; done
    printf '[egress]\nmode = strict\ndeny = a.example.com\n'
  } > "$conf"
  cp "$conf" "$TEST_TEMP/before"
  run test "$(wc -c < "$conf")" -gt 65536
  assert_success
  run _cleat_bin_write_limit 64 config --memory 6g < /dev/null
  assert_failure 1
  assert_output --partial "Could not write"
  refute_output --partial "memory set"
  refute_output --partial "unbound variable"
  run cmp "$conf" "$TEST_TEMP/before"
  assert_success
  # The same call with no limit saves, so the limit alone was the reason.
  run cleat_bin config --memory 6g < /dev/null
  assert_success
  assert_output --partial "memory set to 6g"
  run grep -c '^memory = 6g$' "$conf"
  assert_output "1"
  run grep -c '^deny = a.example.com$' "$conf"
  assert_output "1"
}

@test "smoke: cleat kit says so where the config cannot be written" {
  local conf="$CLEAT_CONFIG_DIR/config" i
  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  {
    printf '[resources]\nmemory = 4096m\n[caps]\ngit\n'
    for i in {1000..2499}; do echo "# line $i of a config larger than what may be written"; done
    printf '[egress]\nmode = strict\ndeny = a.example.com\n'
  } > "$conf"
  cp "$conf" "$TEST_TEMP/before"
  run test "$(wc -c < "$conf")" -gt 65536
  assert_success
  # Nothing but the word done, so both models stay at their defaults.
  run _cleat_bin_write_limit 64 kit <<< "done"
  assert_failure 1
  assert_output --partial "Could not write"
  refute_output --partial "Models saved"
  refute_output --partial "unbound variable"
  run cmp "$conf" "$TEST_TEMP/before"
  assert_success
  # The same call with no limit saves, so the limit alone was the reason.
  run cleat_bin kit <<< "done"
  assert_success
  assert_output --partial "Models saved"
  run cmp "$conf" "$TEST_TEMP/before"
  assert_success
}
