#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# [setup] provisioning: unit tests (concept/16).
#
# Coverage:
#   1. Parser (_read_setup_from_file): section extraction, the INI hazard
#   2. Builder (_build_setup_payload / _setup_payload_hash): framing, path
#      validation, box replace semantics, hash stability
#   3. The setup hashes of the approved copy (concept/16)
#   4. The resolver for class S: every consent path (opt-in, a person, off a
#      terminal, readonly, the process cache, the remembered no)
#   5. The setup rows of the one question: the frame, the 15 lines, sanitization
#   6. _maybe_run_setup: the executor (marker, force, TOCTOU, failure)
#   7. Integration: config-fingerprint discipline, the 4 session-verb call
#      sites, and the kit overlay's provisioning note
#   8. cmd_setup: the explicit verb (--show, run mode, arg validation)
#   9. _warn_unknown_cleat_sections: the [setup]/[kits] scope hints
#  10. cmd_trust: the [setup] extension to the trust-recording verb
#  11. _sanitize_repo_str: the terminal-injection guard
#
# Skipped as duplicate of existing coverage (see report):
#   - cmd_trust: "file with neither caps nor setup" is already covered by
#     trust.bats's "cmd_trust: fails when .cleat has no capabilities" (same
#     code path, same partial-match text "no capabilities").
# ─────────────────────────────────────────────────────────────────────────────
load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  # Isolate every config-derived dir under TEST_TEMP (they're derived from
  # CLEAT_CONFIG_DIR at source time, before we repoint it here).
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  CLEAT_RUN_DIR="$CLEAT_CONFIG_DIR/run"
  CLEAT_KITS_DIR="$CLEAT_CONFIG_DIR/kits"
  CLEAT_BOXES_DIR="$CLEAT_CONFIG_DIR/boxes"
  CLEAT_PROJECTS_DIR="$CLEAT_CONFIG_DIR/projects"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  mkdir -p "$CLEAT_CONFIG_DIR"

  # [setup] trust is a separate consent class from project-caps trust
  # (concept/16). _common_setup exports CLEAT_TRUST_PROJECT=1 so unrelated
  # suites auto-trust caps; unset it here so [setup]'s own default-deny is
  # never masked, and re-export it only in the tests that specifically want
  # the caps side of the story.
  unset CLEAT_TRUST_PROJECT

  # Quiet the session-flow machinery unrelated to [setup] (group 7 drives
  # cmd_run/cmd_start/cmd_resume/cmd_claude directly).
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
  show_first_run_tip() { true; }

  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  PROJECT="$TEST_TEMP/project"
  CNAME="$(container_name_for "$PROJECT")"
}

teardown() { _common_teardown; }

# Helper: approve the project's .cleat through the store, as cleat trust
# --yes does. It prints the hash of the approved payload of <box>. Executor
# tests use this so a "trusted" scenario is driven by a genuine approval,
# never merely by poking the _SETUP_DECLARED/_SETUP_TRUSTED globals.
_th_record_setup() {
  local project="$1" box="${2:-main}"
  approve_cleat "$project" "$box" || return 1
  _setup_payload_hash "$(_build_setup_payload "$project" "$box")"
}

# A person at a terminal: stdin and stdout both.
_person() {
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
}

# ── 1. Parser: _read_setup_from_file ────────────────────────────────────────

@test "read_setup: reads [setup] lines in order" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\nsudo apt-get update\nsudo apt-get install -y jq\n' > "$f"
  run _read_setup_from_file "$f"
  assert_success
  assert_output $'sudo apt-get update\nsudo apt-get install -y jq'
}

@test "read_setup: lines outside [setup] are excluded" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\ngit\n[setup]\necho hi\n[resources]\nmemory = 4g\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output "echo hi"
}

@test "read_setup: comments and blank lines are skipped" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\n# a comment\n\necho hi\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output "echo hi"
}

@test "read_setup: CRLF line endings are stripped" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\r\necho hi\r\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output "echo hi"
}

@test "read_setup: leading and trailing whitespace is trimmed" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\n   echo hi   \n' > "$f"
  run _read_setup_from_file "$f"
  assert_output "echo hi"
}

@test "read_setup: the final line is read even with no trailing newline" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\necho first\necho last-no-newline' > "$f"
  run _read_setup_from_file "$f"
  assert_output $'echo first\necho last-no-newline'
}

@test "read_setup: any [x] line ends the section, including an INI-hazard test-command line" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\necho one\n[ -f /tmp/x ]\necho two\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output "echo one"
  refute_output --partial "echo two"
}

@test "read_setup: the section resumes when a second [setup] header appears" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[setup]\nline1\n[caps]\ngit\n[setup]\nline2\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output $'line1\nline2'
}

@test "read_setup: a missing file returns empty at rc 0" {
  run _read_setup_from_file "$TEST_TEMP/nope/.cleat"
  assert_success
  assert_output ""
}

@test "read_setup: [Setup] is case-sensitive and not recognized as a header" {
  local f="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[Setup]\necho hi\n' > "$f"
  run _read_setup_from_file "$f"
  assert_output ""
}

# ── 2. Builder: _build_setup_payload / _setup_payload_hash ─────────────────

@test "build_setup_payload: inline-only [setup] lines are emitted verbatim, in order" {
  printf '[setup]\nsudo apt-get update\nsudo apt-get install -y jq\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output $'sudo apt-get update\nsudo apt-get install -y jq'
}

@test "build_setup_payload: a script directive inlines the file's bytes between begin/end markers, leading ./ stripped" {
  printf '#!/bin/sh\necho provisioning\n' > "$PROJECT/provision.sh"
  printf '[setup]\nscript ./provision.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output --partial "# cleat setup: begin script provision.sh"
  assert_output --partial "echo provisioning"
  assert_output --partial "# cleat setup: end script provision.sh"
  refute_output --partial "begin script ./provision.sh"
}

@test "build_setup_payload: inline and script directives interleave in file order" {
  printf 'echo two-content\n' > "$PROJECT/two.sh"
  printf '[setup]\necho one\nscript ./two.sh\necho three\n' > "$PROJECT/.cleat"
  local payload
  payload="$(_build_setup_payload "$PROJECT" main "$PROJECT/.cleat")"
  run awk '
    /^echo one$/{a=NR}
    /begin script two.sh/{b=NR}
    /^echo two-content$/{c=NR}
    /end script two.sh/{d=NR}
    /^echo three$/{e=NR}
    END{exit !(a && b && c && d && e && a<b && b<c && c<d && d<e)}
  ' <<< "$payload"
  assert_success
}

@test "build_setup_payload: a script path with spaces is inlined correctly" {
  printf 'echo spaced\n' > "$PROJECT/my script.sh"
  printf '[setup]\nscript ./my script.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output --partial "begin script my script.sh"
  assert_output --partial "echo spaced"
}

@test "build_setup_payload: an absolute script path is refused" {
  printf '[setup]\nscript /etc/hostname\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "must be project-relative"
}

@test "build_setup_payload: a script path containing '..' is refused" {
  printf '[setup]\nscript ../evil.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "may not contain '..'"
}

@test "build_setup_payload: a script directive of just './' resolves to an empty path and is refused" {
  printf '[setup]\nscript ./\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "empty script path"
}

