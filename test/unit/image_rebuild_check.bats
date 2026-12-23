#!/usr/bin/env bats
# Tests for the on-start image-content drift prompt (_maybe_prompt_image_rebuild).
#
# The prompt is keyed to IMAGE CONTENT, not the CLI version. Each image carries a
# sh.cleat.image-spec integer (_IMAGE_SPEC_VERSION at build/publish time); the CLI
# prompts only when the local image's spec is STRICTLY OLDER than the spec it
# ships. A version-only release (no docker/ change) leaves the spec untouched, so
# it never nags, the whole point of the scheme.
#
# Pre-stamping images (built before sh.cleat.image-spec existed) carry no spec
# label. Their content is inferred from the version they were built at against
# _IMAGE_SPEC_INTRO_VERSION: at/after the intro is today's content (spec 1) and is
# silent; older is offered a refresh. An image with neither label is left alone.
#
# On accept it PULLS the released multi-arch image for this version, falling back
# to a local build only when the prebuilt image isn't published.

load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  # Decision logic is what we test, not image_exists / acquisition / docker.
  image_exists() { return 0; }
  # The acquisition chain on accept is `_do_pull "$VERSION" || _do_build`. Mock
  # both halves so we can assert pull-is-tried-first and the build fallback.
  _do_pull() { echo "PULL_CALLED $*"; return 0; }
  _do_build() { echo "BUILD_CALLED"; }
  # Default: no existing container (accept path skips the rm block).
  container_exists() { return 1; }
  is_running() { return 1; }
  # Fresh guard per test (the real global persists once set).
  _REBUILD_PROMPTED=0
  # Tests pin both knobs explicitly so they don't drift as the maintainer bumps
  # the real _IMAGE_SPEC_VERSION over time.
  _IMAGE_SPEC_VERSION=5
  _IMAGE_SPEC_INTRO_VERSION="0.16.3"
  # Default: no spec label and no version label unless a test sets them, so the
  # base case is fail-open (nothing to compare).
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo ""; }
}

teardown() { _common_teardown; }

# ── guards ───────────────────────────────────────────────────────────────────

@test "rebuild prompt: silent on a non-interactive non-TTY run" {
  _image_spec_version() { echo "1"; }   # older than spec 5
  # Do NOT override _is_tty: false under bats.
  run _maybe_prompt_image_rebuild "cleat-x-12345678"
  assert_success
  refute_output --partial "PULL_CALLED"
  refute_output --partial "BUILD_CALLED"
  refute_output --partial "out of date"
}

@test "rebuild prompt: silent when no image exists" {
  _is_tty() { return 0; }
  image_exists() { return 1; }
  _image_spec_version() { echo "1"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678"
  assert_success
  refute_output --partial "out of date"
}

# ── spec path: explicit sh.cleat.image-spec label ─────────────────────────────

@test "rebuild prompt: silent when the image spec matches the CLI spec" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "5"; }   # == _IMAGE_SPEC_VERSION
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
}

@test "rebuild prompt: does NOT nag when the image spec is NEWER than the CLI" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "9"; }   # a dev image pulled ahead of the CLI
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
  refute_output --partial "BUILD_CALLED"
}

@test "rebuild prompt: PROMPTS when the image spec is older than the CLI" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "2"; }   # < _IMAGE_SPEC_VERSION (5)
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
}

@test "rebuild prompt: the headline above the question is folded for a person at a window of 80 columns" {
  # 104 columns with its mark. Until 2026-11 a window of 80 broke it at its
  # edge, in the middle of a word, right above a question that was folded at
  # its spaces.
  _is_tty() { return 0; }
  _term_size() { printf '24 80'; }
  _image_spec_version() { echo "2"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Cleat image is out of date: its setup predates this release (image content"
  assert_line --index 1 "    changed, not just the version)"
  # The question under it is folded as well: its second row fills the
  # window, so the bracket stands on a row of its own at four spaces.
  assert_line --index 4 "    [Y/n] "
}

@test "rebuild prompt: a malformed spec label fails open and never nags" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "not-a-number"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
}

@test "rebuild prompt: an older leading-zero spec label prompts with no octal stderr leak" {
  # 08/09 are invalid octal: a bare integer test would print "value too great
  # for base" to stderr on the otherwise-silent start path. Base-10 forcing keeps
  # the comparison correct (8 < 9 prompts) and clean.
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=9
  _image_spec_version() { echo "08"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
  refute_output --partial "value too great"
}

@test "rebuild prompt: a newer leading-zero spec label stays silent with no octal stderr leak" {
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=5
  _image_spec_version() { echo "08"; }   # base-10 8, newer than 5
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "value too great"
  refute_output --partial "PULL_CALLED"
}

# ── legacy path: no spec label, content inferred from the build version ───────

@test "rebuild prompt: a pre-stamping image at the intro version stays silent" {
  # The migration guarantee: an image built at the last content change carries
  # today's content (spec 1). With the CLI also at spec 1, the cutover to this
  # scheme forces NO recreate. (Pin the CLI to spec 1 to model the cutover.)
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=1
  _image_spec_version() { echo ""; }            # pre-stamping image
  _image_cleat_version() { echo "0.16.3"; }     # == _IMAGE_SPEC_INTRO_VERSION
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
}

@test "rebuild prompt: a pre-stamping image newer than the intro stays silent" {
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=1
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo "0.16.5"; }     # > intro, same content
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
}

@test "rebuild prompt: a pre-stamping image older than the intro is offered a refresh" {
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=1
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo "0.16.2"; }     # < intro: genuinely older content
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
}

