#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Workspace trust: unit tests
#
# Coverage:
#   1. Canonicalization (_canonical_caps): sort, dedupe, whitespace tolerance
#   2. Hash (_hash_cleat_caps): hash is over canonical caps, not raw file
#      (comment changes in .cleat must not change the hash)
#   3. Trust file I/O: record, lookup, remove, list, atomic write
#   4. _is_project_trusted: hash-match predicate
#   5. _resolve_project_trust:
#        - trusted → apply
#        - untrusted + CLEAT_TRUST_PROJECT=1 → auto-approve + record
#        - untrusted + _CLI_TRUST_PROJECT=1 → auto-approve + record
#        - untrusted + non-TTY + no opt-in → deny (warn)
#        - readonly mode never prompts
#   6. resolve_caps (end-to-end): project caps gated by trust
#   7. Edge cases: paths with tabs/newlines, corrupt trust file, missing
#      .cleat, empty .cleat (no caps), hash changes re-require approval
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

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

_source_cli_silent() {
  # Convenience: source_cli may set _TRUST_SESSION_* etc. Reset between tests.
  _TRUST_SESSION_DECISION=""
  _TRUST_SESSION_PROJECT=""
}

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

# ── _trust_record / _trust_lookup / _trust_remove ───────────────────────────

@test "trust record: writes an entry and makes it readable" {
  _trust_record "/fake/proj" "abc123"
  run _trust_lookup "/fake/proj"
  assert_success
  assert_output "abc123"
}

@test "trust record: is idempotent: recording again replaces the hash" {
  _trust_record "/fake/proj" "first"
  _trust_record "/fake/proj" "second"
  run _trust_lookup "/fake/proj"
  assert_output "second"
  # And the file still contains exactly one entry for the project.
  local n
  n="$(awk -F'\t' '$1 == "/fake/proj"' "$CLEAT_TRUST_FILE" | wc -l | tr -d ' ')"
  [[ "$n" == "1" ]] || {
    echo "expected 1 entry, got $n"
    cat "$CLEAT_TRUST_FILE"
    return 1
  }
}

@test "trust record: multiple projects coexist" {
  _trust_record "/p/one" "h1"
  _trust_record "/p/two" "h2"
  _trust_record "/p/three" "h3"
  run _trust_lookup "/p/one";   assert_output "h1"
  run _trust_lookup "/p/two";   assert_output "h2"
  run _trust_lookup "/p/three"; assert_output "h3"
}

@test "trust record: refuses paths with embedded tab" {
  run _trust_record "$(printf '/foo\tbar')" "h"
  assert_failure
  [[ ! -s "$CLEAT_TRUST_FILE" ]] || {
    # Even if the file exists from comments, it should have no entry
    ! grep -q "h$" "$CLEAT_TRUST_FILE"
  }
}

@test "trust record: refuses paths with newline" {
  run _trust_record "$(printf '/foo\nbar')" "h"
  assert_failure
}

@test "trust record: refuses paths with carriage return" {
  run _trust_record "$(printf '/foo\rbar')" "h"
  assert_failure
}

@test "trust record: refuses empty hash" {
  run _trust_record "/fake/proj" ""
  assert_failure
}

@test "trust record: file is 0600" {
  _trust_record "/fake/proj" "h"
  assert [ -f "$CLEAT_TRUST_FILE" ]
  local perms
  perms="$(stat -c '%a' "$CLEAT_TRUST_FILE" 2>/dev/null || stat -f '%Lp' "$CLEAT_TRUST_FILE" 2>/dev/null)"
  [[ "$perms" == "600" ]] || {
    echo "expected 600, got $perms"
    return 1
  }
}

@test "trust remove: deletes an entry" {
  _trust_record "/p/a" "h1"
  _trust_record "/p/b" "h2"
  _trust_remove "/p/a"
  run _trust_lookup "/p/a"; assert_output ""
  run _trust_lookup "/p/b"; assert_output "h2"
}

@test "trust remove: is a no-op for unknown project" {
  _trust_remove "/not/there"
  [[ ! -f "$CLEAT_TRUST_FILE" ]] || {
    # file may get created with header only, that's fine
    :
  }
}

@test "trust list: returns stored project paths" {
  _trust_record "/p/a" "h1"
  _trust_record "/p/b" "h2"
  run _trust_list
  assert_success
  assert_output --partial "/p/a"
  assert_output --partial "/p/b"
}