@test "build_setup_payload: a missing script file is refused" {
  printf '[setup]\nscript ./nope.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "script not found"
}

@test "build_setup_payload: a symlinked script file is refused" {
  printf 'echo real\n' > "$PROJECT/real.sh"
  ln -s "$PROJECT/real.sh" "$PROJECT/link.sh"
  printf '[setup]\nscript ./link.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "may not be a symlink"
}

@test "build_setup_payload: a script reached through a symlinked parent directory escaping the project root is refused" {
  mkdir -p "$TEST_TEMP/outside"
  printf 'echo outside\n' > "$TEST_TEMP/outside/file.sh"
  ln -s "$TEST_TEMP/outside" "$PROJECT/linkdir"
  printf '[setup]\nscript ./linkdir/file.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "escapes the project directory"
}

@test "build_setup_payload: no [setup] section, or no .cleat at all, yields empty stdout at rc 0" {
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output ""
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output ""
}

@test "build_setup_payload: a box's .cleat.<box> [setup] fully replaces .cleat's, it never merges" {
  printf '[setup]\necho from-main\n' > "$PROJECT/.cleat"
  printf '[box.dev.setup]\necho from-dev\n'  >> "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" dev "$PROJECT/.cleat"
  assert_success
  assert_output "echo from-dev"
  refute_output --partial "from-main"
}

@test "build_setup_payload: a script at the limits of the door is inlined whole" {
  # The boundary of the refusal of the door (round T2): 65536 bytes in
  # lines of 4096 are allowed and every byte of them reaches the payload.
  local i
  for i in $(seq 1 16); do head -c 4095 /dev/zero | tr '\0' '#'; printf '\n'; done > "$PROJECT/exact.sh"
  printf '[setup]\nscript exact.sh\n' > "$PROJECT/.cleat"
  local rc=0
  _build_setup_payload "$PROJECT" main "$PROJECT/.cleat" > "$TEST_TEMP/payload" 2>&1 || rc=$?
  run echo "$rc"
  assert_output "0"
  local begin="# cleat setup: begin script exact.sh" end="# cleat setup: end script exact.sh"
  run _path_size "$TEST_TEMP/payload"
  assert_output "$(( ${#begin} + 1 + 65536 + 1 + ${#end} + 1 ))"
}

@test "setup_payload_hash: stable for an identical payload, changes on any inline edit" {
  local h1 h2 h3
  h1="$(_setup_payload_hash "echo one")"
  h2="$(_setup_payload_hash "echo one")"
  [[ "$h1" == "$h2" ]] || { echo "unstable: $h1 vs $h2"; return 1; }
  h3="$(_setup_payload_hash "echo one!")"
  [[ "$h1" != "$h3" ]] || { echo "an inline edit didn't change the hash"; return 1; }
}

@test "setup_payload_hash: changes when only the referenced script file's content changes" {
  printf 'echo v1\n' > "$PROJECT/provision.sh"
  printf '[setup]\nscript ./provision.sh\n' > "$PROJECT/.cleat"
  local payload1 h1
  payload1="$(_build_setup_payload "$PROJECT" main "$PROJECT/.cleat")"
  h1="$(_setup_payload_hash "$payload1")"
  printf 'echo v2\n' > "$PROJECT/provision.sh"
  local payload2 h2
  payload2="$(_build_setup_payload "$PROJECT" main "$PROJECT/.cleat")"
  h2="$(_setup_payload_hash "$payload2")"
  [[ "$h1" != "$h2" ]] || { echo "hash unchanged after the script file's content changed"; return 1; }
}

# ── 3. The setup hashes of the approved copy ─────────────────────────────────

@test "setup store: approving class P keeps the approved setup" {
  printf '[caps]\ndocker\n\n[setup]\necho hi\n' > "$PROJECT/.cleat"
  local h
  h="$(_th_record_setup "$PROJECT" main)"
  printf '[caps]\ndocker\ngit\n\n[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  run _cfg_setup_approved "$PROJECT" "$h"
  assert_success
  run cap_is_active git
  assert_success
}

@test "setup store: CLEAT_TRUST_PROJECT=1 approves no setup" {
  printf '[caps]\ndocker\n\n[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  run _cfg_store_setup "$PROJECT"
  assert_output ""
  run _read_setup_from_file "$(_project_caps_file "$PROJECT")"
  assert_output ""
}

@test "setup store: each approval of setup replaces the set, so an old script does not come back" {
  printf '[setup]\nscript ./prov.sh\n' > "$PROJECT/.cleat"
  printf 'echo v1\n' > "$PROJECT/prov.sh"
  local h1
  h1="$(_th_record_setup "$PROJECT" main)"
  printf 'echo v2\n' > "$PROJECT/prov.sh"
  _th_record_setup "$PROJECT" main >/dev/null
  printf 'echo v1\n' > "$PROJECT/prov.sh"
  run _cfg_setup_approved "$PROJECT" "$h1"
  assert_failure
}

@test "setup store: a box's own [setup] is approved by the hash of its own payload" {
  printf '[setup]\necho main\n[box.dev.setup]\necho dev\n' > "$PROJECT/.cleat"
  local hm hd
  hm="$(_th_record_setup "$PROJECT" main)"
  hd="$(_setup_payload_hash "$(_build_setup_payload "$PROJECT" dev)")"
  run _cfg_setup_approved "$PROJECT" "$hm"
  assert_success
  run _cfg_setup_approved "$PROJECT" "$hd"
  assert_success
  run _cfg_setup_approved "$PROJECT" "$(_setup_payload_hash "echo other")"
  assert_failure
}

# ── 4. The resolver for class S ──────────────────────────────────────────────

@test "resolve_setup_trust: a caps-only file never declares [setup]" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$PROJECT" >/dev/null 2>&1
  [[ "$_SETUP_DECLARED" == "0" ]] || { echo "declared=$_SETUP_DECLARED"; return 1; }
}

@test "resolve_setup_trust: off a terminal with no switch it says what was not applied and stays untrusted" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _is_interactive() { return 1; }
  run resolve_caps "$PROJECT"
  assert_success
  assert_output --partial "Not applied from .cleat, no terminal to ask: setup"
  resolve_caps "$PROJECT" >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 0
}

@test "resolve_setup_trust: CLEAT_TRUST_SETUP=1 approves the setup into the copy" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 1
  run _read_setup_from_file "$(_project_caps_file "$PROJECT")"
  assert_output "echo hi"
}

@test "resolve_setup_trust: the --trust-setup flag variable (_CLI_TRUST_SETUP) auto-trusts the same way" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _CLI_TRUST_SETUP=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  [[ "$_SETUP_TRUSTED" == "1" ]] || { echo "trusted=$_SETUP_TRUSTED"; return 1; }
  run _cfg_store_setup "$PROJECT"
  assert_output "$(_setup_payload_hash "echo hi")"
  _CLI_TRUST_SETUP=0
}

@test "resolve_setup_trust: a stored hash matching the current payload trusts silently, with no prompt" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _person
  run resolve_caps "$PROJECT" <<< "n"
  assert_success
  refute_output --partial "Apply it"
  resolve_caps "$PROJECT" <<< "n" >/dev/null 2>&1
  [[ "$_SETUP_TRUSTED" == "1" ]] || { echo "trusted=$_SETUP_TRUSTED"; return 1; }
}