@test "rebuild prompt: a pre-stamping image far older than the intro is offered a refresh" {
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=1
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo "0.0.1"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
}

@test "rebuild prompt: a pre-stamping legacy image is still refreshed under a later CLI spec" {
  # Guards the false-negative the design review flagged: a legacy image must not
  # be grandfathered forever. With the CLI now at spec 7 and a label-less image
  # whose version maps to spec 1, the gap is detected and a refresh is offered.
  _is_tty() { return 0; }
  _IMAGE_SPEC_VERSION=7
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo "0.16.5"; }     # >= intro: inferred spec 1 < 7
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
}

@test "rebuild prompt: an image with neither spec nor version label fails open" {
  _is_tty() { return 0; }
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo ""; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  refute_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
}

# ── prompt + action ───────────────────────────────────────────────────────────

@test "rebuild prompt: shows the drift and PULLS this version on accept" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }   # older content
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  assert_output --partial "out of date"
  assert_output --partial "v${VERSION}"
  # Pulls the prebuilt image for THIS version: a download, not a local rebuild.
  assert_output --partial "PULL_CALLED ${VERSION}"
  refute_output --partial "BUILD_CALLED"
}

@test "rebuild prompt: falls back to a local build when the pull fails" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }
  _do_pull() { echo "PULL_CALLED $*"; return 1; }   # prebuilt image not available
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  assert_output --partial "PULL_CALLED ${VERSION}"
  assert_output --partial "BUILD_CALLED"
}

@test "rebuild prompt: empty answer defaults to yes" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< ""
  assert_success
  assert_output --partial "PULL_CALLED"
  # The end of input is not an Enter: it is a no and nothing is acquired.
  _REBUILD_PROMPTED=0
  run _maybe_prompt_image_rebuild "cleat-x-12345678" < /dev/null
  assert_success
  assert_output --partial "Refresh the image now?"
  refute_output --partial "PULL_CALLED"
  refute_output --partial "BUILD_CALLED"
}

@test "rebuild prompt: declining does NOT acquire a new image" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  assert_output --partial "out of date"
  refute_output --partial "PULL_CALLED"
  refute_output --partial "BUILD_CALLED"
}

@test "rebuild prompt: on accept, an existing container is removed so it recreates" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }
  container_exists() { return 0; }
  is_running() { return 1; }

  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y"
  assert_success
  assert_output --partial "PULL_CALLED"
  run docker_calls
  assert_output --partial "rm -f cleat-x-12345678"
}

@test "rebuild prompt: on accept, the container's stale run-dir is wiped" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }
  container_exists() { return 0; }
  is_running() { return 1; }
  # A leftover overlay/clip/hooks dir must be cleared so the recreated container
  # doesn't bind a stale source.
  mkdir -p "$CLEAT_RUN_DIR/cleat-x-12345678/settings"
  echo '{}' > "$CLEAT_RUN_DIR/cleat-x-12345678/settings/settings.json"

  _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "y" >/dev/null
  [[ ! -d "$CLEAT_RUN_DIR/cleat-x-12345678" ]] \
    || { echo "REGRESSION: run-dir not removed on rebuild-recreate"; return 1; }
}

@test "rebuild prompt: runs at most once per process" {
  _is_tty() { return 0; }
  _image_spec_version() { echo "1"; }

  _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n" >/dev/null
  # Second call in the same process must short-circuit (guard set).
  run _maybe_prompt_image_rebuild "cleat-x-12345678" <<< "n"
  assert_success
  refute_output --partial "out of date"
}

# ── the box's own image (image round H) ───────────────────────────────────────
# A box keeps the container it was made from. The local image may be current
# while a box of another project still runs the old content. The box's own
# sh.cleat.image-spec rides the inspect of _container_config_hash, the spec=
# line. These tests set that reply and run what a start runs in its order:
# the drift read, the image check, the reaper question.

CN="cleat-x-12345678"

# The reply of the one inspect a launch makes: a config hash of no current
# format (so the drift question stays out), the egress line, the spec line.
box_reply() {                            # <spec line value, or "none" for no spec line>
  if [ "$1" = none ]; then
    BOX_REPLY="legacy-hash"$'\n'"egress="
  else
    BOX_REPLY="legacy-hash"$'\n'"egress="$'\n'"spec=$1"
  fi
}

box_launch() {
  _resolve_config_drift "$CN" ""
  _maybe_prompt_image_rebuild "$CN"
  _maybe_prompt_init_recreate "$CN"
}

box_setup() {
  _container_config_hash() { printf '%s\n' "$BOX_REPLY"; }
  container_exists() { return 0; }
  is_running() { return 1; }
  _is_tty() { return 0; }
  _is_interactive() { return 0; }
  _ui_drain() { :; }
  # The image on the machine is current: spec 5 as the CLI's in this file.
  _image_spec_version() { echo "5"; }
  # The reaper reads HostConfig: this box has its reaper.
  mock_docker_inspect '{"Init":true}'
  box_reply 4
}

