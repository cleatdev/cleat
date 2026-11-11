#!/usr/bin/env bats
load "../setup"
load "../lib/egress_fixtures"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  # Override config paths to use test temp directory
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  _first_run_tip_file="$CLEAT_CONFIG_DIR/.tip-shown"
  mkdir -p "$CLEAT_CONFIG_DIR"
}

teardown() { _common_teardown; }

# ── _read_caps_from_file ───────────────────────────────────────────────────

@test "read_caps: returns empty for missing file" {
  run _read_caps_from_file "$TEST_TEMP/nonexistent"
  assert_success
  assert_output ""
}

@test "read_caps: reads caps from [caps] section" {
  cat > "$TEST_TEMP/config" << 'EOF'
[caps]
git
env
EOF
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_line --index 0 "git"
  assert_line --index 1 "env"
}

@test "read_caps: ignores lines outside [caps] section" {
  cat > "$TEST_TEMP/config" << 'EOF'
# some comment
random_line
[caps]
git
[other]
not_a_cap
EOF
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_output "git"
  refute_output --partial "random_line"
  refute_output --partial "not_a_cap"
}

@test "read_caps: skips comments and empty lines in [caps]" {
  cat > "$TEST_TEMP/config" << 'EOF'
[caps]
# this is a comment
git

env
EOF
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_line --index 0 "git"
  assert_line --index 1 "env"
}

@test "read_caps: handles whitespace around cap names" {
  cat > "$TEST_TEMP/config" << 'EOF'
[caps]
  git
  env
EOF
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_line --index 0 "git"
  assert_line --index 1 "env"
}

@test "read_caps: handles CRLF line endings" {
  printf '[caps]\r\ngit\r\nssh\r\n' > "$TEST_TEMP/config"
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_line --index 0 "git"
  assert_line --index 1 "ssh"
}

@test "read_caps: reads the last cap when the file has NO trailing newline" {
  # The exact shape of a hand-edited .cleat that dropped its last cap before the
  # fix: `printf '[caps]\nenv'` with no final newline.
  printf '[caps]\nenv' > "$TEST_TEMP/config"
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_output "env"
}

@test "read_caps: reads the last cap with CRLF AND no trailing newline" {
  printf '[caps]\r\ngit\r\nenv' > "$TEST_TEMP/config"
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_line --index 0 "git"
  assert_line --index 1 "env"
}

@test "read_caps: a no-newline final line is still filtered if it's a comment" {
  # The trailing-line fallback must not start emitting comments/blank lines.
  printf '[caps]\ngit\n# trailing comment no newline' > "$TEST_TEMP/config"
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_output "git"
  refute_output --partial "comment"
}

@test "read_caps: a no-newline final line outside [caps] is ignored" {
  printf '[caps]\ngit\n[other]\nnot_a_cap' > "$TEST_TEMP/config"
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  assert_output "git"
  refute_output --partial "not_a_cap"
}

@test "read_caps: a .cleat that links to a regular file is still read" {
  # Deliberate. A special file at .cleat reads as absent, but .cleat and the
  # global config are commonly symlinked from a dotfiles repo, so a link to a
  # regular file is followed, as the plain redirect before it was.
  mkdir -p "$TEST_TEMP/dotfiles" "$TEST_TEMP/proj"
  printf '[caps]\ngit\n[resources]\nmemory = 4g\n' > "$TEST_TEMP/dotfiles/cleat"
  ln -s "$TEST_TEMP/dotfiles/cleat" "$TEST_TEMP/proj/.cleat"
  run _read_caps_from_file "$TEST_TEMP/proj/.cleat" main
  assert_success
  assert_output "git"
  run _read_resource_from_file "$TEST_TEMP/proj/.cleat" memory main
  assert_output "4g"
}

@test "read_caps: a directory at .cleat reads as absent, without an error" {
  mkdir -p "$TEST_TEMP/proj/.cleat"
  run _read_caps_from_file "$TEST_TEMP/proj/.cleat"
  assert_success
  assert_output ""
}

@test "write_caps: preserves sections from CRLF file" {
  printf '[other]\r\nsomething\r\n[caps]\r\ngit\r\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_output "ssh"
}

# ── _write_caps_to_file ───────────────────────────────────────────────────

@test "write_caps: creates file with [caps] section" {
  _write_caps_to_file "$TEST_TEMP/config" git env
  run cat "$TEST_TEMP/config"
  assert_output --partial "[caps]"
  assert_output --partial "git"
  assert_output --partial "env"
}

@test "write_caps: creates parent directories" {
  _write_caps_to_file "$TEST_TEMP/deep/nested/config" git
  run cat "$TEST_TEMP/deep/nested/config"
  assert_output --partial "[caps]"
  assert_output --partial "git"
}

@test "write_caps: preserves non-caps sections" {
  cat > "$TEST_TEMP/config" << 'EOF'
[other]
something
[caps]
git
EOF
  _write_caps_to_file "$TEST_TEMP/config" env
  run cat "$TEST_TEMP/config"
  assert_output --partial "[other]"
  assert_output --partial "something"
  assert_output --partial "[caps]"
  assert_output --partial "env"
  refute_output --partial "git"
}

@test "write_caps: empty list produces no [caps] section" {
  _write_caps_to_file "$TEST_TEMP/config"
  run cat "$TEST_TEMP/config"
  refute_output --partial "[caps]"
}

# ── resolve_caps ────────────────────────────────────────────────────────────

@test "resolve_caps: empty when no config exists" {
  resolve_caps "$TEST_TEMP/project"
  [[ ${#ACTIVE_CAPS[@]} -eq 0 ]]
}

@test "resolve_caps: reads from global config" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  resolve_caps "$TEST_TEMP/project"
  assert_equal "${#ACTIVE_CAPS[@]}" 1
  [[ "${ACTIVE_CAPS[0]}" == "git" ]]
}

@test "resolve_caps: unions global and project configs" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
env
EOF
  resolve_caps "$TEST_TEMP/project"
  assert_equal "${#ACTIVE_CAPS[@]}" 2
  # Both git and env should be present
  local has_git=false has_env=false
  for cap in "${ACTIVE_CAPS[@]}"; do
    [[ "$cap" == "git" ]] && has_git=true
    [[ "$cap" == "env" ]] && has_env=true
  done
  $has_git && $has_env
}

@test "resolve_caps: deduplicates caps present in both files" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat" << 'EOF'
[caps]
git
env
EOF
  resolve_caps "$TEST_TEMP/project"
  # Should have exactly 2, not 3
  [[ ${#ACTIVE_CAPS[@]} -eq 2 ]]
}

@test "resolve_caps: includes CLI --cap flags" {
  _CLI_CAPS=(git)
  resolve_caps "$TEST_TEMP/project"
  assert_equal "${#ACTIVE_CAPS[@]}" 1
  [[ "${ACTIVE_CAPS[0]}" == "git" ]]
}

@test "resolve_caps: CLI caps don't duplicate config caps" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  _CLI_CAPS=(git env)
  resolve_caps "$TEST_TEMP/project"
  [[ ${#ACTIVE_CAPS[@]} -eq 2 ]]
}

# ── cap_is_active ───────────────────────────────────────────────────────────

@test "cap_is_active: true when cap is in ACTIVE_CAPS" {
  ACTIVE_CAPS=(git env)
  run cap_is_active git
  assert_success
}

@test "cap_is_active: false when cap is not in ACTIVE_CAPS" {
  ACTIVE_CAPS=(git)
  run cap_is_active env
  assert_failure
}

@test "cap_is_active: false when ACTIVE_CAPS is empty" {
  ACTIVE_CAPS=()
  run cap_is_active git
  assert_failure
}

# ── cmd_config --list ──────────────────────────────────────────────────────

@test "config --list: shows all capabilities with status markers" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  run cmd_config --list
  assert_success
  assert_output --partial "git"
  assert_output --partial "env"
  assert_output --partial "Capabilities"
}

# ── cmd_config --enable / --disable ────────────────────────────────────────

@test "config --enable: enables a capability" {
  run cmd_config --enable git
  assert_success
  assert_output --partial "git enabled"

  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git"
}

@test "config --enable: unsafe-rm is refused for a project or a box and nothing is written" {
  # resolve_caps strips unsafe-rm from every project .cleat. The direct mode
  # printed "unsafe-rm enabled" and wrote [caps] unsafe-rm for a cap the next
  # launch ignores with a warning.
  local d="$TEST_TEMP/urm-proj"
  mkdir -p "$d"
  cd "$d"
  run cmd_config --project --enable unsafe-rm
  assert_failure
  assert_output --partial "unsafe-rm is accepted only from your global config or --cap"
  assert_output --partial "cleat config --enable unsafe-rm"
  refute_output --partial "unsafe-rm enabled"
  assert [ ! -e "$d/.cleat" ]
  run cmd_config az --enable unsafe-rm
  assert_failure
  assert [ ! -e "$d/.cleat" ]
  # The global config still takes it, and a project can still disable it.
  run cmd_config --enable unsafe-rm
  assert_success
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "unsafe-rm"
  run cmd_config --project --disable unsafe-rm
  assert_success
}

@test "config --enable: enables multiple caps sequentially" {
  cmd_config --enable git
  cmd_config --enable env
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_line --index 0 "git"
  assert_line --index 1 "env"
}

@test "config --enable: idempotent, enabling twice doesn't duplicate" {
  cmd_config --enable git
  cmd_config --enable git
  local count
  count=$(_read_caps_from_file "$CLEAT_GLOBAL_CONFIG" | wc -l)
  [[ "$count" -eq 1 ]]
}

@test "config --disable: removes a capability" {
  cmd_config --enable git
  cmd_config --enable env
  run cmd_config --disable git
  assert_success
  assert_output --partial "git disabled"

  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "env"
}

@test "config --enable: rejects unknown capability" {
  run cmd_config --enable foobar
  assert_failure
  assert_output --partial "Unknown capability"
}

@test "config --disable: missing name shows error" {
  run cmd_config --disable
  assert_failure
  assert_output --partial "Missing capability name"
}

# ── cmd_config --project ───────────────────────────────────────────────────

@test "config --project --enable: writes to .cleat in current directory" {
  cd "$TEST_TEMP"
  run cmd_config --project --enable git
  assert_success
  run _read_caps_from_file "$TEST_TEMP/.cleat"
  assert_output "git"
}

# ── .cleat.env scaffolding ─────────────────────────────────────────────────

@test "config --enable env: scaffolds .cleat.env when missing" {
  cd "$TEST_TEMP"
  run cmd_config --enable env
  assert_success
  assert [ -f "$TEST_TEMP/.cleat.env" ]
  run cat "$TEST_TEMP/.cleat.env"
  assert_output --partial "project environment variables"
  assert_output --partial "KEY=VALUE"
}

@test "config --enable env: does not overwrite existing .cleat.env" {
  cd "$TEST_TEMP"
  echo "MY_VAR=test" > "$TEST_TEMP/.cleat.env"
  cmd_config --enable env
  run cat "$TEST_TEMP/.cleat.env"
  assert_output "MY_VAR=test"
}

# ── Interactive text fallback ─────────────────────────────────────────────

@test "config text: non-TTY falls back to text mode" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< "done"
  assert_success
  assert_output --partial "Capabilities"
  assert_output --partial "Saved"
}

@test "config text: toggle and save writes to config" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< $'git\ndone'
  assert_success
  assert_output --partial "git enabled"
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git"
}

@test "config text: q cancels without saving" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< $'git\nq'
  assert_success
  assert_output --partial "Cancelled"
  # Should not have saved
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output ""
}

@test "config text: unknown cap shows warning" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< $'foobar\nq'
  assert_success
  assert_output --partial "Unknown capability"
}