@test "resolve_setup_trust: a stale stored hash triggers the re-prompt wording, declining it stays untrusted" {
  printf '[setup]\necho one\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  printf '[setup]\necho one\necho two\n' > "$PROJECT/.cleat"
  _person
  run resolve_caps "$PROJECT" <<< "n"
  assert_success
  assert_output --partial "changed since you approved"
  assert_output --partial "Kept the approved .cleat. The changes stay in the file."
  # The copy's setup stays approved and is what runs: a no keeps it.
  resolve_caps "$PROJECT" <<< "n" >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 1
  run _build_setup_payload "$PROJECT" main
  assert_output "echo one"
}

@test "resolve_setup_trust: a person's yes trusts and writes the copy" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person
  run resolve_caps "$PROJECT" <<< "y"
  assert_success
  assert_output --partial "Apply it?"
  _CFG_DONE=""
  resolve_caps "$PROJECT" < /dev/null >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 1
  run _cfg_store_setup "$PROJECT"
  refute_output ""
}

@test "resolve_setup_trust: a person's no (or Enter) says not applied and the next launch does not ask again" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person
  run resolve_caps "$PROJECT" <<< ""
  assert_output --partial "Not applied. The box starts without it."
  run resolve_caps "$PROJECT" <<< "y"
  refute_output --partial "Apply it?"
  assert_output --partial ".cleat has changes you declined. Review them: cleat trust"
  resolve_caps "$PROJECT" <<< "y" >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 0
  run _cfg_store_setup "$PROJECT"
  assert_output ""
}

@test "resolve_setup_trust: readonly mode never prompts, warns, or trusts" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person  # even with a person there, readonly must stay silent
  run resolve_caps "$PROJECT" readonly
  assert_success
  refute_output --partial "Apply it"
  refute_output --partial "Not applied"
  resolve_caps "$PROJECT" readonly >/dev/null 2>&1
  [[ "$_SETUP_TRUSTED" == "0" ]] || return 1
}

@test "resolve_setup_trust: the session cache avoids a second prompt within one process" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person
  resolve_caps "$PROJECT" <<< "y" >/dev/null 2>&1
  [[ "$_SETUP_TRUSTED" == "1" ]] || return 1
  local second
  second="$(resolve_caps "$PROJECT" 2>&1)"
  [[ "$second" != *"Apply it"* ]] || { echo "re-prompted: $second"; return 1; }
}

@test "resolve_setup_trust: a declined [setup] is not re-prompted in the same process (rejected session cache)" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  unset CLEAT_TRUST_SETUP
  _person
  resolve_caps "$PROJECT" <<< "n" >/dev/null 2>&1
  [[ "$_SETUP_TRUSTED" == "0" ]] || { echo "trusted=$_SETUP_TRUSTED"; return 1; }
  local second
  second="$(resolve_caps "$PROJECT" 2>&1)"
  [[ "$second" != *"Apply it"* ]] || { echo "re-prompted: $second"; return 1; }
  [[ "$second" != *"Not applied"* ]] || { echo "re-warned: $second"; return 1; }
}

@test "resolve_setup_trust: a [setup] rewritten after the approval does not reach the box" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  assert_equal "$_SETUP_TRUSTED" 1
  unset CLEAT_TRUST_SETUP
  printf '[setup]\necho hi\necho again\n' > "$PROJECT/.cleat"
  _CFG_DONE=""
  resolve_caps "$PROJECT" >/dev/null 2>&1
  run _build_setup_payload "$PROJECT" main
  assert_output "echo hi"
}

@test "resolve_setup_trust: CLEAT_TRUST_PROJECT=1 auto-trusts caps but never [setup]" {
  printf '[caps]\ndocker\n\n[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  cap_is_active docker || { echo "docker cap missing"; return 1; }
  [[ "$_SETUP_TRUSTED" == "0" ]] || { echo "setup unexpectedly trusted"; return 1; }
}

@test "resolve_setup_trust: an invalid [setup] script directive never blocks caps resolution" {
  printf '[caps]\ndocker\n\n[setup]\nscript /etc/hostname\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  run resolve_caps "$PROJECT"
  assert_success
  assert_output --partial "must be project-relative"
  resolve_caps "$PROJECT" >/dev/null 2>&1
  [[ "$_SETUP_DECLARED" == "0" ]] || { echo "declared=$_SETUP_DECLARED"; return 1; }
  cap_is_active docker || { echo "docker cap missing; ACTIVE_CAPS=${ACTIVE_CAPS[*]+${ACTIVE_CAPS[*]}}"; return 1; }
}

# ── 5. The setup rows of the one question ──────────────────────────────────

# The payloads the question shows: one bare [setup] section of <payload>.
_s_payload() {
  _CFG_PL_SEC=(setup)
  _CFG_PL=("$1")
}

# The question of a launch about a file whose [setup] holds the payload of
# _s_payload, first seen or changed against no copy.
_s_ask() {                               # <first|changed>
  printf '[setup]\nx\n' > "$TEST_TEMP/sprop"
  _cfg_ask "$PROJECT" launch "$1" "$TEST_TEMP/sprop" /dev/null/x "" "" ""
}

@test "setup_trust_prompt: payload lines are shown in the frame, bold under the value column" {
  _s_payload "echo hello-preview"
  run _s_ask first <<< "n"
  assert_output --partial "    $(printf '%b' "$DIM")Setup           $(printf '%b' "$RESET")runs once in the box as coder, full network access"
  assert_output --partial "                    $(printf '%b' "$BOLD")echo hello-preview"
}

@test "setup_trust_prompt: a payload over 15 lines is not asked about at a launch, cleat trust is named" {
  _s_payload "$(printf 'line%d\n' $(seq 1 16))"
  run _s_ask first <<< "y"
  assert_equal "$status" 2
  assert_output --partial "line15"
  refute_output --partial "line16"
  assert_output --partial "1 more line is not shown. Read it: cleat trust --show"
  assert_output --partial ".cleat asks for more than fits here. Review it: cleat trust"
  refute_output --partial "Apply it?"
  _s_payload "$(printf 'line%d\n' $(seq 1 15))"
  run _s_ask first <<< "n"
  assert_output --partial "line15"
  assert_output --partial "Apply it?"
}

@test "setup_trust_prompt: re-prompt wording appears once an approval exists" {
  _s_payload "echo hi"
  run _s_ask changed <<< "n"
  assert_output --partial "changed since you approved it"
  assert_output --partial "Setup changed"
  assert_output --partial "Apply the changes?"
}

@test "setup_trust_prompt: a raw ESC byte never reaches output; a literal backslash sequence stays literal text" {
  local payload esc
  payload="$(printf 'echo hi\n\x1bBADESC\n\\033[8m\n')"
  esc="$(printf '\x1b')"
  _s_payload "$payload"
  run _s_ask first <<< "n"
  # The rendered prompt legitimately contains OTHER raw ESC bytes (the
  # CLI's own BOLD/DIM/RESET color codes), so a blanket refute of any ESC
  # byte would false-fail; check the specific injected sequence instead.
  assert_output --partial "BADESC"
  refute_output --partial "${esc}BADESC"
  assert_output --partial "033"
}