box_memo() { printf '%s' "${CLEAT_RUN_DIR:?}/${CN:?}/image-declined"; }

strip_colour() { sed $'s/\033\\[[0-9;]*m//g' <<< "$1"; }

# The output of the last run without its colours, its lines as bats keeps
# them (no blank ones).
plain_output() {
  local _l
  output="$(strip_colour "$output")"
  lines=()
  while IFS= read -r _l; do
    if [ -n "$_l" ]; then lines+=("$_l"); fi
  done <<< "$output"
}

# What a launch prints without its colours, its status kept.
box_launch_plain() {
  local rc=0
  box_launch > "$TEST_TEMP/launch.out" 2>&1 || rc=$?
  strip_colour "$(cat "$TEST_TEMP/launch.out")"
  return "$rc"
}

@test "box image: an older box under a current image is asked, the frame says what goes and a yes removes it" {
  box_setup
  _SETUP_TRUSTED=1
  run box_launch_plain <<< "y"
  assert_success
  # A blank line above the frame. bats leaves blank lines out of its lines.
  assert_equal "${output:0:3}" $'\n  '
  assert_line --index 0 "  ▸ Box $CN was made from an older Cleat image"
  assert_line --index 1 "    Recreating it puts this release's image under it."
  assert_line --index 2 "    The project, the login and the conversations stay."
  assert_line --index 3 "    What was installed or updated in the box goes and its [setup] runs again."
  # The answer comes from a pipe here, so the receipt follows on its row.
  assert_line --index 4 "    Recreate $CN now? [Y/n]   ▸ Recreating $CN on the current image."
  refute_output --partial "PULL_CALLED"
  refute_output --partial "out of date"
  run docker_calls
  assert_output --partial "rm -f $CN"
}

@test "box image: without an approved setup the row of what goes is the first half" {
  box_setup
  _SETUP_TRUSTED=0
  run box_launch_plain <<< "n"
  assert_success
  assert_line --index 3 "    What was installed or updated in the box goes."
  refute_output --partial "[setup]"
}

@test "box image: Enter alone answers yes" {
  box_setup
  run box_launch_plain <<< ""
  assert_success
  run docker_calls
  assert_output --partial "rm -f $CN"
}

@test "box image: a no keeps the box, says so once and remembers it for this spec" {
  box_setup
  run box_launch_plain <<< "n"
  assert_success
  assert_output --partial "[Y/n]   ▸ Kept $CN. Recreate when ready: cleat rm && cleat"
  run docker_calls
  refute_output --partial "rm -f $CN"
  run cat "$(box_memo)"
  assert_output "5
0"
}

@test "box image: the end of input at the bracket removes nothing and remembers nothing" {
  box_setup
  run box_launch_plain < /dev/null
  assert_success
  assert_output --partial "Recreate"
  run docker_calls
  refute_output --partial "rm -f $CN"
  run test -e "$(box_memo)"
  assert_failure
}

@test "box image: a key typed before the question is no answer to it" {
  box_setup
  # The drain takes what waits before the question: here the first line.
  # The question drains once more as it is drawn (P3 of round Q), with
  # nothing typed since: the stand-in takes a line at its first call only.
  _ui_drain() { local _typed; [ -z "${_IR_DRAINED:-}" ] || return 0; _IR_DRAINED=1; IFS= read -r _typed || true; }
  run box_launch_plain <<< $'y\nn'
  assert_success
  run docker_calls
  refute_output --partial "rm -f $CN"
  run cat "$(box_memo)"
  assert_output "5
0"
}

@test "box image: a remembered no of this spec gives the kept line on three launches, then nothing" {
  box_setup
  mkdir -p "$CLEAT_RUN_DIR/$CN"
  printf '5\n0\n' > "$(box_memo)"
  run box_launch_plain <<< "y"
  assert_success
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate when ready: cleat rm && cleat"
  run cat "$(box_memo)"
  assert_output "5
1"
  printf '5\n2\n' > "$(box_memo)"
  run box_launch_plain <<< "y"
  assert_output --partial "runs on an older Cleat image"
  run cat "$(box_memo)"
  assert_output "5
3"
  run box_launch_plain <<< "y"
  assert_success
  assert_output ""
  run docker_calls
  refute_output --partial "rm -f $CN"
}

@test "box image: a remembered no of an older spec, a memo that is a link and a memo of junk are asked again" {
  box_setup
  mkdir -p "$CLEAT_RUN_DIR/$CN" "$TEST_TEMP/elsewhere"
  printf '4\n0\n' > "$(box_memo)"
  run box_launch_plain <<< "n"
  assert_output --partial "Recreate $CN now?"
  printf '5\n2\n' > "$TEST_TEMP/elsewhere/memo"
  rm -f "$(box_memo)"
  ln -s "$TEST_TEMP/elsewhere/memo" "$(box_memo)"
  run box_launch_plain <<< "n"
  assert_output --partial "Recreate $CN now?"
  # Nothing is read or written through the link.
  run cat "$TEST_TEMP/elsewhere/memo"
  assert_output "5
2"
  rm -f "$(box_memo)"
  printf '5\nnone\n' > "$(box_memo)"
  run box_launch_plain <<< "n"
  assert_output --partial "Recreate $CN now?"
}

