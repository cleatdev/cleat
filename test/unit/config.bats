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

# The capabilities of the approved copy of <project>, one a line, or
# nothing without a copy.
_copy_caps_of() {                        # <project>
  local c
  c="$(_project_caps_file "$1")"
  [[ -f "$c" ]] || return 0
  _read_caps_from_file "$c"
}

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

# Round H (H1): even-more-dangerous in a project's .cleat applies from the
# approved copy, only where a person at a terminal said yes to it. An
# edit through cleat config at a terminal is that yes. Off a terminal the
# file is written, the copy keeps what it had and one line says the switch
# waits for a person. No environment switch stands in for one.
@test "config --enable: even-more-dangerous for a project is written to the file and waits for a person off a terminal" {
  local d="$TEST_TEMP/urm-proj" name
  mkdir -p "$d"
  cd "$d"
  for name in even-more-dangerous unsafe-rm; do
    rm -rf "$d/.cleat" "$CLEAT_CONFIG_DIR/approved"
    _is_interactive() { return 1; }
    CLEAT_TRUST_PROJECT=1 run cmd_config --project --enable "$name"
    assert_success
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "even-more-dangerous waits in .cleat for a person: cleat trust"
    refute_output --partial "enabled"
    run _read_caps_from_file "$d/.cleat"
    assert_output "even-more-dangerous"
    _CFG_DONE=""
    CLEAT_TRUST_PROJECT=1 resolve_caps "$d" > /dev/null 2>&1
    run cap_is_active even-more-dangerous
    assert_failure
    # At a terminal the edit is the yes of a person.
    _is_interactive() { return 0; }
    run cmd_config --project --enable "$name"
    assert_success
    assert_output --partial "even-more-dangerous enabled"
    _is_interactive() { return 1; }
    _CFG_DONE=""
    resolve_caps "$d" < /dev/null > /dev/null 2>&1
    run cap_is_active even-more-dangerous
    assert_success
  done
  # The global config still takes it, and a project can still disable it.
  run cmd_config --enable even-more-dangerous
  assert_success
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "even-more-dangerous"
  run cmd_config --project --disable even-more-dangerous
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
  # A project folder of its own: one that holds Cleat's config folder has a
  # store a box can write. Its edits are refused (Y12).
  local d="$TEST_TEMP/proj-enable"
  mkdir -p "$d"
  cd "$d"
  run cmd_config --project --enable git
  assert_success
  run _read_caps_from_file "$d/.cleat"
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

@test "config text: the title says what the scope edits and the Scope line shows the home directory as ~" {
  # The typed form opens under the title the drawn editor has. In global
  # scope that names egress, whose state the form prints.
  _box_scope=""
  mkdir -p "$HOME/.config/cleat" "$HOME/work/app"
  run _config_picker_text "$HOME/.config/cleat/config" global "$HOME/work/app" <<< "q"
  assert_success
  run _cfg_plain <<< "$output"
  assert_line --index 0 "  Cleat config (capabilities + resources + egress)"
  assert_line --index 1 "  Scope: global (~/.config/cleat/config)"
  run _config_picker_text "$HOME/work/app/.cleat" project "$HOME/work/app" <<< "q"
  assert_success
  run _cfg_plain <<< "$output"
  assert_line --index 0 "  Cleat config (capabilities + resources)"
  assert_line --index 1 "  Scope: project (~/work/app/.cleat)"
}

# ── The drawn editor: its frame ──────────────────────────────────────────────
# cleat config is a screen on the screen kit. _config_load reads everything a
# frame shows once, _config_frame builds a frame from it with the kit's
# builders and _config_key takes a key. These tests write the files the editor
# reads, load them as it does and read the frame the next paint would write.

# A window of <rows> by <columns>, measured, with the colours loaded. The kit
# counts characters, which bash does in the locale it runs in. A person's
# terminal is UTF-8, so these tests are too, in a locale this host has: the
# plain ones first, as test/pty/pty.bash picks it. A host with none skips the
# test, as an environment fact. eval, because inside a nested definition $1
# is the inner function's own argument.
_cfg_window() {
  local all pick loc=""
  all="$(locale -a 2>/dev/null || true)"
  for pick in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
    if [ -z "$loc" ] && printf '%s\n' "$all" | grep -x "$pick" >/dev/null; then loc="$pick"; fi
  done
  if [ -z "$loc" ]; then loc="$(printf '%s\n' "$all" | grep -iE '\.(utf-?8)$' | head -1 || true)"; fi
  [ -n "$loc" ] || skip "no UTF-8 locale available on this host"
  LC_ALL="$loc"
  export LC_ALL
  eval "_term_rows() { echo $1; }; _term_cols() { echo $2; }"
  _ui_measure
  _ui_colours
}

# The editor loaded from files written here, under the test's own home, so
# the Scope line reads the same on every host. <scope> is project, global (no
# project around it, so no last row) or here (global scope inside a project,
# which is what a person gets). Then the ticked capabilities joined by
# commas, memory, cpus and the Docker VM's size in GB, each left out or empty
# for none. CFG_MORE holds lines to add to the file, an [egress] section for
# one.
_cfg_load() {                            # <scope> [<caps> [<memory> [<cpus> [<vm gb>]]]]
  local scope="$1" caps="${2:-}" mem="${3:-}" cpus="${4:-}" f project=""
  _box_scope=""
  CLEAT_GLOBAL_CONFIG="$HOME/.config/cleat/config"
  f="$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$HOME/.config/cleat" "$HOME/work/app"
  case "$scope" in
    project) f="$HOME/work/app/.cleat"; project="$HOME/work/app" ;;
    here) scope=global; project="$HOME/work/app" ;;
  esac
  {
    if [ -n "$caps" ]; then printf '%s\n' "[caps]" ${caps//,/ }; fi
    if [ -n "$mem$cpus" ]; then echo "[resources]"; fi
    if [ -n "$mem" ]; then printf 'memory = %s\n' "$mem"; fi
    if [ -n "$cpus" ]; then printf 'cpus = %s\n' "$cpus"; fi
    if [ -n "${CFG_MORE:-}" ]; then printf '%s\n' "$CFG_MORE"; fi
  } > "$f"
  # The file a frame shows is approved as it is: a frame of a file with
  # changes nobody approved has one more context line.
  if [ "$f" != "$CLEAT_GLOBAL_CONFIG" ]; then approve_cleat "$project"; fi
  eval "_config_vm_gb() { printf '%s' '${5:-}'; }"
  _config_load "$f" "$scope" "$project"
}

# The frame with the cursor on <row>, as the rows a terminal shows.
_cfg_rows() {                            # [<row>]
  _CFG_CUR="${1:-0}"
  _config_frame || return 1
  printf '%s\n' "$_UI_F" | _cfg_plain
}
# The same with a word for each colour and no erase: <b> bold, <d> dim, <g>
# green, <a> amber, <c> cyan and <0> the reset.
_cfg_shown() {                           # [<row>]
  local f k=$'\033[K' b=$'\033[1m' d=$'\033[2m' r=$'\033[0m' g=$'\033[0;32m' a=$'\033[38;5;214m' c=$'\033[0;36m'
  _CFG_CUR="${1:-0}"
  _config_frame || return 1
  f="$_UI_F"
  f="${f//"$k"/}"
  f="${f//"$b"/<b>}"
  f="${f//"$d"/<d>}"
  f="${f//"$r"/<0>}"
  f="${f//"$g"/<g>}"
  f="${f//"$a"/<a>}"
  f="${f//"$c"/<c>}"
  printf '%s\n' "$f"
}
# How many lines the frame with the cursor on <row> has, or "no frame".
_cfg_lines() {                           # [<row>]
  _CFG_CUR="${1:-0}"
  if _config_frame; then echo "$_UI_N"; else echo "no frame"; fi
}

@test "config frame: global scope inside a project is the 22 lines of the screen, row for row" {
  # The frame of the screen kit's plan: no blank line under the title, every
  # description in one column, one blank line above the key hints.
  _cfg_window 24 80
  _cfg_load here
  run _cfg_rows 1
  assert_success
  assert_output "  Cleat config (capabilities + resources + egress)
  Scope: global (~/.config/cleat/config)
  The last row writes ./.cleat so every clone runs in the same cage.

  Capabilities (space toggles host access)
    [·] git        Mount ~/.gitconfig (read-only) for commit identity
  ▸ [·] ssh        Mount ~/.ssh (read-only) and forward SSH agent
    [·] env        Load env vars from ~/.config/cleat/env and .cleat.env
    [·] hooks      Run the hooks in ~/.claude/settings.json on the host
    [·] gh         GitHub CLI auth (persists across rm/nuke/rebuild)
    [·] docker     Host Docker socket (breaks sandbox) to test Docker apps
    [·] even-more-dangerous  No prompt on risky rm or Chrome actions

  Resources (←/→ changes the value)
    memory    default    (per-box RAM ceiling)
    cpus      all        (core limit; all = no cap)

    [·] Egress     off      new boxes reach your whole network

    [·] Also write these to this project's .cleat

  ↑/↓ move  space toggle  ←/→ change  ⏎ save  q cancel"
  run _cfg_lines 1
  assert_output "22"
}

@test "config frame: project scope is 18 lines with its ticks and values, no Egress row and no last row" {
  _cfg_window 24 80
  _cfg_load project "git,env" 4g 2
  run _cfg_rows 0
  assert_success
  assert_output "  Cleat config (capabilities + resources)
  Scope: project (~/work/app/.cleat)
  A project .cleat caps memory at 8 GB. Raise it in the global config.

  Capabilities (space toggles host access)
  ▸ [✔] git        Mount ~/.gitconfig (read-only) for commit identity
    [·] ssh        Mount ~/.ssh (read-only) and forward SSH agent
    [✔] env        Load env vars from ~/.config/cleat/env and .cleat.env
    [·] hooks      Run the hooks in ~/.claude/settings.json on the host
    [·] gh         GitHub CLI auth (persists across rm/nuke/rebuild)
    [·] docker     Host Docker socket (breaks sandbox) to test Docker apps
    [·] even-more-dangerous  No prompt on risky rm or Chrome actions

  Resources (←/→ changes the value)
    memory    4g         (per-box RAM ceiling)
    cpus      2          (core limit; all = no cap)

  ↑/↓ move  space toggle  ←/→ change  ⏎ save  q cancel"
  run _cfg_lines 0
  assert_output "18"
}

@test "config frame: global scope outside a project has the Egress row, no last row and no line about it" {
  _cfg_window 24 80
  _cfg_load global
  run _cfg_rows 0
  assert_success
  assert_line --index 1 "  Scope: global (~/.config/cleat/config)"
  assert_line --index 2 "  Capabilities (space toggles host access)"
  assert_line "    [·] Egress     off      new boxes reach your whole network"
  refute_output --partial "this project's .cleat"
  refute_output --partial "The last row writes"
  run _cfg_lines 0
  assert_output "19"
  # A policy in force is a tick on that row as the editor opens.
  CFG_MORE="[egress]
mode = strict
pack = npm"
  _cfg_load global
  run _cfg_rows 0
  assert_line "    [✔] Egress     strict   6 hosts, 2 packs.  cleat egress edits the list"
}