# ── 6. Executor: _maybe_run_setup ───────────────────────────────────────────

@test "maybe_run_setup: no-op when undeclared, untrusted, or the container isn't running" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"

  # Case 1: nothing declared.
  _SETUP_DECLARED=0; _SETUP_TRUSTED=0
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run docker_exec_calls
  refute_output --partial "bash -e /home/coder/.cleat-setup.run"

  # Case 2: declared but untrusted.
  _SETUP_DECLARED=1; _SETUP_TRUSTED=0
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run docker_exec_calls
  refute_output --partial "bash -e /home/coder/.cleat-setup.run"

  # Case 3: declared, genuinely trusted, but the container isn't running.
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  is_running() { return 1; }
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run docker_exec_calls
  refute_output --partial "bash -e /home/coder/.cleat-setup.run"
}

@test "maybe_run_setup: execution is gated on the approved hash, not merely on the caller's flags" {
  printf '[setup]\nscript ./prov.sh\n' > "$PROJECT/.cleat"
  printf 'echo approved\n' > "$PROJECT/prov.sh"
  _th_record_setup "$PROJECT" main >/dev/null
  # The script is rewritten after the approval: the payload's hash is not
  # approved. Poking the flags alone must not be enough to make it run.
  printf 'echo rewritten\n' > "$PROJECT/prov.sh"
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  assert_output --partial "changed since it was approved"
  run docker_exec_calls
  refute_output --partial "bash -e /home/coder/.cleat-setup.run"
}

@test "maybe_run_setup: trusted with no run-once marker executes the payload as coder" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run assert_docker_exec_has "-e HOME=/home/coder -w /workspace"
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "maybe_run_setup: a run-once marker matching the current hash skips re-execution" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  local hash
  hash="$(_th_record_setup "$PROJECT" main)"
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  docker() {
    if [[ "$1" == "exec" ]]; then
      local a
      for a in "$@"; do
        [[ "$a" == "/home/coder/.cleat-setup-applied" ]] && { printf '%s' "$hash"; return 0; }
      done
    fi
    command docker "$@"
  }
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run docker_exec_calls
  refute_output --partial "bash -e /home/coder/.cleat-setup.run"
}

@test "maybe_run_setup: a run-once marker for a different hash re-executes" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  docker() {
    if [[ "$1" == "exec" ]]; then
      local a
      for a in "$@"; do
        [[ "$a" == "/home/coder/.cleat-setup-applied" ]] && { printf 'stale-marker'; return 0; }
      done
    fi
    command docker "$@"
  }
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "maybe_run_setup: the force flag re-runs even when the marker already matches, without querying it" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  run _maybe_run_setup "$CNAME" "$PROJECT" main 1
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
  run docker_exec_calls
  refute_output --partial "cat /home/coder/.cleat-setup-applied"
}

@test "maybe_run_setup: two commands are counted as two commands" {
  printf '[setup]\necho one\necho two\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Running project setup (2 commands, [setup] in .cleat)"
  assert_output --partial "Setup applied (2 commands)"
}

@test "maybe_run_setup: a successful run writes the marker and prints 'Setup applied'" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  assert_output --partial "Setup applied"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "Setup applied (1 command)"
  assert_output --partial "Running project setup (1 command, [setup] in .cleat)"
  run assert_docker_exec_has "tee /home/coder/.cleat-setup-applied"
  assert_success
}

@test "maybe_run_setup: a failing payload warns, skips the marker, and records the exit code" {
  printf '[setup]\nexit 5\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  docker() {
    [[ "$1" == "exec" && "$*" == *"bash -e /home/coder/.cleat-setup.run"* ]] && return 5
    command docker "$@"
  }
  _maybe_run_setup "$CNAME" "$PROJECT" main > "$TEST_TEMP/out.txt" 2>&1
  local rc=$?
  run cat "$TEST_TEMP/out.txt"
  assert_output --partial "Setup failed with exit code 5"
  [[ "$rc" == "0" ]] || { echo "unexpected outer rc: $rc"; return 1; }
  [[ "$_SETUP_LAST_RC" == "5" ]] || { echo "got _SETUP_LAST_RC=$_SETUP_LAST_RC"; return 1; }
  run docker_exec_calls
  refute_output --partial "tee /home/coder/.cleat-setup-applied"
}

@test "maybe_run_setup: [setup] rewritten after approval runs the approved copy, never the rewrite" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  _SETUP_DECLARED=1; _SETUP_TRUSTED=1
  mock_docker_ps "$CNAME"
  # Simulate an in-box (or racing) edit between approval and this exec.
  printf '[setup]\necho hi\necho a-late-addition\n' > "$PROJECT/.cleat"
  run _maybe_run_setup "$CNAME" "$PROJECT" main
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
  run _build_setup_payload "$PROJECT" main
  assert_output "echo hi"
}

# ── 7. Integration points ───────────────────────────────────────────────────

@test "integration: adding or editing [setup] never changes the config fingerprint (no-recreate guarantee)" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$PROJECT"
  resolve_env_args "$PROJECT"
  local h1
  h1="$(compute_config_fingerprint "$PROJECT")"

  printf '[caps]\ngit\n\n[setup]\necho hello\n' > "$PROJECT/.cleat"
  resolve_caps "$PROJECT"
  resolve_env_args "$PROJECT"
  local h2
  h2="$(compute_config_fingerprint "$PROJECT")"
  [[ "$h1" == "$h2" ]] || { echo "adding [setup] changed the fingerprint"; return 1; }

  printf '[caps]\ngit\n\n[setup]\necho different-now\necho more\n' > "$PROJECT/.cleat"
  resolve_caps "$PROJECT"
  resolve_env_args "$PROJECT"
  local h3
  h3="$(compute_config_fingerprint "$PROJECT")"
  [[ "$h1" == "$h3" ]] || { echo "editing [setup] changed the fingerprint"; return 1; }
}

@test "integration: cmd_run's tail applies [setup] on a fresh create" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_tty() { return 1; }
  is_running() {
    [[ "$1" == "$CNAME" ]] || return 1
    grep -q -- "--name $CNAME" "$DOCKER_CALLS" 2>/dev/null
  }
  run cmd_run "$PROJECT"
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "integration: cmd_start's tail applies [setup]" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_tty() { return 1; }
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  run cmd_start "$PROJECT"
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "integration: cmd_resume's tail applies [setup]" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_tty() { return 1; }
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  run cmd_resume "$PROJECT"
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "integration: cmd_claude applies [setup] before attaching" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_SETUP=1
  _is_tty() { return 1; }
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  run cmd_claude "$PROJECT"
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "integration: the kit overlay CLAUDE.md gains the box-provisioning [setup] guidance on a vanilla box" {
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Cleat box provisioning"
  assert_output --partial "[setup]"
  assert_output --partial "sudo apt-get install"
}

# ── 8. cmd_setup verb ────────────────────────────────────────────────────────

@test "cmd_setup --help: exits 0 with usage" {
  run cmd_setup --help
  assert_success
  assert_output --partial "Usage: cleat setup"
}

@test "cmd_setup: an unknown flag is an error" {
  run cmd_setup --bogus
  assert_failure
  assert_output --partial "Unknown setup option"
}