@test "box image: off a terminal one line names the recreate, nothing is asked or remembered" {
  box_setup
  _is_interactive() { return 1; }
  run box_launch_plain <<< "y"
  assert_success
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat"
  run docker_calls
  refute_output --partial "rm -f $CN"
  run test -e "$(box_memo)"
  assert_failure
  # stdout no terminal either: the same line and no question of the image.
  _is_tty() { return 1; }
  run box_launch_plain <<< "y"
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat"
}

@test "box image: a box equal, newer, malformed or without the line stays silent" {
  box_setup
  local v
  for v in 5 6 05 x7 "" "4 " 99999999999 none; do
    box_reply "$v"
    run box_launch_plain <<< "y"
    assert_success
    assert_output ""
  done
  run docker_calls
  refute_output --partial "rm -f $CN"
}

@test "box image: a box with no spec label is silent whatever its version label says" {
  box_setup
  box_reply ""
  local v
  # The version label of a container is the CLI's at its create, never the
  # image's: it is not read, before the anchor, after it or absent.
  for v in 0.15.0 1.6.0 ""; do
    # One blob answers every inspect: the reaper's read finds its reaper.
    printf '{"Init":true} sh.cleat.version=%s\n' "$v" > "$DOCKER_MOCK_DIR/inspect_output"
    run box_launch_plain <<< "y"
    assert_success
    assert_output ""
  done
  run docker_calls
  refute_output --partial "sh.cleat.version"
}

@test "box image: a local image older than the CLI gets today's question only" {
  box_setup
  _image_spec_version() { echo "3"; }
  box_reply 2
  run box_launch_plain <<< "n"
  assert_success
  assert_output --partial "Cleat image is out of date"
  refute_output --partial "older Cleat image"
  refute_output --partial "Recreate $CN now?"
  # Off a terminal: silent, since a recreate could not help.
  _is_tty() { return 1; }
  _is_interactive() { return 1; }
  run box_launch_plain <<< "n"
  assert_success
  assert_output ""
}

@test "box image: a local image with no label is silence" {
  box_setup
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo ""; }
  run box_launch_plain <<< "y"
  assert_success
  assert_output ""
  _is_tty() { return 1; }
  _is_interactive() { return 1; }
  run box_launch_plain <<< "y"
  assert_output ""
}

@test "box image: beside another question of the launch it is not asked, the kept line says it" {
  box_setup
  _LAUNCH_ASKED=1
  run box_launch_plain <<< "y"
  assert_success
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate when ready: cleat rm && cleat"
  run test -e "$(box_memo)"
  assert_failure
}

@test "box image: a declined drift question holds it back, a drift yes leaves nothing to ask" {
  box_setup
  _egress_resolve() { _EG_MODE=off; }
  compute_config_fingerprint() { echo "now"; }
  BOX_REPLY="v${_CONFIG_FP_VERSION}:before"$'\n'"egress="$'\n'"spec=4"
  run box_launch_plain <<< $'n\ny'
  assert_success
  assert_output --partial "Config changed"
  assert_line "  ▸ $CN runs on an older Cleat image. Recreate when ready: cleat rm && cleat"
  run docker_calls
  refute_output --partial "rm -f $CN"
  # A yes removes the box: what was read of it is of no box now.
  run box_launch_plain <<< $'y\ny'
  assert_success
  refute_output --partial "older Cleat image"
}

@test "box image: a running box with a live Claude session is named, never stopped" {
  box_setup
  is_running() { return 0; }
  mock_docker_top "UID PID PPID C STIME TTY TIME CMD" "1000 10 1 0 10:00 ? 00:00:01 claude --dangerously-skip-permissions"
  run box_launch_plain <<< "y"
  assert_success
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it once its sessions end: cleat rm && cleat"
  run docker_calls
  refute_output --partial "stop $CN"
  refute_output --partial "rm -f $CN"
  # A process table that cannot be read reads as live.
  printf '' > "$DOCKER_MOCK_DIR/top_output"
  run box_launch_plain <<< "y"
  assert_output --partial "once its sessions end"
}

@test "box image: a live forward of cleat open holds the question back" {
  box_setup
  _box_has_live_forward() { [ "$1" = "$CN" ]; }
  run box_launch_plain <<< "y"
  assert_success
  assert_output --partial "once its sessions end"
  run docker_calls
  refute_output --partial "rm -f $CN"
}

# A marker of a session in the box, as cleat shell writes it, for <pid>.
box_shell_marker() {                     # <pid>
  mkdir -p "$CLEAT_RUN_DIR/$CN"
  printf 'kind=shell\ngen=%s\n' "$_HELPER_GEN" > "$CLEAT_RUN_DIR/$CN/.attached.$1"
}

# A pid that is gone: a child already waited for.
box_dead_pid() { local p; sleep 0.01 & p=$!; wait "$p" 2>/dev/null || true; echo "$p"; }