@test "trust list: empty when no trust file" {
  run _trust_list
  assert_success
  assert_output ""
}

@test "trust file: corrupt lines are ignored on lookup" {
  cat > "$CLEAT_TRUST_FILE" << 'EOF'
this is garbage without a tab
/valid/proj	validhash
another broken line
# comment
EOF
  run _trust_lookup "/valid/proj"
  assert_output "validhash"
  run _trust_lookup "this is garbage without a tab"
  # Should not find the garbage line (NF < 2 filter)
  assert_output ""
}

# ── _is_project_trusted ─────────────────────────────────────────────────────

@test "is_trusted: true when stored hash matches current caps" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\nssh\n' > "$TEST_TEMP/proj/.cleat"
  local h
  h="$(_hash_cleat_caps "$TEST_TEMP/proj/.cleat" "")"
  _trust_record "$TEST_TEMP/proj" "$h"
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_success
}

@test "is_trusted: false when caps changed after approval" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  local h
  h="$(_hash_cleat_caps "$TEST_TEMP/proj/.cleat" "")"
  _trust_record "$TEST_TEMP/proj" "$h"
  # Now add a cap the user hasn't approved.
  printf '[caps]\ngit\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_failure
}

@test "is_trusted: false when no entry exists" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_failure
}

# ── _resolve_project_trust & resolve_caps integration ───────────────────────

@test "resolve_caps: missing .cleat does not prompt or deny" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  touch "$HOME/.gitconfig"
  # Call directly (not via `run`) so ACTIVE_CAPS is visible in this shell.
  resolve_caps "$TEST_TEMP/proj"
  cap_is_active git || { echo "git not active; ACTIVE_CAPS=${ACTIVE_CAPS[*]+${ACTIVE_CAPS[*]}}"; return 1; }
}

@test "resolve_caps: trusted project applies .cleat caps silently" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  local h
  h="$(_hash_cleat_caps "$TEST_TEMP/proj/.cleat" "")"
  _trust_record "$TEST_TEMP/proj" "$h"
  resolve_caps "$TEST_TEMP/proj"
  cap_is_active docker
}

@test "resolve_caps: CLEAT_TRUST_PROJECT=1 bypasses prompt and auto-records" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$TEST_TEMP/proj"
  cap_is_active docker
  # And the approval was persisted.
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_success
  unset CLEAT_TRUST_PROJECT
}

@test "resolve_caps: --trust-project flag bypasses prompt and auto-records" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  _CLI_TRUST_PROJECT=1
  resolve_caps "$TEST_TEMP/proj"
  cap_is_active docker
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_success
  _CLI_TRUST_PROJECT=0
}

@test "resolve_caps: non-TTY + no opt-in skips project caps (default-deny)" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\nssh\n' > "$TEST_TEMP/proj/.cleat"
  # Global config still applies: user's own file is trusted.
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  touch "$HOME/.gitconfig"
  # Force non-TTY by overriding _is_tty; also no opt-in env var.
  _is_tty() { return 1; }
  # First run: capture output to verify the warning is printed.
  run resolve_caps "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Project .cleat skipped"
  # Second run: direct call so ACTIVE_CAPS is populated in this shell.
  resolve_caps "$TEST_TEMP/proj" >/dev/null 2>&1
  ! cap_is_active docker || { echo "docker leaked"; return 1; }
  ! cap_is_active ssh || { echo "ssh leaked"; return 1; }
  cap_is_active git || { echo "git from global missing"; return 1; }
}

@test "resolve_caps: readonly mode never prompts or denies visibly" {
  # readonly trust_mode is for cleat status: it should silently skip
  # untrusted project caps without warn output.
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  _is_tty() { return 0; }  # even if TTY, readonly must not prompt
  run resolve_caps "$TEST_TEMP/proj" readonly
  assert_success
  # No prompt happened and no warning output.
  refute_output --partial "Trust this project"
  # docker cap was not applied.
  resolve_caps "$TEST_TEMP/proj" readonly
  ! cap_is_active docker
}