@test "cmd_setup: an invalid box name errors with the naming hint" {
  run cmd_setup "BAD_BOX!"
  assert_failure
  assert_output --partial "Invalid box name"
  assert_output --partial "Box names:"
}

@test "cmd_setup: no .cleat reports 'No [setup] section' and exits 0" {
  run cmd_setup
  assert_success
  assert_output --partial "No [setup] section"
}

@test "cmd_setup: a broken script directive reports 'Project [setup] is invalid' and exits 1" {
  printf '[setup]\nscript /etc/hostname\n' > "$PROJECT/.cleat"
  approve_cleat "$PROJECT"
  run cmd_setup
  assert_failure
  assert_output --partial "Project [setup] is invalid"
}

@test "cmd_setup --show: points at cleat trust before approval, prints Source/Commands/Hash/Trust/Marker and the payload after" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  run cmd_setup --show
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "[setup] in .cleat waits for your approval. Review it: cleat trust --show"
  refute_output --partial "echo hi"
  # --show never records anything.
  run _cfg_store_setup "$PROJECT"
  assert_output ""

  export CLEAT_TRUST_SETUP=1
  _is_interactive() { return 1; }
  resolve_caps "$PROJECT" >/dev/null 2>&1
  unset CLEAT_TRUST_SETUP
  _CFG_DONE=""
  run cmd_setup --show
  assert_success
  assert_output --partial ".cleat, as you approved it"
  assert_output --partial "Commands:"
  assert_output --partial "Hash:"
  assert_output --partial "Trust:"
  assert_output --partial "Marker:"
  assert_output --partial "approved"
  refute_output --partial "pending approval"
  assert_output --partial "echo hi"
}

@test "cmd_setup --show: reports 'unknown (box not running)' when the box is down" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  run cmd_setup --show
  assert_success
  assert_output --partial "unknown (box not running)"
}

@test "cmd_setup --show: reports 'applied' when the in-box marker matches" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  local hash
  hash="$(_th_record_setup "$PROJECT" main)"
  mock_docker_ps "$CNAME"
  docker() {
    if [[ "$1" == "exec" ]]; then
      local a
      for a in "$@"; do
        [[ "$a" == "/home/coder/.cleat-setup-applied" ]] && { printf '%s' "$hash"; return 0; }
      done
    fi
    command docker "$@"
  }
  run cmd_setup --show
  assert_success
  assert_output --partial "Marker:"
  assert_output --partial "applied"
  refute_output --partial "not applied"
}

@test "cmd_setup --show: reports 'not applied' when the in-box marker differs" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _th_record_setup "$PROJECT" main >/dev/null
  mock_docker_ps "$CNAME"
  docker() {
    if [[ "$1" == "exec" ]]; then
      local a
      for a in "$@"; do
        [[ "$a" == "/home/coder/.cleat-setup-applied" ]] && { printf 'stale-marker'; return 0; }
      done
    fi
    command docker "$@"
  }
  run cmd_setup --show
  assert_success
  assert_output --partial "not applied"
}

@test "cmd_setup: <box> --show reads the box's .cleat.<box>" {
  printf '[setup]\necho from-main\n' > "$PROJECT/.cleat"
  printf '[box.dev.setup]\necho from-dev-unique\n'  >> "$PROJECT/.cleat"
  approve_cleat "$PROJECT"
  run cmd_setup dev --show
  assert_success
  assert_output --partial "echo from-dev-unique"
  refute_output --partial "from-main"
}

@test "cmd_setup: run mode on a stopped box requires the box to be running" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  approve_cleat "$PROJECT"
  run cmd_setup
  assert_failure
  assert_output --partial "is not running"
}

@test "cmd_setup: run mode on an untrusted [setup] refuses with 'not approved'" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  mock_docker_ps "$CNAME"
  _is_interactive() { return 1; }
  run cmd_setup
  assert_failure
  assert_output --partial "not approved"
}

@test "cmd_setup: run mode on a trusted [setup] executes with force and exits 0" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  mock_docker_ps "$CNAME"
  export CLEAT_TRUST_SETUP=1
  _is_interactive() { return 1; }
  run cmd_setup
  assert_success
  run assert_docker_exec_has "runuser -u coder -- bash -e /home/coder/.cleat-setup.run"
  assert_success
}

@test "cmd_setup: a failing payload propagates its real exit code" {
  printf '[setup]\nexit 7\n' > "$PROJECT/.cleat"
  mock_docker_ps "$CNAME"
  export CLEAT_TRUST_SETUP=1
  _is_interactive() { return 1; }
  docker() {
    [[ "$1" == "exec" && "$*" == *"bash -e /home/coder/.cleat-setup.run"* ]] && return 7
    command docker "$@"
  }
  run cmd_setup
  assert_failure 7
}

# ── 9. Warner: _warn_unknown_cleat_sections ─────────────────────────────────

@test "warn_unknown_sections: an unknown [foo] section in .cleat warns by name; known sections stay silent" {
  printf '[caps]\ngit\n[resources]\nmemory = 4g\n[setup]\necho hi\n[foo]\nbar\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$PROJECT"
  assert_output --partial "Unknown section [foo]"
  refute_output --partial "Unknown section [caps]"
  refute_output --partial "Unknown section [resources]"
  refute_output --partial "Unknown section [setup]"
}

@test "warn_unknown_sections: [fork] is known in a project .cleat and in the global config" {
  # Shipped broken: [fork] was in neither allow-list, so a project using
  # `exclude = node_modules` was told its section was unknown and ignored on
  # every single launch. Reported from a real host run 2026-07-29. [fork] is
  # valid in both scopes: `exclude` is project-only, `dir` is global-only, and
  # the section name itself is legitimate in each.
  printf '[fork]\nexclude = node_modules\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$PROJECT"
  refute_output --partial "Unknown section [fork]"
  refute_output --partial "is ignored"
}

@test "warn_unknown_sections: [fork] in the global config is silent" {
  printf '[fork]\ndir = /Volumes/fast/forks\n' > "$CLEAT_GLOBAL_CONFIG"
  run resolve_caps "$PROJECT"
  refute_output --partial "Unknown section"
  refute_output --partial "is ignored"
}

@test "warn_unknown_sections: [kits] in a project .cleat gets the global-only hint" {
  printf '[kits]\nworker = sonnet\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$PROJECT"
  assert_output --partial "Section [kits] in .cleat is ignored"
  assert_output --partial "global config only"
}

@test "warn_unknown_sections: [claude] in a project .cleat gets a line of its own" {
  printf '[claude]\ncleat-section = off\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$PROJECT"
  assert_output --partial "Section [claude] in .cleat is ignored"
  assert_output --partial "read from the global config only"
  refute_output --partial "Unknown section"
}

@test "warn_unknown_sections: [claude] in the global config is silent" {
  printf '[claude]\ncleat-section = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run resolve_caps "$PROJECT"
  refute_output --partial "Unknown section"
  refute_output --partial "is ignored"
}

@test "warn_unknown_sections: [setup] in the global config gets the project-only hint" {
  printf '[setup]\necho hi\n' > "$CLEAT_GLOBAL_CONFIG"
  run resolve_caps "$PROJECT"
  assert_output --partial "Section [setup] in the global config is ignored"
  assert_output --partial "project-only"
}