@test "box image: a shell of cleat shell open in the box holds the question back, a stale marker does not" {
  box_setup
  is_running() { return 0; }
  # No Claude process in the box: only the shell a cleat shell opened.
  mock_docker_top "UID PID PPID C STIME TTY TIME CMD" "1000 1 0 0 10:00 ? 00:00:00 /sbin/docker-init -- sleep infinity" "1000 20 0 0 10:00 pts/0 00:00:00 bash"
  # The parent of this test lives as long as the test does.
  box_shell_marker "$PPID"
  run box_launch_plain <<< "y"
  assert_success
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it once its sessions end: cleat rm && cleat"
  run docker_calls
  refute_output --partial "stop $CN"
  refute_output --partial "rm -f $CN"
  # The marker of a session that ended without its cleanup holds nothing back.
  rm -f "$CLEAT_RUN_DIR/$CN/.attached.$PPID"
  box_shell_marker "$(box_dead_pid)"
  run box_launch_plain <<< "y"
  assert_success
  assert_output --partial "Recreate $CN now?"
  run docker_calls
  assert_output --partial "rm -f $CN"
}

@test "box image: cleat claude beside an open shell of the box names it and stops nothing" {
  box_setup
  is_running() { return 0; }
  mock_docker_top "UID PID PPID C STIME TTY TIME CMD" "1000 20 0 0 10:00 pts/0 00:00:00 bash"
  box_shell_marker "$PPID"
  _resolve_config_drift "$CN" ""
  run _box_image_branch "$CN" claude <<< "y"
  assert_success
  plain_output
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it once its sessions end: cleat rm && cleat"
  run docker_calls
  refute_output --partial "stop $CN"
  refute_output --partial "rm -f $CN"
}

@test "box image: a running box with no session is stopped before its removal on a yes" {
  box_setup
  is_running() { return 0; }
  mock_docker_top "UID PID PPID C STIME TTY TIME CMD" "1000 1 0 0 10:00 ? 00:00:00 /sbin/docker-init -- sleep infinity"
  run box_launch_plain <<< "y"
  assert_success
  run docker_calls
  assert_output --partial "stop $CN"
  assert_output --partial "rm -f $CN"
}

@test "box image: a refusal the recreate would meet keeps the box, a caged box gets its gateway image first" {
  box_setup
  _egress_refuse_before_recreate() { echo "REFUSED"; return 1; }
  run box_launch <<< "y"
  assert_failure
  assert_output --partial "REFUSED"
  refute_output --partial "Recreate $CN now?"
  run docker_calls
  refute_output --partial "rm -f $CN"
  _egress_refuse_before_recreate() { _EG_BEFORE_CAGED=1; return 0; }
  _egress_gateway_image_ensure() { echo "docker GATEWAY-IMAGE-ENSURED" >> "$DOCKER_CALLS"; }
  run box_launch_plain <<< "y"
  assert_success
  run grep "GATEWAY-IMAGE-ENSURED\|rm -f $CN" "$DOCKER_CALLS"
  assert_line --index 0 --partial "GATEWAY-IMAGE-ENSURED"
  assert_line --index 1 --partial "rm -f $CN"
}

@test "box image: a box with its own egress file is asked once a release and its words say so" {
  box_setup
  mkdir -p "$_EGRESS_BOXES_DIR"
  : > "$_EGRESS_BOXES_DIR/$CN"
  local rel
  rel="$(_box_image_memo_key 1)"
  run box_launch_plain <<< "n"
  assert_success
  assert_output --partial "[Y/n]   ▸ Kept $CN. The next release offers the recreate again."
  refute_output --partial "cleat rm"
  run cat "$(box_memo)"
  assert_output "$rel
0"
  # The next launch of this release: the kept line, no question.
  run box_launch_plain <<< "y"
  assert_output "  ▸ $CN runs on an older Cleat image. The next release offers the recreate again."
  # Off a terminal with no memo: a start at a terminal offers it.
  rm -f "$(box_memo)"
  _is_interactive() { return 1; }
  run box_launch_plain <<< "y"
  assert_output "  ▸ $CN runs on an older Cleat image. A start at a terminal offers the recreate."
  # A no of an earlier release is asked again.
  _is_interactive() { return 0; }
  printf '%s\n0\n' "$(( rel - 1 ))" > "$(box_memo)"
  run box_launch_plain <<< "n"
  assert_output --partial "Recreate $CN now?"
}

@test "box image: the release key of a box with its own egress file is one number of the release" {
  VERSION="1.7.0"
  run _box_image_memo_key 1
  assert_output "1007000"
  VERSION="12.3.45-rc1"
  run _box_image_memo_key 1
  assert_output "12003045"
  run _box_image_memo_key 0
  assert_output "5"
}

@test "box image: a fork box is never asked and never named at a launch" {
  box_setup
  mkdir -p "$CLEAT_BOXES_DIR"
  : > "$CLEAT_BOXES_DIR/$CN.fork"
  run box_launch_plain <<< "y"
  assert_success
  assert_output ""
  run docker_calls
  refute_output --partial "rm -f $CN"
  run test -f "$CLEAT_BOXES_DIR/$CN.fork"
  assert_success
}

@test "box image: a named box is named in the words of its own recreate" {
  box_setup
  _BOX=feat
  _is_interactive() { return 1; }
  run box_launch_plain <<< "y"
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it at a terminal: cleat rm feat && cleat start feat"
}