@test "resolve_caps: --cap CLI flag still works even when .cleat is untrusted" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  mkdir -p "$HOME/.ssh"
  touch "$HOME/.ssh/config"
  _is_tty() { return 1; }  # non-TTY, no opt-in → .cleat skipped
  _CLI_CAPS=(ssh)          # but explicit --cap still applies
  resolve_caps "$TEST_TEMP/proj"
  cap_is_active ssh || { echo "ssh missing; caps=${ACTIVE_CAPS[*]+${ACTIVE_CAPS[*]}}"; return 1; }
  ! cap_is_active docker
}

@test "resolve_caps: empty .cleat file doesn't trigger trust flow" {
  mkdir -p "$TEST_TEMP/proj"
  # [caps] section header but no caps listed.
  printf '[caps]\n# no caps here\n' > "$TEST_TEMP/proj/.cleat"
  _is_tty() { return 1; }
  # No warning since there's nothing to approve.
  run resolve_caps "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Trust this project"
  refute_output --partial "Project .cleat"
}

# ── cmd_trust / cmd_untrust ────────────────────────────────────────────────

@test "cmd_trust: records trust for current project non-interactively" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\nenv\ngit\n' > "$TEST_TEMP/proj/.cleat"
  run cmd_trust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Trusted"
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_success
}

@test "cmd_trust: fails cleanly when .cleat is missing" {
  mkdir -p "$TEST_TEMP/proj"
  run cmd_trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "No .cleat file"
}

@test "cmd_trust: fails when .cleat has no capabilities" {
  mkdir -p "$TEST_TEMP/proj"
  printf '# empty\n' > "$TEST_TEMP/proj/.cleat"
  run cmd_trust "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "no capabilities"
}

@test "cmd_trust --list: shows trusted projects" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cmd_trust "$TEST_TEMP/proj" > /dev/null
  run cmd_trust --list
  assert_success
  assert_output --partial "$TEST_TEMP/proj"
}

@test "cmd_trust --list: info message when nothing trusted" {
  run cmd_trust --list
  assert_success
  assert_output --partial "No trusted projects"
}

@test "cmd_untrust: removes an existing trust entry" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/proj/.cleat"
  cmd_trust "$TEST_TEMP/proj" > /dev/null
  run cmd_untrust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Removed trust"
  run _is_project_trusted "$TEST_TEMP/proj"
  assert_failure
}

@test "cmd_untrust: reports 'was not trusted' for unknown project" {
  mkdir -p "$TEST_TEMP/proj"
  run cmd_untrust "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "was not trusted"
}

# ── Status subcommand safety ───────────────────────────────────────────────

@test "cmd_status: never prompts for trust even when .cleat is untrusted" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ndocker\n' > "$TEST_TEMP/proj/.cleat"
  _is_tty() { return 0; }  # simulate TTY
  mock_docker_images ""
  # If this ran interactively it would call _trust_prompt and block.
  run cmd_status "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Trust this project"
}

# ── _trust_prompt: aligned startup style + default-deny ────────────────────

@test "trust prompt: approves on an explicit yes" {
  run _trust_prompt "$TEST_TEMP/proj" env <<< "y"
  assert_success
  assert_output --partial "Trust this project's .cleat?"
  assert_output --partial "env"
}

@test "trust prompt: denies on no" {
  run _trust_prompt "$TEST_TEMP/proj" env <<< "n"
  assert_failure
}

@test "trust prompt: empty answer defaults to DENY" {
  # Security: an untrusted project's caps must never auto-apply on a bare Enter.
  run _trust_prompt "$TEST_TEMP/proj" env <<< ""
  assert_failure
}

@test "trust prompt: EOF or closed stdin defaults to DENY" {
  run _trust_prompt "$TEST_TEMP/proj" env < /dev/null
  assert_failure
}

@test "trust prompt: uses the aligned info style, not the old notice box" {
  run _trust_prompt "$TEST_TEMP/proj" env <<< "n"
  assert_output --partial "requests host access"
  refute_output --partial "Requested:"
  refute_output --partial "Project:"
  refute_output --partial "┌"
  refute_output --partial "│"
}