@test "warn_unknown_sections: [kits] in the global config is silent" {
  printf '[kits]\nworker = sonnet\n' > "$CLEAT_GLOBAL_CONFIG"
  run resolve_caps "$PROJECT"
  refute_output --partial "Unknown section"
  refute_output --partial "is ignored"
}

@test "warn_unknown_sections: a browser section in the global config is silent" {
  # The global config is where browser origins live, so the section is known
  # there. Reporting it as unknown would read as "cleat browser allow is broken".
  printf '[browser]\norigin = auth.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  run resolve_caps "$PROJECT"
  refute_output --partial "Unknown section"
  refute_output --partial "is ignored"
}

# Round H (H2): a project's [browser] is read, approved only by a person at
# a terminal. Under the switch nothing of it applies and nothing calls the
# section ignored or unknown. A box form has no meaning: an unknown section.
@test "warn_unknown_sections: a browser section in a project .cleat is read, a box form of it is unknown" {
  printf '[browser]\norigin = auth.example.com\n[box.dev.browser]\norigin = x.example.com\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  resolve_caps "$PROJECT" > "$TEST_TEMP/brs.out" 2>&1
  run printf '%s' "${_CFG_BROWSER_HOSTS:-}"
  assert_output ""
  run cat "$TEST_TEMP/brs.out"
  refute_output --partial "Section [browser] in .cleat is ignored"
  refute_output --partial "Unknown section [browser]"
  assert_output --partial "Unknown section [box.dev.browser]"
}

@test "warn_unknown_sections: fires at most once per file per process" {
  printf '[foo]\nbar\n' > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  local out
  out="$(resolve_caps "$PROJECT" 2>&1; resolve_caps "$PROJECT" 2>&1)"
  local n
  n="$(printf '%s\n' "$out" | grep -c "Unknown section \[foo\]")"
  [[ "$n" == "1" ]] || { echo "expected 1 warning, got $n"; return 1; }
}

@test "warn_unknown_sections: a raw ESC byte in a section name is sanitized before rendering" {
  local esc
  esc="$(printf '\x1b')"
  printf '[%sfoo]\nbar\n' "$esc" > "$PROJECT/.cleat"
  export CLEAT_TRUST_PROJECT=1
  run resolve_caps "$PROJECT"
  # The warn() line legitimately carries OTHER raw ESC bytes (the CLI's own
  # AMBER/DIM/RESET color codes), so a blanket refute of any ESC byte would
  # false-fail; check the specific injected byte next to the section name.
  assert_output --partial "Unknown section [foo]"
  refute_output --partial "${esc}foo"
}

# ── 10. cmd_trust extension ──────────────────────────────────────────────────

@test "cmd_trust: caps + [setup] approves both and prints both approval lines" {
  printf '[caps]\ndocker\n\n[setup]\necho one\necho two\n' > "$PROJECT/.cleat"
  run cmd_trust --yes
  assert_success
  assert_output --partial "Approved caps: docker"
  assert_output --partial "Approved setup: 2 commands"
  run _cfg_store_setup "$PROJECT"
  assert_output "$(_setup_payload_hash "$(printf 'echo one\necho two')")"
}

@test "cmd_trust: a setup-only file is approved and prints no caps line" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  run cmd_trust --yes
  assert_success
  assert_output --partial "Approved setup: 1 command"
  refute_output --partial "Approved setup: 1 commands"
  refute_output --partial "Approved caps:"
  run _read_setup_from_file "$(_project_caps_file "$PROJECT")"
  assert_output "echo hi"
}

@test "cmd_trust: a caps-only file prints no setup line and approves no setup" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  run cmd_trust --yes
  assert_success
  assert_output --partial "Approved caps: git"
  refute_output --partial "Approved setup:"
  run _cfg_store_setup "$PROJECT"
  assert_output ""
}

@test "cmd_trust: an invalid [setup] warns 'not approved' but still records the caps" {
  printf '[caps]\ndocker\n\n[setup]\nscript /etc/hostname\n' > "$PROJECT/.cleat"
  run cmd_trust --yes
  assert_success
  assert_output --partial "invalid, not approved"
  assert_output --partial "Approved caps: docker"
}

# ── 11. Sanitizer: _sanitize_repo_str ───────────────────────────────────────

@test "sanitize_repo_str: strips raw ESC, BEL, and DEL bytes" {
  local input esc bel del got
  esc="$(printf '\x1b')"; bel="$(printf '\x07')"; del="$(printf '\x7f')"
  input="a${esc}b${bel}c${del}d"
  got="$(_sanitize_repo_str "$input")"
  [[ "$got" == "abcd" ]] || { echo "got: $got"; return 1; }
}

@test "sanitize_repo_str: keeps tab characters" {
  local input tab got
  tab="$(printf '\t')"
  input="a${tab}b"
  got="$(_sanitize_repo_str "$input")"
  [[ "$got" == "a${tab}b" ]] || { echo "got: $got"; return 1; }
}

@test "sanitize_repo_str: doubles backslashes" {
  run _sanitize_repo_str 'a\b\c'
  assert_output 'a\\b\\c'
}

@test "sanitize_repo_str: leaves normal text untouched" {
  run _sanitize_repo_str "plain text, nothing special 123"
  assert_output "plain text, nothing special 123"
}

@test "print_caps: sanitizes an injected control sequence in the single-category caps line" {
  local cap esc
  esc="$(printf '\x1b')"
  cap="$(printf '\x1bBADESC\\033TAIL')"
  ACTIVE_CAPS=("$cap")
  run _print_caps "  " "Caps:" "      "
  # The rendered line legitimately contains OTHER raw ESC bytes (the CLI's
  # own color codes), so check the specific injected sequence, not any ESC.
  assert_output --partial "BADESC"
  refute_output --partial "${esc}BADESC"
  assert_output --partial "033"
}

@test "print_caps: sanitizes the mount row when caps split into mount and sandbox categories" {
  local cap esc
  esc="$(printf '\x1b')"
  cap="$(printf '\x1bBADESC\\033TAIL')"
  ACTIVE_CAPS=("docker" "$cap")
  run _print_caps "  " "Caps:" "      "
  assert_output --partial "mount:"
  assert_output --partial "sandbox:"
  assert_output --partial "BADESC"
  refute_output --partial "${esc}BADESC"
  assert_output --partial "033"
}

@test "cmd_status: sanitizes an injected control sequence in an ignored cap name" {
  # A name Cleat does not know never reaches the caps display. It is named in
  # the ignored-cap warning instead, which must sanitize it the same way. git
  # is there so the file still has a cap to trust.
  local cap esc
  esc="$(printf '\x1b')"
  cap="$(printf '\x1bBADESC\\033TAIL')"
  printf '[caps]\ngit\n%s\n' "$cap" > "$PROJECT/.cleat"
  approve_cleat "$PROJECT"
  run cmd_status "$PROJECT"
  assert_output --partial "Ignoring unknown capability"
  assert_output --partial "BADESC"
  refute_output --partial "${esc}BADESC"
  assert_output --partial "033"
}