@test "box image: the reaper does not ask the same recreate after the box question" {
  box_setup
  # A box without the reaper as well.
  mock_docker_inspect '{"Init":false}'
  run box_launch_plain <<< $'n\ny'
  assert_success
  assert_output --partial "Recreate $CN now?"
  refute_output --partial "predates the zombie reaper"
  run docker_calls
  refute_output --partial "rm -f $CN"
}

@test "box image: a no at the box question holds back the egress recreate offer of the same launch" {
  box_setup
  # The offer the egress gate makes when a caged box's create-time facts are
  # wrong, as a start on a terminal reaches it.
  _egress_on_terminal() { return 0; }
  _RESOLVED_PROJECT="$TEST_TEMP/p"
  mkdir -p "$_RESOLVED_PROJECT"
  cmd_run() { echo "CMD_RUN"; }
  # The offer asks only in the shell of the launch, never in a subshell, so
  # it runs here with its output in a file.
  # In a launch that asked nothing before it, the offer asks.
  _LAUNCH_ASKED=0
  _egress_recreate_offer "$CN" start > "$TEST_TEMP/o1.out" 2>&1 <<< "n" || true
  run cat "$TEST_TEMP/o1.out"
  assert_output --partial "under the policy now?"
  # A no at the box question first, in this shell as a launch runs it.
  _resolve_config_drift "$CN" ""
  _maybe_prompt_image_rebuild "$CN" > "$TEST_TEMP/q.out" 2>&1 <<< "n"
  run strip_colour "$(cat "$TEST_TEMP/q.out")"
  assert_output --partial "Recreate $CN now?"
  assert_output --partial "Kept $CN."
  # Then the offer of the same launch is not asked: the same recreate once.
  local rc=0
  _egress_recreate_offer "$CN" start > "$TEST_TEMP/o2.out" 2>&1 <<< "y" || rc=$?
  run echo "$rc"
  assert_output "1"
  run cat "$TEST_TEMP/o2.out"
  refute_output --partial "under the policy now?"
  refute_output --partial "CMD_RUN"
  run docker_calls
  refute_output --partial "rm -f $CN"
}

@test "box image: cleat claude names an older box and never asks" {
  box_setup
  _resolve_config_drift "$CN" ""
  run _box_image_branch "$CN" claude <<< "y"
  assert_success
  plain_output
  assert_output "  ▸ $CN runs on an older Cleat image. Recreate it once its sessions end: cleat rm && cleat"
  run docker_calls
  refute_output --partial "rm -f $CN"
}

# A stand-in first on the PATH that answers the two reads of an image spec,
# the image's (WRAP_IMG_SPEC) and the box's own label read of cleat status
# (WRAP_BOX_SPEC) and the launch's one inspect with the spec line
# (WRAP_BOX_SPEC as its spec=). It says of the box that it has a Claude folder
# of its own, as a Mac makes it now. Every call is recorded as the stub records.
# Everything else goes to the stub of the test tree.
spec_wrapper() {
  local real
  real="$(command -v docker)"
  mkdir -p "$TEST_TEMP/wrap"
  cat > "$TEST_TEMP/wrap/docker" <<STUB
#!/bin/bash
case "\$1 \$4" in
  'inspect {{index .Config.Labels "sh.cleat.image-spec"}}')
    echo "docker \$*" >> "\$DOCKER_CALLS"; echo "\$WRAP_IMG_SPEC"; exit 0 ;;
  'inspect {{range \$k, \$v := .Config.Labels}}{{if eq \$k "sh.cleat.image-spec"}}{{\$v}}{{end}}{{end}}')
    echo "docker \$*" >> "\$DOCKER_CALLS"; echo "\$WRAP_BOX_SPEC"; exit 0 ;;
  'inspect {{index .Config.Labels "sh.cleat.config-hash"}}{{"\\n"}}egress={{range \$k, \$v := .Config.Labels}}{{if eq \$k "sh.cleat.egress-hash"}}1{{end}}{{end}}{{"\\n"}}spec={{range \$k, \$v := .Config.Labels}}{{if eq \$k "sh.cleat.image-spec"}}{{\$v}}{{end}}{{end}}')
    echo "docker \$*" >> "\$DOCKER_CALLS"; printf 'legacy\\negress=\\nspec=%s\\n' "\$WRAP_BOX_SPEC"; exit 0 ;;
esac
case "\$1 \$3" in
  'inspect {{range .Mounts}}{{.Destination}}{{"\\n"}}{{end}}')
    echo "docker \$*" >> "\$DOCKER_CALLS"; printf '%s\\n' /workspace /home/coder/.claude/settings.json; exit 0 ;;
esac
exec "$real" "\$@"
STUB
  chmod +x "$TEST_TEMP/wrap/docker"
  PATH="$TEST_TEMP/wrap:$PATH"
  export WRAP_IMG_SPEC="$_IMAGE_SPEC_VERSION" WRAP_BOX_SPEC="$_IMAGE_SPEC_VERSION"
  # The readers of the image as the CLI has them: the setup of this file
  # stands them in for the image branch's tests.
  _image_spec_version() { docker inspect "$IMAGE_NAME" --format '{{index .Config.Labels "sh.cleat.image-spec"}}' 2>/dev/null || echo ""; }
  _image_cleat_version() { echo ""; }
  P="$TEST_TEMP/projects/p"
  mkdir -p "$P"
  PCN="$(container_name_for "$P")"
  mock_docker_ps "$PCN"
  mock_docker_ps_a "$PCN"
  mkdir -p "$CLEAT_RUN_DIR/${PCN}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${PCN}/settings/settings.json"
  # The reaper's read finds its reaper.
  mock_docker_inspect '{"Init":true}'
}

