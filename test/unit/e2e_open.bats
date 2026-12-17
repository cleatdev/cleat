#!/usr/bin/env bats
# test/e2e/open-owned.sh and its bite script, as far as a host with no engine
# of its own can ask them anything: the table of cases, the arguments, the
# refusal without the owned-engine file and that every break of the bite
# script still applies to bin/cleat. The cases themselves need a Docker
# engine made for a test. They run in a bottle.
load "../setup"

setup() {
  _common_setup
  export OPEN_CALLS="$TEST_TEMP/docker.calls"
  mkdir -p "$TEST_TEMP/stubbin"
  : > "$OPEN_CALLS"
  local t
  for t in docker sudo; do
    printf '#!/bin/sh\necho "%s $*" >> "$OPEN_CALLS"\nexit 1\n' "$t" > "$TEST_TEMP/stubbin/$t"
    chmod +x "$TEST_TEMP/stubbin/$t"
  done
  export PATH="$TEST_TEMP/stubbin:$PATH"
}

teardown() {
  _common_teardown
}

@test "open cases: --list names the eight cases in order and asks docker nothing" {
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --list
  assert_success
  assert_equal "${#lines[@]}" 8
  assert_line --index 0 --partial "OP01  a caged box serves a page through cleat open"
  assert_line --index 1 --partial "OP02  docker stop of the box from outside"
  assert_line --index 2 --partial "OP03  the engine stops under a live forward"
  assert_line --index 3 --partial "OP04  the engine frozen under a new connection"
  assert_line --index 4 --partial "OP05  1000 connections, 50 streams let go"
  assert_line --index 5 --partial "OP06  a session ends while another runs"
  assert_line --index 6 --partial "OP07  two ports a person approved in .cleat come up as a session starts"
  assert_line --index 7 --partial "OP08  in a caged box a port of .cleat comes up and serves its page"
  run cat "$OPEN_CALLS"
  assert_output ""
}

@test "open cases: an unknown argument and an unknown case are refused with exit 2 and docker is not asked" {
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --frobnicate
  assert_failure 2
  assert_output --partial "unknown argument: --frobnicate"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --only OP09
  assert_failure 2
  assert_output --partial "no such case: OP09 (see --list)"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --only
  assert_failure 2
  assert_output --partial "--only needs case ids"
  run "$PROJECT_ROOT/test/e2e/open-owned.sh" --help
  assert_success
  assert_line --index 0 "test/e2e/open-owned.sh: cleat open on a Docker engine of its own."
  run cat "$OPEN_CALLS"
  assert_output ""
}

# The one switch of the scripts that reach across a daemon. On a host that is
# itself an owned test engine (a bottle, a throwaway CI runner) the file is
# there and nothing can be asked of the refusal, so the test says so and stops.
@test "open cases: without the owned-engine file the script and its bite script refuse before docker is asked" {
  if [ -f /etc/cleat-e2e-owned-engine ]; then skip "this host is an owned test engine"; fi
  local a
  for a in "" "--only OP04" "--assume-validated" "--keep"; do
    : > "$OPEN_CALLS"
    # shellcheck disable=SC2086
    run "$PROJECT_ROOT/test/e2e/open-owned.sh" $a
    assert_failure 2
    assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
    run cat "$OPEN_CALLS"
    assert_output ""
  done
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-open"
  : > "$OPEN_CALLS"
  run "$PROJECT_ROOT/test/e2e/prove-open-bites.sh"
  assert_failure 2
  assert_output --partial "refused: /etc/cleat-e2e-owned-engine is missing"
  run cat "$OPEN_CALLS"
  assert_output ""
  run ls -A "$HOME"
  refute_output --partial ".cleat-e2e-open"
}

@test "open cases: every break of the bite script applies to bin/cleat, names a listed case and a text the case prints" {
  local chk c
  run "$PROJECT_ROOT/test/e2e/prove-open-bites.sh" --check
  assert_success
  assert_line "PASS: 10 breaks apply to $PROJECT_ROOT/bin/cleat, one line each"
  chk="$output"
  # Every case has a break.
  for c in OP01 OP02 OP03 OP04 OP05 OP06 OP07 OP08; do
    run grep -c " $c\$" <<< "$chk"
    refute_output "0"
  done
  run cat "$OPEN_CALLS"
  assert_output ""
}