@test "cmd_trust: sanitizes an injected control sequence in an ignored cap name" {
  # The hostile name is not a cap, so it is never approved: "Approved caps"
  # names only git, and the name shows up sanitized in the ignored-cap warning.
  local cap esc
  esc="$(printf '\x1b')"
  cap="$(printf '\x1bBADESC\\033TAIL')"
  printf '[caps]\ngit\n%s\n' "$cap" > "$PROJECT/.cleat"
  run cmd_trust --yes
  assert_success
  assert_output --partial "Approved caps: git"
  assert_output --partial "Ignoring unknown capability"
  assert_output --partial "BADESC"
  refute_output --partial "${esc}BADESC"
  assert_output --partial "033"
}

# ── 12. Box-aware trust/untrust ──────────────────────────────────────────────
#
# _trust_target is the shared (project, box) parser for `cleat trust` and
# `cleat untrust`. The grammar is backward compatible: a lone path (absolute or
# an existing dir) still selects the main box, a lone valid box name selects
# that box of the current dir, and `<path> <box>` names both.

@test "trust_target: a lone path keeps the main box (legacy form)" {
  run _trust_target "$PROJECT"
  assert_success
  assert_output "$PROJECT"$'\t'main
}

@test "trust_target: path + box selects that box" {
  run _trust_target "$PROJECT" web
  assert_success
  assert_output "$PROJECT"$'\t'web
}

@test "trust_target: a lone valid box name selects that box of the current dir" {
  # cwd is $PROJECT (see setup); no ./web dir exists, so 'web' reads as a box.
  run _trust_target web
  assert_success
  [[ "${output##*$'\t'}" == "web" ]] || { echo "box: ${output##*$'\t'}"; return 1; }
}

@test "trust_target: a lone valid box name is a box even when a same-named dir exists" {
  # Disambiguation is syntax-only (a '/' makes a path): a bare valid box name
  # is ALWAYS that box, regardless of a same-named subdir. This keeps trust and
  # untrust symmetric over time (a build creating ./web must not silently turn
  # `cleat untrust web` into a no-op). Guards the security fix.
  mkdir -p "$PROJECT/web"
  run _trust_target web
  assert_success
  [[ "${output##*$'\t'}" == "web" ]] || { echo "box: ${output##*$'\t'}"; return 1; }
}

@test "trust_target: a lone token that is neither a path shape nor a valid box name is a path" {
  # The fallthrough else-branch: box stays main, project is the literal token,
  # so the caller's 'no .cleat file' error names what the user typed.
  run _trust_target 'Weird Name'
  assert_success
  [[ "${output##*$'\t'}" == "main" ]] || { echo "box: ${output##*$'\t'}"; return 1; }
  [[ "${output%%$'\t'*}" == "$(resolve_project 'Weird Name')" ]] || { echo "proj: ${output%%$'\t'*}"; return 1; }
}

@test "trust_target: a project path containing a tab is refused (control-char guard)" {
  # Refused before the tab-delimited print, so a tab
  # in the path can't split wrong and slip past that guard.
  run _trust_target "$(printf 'a\tb')"
  assert_failure
  assert_output --partial "control characters"
}

@test "trust_target: an invalid box name in the box slot fails" {
  run _trust_target "$PROJECT" "Bad Box"
  assert_failure
  assert_output --partial "Invalid box name"
}

@test "trust_target: too many positionals fail" {
  run _trust_target "$PROJECT" web extra
  assert_failure
  assert_output --partial "Unexpected argument"
}

@test "cmd_trust <box>: approves the whole project, the box section with it" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  printf '[box.web.caps]\ngit\ndocker\n'   >> "$PROJECT/.cleat"
  run cmd_trust --yes web
  assert_success
  assert_output --partial "An approval covers the whole project now, every box of it."
  assert_output --partial "Approved caps: git"
  run _cfg_sec "$(_project_caps_file "$PROJECT")" box.web.caps
  assert_output "$(printf 'docker\ngit')"
}

@test "cmd_trust <box>: a box with no section of its own reads the project's" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  run cmd_trust --yes web
  assert_success
  assert_output --partial "Approved caps: git"
  run _read_caps_from_file "$(_project_caps_file "$PROJECT")" web
  assert_output "git"
}

@test "cmd_trust <path> <box>: the two-arg form acts on the path's project" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  printf '[box.web.caps]\ndocker\n'   >> "$PROJECT/.cleat"
  run cmd_trust --yes . web
  assert_success
  run _cfg_sec "$(_project_caps_file "$PROJECT")" box.web.caps
  assert_output "docker"
}

@test "cmd_trust --list: the project flips green to yellow when a box section changes" {
  GREEN='<G>'; YELLOW='<Y>'
  printf '[box.web.caps]\ngit\n'   >> "$PROJECT/.cleat"
  cmd_trust --yes web >/dev/null
  cmd_trust --list > "$TEST_TEMP/l1"
  run grep -F " $PROJECT" "$TEST_TEMP/l1"
  assert_output --partial "<G>"
  refute_output --partial "<Y>"
  printf '[box.web.caps]\ngit\ndocker\n'   >> "$PROJECT/.cleat"
  cmd_trust --list > "$TEST_TEMP/l2"
  run grep -F " $PROJECT" "$TEST_TEMP/l2"
  assert_output --partial "<Y>"
}

@test "cmd_untrust <box>: removes the approval of the whole project" {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  printf '[box.web.caps]\ndocker\n'   >> "$PROJECT/.cleat"
  cmd_trust --yes >/dev/null
  run cmd_untrust web
  assert_success
  assert_output --partial "Removed trust"
  assert_output --partial "An approval covers the whole project now, every box of it."
  run _project_caps_file "$PROJECT"
  assert_output "/dev/null/cleat-no-approval"
}

@test "cmd_untrust <box>: reports 'was not trusted' with the box tag" {
  run cmd_untrust web
  assert_success
  assert_output --partial "was not trusted"
  assert_output --partial "An approval covers the whole project now"
}

# ── 13. Multiple script directives ───────────────────────────────────────────
#
# A [setup] section may list any number of `script <path>` directives, mixed
# with inline commands, in any order. Each is inlined at its position.

@test "build_setup: two script directives inline in order, each framed" {
  printf 'echo first\n' > "$PROJECT/a.sh"
  printf 'echo second\n' > "$PROJECT/b.sh"
  printf '[setup]\nscript ./a.sh\nscript ./b.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output --partial "# cleat setup: begin script a.sh"
  assert_output --partial "echo first"
  assert_output --partial "# cleat setup: end script a.sh"
  assert_output --partial "# cleat setup: begin script b.sh"
  assert_output --partial "echo second"
  local ai bi
  ai="$(printf '%s\n' "$output" | grep -n "begin script a.sh" | cut -d: -f1)"
  bi="$(printf '%s\n' "$output" | grep -n "begin script b.sh" | cut -d: -f1)"
  [[ "$ai" -lt "$bi" ]] || { echo "a=$ai b=$bi"; return 1; }
}