@test "box image: cleat status names a box older than a current image, once, in plain text off a terminal" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  run cmd_status "$P"
  assert_success
  assert_line "  Box image: ● older than this release"
  assert_line "             Recreate when ready: cleat rm && cleat"
  refute_output --partial "(recreate"
  run grep -c "sh.cleat.image-spec\"}}{{\$v}}" "$DOCKER_CALLS"
  assert_output "1"
  # On a terminal the same words, the label bold, the remedy dim, no amber.
  _is_tty() { return 0; }
  run cmd_status "$P"
  assert_output --partial "Box image:"
  assert_output --partial $'             \033[2mRecreate when ready:'
  refute_output --partial $'\033[38;5;214m● older'
  plain_output
  assert_line "  Box image: ● older than this release"
  assert_line "             Recreate when ready: cleat rm && cleat"
}

@test "box image: cleat status says nothing of a box that is current or of a local image that is older" {
  spec_wrapper
  run cmd_status "$P"
  assert_success
  refute_output --partial "Box image:"
  WRAP_BOX_SPEC=4
  WRAP_IMG_SPEC=4
  run cmd_status "$P"
  refute_output --partial "Box image:"
  WRAP_IMG_SPEC=""
  run cmd_status "$P"
  refute_output --partial "Box image:"
}

@test "box image: the status row of a box with its own egress file never tells it to drop that file" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  mkdir -p "$_EGRESS_BOXES_DIR"
  : > "$_EGRESS_BOXES_DIR/$PCN"
  run cmd_status "$P"
  assert_line "  Box image: ● older than this release"
  assert_line "             A start at a terminal offers the recreate."
  refute_output --partial "cleat rm"
  # A no of an earlier release changes nothing.
  _box_image_memo_write "$PCN" "$(( $(_box_image_memo_key 1) - 1 ))" 0
  run cmd_status "$P"
  assert_line "             A start at a terminal offers the recreate."
}

@test "box image: the status row of a box with its own egress file after a no of this release names the next release" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  mkdir -p "$_EGRESS_BOXES_DIR"
  : > "$_EGRESS_BOXES_DIR/$PCN"
  _box_image_memo_write "$PCN" "$(_box_image_memo_key 1)" 3
  run cmd_status "$P"
  assert_success
  assert_line "  Box image: ● older than this release"
  assert_line "             The next release offers the recreate again."
  refute_output --partial "A start at a terminal"
  # The same on a terminal, dim.
  _is_tty() { return 0; }
  run cmd_status "$P"
  assert_output --partial $'             \033[2mThe next release offers the recreate again.'
}

@test "box image: the status row of a named box names its own recreate on the row under the label" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  _BOX=feat-a
  run _status_box_image_row "$PCN"
  assert_success
  assert_line --index 0 "  Box image: ● older than this release"
  assert_line --index 1 "             Recreate when ready: cleat rm feat-a && cleat start feat-a"
  assert_equal "${#lines[@]}" 2
}

# The rows of _status_box_image_row of a box named <n> b's, on a terminal of
# 80 columns, without colour: every row wider than 78 columns and every row
# under the label that does not stand at column 14, into OVER.
status_rows_over() {                     # <n>
  local name="" out row
  while [ "${#name}" -lt "$1" ]; do name="${name}b"; done
  _BOX="$name"
  out="$(_status_box_image_row "$PCN")"
  out="$(strip_colour "$out")"
  OVER=""
  while IFS= read -r row; do
    case "$row" in "  Box image: "*) continue ;; esac
    if [ "${#row}" -gt 78 ]; then OVER+="$1:${#row} "; fi
    case "$row" in "             "[!\ ]*) ;; *) OVER+="$1:col " ;; esac
  done <<< "$out"
}

@test "box image: the rows of cleat status fit 78 columns at a window of 80 at every box name" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  _is_tty() { return 0; }
  _term_size() { echo "24 80"; }
  local n all=""
  n=1
  while [ "$n" -le 31 ]; do
    status_rows_over "$n"
    all+="$OVER"
    n=$((n + 1))
  done
  assert_equal "$all" ""
  # The main box and a box with its own egress file, the same.
  _BOX=""
  run _status_box_image_row "$PCN"
  plain_output
  assert_line --index 1 "             Recreate when ready: cleat rm && cleat"
  assert_equal "${#lines[@]}" 2
  # The label row is the same at every name, 38 columns.
  assert_line --index 0 "  Box image: ● older than this release"
}