@test "trust prompt: the headlines above the question are folded for a person at a window of 80 columns" {
  # With several capabilities the headline is wider than 80 columns. Until
  # 2026-11 the window broke it at its edge, above a question that was
  # folded at its spaces.
  _is_tty() { return 0; }
  _term_size() { printf '24 80'; }
  _BOX=main
  run _trust_prompt "$TEST_TEMP/proj" git ssh env gh docker <<< "n"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Project .cleat [caps] requests host access: git, ssh, env, gh, docker"
  assert_line --index 1 "    (beyond the sandbox)"
  # With host variables asked for: the line of the capabilities, then the
  # line of the variables, each under its own words.
  _TRUST_PROMPT_VARS=$'R154_TOKEN\nSECOND_NAME_OF_A_VARIABLE\nTHIRD_NAME_OF_A_VARIABLE'
  run _trust_prompt "$TEST_TEMP/proj" git ssh gh docker <<< "n"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Project .cleat [caps] requests host access: git, ssh, gh, docker (beyond"
  assert_line --index 1 "    the sandbox)"
  assert_line --index 2 "  ▸ Project .cleat.env asks for host variables: R154_TOKEN,"
  assert_line --index 3 "    SECOND_NAME_OF_A_VARIABLE, THIRD_NAME_OF_A_VARIABLE (their values go from"
  assert_line --index 4 "    your shell into the box)"
  # A project trusted before whose file changed.
  _TRUST_PROMPT_VARS=""
  _trust_record "$TEST_TEMP/proj" "deadbeefdeadbeef" "main"
  run _trust_prompt "$TEST_TEMP/proj" git ssh env gh docker <<< "n"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Project .cleat changed since you trusted it: it now grants git, ssh, env,"
  assert_line --index 1 "    gh, docker on your host"
}

@test "trust prompt: re-prompt wording when a trusted .cleat changed" {
  # A stored record makes _trust_lookup non-empty, so this is the re-prompt path.
  _trust_record "$TEST_TEMP/proj" "deadbeefdeadbeef" "main"
  run _trust_prompt "$TEST_TEMP/proj" env <<< "n"
  assert_output --partial "changed since you trusted it"
}

@test "trust prompt: docker is rendered in sandbox-amber, other caps are not" {
  # docker breaks the sandbox, so it gets the amber color in the requested list
  # while a plain mount cap (git) does not. Render the real escape from the
  # sourced AMBER var (same approach as prune.bats), then assert it precedes
  # docker but not git.
  # "n" makes the prompt return 1 (deny); we only care about the rendered list,
  # which `run` captures regardless of status.
  local amber; amber="$(printf '%b' "$AMBER")"
  run _trust_prompt "$TEST_TEMP/proj" git docker <<< "n"
  assert_output --partial "${amber}docker"
  refute_output --partial "${amber}git"
}

@test "trust: the recorded hash is the one the user was shown, not a later rewrite" {
  # The hash was computed AFTER the y/n came back, so a .cleat rewritten while
  # the user read the prompt was recorded as approved at its NEW hash. The user
  # approved one set of capabilities and the store remembered another, with no
  # re-prompt next run. The writer can be the sandboxed agent itself.
  local proj="$TEST_TEMP/project"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$proj/.cleat"
  local shown_hash
  shown_hash="$(_hash_cleat_caps "$proj/.cleat" "")"

  unset CLEAT_TRUST_PROJECT
  _is_tty() { return 0; }
  # the file is rewritten to ask for far more, DURING the prompt
  _trust_prompt() { printf '[caps]\ndocker\nssh\nnetwork\n' > "$proj/.cleat"; return 0; }

  run _resolve_project_trust "$proj" ""
  assert_success
  run _trust_lookup "$proj" main
  assert_output "$shown_hash"
}

@test "trust: a genuinely unchanged .cleat still records its own hash" {
  local proj="$TEST_TEMP/project2"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$proj/.cleat"
  unset CLEAT_TRUST_PROJECT
  _is_tty() { return 0; }
  _trust_prompt() { return 0; }
  run _resolve_project_trust "$proj" ""
  assert_success
  run _trust_lookup "$proj" main
  assert_output "$(_hash_cleat_caps "$proj/.cleat" "")"
}

@test "trust: a project path containing a backslash escape still matches its record" {
  # awk -v processes escape sequences in the VALUE, so a path containing \t or
  # \n was compared against a mangled string and the record never matched:
  # the project was re-prompted on every single run, or silently treated as
  # untrusted in a non-interactive one.
  local proj="$TEST_TEMP/we\\tird"
  mkdir -p "$proj"
  _trust_record "$proj" "deadbeef" main ""
  run _trust_lookup "$proj" main
  assert_success
  assert_output "deadbeef"
}

@test "trust: an ordinary path is unaffected by the ENVIRON change" {
  local proj="$TEST_TEMP/plain"
  mkdir -p "$proj"
  _trust_record "$proj" "cafe1234" main ""
  run _trust_lookup "$proj" main
  assert_output "cafe1234"
  run _trust_list
  assert_output --partial "$proj"
}

# ── One read, known names only ──────────────────────────────────────────────
#
# The caps a project .cleat grants are hashed, shown and applied from a single
# bounded snapshot, and only names Cleat knows count (see _project_caps_view).

@test "trust: an unknown project cap is warned about and never reaches the prompt" {
  local p="$TEST_TEMP/unk"
  mkdir -p "$p"
  printf '[caps]\ngit\nfoo\n' > "$p/.cleat"
  _is_tty() { return 0; }
  _UNK_SHOWN="$TEST_TEMP/unk.shown"
  _trust_prompt() { shift; printf '%s\n' "$@" > "$_UNK_SHOWN"; return 0; }
  resolve_caps "$p" > "$TEST_TEMP/unk.out" 2>&1
  run cat "$_UNK_SHOWN"
  assert_output "git"
  run cat "$TEST_TEMP/unk.out"
  assert_output --partial "Ignoring unknown capability"
  assert_output --partial "foo"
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
  _is_tty() { return 1; }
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
  _is_tty() { return 1; }
  resolve_caps "$p" > "$TEST_TEMP/uo1" 2>&1
  resolve_caps "$p" > "$TEST_TEMP/uo2" 2>&1
  run grep -c "Ignoring unknown capability" "$TEST_TEMP/uo1" "$TEST_TEMP/uo2"
  assert_line "$TEST_TEMP/uo1:1"
  assert_line "$TEST_TEMP/uo2:0"
}

@test "trust: a known-only cap set keeps its v1.5.3 hash" {
  # Upgrading must not re-prompt anyone whose .cleat lists only real caps: the
  # hash stays md5 of the comma-joined sorted names, as it always was.
  local p="$TEST_TEMP/stable"
  mkdir -p "$p"
  printf '[caps]\nssh\ngit\n' > "$p/.cleat"
  run _hash_cleat_caps "$p/.cleat" main
  assert_output "$(printf 'git,ssh' | _md5 | awk '{print $1}')"
}

@test "trust: unsafe-rm does not count toward the caps trust hash" {
  # It is never applied from a project file, so it is not part of what the
  # user approves either.
  local p="$TEST_TEMP/urmhash" h
  mkdir -p "$p"
  printf '[caps]\ngit\n' > "$p/.cleat"
  h="$(_hash_cleat_caps "$p/.cleat" main)"
  printf '[caps]\ngit\nunsafe-rm\n' > "$p/.cleat"
  run _hash_cleat_caps "$p/.cleat" main
  assert_output "$h"
}

@test "trust: no known cap name can hold the hash separator" {
  # The trust hash joins names with commas. That is unambiguous only while no
  # cap name Cleat knows contains a comma or whitespace.
  local k
  for k in "${KNOWN_CAPS[@]}"; do
    run bash -c '[[ "$1" =~ ^[a-z][a-z0-9-]*$ ]]' _ "$k"
    assert_success
  done
}

@test "trust: the caps snapshot reads at most 256 KiB of .cleat" {
  local p="$TEST_TEMP/big"
  mkdir -p "$p"
  { printf '[caps]\ngit\n#'; head -c 262144 /dev/zero | tr '\0' a; printf '\ndocker\n'; } > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$p" > "$TEST_TEMP/big.out" 2>&1
  run cap_is_active git
  assert_success
  run cap_is_active docker
  assert_failure
}

@test "trust: the caps snapshot leaves no temp file behind" {
  local p="$TEST_TEMP/snapclean"
  mkdir -p "$p" "$TEST_TEMP/tmp"
  printf '[caps]\ngit\n' > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  TMPDIR="$TEST_TEMP/tmp" resolve_caps "$p" > "$TEST_TEMP/snapclean.out" 2>&1
  run cap_is_active git
  assert_success
  run ls -A "$TEST_TEMP/tmp"
  assert_output ""
}

@test "trust: a snapshot that cannot be taken applies no project caps" {
  local p="$TEST_TEMP/nosnap"
  mkdir -p "$p"
  printf '[caps]\ndocker\n' > "$p/.cleat"
  export CLEAT_TRUST_PROJECT=1
  TMPDIR="$TEST_TEMP/missing-dir" resolve_caps "$p" > "$TEST_TEMP/nosnap.out" 2>&1
  run cap_is_active docker
  assert_failure
  run cat "$TEST_TEMP/nosnap.out"
  assert_output --partial "Could not read"
}

# ── Host variables a project env file asks for ──────────────────────────────
# A bare KEY in .cleat.env copies a host value into the box, so the set of bare
# names joins the project trust decision (_trust_decision_hash).

@test "trust: env-file host variables change the hash and appear in the prompt" {
  local p="$TEST_TEMP/vars"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'R154_TOKEN\nPLAIN=1\n' > "$p/.cleat.env"
  run _project_trust_hash "$p" main
  refute_output "$(_hash_cleat_caps "$p/.cleat" main)"
  assert_output "$(_trust_decision_hash git R154_TOKEN)"
  _is_tty() { return 0; }
  _BOX=main
  run resolve_caps "$p" <<< "n"
  assert_output --partial "asks for host variables"
  assert_output --partial "R154_TOKEN"
  assert_output --partial "requests host access"
  refute_output --partial "PLAIN"
}

@test "trust: the env-file names hash is order and repeat free, the caps hash when empty" {
  run _trust_decision_hash "git" ""
  assert_output "$(_caps_list_hash git)"
  local a b
  a="$(_trust_decision_hash "git" "$(printf 'B\nA\n')")"
  b="$(_trust_decision_hash "git" "$(printf 'A\nB\nA\n')")"
  [[ "$a" == "$b" ]] || fail "the names hash depends on order: $a vs $b"
  run _trust_decision_hash "git" "C"
  refute_output "$a"
}

@test "trust: declining the prompt skips host variables and keeps KEY=VALUE lines" {
  local p="$TEST_TEMP/declined"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_DECLINED\nLITERAL=kept\n' > "$p/.cleat.env"
  export R154_DECLINED=host-value
  _is_tty() { return 0; }
  _trust_prompt() { return 1; }
  _BOX=main
  resolve_caps "$p" > "$TEST_TEMP/declined.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/declined.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_DECLINED
  assert_output --partial "LITERAL=kept"
  refute_output --partial "host-value"
  run cat "$TEST_TEMP/declined.out"
  assert_output --partial "Not passing the host variables"
  assert_output --partial "R154_DECLINED"
  run _trust_lookup "$p" main
  assert_output ""
}

@test "trust: CLEAT_TRUST_PROJECT=1 approves env-file host variables and records them" {
  local p="$TEST_TEMP/optin"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_OPTIN\n' > "$p/.cleat.env"
  export R154_OPTIN=optin-value
  _is_tty() { return 1; }
  _BOX=main
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$p" > "$TEST_TEMP/optin.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/optin.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  assert_output --partial "R154_OPTIN=optin-value"
  run _trust_lookup "$p" main
  assert_output "$(_trust_decision_hash "" R154_OPTIN)"
  # The approval persists: a later non-interactive run with no opt-in passes it.
  unset CLEAT_TRUST_PROJECT
  _TRUST_SESSION_DECISION=""
  resolve_caps "$p" > "$TEST_TEMP/optin.2" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/optin.2" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_OPTIN
  assert_output --partial "R154_OPTIN=optin-value"
}

@test "trust: cleat trust approves the host variables an env file asks for" {
  local p="$TEST_TEMP/cmdtrust"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[caps]\ngit\n' > "$p/.cleat"
  printf 'R154_B\nR154_A\n' > "$p/.cleat.env"
  run cmd_trust "$p"
  assert_success
  assert_output --partial "Approved caps: git"
  assert_output --partial "Approved host variables: R154_A, R154_B"
  export R154_A=a-value
  _is_tty() { return 1; }
  _BOX=main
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
  run cmd_trust "$p"
  assert_success
  assert_output --partial "Approved host variables: R154_ONLY"
  refute_output --partial "Approved caps"
  run _trust_lookup "$p" main
  assert_output "$(_trust_decision_hash "" R154_ONLY)"
  # KEY=VALUE lines alone are nothing to trust.
  printf 'PLAIN=1\n' > "$p/.cleat.env"
  run cmd_trust "$p"
  assert_failure
  assert_output --partial "Nothing to trust"
}

@test "trust: env-file host variables are asked about only when the env cap can be on" {
  local p="$TEST_TEMP/noenvcap"
  mkdir -p "$p"
  printf 'R154_QUIET\n' > "$p/.cleat.env"
  _is_tty() { return 0; }
  _trust_prompt() { echo PROMPTED; return 1; }
  _BOX=main
  run resolve_caps "$p"
  refute_output --partial "PROMPTED"
  _CLI_CAPS=(env)
  run resolve_caps "$p"
  assert_output --partial "PROMPTED"
}

@test "trust: the host-variable warning names at most five, once per launch" {
  local p="$TEST_TEMP/many"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'V1\nV2\nV3\nV4\nV5\nV6\nV7\n' > "$p/.cleat.env"
  _is_tty() { return 1; }
  _BOX=main
  resolve_caps "$p" > "$TEST_TEMP/many.1" 2>&1
  resolve_env_args "$p" > "$TEST_TEMP/many.2" 2>&1
  resolve_caps "$p" > "$TEST_TEMP/many.3" 2>&1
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
}

@test "trust: a box's own env file is decided for that box alone" {
  local p="$TEST_TEMP/boxenv"
  mkdir -p "$p"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_MAIN\n' > "$p/.cleat.env"
  printf 'R154_AZ\n' > "$p/.cleat.az.env"
  export R154_MAIN=main-value R154_AZ=az-value
  _is_tty() { return 1; }
  _BOX=main
  run cmd_trust "$p"
  assert_success
  _BOX=az
  resolve_caps "$p" > "$TEST_TEMP/boxenv.out" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/boxenv.out" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  refute_output --partial "az-value"
  refute_output --partial "main-value"
  run cat "$TEST_TEMP/boxenv.out"
  assert_output --partial "cleat trust"
  assert_output --partial " az"
  _BOX=main
  _TRUST_SESSION_DECISION=""
  resolve_caps "$p" > "$TEST_TEMP/boxenv.2" 2>&1
  resolve_env_args "$p" >> "$TEST_TEMP/boxenv.2" 2>&1
  run printf '%s\n' "${_RESOLVED_ENV_ARGS[@]+"${_RESOLVED_ENV_ARGS[@]}"}"
  unset R154_MAIN R154_AZ
  assert_output --partial "R154_MAIN=main-value"
}

@test "trust --list: a row approved for env-file host variables turns yellow when a name is added" {
  GREEN='<G>'; YELLOW='<Y>'
  local p="$TEST_TEMP/listenv"
  mkdir -p "$p"
  printf 'R154_LISTED\n' > "$p/.cleat.env"
  cmd_trust "$p" >/dev/null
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

@test "approved copy: the canonical writer drops the rm capability by both names, [ports] and [browser]" {
  local p="$TEST_TEMP/cj"
  mkdir -p "$p"
  printf '[caps]\ngit\nunsafe-rm\neven-more-dangerous\n[box.dev.caps]\neven-more-dangerous\n[ports]\n3000\n[browser]\norigin = docs.example.com\n[box.dev.ports]\n8080\n' > "$p/.cleat"
  run _canon_of "$p"
  assert_success
  assert_output --partial "git"
  refute_output --partial "dangerous"
  refute_output --partial "unsafe-rm"
  refute_output --partial "ports"
  refute_output --partial "3000"
  refute_output --partial "browser"
  refute_output --partial "example"
  # The box section that held only the rm capability stays, empty: the box
  # gets no project capability, as the readers read the file.
  assert_output --partial "[box.dev.caps]"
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
  assert_output "refused"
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

@test "approved copy: another folder at the project's path reads as no approval" {
  local p="$TEST_TEMP/again" st
  mkdir -p "$p"
  st="$(_cfg_stage "$p")"
  printf '[caps]\ngit\n' > "$st/config"
  _cfg_commit "$p" "$st"
  run _cfg_has_copy "$p"
  assert_success
  # The old folder is kept under another name, so the new one at the path
  # cannot be given its inode number again.
  mv "$p" "$p.old"
  mkdir -p "$p"
  run _cfg_has_copy "$p"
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