@test "build_setup: scripts and inline commands preserve their interleaved order" {
  printf 'echo from-script\n' > "$PROJECT/mid.sh"
  printf '[setup]\necho before\nscript ./mid.sh\necho after\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  local before mid after
  before="$(printf '%s\n' "$output" | grep -n '^echo before$' | cut -d: -f1)"
  mid="$(printf '%s\n' "$output" | grep -n 'begin script mid.sh' | cut -d: -f1)"
  after="$(printf '%s\n' "$output" | grep -n '^echo after$' | cut -d: -f1)"
  [[ "$before" -lt "$mid" && "$mid" -lt "$after" ]] || { echo "b=$before m=$mid a=$after"; return 1; }
}

@test "setup_hash: changing the second of two scripts changes the payload hash" {
  printf 'echo first\n' > "$PROJECT/a.sh"
  printf 'echo second\n' > "$PROJECT/b.sh"
  printf '[setup]\nscript ./a.sh\nscript ./b.sh\n' > "$PROJECT/.cleat"
  local h1 h2
  h1="$(_setup_payload_hash "$(_build_setup_payload "$PROJECT" main "$PROJECT/.cleat")")"
  printf 'echo second-CHANGED\n' > "$PROJECT/b.sh"
  h2="$(_setup_payload_hash "$(_build_setup_payload "$PROJECT" main "$PROJECT/.cleat")")"
  [[ -n "$h1" && "$h1" != "$h2" ]] || { echo "h1=$h1 h2=$h2"; return 1; }
}

@test "build_setup: a bad second script fails the whole payload" {
  printf 'echo ok\n' > "$PROJECT/a.sh"
  printf '[setup]\nscript ./a.sh\nscript ./missing.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_failure
  assert_output --partial "script not found"
}

# ── 14. Shipped examples (examples/setup/*) ──────────────────────────────────
#
# Guard the copy-paste examples from rotting: they must parse, and their script
# directives must resolve, through the real builder.

@test "examples: the shipped dotnet .cleat builds a non-empty [setup] payload" {
  local dir="$PROJECT_ROOT/examples/setup/dotnet"
  [[ -f "$dir/.cleat" ]] || { echo "missing $dir/.cleat"; return 1; }
  run _build_setup_payload "$dir" main "$dir/.cleat"
  assert_success
  assert_output --partial "dotnet-sdk-8.0"
}

@test "examples: the shipped python .cleat inlines provision.sh via the script directive" {
  local dir="$PROJECT_ROOT/examples/setup/python"
  run _build_setup_payload "$dir" main "$dir/.cleat"
  assert_success
  assert_output --partial "# cleat setup: begin script provision.sh"
  assert_output --partial "astral.sh/uv"
}

@test "examples: the shipped rust .cleat inlines both scripts, in order" {
  local dir="$PROJECT_ROOT/examples/setup/rust"
  run _build_setup_payload "$dir" main "$dir/.cleat"
  assert_success
  assert_output --partial "begin script scripts/toolchain.sh"
  assert_output --partial "begin script scripts/tools.sh"
  local t1 t2
  t1="$(printf '%s\n' "$output" | grep -n "begin script scripts/toolchain.sh" | cut -d: -f1)"
  t2="$(printf '%s\n' "$output" | grep -n "begin script scripts/tools.sh" | cut -d: -f1)"
  [[ "$t1" -lt "$t2" ]] || { echo "toolchain=$t1 tools=$t2"; return 1; }
}

@test "examples: every shipped example .cleat declares a [setup] section" {
  local base="$PROJECT_ROOT/examples/setup" d
  for d in "$base"/*/; do
    [[ -f "${d}.cleat" ]] || { echo "no .cleat in $d"; return 1; }
    [[ -n "$(_read_setup_from_file "${d}.cleat")" ]] || { echo "no [setup] in ${d}.cleat"; return 1; }
  done
}

@test "setup: a tab after the script directive is still a script, not a command" {
  # `"script "*` matched only a SPACE. `script<TAB>provision.sh` fell through
  # to the default arm and was handed to the shell as a command line, so the
  # trust preview and the payload both showed it as an arbitrary command while
  # the user had written a script directive.
  printf '[setup]\nscript\tprovision.sh\n' > "$TEST_TEMP/project/.cleat"
  printf '#!/bin/sh\necho hi\n' > "$TEST_TEMP/project/provision.sh"
  run _build_setup_payload "$TEST_TEMP/project" main "$TEST_TEMP/project/.cleat"
  assert_success
  assert_output --partial "echo hi"
  refute_output --partial "script	provision.sh"
}

# B-16 of round C: a setup script under .cleat.work/ is refused, judged by
# the identity of its folders and never by the text of its path.
@test "build_setup: a script under .cleat.work is refused by identity, in every spelling" {
  mkdir -p "$PROJECT/.cleat.work/main" "$PROJECT/tools"
  printf 'echo scratch\n' > "$PROJECT/.cleat.work/main/x.sh"
  ln -s "$PROJECT/.cleat.work/main" "$PROJECT/linked"
  local line
  for line in 'script .cleat.work/main/x.sh' 'script ././.cleat.work/main/x.sh' 'script linked/x.sh'; do
    printf '[setup]\n%s\n' "$line" > "$PROJECT/.cleat"
    run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
    assert_failure
    assert_output --partial "may not be in .cleat.work"
  done
  # A script beside it, outside the folder, is built.
  printf 'echo fine\n' > "$PROJECT/tools/ok.sh"
  printf '[setup]\nscript tools/ok.sh\n' > "$PROJECT/.cleat"
  run _build_setup_payload "$PROJECT" main "$PROJECT/.cleat"
  assert_success
  assert_output --partial "echo fine"
}

@test "setup_trust_prompt: the headline and the payload are folded for a person at a window of 80 columns" {
  local long
  long="$(printf 'word%.0s ' $(seq 1 25))"
  _s_payload "echo $long"
  _is_tty() { return 0; }
  _term_size() { printf '40 80'; }
  run _s_ask changed <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ This project's .cleat changed since you approved it"
  assert_line --index 1 "    Setup changed   runs once in the box as coder, full network access"
  # A command is folded under its first character, at column 20, never cut.
  assert_line --index 2 --regexp '^                    echo word word'
  assert_line --index 3 --regexp '^                    word word'
  local line
  while IFS= read -r line; do
    [[ ${#line} -le 80 ]] || fail "a row passes 80 columns: $line"
  done <<< "$output"
}

@test "cmd_setup: the explicit verb asks even after a no at a launch" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person
  run resolve_caps "$PROJECT" <<< "n"
  assert_output --partial "Apply it?"
  mock_docker_ps "$CNAME"
  _CFG_DONE=""
  run cmd_setup <<< "n"
  assert_output --partial "Apply it?"
}

# T9 of round T: no box starts in cleat setup, so a no on a project first
# seen is answered as cleat trust answers it.
@test "cmd_setup: a no on a project first seen says nothing was approved, no box starts" {
  printf '[setup]\necho hi\n' > "$PROJECT/.cleat"
  _person
  mock_docker_ps "$CNAME"
  run cmd_setup <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "▸ Nothing was approved."
  refute_output --partial "The box starts without it."
  # A launch keeps its own words.
  _CFG_DONE=""
  _CFG_ASK_DECLINED=0
  _cfg_dir "$PROJECT"
  rm -f "$_CFG_D/declined"
  run resolve_caps "$PROJECT" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "▸ Not applied. The box starts without it."
}