@test "box image: a launch of a box that is current makes the docker calls of the release before it" {
  # Counted on the base f52aaa3 with the same stand-ins (its inspect answers
  # two lines): a start 8, a resume 9, cleat claude 7 and cleat shell 4,
  # each off a terminal with a running box. cleat status made 7 there and
  # makes one inspect of the box more for its row.
  # Those are the counts of a Linux host, which reads the docker context once
  # for the box's uid. A Mac host keeps its own ids (the gate of
  # _box_identity) and makes one call fewer in each verb that asks for the
  # uid. It makes one of its own in each verb that opens Claude: the list of
  # boxes that mount the whole Claude folder, asked once a launch. Every verb
  # reads the mounts of the box itself once, for how it was made. So a start
  # makes 9, a resume 10, cleat claude 8 and cleat shell 4. cleat status makes
  # both calls and its 8. Both hosts are pinned and counted here, on every
  # runner.
  spec_wrapper
  check_for_update() { true; }
  _host_clip_cmd() { echo ""; }
  local host v n want
  for host in linux:start:8:resume:9:claude:7:shell:4:status:8 mac:start:9:resume:10:claude:8:shell:4:status:10; do
    case "$host" in
      linux:*) _is_macos() { return 1; } ;;
      mac:*) _is_macos() { return 0; } ;;
    esac
    set -- ${host//:/ }
    host="$1"
    shift
    while [ "$#" -ge 2 ]; do
      v="$1"
      want="$2"
      shift 2
      : > "$DOCKER_CALLS"
      ( "cmd_$v" "$P" <<< "n" ) > /dev/null 2>&1 || true
      n="$(grep -c '^docker' "$DOCKER_CALLS")"
      run printf '%s %s %s' "$host" "$v" "$n"
      assert_output "$host $v $want"
    done
  done
}

@test "box image: a start of a box that is older off a terminal names it and reads the image once more" {
  spec_wrapper
  check_for_update() { true; }
  _host_clip_cmd() { echo ""; }
  WRAP_BOX_SPEC=4
  # 9 calls on a Linux host. 10 on a Mac host, which never reads the docker
  # context for the box's uid, asks once which boxes mount the whole Claude
  # folder and reads the mounts of this one once. Both are pinned and counted
  # on every runner.
  local host want
  for host in linux:9 mac:10; do
    case "$host" in
      linux:*) _is_macos() { return 1; } ;;
      mac:*) _is_macos() { return 0; } ;;
    esac
    want="${host#*:}"
    host="${host%%:*}"
    : > "$DOCKER_CALLS"
    run cmd_start "$P"
    plain_output
    assert_line "  ▸ $PCN runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat"
    run printf '%s %s' "$host" "$(grep -c '^docker' "$DOCKER_CALLS")"
    assert_output "$host $want"
    run grep -c '^docker inspect cleat --format {{index .Config.Labels "sh.cleat.image-spec"}}' "$DOCKER_CALLS"
    assert_output "1"
  done
}

@test "box image: cleat claude of an older box names it, asks nothing and execs the session" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  _is_tty() { return 0; }
  _is_interactive() { return 0; }
  run cmd_claude "$P" <<< "y"
  plain_output
  assert_line "  ▸ $PCN runs on an older Cleat image. Recreate it once its sessions end: cleat rm && cleat"
  refute_output --partial "Recreate $PCN now?"
  run docker_calls
  refute_output --partial "rm -f $PCN"
  assert_output --partial "--dangerously-skip-permissions"
}

@test "box image: cleat shell of an older box says nothing of it and reads nothing more" {
  spec_wrapper
  WRAP_BOX_SPEC=4
  : > "$DOCKER_CALLS"
  run cmd_shell "$P"
  refute_output --partial "older Cleat image"
  run grep -c "sh.cleat.image-spec" "$DOCKER_CALLS"
  assert_output "0"
}

# The flag every start-time question sets where it asks (P16 of the rulings
# of the image design). Round Q's question sets it too.
@test "box image: the approval question of the project config sets the flag of a launch's questions" {
  _cfg_frame_rows() { _CFG_ROWS=""; _CFG_FRAME_MORE=0; }
  _cfg_box_caps_list() { :; }
  _cfg_sec() { echo "git"; }
  _cfg_fits() { return 0; }
  _ui_drain() { :; }
  _LAUNCH_ASKED=0
  _cfg_ask "$TEST_TEMP/p" launch first "$TEST_TEMP/c" /dev/null/x "" "" "" <<< "n" > /dev/null || true
  run printf '%s' "$_LAUNCH_ASKED"
  assert_output "1"
  # Not asked (what it would approve does not fit): the flag stays down.
  _cfg_fits() { return 1; }
  _LAUNCH_ASKED=0
  _cfg_ask "$TEST_TEMP/p" launch first "$TEST_TEMP/c" /dev/null/x "" "" "" <<< "n" > /dev/null || true
  run printf '%s' "$_LAUNCH_ASKED"
  assert_output "0"
}

@test "box image: the egress line of the one inspect is still read with the spec line after it" {
  _container_config_hash() { printf 'legacy-hash\negress=1\nspec=4\n'; }
  container_exists() { return 0; }
  _resolve_config_drift "$CN" ""
  run printf '%s %s %s %s' "$_EG_BOX_LABEL_CN" "$_EG_BOX_LABEL" "$_BOX_SPEC_CN" "$_BOX_SPEC"
  assert_output "$CN 1 $CN 4"
}