@test "config load: every capability has its tick or none, the last row's tick is drawn and a second load starts from the files alone" {
  _cfg_window 30 80
  _cfg_load here "git,env"
  # One entry a capability, in their order: a frame reads each under strict
  # mode, where a missing one ends the editor.
  assert_equal "${#_CFG_ON[@]}" "${#KNOWN_CAPS[@]}"
  assert_equal "${_CFG_ON[*]}" "1 0 1 0 0 0 0"
  assert_equal "${#_CFG_DESC[@]}" "${#KNOWN_CAPS[@]}"
  _config_ticked
  _config_ticked
  assert_equal "$_CFG_T" "git,env"
  # What a person changed, then the last row ticked.
  _CFG_GEN=1
  run _cfg_rows $(( ${#KNOWN_CAPS[@]} + 3 ))
  assert_line "  ▸ [✔] Also write these to this project's .cleat"
  # An [egress] section that does not resolve: its row takes no tick.
  CFG_MORE="[egress]
allow = a.example"
  _cfg_load here
  assert_equal "$_CFG_EG_VALID" 0
  assert_equal "$_CFG_EG_ON" 0
  # Loaded again with a policy in force: the row is ticked and can be turned.
  CFG_MORE="[egress]
mode = strict"
  _cfg_load here
  assert_equal "$_CFG_EG_VALID" 1
  assert_equal "$_CFG_EG_WAS" 1
  assert_equal "$_CFG_EG_ON" 1
  _CFG_CUR=5
  _CFG_FIRST=2
  _CFG_GEN=1
  _CFG_VALW=30
  # Loaded again for another file: nothing of the load before is left.
  CFG_MORE=""
  _cfg_load project ssh
  assert_equal "$_CFG_CUR" 0
  assert_equal "$_CFG_FIRST" 0
  assert_equal "$_CFG_GEN" 0
  assert_equal "$_CFG_SHOW_GEN" 0
  assert_equal "$_CFG_SHOW_EG" 0
  assert_equal "$_CFG_EG_WAS" 0
  assert_equal "$_CFG_EG_ON" 0
  assert_equal "$_CFG_VALW" 7
  assert_equal "${_CFG_ON[*]}" "0 1 0 0 0 0 0"
  assert_equal "${#_CFG_DESC[@]}" "${#KNOWN_CAPS[@]}"
  run _cfg_lines 0
  assert_output "18"
  # The name column is never narrower than the word Egress, which stands in
  # it: with two short capabilities alone the row keeps its name whole.
  KNOWN_CAPS=(git ssh)
  _cfg_load global
  run _cfg_rows 0
  assert_line "  ▸ [·] git     Mount ~/.gitconfig (read-only) for commit identity"
  assert_line "    [·] Egress  off      new boxes reach your whole network"
}

@test "config frame: one row carries the cursor and a value under it keeps its column between two arrows" {
  _cfg_window 30 80
  _cfg_load here "" 4g 2
  local n="${#KNOWN_CAPS[@]}" c
  for (( c = 0; c <= n + 3; c++ )); do
    run _cfg_rows "$c"
    assert_success
    run grep -c '▸' <<< "$output"
    assert_output "1"
  done
  # The value starts in column 15 with the cursor on its row and without.
  run _cfg_rows "$n"
  assert_line "  ▸ memory  ‹ 4g ›       (per-box RAM ceiling)"
  assert_line "    cpus      2          (core limit; all = no cap)"
  run _cfg_rows $(( n + 1 ))
  assert_line "    memory    4g         (per-box RAM ceiling)"
  assert_line "  ▸ cpus    ‹ 2 ›        (core limit; all = no cap)"
  run _cfg_rows $(( n + 2 ))
  assert_line "  ▸ [·] Egress     off      new boxes reach your whole network"
  run _cfg_rows $(( n + 3 ))
  assert_line "  ▸ [·] Also write these to this project's .cleat"
}

@test "config frame: a name is bold under the cursor and its description loses its dim, a tick is green and a dot dim" {
  _cfg_window 30 80
  _cfg_load here git
  local n="${#KNOWN_CAPS[@]}"
  run _cfg_shown 0
  assert_line --index 0 "  <b>Cleat config<0> <d>(capabilities + resources + egress)<0>"
  assert_line --index 1 "  <d>Scope: global (~/.config/cleat/config)<0>"
  assert_line "  <d>Capabilities (space toggles host access)<0>"
  assert_line "  <c>▸<0> [<g>✔<0>] <b>git      <0>  Mount ~/.gitconfig (read-only) for commit identity"
  assert_line "    [<d>·<0>] ssh      <d>  Mount ~/.ssh (read-only) and forward SSH agent<0>"
  assert_line "    memory    default    <d>(per-box RAM ceiling)<0>"
  assert_line "    [<d>·<0>] Egress   <d>  off      new boxes reach your whole network<0>"
  assert_line "    [<d>·<0>] Also write these to this project's .cleat"
  assert_line "  <d>↑/↓ move  space toggle  ←/→ change  ⏎ save  q cancel<0>"
  run _cfg_shown "$n"
  assert_line "    [<g>✔<0>] git      <d>  Mount ~/.gitconfig (read-only) for commit identity<0>"
  assert_line "  <c>▸<0> memory  ‹ <b>default<0> ›  <d>(per-box RAM ceiling)<0>"
  run _cfg_shown $(( n + 2 ))
  assert_line "  <c>▸<0> [<d>·<0>] <b>Egress   <0>  off      new boxes reach your whole network"
  run _cfg_shown $(( n + 3 ))
  assert_line "  <c>▸<0> [<d>·<0>] <b>Also write these to this project's .cleat<0>"
}

@test "config frame: the Scope line shows the home directory as ~, keeps the end of a long path and holds no control byte" {
  _cfg_window 24 80
  _cfg_load project
  local deep="$HOME/work/a-directory-with-a-long-name/another-directory-with-a-long-name/app"
  mkdir -p "$deep"
  : > "$deep/.cleat"
  _config_load "$deep/.cleat" project "$deep"
  run _cfg_rows 0
  # The line is 79 columns at most, so the path is cut from its start.
  assert_line --index 1 "  Scope: project (…-a-long-name/another-directory-with-a-long-name/app/.cleat)"
  # A directory named with an escape sequence, a newline and a C1 control.
  local bad
  bad="$HOME/work/$(printf 'a\033[2Jb\nc\302\233d')"
  mkdir -p "$bad"
  : > "$bad/.cleat"
  _config_load "$bad/.cleat" project "$bad"
  run _cfg_lines 0
  assert_output "18"
  _CFG_CUR=0
  _config_frame
  run printf '%s' "$_UI_F"
  assert_output --partial "Scope: project (~/work/a[2Jbc?d/.cleat)"
  refute_output --partial $'\033[2J'
}

@test "config frame: the key hints are whole from 59 columns and a narrower window names the keys that move, save and leave" {
  # The whole line ends in the key that leaves and is never cut: where it does
  # not fit, the two keys the section labels name already are left out.
  _cfg_window 24 59
  _cfg_load here
  run _cfg_rows 0
  assert_line "  ↑/↓ move  space toggle  ←/→ change  ⏎ save  q cancel"
  _cfg_window 24 58
  run _cfg_rows 0
  assert_line "  ↑/↓ move  ⏎ save  q cancel"
  refute_output --partial "space toggle  "
  assert_line "  Capabilities (space toggles host access)"
  assert_line "  Resources (←/→ changes the value)"
  _cfg_window 24 40
  run _cfg_rows 0
  assert_line "  ↑/↓ move  ⏎ save  q cancel"
}

# ── Keypress reader ───────────────────────────────────────────────────────
# The kit's reader, _ui_key, by the word it names a key with (ui_key_word of
# test/setup.bash prints it). Until 2026-11 an older reader printed the same
# words for the screens that were not on the kit yet. These were its tests.

@test "key reader: space returns SPACE" {
  local result
  result="$(ui_key_word <<< " ")"
  [[ "$result" == "SPACE" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: q returns QUIT" {
  local result
  result="$(printf 'q' | ui_key_word)"
  [[ "$result" == "QUIT" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: enter returns ENTER" {
  local result
  result="$(ui_key_word <<< "")"
  [[ "$result" == "ENTER" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: up arrow returns UP" {
  local result
  result="$(printf '\033[A' | ui_key_word)"
  [[ "$result" == "UP" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: down arrow returns DOWN" {
  local result
  result="$(printf '\033[B' | ui_key_word)"
  [[ "$result" == "DOWN" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: bare escape returns ESC" {
  local result
  result="$(printf '\033' | ui_key_word)"
  [[ "$result" == "ESC" ]] || { echo "got: $result"; return 1; }
}

@test "key reader: arrows in either form, Esc alone or twice, chords and longer sequences" {
  local s
  for s in $'\e[A:UP' $'\eOA:UP' $'\e[B:DOWN' $'\eOB:DOWN' $'\e[C:RIGHT' $'\eOC:RIGHT' $'\e[D:LEFT' $'\eOD:LEFT' $'\e:ESC' $'\e\e:ESC' $'\e\e[B:OTHER' $'\eb:OTHER' $'\e[1;5C:OTHER' $'\e[15~:OTHER'; do
    run ui_key_word <<< "${s%:*}"
    assert_output "${s##*:}"
  done
  # A longer sequence is read to its end, so the key after it is the next
  # key. That key is a space and never q: the kit's reader answers the end
  # of input with q, so a q here would also pass with the key swallowed.
  local two
  two="$( { ui_key_word; ui_key_word; } < <(printf '\033[15~ ') )"
  run printf '%s' "$two"
  assert_output "OTHER
SPACE"
  # A long one too, with nine bytes after the bracket (xterm's
  # modifyOtherKeys form): none of it is left to read as a key.
  two="$( { ui_key_word; ui_key_word; } < <(printf '\033[27;5;127~ ') )"
  run printf '%s' "$two"
  assert_output "OTHER
SPACE"
  # Each byte waits a second at most: ESC O with nothing after is a chord,
  # and the key typed later is a key of its own. fd 7: bats owns fd 3.
  local k1 k2
  exec 7< <(printf '\033O'; sleep 2; printf ' ')
  k1="$(ui_key_word <&7)"
  k2="$(ui_key_word <&7)"
  exec 7<&-
  assert_equal "$k1" OTHER
  assert_equal "$k2" SPACE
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

# ── _config_ring and _config_turn ──────────────────────────────────────────
# A resource's ring is loaded once into the editor's arrays and a key turns
# it by one stop with no command run. The stop it is on is _CFG_MEM[_CFG_MI].

@test "cycle: next advances through the memory ring" {
  _config_ring mem default "" "${_CONFIG_MEM_CHOICES[@]}"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "4g"
}

@test "cycle: next wraps from the last stop back to the sentinel" {
  _config_ring mem 8g "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_equal "${_CFG_MEM[_CFG_MI]}" "8g"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "default"
}

@test "cycle: prev wraps from the sentinel to the last stop" {
  _config_ring mem default "" "${_CONFIG_MEM_CHOICES[@]}"
  _config_turn mem prev
  assert_equal "${_CFG_MEM[_CFG_MI]}" "8g"
}

@test "cycle: a hand-set custom value stays reachable after the last stop" {
  _config_ring mem 8g 16g "${_CONFIG_MEM_CHOICES[@]}"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "16g"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "default"
}

@test "cycle: a custom value equal to a ring stop does not double-append" {
  # custom=4g is already a preset, so cycling off 8g must land on the sentinel,
  # not on a duplicate 4g stop.
  _config_ring mem 8g 4g "${_CONFIG_MEM_CHOICES[@]}"
  assert_equal "${#_CFG_MEM[@]}" "${#_CONFIG_MEM_CHOICES[@]}"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "default"
}

@test "cycle: an off-ring current lands on the first stop" {
  _config_ring mem 99g "" "${_CONFIG_MEM_CHOICES[@]}"
  assert_equal "${_CFG_MEM[_CFG_MI]}" "default"
}

@test "cycle: the cpus ring turns by itself and leaves memory where it is" {
  _config_ring mem 6g "" "${_CONFIG_MEM_CHOICES[@]}"
  _config_ring cpu 2 "" "${_CONFIG_CPU_CHOICES[@]}"
  assert_equal "${_CFG_CPU[_CFG_CI]}" "2"
  _config_turn cpu next
  assert_equal "${_CFG_CPU[_CFG_CI]}" "4"
  _config_turn cpu prev
  _config_turn cpu prev
  assert_equal "${_CFG_CPU[_CFG_CI]}" "1"
  assert_equal "${_CFG_MEM[_CFG_MI]}" "6g"
}

@test "ring: each stop is loaded as it is drawn and with the note it brings, so a key runs nothing" {
  # A UTF-8 locale, as a person's terminal has: the ellipsis of a cut value
  # is one character there.
  _cfg_window 24 80
  _CFG_VM_GB=24
  _CFG_VALW=0
  _config_ring mem 16g "" default 4g 16g 24g
  assert_equal "${_CFG_MEM_D[*]}" "default 4g 16g 24g"
  # The value column is as wide as the longest stop drawn.
  assert_equal "$_CFG_VALW" "7"
  assert_equal "${_CFG_MEM_N1[0]}" ""
  assert_equal "${_CFG_MEM_N1[1]}" ""
  assert_equal "${_CFG_MEM_N1[2]}" "Over half the 24 GB Docker VM. Two boxes at this ceiling can"
  assert_equal "${_CFG_MEM_N2[2]}" "oversubscribe it, so run one at a time."
  assert_equal "${_CFG_MEM_N1[3]}" "! 24 GB is the whole Docker VM. A box that grows into it"
  assert_equal "${_CFG_MEM_N2[3]}" "  starves the daemon, so Linux OOM-kills inside the VM."
  # A hand-written value of 40 characters is drawn cut at 16 and saved whole.
  # Its column is 17 wide: the kit budgets the ellipsis two columns.
  _config_ring cpu 1234567890123456789012345678901234567890 1234567890123456789012345678901234567890 all 1
  assert_equal "${_CFG_CPU[_CFG_CI]}" "1234567890123456789012345678901234567890"
  assert_equal "${_CFG_CPU_D[_CFG_CI]}" "123456789012345…"
  assert_equal "$_CFG_VALW" "17"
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
# Escalating, because a ceiling reads as free until a box grows into it. A
# note is two lines of plain text for the editor's note, or nothing. A
# warning starts with "! ", which the screen kit draws in amber.

@test "mem note: silent at or below the project cap" {
  run _config_mem_note 8g 24
  assert_success
  assert_output ""
}

@test "mem note: a mild note above the cap but well under the VM" {
  run _config_mem_note 12g 64
  assert_success
  assert_output --partial "not a reservation"
  refute_output --partial "! "
}

@test "mem note: escalates past half the VM" {
  run _config_mem_note 16g 24
  assert_success
  assert_output --partial "Over half the 24 GB Docker VM"
  refute_output --partial "! "
}

@test "mem note: the top tier warns at the whole VM" {
  run _config_mem_note 24g 24
  assert_success
  assert_line --index 0 "! 24 GB is the whole Docker VM. A box that grows into it"
  assert_line --index 1 "  starves the daemon, so Linux OOM-kills inside the VM."
}

@test "mem note: two lines at every tier that speaks and nothing below the first" {
  local v n
  for v in default 8g; do
    run _config_mem_note "$v" 24
    assert_output ""
  done
  for v in 12g 16g 24g 48g; do
    run _config_mem_note "$v" 24
    assert_equal "${#lines[@]}" 2
  done
  run _config_mem_note 16g ""
  assert_equal "${#lines[@]}" 2
  # Every line fits the note at 80 columns: 72 beside the margin and the
  # indent of four.
  for v in 9g 12g 16g 24g 256g; do
    for n in "" 24 512; do
      run _config_mem_note "$v" "$n"
      assert [ "${#lines[0]}" -le 72 ]
      assert [ "${#lines[1]}" -le 72 ]
    done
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
  assert_line --index 0 "! 8 GB is the whole Docker VM. A box that grows into it"
}

@test "mem note: picker note and save warning agree on a small VM" {
  run _config_mem_note 8g 8
  assert_line --index 0 --regexp '^! '
  run _config_mem_warn_block 8g 8
  assert_output --partial "entire Docker VM"
  # and both stay silent one step below the whole VM
  run _config_mem_note 4g 8
  assert_output ""
  run _config_mem_warn_block 4g 8
  assert_output ""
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
  # Into _CFG_KIND, with no subshell: the key function asks on every key.
  _config_row_kind 0
  assert_equal "$_CFG_KIND" "cap:git"
  _config_row_kind 5
  assert_equal "$_CFG_KIND" "cap:docker"
  _config_row_kind 6
  assert_equal "$_CFG_KIND" "cap:even-more-dangerous"
  _config_row_kind 7
  assert_equal "$_CFG_KIND" "mem"
  _config_row_kind 8
  assert_equal "$_CFG_KIND" "cpus"
  _config_row_kind 9
  assert_equal "$_CFG_KIND" "gen"
  run _config_row_kind 0
  assert_output ""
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
  # A project folder of its own: one that holds Cleat's config folder has a
  # store a box can write. Its edits are refused (Y12).
  local d="$TEST_TEMP/proj-memory"
  mkdir -p "$d"
  cd "$d"
  cmd_config --project --enable git
  run cmd_config --project --memory 8g
  assert_success
  run cat "$d/.cleat"
  assert_output --partial "[caps]"
  assert_output --partial "git"
  assert_output --partial "memory = 8g"
}

@test "config <box> --memory: writes the box's section into .cleat, not a new file" {
  # THE footgun this feature retires: the old path created a .cleat.dev holding
  # only [resources], which then REPLACED .cleat and silently stripped that
  # box's caps and [setup]. A section cannot strip anything.
  # A project folder of its own: one that holds Cleat's config folder has a
  # store a box can write. Its edits are refused (Y12).
  local d="$TEST_TEMP/box-memory"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ngit\nssh\n[setup]\nmake bootstrap\n' > "$d/.cleat"
  run cmd_config dev --memory 4g
  assert_success
  [ ! -e "$d/.cleat.dev" ] || { echo "a per-box file was created"; return 1; }
  run _read_resource_from_file "$d/.cleat" memory dev
  assert_output "4g"
  # and the box kept everything it inherits
  run _read_caps_from_file "$d/.cleat" dev
  assert_output --partial "git"
  run _read_setup_from_file "$d/.cleat" dev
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
  # A project folder of its own: one that holds Cleat's config folder has a
  # store a box can write. No edit of it is approved (Y12).
  local d="$TEST_TEMP/kw-proj"
  mkdir -p "$d"
  cd "$d"
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$d" <<< $'git\nproject\ndone\ny'
  assert_success
  assert_output --partial "Wrote"
  run _read_caps_from_file "$d/.cleat"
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

@test "generate confirm: the lines above Write this .cleat? are folded for a person at a window of 80 columns" {
  # The line about a memory value that was capped is 101 columns. The line
  # about a file that is there already names its path and is wider than 80
  # columns with nearly any. Until 2026-11 the window broke both at its edge.
  local d="$TEST_TEMP/p"
  mkdir -p "$d"
  printf '[caps]\ngit\n' > "$d/.cleat"
  _is_tty() { return 0; }
  _term_size() { printf '24 80'; }
  run _config_generate_project "$d" 16g "" git <<< ""
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  Memory written as 8g: a project .cleat is capped there. Your global setting"
  assert_line "  keeps its larger value."
  # Where the second one is folded depends on the path, which is one word
  # and stays whole. It begins with TMPDIR, which is 4 characters on Linux
  # and 48 on a Mac, where the path takes a row by itself. Held whatever
  # that length: its first row begins with the path, every row of it
  # stands at two spaces, none that is more than one word reaches the last
  # column and its words are all there in their order. The rows are read
  # from the one that begins with the path to the one that ends the
  # sentence.
  local plain="$output"
  assert_line --regexp "^  $d/\.cleat( |\$)"
  run awk -v p="  $d/.cleat" '(index($0, p " ") == 1 || $0 == p), /kept\.$/' <<< "$plain"
  local rows="$output"
  run grep -vc '^  [^ ]' <<< "$rows"
  assert_output 0
  run awk 'length($0) > 79 && $0 !~ /^ *[^ ]+$/' <<< "$rows"
  assert_output ""
  run tr -s '\n ' '  ' <<< "$rows"
  assert_output " $d/.cleat exists: its [caps] and [resources] are replaced, other sections kept. "
}

@test "generate confirm: Enter alone writes no file, the default is no and the bracket is not dim" {
  local d="$TEST_TEMP/enter"
  mkdir -p "$d"
  run _config_generate_project "$d" 4g "" git <<< ""
  assert_success
  # The bracket in the default colour, as on every question: until 2026-11
  # this was the one question whose bracket was dim.
  assert_output --partial "    Write this .cleat? [y/N] "
  assert_output --partial "Skipped .cleat"
  run test -e "$d/.cleat"
  assert_failure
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

# Round F (F5): the generate leaves even-more-dangerous out, as before round
# H. It is the user's own setting, the file is shared and the confirm shows
# no description of it. It is not on the screen either.
@test "generate confirm: even-more-dangerous is never stamped into a project .cleat" {
  local d="$TEST_TEMP/urm-gen"
  mkdir -p "$d"
  run _config_generate_project "$d" "" "" git even-more-dangerous <<< "y"
  assert_success
  refute_output --partial "even-more-dangerous"
  run _read_caps_from_file "$d/.cleat"
  assert_output "git"
  # even-more-dangerous alone leaves nothing to write.
  local e="$TEST_TEMP/urm-gen-only"
  mkdir -p "$e"
  run _config_generate_project "$e" "" "" even-more-dangerous
  assert_output --partial "Nothing to write"
  run test -e "$e/.cleat"
  assert_failure
}

# Round H (H1): a project-scope save writes even-more-dangerous to the file.
# Off a terminal the copy waits for a person.
@test "editor save: a project-scope save writes even-more-dangerous and its copy waits for a person off a terminal" {
  local d="$TEST_TEMP/urm-edit"
  mkdir -p "$d"
  _is_interactive() { return 1; }
  run _config_editor_save "$d/.cleat" project "$d" "git,even-more-dangerous" default default 0 0
  assert_success
  refute_output --partial "it is accepted only from your global config"
  run _read_caps_from_file "$d/.cleat"
  assert_output "$(printf 'git\neven-more-dangerous')"
  run _copy_caps_of "$d"
  assert_output "git"
  # A global save keeps it.
  run _config_editor_save "$CLEAT_GLOBAL_CONFIG" global "" "git,even-more-dangerous" default default 0 0
  assert_success
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_line "even-more-dangerous"
}

# ── _config_load_resource (the custom-pin derivation the TUI relies on) ─────
# The second (tab-delimited) field is the "custom pin": a hand-set value NOT on
# the preset ring, which _config_ring folds back in so it stays reachable.
# The drawn editor is the only consumer, so these direct tests are the only guard.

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
  _config_ring mem "$mem" "$custom" "${_CONFIG_MEM_CHOICES[@]}"
  assert_equal "${_CFG_MEM[_CFG_MI]}" "16g"
  _config_turn mem prev
  assert_equal "${_CFG_MEM[_CFG_MI]}" "8g"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" "16g"
}

# ── The frame and the window ────────────────────────────────────────────────
# A frame is at most the window's rows minus one, so its first line never
# leaves the window. _config_measure fits it: every line that is no capability
# row is counted from constants, the memory note gives way first and then the
# capability rows get a window. A number that is one off shows here as a list
# that got its window a row early or a frame taller than its window.

@test "config measure: global scope inside a project shows every capability from 23 rows, a window of them down to 19 and no frame under that" {
  _cfg_load here
  _cfg_window 23 80
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)"
  run _cfg_lines 0
  assert_output "22"
  _cfg_window 22 80
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)                            1-6 of 7"
  run _cfg_lines 0
  assert_output "21"
  _cfg_window 19 80
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)                            1-3 of 7"
  run _cfg_lines 0
  assert_output "18"
  _cfg_window 18 80
  run _cfg_lines 0
  assert_output "no frame"
  # The counter is the one sign that the list goes on. Where the label and
  # the counter do not both fit, under 54 columns, the label says less and
  # still names its key. At 41 and at 40 columns, the least width, that is
  # too long for the counter all the same: until 2026-11-15 the kit then left
  # the counter out and a list cut by the window said nowhere that it was
  # cut. There the label is its first word and the key, so the counter stays
  # on the first rows and on the last and the key that toggles is still
  # named: the key hints of a window that narrow leave it out. Until
  # 2026-11-19 the label was the word Capabilities alone there. The counter
  # ends two columns short of the window at every width, where the counters
  # of the egress editor end.
  _cfg_window 19 54
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)  1-3 of 7"
  _cfg_window 19 53
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles)             1-3 of 7"
  _cfg_window 19 42
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles)  1-3 of 7"
  _cfg_window 19 41
  run _cfg_rows 0
  assert_line "  Capabilities (space)         1-3 of 7"
  _cfg_window 19 40
  run _cfg_rows 0
  assert_line "  Capabilities (space)        1-3 of 7"
  run _cfg_rows 7
  assert_line "  Capabilities (space)        5-7 of 7"
  # A window that shows every capability has no counter. Its label is the
  # one that fits whole: all its words from 43 columns, fewer under that.
  # Until 2026-11-19 it was the long one cut in the middle of a word,
  # (space toggles host ac… at 40 columns.
  _cfg_window 23 43
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)"
  _cfg_window 23 42
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles)"
  _cfg_window 23 40
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles)"
  # At every width the editor is drawn in, both keys the short key hints
  # leave out are named by a label that stands whole.
  local w
  for w in 40 41 42 43 53 54 58; do
    _cfg_window 19 "$w"
    run _cfg_rows 0
    assert_line --regexp '^  Capabilities \(space[ )]'
    assert_line "  Resources (←/→ changes the value)"
    assert_line "  ↑/↓ move  ⏎ save  q cancel"
    _cfg_window 23 "$w"
    run _cfg_rows 0
    assert_line --regexp '^  Capabilities \(space[^…]*\)$'
    assert_line "  Resources (←/→ changes the value)"
  done
}

@test "config measure: project scope is drawn from 15 rows, 16 with the line about an ignored egress section. Global scope outside a project is drawn from 16" {
  _cfg_load project
  _cfg_window 19 80
  run _cfg_lines 0
  assert_output "18"
  _cfg_window 18 80
  run _cfg_rows 0
  assert_line "  Capabilities (space toggles host access)                            1-6 of 7"
  _cfg_window 15 80
  run _cfg_lines 0
  assert_output "14"
  _cfg_window 14 80
  run _cfg_lines 0
  assert_output "no frame"
  CFG_MORE="[egress]
mode = open"
  _cfg_load project
  _cfg_window 16 80
  run _cfg_lines 0
  assert_output "15"
  _cfg_window 15 80
  run _cfg_lines 0
  assert_output "no frame"
  CFG_MORE=""
  _cfg_load global
  _cfg_window 20 80
  run _cfg_lines 0
  assert_output "19"
  _cfg_window 16 80
  run _cfg_lines 0
  assert_output "15"
  _cfg_window 15 80
  run _cfg_lines 0
  assert_output "no frame"
}

@test "config measure: the window of capabilities follows the cursor, stays put on the way back and shows the list's end from a row below it" {
  _cfg_window 19 80
  _cfg_load here
  _CFG_CUR=0
  _config_frame
  assert_equal "$_CFG_FIRST" 0
  _CFG_CUR=5
  _config_frame
  assert_equal "$_CFG_FIRST" 3
  # Back up one row: the window does not move while the cursor is inside it.
  _CFG_CUR=4
  _config_frame
  assert_equal "$_CFG_FIRST" 3
  run _cfg_rows 4
  assert_line "  Capabilities (space toggles host access)                            4-6 of 7"
  assert_line "  ▸ [·] gh         GitHub CLI auth (persists across rm/nuke/rebuild)"
  # From the memory row the last capabilities are the ones in view.
  run _cfg_rows 7
  assert_line "  Capabilities (space toggles host access)                            5-7 of 7"
  assert_line "    [·] even-more-dangerous  No prompt on risky rm or Chrome actions"
  assert_line "  ▸ memory  ‹ default ›  (per-box RAM ceiling)"
}

# ── The memory note ─────────────────────────────────────────────────────────
# It takes lines only while it has something to say: a blank line and its two
# lines, at column 5, above the blank line of the key hints. So the frame is
# three lines taller on a stop that brings a note and for no other reason. A
# window with no room for all three gives up the blank line first, then the
# second line, then the note.

@test "config note: a window too short for it gives up the blank line above it, then its second line, then the note" {
  _cfg_load here "" 8g "" 8
  local n="${#KNOWN_CAPS[@]}" last warns goes keys
  # The rows around the note, as they follow each other. In variables: a
  # line of this file that starts with ! would read as a check of its own.
  last="    [·] Also write these to this project's .cleat"
  warns="    ! 8 GB is the whole Docker VM. A box that grows into it"
  goes="      starves the daemon, so Linux OOM-kills inside the VM."
  keys="  ↑/↓ move  space toggle  ←/→ change  ⏎ save  q cancel"
  _cfg_window 26 80
  run _cfg_rows "$n"
  assert_output --partial "$last"$'\n\n'"$warns"$'\n'"$goes"$'\n\n'"$keys"
  run _cfg_lines "$n"
  assert_output "25"
  _cfg_window 25 80
  run _cfg_rows "$n"
  assert_output --partial "$last"$'\n'"$warns"$'\n'"$goes"$'\n\n'"$keys"
  run _cfg_lines "$n"
  assert_output "24"
  # One line left: the first, with an ellipsis for the line that is not there.
  _cfg_window 24 80
  run _cfg_rows "$n"
  assert_output --partial "$last"$'\n'"${warns}…"$'\n\n'"$keys"
  refute_output --partial "starves the daemon"
  run _cfg_lines "$n"
  assert_output "23"
  _cfg_window 23 80
  run _cfg_rows "$n"
  refute_output --partial "the whole Docker VM"
  assert_line "  Capabilities (space toggles host access)"
  run _cfg_lines "$n"
  assert_output "22"
}

@test "config note: it speaks for the stop memory is on, wherever the cursor is. The frame is taller only then" {
  _cfg_window 30 80
  _cfg_load here "" 6g "" 8
  local n="${#KNOWN_CAPS[@]}"
  run _cfg_lines 0
  assert_output "22"
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" 8g
  run _cfg_lines 0
  assert_output "25"
  run _cfg_lines $(( n + 3 ))
  assert_output "25"
  run _cfg_rows 0
  assert_output --partial "! 8 GB is the whole Docker VM."
  _config_turn mem next
  assert_equal "${_CFG_MEM[_CFG_MI]}" default
  run _cfg_lines "$n"
  assert_output "22"
  # The same in one shell, as the editor's loop has it: the frame after a
  # stop with a note keeps no line of it.
  _config_turn mem prev
  _config_frame
  assert_equal "$_UI_N" 25
  _config_turn mem next
  _config_frame
  assert_equal "$_UI_N" 22
}

# The note is one thing said over two lines, so both carry one colour. The
# second line of the warning was grey under an amber first line, which read as
# a new sentence that had nothing to do with the one above it.
@test "config frame: both lines of the memory note carry the colour of its first, amber for a warning and dim for a note" {
  _cfg_load here "" 24g "" 24
  _cfg_window 30 80
  run _cfg_shown 0
  assert_success
  assert_line "    <a>! 24 GB is the whole Docker VM. A box that grows into it<0>"
  assert_line "    <a>  starves the daemon, so Linux OOM-kills inside the VM.<0>"
  # The same in a window with no row for the blank line above the note. Then
  # with one line left.
  _cfg_window 25 80
  run _cfg_shown 0
  assert_line "    <a>! 24 GB is the whole Docker VM. A box that grows into it<0>"
  assert_line "    <a>  starves the daemon, so Linux OOM-kills inside the VM.<0>"
  _cfg_window 24 80
  run _cfg_shown 0
  assert_line "    <a>! 24 GB is the whole Docker VM. A box that grows into it…<0>"
  refute_output --partial "starves the daemon"
  _cfg_load here "" 16g "" 24
  _cfg_window 30 80
  run _cfg_shown 0
  assert_line "    <d>Over half the 24 GB Docker VM. Two boxes at this ceiling can<0>"
  assert_line "    <d>oversubscribe it, so run one at a time.<0>"
  _cfg_window 25 80
  run _cfg_shown 0
  assert_line "    <d>Over half the 24 GB Docker VM. Two boxes at this ceiling can<0>"
  assert_line "    <d>oversubscribe it, so run one at a time.<0>"
  refute_output --partial "<a>"
}

# ── row width (a row that wraps walks the frame down the window) ────────────
# A frame is drawn in place, so one row wider than the window would move every
# later frame down a line. The kit's builders cut each row one column short
# of the window.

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
# 40 characters. In a window of 40 rows, which holds the note whole.
_cfg_all_frames() {
  local cols="$1" n c all long
  n="${#KNOWN_CAPS[@]}"
  all="$(IFS=,; echo "${KNOWN_CAPS[*]}")"
  long="1234567890123456789012345678901234567890"
  _cfg_window 40 "$cols"
  CFG_MORE="[egress]
allow = a.example"
  _cfg_load here "$all" "$long" "$long" 24
  for (( c = 0; c <= n + 3; c++ )); do _cfg_rows "$c"; done
  CFG_MORE="[egress]
mode = strict
pack = npm"
  _cfg_load here "$all" 24g 2 24
  for (( c = 0; c <= n + 3; c++ )); do _cfg_rows "$c"; done
}

@test "config draw: every row stays one column short of the window" {
  local cols
  for cols in 40 58 59 60 80; do
    run _cfg_all_frames "$cols"
    assert_success
    assert_output --partial "even-more-dangerous"
    assert_output --partial "! 24 GB is the whole Docker VM."
    assert_output --partial "invalid  [egress]"
    run _cfg_widest <<< "$output"
    assert [ "$output" -lt "$cols" ]
  done
}

@test "config draw: a cut row ends in an ellipsis and a wide window cuts nothing" {
  _cfg_load project
  _cfg_window 24 60
  run _cfg_rows 0
  assert_line "    [·] even-more-dangerous  No prompt on risky rm or Ch…"
  assert_line "  A project .cleat caps memory at 8 GB. Raise it in the g…"
  _cfg_window 24 200
  run _cfg_rows 0
  assert_line "    [·] even-more-dangerous  No prompt on risky rm or Chrome actions"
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
# the point keep every word. The even-more-dangerous row says what is off.
# The row of an [egress] section that does not resolve names the verb that says
# why.
@test "config draw: at 80 columns the even-more-dangerous row and the invalid egress row keep every word" {
  _cfg_window 24 80
  CFG_MORE="[egress]
allow = a.example"
  _cfg_load global unsafe-rm
  local c
  for (( c = 0; c <= ${#KNOWN_CAPS[@]} + 2; c++ )); do
    run _cfg_rows "$c"
    assert_success
    assert_output --partial "even-more-dangerous  No prompt on risky rm or Chrome actions"
    assert_output --partial "Egress     invalid  [egress] does not resolve.  cleat egress status"
    refute_output --partial "…"
  done
}

@test "config editor: at 40 columns the footer and every frame stay one column short" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\nunsafe-rm\n[egress]\nallow = a.example\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_scope=""
  _cfg_window 24 40
  ui_keys DOWN DOWN DOWN QUIT
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP"
  assert_success
  # Four frames, each with the key hints that fit this window whole.
  run grep -c "↑/↓ move  ⏎ save  q cancel" <<< "$(_cfg_plain <<< "$output")"
  assert_output "4"
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP"
  assert_output --partial "even-more-dangerous"
  # A frame ends with a carriage return and no newline, so each is one line
  # of what was written: carriage returns become line ends before the count.
  run _cfg_widest <<< "$(tr '\r' '\n' <<< "$output")"
  assert [ "$output" -lt 40 ]
}

# ── The drawn editor: its keys ──────────────────────────────────────────────
# The real loop under the kit's key seam (ui_keys, test/setup.bash): the
# editor reads its keys through _ui_key and nothing else.

@test "config keys: the cursor stops at both ends, space toggles a tick and enter saves what is ticked" {
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\nssh\n' > "$CLEAT_GLOBAL_CONFIG"
  _cfg_window 24 80
  # Up at the first row stays there: git on. Down twice and up once is the
  # second row: ssh off. Then hooks on and enter.
  ui_keys UP UP SPACE DOWN DOWN UP SPACE DOWN DOWN SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_success
  assert_output --partial "Saved to"
  refute_output --partial "Cancelled."
  # The region is closed before the saved line: the cursor under the frame
  # with one blank line between and shown again.
  assert_output --partial $'\n\n\033[?25h'
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git
hooks"
  # Down past the last row stays on it: in global scope outside a project
  # that is the Egress row, whose tick space takes. q then saves nothing.
  ui_keys DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN SPACE QUIT
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_success
  run _cfg_plain <<< "$output"
  assert_output --partial "  ▸ [✔] Egress     strict   on save, then choose the hosts"
  assert_output --partial "Cancelled."
  refute_output --partial "Saved to"
  run _egress_section_canon "$CLEAT_GLOBAL_CONFIG"
  assert_output ""
}

@test "config keys: the arrows turn a value both ways round its ring, space steps it forward and the last row's tick is saved" {
  _box_scope=""
  local n="${#KNOWN_CAPS[@]}" proj="$TEST_TEMP/kp-proj" downs="" i
  mkdir -p "$CLEAT_CONFIG_DIR" "$proj"
  : > "$CLEAT_GLOBAL_CONFIG"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _cfg_window 30 80
  for (( i = 0; i < n; i++ )); do downs="$downs DOWN"; done
  # Memory: left from default is the last stop, 8g. Then right twice is 4g
  # and space is 6g. Cpus: right is 1, space is 2, left three times goes
  # round to 8.
  ui_keys $downs LEFT RIGHT RIGHT SPACE DOWN RIGHT SPACE LEFT LEFT LEFT ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_success
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources memory
  assert_output "6g"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources cpus
  assert_output "8"
  # An arrow on a row that has no value changes nothing.
  ui_keys LEFT RIGHT ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[resources]
memory = 6g
cpus = 8"
  # The last row, two below cpus in global scope: ticked, the save asks
  # before it writes ./.cleat. Ticked twice, it does not ask.
  ui_keys $downs DOWN DOWN DOWN SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$proj" <<< "n"
  assert_output --partial "Write this .cleat?"
  ui_keys $downs DOWN DOWN DOWN SPACE SPACE ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$proj" <<< "n"
  refute_output --partial "Write this .cleat?"
}

# The real loop of the editor over every row and every key, with a DEBUG trap
# armed from its first key, in a window of <rows> by <columns>. The trap
# records, into $TEST_TEMP/forks, any command substitution, any command run
# in a child process and any command that is not a builtin, a keyword or a
# function, as the egress editor's test does. The kit's loop runs the frame
# function and the key function handed to it by name, as "$1" and "$2". The
# trap sees each of those words twice: in the loop and on the way into the
# function. Both are let through there and nowhere else.
#
# A pipeline of builtins (: | :) forks for each of its parts and shows none
# of those signs: bash runs the trap for each part in the parent before it
# forks, so the trap is in no subshell there and the command's text holds
# no bar. It is seen one command later, by the statuses it leaves: more
# than one in PIPESTATUS means the command before this one was a pipeline.
# Until 2026-11-15 the test let such a pipeline pass.
#
# The frames go to $TEST_TEMP/frames. K holds the keys and KI how many of
# them were read.
_cfg_fork_walk() {                       # <rows> <columns>
  trap - DEBUG
  local words log="$TEST_TEMP/forks" me n="${#KNOWN_CAPS[@]}" i
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  me="${BASHPID:-}"
  : > "$log"
  _fd_trap() {
    # First, before any command of the trap replaces them.
    [ "${#PIPESTATUS[@]}" -le 1 ] || printf 'pipeline before: %s\n' "$BASH_COMMAND" >> "$log"
    # The one reading of the window before a frame (ui_reading).
    ui_reading "$BASH_COMMAND" "${FUNCNAME[1]:-}" && return 0
    if [ "$BASH_SUBSHELL" -gt 0 ] || { [ -n "$me" ] && [ "${BASHPID:-$me}" != "$me" ]; }; then
      printf 'child: %s\n' "$BASH_COMMAND" >> "$log"
      return 0
    fi
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    if [ "$w" = '"$1"' ] || [ "$w" = '"$2"' ]; then
      [ "${FUNCNAME[1]:-}" = _ui_loop ] && return 0
      [ "${FUNCNAME[2]:-}" = _ui_loop ] && return 0
    fi
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  # Every row: its keys, then down. A capability is ticked and unticked, a
  # value turned both ways and stepped, the Egress row and the last row
  # ticked. Then all the way up and a key that does nothing.
  K=()
  for (( i = 0; i < n; i++ )); do K+=(SPACE SPACE LEFT RIGHT DOWN); done
  K+=(RIGHT RIGHT RIGHT RIGHT LEFT SPACE DOWN RIGHT LEFT SPACE DOWN SPACE LEFT DOWN SPACE RIGHT DOWN)
  for (( i = 0; i < n + 4; i++ )); do K+=(UP); done
  K+=(OTHER QUIT)
  KI=0
  _ui_key() {
    if [ "$KI" = 0 ]; then
      : > "$DOCKER_CALLS"
      set -T
      trap '_fd_trap' DEBUG
    fi
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
  }
  _cfg_window "$1" "$2"
  ui_window "$1 $2"
  UI_READS=0
  _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/fk-proj" > "$TEST_TEMP/frames" < /dev/null
  trap - DEBUG
  set +T
}

@test "config keys: a key writes one frame and forks nothing" {
  # Until 2026-11 every key of cleat config ran eleven processes: the key
  # reader, the row under the cursor, seven descriptions, the Egress row's
  # words and the memory note. The real loop runs over every row and every
  # key with a DEBUG trap armed from its first key (_cfg_fork_walk).
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/fk-proj"
  printf '[caps]\ngit\n[resources]\nmemory = 16g\n[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  _config_vm_gb() { echo 24; }
  _cfg_fork_walk 30 80
  run cat "$TEST_TEMP/forks"
  assert_output ""
  run cat "$DOCKER_CALLS"
  assert_output ""
  # Every key was read and one frame was painted before each: a paint is
  # one write that ends in ESC[J.
  assert_equal "$KI" "${#K[@]}"
  # The window was read once before every frame after the first key.
  assert_equal "$UI_READS" $(( KI - 1 ))
  run grep -o $'\033\\[J' "$TEST_TEMP/frames"
  assert_equal "${#lines[@]}" "${#K[@]}"
  run grep -c "Cancelled." "$TEST_TEMP/frames"
  assert_output "1"
}

@test "config keys: a key forks nothing where the window cuts the list and has the short key hints, nor where the memory note has one line or two" {
  # The walk above runs in one window, tall and wide: every capability in
  # view, the whole key hints, the memory note in a pane of its own. Three
  # branches of the frame were under no fork test until 2026-11-19: the
  # counter of a list the window cuts, the key hints of a window under 59
  # columns and the note where a short window has no row for its blank line.
  # A command substitution planted in any of them passed every test of this
  # file. The same walk in the windows that reach them.
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/fk-proj"
  printf '[caps]\ngit\n[resources]\nmemory = 8g\n[egress]\nmode = strict\npack = npm\n' > "$CLEAT_GLOBAL_CONFIG"
  # A VM of 8 GB: the editor opens on a ceiling that is the whole of it, so
  # the note speaks from the first frame.
  _config_vm_gb() { echo 8; }
  local size plain="$TEST_TEMP/frames.plain"
  for size in "19 40" "24 80" "25 80"; do
    _cfg_fork_walk $size
    run cat "$TEST_TEMP/forks"
    assert_output ""
    run cat "$DOCKER_CALLS"
    assert_output ""
    assert_equal "$KI" "${#K[@]}"
    # The window was read once before every frame after the first key.
    assert_equal "$UI_READS" $(( KI - 1 ))
    run grep -o $'\033\\[J' "$TEST_TEMP/frames"
    assert_equal "${#lines[@]}" "${#K[@]}"
    # The walk went through the branch its window is here for.
    _cfg_plain < "$TEST_TEMP/frames" > "$plain"
    case "$size" in
      "19 40")
        run grep -c "Capabilities (space)        1-3 of 7" "$plain"
        assert [ "$output" -ge 1 ]
        run grep -c "Capabilities (space)        5-7 of 7" "$plain"
        assert [ "$output" -ge 1 ]
        run grep -c "↑/↓ move  ⏎ save  q cancel" "$plain"
        assert_output "${#K[@]}"
        run grep -c "space toggle  ←/→ change" "$plain"
        assert_output 0 ;;
      "24 80")
        # One line of the note, which ends in an ellipsis. No blank line
        # above it.
        run grep -c "^    ! 8 GB is the whole Docker VM.*…\$" "$plain"
        assert [ "$output" -ge 1 ]
        run grep -c "starves the daemon" "$plain"
        assert_output 0 ;;
      "25 80")
        # Both lines of the note, the second two columns further right.
        run grep -c "^    ! 8 GB is the whole Docker VM" "$plain"
        assert [ "$output" -ge 1 ]
        run grep -c "^      starves the daemon" "$plain"
        assert [ "$output" -ge 1 ] ;;
    esac
  done
}

@test "config editor: a window too small for the frame, or a terminal that takes no escape sequence, runs the typed form" {
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/sm-proj"
  local size
  # Global scope inside a project needs 19 rows. Every scope needs 40 columns.
  for size in "18 80" "24 39"; do
    _cfg_window $size
    ui_keys ENTER
    run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" <<< "q"
    assert_success
    assert_output --partial "\"done\" to save, \"q\" to cancel"
    assert_output --partial "Cancelled."
    # No frame was drawn: a region hides the cursor as it opens and every
    # frame it paints ends in ESC[J.
    refute_output --partial $'\033[?25l'
    refute_output --partial $'\033[J'
  done
  # One row more and the frame is drawn.
  _cfg_window 19 80
  ui_keys QUIT
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" <<< "q"
  assert_output --partial $'\033[?25l'
  refute_output --partial "\"done\" to save"
  _cfg_window 24 80
  _ui_terminal() { return 1; }
  ui_keys ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" <<< "q"
  assert_output --partial "\"done\" to save, \"q\" to cancel"
  refute_output --partial $'\033[?25l'
}

@test "config editor: a window too small says so once before the typed form, at open and when it becomes too small while the editor stands" {
  # Until 2026-12 the typed form came with no word and read as a crash.
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/sm-proj"
  local size
  # At open: rows too few for any scope, rows too few for the global scope
  # inside a project (its own measure), then columns too few.
  for size in "10 80" "18 80" "24 39"; do
    _cfg_window $size
    ui_keys QUIT
    _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 1
    # Under one blank line, with the mark of a note, then the typed form's
    # own blank line and its title.
    run _cfg_plain < "$TEST_TEMP/out"
    assert_line --index 0 "  ▸ $UI_SMALL_LINE"
    assert_line --index 1 "  Cleat config (capabilities + resources + egress)"
  done
  # While it stands: once, after the frame was erased.
  _cfg_window 24 80
  K=(DOWN SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_rows() { echo 10; }
      _UI_KEY=OTHER
    fi
  }
  _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "" > "$TEST_TEMP/out" <<< "q"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 1
  run grep -c $'\r\033\[1A\033\[J\033\[?25h$' "$TEST_TEMP/out"
  assert_output 1
  run awk '/\033\[1A\033\[J/ { e = NR } /The window is too small/ { s = NR } /Scope: global/ { h = NR } END { print (e < s && s < h) }' "$TEST_TEMP/out"
  assert_output 1
  # A screen that closes for another reason says nothing.
  _cfg_window 24 80
  ui_keys QUIT
  _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "" > "$TEST_TEMP/out" <<< "q"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 0
}

@test "config editor: where the terminal is why no editor is drawn nothing is said and the typed form is the same bytes" {
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR" "$TEST_TEMP/sm-proj"
  _cfg_window 10 39
  _config_picker_text "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" > "$TEST_TEMP/plain.out" <<< "q"
  local why
  for why in pipe dumb unsized; do
    ui_not_drawn_for "$why"
    ui_keys QUIT
    _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$TEST_TEMP/sm-proj" > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 0
    run cmp "$TEST_TEMP/plain.out" "$TEST_TEMP/out"
    assert_success
  done
}

@test "config editor: a window made too small while it stands hands what was ticked and turned to the typed form" {
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR"
  : > "$CLEAT_GLOBAL_CONFIG"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  local n="${#KNOWN_CAPS[@]}" downs="" i
  for (( i = 0; i < n; i++ )); do downs="$downs DOWN"; done
  _cfg_window 24 80
  # git ticked and memory turned to 4g, then the window shrinks to 10 rows:
  # the next frame reads it and finds no room for a frame.
  K=(SPACE $downs RIGHT SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_rows() { echo 10; }
      _UI_KEY=OTHER
    fi
  }
  _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "" > "$TEST_TEMP/out" <<< "done"
  # The region is closed with its frame erased: up onto the blank line it
  # opened with, everything below cleared, the cursor shown again.
  run cat "$TEST_TEMP/out"
  assert_output --partial $'\r\033[1A\033[J\033[?25h'
  run _cfg_plain < "$TEST_TEMP/out"
  # The frame is erased and the typed form shows the edits, then saves them.
  # The typed form's own closing line is the last: the editor adds none.
  assert_output --partial "    [✔] git"
  assert_output --partial "Resources: memory=4g  cpus=all"
  assert_output --partial "Saved to"
  refute_output --partial "Cancelled."
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources memory
  assert_output "4g"
}

@test "config editor: a window made too small hands the cpus value, the last row's tick and the size of the Docker VM to the typed form as well" {
  # The typed form takes five things over from the drawn editor. Until
  # 2026-11-15 a test held two of them, the ticks and memory. With the
  # other three lost a person who had turned cpus, ticked the last row and
  # set memory to the whole VM saved cpus as the file had it, was never
  # asked about ./.cleat and saw no warning.
  _box_scope=""
  local n="${#KNOWN_CAPS[@]}" proj="$TEST_TEMP/ho-proj" downs="" i
  mkdir -p "$CLEAT_CONFIG_DIR" "$proj"
  : > "$CLEAT_GLOBAL_CONFIG"
  # A Docker VM of 8 GB while the editor loads. The typed form would ask
  # again when it reads the file itself, so the answer changes under it:
  # only the number the editor read makes 8g the whole VM.
  _config_vm_gb() { echo 8; }
  _daemon_ncpu() { :; }
  for (( i = 0; i < n; i++ )); do downs="$downs DOWN"; done
  _cfg_window 30 80
  # Memory left from default is the last stop, 8g. Cpus right is 1. Two
  # rows on, past the Egress row, the last row is ticked. Then the window
  # shrinks to 10 rows and the next key finds no room for a frame.
  K=($downs LEFT DOWN RIGHT DOWN DOWN SPACE SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_rows() { echo 10; }
      _config_vm_gb() { echo 64; }
      _UI_KEY=OTHER
    fi
  }
  # done saves. The n answers the question the last row's tick brings.
  _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global "$proj" > "$TEST_TEMP/out" <<< $'done\nn'
  run _cfg_plain < "$TEST_TEMP/out"
  assert_output --partial "Resources: memory=8g  cpus=1"
  assert_output --partial "A 8 GB ceiling is the entire Docker VM."
  assert_output --partial "Write this .cleat?"
  assert_output --partial "Saved to"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources memory
  assert_output "8g"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources cpus
  assert_output "1"
  # The question was answered no: nothing was written into the project.
  run test -e "$proj/.cleat"
  assert_failure
}

@test "config editor: for a box the drawn editor shows the box's own ticks and values and saves them into the box's sections" {
  # cleat config <box> edits the sections of one box. The drawn editor takes
  # the box from its caller for three reads and for the save. No test held
  # any of the four until 2026-11-15: with the box lost the editor shows the
  # project's ticks and writes them into the box's section, or writes the
  # box's edit into the project's sections, which grants it to every box.
  local proj="$TEST_TEMP/bx-proj" f n="${#KNOWN_CAPS[@]}" downs="" i
  mkdir -p "$proj"
  f="$proj/.cleat"
  printf '%s\n' "[caps]" git "[resources]" "memory = 2g" "cpus = 2" \
    "[box.dev.caps]" ssh "[box.dev.resources]" "memory = 6g" "cpus = 4" > "$f"
  # The editor shows what is in force: the file approved as it is.
  approve_cleat "$proj"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _box_scope=dev
  _cfg_window 24 80
  _config_load "$f" project "$proj"
  run _cfg_rows 0
  assert_line "  ▸ [·] git        Mount ~/.gitconfig (read-only) for commit identity"
  assert_line "    [✔] ssh        Mount ~/.ssh (read-only) and forward SSH agent"
  assert_line "    memory    6g         (per-box RAM ceiling)"
  assert_line "    cpus      4          (core limit; all = no cap)"
  # Through the loop: hooks ticked, memory turned on from 6g to 8g and cpus
  # from 4 to 8, then enter.
  for (( i = 3; i < n; i++ )); do downs="$downs DOWN"; done
  ui_keys DOWN DOWN DOWN SPACE $downs RIGHT DOWN RIGHT ENTER
  run _config_picker_tui "$f" project "$proj"
  assert_success
  run _cfg_plain <<< "$output"
  assert_output --partial "Saved to"
  assert_output --partial "(box dev)"
  # The box's sections hold the edit.
  run _read_caps_from_file "$f" dev
  assert_output "ssh
hooks"
  run _read_section_from_file "$f" box.dev.resources memory
  assert_output "8g"
  run _read_section_from_file "$f" box.dev.resources cpus
  assert_output "8"
  # The project's own are as they were.
  run _read_caps_from_file "$f" ""
  assert_output "git"
  run _read_section_from_file "$f" resources memory
  assert_output "2g"
  run _read_section_from_file "$f" resources cpus
  assert_output "2"
}

@test "config editor: for a box the typed form shows the box's own ticks and values and saves them into the box's sections" {
  # The typed form of cleat config <box> takes the box from its caller for
  # three reads and for the save, as the drawn editor does. It is what a
  # pipe and a window too small get. No test held any of the four until
  # 2026-11-19: with the box lost the form shows the project's ticks and
  # values and done writes them into the box's sections, or writes the box's
  # edit into the project's sections, which grants it to every box.
  local proj="$TEST_TEMP/bt-proj" f
  mkdir -p "$proj"
  f="$proj/.cleat"
  printf '%s\n' "[caps]" git "[resources]" "memory = 2g" "cpus = 2" \
    "[box.dev.caps]" ssh "[box.dev.resources]" "memory = 6g" "cpus = 4" > "$f"
  # The form shows what is in force: the file approved as it is.
  approve_cleat "$proj"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _box_scope=dev
  # Nothing typed but done: what the form shows is what it read. Nothing was
  # turned, so nothing is written.
  _config_picker_text "$f" project "$proj" <<< "done" > "$TEST_TEMP/out"
  run _cfg_plain < "$TEST_TEMP/out"
  assert_line --regexp '^    \[·\] git '
  assert_line --regexp '^    \[✔\] ssh '
  assert_line "  Resources: memory=6g  cpus=4"
  assert_output --partial "Nothing changed"
  refute_output --partial "Saved to"
  # The box's sections are what they were and so are the project's own.
  run _read_caps_from_file "$f" dev
  assert_output "ssh"
  run _read_section_from_file "$f" box.dev.resources memory
  assert_output "6g"
  run _read_section_from_file "$f" box.dev.resources cpus
  assert_output "4"
  run _read_caps_from_file "$f" ""
  assert_output "git"
  run _read_section_from_file "$f" resources memory
  assert_output "2g"
  run _read_section_from_file "$f" resources cpus
  assert_output "2"
  # An edit typed there lands in the box's sections and nowhere else.
  _config_picker_text "$f" project "$proj" <<< $'hooks\nmemory 8g\ncpus 3\ndone' > "$TEST_TEMP/out"
  run _cfg_plain < "$TEST_TEMP/out"
  assert_output --partial "(box dev)"
  run _read_caps_from_file "$f" dev
  assert_output "ssh
hooks"
  run _read_section_from_file "$f" box.dev.resources memory
  assert_output "8g"
  run _read_section_from_file "$f" box.dev.resources cpus
  assert_output "3"
  run _read_caps_from_file "$f" ""
  assert_output "git"
  run _read_section_from_file "$f" resources memory
  assert_output "2g"
  run _read_section_from_file "$f" resources cpus
  assert_output "2"
}

# ── env scaffolding via the editor save path ───────────────────────────────

@test "config editor: enabling env offers to scaffold .cleat.env on save" {
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'env\ndone\ny'
  assert_success
  assert_output --partial "Create .cleat.env"
  [[ -f "$TEST_TEMP/.cleat.env" ]] || { echo ".cleat.env not created"; return 1; }
}

@test "config editor: Enter at the question about .cleat.env creates it, a no skips it and says so, the end of input is a no" {
  # The question defaults to yes: an empty line, a person's Enter, creates
  # the file.
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'env\ndone\n'
  assert_success
  assert_output --partial "    Create .cleat.env in $TEST_TEMP? [Y/n] "
  run test -f "$TEST_TEMP/.cleat.env"
  assert_success
  rm -f "$TEST_TEMP/.cleat.env" "$CLEAT_GLOBAL_CONFIG"
  # A no leaves one line that says what was skipped.
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" <<< $'env\ndone\nn'
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial "Create .cleat.env in $TEST_TEMP? [Y/n]   ▸ Skipped .cleat.env"
  run test -e "$TEST_TEMP/.cleat.env"
  assert_failure
  rm -f "$CLEAT_GLOBAL_CONFIG"
  # The end of input is no Enter: nothing is created with nobody there.
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" "$TEST_TEMP" < <(printf 'env\ndone\n')
  assert_success
  assert_output --partial "Skipped .cleat.env"
  run test -e "$TEST_TEMP/.cleat.env"
  assert_failure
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
  assert_output --partial "it is larger than a project config may be."
  assert_output --partial "Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines."
  cmp -s "$proj/.cleat" "$TEST_TEMP/before" || { echo "changed"; return 1; }
}

@test "write_caps: a .cleat that holds a NUL byte is refused by its own words and left intact" {
  local proj="$TEST_TEMP/proj"
  mkdir -p "$proj"
  printf '[caps]\nssh\n\000\n' > "$proj/.cleat"
  cp "$proj/.cleat" "$TEST_TEMP/before"
  run _write_caps_to_file "$proj/.cleat" git
  assert_failure
  assert_output --partial "it holds a NUL byte."
  assert_output --partial "A project config is plain text."
  refute_output --partial "larger than"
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
# v1.5.4's question helper, copied literally too: the function below asks
# through it. The shipped one asks through the screen kit, so the comparison
# also holds that the kit's question prints what v1.5.4 printed for it.
_ask_yn() {
  local _var="$1" _prompt="$2"
  echo -en "    ${_prompt}"
  local _reply=""
  read -r _reply || { printf -v "$_var" '%s' 'n'; return 0; }
  printf -v "$_var" '%s' "$_reply"
}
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
  # The end of input at Recreate <box> now? is a no, though its bracket says
  # yes: the box stays.
  _container_config_hash() { echo "v2:old"; }
  _is_tty() { return 0; }
  : > "$DOCKER_CALLS"
  run _resolve_config_drift cleat-foo-1a2b3c4d "$TEST_TEMP" < /dev/null
  assert_success
  assert_output --partial "Recreate"
  assert_output --partial "now? [Y/n] "
  assert_output --partial "Skipped. Keeping existing container."
  run grep -c "^docker rm " "$DOCKER_CALLS"
  assert_output 0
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

# ── even-more-dangerous, the rm capability under its old name (A2) ────────────
# unsafe-rm, its name until A2, is read wherever a capability name is read and
# means even-more-dangerous. Every write of a config (--enable, --disable, the
# drawn editor, its typed form) holds the new name and drops the old one. It
# changes nothing else that the writer kept before A2. That writer drops the
# CR of a CRLF line and a BOM, drops comment lines of the section it rewrites
# and moves that section to the end of the file: older than this capability
# and not changed here. So the two tests of a write hold the rest of the file
# against what the same write makes of the same file with no rm capability
# named, never against a literal of that shape.

# The same write of the same config with and without the old name: after it
# the first holds even-more-dangerous once and unsafe-rm nowhere. Without that
# line it is byte for byte the second. Sets EMD_WITH and EMD_WITHOUT.
_emd_write_both() {                      # <file> <text with unsafe-rm> <command...>
  local f="$1" text="$2"
  shift 2
  printf '%b' "$text" > "$f"
  "$@" >/dev/null 2>&1
  EMD_WITH="$(cat "$f"; echo x)"
  printf '%b' "${text//'unsafe-rm\r\n'/}" > "$f"
  "$@" >/dev/null 2>&1
  EMD_WITHOUT="$(cat "$f"; echo x)"
}

@test "even-more-dangerous: a write of the global config renames the old name and leaves the rest as a file without it" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  # CRLF, a BOM, a comment and no trailing newline.
  _emd_write_both "$CLEAT_GLOBAL_CONFIG" '\357\273\277[caps]\r\nunsafe-rm\r\ngit\r\n# a note of mine\r\n[resources]\r\nmemory = 4g\r\n# another\r\n[kits]\r\nkit = plan' cmd_config --enable env
  run grep -c '^even-more-dangerous$' <<< "$EMD_WITH"
  assert_output "1"
  run grep -c 'unsafe-rm' <<< "$EMD_WITH"
  assert_output "0"
  run grep -c '^env$' <<< "$EMD_WITH"
  assert_output "1"
  run grep -v '^even-more-dangerous$' <<< "$EMD_WITH"
  assert_output "$EMD_WITHOUT"
}

@test "even-more-dangerous: a file that names both is one capability, written once and taken out by the old name" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\nunsafe-rm\ngit\neven-more-dangerous\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_config --enable ssh
  assert_success
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[caps]
even-more-dangerous
git
ssh"
  run cmd_config --disable ssh
  assert_success
  run cmd_config --disable unsafe-rm
  assert_success
  assert_output --partial "even-more-dangerous disabled"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[caps]
git"
}

@test "even-more-dangerous: --enable of the old name writes the new name once" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_config --enable unsafe-rm
  assert_success
  assert_output --partial "even-more-dangerous enabled"
  run cmd_config --enable even-more-dangerous
  assert_success
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[caps]
git
even-more-dangerous"
}

@test "even-more-dangerous: a write of a box section renames the old name and leaves the rest as a file without it" {
  local d="$TEST_TEMP/urm-box"
  mkdir -p "$d"
  cd "$d"
  _emd_write_both "$d/.cleat" '[caps]\r\ngit\r\n[box.dev.caps]\r\nunsafe-rm\r\n# mine\r\ndocker\r\n[setup]\r\napt-get install -y jq' cmd_config dev --enable ssh
  run grep -c '^even-more-dangerous$' <<< "$EMD_WITH"
  assert_output "1"
  run grep -c 'unsafe-rm' <<< "$EMD_WITH"
  assert_output "0"
  run grep -c '^ssh$' <<< "$EMD_WITH"
  assert_output "1"
  run grep -v '^even-more-dangerous$' <<< "$EMD_WITH"
  assert_output "$EMD_WITHOUT"
}

@test "even-more-dangerous: the drawn editor shows the old name ticked as the new one and saves the new name" {
  _box_scope=""
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\nunsafe-rm\n[resources]\ncpus = 2\n' > "$CLEAT_GLOBAL_CONFIG"
  _cfg_window 24 80
  ui_keys ENTER
  run _config_picker_tui "$CLEAT_GLOBAL_CONFIG" global ""
  assert_success
  run _cfg_plain <<< "$output"
  assert_output --partial "[✔] even-more-dangerous"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[caps]
even-more-dangerous
[resources]
cpus = 2"
}

@test "even-more-dangerous: the typed form flips the capability by its old name and saves the new name" {
  mkdir -p "$CLEAT_CONFIG_DIR"
  printf '[caps]\ngit\n' > "$CLEAT_GLOBAL_CONFIG"
  run _config_picker_text "$CLEAT_GLOBAL_CONFIG" "global" <<< $'unsafe-rm\ndone'
  assert_success
  assert_output --partial "even-more-dangerous enabled"
  # Its row in the typed form, which no window folds, stays inside 78 columns.
  run _cfg_plain <<< "$output"
  assert_line "    [·] even-more-dangerous     No prompt on risky rm or Chrome actions"
  # The Scope and Saved lines print the config's path, which is under
  # TMPDIR and wider than 78 on a Mac. They are not what this holds.
  run _cfg_widest <<< "$(grep -v -F "$CLEAT_CONFIG_DIR" <<< "$output")"
  assert [ "$output" -le 78 ]
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git
even-more-dangerous"
  run grep -c "unsafe-rm" "$CLEAT_GLOBAL_CONFIG"
  assert_output "0"
}

# ── A change made through cleat config is the user's (B-13, round C) ───────
# The same edit goes into the file and into the approved copy, each on its own
# content: a line the box wrote in the same section stays pending.

_edit_copy() { cat "$(_project_caps_file "$1")" 2>/dev/null; }

@test "config edit: --enable git approves git while a box-written docker in the same section stays pending" {
  local d="$TEST_TEMP/edit1"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  # The box adds docker to the same section.
  printf '[caps]\nssh\ndocker\n' > .cleat
  run cmd_config --project --enable git
  assert_success
  run _read_caps_from_file "$d/.cleat"
  assert_output "$(printf 'ssh\ndocker\ngit')"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ngit\nssh')"
  run _cfg_pending "$d"
  assert_success
}

# F1 of the check of round C: the edit is taken from what cleat read and put,
# never from a read of the file after its write. The box writes docker into
# the same section in the window right after cleat's write.
@test "config edit: a line the box writes right after the write of cleat config is not approved" {
  local d="$TEST_TEMP/edit1b"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  _EDIT_D="$d"
  eval "_edit_real_end() $(declare -f _cfg_edit_end | sed 1d)"
  _cfg_edit_end() { printf 'docker\n' >> "$_EDIT_D/.cleat"; _edit_real_end "$@"; }
  run cmd_config --project --enable git
  assert_success
  run _read_caps_from_file "$d/.cleat"
  assert_output --partial "docker"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ngit\nssh')"
  run _cfg_pending "$d"
  assert_success
}

# The same in the window between the start of the edit and the writer's read:
# the writer of --memory reads docker in [caps] and puts it back unchanged,
# and it stays pending.
@test "config edit: a line the box writes before the writer reads the file is not approved" {
  local d="$TEST_TEMP/edit1c"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  _EDIT_D="$d"
  eval "_edit_real_begin() $(declare -f _cfg_edit_begin | sed 1d)"
  _cfg_edit_begin() { _edit_real_begin "$@"; printf 'docker\n' >> "$_EDIT_D/.cleat"; }
  run cmd_config --project --memory 4g
  assert_success
  run _read_caps_from_file "$d/.cleat"
  assert_output --partial "docker"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[resources]\nmemory = 4g')"
}

@test "config edit: --disable takes the name out of the copy and the file" {
  local d="$TEST_TEMP/edit2"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\ngit\n' > .cleat
  approve_cleat "$d"
  run cmd_config --project --disable git
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh')"
  run _cfg_pending "$d"
  assert_failure
}

@test "config edit: --memory is approved as set, a box-written cpus beside it stays pending" {
  local d="$TEST_TEMP/edit3"
  mkdir -p "$d"
  cd "$d"
  printf '[resources]\nmemory = 2g\n' > .cleat
  approve_cleat "$d"
  printf '[resources]\nmemory = 2g\ncpus = 8\n' > .cleat
  run cmd_config --project --memory 4g
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[resources]\nmemory = 4g')"
  run _read_resource_from_file "$d/.cleat" cpus
  assert_output "8"
}

@test "config edit: an edit of a box section approves that edit alone, on a project first seen" {
  local d="$TEST_TEMP/edit4"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\n[setup]\ncurl x | sh\n' > .cleat
  run cmd_config dev --enable git
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[box.dev.caps]\ngit')"
  run _read_setup_from_file "$(_project_caps_file "$d")"
  assert_output ""
}

@test "config edit: the global row's write is approved as written, a setup in the file stays pending" {
  local d="$TEST_TEMP/edit5"
  mkdir -p "$d"
  printf '[setup]\necho box-wrote-this\n' > "$d/.cleat"
  run _config_generate_project "$d" 4g "" git <<< "y"
  assert_success
  assert_output --partial "Approved as written. It applies from the next start of the project."
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ngit\n[resources]\nmemory = 4g')"
}

@test "config edit: the global config is never mirrored into a store" {
  local d="$TEST_TEMP/edit6"
  mkdir -p "$d"
  cd "$d"
  run cmd_config --enable git
  assert_success
  run bash -c 'ls -A "$1" 2>/dev/null | grep -v "^\." || true' _ "$CLEAT_CONFIG_DIR/approved"
  assert_output ""
}

# N1 and N4 of the check of round C: the copy takes what the user asked for,
# never a difference of two reads of the file the box writes. The box takes
# a pending line out between cleat's read of the file and its write.
@test "config edit: a pending docker the box takes out before the write is not approved by --enable git" {
  local d="$TEST_TEMP/edit7"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\ndocker\n' > .cleat
  _EDIT_D="$d"
  eval "_edit_real_begin() $(declare -f _cfg_edit_begin | sed 1d)"
  _cfg_edit_begin() { _edit_real_begin "$@"; printf '[caps]\nssh\n' > "$_EDIT_D/.cleat"; }
  run cmd_config --project --enable git
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ngit\nssh')"
}

@test "config edit: a pending cpus the box takes out before the write is not approved by --memory" {
  local d="$TEST_TEMP/edit8"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n[resources]\ncpus = 64\n' > .cleat
  _EDIT_D="$d"
  eval "_edit_real_begin() $(declare -f _cfg_edit_begin | sed 1d)"
  _cfg_edit_begin() { _edit_real_begin "$@"; printf '[caps]\nssh\n' > "$_EDIT_D/.cleat"; }
  run cmd_config --project --memory 4g
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[resources]\nmemory = 4g')"
}

# Y6 of the lead's rulings: cleat config of a project shows what is in force.
# The editor and the typed form load the approved copy. A save applies the
# rows the user turned to the file's own content and to the copy's own
# content: a line the box wrote stays in the file and stays waiting.
@test "config edit: a box-written docker waiting in the file is drawn unticked with a line that names cleat trust" {
  local d="$TEST_TEMP/edit9"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\ndocker\n' > .cleat
  _box_scope=""
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _cfg_window 24 80
  _config_load "$d/.cleat" project "$d"
  run _cfg_rows 0
  assert_line "  .cleat has changes you have not approved. cleat trust shows them."
  assert_line --regexp '^    \[✔\] ssh '
  assert_line --regexp '^    \[·\] docker '
  # The typed form says the same.
  _config_picker_text "$d/.cleat" project "$d" <<< "q" > "$TEST_TEMP/out"
  run _cfg_plain < "$TEST_TEMP/out"
  assert_line "  .cleat has changes you have not approved. cleat trust shows them."
  assert_line --regexp '^    \[✔\] ssh '
  assert_line --regexp '^    \[·\] docker '
}

@test "config edit: a tick of git saved leaves docker in the file and out of the copy, git in both" {
  local d="$TEST_TEMP/edit9b"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\ndocker\n' > .cleat
  _box_scope=""
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_picker_text "$d/.cleat" project "$d" <<< $'git\ndone' > "$TEST_TEMP/out"
  run _cfg_plain < "$TEST_TEMP/out"
  assert_output --partial "Saved to"
  run _read_caps_from_file "$d/.cleat"
  assert_output "$(printf 'ssh\ndocker\ngit')"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ngit\nssh')"
  run _cfg_pending "$d"
  assert_success
}

@test "config edit: a tick of docker by the user in the editor approves it" {
  local d="$TEST_TEMP/edit9c"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\ndocker\n' > .cleat
  _box_scope=""
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  run _config_editor_save "$d/.cleat" project "$d" "docker,ssh" default all 0 0 "" "" ""
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\ndocker\nssh')"
  run _read_caps_from_file "$d/.cleat"
  assert_output "$(printf 'ssh\ndocker')"
  run _cfg_pending "$d"
  assert_failure
}

@test "config edit: a save of the editor with nothing turned writes nothing" {
  local d="$TEST_TEMP/edit9d" before
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n[resources]\nmemory = 2g\n' > .cleat
  approve_cleat "$d"
  printf '# the box\n[caps]\nssh\ndocker\n[resources]\nmemory = 2g\ncpus = 9\n' > .cleat
  before="$(cat .cleat)"
  _box_scope=""
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  _config_ticked
  run _config_editor_save "$d/.cleat" project "$d" "$_CFG_T" "${_CFG_MEM[_CFG_MI]}" "${_CFG_CPU[_CFG_CI]}" 0 0 "" "" ""
  assert_success
  assert_output --partial "Nothing changed"
  refute_output --partial "Saved to"
  run cat "$d/.cleat"
  assert_output "$before"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[resources]\nmemory = 2g')"
}

@test "config edit: --disable docker takes docker out of the copy when the box already took it out of the file" {
  local d="$TEST_TEMP/edit10"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n' > .cleat
  run cmd_config --project --disable docker
  assert_success
  assert_output --partial "docker disabled"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh')"
}

# Y1 of the lead's rulings (M1 of the third check): the section of the copy
# an edit lands in is chosen from the copy. The box took box main's own
# section out of the file. The edit of the file goes where the file has it,
# the edit of the copy where the copy governs the box.
@test "config edit: --project --disable docker warns from the copy that main declares its own section" {
  local d="$TEST_TEMP/edit11"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n[box.main.caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  run cmd_config --project --disable docker
  assert_success
  assert_output --partial "declares"
  assert_output --partial "[box.main.caps]"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[box.main.caps]\ndocker\nssh')"
  run cat "$d/.cleat"
  assert_output "$(printf '[caps]\nssh')"
}

@test "config edit: main --disable docker takes docker out of the section of the copy that governs main" {
  local d="$TEST_TEMP/edit12"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n[box.main.caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n' > .cleat
  run cmd_config main --disable docker
  assert_success
  assert_output --partial "docker disabled"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh')"
  run _read_caps_from_file "$(_project_caps_file "$d")" main
  assert_output "ssh"
  run cat "$d/.cleat"
  assert_output "$(printf '[caps]\nssh')"
}

@test "config edit: main --memory lands in the copy's box section the box took out of the file" {
  local d="$TEST_TEMP/edit13"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n[box.main.resources]\nmemory = 2g\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n' > .cleat
  run cmd_config main --memory 4g
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[box.main.resources]\nmemory = 4g')"
  run cat "$d/.cleat"
  assert_output "$(printf '[caps]\nssh\n[resources]\nmemory = 4g')"
}

# Y1 in the editor's save (the major of the check c2a): the section of the
# copy a save of box main lands in is chosen from the copy, as in cmd_config.
@test "config edit: the editor's save of box main unticks docker in the copy's box section the box took out of the file" {
  local d="$TEST_TEMP/edit14"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n[box.main.caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n' > .cleat
  _box_scope=main
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  run _config_editor_save "$d/.cleat" project "$d" "ssh" default all 0 0 "" main
  assert_success
  assert_output --partial "(box main)"
  run _read_caps_from_file "$(_project_caps_file "$d")" main
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh')"
  run cat "$d/.cleat"
  assert_output "$(printf '[caps]\nssh')"
}

@test "config edit: the editor's save of box main turns memory in the copy's box section the box took out of the file" {
  local d="$TEST_TEMP/edit15"
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\nssh\n[box.main.resources]\nmemory = 2g\n' > .cleat
  approve_cleat "$d"
  printf '[caps]\nssh\n' > .cleat
  _box_scope=main
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  run _config_editor_save "$d/.cleat" project "$d" "ssh" 4g all 0 0 "" main
  assert_success
  run _edit_copy "$d"
  assert_output "$(printf '[caps]\nssh\n[box.main.resources]\nmemory = 4g')"
  run cat "$d/.cleat"
  assert_output "$(printf '[caps]\nssh\n[resources]\nmemory = 4g')"
}

# ── An edit that did not reach the approved copy says so (Y12) ─────────────
# What can be known before a write (another cleat runs the upgrade, the store
# is within a box's reach or cannot be written) is judged before the first
# write: one line, nothing written, status 1. A failure after the write of
# the file says that the file holds the change and the copy does not, with
# status 1 and no line of success.

# The lock of a running upgrade held by another cleat, the old trust file
# still there.
_y12_busy() {                            # <project>
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  printf '%s\tmain\tx\n' "$1" > "$CLEAT_TRUST_FILE"
  declare -F _y12_real_take >/dev/null || eval "_y12_real_take() $(declare -f _open_lock_take | sed 1d)"
  _open_lock_take() { case "$1" in */.migrate.lock) return 1 ;; esac; _y12_real_take "$@"; }
}

_Y12_MISSED="The change is in .cleat, not in the approved copy. Review it: cleat trust"

@test "config edit: during a running upgrade --disable, --enable and --memory write nothing and end with status 1" {
  local d="$TEST_TEMP/y12a" before copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  _y12_busy "$d"
  before="$(cat .cleat)"
  copy="$(_edit_copy "$d")"
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "Another cleat is moving approvals to the new store. Try again in a moment."
  refute_output --partial "disabled"
  run cat "$d/.cleat"
  assert_output "$before"
  run _edit_copy "$d"
  assert_output "$copy"
  run cmd_config --project --enable git
  assert_failure 1
  refute_output --partial "enabled"
  run cat "$d/.cleat"
  assert_output "$before"
  run cmd_config --project --memory 4g
  assert_failure 1
  refute_output --partial "set to"
  run cat "$d/.cleat"
  assert_output "$before"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: with Cleat's config folder inside the project an edit writes nothing and ends with status 1" {
  local d="$TEST_TEMP/y12b" before
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  CLEAT_CONFIG_DIR="$d/xdg/cleat"
  mkdir -p "$CLEAT_CONFIG_DIR"
  before="$(cat .cleat)"
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "Cleat's config folder is inside"
  refute_output --partial "disabled"
  run cat "$d/.cleat"
  assert_output "$before"
  run find "$CLEAT_CONFIG_DIR" -name config
  assert_output ""
}

@test "config edit: with a store Cleat cannot write an edit writes nothing and ends with status 1" {
  [[ "$(id -u)" -ne 0 ]] || skip "a root user writes every folder"
  local d="$TEST_TEMP/y12c" before copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  before="$(cat .cleat)"
  copy="$(_edit_copy "$d")"
  chmod 0500 "$CLEAT_CONFIG_DIR/approved"
  run cmd_config --project --disable docker
  chmod 0700 "$CLEAT_CONFIG_DIR/approved"
  assert_failure 1
  assert_output --partial "Cleat cannot write its approvals in"
  assert_output --partial "Nothing changed."
  refute_output --partial "disabled"
  run cat "$d/.cleat"
  assert_output "$before"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: a stage that fails after the write says the copy does not hold the change for --disable, --enable and --memory" {
  local d="$TEST_TEMP/y12d" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  copy="$(_edit_copy "$d")"
  _cfg_stage() { return 1; }
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "disabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run cmd_config --project --enable git
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "enabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "$(printf 'ssh\ngit')"
  run cmd_config --project --memory 4g
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "set to"
  run _read_resource_from_file "$d/.cleat" memory
  assert_output "4g"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: a copy that cannot be put in canonical form says the copy does not hold the change" {
  local d="$TEST_TEMP/y12e" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  copy="$(_edit_copy "$d")"
  _cfg_canon() { return 1; }
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "disabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: the lock of the store held by another cleat says the copy does not hold the change" {
  local d="$TEST_TEMP/y12f" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  copy="$(_edit_copy "$d")"
  eval "_y12_take2() $(declare -f _open_lock_take | sed 1d)"
  _open_lock_take() { case "$1" in */approved/.lock.*) return 1 ;; esac; _y12_take2 "$@"; }
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "disabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: an upgrade that begins between the check and the end says the copy does not hold the change" {
  local d="$TEST_TEMP/y12g" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  copy="$(_edit_copy "$d")"
  _Y12_D="$d"
  eval "_y12_real_begin() $(declare -f _cfg_edit_begin | sed 1d)"
  _cfg_edit_begin() { _y12_real_begin "$@"; _y12_busy "$_Y12_D"; }
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "Try again"
  refute_output --partial "disabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: an edit whose notes have no folder says the copy does not hold the change" {
  local d="$TEST_TEMP/y12h" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  copy="$(_edit_copy "$d")"
  # The folder of the notes cannot be made, everything else can.
  mktemp() { case "$*" in *"/.edit."*) return 1 ;; esac; command mktemp "$@"; }
  run cmd_config --project --disable docker
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "disabled"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: the editor's save during a running upgrade writes nothing and ends with status 1, a save with no change is not refused" {
  local d="$TEST_TEMP/y12i" before copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  _y12_busy "$d"
  before="$(cat .cleat)"
  copy="$(_edit_copy "$d")"
  run _config_editor_save "$d/.cleat" project "$d" "ssh" default all 0 0 "" ""
  assert_failure 1
  assert_output --partial "Try again in a moment."
  refute_output --partial "Saved to"
  run cat "$d/.cleat"
  assert_output "$before"
  run _edit_copy "$d"
  assert_output "$copy"
  _config_load "$d/.cleat" project "$d"
  run _config_editor_save "$d/.cleat" project "$d" "docker,ssh" default all 0 0 "" ""
  assert_success
  assert_output --partial "Nothing changed."
  refute_output --partial "Try again"
}

@test "config edit: the editor's save whose stage fails says the copy does not hold the change and prints no Saved line" {
  local d="$TEST_TEMP/y12j" copy
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ndocker\nssh\n' > .cleat
  approve_cleat "$d"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _config_load "$d/.cleat" project "$d"
  copy="$(_edit_copy "$d")"
  _cfg_stage() { return 1; }
  run _config_editor_save "$d/.cleat" project "$d" "ssh" default all 0 0 "" ""
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "Saved to"
  run _read_caps_from_file "$d/.cleat"
  assert_output "ssh"
  run _edit_copy "$d"
  assert_output "$copy"
}

@test "config edit: the generate of a project .cleat says the copy does not hold it and the editor's save ends with status 1" {
  local d="$TEST_TEMP/y12k" e="$TEST_TEMP/y12k2"
  mkdir -p "$d" "$e"
  _config_vm_gb() { :; }
  _daemon_ncpu() { :; }
  _cfg_stage() { return 1; }
  run _config_generate_project "$d" "" "" git <<< "y"
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
  refute_output --partial "Wrote"
  refute_output --partial "Approved as written"
  run _read_caps_from_file "$d/.cleat"
  assert_output "git"
  run _cfg_has_copy "$d"
  assert_failure
  run _config_editor_save "$CLEAT_GLOBAL_CONFIG" global "$e" "git" default all 1 1 "" "" <<< "y"
  assert_failure 1
  assert_output --partial "$_Y12_MISSED"
}

@test "config edit: the generate of a project .cleat during a running upgrade writes nothing" {
  local d="$TEST_TEMP/y12l"
  mkdir -p "$d"
  _y12_busy "$d"
  run _config_generate_project "$d" "" "" git <<< "y"
  assert_failure 1
  assert_output --partial "Try again in a moment."
  refute_output --partial "Wrote"
  run test -e "$d/.cleat"
  assert_failure
}

# A2 of round T2's check: cleat config read a project's .cleat line by line
# in its readers before the writer met the door, up to 1 MiB, half a
# minute on bash 3.2. The verb takes one copy through the door at its top
# and every reader reads that copy. A file over a limit is refused there.
@test "config: a project's .cleat is read once through the door before any reader" {
  local d="$TEST_TEMP/a2-proj" i
  mkdir -p "$d"
  cd "$d"
  printf '[caps]\ngit\n[box.az.caps]\ngit\n[box.az.resources]\nmemory = 2g\n' > "$d/.cleat"
  eval "_a2_read_bounded() $(declare -f _read_bounded | tail -n +2)"
  _read_bounded() { printf '%s\n' "$1" >> "$TEST_TEMP/a2.reads"; _a2_read_bounded "$@"; }
  : > "$TEST_TEMP/a2.reads"
  run cmd_config az --enable ssh
  assert_success
  run cmd_config az --memory 4g
  assert_success
  run cmd_config --project --list
  assert_success
  # No reader was handed the file itself.
  run grep -c '/\.cleat$' "$TEST_TEMP/a2.reads"
  assert_output "0"
  run _read_caps_from_file "$d/.cleat" az
  assert_output "$(printf 'git\nssh')"
  # Over a limit: refused at the top, before any reader.
  { cat "$d/.cleat"; for i in $(seq 1 1000); do printf '# c\n'; done; } > "$d/.cleat.big"
  mv "$d/.cleat.big" "$d/.cleat"
  cp "$d/.cleat" "$TEST_TEMP/a2.before"
  : > "$TEST_TEMP/a2.reads"
  run cmd_config az --enable docker
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "it is larger than a project config may be."
  assert_output --partial "Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines."
  run cat "$TEST_TEMP/a2.reads"
  assert_output ""
  run cmp "$d/.cleat" "$TEST_TEMP/a2.before"
  assert_success
  # The copy the verb read is gone after it.
  run ls -A "$CLEAT_CONFIG_DIR"
  refute_output --partial ".snap."
  # --list reads what is in force: it says the two lines of a launch and
  # lists the approved copy, no refusal of an edit (W6 of round H).
  _cfg_migrate
  _cfg_dir "$d"
  mkdir -p "$_CFG_D"
  printf '[caps]\ngh\n' > "$_CFG_D/config"
  printf '%s\n' "$d" > "$_CFG_D/path"
  _cfg_folder_id "$d/." > "$_CFG_D/ino"
  run cmd_config --project --list
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ! .cleat is larger than a project config may be. It is not read."
  assert_output --partial "    Limits: 64 KB, 1000 lines, 2 KB a line, 32 box sections, 32 script lines."
  refute_output --partial "Refusing to edit"
  assert_output --regexp "\[✔\] gh"
  printf '[caps]\ngit\n\000\n' > "$d/.cleat"
  run cmd_config --project --list
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ! .cleat holds a NUL byte. It is not read."
  assert_output --partial "    A project config is plain text."
  refute_output --partial "Refusing to edit"
}

# Round F (F5): no caller hands an edit a whole list with the rm switch since
# the generate leaves it out. The edit's own rule still keeps it from the
# copy off a terminal, whoever puts it.
@test "edit end: a whole list with even-more-dangerous off a terminal leaves it out of the copy" {
  local d="$TEST_TEMP/urm-put"
  mkdir -p "$d"
  _is_interactive() { return 1; }
  _cfg_migrate
  _cfg_edit_ready "$d" "$d/.cleat"
  _cfg_edit_begin "$d" "$d/.cleat"
  printf '[caps]\ngit\neven-more-dangerous\n' > "$d/.cleat"
  _cfg_edit_note put caps "git,even-more-dangerous"
  run _cfg_edit_end "$d" "$d/.cleat"
  assert_success
  run _copy_caps_of "$d"
  assert_output "git"
}

# Round F (F4): cleat config --list ticks the rm switch of a project's copy
# only where the record of a person's yes holds it. Without the record it is
# not ticked and the line of what waits stands under the list.
@test "config --list: the rm switch of a copy without a person's record is not ticked and waits" {
  local d="$TEST_TEMP/f4list"
  mkdir -p "$d"
  cd "$d"
  _is_interactive() { return 0; }
  run cmd_config --project --enable git
  assert_success
  run cmd_config --project --enable even-more-dangerous
  assert_success
  _is_interactive() { return 1; }
  run cmd_config --list --project
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial "[✔] even-more-dangerous"
  refute_output --partial "changes you have not approved"
  _cfg_dir "$d"
  rm -f "$_CFG_D/person"
  run cmd_config --list --project
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial "[✔] git"
  assert_line --partial "[·] even-more-dangerous"
  assert_line "  .cleat has changes you have not approved. cleat trust shows them."
}

# X3 (b) of the closing round: the editor of a project's .cleat ticks the rm
# switch only where the record of a person's yes holds it, as --list does.
# Without the record the row is not ticked and the line of what waits
# stands among the lines above the rows, drawn and typed.
@test "config editor: the rm switch of a copy without a person's record is not ticked and waits" {
  local d="$TEST_TEMP/x3b" i on
  mkdir -p "$d"
  cd "$d"
  _is_interactive() { return 0; }
  run cmd_config --project --enable git
  assert_success
  run cmd_config --project --enable even-more-dangerous
  assert_success
  _is_interactive() { return 1; }
  _cfg_dir "$d"
  rm -f "$_CFG_D/person"
  _CFG_HV_OF=""
  _config_vm_gb() { printf '8'; }
  _config_load "$d/.cleat" project "$d"
  on=""
  i=0
  while [[ $i -lt ${#_CFG_CAP[@]} ]]; do
    on+="${_CFG_CAP[$i]}=${_CFG_ON[$i]} "
    i=$((i + 1))
  done
  run printf '%s' "$on"
  assert_output --partial "git=1 "
  assert_output --partial "even-more-dangerous=0 "
  run printf '%s\n' "${_CFG_CTX[@]}"
  assert_line ".cleat has changes you have not approved. cleat trust shows them."
  run _config_picker_text "$d/.cleat" project "$d" < /dev/null
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial ".cleat has changes you have not approved. cleat trust shows them."
  assert_line --partial "[✔] git"
  assert_line --partial "[·] even-more-dangerous"
}