@test "open cases: the bite script's check stops on a break that no longer applies" {
  local t="$TEST_TEMP/tree"
  mkdir -p "$t/bin" "$t/test/e2e/lib"
  cp "$PROJECT_ROOT/test/e2e/prove-open-bites.sh" "$PROJECT_ROOT/test/e2e/open-owned.sh" "$t/test/e2e/"
  # The line of the handshake bound reworded: its break must say so.
  sed 's/^        if k.rc is None and not k.answered and now - k.born >= HANDSHAKE:$/        if k.rc is None and now - k.born >= HANDSHAKE and not k.answered:/' \
    "$PROJECT_ROOT/bin/cleat" > "$t/bin/cleat"
  run "$t/test/e2e/prove-open-bites.sh" --check
  assert_failure 2
  assert_output --partial "the break expects exactly one line reading:         if k.rc is None and not k.answered and now - k.born >= HANDSHAKE: (found 0)"
}

# The sandbox of the open cases starts with a fresh HOME and every session of
# a case is a `cleat shell` at a terminal, the first showing of the release
# news there holds for a key that no case types. The sandbox, entered the way
# the script enters it, counts the news of the CLI under test as seen three
# times. The lines of the top level from `enter_sandbox` on that wipe the
# sandbox, make it or count the news run in the script's order.
@test "open cases: the sandbox counts the release news of the CLI under test as seen" {
  local root="$TEST_TEMP/sbx-open"
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  run env -i PATH="$PATH" HOME="$TEST_TEMP/home" bash -c '
    f="$1"; ROOT="$2"; SBX="$2"; SBX_HOME="$2/home"; SBX_TMP="$2/tmp"; SBX_BIN="$2/bin"
    P_CAGED="$2/p1"; P_PLAIN="$2/p2"; CLEAT_SRC="$3"; CLEAT_COPY="$3"
    die() { echo "die: $*" >&2; exit 2; }
    rm() { case "$2" in "$ROOT"|"$ROOT"/*) command rm "$@" ;; *) exit 4 ;; esac; }
    make_copy() { :; }
    top="$(sed -n "/^enter_sandbox\$/,\$p" "$f" \
      | grep -E "^(  )?rm -rf \"\\\$SBX\"\$|^mkdir -p \"\\\$SBX_HOME\"|^seed_news_seen ")"
    [ -n "$top" ] || exit 5
    code="$(sed -n "/^seed_news_seen() {/,/^}/p" "$f")
$(sed -n "/^enter_sandbox() {/,/^}/p" "$f")
enter_sandbox
$top"
    eval "$code"' _ "$PROJECT_ROOT/test/e2e/open-owned.sh" "$root" "$PROJECT_ROOT/bin/cleat"
  assert_success
  run cat "$root/home/.config/cleat/state/last_seen_version"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  LAST_SEEN_VERSION_FILE="$root/home/.config/cleat/state/last_seen_version"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}

# The walks of test/unit/open_pty.bats run `cleat shell` at a terminal under
# the fresh HOME of a test. Their setup counts the news as seen the same way,
# once, through pty_news_seen of test/setup.bash.
@test "open pty: the setup of the walks counts the release news of the CLI under test as seen" {
  local home="$TEST_TEMP/walkhome"
  source_cli
  RELEASE_HIGHLIGHT_VERSION="$VERSION"
  _is_tty() { return 0; }
  mkdir -p "$home"
  run env -i PATH="$PATH" HOME="$home" bash -c '
    CLI="$3"; PROJECT_ROOT="$4"; TEST_TEMP="$1"
    _common_setup() { :; }
    _pty_setup() { :; }
    source_cli() { :; }
    code="$(sed -n "/^pty_news_seen() {/,/^}/p" "$2")
$(sed -n "/^setup() {/,/^}/p" "$5")"
    eval "$code"
    setup' _ "$home" "$PROJECT_ROOT/test/setup.bash" "$PROJECT_ROOT/bin/cleat" "$PROJECT_ROOT" \
      "$PROJECT_ROOT/test/unit/open_pty.bats"
  assert_success
  run cat "$home/.config/cleat/state/last_seen_version"
  assert_output "$RELEASE_HIGHLIGHT_NEWS_ID 3"
  LAST_SEEN_VERSION_FILE="$home/.config/cleat/state/last_seen_version"
  run _maybe_show_release_highlight
  assert_success
  assert_output ""
}