@test "config text: toggle on then off" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< $'ssh\nssh\ndone'
  assert_success
  assert_output --partial "ssh enabled"
  assert_output --partial "ssh disabled"
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output ""
}

# ── TUI picker draw ──────────────────────────────────────────────────────

@test "config draw: shows checkmark for enabled cap" {
  run _config_picker_draw 0 "git,env"
  assert_output --partial "git"
  assert_output --partial "env"
}

@test "config draw: shows pointer on cursor row" {
  run _config_picker_draw 2 ""
  # Row 2 is env, should have the pointer
  assert_output --partial "▸"
}

@test "config draw: shows all capabilities" {
  run _config_picker_draw 0 ""
  assert_output --partial "git"
  assert_output --partial "ssh"
  assert_output --partial "env"
  assert_output --partial "hooks"
}

# ── Keypress reader ───────────────────────────────────────────────────────

@test "_read_keypress: space returns SPACE" {
  local result
  result="$(_read_keypress <<< " ")"
  [[ "$result" == "SPACE" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: q returns QUIT" {
  local result
  result="$(printf 'q' | _read_keypress)"
  [[ "$result" == "QUIT" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: enter returns ENTER" {
  local result
  result="$(_read_keypress <<< "")"
  [[ "$result" == "ENTER" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: up arrow returns UP" {
  local result
  result="$(printf '\033[A' | _read_keypress)"
  [[ "$result" == "UP" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: down arrow returns DOWN" {
  local result
  result="$(printf '\033[B' | _read_keypress)"
  [[ "$result" == "DOWN" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: bare escape returns ESC" {
  local result
  result="$(printf '\033' | _read_keypress)"
  [[ "$result" == "ESC" ]] || { echo "got: $result"; return 1; }
}

@test "_read_keypress: arrows in either form, Esc alone or twice, chords and longer sequences" {
  local s
  for s in $'\e[A:UP' $'\eOA:UP' $'\e[B:DOWN' $'\eOB:DOWN' $'\e[C:RIGHT' $'\eOC:RIGHT' $'\e[D:LEFT' $'\eOD:LEFT' $'\e:ESC' $'\e\e:ESC' $'\e\e[B:OTHER' $'\eb:OTHER' $'\e[1;5C:OTHER' $'\e[15~:OTHER'; do
    run _read_keypress <<< "${s%:*}"
    assert_output "${s##*:}"
  done
  # A longer sequence is read to its end, so the key after it is the next key.
  local two
  two="$( { _read_keypress; _read_keypress; } < <(printf '\033[15~q') )"
  run printf '%s' "$two"
  assert_output "OTHER
QUIT"
  # A long one too, with nine bytes after the bracket (xterm's
  # modifyOtherKeys form): none of it is left to read as a key.
  two="$( { _read_keypress; _read_keypress; } < <(printf '\033[27;5;127~q') )"
  run printf '%s' "$two"
  assert_output "OTHER
QUIT"
  # Each byte waits a second at most: ESC O with nothing after is a chord,
  # and the key typed later is a key of its own. fd 7: bats owns fd 3.
  local k1 k2
  exec 7< <(printf '\033O'; sleep 2; printf 'q')
  k1="$(_read_keypress <&7)"
  k2="$(_read_keypress <&7)"
  exec 7<&-
  assert_equal "$k1" OTHER
  assert_equal "$k2" QUIT
}

# ── _write_resources_to_file ───────────────────────────────────────────────

@test "write_resources: writes memory and cpus" {
  _write_resources_to_file "$TEST_TEMP/config" 4g 2
  run cat "$TEST_TEMP/config"
  assert_line --index 0 "[resources]"
  assert_output --partial "memory = 4g"
  assert_output --partial "cpus = 2"
}

@test "write_resources: omits an unset key" {
  _write_resources_to_file "$TEST_TEMP/config" 8g ""
  run cat "$TEST_TEMP/config"
  assert_output --partial "memory = 8g"
  refute_output --partial "cpus ="
}

@test "write_resources: both unset writes no [resources] section" {
  : > "$TEST_TEMP/config"
  _write_resources_to_file "$TEST_TEMP/config" "" ""
  run cat "$TEST_TEMP/config"
  refute_output --partial "[resources]"
}

@test "write_resources: sentinels default/all clear their keys" {
  _write_resources_to_file "$TEST_TEMP/config" default all
  run cat "$TEST_TEMP/config"
  refute_output --partial "[resources]"
  refute_output --partial "default"
  refute_output --partial "all"
}

@test "write_resources: preserves [caps] and [setup], replaces only [resources]" {
  printf '[caps]\ngit\n\n[setup]\nscript boot.sh\n\n[resources]\nmemory = 2g\n' > "$TEST_TEMP/config"
  _write_resources_to_file "$TEST_TEMP/config" 6g ""
  run cat "$TEST_TEMP/config"
  assert_output --partial "[caps]"
  assert_output --partial "git"
  assert_output --partial "[setup]"
  assert_output --partial "script boot.sh"
  assert_output --partial "memory = 6g"
  refute_output --partial "memory = 2g"
}

@test "write_resources: a CRLF [resources] header is replaced, not duplicated" {
  printf '[resources]\r\nmemory = 2g\r\n' > "$TEST_TEMP/config"
  _write_resources_to_file "$TEST_TEMP/config" 8g 4
  run grep -c '^\[resources\]$' "$TEST_TEMP/config"
  assert_output "1"
}

@test "write_resources: a [setup] final line with NO trailing newline survives" {
  # The pre-fix caps writer dropped a no-trailing-newline last line; the resources
  # writer must never corrupt a hand-edited [setup] the same way.
  printf '[setup]\nscript build.sh' > "$TEST_TEMP/config"   # NO trailing newline
  _write_resources_to_file "$TEST_TEMP/config" 4g ""
  run cat "$TEST_TEMP/config"
  assert_output --partial "script build.sh"
  assert_output --partial "memory = 4g"
}

# ── _config_cycle_value ────────────────────────────────────────────────────

@test "cycle: next advances through the memory ring" {
  run _config_cycle_value next default "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "4g"
}

@test "cycle: next wraps from the last stop back to the sentinel" {
  run _config_cycle_value next 8g "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "default"
}

@test "cycle: prev wraps from the sentinel to the last stop" {
  run _config_cycle_value prev default "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "8g"
}

@test "cycle: a hand-set custom value stays reachable after the last stop" {
  run _config_cycle_value next 8g 16g "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "16g"
}

@test "cycle: a custom value equal to a ring stop does not double-append" {
  # custom=4g is already a preset, so cycling off 8g must land on the sentinel,
  # not on a duplicate 4g stop.
  run _config_cycle_value next 8g 4g "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "default"
}

@test "cycle: an off-ring current lands on the first stop" {
  run _config_cycle_value next 99g "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "default"
}

# ── machine-sized resource rings ───────────────────────────────────────────
# The picker must offer what THIS Docker can honour: never more cores than the
# daemon reports (dockerd errors above NCPU), never less memory headroom than
# the VM actually has (the fixed 8g ceiling hid 24 GB VMs).

@test "mem ring: global scope climbs in real stops to the VM size" {
  _docker_vm_memory() { echo $(( 24 * 1073741824 )); }
  _docker_vm_configured_gb() { echo 24; }
  run _config_mem_choices global
  assert_success
  assert_output "default 4g 6g 8g 12g 16g 24g"
}

@test "mem ring: the last stop is the VM size even off the ladder" {
  _docker_vm_memory() { echo $(( 10 * 1073741824 )); }
  _docker_vm_configured_gb() { echo 10; }
  run _config_mem_choices global
  assert_success
  assert_output "default 4g 6g 8g 10g"
}

@test "mem ring: project scope stops at the runtime clamp" {
  _docker_vm_memory() { echo $(( 64 * 1073741824 )); }
  _docker_vm_configured_gb() { echo 64; }
  run _config_mem_choices project
  assert_success
  assert_output "default 4g 6g 8g"
}

# The clamp the ring stops at and the clamp resolve_box_memory applies are two
# separate constants in the source. If they drift, the picker offers a project
# value the box silently will not get. This is the cross-check.
@test "config: project ring stops at the runtime clamp" {
  local last cfg
  _docker_vm_memory() { echo $(( 64 * 1073741824 )); }
  _docker_vm_configured_gb() { echo 64; }
  last="$(_config_mem_choices project)"
  last="${last##* }"
  cfg="$TEST_TEMP/proj/.cleat"
  mkdir -p "$TEST_TEMP/proj"
  printf '[resources]\nmemory = %s\n' "$last" > "$cfg"
  run resolve_box_memory "$TEST_TEMP/proj" main
  assert_success
  assert_output "$last"
}

@test "mem ring: an unsizeable VM falls back to the static ring" {
  _docker_vm_memory() { echo ""; }
  _docker_vm_configured_gb() { echo ""; }
  run _config_mem_choices global
  assert_success
  assert_output "default 4g 6g 8g"
}

@test "cpu ring: built from the daemon's real core count" {
  _daemon_ncpu() { echo 24; }
  run _config_cpu_choices
  assert_success
  assert_output "all 1 2 4 8 16 24"
}

@test "cpu ring: never offers more cores than the machine has" {
  _daemon_ncpu() { echo 4; }
  run _config_cpu_choices
  assert_success
  assert_output "all 1 2 4"
}

@test "cpu ring: a single-core daemon still gets a usable ring" {
  _daemon_ncpu() { echo 1; }
  run _config_cpu_choices
  assert_success
  assert_output "all 1"
}

@test "cpu ring: an unknown core count falls back to the static ring" {
  _daemon_ncpu() { echo ""; }
  run _config_cpu_choices
  assert_success
  assert_output "all 1 2 4 8"
}

# ── graduated memory warnings ──────────────────────────────────────────────
# Escalating, because a ceiling reads as free until a box grows into it. The
# note is ALWAYS two lines so the picker's redraw math stays constant.

@test "mem note: silent at or below the project cap" {
  run _config_mem_note 8g 24
  assert_success
  assert_output ""
}

@test "mem note: a mild note above the cap but well under the VM" {
  run _config_mem_note 12g 64
  assert_success
  assert_output --partial "not a reservation"
  refute_output --partial "warning:"
}

@test "mem note: escalates past half the VM" {
  run _config_mem_note 16g 24
  assert_success
  assert_output --partial "over half the 24 GB Docker VM"
  refute_output --partial "warning:"
}

@test "mem note: the top tier warns at the whole VM" {
  run _config_mem_note 24g 24
  assert_success
  assert_output --partial "warning:"
  assert_output --partial "the whole Docker VM"
}

@test "mem note: always exactly two lines at every tier" {
  local v
  for v in default 8g 12g 16g 24g 48g; do
    n="$(_config_mem_note "$v" 24 | wc -l | tr -d ' ')"
    [[ "$n" -eq 2 ]] || { echo "$v produced $n lines, want 2"; return 1; }
  done
}

@test "mem note: an unknown VM size still notes above the cap" {
  run _config_mem_note 16g ""
  assert_success
  assert_output --partial "not a reservation"
}

# On a Docker Desktop VM left at its 8 GB default, 8g is BOTH the ring's top
# stop and the whole VM. The picker note and the save-time block must agree:
# with the 8 GB floor checked first the picker said nothing and then ENTER
# printed the full amber paragraph.
@test "mem note: the whole-VM tier fires even at the project cap on a small VM" {
  run _config_mem_note 8g 8
  assert_success
  assert_output --partial "warning:"
  assert_output --partial "the whole Docker VM"
}

@test "mem note: picker note and save warning agree on a small VM" {
  local note_fires block_fires
  note_fires=0; block_fires=0
  _config_mem_note 8g 8 | grep -q 'warning:' && note_fires=1
  [[ -n "$(_config_mem_warn_block 8g 8)" ]] && block_fires=1
  [[ "$note_fires" -eq "$block_fires" ]] || {
    echo "disagreement: note=$note_fires block=$block_fires"; return 1; }
  # and both stay silent one step below the whole VM
  note_fires=0; block_fires=0
  _config_mem_note 4g 8 | grep -q 'warning:' && note_fires=1
  [[ -n "$(_config_mem_warn_block 4g 8)" ]] && block_fires=1
  [[ "$note_fires" -eq 0 && "$block_fires" -eq 0 ]] || {
    echo "should both be silent: note=$note_fires block=$block_fires"; return 1; }
}

# The derived default on a small VM is 4g. That is not a choice the user made,
# so it must not nag: the two milder tiers stay behind the 8 GB floor.
@test "mem note: a 4g default on a 6 GB VM stays quiet" {
  run _config_mem_note 4g 6
  assert_success
  assert_output ""
}

@test "mem warn block: the full reason only at the whole-VM tier" {
  run _config_mem_warn_block 16g 24
  assert_success
  assert_output ""
  run _config_mem_warn_block 24g 24
  assert_success
  assert_output --partial "OOM killer"
}

# ── _config_row_kind ───────────────────────────────────────────────────────

@test "row_kind: caps map to cap:<name>, then mem, then cpus, then gen" {
  run _config_row_kind 0; assert_output "cap:git"
  run _config_row_kind 5; assert_output "cap:docker"
  run _config_row_kind 6; assert_output "cap:unsafe-rm"
  run _config_row_kind 7; assert_output "mem"
  run _config_row_kind 8; assert_output "cpus"
  run _config_row_kind 9; assert_output "gen"
}

# ── draw: resource + generate rows ─────────────────────────────────────────

@test "config draw: renders the Resources group with memory and cpus values" {
  run _config_picker_draw 0 "" 4g 2 0 0
  assert_output --partial "Resources"
  assert_output --partial "memory"
  assert_output --partial "4g"
  assert_output --partial "cpus"
}

@test "config draw: shows chevrons on the cursored resource row" {
  # Memory is the first resource row, just past the caps. Its index is
  # ${#KNOWN_CAPS[@]} (7 caps here), so the cursor sits on it at 7.
  run _config_picker_draw 7 "" 4g all 0 0
  assert_output --partial "‹ 4g ›"
}

@test "config draw: the generate row appears only when show_gen=1" {
  run _config_picker_draw 0 "" default all 1 0
  assert_output --partial "this project's .cleat"
  run _config_picker_draw 0 "" default all 0 0
  refute_output --partial "this project's .cleat"
}

# ── cmd_config --memory / --cpus (direct mode) ─────────────────────────────

@test "config --memory: sets the global memory limit" {
  run cmd_config --memory 4g
  assert_success
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" memory
  assert_output "4g"
}

@test "config --cpus: sets the global cpus limit and preserves memory" {
  cmd_config --memory 4g
  run cmd_config --cpus 2
  assert_success
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" memory
  assert_output "4g"
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" cpus
  assert_output "2"
}

@test "config --memory default: clears the key" {
  cmd_config --memory 4g
  run cmd_config --memory default
  assert_success
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" memory
  assert_output ""
}

@test "config --memory: rejects an invalid value" {
  run cmd_config --memory lots
  assert_failure
  assert_output --partial "Invalid memory value"
}

@test "config --cpus: rejects a zero value" {
  run cmd_config --cpus 0
  assert_failure
  assert_output --partial "Invalid cpus value"
}

@test "config --memory: a missing value is an error, not a silent clear" {
  run cmd_config --memory
  assert_failure
  assert_output --partial "Missing value"
}

@test "config --project --memory: writes to .cleat and preserves [caps]" {
  cd "$TEST_TEMP"
  cmd_config --project --enable git
  run cmd_config --project --memory 8g
  assert_success
  run cat "$TEST_TEMP/.cleat"
  assert_output --partial "[caps]"
  assert_output --partial "git"
  assert_output --partial "memory = 8g"
}

@test "config <box> --memory: writes the box's section into .cleat, not a new file" {
  # THE footgun this feature retires: the old path created a .cleat.dev holding
  # only [resources], which then REPLACED .cleat and silently stripped that
  # box's caps and [setup]. A section cannot strip anything.
  cd "$TEST_TEMP"
  printf '[caps]\ngit\nssh\n[setup]\nmake bootstrap\n' > "$TEST_TEMP/.cleat"
  run cmd_config dev --memory 4g
  assert_success
  [ ! -e "$TEST_TEMP/.cleat.dev" ] || { echo "a per-box file was created"; return 1; }
  run _read_resource_from_file "$TEST_TEMP/.cleat" memory dev
  assert_output "4g"
  # and the box kept everything it inherits
  run _read_caps_from_file "$TEST_TEMP/.cleat" dev
  assert_output --partial "git"
  run _read_setup_from_file "$TEST_TEMP/.cleat" dev
  assert_output --partial "make bootstrap"
}

# ── cmd_config --list: resources ───────────────────────────────────────────

@test "config --list: shows the Resources block with configured values" {
  printf '[resources]\nmemory = 6g\ncpus = 2\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_config --list
  assert_success
  assert_output --partial "Resources"
  assert_output --partial "6g"
  assert_output --partial "2"
}

@test "config --list: shows default markers when resources are unset" {
  run cmd_config --list
  assert_success
  assert_output --partial "Resources"
  assert_output --partial "default"
  assert_output --partial "all"
}

# ── text picker: resources + generate + EOF ────────────────────────────────

@test "config text: memory keyword with a space sets the value" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'memory 6g\ndone'
  assert_success
  assert_output --partial "memory set to 6g"
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" memory
  assert_output "6g"
}

# Text mode types a size rather than cycling a ring, so it can name anything.
# It must carry the VM size into the save path or a piped whole-VM ceiling is
# written in total silence (the TUI and direct mode both warn).
@test "config text: a whole-VM ceiling still prints the warning off a terminal" {
  _docker_vm_memory() { echo $(( 24 * 1073741824 )); }
  _docker_vm_configured_gb() { echo 24; }
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'memory 24g\ndone'
  assert_success
  assert_output --partial "entire Docker VM"
  assert_output --partial "OOM killer"
}

@test "config text: project scope states the 8 GB cap" {
  run _config_picker_text "$TEST_TEMP/.cleat" "project" "$TEST_TEMP" <<< "q"
  assert_success
  assert_output --partial "caps memory at 8 GB"
}

@test "config text: memory keyword tolerates spaces around = (mirrors the file)" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'memory = 4g\ndone'
  assert_success
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" memory
  assert_output "4g"
}

@test "config text: cpus keyword sets the value" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'cpus 2\ndone'
  assert_success
  run _read_resource_from_file "$CLEAT_GLOBAL_CONFIG" cpus
  assert_output "2"
}

@test "config text: a bad resource value warns specifically, not 'Unknown capability'" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'memory lots\nq'
  assert_success
  assert_output --partial "Not a memory value"
  refute_output --partial "Unknown capability"
}

@test "config text: a genuinely unknown word still warns Unknown capability" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" <<< $'wobble\nq'
  assert_success
  assert_output --partial "Unknown capability"
}

@test "config text: EOF cancels cleanly instead of looping" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "" < /dev/null
  assert_success
  assert_output --partial "Cancelled"
}

@test "config text: project keyword generates ./.cleat when confirmed" {
  cd "$TEST_TEMP"
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'git\nproject\ndone\ny'
  assert_success
  assert_output --partial "Wrote"
  run _read_caps_from_file "$TEST_TEMP/.cleat"
  assert_output "git"
}

@test "config text: project keyword is inert in project scope" {
  run _config_picker_text "$TEST_TEMP/.cleat" "project" "$TEST_TEMP" <<< $'project\nq'
  assert_success
  assert_output --partial "only applies to the global config"
}

# ── _generate_project_cleat ────────────────────────────────────────────────

@test "generate: a fresh .cleat gets the friendly header" {
  local d="$TEST_TEMP/fresh"
  _generate_project_cleat "$d" 4g 2 git
  run cat "$d/.cleat"
  assert_output --partial "Cleat project config"
  assert_output --partial "[caps]"
  assert_output --partial "git"
  assert_output --partial "memory = 4g"
}

@test "generate: an existing .cleat keeps [setup] byte-for-byte, no header added" {
  local d="$TEST_TEMP/existing"
  mkdir -p "$d"
  # A [setup] line containing a bracket token must not be mistaken for a section.
  printf '[setup]\nscript [ -f flag ] && ./boot.sh\n' > "$d/.cleat"
  _generate_project_cleat "$d" 8g "" docker
  run cat "$d/.cleat"
  assert_output --partial 'script [ -f flag ] && ./boot.sh'
  assert_output --partial "docker"
  assert_output --partial "memory = 8g"
  refute_output --partial "Cleat project config"
}

# ── _config_generate_project (confirm gate) ────────────────────────────────

@test "generate confirm: nothing selected is a no-op, writes no file" {
  local d="$TEST_TEMP/nada"
  mkdir -p "$d"
  run _config_generate_project "$d" "" ""
  assert_success
  assert_output --partial "Nothing to write"
  [[ ! -f "$d/.cleat" ]]
}

@test "generate confirm: refuses to write in \$HOME" {
  run _config_generate_project "$HOME" 4g "" git
  assert_success
  assert_output --partial "Not writing .cleat"
  [[ ! -f "$HOME/.cleat" ]]
}

@test "generate confirm: docker is called out and a declined write leaves no file" {
  local d="$TEST_TEMP/decline"
  mkdir -p "$d"
  run _config_generate_project "$d" 4g "" git docker <<< "n"
  assert_success
  assert_output --partial "full host control once trusted"
  assert_output --partial "Skipped"
  [[ ! -f "$d/.cleat" ]]
}

@test "generate confirm: an approved write lands the caps and resources" {
  local d="$TEST_TEMP/approve"
  mkdir -p "$d"
  run _config_generate_project "$d" 4g 2 git <<< "y"
  assert_success
  assert_output --partial "Wrote"
  run _read_caps_from_file "$d/.cleat"
  assert_output "git"
  run _read_resource_from_file "$d/.cleat" memory
  assert_output "4g"
}

@test "generate confirm: unsafe-rm is never stamped into a project .cleat" {
  local d="$TEST_TEMP/urm-gen"
  mkdir -p "$d"
  run _config_generate_project "$d" "" "" git unsafe-rm <<< "y"
  assert_success
  run _read_caps_from_file "$d/.cleat"
  assert_output "git"
  # unsafe-rm alone leaves nothing to write.
  local e="$TEST_TEMP/urm-gen-only"
  mkdir -p "$e"
  run _config_generate_project "$e" "" "" unsafe-rm
  assert_output --partial "Nothing to write"
  [[ ! -f "$e/.cleat" ]]
}

@test "editor save: a project-scope save drops unsafe-rm and says so" {
  local d="$TEST_TEMP/urm-edit"
  mkdir -p "$d"
  run _config_editor_save "$d/.cleat" project "$d" "git,unsafe-rm" default default 0 0
  assert_success
  assert_output --partial "it is accepted only from your global config"
  run _read_caps_from_file "$d/.cleat"
  assert_output "git"
  # A global save keeps it.
  run _config_editor_save "$CLEAT_GLOBAL_CONFIG" global "" "git,unsafe-rm" default default 0 0
  assert_success
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_line "unsafe-rm"
}

# ── _config_load_resource (the custom-pin derivation the TUI relies on) ─────
# The second (tab-delimited) field is the "custom pin": a hand-set value NOT on
# the preset ring, which _config_cycle_value folds back in so it stays reachable.
# The TUI is the only consumer, so these direct tests are the only guard.

@test "load_resource: an off-ring value is returned as its own custom pin" {
  printf '[resources]\nmemory = 16g\n' > "$TEST_TEMP/config"
  run _config_load_resource "$TEST_TEMP/config" memory default
  assert_output $'16g\t16g'
}

@test "load_resource: an on-ring value has an empty custom pin" {
  printf '[resources]\nmemory = 8g\n' > "$TEST_TEMP/config"
  run _config_load_resource "$TEST_TEMP/config" memory default
  # field 1 = 8g, field 2 (custom) = empty
  [[ "${output%%$'\t'*}" == "8g" ]] || { echo "field1: ${output%%$'\t'*}"; return 1; }
  [[ "${output#*$'\t'}" == "" ]] || { echo "field2 not empty: ${output#*$'\t'}"; return 1; }
}

@test "load_resource: an unset value maps to the sentinel with no custom pin" {
  : > "$TEST_TEMP/config"
  run _config_load_resource "$TEST_TEMP/config" memory default
  [[ "${output%%$'\t'*}" == "default" ]] || { echo "field1: ${output%%$'\t'*}"; return 1; }
  [[ "${output#*$'\t'}" == "" ]] || { echo "field2: ${output#*$'\t'}"; return 1; }
}

@test "load_resource: a decimal off-ring cpus keeps its custom pin" {
  printf '[resources]\ncpus = 1.5\n' > "$TEST_TEMP/config"
  run _config_load_resource "$TEST_TEMP/config" cpus all
  assert_output $'1.5\t1.5'
}

@test "load_resource: an off-ring value stays reachable through a full cycle round-trip" {
  # End-to-end: load derives the pin, cycle keeps it reachable. This is what
  # protects a hand-set 16g in the editor. prev (not next) is the distinguishing
  # direction: 16g is the ring's last stop, so next wraps to the sentinel in both
  # the correct and a pin-dropped world, but prev only reaches 16g if the pin survives.
  printf '[resources]\nmemory = 16g\n' > "$TEST_TEMP/config"
  local pair mem custom
  pair="$(_config_load_resource "$TEST_TEMP/config" memory default)"
  mem="${pair%%$'\t'*}"; custom="${pair#*$'\t'}"
  run _config_cycle_value prev "$mem" "$custom" "${_CONFIG_MEM_CHOICES[@]}"
  assert_output "8g"
}

# ── draw redraw invariant (line count = the tui's draw_lines formula) ───────
# The TUI's cursor-up math uses draw_lines = ncaps+7 (+2 with the generate row).
# It MUST equal the physical lines _config_picker_draw emits, or every keypress
# desyncs the redraw. These pin the draw side of that invariant. The +7 (was +5)
# is the always-two-line memory note area added with the VM-sized memory ring.

@test "config draw: emits exactly ncaps+7 lines in project scope" {
  local n
  n="$(_config_picker_draw 0 "" default all 0 0 | wc -l | tr -d ' ')"
  [[ "$n" -eq $(( ${#KNOWN_CAPS[@]} + 7 )) ]] || { echo "got $n, want $(( ${#KNOWN_CAPS[@]} + 7 ))"; return 1; }
}

@test "config draw: emits exactly ncaps+9 lines with the generate row (global scope)" {
  local n
  n="$(_config_picker_draw 0 "" default all 1 0 | wc -l | tr -d ' ')"
  [[ "$n" -eq $(( ${#KNOWN_CAPS[@]} + 9 )) ]] || { echo "got $n, want $(( ${#KNOWN_CAPS[@]} + 9 ))"; return 1; }
}

# The note area is RESERVED, not conditional: the count must not move when the
# memory value crosses a warning tier, or the redraw desyncs exactly when the
# user is arrowing through the big values. This is the invariant that makes the
# two constants above safe.
@test "config draw: line count is identical at every memory warning tier" {
  local base warned danger
  base="$(_config_picker_draw 0 "" default all 0 0 24 | wc -l | tr -d ' ')"
  warned="$(_config_picker_draw 0 "" 16g all 0 0 24 | wc -l | tr -d ' ')"
  danger="$(_config_picker_draw 0 "" 24g all 0 0 24 | wc -l | tr -d ' ')"
  [[ "$base" -eq "$warned" && "$base" -eq "$danger" ]] || {
    echo "line counts drifted: default=$base 16g=$warned 24g=$danger"; return 1; }
}

@test "config draw: renders the top-tier memory warning inline" {
  run _config_picker_draw 0 "" 24g all 0 0 24
  assert_success
  assert_output --partial "the whole Docker VM"
}

@test "config draw: no memory note at or below the project cap" {
  run _config_picker_draw 0 "" 8g all 0 0 24
  assert_success
  refute_output --partial "note:"
  refute_output --partial "warning:"
}

# The note is one thing said over two lines, so both carry the colour of the
# first. The second line of the warning was grey under an amber first line,
# which read as a new sentence that had nothing to do with the one above it.
@test "config draw: both lines of the memory note carry the colour of its first, amber for a warning and dim for a note" {
  local amber=$'\033[38;5;214m' dim=$'\033[2m' r=$'\033[0m' k=$'\033[2K'
  run _config_picker_draw 0 "" 24g all 0 0 24
  assert_success
  assert_line "${k}  ${amber}warning: 24 GB is the whole Docker VM. A box that grows into it${r}"
  assert_line "${k}  ${amber}         starves the daemon, so Linux OOM-kills inside the VM.${r}"
  run _config_picker_draw 0 "" 16g all 0 0 24
  assert_success
  assert_line "${k}  ${dim}note: over half the 24 GB Docker VM. Two boxes at this ceiling can${r}"
  assert_line "${k}  ${dim}      oversubscribe it, so run one at a time.${r}"
}

# ── row width (a row that wraps desyncs the redraw) ─────────────────────────
# The TUI repositions by counting lines, so one row wider than the window moved
# every later frame down a line and left the old header behind. The draw cuts
# each row one column short of the width the TUI passes as its tenth argument.

# The widest line in columns: escapes out, then every UTF-8 continuation byte,
# so each glyph is one byte and a C-locale awk counts columns.
_cfg_widest() {
  sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' | LC_ALL=C tr -d '\200-\277' \
    | LC_ALL=C awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }'
}
# A frame with every escape out, so a row reads as it shows.
_cfg_plain() { sed $'s/\033\\[[0-9;?]*[A-Za-z]//g'; }

# Every row state in one stream at <cols>: every cap ticked, the cursor on each
# row in turn, the egress and generate rows shown, the egress words of a section
# that does not resolve, the top-tier memory note and two hand-written values of
# 40 characters.
_cfg_all_frames() {
  local cols="$1" n c all long
  n="${#KNOWN_CAPS[@]}"
  all="$(IFS=,; echo "${KNOWN_CAPS[*]}")"
  long="1234567890123456789012345678901234567890"
  for (( c = 0; c <= n + 3; c++ )); do
    _config_picker_draw "$c" "$all" "$long" "$long" 1 1 24 1 "x|invalid  [egress] does not resolve.  cleat egress status" "$cols"
    _config_picker_draw "$c" "$all" 24g 2 1 1 24 1 "1|strict   12 hosts, 3 packs.  cleat egress edits the list" "$cols"
  done
}

@test "config draw: every row stays one column short of the window" {
  local cols
  for cols in 40 60 80; do
    run _cfg_all_frames "$cols"
    assert_output --partial "unsafe-rm"
    run _cfg_widest <<< "$output"
    assert [ "$output" -lt "$cols" ]
  done
}

@test "config draw: a cut row ends in an ellipsis and a wide window cuts nothing" {
  run _config_picker_draw 0 "" default all 0 0 "" 0 "" 60
  run _cfg_plain <<< "$output"
  assert_output --partial "unsafe-rm  Disarm the rm delete-safety prompt (glo…"
  run _config_picker_draw 0 "" default all 0 0 "" 0 "" 200
  run _cfg_plain <<< "$output"
  assert_output --partial "unsafe-rm  Disarm the rm delete-safety prompt (global/CLI only)"
  refute_output --partial "…"
}

@test "config draw: a ring value is shown without a fork and a hand-written one is sanitized" {
  trap - DEBUG
  # The draw runs on every key. A value of digits, letters and dots, which is
  # every ring stop, is its own display form. The DEBUG trap records any
  # command substitution, any command run in a child process and any command
  # that is not a builtin, a keyword or a function, as the egress editor's
  # fork test does.
  local words log="$TEST_TEMP/forks" me v vals
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  vals="${_CONFIG_MEM_CHOICES[*]} ${_CONFIG_CPU_CHOICES[*]} 12g 256g 512m 1.5 16 128 default all"
  me="${BASHPID:-}"
  : > "$log"
  _fd_trap() {
    if [ "$BASH_SUBSHELL" -gt 0 ] || { [ -n "$me" ] && [ "${BASHPID:-$me}" != "$me" ]; }; then
      printf 'child: %s\n' "$BASH_COMMAND" >> "$log"
      return 0
    fi
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  set -T
  trap '_fd_trap' DEBUG
  for v in $vals; do
    _config_value_display "$v"
    [ "$_CFGV" = "$v" ] || printf 'shown as: %s\n' "$_CFGV" >> "$log"
  done
  trap - DEBUG
  set +T
  run cat "$log"
  assert_output ""
  # Anything else takes the sanitizer. A control byte goes, a backslash is
  # doubled for echo -e and each byte outside ASCII shows as ?.
  _config_value_display "Ａb"
  run printf '%s' "$_CFGV"
  assert_output "???b"
  _config_value_display "$(printf '8\033]0;x\007g')"
  run printf '%s' "$_CFGV"
  assert_output "8]0;xg"
  _config_value_display '8\g'
  run printf '%s' "$_CFGV"
  assert_output '8\\g'
  _config_value_display ""
  run printf '%s' "$_CFGV"
  assert_output ""
}

# Terminal.app opens at 80 columns. There the two rows whose last words carry
# the point keep every word. The unsafe-rm row says it is global or CLI only.
# The row of an [egress] section that does not resolve names the verb that says
# why.
@test "config draw: at 80 columns the unsafe-rm row and the invalid egress row keep every word" {
  printf '[egress]\nallow = a.example\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  local words c
  words="$(_egress_config_row_state)"
  for (( c = 0; c <= ${#KNOWN_CAPS[@]} + 2; c++ )); do
    run _config_picker_draw "$c" unsafe-rm default all 0 0 "" 1 "$words" 80
    assert_success
    run _cfg_plain <<< "$output"
    assert_output --partial "unsafe-rm  Disarm the rm delete-safety prompt (global/CLI only)"
    assert_output --partial "Egress  invalid  [egress] does not resolve.  cleat egress status"
    refute_output --partial "…"
  done
}

@test "config editor: at 40 columns the footer and every frame stay one column short" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\nunsafe-rm\n[egress]\nallow = a.example\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  _term_cols() { echo 40; }
  _read_keypress() {
    local n
    n="$(cat "$TEST_TEMP/kp" 2>/dev/null || echo 0)"
    echo $(( n + 1 )) > "$TEST_TEMP/kp"
    case "$n" in 0|1|2) echo DOWN ;; *) echo QUIT ;; esac
  }
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP"
  assert_success
  assert_output --partial "↑/↓ move  space toggle  ←/→ change  ⏎"
  # From the first frame down: the title and the Scope line above it are drawn
  # once, outside the counted region.
  run awk '/Capabilities/ { f = 1 } f' <<< "$output"
  assert_output --partial "unsafe-rm"
  run _cfg_widest <<< "$output"
  assert [ "$output" -lt 40 ]
}

# ── env scaffolding via the editor save path ───────────────────────────────

@test "config editor: enabling env offers to scaffold .cleat.env on save" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'env\ndone\ny'
  assert_success
  assert_output --partial "Create .cleat.env"
  [[ -f "$TEST_TEMP/.cleat.env" ]] || { echo ".cleat.env not created"; return 1; }
}

@test "config editor: an existing .cleat.env is left untouched, no re-offer" {
  echo "FOO=bar" > "$TEST_TEMP/.cleat.env"
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'env\ndone'
  assert_success
  refute_output --partial "Create .cleat.env"
  run cat "$TEST_TEMP/.cleat.env"
  assert_output "FOO=bar"
}

# ── writer/reader header-matching parity ────────────────────────────────────
#
# Every READER (_read_caps_from_file, _read_setup_from_file,
# _read_section_from_file, _read_section_all_from_file,
# _warn_unknown_cleat_sections) trims leading and trailing whitespace before
# comparing a section header. Every WRITER matched the header untrimmed, so a
# header an editor had indented was a section to the reader and ordinary
# preserved text to the writer. The writer then appended a SECOND section of
# the same name. For [caps] that is a live capability the user was told had
# been disabled; for [resources] the stale first section wins, because
# _read_section_from_file returns on its first match. Found 2026-07-31.

@test "write_caps: an indented [caps] header is replaced, not duplicated" {
  printf ' [caps]\ndocker\nssh\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  [ "$(grep -c '\[caps\]' "$TEST_TEMP/config")" -eq 1 ] \
    || { echo "duplicate [caps] sections:"; cat "$TEST_TEMP/config"; return 1; }
  run _read_caps_from_file "$TEST_TEMP/config"
  assert_success
  refute_output --partial "docker"
  assert_output --partial "ssh"
}

@test "write_caps: a tab-indented [caps] header is replaced, not duplicated" {
  printf '\t[caps]\ndocker\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  [ "$(grep -c '\[caps\]' "$TEST_TEMP/config")" -eq 1 ]
  run _read_caps_from_file "$TEST_TEMP/config"
  refute_output --partial "docker"
}

@test "write_caps: a [caps] header with trailing space is replaced, not duplicated" {
  printf '[caps] \ndocker\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  [ "$(grep -c '\[caps\]' "$TEST_TEMP/config")" -eq 1 ]
  run _read_caps_from_file "$TEST_TEMP/config"
  refute_output --partial "docker"
}

@test "write_resources: an indented [resources] header is replaced, not duplicated" {
  # _read_section_from_file returns on its FIRST match, so a surviving stale
  # section silently beats the value the user just set.
  printf ' [resources]\nmemory = 2g\n' > "$TEST_TEMP/config"
  _write_resources_to_file "$TEST_TEMP/config" 8g ""
  [ "$(grep -c '\[resources\]' "$TEST_TEMP/config")" -eq 1 ] \
    || { echo "duplicate [resources]:"; cat "$TEST_TEMP/config"; return 1; }
  run _read_resource_from_file "$TEST_TEMP/config" memory
  assert_success
  assert_output "8g"
}

@test "write_caps: an indented header for a DIFFERENT section still ends the caps block" {
  # The closing half of the same comparison: an indented [setup] must terminate
  # the old [caps] block, or the writer swallows [setup] into the section it is
  # replacing and deletes the user's provisioning.
  printf '[caps]\ndocker\n  [setup]\nsudo apt-get update\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  run cat "$TEST_TEMP/config"
  assert_output --partial "[setup]"
  assert_output --partial "sudo apt-get update"
  run _read_setup_from_file "$TEST_TEMP/config"
  assert_output --partial "sudo apt-get update"
}

@test "read_caps: an unreadable file yields nothing instead of crashing the CLI" {
  [ "$(id -u)" -ne 0 ] || skip "root reads anything, the mode bits do not apply"
  # The guard was [[ -f ]], so a .cleat the user cannot read reached the
  # redirect and bash aborted with a raw "Permission denied" under strict mode.
  # Every command in that project died, cleat status included, so there was no
  # way to even diagnose it. Fail closed and quiet: fewer caps, not a crash.
  printf '[caps]\ndocker\n' > "$TEST_TEMP/unreadable"
  chmod 000 "$TEST_TEMP/unreadable"
  run _read_caps_from_file "$TEST_TEMP/unreadable"
  chmod 644 "$TEST_TEMP/unreadable"
  assert_success
  assert_output ""
}

@test "read_section: an unreadable file yields nothing instead of crashing" {
  [ "$(id -u)" -ne 0 ] || skip "root reads anything, the mode bits do not apply"
  printf '[resources]\nmemory = 8g\n' > "$TEST_TEMP/unreadable2"
  chmod 000 "$TEST_TEMP/unreadable2"
  run _read_section_from_file "$TEST_TEMP/unreadable2" resources memory
  chmod 644 "$TEST_TEMP/unreadable2"
  assert_success
  assert_output ""
}

@test "read_caps: a UTF-8 BOM does not void the first section" {
  # An editor that writes a BOM made the opening "[caps]" read as
  # $'\xef\xbb\xbf[caps]', which matches neither the header test nor any known
  # section name, so the section was silently ignored and the unknown-section
  # warner stayed quiet about it too.
  printf '\xef\xbb\xbf[caps]\ndocker\n' > "$TEST_TEMP/bom"
  run _read_caps_from_file "$TEST_TEMP/bom"
  assert_success
  assert_output "docker"
}

@test "read_section: a UTF-8 BOM does not void the first section" {
  printf '\xef\xbb\xbf[resources]\nmemory = 8g\n' > "$TEST_TEMP/bom2"
  run _read_section_from_file "$TEST_TEMP/bom2" resources memory
  assert_success
  assert_output "8g"
}

@test "unknown sections: a BOM'd first header is not reported as unknown" {
  printf '\xef\xbb\xbf[caps]\ndocker\n' > "$TEST_TEMP/bom3"
  run _warn_unknown_cleat_sections "$TEST_TEMP/bom3" project
  assert_success
  refute_output --partial "Unknown section"
}

@test "write_caps: the file is replaced by rename, never truncated in place" {
  # The writers opened the real file with > , so the moment the redirect ran
  # the old content was gone. A crash or a full disk between that and the last
  # line destroyed the preserved [setup] block and every comment, and the file
  # the user was left with was a truncated .cleat, not the old one.
  printf '[caps]\ngit\n[setup]\nsudo apt-get update\n' > "$TEST_TEMP/config"
  local before_inode; before_inode="$(ls -i "$TEST_TEMP/config" | awk '{print $1}')"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  local after_inode; after_inode="$(ls -i "$TEST_TEMP/config" | awk '{print $1}')"
  [ "$before_inode" != "$after_inode" ] \
    || { echo "same inode: the file was written in place, not renamed over"; return 1; }
  run cat "$TEST_TEMP/config"
  assert_output --partial "sudo apt-get update"
}

@test "write_caps: no temp file is left behind" {
  printf '[caps]\ngit\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  run bash -c 'ls "'"$TEST_TEMP"'"/*cleat-tmp* 2>/dev/null'
  assert_failure
}

@test "write_resources: an unwritable directory reports an error instead of destroying the file" {
  [ "$(id -u)" -ne 0 ] || skip "root writes anywhere"
  mkdir -p "$TEST_TEMP/ro"
  printf '[caps]\ngit\n[setup]\nmake bootstrap\n' > "$TEST_TEMP/ro/.cleat"
  chmod 500 "$TEST_TEMP/ro"
  run _write_resources_to_file "$TEST_TEMP/ro/.cleat" 8g ""
  chmod 700 "$TEST_TEMP/ro"
  assert_failure
  # and the original survived intact rather than being truncated
  run cat "$TEST_TEMP/ro/.cleat"
  assert_output --partial "make bootstrap"
}

@test "write_caps: a BOM'd file is replaced, not duplicated, so --disable really disables" {
  # The 2026-07-31 pass added BOM stripping to the six READERS and missed the
  # three WRITERS, so the duplicate-section bug survived through the write path:
  # `cleat config --disable docker` on a BOM'd .cleat printed success, appended
  # a second [caps] block, and left docker ACTIVE. Same class as the untrimmed
  # header, reached by the other door.
  printf '\xef\xbb\xbf[caps]\ndocker\nssh\n' > "$TEST_TEMP/config"
  _write_caps_to_file "$TEST_TEMP/config" ssh
  [ "$(grep -c '\[caps\]' "$TEST_TEMP/config")" -eq 1 ] \
    || { echo "duplicate [caps]:"; cat -v "$TEST_TEMP/config"; return 1; }
  run _read_caps_from_file "$TEST_TEMP/config"
  refute_output --partial "docker"
  assert_output --partial "ssh"
}

@test "write_resources: a BOM'd [resources] header is replaced, not duplicated" {
  printf '\xef\xbb\xbf[resources]\nmemory = 2g\n' > "$TEST_TEMP/config"
  _write_resources_to_file "$TEST_TEMP/config" 8g ""
  [ "$(grep -c '\[resources\]' "$TEST_TEMP/config")" -eq 1 ]
  run _read_resource_from_file "$TEST_TEMP/config" memory
  assert_output "8g"
}

# ── Project config writers never go through the workspace ──────────────────
# The project folder is the box's read-write workspace. An edit is built under
# $CLEAT_CONFIG_DIR and renamed into place, and the old .cleat is read once,
# never through a link (see the v1.5.4 regressions).

@test "write_caps: nothing is staged beside .cleat and no stage is left behind" {
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$proj/.cleat"
  _write_caps_to_file "$proj/.cleat" ssh
  ln -s "$TEST_TEMP/elsewhere" "$proj/.cleat.link"
  run _write_caps_to_file "$proj/.cleat.link" ssh
  assert_failure
  run ls -A "$proj"
  assert_output "$(printf '.cleat\n.cleat.link')"
  run bash -c 'ls -A "$1" | grep -E "^[.](stage|snap)[.]"' _ "$CLEAT_CONFIG_DIR"
  assert_output ""
}

@test "write_caps: a global config kept as a dotfiles link is still edited" {
  # The global config is host-only, so a link there is the user's own (stow,
  # chezmoi). Only the box-writable project files refuse links.
  mkdir -p "$TEST_TEMP/dotfiles"
  printf '[kits]\nworker_model = sonnet\n' > "$TEST_TEMP/dotfiles/config"
  ln -s "$TEST_TEMP/dotfiles/config" "$CLEAT_GLOBAL_CONFIG"
  run _write_caps_to_file "$CLEAT_GLOBAL_CONFIG" git
  assert_success
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "worker_model = sonnet"
  assert_output --partial "git"
}

@test "write_caps: an oversized .cleat is refused and left intact" {
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  head -c 300000 /dev/zero | tr '\0' '#' > "$proj/.cleat"
  cp "$proj/.cleat" "$TEST_TEMP/before"
  run _write_caps_to_file "$proj/.cleat" git
  assert_failure
  assert_output --partial "over 256 KB"
  cmp -s "$proj/.cleat" "$TEST_TEMP/before" || { echo "changed"; return 1; }
}

@test "write_caps: a .cleat that is a directory is refused and nothing lands in it" {
  # v1.5.3 moved its temp file INTO the directory.
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj/.cleat"
  run _write_caps_to_file "$proj/.cleat" git
  assert_failure
  assert_output --partial "Refusing to edit"
  run ls -A "$proj/.cleat"
  assert_output ""
}

@test "write_caps: a .cleat whose read was refused mid-swap is left intact" {
  # _read_unlinked_bounded prints nothing when the name changed around its open.
  # Writing the edit over that empty read would drop every other section.
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  printf '[caps]\ngit\n[setup]\nmake bootstrap\n' > "$proj/.cleat"
  cp "$proj/.cleat" "$TEST_TEMP/before"
  _read_unlinked_bounded() { return 0; }
  run _write_caps_to_file "$proj/.cleat" ssh
  assert_failure
  assert_output --partial "Refusing to edit"
  cmp -s "$proj/.cleat" "$TEST_TEMP/before" || { echo "changed:"; cat "$proj/.cleat"; return 1; }
}

@test "write_caps: a config dir that cannot hold the stage is named and the .cleat is kept" {
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$proj/.cleat"
  : > "$TEST_TEMP/not-a-dir"
  CLEAT_CONFIG_DIR="$TEST_TEMP/not-a-dir"
  run _write_caps_to_file "$proj/.cleat" ssh
  assert_failure
  assert_output --partial "is not writable"
  run cat "$proj/.cleat"
  assert_output "$(printf '[caps]\ngit')"
}

@test "config --project: a refused edit exits 1 and prints no success line" {
  # errexit already stops the real binary. The explicit exit is what keeps a
  # caller without it (and this sourced test) from claiming the edit landed.
  local proj="$TEST_TEMP/linkproj"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/shared-cleat"
  ln -s "$TEST_TEMP/shared-cleat" "$proj/.cleat"
  cd "$proj"
  run cmd_config --project --enable ssh
  assert_failure
  assert_output --partial "Refusing to edit"
  refute_output --partial "enabled"
  run cmd_config --project --disable git
  assert_failure
  refute_output --partial "disabled"
  run cmd_config --project --memory 4g
  assert_failure
  refute_output --partial "memory set to"
  run cmd_config web --enable ssh
  assert_failure
  assert_output --partial "Refusing to edit"
  refute_output --partial "enabled"
  [ -L "$proj/.cleat" ] || { echo ".cleat is no longer the link"; return 1; }
}

@test "config editor: a refused project save or generate prints no success line" {
  local proj="$TEST_TEMP/linkproj"
  mkdir -p "$proj"
  printf '[caps]\ngit\n' > "$TEST_TEMP/shared-cleat"
  ln -s "$TEST_TEMP/shared-cleat" "$proj/.cleat"
  run _config_editor_save "$proj/.cleat" project "$proj" "git,ssh" default default 0 0
  assert_failure
  assert_output --partial "Refusing to edit"
  refute_output --partial "Saved to"
  run _config_generate_project "$proj" 4g "" git <<< "y"
  assert_failure
  assert_output --partial "Refusing to edit"
  refute_output --partial "Wrote"
}

@test "config: a gateway spec bump does not move the fingerprint of a box with egress off" {
  ACTIVE_CAPS=(git hooks)
  local a
  a="$(compute_config_fingerprint "$TEST_TEMP")"
  _GATEWAY_SPEC_VERSION=99
  _EGRESS_HASH_VERSION=99
  [ "$(compute_config_fingerprint "$TEST_TEMP")" = "$a" ]
}

@test "config: CLEAT_EGRESS_ALLOW_HOOKS does not move the fingerprint of a box with egress off" {
  ACTIVE_CAPS=(git hooks)
  local a
  a="$(compute_config_fingerprint "$TEST_TEMP")"
  [ "$(CLEAT_EGRESS_ALLOW_HOOKS=1 compute_config_fingerprint "$TEST_TEMP")" = "$a" ]
}

# v1.5.4's _resolve_config_drift, copied literally, over v1.5.4's fingerprint
# (the fixture): for a box with egress off, the shipped function prints exactly
# what this printed and makes exactly its docker calls, on every exit. With
# today's fingerprint on both sides a change that moved every box would cancel.
source "$BATS_TEST_DIRNAME/../fixtures/fingerprint_v154.bash"
_drift_v154() {
  local cname="$1"
  local project="${2:-}"

  container_exists "$cname" || return 0

  local stored_hash current_hash
  stored_hash="$(_container_config_hash "$cname")"
  [[ "$stored_hash" == "v${_CONFIG_FP_VERSION}:"* ]] || return 0
  current_hash="v${_CONFIG_FP_VERSION}:$(_fp_v154 "$project")"
  [[ "$stored_hash" == "$current_hash" ]] && return 0

  if _is_tty; then
    info "${BOLD}Config changed${RESET} since ${BOLD}${cname}${RESET} was created: its capabilities, environment, or resource limits differ from your current setup"
    local yn=""
    _ask_yn yn "Recreate ${BOLD}${cname}${RESET} now? [Y/n] "
    if [[ -z "$yn" || "$yn" == [yY]* ]]; then
      info "Recreating container..."
      if is_running "$cname"; then
        docker stop "$cname" > /dev/null 2>&1 || true
      fi
      docker rm -f "$cname" > /dev/null 2>&1 || true
      _account_wipe_run_dir "${cname}"
      success "Removed ${BOLD}${cname}${RESET}."
      return 0
    fi
    info "Skipped. Keeping existing container. Run ${BOLD}cleat rm && cleat${RESET} when ready."
    return 0
  fi

  info "${BOLD}Config changed${RESET} since ${BOLD}${cname}${RESET} was created. Recreate to apply: ${BOLD}cleat rm && cleat${RESET}"
}

# Both drift functions over one fixture, on every exit: a match, a drift on a
# terminal answered yes and no, a drift off a terminal. Fails naming the case.
_drift_matches_v154() {                  # <cname>
  local fp stored tty ans new old cnew cold
  fp="v2:$(_fp_v154 "$TEST_TEMP")"
  for stored in "$fp" "v2:old"; do
    for tty in 0 1; do
      for ans in y n; do
        eval "_container_config_hash() { echo '$stored'; }"
        if [ "$tty" = 1 ]; then _is_tty() { return 0; }; else _is_tty() { return 1; }; fi
        : > "$DOCKER_CALLS"
        new="$(_resolve_config_drift "$1" "$TEST_TEMP" <<< "$ans" 2>&1)"
        # On a terminal the drift check reads the egress label before it offers
        # a recreate (the downgrade guard). A read, the one call it may add,
        # and only there: off a terminal the calls are v1.5.4's exactly.
        if [ "$tty" = 1 ]; then
          cnew="$(grep -v 'sh.cleat.egress-hash' "$DOCKER_CALLS" || true)"
        else
          cnew="$(cat "$DOCKER_CALLS")"
        fi
        : > "$DOCKER_CALLS"
        old="$(_drift_v154 "$1" "$TEST_TEMP" <<< "$ans" 2>&1)"
        cold="$(cat "$DOCKER_CALLS")"
        if [ "$new" != "$old" ] || [ "$cnew" != "$cold" ]; then
          echo "differs: stored=$stored tty=$tty answer=$ans"
          printf 'v1.5.4:\n%s\n%s\nnow:\n%s\n%s\n' "$old" "$cold" "$new" "$cnew"
          return 1
        fi
      done
    done
  done
}

@test "config: with egress off the drift advisory is byte-identical to v1.5.0" {
  ACTIVE_CAPS=(git)
  container_exists() { return 0; }
  is_running() { return 1; }
  # Before and after enforcement ships, with no egress section anywhere.
  _EGRESS_ENFORCING=0
  run _drift_matches_v154 cleat-foo-1a2b3c4d
  assert_success
  _EGRESS_ENFORCING=1
  run _drift_matches_v154 cleat-foo-1a2b3c4d
  assert_success
}

@test "config: the egress facts enter the fingerprint only under live enforcement" {
  ACTIVE_CAPS=(git)
  container_exists() { return 0; }
  is_running() { return 1; }
  _is_tty() { return 1; }
  local cn=cleat-foo-1a2b3c4d plain caged
  plain="v2:$(compute_config_fingerprint "$TEST_TEMP" "$cn")"
  caged="v2:$(_EGRESS_FP_CAGED=1 compute_config_fingerprint "$TEST_TEMP" "$cn")"
  [ "$plain" != "$caged" ]
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  # A policy saved before enforcement ships moves nothing.
  eval "_container_config_hash() { echo '$plain'; }"
  _EGRESS_ENFORCING=0
  run _resolve_config_drift "$cn" "$TEST_TEMP"
  assert_output ""
  # The upgrade that cages the box is the one drift it meets.
  _EGRESS_ENFORCING=1
  run _resolve_config_drift "$cn" "$TEST_TEMP"
  assert_output --partial "Config changed"
  # Once caged, a policy edit is a reload and never a recreate.
  eval "_container_config_hash() { echo '$caged'; }"
  run _resolve_config_drift "$cn" "$TEST_TEMP"
  assert_output ""
  printf '[egress]\nmode = strict\nallow = docs.example.test\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  run _resolve_config_drift "$cn" "$TEST_TEMP"
  assert_output ""
  # A create-time fact is drift: a gateway spec the box was not made for.
  _GATEWAY_SPEC_VERSION=99
  run _resolve_config_drift "$cn" "$TEST_TEMP"
  assert_output --partial "Config changed"
}

@test "config: a caged box whose policy is gone is left to the gate even with no rendered policy here" {
  # Another config dir (XDG_CONFIG_HOME set in one shell only) has no rendered
  # policy for the box, and a default Enter would recreate it with a normal
  # network. On a terminal the label is read first.
  ACTIVE_CAPS=(git)
  container_exists() { return 0; }
  is_running() { return 1; }
  _is_tty() { return 0; }
  _EGRESS_ENFORCING=1
  local cn=cleat-foo-1a2b3c4d caged
  caged="v2:$(_EGRESS_FP_CAGED=1 compute_config_fingerprint "$TEST_TEMP" "$cn")"
  eval "_container_config_hash() { echo '$caged'; }"
  [ ! -d "$(_egress_policy_dir "$cn")" ]
  mock_docker_inspect_field "$cn" "$T_HASH" "LABEL=v1:0123456789abcdef"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run _resolve_config_drift "$cn" "$TEST_TEMP" <<< ""
  assert_success
  assert_output ""
  run grep -c "^docker rm" "$DOCKER_CALLS"
  assert_output "0"
}

@test "config: a caged box whose policy is gone is left to the gate, never recreated uncaged" {
  # The default-yes recreate would bring it back with a normal network, unasked.
  ACTIVE_CAPS=(git)
  container_exists() { return 0; }
  is_running() { return 1; }
  _is_tty() { return 0; }
  _EGRESS_ENFORCING=1
  local cn=cleat-foo-1a2b3c4d caged
  caged="v2:$(_EGRESS_FP_CAGED=1 compute_config_fingerprint "$TEST_TEMP" "$cn")"
  eval "_container_config_hash() { echo '$caged'; }"
  mkdir -p "$(_egress_policy_dir "$cn")"
  mock_docker_inspect_field "$cn" "$T_HASH" "LABEL=v1:0123456789abcdef"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run _resolve_config_drift "$cn" "$TEST_TEMP" <<< "y"
  assert_success
  assert_output ""
  run grep -c "^docker rm" "$DOCKER_CALLS"
  assert_output "0"
  # A box that never carried the label drifts as it always did.
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$cn" "$T_HASH" ""
  run _resolve_config_drift "$cn" "$TEST_TEMP" <<< "n"
  assert_output --partial "Config changed"
}
