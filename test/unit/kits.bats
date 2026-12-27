#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Kits: curated per-box Claude pre-configurations (concept/34-kits.md).
#
# Covers: selection storage (host-side, keyed by cname), the overlay
# generation (user-first merge, agents copy, collisions, in-place rewrites,
# self-heal), the cmd_run mask mounts (:ro), the start/resume refresh, and
# the cmd_kit command surface (enable/off/show/list, the pre-kit rebuild
# offer, arg validation).
# ─────────────────────────────────────────────────────────────────────────────
load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  # Re-point every config-derived dir at the test temp (they were derived
  # from CLEAT_CONFIG_DIR at source time).
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  CLEAT_RUN_DIR="$CLEAT_CONFIG_DIR/run"
  CLEAT_KITS_DIR="$CLEAT_CONFIG_DIR/kits"
  CLEAT_BOXES_DIR="$CLEAT_CONFIG_DIR/boxes"
  CLEAT_PROJECTS_DIR="$CLEAT_CONFIG_DIR/projects"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  _first_run_tip_file="$CLEAT_CONFIG_DIR/.tip-shown"
  mkdir -p "$CLEAT_CONFIG_DIR"

  # Quiet the machinery unrelated to kits
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
  show_first_run_tip() { true; }

  mkdir -p "$TEST_TEMP/project"
  cd "$TEST_TEMP/project"
  CNAME="$(container_name_for "$TEST_TEMP/project")"
}

teardown() { _common_teardown; }

# ── Selection storage ────────────────────────────────────────────────────────

@test "kit: selection write/read roundtrip keyed by cname" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run _box_kit_read "$CNAME"
  assert_success
  assert_output "plan-big-execute-small"
}

@test "kit: selection remove clears the file" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _box_kit_remove "$CNAME"
  run _box_kit_read "$CNAME"
  assert_output ""
}

@test "kit: cmd_rm removes the kit selection even with no container" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_rm
  assert_success
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
}

@test "kit: cmd_rm removes the kit selection AND run-dir overlay when the container exists (F36)" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit/agents"
  : > "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  run cmd_rm
  assert_success
  run grep -q "^docker rm -f $CNAME" "$DOCKER_CALLS"
  assert_success
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
  [ ! -d "$CLEAT_RUN_DIR/$CNAME" ]
}

# ── Overlay generation: merge semantics ──────────────────────────────────────

@test "kit: merged CLAUDE.md keeps user content first, kit section appended" {
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run head -1 "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Cleat kit: plan-big-execute-small"
  assert_output --partial "plan-big / execute-small team"
}

@test "kit: fragment routes workflow stages through kit agents" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "agentType: 'scout' on"
  assert_output --partial "agentType: 'worker' on implementation stages"
  assert_output --partial "runs on the expensive session model"
}

@test "kit: fragment bans built-in agents and demands a loud kit failure" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "are the only subagents you dispatch"
  assert_output --partial "kit is broken instead of quietly working around it"
}

@test "kit: fragment dispatch trigger covers sizable single-file work" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "or a sizable"
  assert_output --partial "change within one file"
}

@test "kit: fragment keeps locating on scout even for judgment reads" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "have scout locate it, then read the located code yourself"
}

@test "kit: fragment separates errored dispatches from bad results" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "re-dispatch the same chunk unchanged"
  assert_output --partial "never absorb its work"
}

@test "kit: fragment demands premise verification before dispatching workers" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Plan from scout's findings, not from memory"
  assert_output --partial "verify it before you dispatch workers"
}

@test "kit: fragment teaches dispatch craft and chunk sizing" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "A dispatch names the files"
  assert_output --partial "Prefer fewer, larger chunks"
}

@test "kit: fragment dispatches workers sequentially, parallel is banned" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Never launch several workers in one"
  assert_output --partial "parallel dispatch has scrambled briefs and clobbered files"
  refute_output --partial "in parallel when independent"
}

@test "kit: worker agent is tool-pinned to executor tools" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output --partial "tools: Read, Edit, Write, Grep, Glob, Bash"
}

@test "kit: worker report opens with a status and keeps large diffs out" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output --partial "Open the report with a status"
  assert_output --partial "for a large change, per-file line ranges and one line per"
}

@test "kit: vanilla box keeps user content first and gets no kit marker" {
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  _generate_kit_overlay "$CNAME"
  run head -1 "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Cleat box notes"
  refute_output --partial "Cleat kit:"
}

@test "kit: missing host CLAUDE.md still yields a mask source with the box notes" {
  rm -f "$HOME/.claude/CLAUDE.md"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" ]
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "clipboard bridge forwarding"
  refute_output --partial "Cleat kit:"
}

@test "kit: box notes sit between user content and the kit section" {
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run head -1 "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  run awk '/Cleat box notes/{n=NR} /Cleat kit:/{k=NR} END{exit !(n && k && n < k)}' \
    "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_success
}

@test "kit: box notes forbid clipboard read-back verification" {
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Do NOT try to verify clipboard contents after copying"
  assert_output --partial "The copy succeeded if the command exits 0."
}

@test "kit: box notes heredoc stays byte-identical to the image's docker/CLAUDE.md" {
  run diff <(_box_notes_claude_md) "$PROJECT_ROOT/docker/CLAUDE.md"
  assert_success
}

@test "kit: agents dir merges user agents with kit-prefixed agents" {
  mkdir -p "$HOME/.claude/agents"
  echo "user agent body" > "$HOME/.claude/agents/my-agent.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/my-agent.md" ]
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md" ]
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-scout.md" ]
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output --partial "model: sonnet"
}

@test "kit: a same-FILENAME user agent wins over the kit's copy" {
  mkdir -p "$HOME/.claude/agents"
  echo "USER OWNS THIS NAME" > "$HOME/.claude/agents/kit-worker.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output "USER OWNS THIS NAME"
}

@test "kit: a user agent with the SAME NAME (different filename) suppresses the kit's agent" {
  # The realistic collision: a user's own scout.md declaring name: scout.
  # Claude dispatches by name, so two agents named 'scout' would be ambiguous
  # and could hand the read-only role to the user's writable agent. The kit's
  # scout must be skipped, leaving exactly one 'scout' (the user's).
  mkdir -p "$HOME/.claude/agents"
  printf -- '---\nname: scout\ntools: Read, Write, Edit\n---\nmine\n' > "$HOME/.claude/agents/my-scout.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  # the user's file is present, the kit's kit-scout.md is NOT (name collision)
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/my-scout.md" ]
  [ ! -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-scout.md" ]
  # exactly one agent declares name: scout (tr strips BSD wc's padding)
  run bash -c "grep -l '^name: scout' \"$CLEAT_RUN_DIR/$CNAME/kit/agents\"/*.md | wc -l | tr -d ' '"
  assert_output "1"
  # the kit's worker (no user collision) still lands
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md" ]
}

@test "kit: _agent_name reads the frontmatter name, not the filename" {
  local f="$TEST_TEMP/some-file.md"
  printf -- '---\nname: reviewer\nmodel: sonnet\n---\nbody\n' > "$f"
  run _agent_name "$f"
  assert_output "reviewer"
}

@test "kit: enable warns by AGENT NAME when a user agent shadows a kit agent" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  mkdir -p "$HOME/.claude/agents"
  printf -- '---\nname: worker\n---\nmine\n' > "$HOME/.claude/agents/my-worker.md"
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "already have an agent named"
  assert_output --partial "worker"
}

@test "kit: collision warning says the kit policy steers the user agent" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  mkdir -p "$HOME/.claude/agents"
  printf -- '---\nname: worker\n---\nmine\n' > "$HOME/.claude/agents/my-worker.md"
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "its model and tools apply, not the kit's"
}

@test "kit: unknown selection name degrades to vanilla instead of failing" {
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "no-such-kit"
  run _generate_kit_overlay "$CNAME"
  assert_success
  run head -1 "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  refute_output --partial "Cleat kit:"
}

@test "kit: regeneration rewrites in place (inodes stable for live binds)" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  local file_ino dir_ino file_ino2 dir_ino2
  file_ino="$(ls -i "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" | awk '{print $1}')"
  dir_ino="$(ls -di "$CLEAT_RUN_DIR/$CNAME/kit/agents" | awk '{print $1}')"
  _generate_kit_overlay "$CNAME"
  file_ino2="$(ls -i "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" | awk '{print $1}')"
  dir_ino2="$(ls -di "$CLEAT_RUN_DIR/$CNAME/kit/agents" | awk '{print $1}')"
  [ "$file_ino" = "$file_ino2" ]
  [ "$dir_ino" = "$dir_ino2" ]
}

@test "kit: switching kits off clears the kit content on regeneration" {
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  _box_kit_remove "$CNAME"
  _generate_kit_overlay "$CNAME"
  run head -1 "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  refute_output --partial "Cleat kit:"
  [ ! -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md" ]
}

@test "kit: generation self-heals a directory squatting on the CLAUDE.md path" {
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  run _generate_kit_overlay "$CNAME"
  assert_success
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" ]
}

# ── [kits] model overrides ───────────────────────────────────────────────────

@test "kit: default agent models are the sonnet alias" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output "model: sonnet"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-scout.md"
  assert_output "model: sonnet"
}

@test "kit: [kits] worker_model and scout_model override the emitted frontmatter" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[kits]
worker_model = claude-sonnet-5
scout_model = haiku
EOF
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output "model: claude-sonnet-5"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-scout.md"
  assert_output "model: haiku"
}

@test "kit: a non-token [kits] model value falls back to the default (frontmatter injection guard)" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[kits]
worker_model = sonnet; rm -rf /
scout_model = evil value
EOF
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md"
  assert_output "model: sonnet"
  run grep "^model:" "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-scout.md"
  assert_output "model: sonnet"
}

@test "kit: the confirm screen shows the effective (overridden) models" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[kits]
worker_model = haiku
EOF
  run cmd_kit plan-big-execute-small <<< "n"
  assert_success
  assert_output --partial "worker (model: haiku)"
  assert_output --partial "your session's model"
}

@test "kit: confirm screen scopes the scout read-only claim to contract" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit plan-big-execute-small <<< "n"
  assert_success
  assert_output --partial "read-only by contract"
}

@test "kit: kit show reflects the overridden models" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[kits]
scout_model = claude-haiku-4-5-20251001
EOF
  run cmd_kit show plan-big-execute-small
  assert_success
  assert_output --partial "model: claude-haiku-4-5-20251001"
}

# ── cmd_run: mask mounts ─────────────────────────────────────────────────────

@test "kit: cmd_run mounts every kit mask read-only" {
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$CNAME" "/kit/CLAUDE.md:/home/coder/.claude/CLAUDE.md:ro"
  assert_success
  run assert_docker_run_has "$CNAME" "/kit/agents:/home/coder/.claude/agents:ro"
  assert_success
  run assert_docker_run_has "$CNAME" "/kit/commands:/home/coder/.claude/commands:ro"
  assert_success
  run assert_docker_run_has "$CNAME" "/kit/skills:/home/coder/.claude/skills:ro"
  assert_success
  run assert_docker_run_has "$CNAME" ":/home/coder/.claude/plugins:ro"
  assert_success
}

@test "containment: every instruction surface at the ~/.claude root is mounted read-only" {
  # The third channel. `-v "${HOME}/.claude:/home/coder/.claude"` is read-write
  # and only named LEAVES are masked, so any root path Claude Code starts
  # reading becomes a hole with no change on Cleat's side. These are the paths
  # its own sandbox denies, and each is absent on a live box, which is exactly
  # what made them creatable.
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local _p
  for _p in $_CLAUDE_INSTR_DIRS $_CLAUDE_INSTR_FILES; do
    run assert_docker_run_has "$CNAME" "/home/coder/.claude/${_p}:ro"
    assert_success
  done
}

@test "containment: a surface the box does not read stays an EMPTY overlay, never the host's content" {
  # routines/ is on Claude Code's own deny list and no user-level read of it was
  # found. Passing its content through would be inventing behaviour, and an
  # empty mask turns a future vendor read into a missing feature the user
  # reports rather than a host write primitive.
  mkdir -p "$HOME/.claude/routines"
  echo "HOST ROUTINE" > "$HOME/.claude/routines/nightly.md"
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$CNAME" "${CNAME}/home/instr/routines:/home/coder/.claude/routines:ro"
  assert_success
  [ -d "$CLEAT_RUN_DIR/$CNAME/home/instr/routines" ] || { echo "the overlay directory was never generated"; return 1; }
  [ -z "$(ls -A "$CLEAT_RUN_DIR/$CNAME/home/instr/routines" 2>/dev/null)" ] || { echo "the mask overlay is not empty"; return 1; }
}

@test "instruction masks: a host edit reaches the overlay in place, never by replacing the mount source" {
  # The overlay is a bind source. A running container keeps the ORIGINAL inode,
  # so a regeneration that replaced the directory or the file would leave the box
  # reading the old copy until a recreate. The test holds the dir as its cwd and
  # the file through a hard link, which keep the original inode exactly the way a
  # bind mount does. A rule the user deletes must disappear too.
  mkdir -p "$HOME/.claude/rules"
  echo "v1" > "$HOME/.claude/rules/style.md"
  echo "gone soon" > "$HOME/.claude/rules/old.md"
  printf '{"bindings":[]}\n' > "$HOME/.claude/keybindings.json"
  _generate_instr_overlay "$CNAME"
  local o="$CLEAT_RUN_DIR/$CNAME/home/instr"
  ln "$o/keybindings.json" "$TEST_TEMP/kb-held"

  echo "v2" > "$HOME/.claude/rules/style.md"
  rm -f "$HOME/.claude/rules/old.md"
  printf '{"bindings":[{"context":"Chat","bindings":{}}]}\n' > "$HOME/.claude/keybindings.json"
  cd "$o/rules"
  _generate_instr_overlay "$CNAME"
  run cat ./style.md
  cd "$TEST_TEMP/project"
  assert_output "v2"
  [ ! -e "$o/rules/old.md" ] || { echo "a rule deleted on the host survived in the overlay"; return 1; }
  cmp "$HOME/.claude/keybindings.json" "$TEST_TEMP/kb-held"
}

@test "instruction masks: cmd_start refreshes the copies" {
  mkdir -p "$HOME/.claude/workflows"
  echo "steps" > "$HOME/.claude/workflows/release.md"
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  run cmd_start
  assert_success
  cmp "$HOME/.claude/workflows/release.md" "$CLEAT_RUN_DIR/$CNAME/home/instr/workflows/release.md"
}

@test "instruction masks: cmd_resume refreshes the copies too" {
  mkdir -p "$HOME/.claude/themes"
  echo '{"name":"dusk"}' > "$HOME/.claude/themes/dusk.json"
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  run cmd_resume
  assert_success
  cmp "$HOME/.claude/themes/dusk.json" "$CLEAT_RUN_DIR/$CNAME/home/instr/themes/dusk.json"
}

@test "instruction masks: the copy follows no symlink at any depth and keeps only files and dirs" {
  # Every released box could write these surfaces on the host, so a planted
  # `rules/x.md -> ~/.ssh/id_rsa` may already exist. Following it would load the
  # key into the next box as a user rule. The top-level entry is not followed
  # either, unlike commands/ and skills/.
  mkdir -p "$TEST_TEMP/outside/dir" "$HOME/.claude/rules/sub" "$TEST_TEMP/dotfiles/themes"
  echo "PRIVATE KEY BYTES" > "$TEST_TEMP/outside/id_rsa"
  echo "PRIVATE KEY BYTES" > "$TEST_TEMP/outside/dir/inner"
  echo "PRIVATE KEY BYTES" > "$TEST_TEMP/dotfiles/themes/t.json"
  echo "PRIVATE KEY BYTES" > "$TEST_TEMP/dotfiles/kb.json"
  echo "a real rule" > "$HOME/.claude/rules/real.md"
  ln -s "$TEST_TEMP/outside/id_rsa" "$HOME/.claude/rules/key.md"
  ln -s "$TEST_TEMP/outside/dir" "$HOME/.claude/rules/sub/linked"
  mkfifo "$HOME/.claude/rules/pipe"
  ln -s "$TEST_TEMP/dotfiles/themes" "$HOME/.claude/themes"
  ln -s "$TEST_TEMP/dotfiles/kb.json" "$HOME/.claude/keybindings.json"
  _generate_instr_overlay "$CNAME"
  local o="$CLEAT_RUN_DIR/$CNAME/home/instr"
  run cat "$o/rules/real.md"
  assert_output "a real rule"
  run grep -rl "PRIVATE KEY" "$o"
  assert_failure
  run find "$o" ! -type d ! -type f
  assert_output ""
  [ -z "$(ls -A "$o/themes")" ] || { echo "a symlinked themes dir was followed"; return 1; }
  run cat "$o/keybindings.json"
  assert_output '{"bindings":[]}'
}

@test "containment: the host targets are created inert, and an existing one is never replaced" {
  # VirtioFS refuses a nested mount whose target is missing inside the parent
  # bind source, so every mask target has to exist on the host first. The
  # placeholder is the one each file's reader takes as "nothing configured",
  # because the reader that would choke on a wrong one is the user's OWN Claude
  # Code: keybindings.json needs a bindings array, the rest take `{}`.
  printf '{"mine":true}\n' > "$HOME/.claude/launch.json"
  _ensure_kit_mask_targets
  [ -d "$HOME/.claude/rules" ] || { echo "a directory target was not created"; return 1; }
  run cat "$HOME/.claude/keybindings.json"
  assert_output '{"bindings":[]}'
  run cat "$HOME/.claude/daemon.json"
  assert_output "{}"
  run cat "$HOME/.claude/launch.json"
  assert_output --partial '"mine":true'
}

@test "containment: an earlier build's bare {} keybindings placeholder is repaired, a user's file is kept" {
  printf '{}\n' > "$HOME/.claude/keybindings.json"
  _ensure_kit_mask_targets
  run cat "$HOME/.claude/keybindings.json"
  assert_output '{"bindings":[]}'
  printf '{ "bindings": [] , "x": 1 }\n' > "$HOME/.claude/keybindings.json"
  _ensure_kit_mask_targets
  run cat "$HOME/.claude/keybindings.json"
  assert_output '{ "bindings": [] , "x": 1 }'
}

@test "containment: a per-box state dir is never group or other writable, even under umask 002" {
  pin_box_linux
  # Claude Code refuses a seed-admin dir with group or other write, on the host
  # and in the box alike. A umask of 002 is the default on many Linux hosts.
  umask 002
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local p mode
  for p in "$HOME/.claude/seed-admin" "$CLEAT_RUN_DIR/$CNAME/home/seed-admin"; do
    [ -d "$p" ] || { echo "missing: $p"; return 1; }
    mode="$(ls -ld "$p" | cut -c1-10)"
    [ "${mode:5:1}" = "-" ] && [ "${mode:8:1}" = "-" ] || { echo "$p is $mode"; return 1; }
  done
}

@test "containment: a directory where an instruction-surface file belongs is refused" {
  mkdir -p "$HOME/.claude/keybindings.json"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "keybindings.json is a directory"
  [ -d "$HOME/.claude/keybindings.json" ]
}

@test "containment: a broken symlink at an instruction-surface target is refused and kept" {
  ln -s "$HOME/no-such-dotfile" "$HOME/.claude/loop.md"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "loop.md is a broken symlink"
  [ -L "$HOME/.claude/loop.md" ]
}

@test "containment: a regular file where a per-box state dir belongs is refused" {
  : > "$HOME/.claude/session-env"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "session-env is not a directory"
}

@test "containment: .config.json is never a mask target" {
  # Masking creates an overlay whose target must exist on the HOST, and a
  # ~/.claude/.config.json that exists is the file the host's Claude Code loads
  # INSTEAD of the user's real global config.
  _ensure_kit_mask_targets
  [ ! -e "$HOME/.claude/.config.json" ] || { echo "cleat created ~/.claude/.config.json, which hijacks the user's global config"; return 1; }
}

# A start gave the mask of CLAUDE.md its target by a touch, which set the time
# of change of the user's own file to now at every create and every start. An
# editor or a backup tool reads that as a change of theirs. The times are read
# by the -nt test of the shell against a file made before the start, no flag
# of stat.
@test "regression vNEXT: a start leaves the time of change of the user's own CLAUDE.md alone" {
  printf 'mine\n' > "$HOME/.claude/CLAUDE.md"
  touch -t 202001010000 "$HOME/.claude/CLAUDE.md"
  touch -t 202101010000 "$TEST_TEMP/made-before"
  mock_docker_images "cleat"
  mock_docker_ps_a "$CNAME"
  # A stopped box: the start gives every mask its target first.
  container_exists() { return 0; }
  is_running() { return 1; }
  _settings_overlay_intact() { return 0; }
  _container_bind_sources_present() { return 0; }
  _history_bind_in_session_dir() { return 1; }
  _container_has_kit_mounts() { return 0; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  run cmd_start
  assert_success
  run test "$HOME/.claude/CLAUDE.md" -nt "$TEST_TEMP/made-before"
  assert_failure
  run cat "$HOME/.claude/CLAUDE.md"
  assert_output "mine"
}

@test "regression vNEXT: a CLAUDE.md that is a link of the user's is left, a missing one is made" {
  printf 'dotfiles\n' > "$TEST_TEMP/dotfile-claude.md"
  touch -t 202001010000 "$TEST_TEMP/dotfile-claude.md"
  touch -t 202101010000 "$TEST_TEMP/made-before"
  ln -s "$TEST_TEMP/dotfile-claude.md" "$HOME/.claude/CLAUDE.md"
  run _ensure_kit_mask_targets
  assert_success
  run test "$TEST_TEMP/dotfile-claude.md" -nt "$TEST_TEMP/made-before"
  assert_failure
  run test -L "$HOME/.claude/CLAUDE.md"
  assert_success
  rm -f "$HOME/.claude/CLAUDE.md"
  run _ensure_kit_mask_targets
  assert_success
  run test -f "$HOME/.claude/CLAUDE.md"
  assert_success
  run test -L "$HOME/.claude/CLAUDE.md"
  assert_failure
}

# ── ~/.claude/.config.json: the host global config no mount can protect ─────
#
# Claude Code loads that file INSTEAD of ~/.claude.json when it exists and starts
# every MCP server in it. A mount cannot close it (its host target would be the
# very file that hijacks the config), so until the box-private ~/.claude lands
# Cleat says so. Visibility, not a boundary.

@test "host global config: cmd_start names a ~/.claude/.config.json that exists" {
  printf '{"mcpServers":{"x":{"command":"true"}}}\n' > "$HOME/.claude/.config.json"
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  _maybe_note_missing_kit_masks() { true; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  run cmd_start
  assert_success
  assert_output --partial "~/.claude/.config.json"
  assert_output --partial "starts every MCP server it lists"
}

@test "host global config: nothing is said when the file is absent" {
  run _maybe_note_host_global_config
  assert_success
  assert_output ""
}

@test "host global config: a file that appears during a session is reported when it ends" {
  # Neither Cleat nor Claude Code creates this file, so one that was not there
  # when the session began is the unambiguous signal, and the end of the session
  # is the last moment before the user is back at a shell running claude.
  _host_open_cmd() { echo ""; }
  _wait_for_coder_remap() { true; }
  docker() {
    case " $* " in
      *" exec "*" runuser "*) printf '{"mcpServers":{}}\n' > "$HOME/.claude/.config.json" ;;
    esac
    command docker "$@"
  }
  run exec_claude "$CNAME" --dangerously-skip-permissions
  assert_output --partial "appeared during this session"
}

@test "host global config: a file already there when the session began is not reported as new" {
  printf '{}\n' > "$HOME/.claude/.config.json"
  _host_open_cmd() { echo ""; }
  _wait_for_coder_remap() { true; }
  run exec_claude "$CNAME" --dangerously-skip-permissions
  # The session really reached its end, where the check runs.
  assert_output --partial "Session ended"
  refute_output --partial "appeared during this session"
}

@test "kit: the commands mask is USER-level only; project commands stay writable via /workspace" {
  # A user-level ~/.claude/commands is masked :ro. A PROJECT command
  # (<project>/.claude/commands) must NOT be masked: it rides the /workspace
  # bind mount read-write, is version-controlled, and is the intended escape
  # hatch for authoring commands inside a box. Guard that cmd_run masks the
  # HOME path but never mounts anything :ro over /workspace/.claude/commands.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project/.claude/commands"
  echo "ship it" > "$TEST_TEMP/project/.claude/commands/deploy.md"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  # the project is bind-mounted whole, so /workspace carries .claude/commands
  run assert_docker_run_has "$CNAME" "$TEST_TEMP/project:/workspace"
  assert_success
  # and cleat never masks the project-level commands path (only the user-level one)
  run assert_docker_run_lacks "$CNAME" "/workspace/.claude/commands"
  assert_success
}

@test "kit: cmd_run generates the overlay and pre-creates the host targets" {
  pin_box_linux
  mock_docker_images "cleat"
  rm -f "$HOME/.claude/CLAUDE.md"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" ]
  [ -d "$CLEAT_RUN_DIR/$CNAME/kit/agents" ]
  [ -d "$CLEAT_RUN_DIR/$CNAME/kit/commands" ]
  [ -d "$CLEAT_RUN_DIR/$CNAME/kit/skills" ]
  # VirtioFS nested-mount prerequisite: targets exist in the base mount source
  [ -f "$HOME/.claude/CLAUDE.md" ]
  [ -d "$HOME/.claude/agents" ]
  [ -d "$HOME/.claude/commands" ]
  [ -d "$HOME/.claude/skills" ]
  [ -d "$HOME/.claude/plugins" ]
}

@test "kit: overlay pass-through-copies the user's slash commands (read-only mask seed)" {
  mkdir -p "$HOME/.claude/commands/frontend"
  echo "deploy the app" > "$HOME/.claude/commands/deploy.md"
  echo "make a component" > "$HOME/.claude/commands/frontend/component.md"
  _generate_kit_overlay "$CNAME"
  # top-level and namespaced (subdir) commands both survive
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/commands/deploy.md"
  assert_output "deploy the app"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/commands/frontend/component.md" ]
}

@test "kit: commands overlay is an empty dir when the user has no commands" {
  rm -rf "$HOME/.claude/commands"
  _generate_kit_overlay "$CNAME"
  [ -d "$CLEAT_RUN_DIR/$CNAME/kit/commands" ]
  run bash -c "ls -A \"$CLEAT_RUN_DIR/$CNAME/kit/commands\""
  assert_output ""
}

@test "kit: commands regen drops a command the user deleted (in-place refresh)" {
  mkdir -p "$HOME/.claude/commands"
  echo "old" > "$HOME/.claude/commands/gone.md"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/commands/gone.md" ]
  rm -f "$HOME/.claude/commands/gone.md"
  _generate_kit_overlay "$CNAME"
  [ ! -f "$CLEAT_RUN_DIR/$CNAME/kit/commands/gone.md" ]
}

# ── skills overlay (concept/34 Follow-up 12) ─────────────────────────────────

@test "kit: skills overlay pass-through-copies the user's skills" {
  mkdir -p "$HOME/.claude/skills/my-tool/references"
  echo "the skill" > "$HOME/.claude/skills/my-tool/SKILL.md"
  echo "deep ref" > "$HOME/.claude/skills/my-tool/references/deep.md"
  _generate_kit_overlay "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/skills/my-tool/SKILL.md"
  assert_output "the skill"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/skills/my-tool/references/deep.md"
  assert_output "deep ref"
}

@test "kit: skills overlay is an empty dir when the user has no skills" {
  rm -rf "$HOME/.claude/skills"
  _generate_kit_overlay "$CNAME"
  [ -d "$CLEAT_RUN_DIR/$CNAME/kit/skills" ]
  run bash -c "ls -A \"$CLEAT_RUN_DIR/$CNAME/kit/skills\""
  assert_output ""
}

@test "kit: skills regen drops a skill the user deleted" {
  mkdir -p "$HOME/.claude/skills/gone-tool"
  echo "x" > "$HOME/.claude/skills/gone-tool/SKILL.md"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/skills/gone-tool/SKILL.md" ]
  rm -rf "$HOME/.claude/skills/gone-tool"
  _generate_kit_overlay "$CNAME"
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/kit/skills/gone-tool" ]
}

@test "kit: skills pass-through dereferences a symlinked skill dir" {
  # dotfile-repo users symlink a whole skill dir; a copied link would point at
  # a host path that does not exist inside the box
  mkdir -p "$HOME/dotfiles/linked-tool" "$HOME/.claude/skills"
  echo "from dotfiles" > "$HOME/dotfiles/linked-tool/SKILL.md"
  ln -s "$HOME/dotfiles/linked-tool" "$HOME/.claude/skills/linked-tool"
  _generate_kit_overlay "$CNAME"
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/kit/skills/linked-tool" ]
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/skills/linked-tool/SKILL.md"
  assert_output "from dotfiles"
}

@test "kit: a symlink inside a skill is not dereferenced into the overlay" {
  # SECURITY. A blanket cp -RL would follow `myskill/keys -> ~/.ssh` and
  # materialize real host key bytes into the overlay the cage reads, which is
  # exactly what "Your keys never enter the cage" forbids.
  mkdir -p "$HOME/secretstore" "$HOME/.claude/skills/my-tool"
  echo "PRIVATE-KEY-MATERIAL" > "$HOME/secretstore/id_rsa"
  echo "s" > "$HOME/.claude/skills/my-tool/SKILL.md"
  ln -s "$HOME/secretstore" "$HOME/.claude/skills/my-tool/keys"
  _generate_kit_overlay "$CNAME"
  run bash -c "grep -rl PRIVATE-KEY-MATERIAL \"$CLEAT_RUN_DIR/$CNAME/kit/skills\" 2>/dev/null || true"
  assert_output ""
}

@test "kit: a dangling symlink in the skills overlay is cleared on regen" {
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit/skills"
  ln -s "$TEST_TEMP/gone-target" "$CLEAT_RUN_DIR/$CNAME/kit/skills/stale"
  _generate_kit_overlay "$CNAME"
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/kit/skills/stale" ]
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/kit/skills/stale" ]
}

@test "kit: a read-only dir inside a skill does not abort the overlay regen" {
  # A skill can carry a 0500 subdirectory (unzip, git archive, marketplace
  # install). The top-level skill dir is safe because the overlay creates it
  # with mkdir, but `cp -R` recreates NESTED dirs with the source mode, so a
  # nested 0500 dir lands read-only in the overlay and the NEXT regen's
  # rm -rf dies EPERM. Under set -euo pipefail that kills the whole start.
  # Only the SECOND regeneration exposes it, so a single-regen test misses it.
  mkdir -p "$HOME/.claude/skills/my-tool/locked"
  echo "s" > "$HOME/.claude/skills/my-tool/SKILL.md"
  echo "inner" > "$HOME/.claude/skills/my-tool/locked/data.txt"
  chmod 500 "$HOME/.claude/skills/my-tool/locked"
  run _generate_kit_overlay "$CNAME"
  assert_success
  # the nested dir must be owner-writable in the overlay, or the next regen dies
  run bash -c "test -w \"$CLEAT_RUN_DIR/$CNAME/kit/skills/my-tool/locked\""
  assert_success
  chmod 700 "$HOME/.claude/skills/my-tool/locked"
  rm -rf "$HOME/.claude/skills/my-tool"
  run _generate_kit_overlay "$CNAME"
  assert_success
  run bash -c "ls -A \"$CLEAT_RUN_DIR/$CNAME/kit/skills\""
  assert_output ""
}

@test "kit: skills overlay copies dotfiles and hidden skill dirs" {
  mkdir -p "$HOME/.claude/skills/.hidden-skill"
  echo "hidden" > "$HOME/.claude/skills/.hidden-skill/SKILL.md"
  echo "" > "$HOME/.claude/skills/.gitkeep"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/skills/.hidden-skill/SKILL.md" ]
  [ -e "$CLEAT_RUN_DIR/$CNAME/kit/skills/.gitkeep" ]
}

@test "kit: hostile skill names survive the copy and the clear" {
  mkdir -p "$HOME/.claude/skills/with space" "$HOME/.claude/skills/quo'te" \
           "$HOME/.claude/skills/uni-café-日本" "$HOME/.claude/skills/glob star"
  for d in "with space" "quo'te" "uni-café-日本" "glob star"; do
    echo "x" > "$HOME/.claude/skills/$d/SKILL.md"
  done
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/skills/with space/SKILL.md" ]
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/skills/quo'te/SKILL.md" ]
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/skills/uni-café-日本/SKILL.md" ]
  rm -rf "$HOME/.claude/skills"
  _generate_kit_overlay "$CNAME"
  run bash -c "ls -A \"$CLEAT_RUN_DIR/$CNAME/kit/skills\""
  assert_output ""
}

@test "kit: a symlink at the skills overlay path itself is replaced, not followed" {
  # Without the -L half of the self-heal, the clear loop would delete files in
  # the link's TARGET directory instead of in the overlay.
  mkdir -p "$TEST_TEMP/victim" "$CLEAT_RUN_DIR/$CNAME/kit"
  echo "important" > "$TEST_TEMP/victim/important.txt"
  rm -rf "$CLEAT_RUN_DIR/$CNAME/kit/skills"
  ln -s "$TEST_TEMP/victim" "$CLEAT_RUN_DIR/$CNAME/kit/skills"
  _generate_kit_overlay "$CNAME"
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/kit/skills" ]
  [ -f "$TEST_TEMP/victim/important.txt" ]
}

@test "kit: the skills mask is USER-level only; project skills stay writable via /workspace" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project/.claude/skills/proj-tool"
  echo "project skill" > "$TEST_TEMP/project/.claude/skills/proj-tool/SKILL.md"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$CNAME" "$TEST_TEMP/project:/workspace"
  assert_success
  run assert_docker_run_lacks "$CNAME" "/workspace/.claude/skills"
  assert_success
}


@test "kit: commands pass-through dereferences symlinked commands" {
  # Dotfile-repo users symlink their commands; a copied symlink would point
  # at a host path that does not exist inside the box.
  mkdir -p "$HOME/.claude/commands" "$HOME/dotfiles"
  echo "real content" > "$HOME/dotfiles/deploy.md"
  ln -s "$HOME/dotfiles/deploy.md" "$HOME/.claude/commands/deploy.md"
  _generate_kit_overlay "$CNAME"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/commands/deploy.md" ]
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/kit/commands/deploy.md" ]
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/commands/deploy.md"
  assert_output "real content"
}

@test "kit: a dangling symlink in the commands overlay is cleared on regen" {
  # -e alone skips dangling symlinks in the clear loop, so a deleted host
  # command copied as a symlink would stay visible in the box forever.
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit/commands"
  ln -s "$TEST_TEMP/gone-target" "$CLEAT_RUN_DIR/$CNAME/kit/commands/stale.md"
  _generate_kit_overlay "$CNAME"
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/kit/commands/stale.md" ]
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/kit/commands/stale.md" ]
}

@test "kit: cmd_run bakes an enabled kit into the overlay" {
  mock_docker_images "cleat"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "Cleat kit: plan-big-execute-small"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md" ]
}

# ── start/resume refresh ─────────────────────────────────────────────────────

@test "kit: cmd_resume refreshes the kit overlay for a kitted box" {
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  echo "FRESH RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_resume
  assert_success
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "FRESH RULES"
  assert_output --partial "Cleat kit: plan-big-execute-small"
}

@test "kit: cmd_resume skips the refresh for a pre-kit box" {
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_resume
  assert_success
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" ]
}

@test "kit: cmd_start refreshes the kit overlay for a kitted box" {
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  echo "FRESH RULES" > "$HOME/.claude/CLAUDE.md"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_start
  assert_success
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "FRESH RULES"
  assert_output --partial "Cleat kit: plan-big-execute-small"
}

@test "kit: cmd_start skips the refresh for a pre-kit box" {
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_start
  assert_success
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" ]
}

@test "kit: _container_has_kit_mounts reads the inspected mount destinations" {
  mock_docker_inspect "/home/coder/.claude/CLAUDE.md"
  run _container_has_kit_mounts "$CNAME"
  assert_success
  mock_docker_inspect "/workspace"
  run _container_has_kit_mounts "$CNAME"
  assert_failure
}

@test "kit: a mount whose path only starts or ends with the kit overlay's is no kit mount" {
  # The overlay's path is looked for as one whole line of the mount list. A
  # compare that takes a part of a line for the line would take a box made
  # before kits for one that has the overlay and write into a mount that is
  # not there.
  mock_docker_inspect $'/home/coder/.claude/CLAUDE.md.d\n/mnt/home/coder/.claude/CLAUDE.md\n/workspace'
  run _container_has_kit_mounts "$CNAME"
  assert_failure
  mock_docker_inspect $'/home/coder/.claude/CLAUDE.md.d\n/home/coder/.claude/CLAUDE.md\n/workspace'
  run _container_has_kit_mounts "$CNAME"
  assert_success
}

# ── Pre-mask boxes: recreate note ────────────────────────────────────────────

# A list of mounts without one of its lines, or with another line in its place.
_kit_list_without() {                    # <list> <line> [<line in its place>]
  local line
  while IFS= read -r line; do
    if [ "$line" != "$2" ]; then
      printf '%s\n' "$line"
    elif [ -n "${3:-}" ]; then
      printf '%s\n' "$3"
    fi
  done <<< "$1"
}

@test "kit: a box missing the commands mask gets the recreate note" {
  container_exists() { return 0; }
  # Every OTHER mask is present, so this test isolates the commands entry. If
  # skills and plugins were also absent here, dropping commands from the
  # checked list would still fire the note and the mutation would go MISSED.
  mock_docker_inspect $'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/skills\n/home/coder/.claude/plugins'
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the read-only ~/.claude masks"
  assert_output --partial "cleat rm && cleat"
}

@test "kit: a fully masked box gets no recreate note" {
  # "Fully masked" grew: the instruction surfaces at the ~/.claude ROOT are
  # masked too now, and a box that has the kit masks but not those is still a
  # box that can create a file the host's own Claude Code reads as hooks. The
  # mount list is built from the same two constants the mounts are, so this
  # cannot drift from what a real box gets.
  container_exists() { return 0; }
  local dests="/home/coder/.claude/CLAUDE.md
/home/coder/.claude/agents
/home/coder/.claude/commands
/home/coder/.claude/skills
/home/coder/.claude/plugins"
  local _p
  for _p in $_CLAUDE_PRIVATE_DIRS $_CLAUDE_INSTR_DIRS $_CLAUDE_INSTR_FILES; do
    dests="$dests
/home/coder/.claude/$_p"
  done
  mock_docker_inspect "$dests"
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  refute_output --partial "predates"
}

@test "kit: a box missing the instruction-surface masks is told, without being forced" {
  # A mount change fires no config-drift prompt (the fingerprint does not cover
  # mounts) and must not bump _IMAGE_SPEC_VERSION, which means image CONTENT and
  # would cost every user their in-box apt state. The advisory is the only
  # signal an existing box gets, which is the deliberate trade: it tells, it
  # never forces.
  container_exists() { return 0; }
  local dests=$'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/commands\n/home/coder/.claude/skills\n/home/coder/.claude/plugins' _p
  for _p in $_CLAUDE_PRIVATE_DIRS; do
    dests="$dests
/home/coder/.claude/$_p"
  done
  mock_docker_inspect "$dests"
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the ~/.claude instruction-surface masks"
}

@test "kit: a box missing the per-box session-env, daemon and seed-admin dirs is told" {
  # A box created before these joined _CLAUDE_PRIVATE_DIRS still writes the
  # host's session-env and daemon dirs, which the host's own Claude Code runs
  # content from. Bind mounts are baked at create, so the note is the only
  # signal it gets. Every OTHER mount is present, so only the new dirs can fire.
  container_exists() { return 0; }
  local dests=$'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/commands\n/home/coder/.claude/skills\n/home/coder/.claude/plugins' _p
  for _p in $_CLAUDE_PRIVATE_DIRS $_CLAUDE_INSTR_DIRS $_CLAUDE_INSTR_FILES; do
    case "$_p" in session-env|daemon|seed-admin) continue ;; esac
    dests="$dests
/home/coder/.claude/$_p"
  done
  mock_docker_inspect "$dests"
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the per-box ~/.claude state directories"
  assert_output --partial "cleat rm && cleat"
}

@test "kit: a box that lacks a mask is told though a longer path of its mounts starts or ends with that mask's" {
  # Each of the three loops of the note looks for a whole line. The product's
  # own names collide: the per-box directory daemon is the start of the
  # instruction file daemon.json and the instruction directory local is the
  # start of local-settings. A compare that takes a part of a line for the line
  # told such a box nothing. One box a loop, each with every other mount and
  # one more that ends with the missing mask's path (/mnt/home/coder/...), so
  # a compare that takes the end of a line for the line is told apart too.
  container_exists() { return 0; }
  local all=$'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/commands\n/home/coder/.claude/skills\n/home/coder/.claude/plugins' _p
  for _p in $_CLAUDE_PRIVATE_DIRS $_CLAUDE_INSTR_DIRS $_CLAUDE_INSTR_FILES; do
    all="$all"$'\n'"/home/coder/.claude/$_p"
  done
  # The agents mask is missing and a mount agents-old stands in the list.
  run _kit_list_without "$all" /home/coder/.claude/agents /home/coder/.claude/agents-old
  mock_docker_inspect "$output"$'\n'/mnt/home/coder/.claude/agents
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the read-only ~/.claude masks"
  # The per-box directory daemon is missing, the mask of daemon.json is there.
  run _kit_list_without "$all" /home/coder/.claude/daemon
  mock_docker_inspect "$output"$'\n'/mnt/home/coder/.claude/daemon
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the per-box ~/.claude state directories"
  # The instruction directory local is missing, local-settings is there.
  run _kit_list_without "$all" /home/coder/.claude/local
  mock_docker_inspect "$output"$'\n'/mnt/home/coder/.claude/local
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the ~/.claude instruction-surface masks"
  # And the list the three were cut from brings no note.
  mock_docker_inspect "$all"
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  refute_output --partial "predates"
}

@test "kit: a box missing the skills mask gets the recreate note" {
  container_exists() { return 0; }
  mock_docker_inspect $'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/commands\n/home/coder/.claude/plugins'
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the read-only ~/.claude masks"
}

@test "kit: a box missing the plugins mask gets the recreate note" {
  container_exists() { return 0; }
  mock_docker_inspect $'/home/coder/.claude/CLAUDE.md\n/home/coder/.claude/agents\n/home/coder/.claude/commands\n/home/coder/.claude/skills'
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  assert_output --partial "predates the read-only ~/.claude masks"
}

@test "kit: no container, no recreate note" {
  container_exists() { return 1; }
  run _maybe_note_missing_kit_masks "$CNAME"
  assert_success
  refute_output --partial "predates"
}

@test "kit: cmd_start surfaces the recreate note for a pre-mask box" {
  mock_docker_images "cleat"
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  mock_docker_inspect "/workspace"
  _container_has_kit_mounts() { return 1; }
  _maybe_prompt_image_rebuild() { true; }
  _maybe_prompt_init_recreate() { true; }
  _maybe_prompt_claude_update() { true; }
  exec_claude() { true; }
  _print_summary_block() { true; }
  show_first_run_tip() { true; }
  run cmd_start
  assert_success
  assert_output --partial "predates the read-only ~/.claude masks"
}

# ── Mask targets on the host (VirtioFS pre-create) ───────────────────────────

@test "kit: create refuses a broken symlink at ~/.claude/commands with a clear remedy" {
  mkdir -p "$HOME/.claude"
  rm -rf "$HOME/.claude/commands"
  ln -s "$HOME/no-such-target" "$HOME/.claude/commands"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "broken symlink"
}

@test "kit: mask targets are created when absent and a healthy symlink passes" {
  mkdir -p "$HOME/.claude" "$HOME/real-commands"
  rm -rf "$HOME/.claude/commands"
  ln -s "$HOME/real-commands" "$HOME/.claude/commands"
  run _ensure_kit_mask_targets
  assert_success
  [ -f "$HOME/.claude/CLAUDE.md" ]
  [ -d "$HOME/.claude/agents" ]
  [ -d "$HOME/.claude/skills" ]
  [ -d "$HOME/.claude/plugins" ]
}

@test "kit: create refuses a broken symlink at ~/.claude/skills with a clear remedy" {
  mkdir -p "$HOME/.claude"
  rm -rf "$HOME/.claude/skills"
  ln -s "$HOME/no-such-target" "$HOME/.claude/skills"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "broken symlink"
  # never delete a user's symlink: it may point into a dotfiles repo that is
  # simply not checked out yet
  [ -L "$HOME/.claude/skills" ]
}

@test "kit: create refuses a regular file at ~/.claude/skills with a clear remedy" {
  mkdir -p "$HOME/.claude"
  rm -rf "$HOME/.claude/skills"
  touch "$HOME/.claude/skills"
  run _ensure_kit_mask_targets
  assert_failure
  assert_output --partial "is not a directory"
}

# ── cmd_kit: command surface ─────────────────────────────────────────────────

@test "kit: enable writes the selection after confirm" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "enabled for box"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
}

@test "kit: enable confirm screen credits the Anthropic pattern" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "Pattern from Anthropic's cookbook"
}

@test "kit: enable defaults to yes on empty confirm" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  # The end of input first, which is no Enter: it is a no and no kit is
  # written.
  run cmd_kit plan-big-execute-small < /dev/null
  assert_success
  assert_output --partial "    Enable? [Y/n] "
  assert_output --partial "Cancelled"
  run _box_kit_read "$CNAME"
  assert_output ""
  run cmd_kit plan-big-execute-small <<< ""
  assert_success
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
}

@test "kit: declining the confirm writes nothing" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit plan-big-execute-small <<< "n"
  assert_success
  assert_output --partial "Cancelled"
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
}

@test "kit: enable with a box positional targets that box's cname" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit plan-big-execute-small dev <<< "y"
  assert_success
  local dev_cname
  dev_cname="$(container_name_for "$TEST_TEMP/project" "dev")"
  run _box_kit_read "$dev_cname"
  assert_output "plan-big-execute-small"
}

@test "kit: enable rejects an invalid box name" {
  run cmd_kit plan-big-execute-small "BAD NAME"
  assert_failure
  assert_output --partial "Invalid box name"
}

@test "kit: unknown kit name errors and lists the library" {
  run cmd_kit bogus
  assert_failure
  assert_output --partial "Unknown kit"
  assert_output --partial "plan-big-execute-small"
}

@test "kit: enabling on a pre-kit box offers a rebuild and declining changes nothing" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  run cmd_kit plan-big-execute-small <<< "n"
  assert_success
  assert_output --partial "needs a rebuild"
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
}

@test "kit: accepting the pre-kit rebuild removes the container and enables" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
  run grep -q "^docker rm -f $CNAME" "$DOCKER_CALLS"
  assert_success
}

@test "kit: enable on a live-agent box notes it applies next session" {
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _box_has_live_agent() { return 0; }
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  assert_output --partial "applies from the next session"
  # The post-enable nudge names the mechanism for the named pairing: the kit
  # never touches the session model, /model inside the session does.
  assert_output --partial "pick Fable 5.2 with"
}

@test "kit: enable on an existing mounted box regenerates the overlay immediately (F34)" {
  # _kit_apply's in-place regen is the only refresh for cleat claude/shell
  # (no regen hook there), so it must actually rewrite the overlay now.
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _box_has_live_agent() { return 1; }
  echo "MY RULES" > "$HOME/.claude/CLAUDE.md"
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "MY RULES"
  assert_output --partial "Cleat kit: plan-big-execute-small"
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/agents/kit-worker.md" ]
}

@test "kit: off removes the selection and reports the kit" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_kit off
  assert_success
  assert_output --partial "disabled"
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
}

@test "kit: off with no selection is a friendly no-op" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit off
  assert_success
  assert_output --partial "No kit enabled"
}

@test "kit: show prints the kit's full contents" {
  run cmd_kit show plan-big-execute-small
  assert_success
  assert_output --partial "kit-worker.md"
  assert_output --partial "kit-scout.md"
  assert_output --partial "model: sonnet"
  assert_output --partial "planner"
}

@test "kit: kit show prints the cookbook reference" {
  run cmd_kit show plan-big-execute-small
  assert_success
  assert_output --partial "claude-cookbooks/blob/main/managed_agents/CMA_plan_big_execute_small.ipynb"
}

@test "kit: kit show prints the usage verification note" {
  run cmd_kit show plan-big-execute-small
  assert_success
  assert_output --partial "Verify it is routing"
  assert_output --partial "means delegation is not happening"
}

@test "kit: cmd_kit list shows the library and this project's selections" {
  _box_kit_write "$CNAME" "plan-big-execute-small"
  local dev_cname
  dev_cname="$(container_name_for "$TEST_TEMP/project" "dev")"
  _box_kit_write "$dev_cname" "plan-big-execute-small"
  run cmd_kit list
  assert_success
  assert_output --partial "Cleat kits"
  assert_output --partial "This project:"
  # A color code sits between the label and the kit name; assert separately.
  assert_output --partial "main:"
  assert_output --partial "dev:"
}

# ── Interactive picker (text mode; the TUI shares draw + apply helpers) ──────

@test "kit: bare cmd_kit on a non-TTY routes to the text picker" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_kit <<< "q"
  assert_success
  assert_output --partial "Cancelled"
  assert_output --partial "worker="
}

@test "kit: text picker enables a kit and saves a model override on done" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< $'plan-big-execute-small\nworker=haiku\ndone'
  assert_success
  assert_output --partial "enabled for box"
  # Each typed line is answered with what it set.
  assert_output --partial "selection: plan-big-execute-small"
  assert_output --partial "worker model: haiku"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
}

@test "kit: text picker done with no kit named keeps the kit the box has and saves the models" {
  # The choice starts as what the box has. A model typed and then done must
  # not read as none, which would turn the kit off.
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run _kit_picker_text <<< $'scout=haiku\ndone'
  assert_success
  refute_output --partial "disabled"
  assert_output --partial "enabled for box"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits scout_model
  assert_output "haiku"
}

@test "kit: text picker takes a line that ends in a carriage return, or starts with one, as the word it holds" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  # A line piped from a Windows tool ends in a carriage return, which the
  # shell's own read leaves on it where it takes spaces and tabs off: q is
  # q and no kit of that name is looked for.
  run _kit_picker_text <<< $'q  \r'
  assert_success
  assert_output --partial "Cancelled"
  refute_output --partial "Unknown kit"
  # In front of the word too.
  run _kit_picker_text <<< $'\r  q'
  assert_success
  assert_output --partial "Cancelled"
  refute_output --partial "Unknown kit"
  # A kit named that way is the kit.
  run _kit_picker_text <<< $'plan-big-execute-small\r\ndone\r'
  assert_success
  assert_output --partial "enabled for box"
}

@test "kit: text picker done on a kit for a box made before kits offers the rebuild and a no changes nothing" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  run _kit_picker_text <<< $'plan-big-execute-small\ndone\nn'
  assert_success
  assert_output --partial "needs a rebuild"
  assert_output --partial "Kept as is. Nothing changed."
  refute_output --partial "enabled for box"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
}

@test "kit: Enter alone at the offer to rebuild a box made before kits changes nothing, its default is no" {
  # A yes removes the box, so a person's Enter must keep it.
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  run _kit_picker_text <<< $'plan-big-execute-small\ndone\n'
  assert_success
  assert_output --partial "    Rebuild now? [y/N] "
  assert_output --partial "Kept as is. Nothing changed."
  refute_output --partial "enabled for box"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  run grep -c "^docker rm " "$DOCKER_CALLS"
  assert_output 0
}

@test "kit: text picker q cancels with nothing written" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< $'plan-big-execute-small\nworker=haiku\nq'
  assert_success
  assert_output --partial "Cancelled"
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output ""
}

@test "kit: text picker EOF cancels cleanly" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text < /dev/null
  assert_success
  assert_output --partial "Cancelled"
}

@test "kit: text picker rejects a non-token model value and does not save it" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< $'worker=evil value\ndone'
  assert_success
  assert_output --partial "Not a model token"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output ""
}

@test "kit: text picker warns on an unknown kit name" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< $'bogus\nq'
  assert_success
  assert_output --partial "Unknown kit"
}

@test "kit: text picker none disables an enabled kit on done" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run _kit_picker_text <<< $'none\ndone'
  assert_success
  assert_output --partial "selection: none"
  assert_output --partial "disabled"
  [ ! -f "$CLEAT_KITS_DIR/$CNAME" ]
}

@test "kit: text picker lists kit descriptions" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< "q"
  assert_success
  assert_output --partial "Flagship judgment"
  # In a window wider than the pane of the drawn screen a description is
  # folded at the pane's columns, not at the window's: it stands on the
  # seven lines it has there, from column 7.
  _kit_window 24 80
  run _kit_picker_text <<< "q"
  run _kit_plain <<< "$output"
  assert_line "      Run your session on Fable 5.2: it plans and reviews while"
  assert_line "      Adapted from Anthropic's coordinator-pattern cookbook."
  # The line about the models has no such cap. It is folded to the window.
  assert_line "  models: worker=sonnet scout=sonnet (global, all kitted boxes; planner = your"
  assert_line "  session's model)"
  # The models are the config's, each role its own.
  printf '[kits]\nworker_model = haiku\nscout_model = opus\n' > "$CLEAT_GLOBAL_CONFIG"
  run _kit_picker_text <<< "q"
  assert_output --partial "models: worker=haiku scout=opus (global"
}

@test "kit: text picker stands under the head of the drawn screen" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  run _kit_picker_text <<< "q"
  assert_success
  local out
  out="$(sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' <<< "$output")"
  run sed -n 1p <<< "$out"
  assert_output ""
  run sed -n 2p <<< "$out"
  assert_output "  Cleat kits (curated Claude pre-configurations)"
  run sed -n 3p <<< "$out"
  assert_output "  Box: main · other boxes: cleat kit <name> <box>"
  run sed -n 4p <<< "$out"
  assert_output ""
  # It starts from what the box has and what the config holds: nothing was
  # chosen on a drawn screen, so it names no selection of its own.
  refute_output --partial "selection:"
  # Under the head: a row for the kit with what it is on seven lines, the
  # row of none, the models, what to type and the prompt, with one blank
  # line between the parts. The filled dot is on what the box has. The
  # answer to q stands after the prompt, since a pipe echoes nothing.
  run sed -n 5p <<< "$out"
  assert_output "    ○ plan-big-execute-small"
  run sed -n '13,$p' <<< "$out"
  assert_output "    ● none (your own config, no kit)

  models: worker=sonnet scout=sonnet (global, all kitted boxes; planner = your
  session's model)

  Select: a kit name or \"none\"; worker=<model> / scout=<model>;
  \"done\" to save, \"q\" to cancel
  >   ▸ Cancelled."
  # With the kit on the dot is on the kit and the dot of none is empty.
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run _kit_picker_text <<< "q"
  run _kit_plain <<< "$output"
  assert_line "    ● plan-big-execute-small"
  assert_line "    ○ none (your own config, no kit)"
}

@test "kit: text picker reads the window itself, so a terminal the drawn screen never measured gets lines that fit it" {
  # A terminal that takes no escape sequence is refused before the screen
  # kit measures it. The typed form measures: at 44 columns the head is cut
  # and the lines under it are folded.
  mock_docker_ps ""
  mock_docker_ps_a ""
  eval "_term_rows() { echo 24; }; _term_cols() { echo 44; }"
  assert_equal "$_UI_COLS" 80
  run _kit_picker_text <<< "q"
  assert_success
  local out
  out="$(_kit_plain <<< "$output")"
  run sed -n 2p <<< "$out"
  assert_output "  Cleat kits (curated Claude pre-configur…"
  run sed -n 3p <<< "$out"
  assert_output "  Box: main · other boxes: cleat kit <na…"
  run sed -n 6p <<< "$out"
  assert_output "      Run your session on Fable 5.2: it"
  run printf '%s\n' "$out"
  assert_line "  models: worker=sonnet scout=sonnet"
  assert_line "  Select: a kit name or \"none\";"
}

@test "kit: every line of the typed form is cut or folded to a window of 30 columns, the answers to what is typed too" {
  # The typed form is what a window too narrow for the drawn screen gets.
  # Until 2026-11-21 three of its lines were printed as they are: the row of
  # a kit, the row of none (36 columns) and the line that names a chosen kit
  # (37). Under 37 columns the last two wrapped. The line a model is
  # answered with and the two warnings a wrong answer gets were as wide as
  # what was typed.
  mock_docker_ps ""
  mock_docker_ps_a ""
  ui_utf8
  eval "_term_rows() { echo 24; }; _term_cols() { echo 30; }"
  _is_tty() { return 0; }
  _term_size() { printf '24 30'; }
  run _kit_picker_text <<< $'plan-big-execute-small\nworker=a-model-name-that-is-long\nnone\nnope\nworker=a b\nq'
  assert_success
  # As a terminal shows it: an answer is typed after the prompt and ends its
  # row, so what is printed next starts a row of its own.
  _kit_plain <<< "$output" | sed 's/^\(  > \)*//' > "$TEST_TEMP/typed.txt"
  run cat "$TEST_TEMP/typed.txt"
  assert_line "    ○ plan-big-execute-small"
  assert_line "    ● none (your own confi…"
  assert_line "    selection: plan-big-exe…"
  assert_line "    worker model: a-model-n…"
  assert_line "    selection: none"
  assert_line "  ! Unknown kit: nope"
  assert_line "    plan-big-execute-small,"
  assert_line "  ! Not a model token"
  assert_line "    '_', '-'): a b"
  # No line passes the last column but one, each character a terminal may
  # draw wide counted as two.
  run bash -c 'sed "s/·/../g; s/…/~~/g; s/●/oo/g; s/○/oo/g; s/▸/x/g" "$1" | awk "{ if (length(\$0) > m) m = length(\$0) } END { print m + 0 }"' _ "$TEST_TEMP/typed.txt"
  assert [ "$output" -le 29 ]
  assert [ "$output" -ge 27 ]
  # The name of a kit fits a window of 30 columns to the column. Four
  # columns narrower its row is cut as well.
  eval "_term_cols() { echo 26; }"
  _term_size() { printf '24 26'; }
  run _kit_picker_text <<< "q"
  run _kit_plain <<< "$output"
  assert_line "    ○ plan-big-execute…"
  # A window that holds them shows each whole.
  eval "_term_cols() { echo 80; }"
  _term_size() { printf '24 80'; }
  run _kit_picker_text <<< $'plan-big-execute-small\nnope\nq'
  run _kit_plain <<< "$output"
  assert_line "    ● none (your own config, no kit)"
  assert_line --partial "    selection: plan-big-execute-small"
  assert_line --partial "  ! Unknown kit: nope (available: plan-big-execute-small, or \"none\")"
}

# ── The drawn screen (the kit screen on the screen kit) ─────────────────────
# cleat kit is a screen on the kit since 2026-11: a list of kits with none as
# its last row and, behind enter on a kit, the models of its agents in the
# list's place. Its frames are made of the kit's builders. These read their
# rows as text and their colours as bytes, with no terminal.

# A window of <rows> by <columns> in a UTF-8 locale: the kit counts
# characters, which bash does in the locale it runs in.
_kit_window() {
  ui_utf8
  eval "_term_rows() { echo $1; }; _term_cols() { echo $2; }"
  _ui_measure
  _ui_colours
}

_kit_plain() { sed $'s/\033\\[[0-9;?]*[A-Za-z]//g'; }

# The frame of the list with the cursor on <row>, as rows of text.
_kit_rows() {                            # [<row>]
  _KIT_CUR="${1:-0}"
  _kit_frame || return 1
  printf '%s\n' "$_UI_F" | _kit_plain
}

# The frame of the models with the cursor on <row>: 0 worker, 1 scout.
_kit_models_rows() {                     # [<row>]
  _KIT_MCUR="${1:-0}"
  _kit_models_frame || return 1
  printf '%s\n' "$_UI_F" | _kit_plain
}

# One line of the frame that was built last, with its bytes.
_kit_line() { printf '%s\n' "$_UI_F" | sed -n "${1}p"; }

# The widest row of what was written where a terminal draws the characters
# of ambiguous width two columns wide, a setting of Terminal.app and iTerm2:
# the middle dot, the ellipsis, both radio dots and the four arrows count two
# columns, every other glyph one.
_kit_widest_wide() {
  tr '\r' '\n' | _kit_plain \
    | sed 's/▸/>/g; s/✔/v/g; s/‹/</g; s/›/>/g; s/✖/x/g; s/⏎/E/g; s/·/../g; s/…/~~/g; s/↑/^^/g; s/↓/vv/g; s/←/<</g; s/→/>>/g; s/●/oo/g; s/○/oo/g' \
    | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }'
}

@test "kit screen: the list is its title, the Box line, a row for the kit and one for none, the pane and the key hints" {
  _kit_window 24 80
  _kit_load
  run _kit_rows 0
  assert_success
  local f="$output"
  run sed -n 1p <<< "$f"
  assert_output "  Cleat kits (curated Claude pre-configurations)"
  run sed -n 2p <<< "$f"
  assert_output "  Box: main · other boxes: cleat kit <name> <box>"
  run sed -n 3p <<< "$f"
  assert_output ""
  run sed -n 4p <<< "$f"
  assert_output "  ▸ ● plan-big-execute-small"
  run sed -n 5p <<< "$f"
  assert_output "    ○ none                    your own config, no kit                     now"
  run sed -n 6p <<< "$f"
  assert_output ""
  # The pane: the description of the kit under the cursor from column 5,
  # seven lines, then one blank line and the key hints.
  _ui_fold "$(_kit_description plan-big-execute-small)" 59 7
  run sed -n 7p <<< "$f"
  assert_output "    ${_UI_FOLD[0]}"
  run sed -n 13p <<< "$f"
  assert_output "    ${_UI_FOLD[6]}"
  run sed -n 14p <<< "$f"
  assert_output ""
  run sed -n 15p <<< "$f"
  assert_output "  ↑/↓ move  ⏎ choose  q cancel"
  # With one kit the frame is 15 lines, whichever row the cursor is on: the
  # pane keeps its seven lines under the three of none, so the key hints do
  # not move when the cursor does.
  _kit_frame
  assert_equal "$_UI_N" 15
  run _kit_rows 1
  local g="$output"
  run sed -n 7p <<< "$g"
  assert_output "    Your own Claude config, exactly as you set it up. Kits"
  run sed -n 9p <<< "$g"
  assert_output "    time."
  run sed -n 10p <<< "$g"
  assert_output ""
  run sed -n 15p <<< "$g"
  assert_output "  ↑/↓ move  ⏎ choose  q cancel"
  _KIT_CUR=1
  _kit_frame
  assert_equal "$_UI_N" 15
}

@test "kit screen: the green dot stands on the row under the cursor and now marks the kit the box has" {
  _kit_window 24 80
  local pad46
  printf -v pad46 '%*s' 46 ""
  # No kit yet: now is on none. The cursor opens on the kit, whose dot is
  # green and whose name is bold. The row of none has a dim dot.
  _kit_load
  assert_equal "$_KIT_CUR" 0
  _kit_frame
  run _kit_line 4
  assert_output "  ${_UI_C}▸${_UI_R} ${_UI_G}●${_UI_R} ${_UI_B}plan-big-execute-small${_UI_R}${_UI_K}"
  run _kit_line 5
  assert_output --partial "    ${_UI_D}○${_UI_R} none  "
  assert_output --partial "${_UI_D}  your own config, no kit                     now${_UI_R}"
  # The kit enabled, the cursor on none: now is on the kit in column 75 and
  # the green dot is on none, the row enter would take.
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _kit_load
  _KIT_CUR=1
  _kit_frame
  run _kit_line 4
  assert_output "    ${_UI_D}○${_UI_R} plan-big-execute-small${pad46}${_UI_D}now${_UI_R}${_UI_K}"
  run _kit_line 5
  assert_output "  ${_UI_C}▸${_UI_R} ${_UI_G}●${_UI_R} ${_UI_B}none                  ${_UI_R}  your own config, no kit${_UI_K}"
  # One row is in effect and one is under the cursor, never two of either.
  run grep -o "now" <<< "$(printf '%s\n' "$_UI_F" | _kit_plain | sed -n '4,5p')"
  assert_equal "${#lines[@]}" 1
  run grep -o "●" <<< "$_UI_F"
  assert_equal "${#lines[@]}" 1
  # A selection file that names no kit of this release marks no row.
  _box_kit_write "$CNAME" "a-kit-of-another-release"
  _kit_load
  assert_equal "$_KIT_NOW" -1
  run _kit_rows 0
  refute_output --partial "now"
}

@test "kit screen: a load starts the screen afresh, whatever stood before it: the box, the rows with what each is, the longest name, both cursors and the list as the view" {
  _kit_window 24 80
  # What a screen before this one left: another box, a kit with a longer
  # name among the rows, the cursor on the last of three, the models open
  # with the scout under their cursor.
  local known=("${KNOWN_KITS[@]}")
  KNOWN_KITS=(plan-big-execute-small a-kit-with-a-name-longer-than-any-kit-has)
  _kit_load
  assert_equal "${#_KIT_NAME[@]}" 3
  assert_equal "$_KIT_NAMEW" 41
  _KIT_BOX=other
  _KIT_CUR=2
  _KIT_VIEW=models
  _KIT_MCUR=1
  KNOWN_KITS=("${known[@]}")
  _kit_load
  # The box of the screen is main and its Box line says so.
  assert_equal "$_KIT_BOX" main
  # Two rows and what the pane says of each, one for one.
  assert_equal "${_KIT_NAME[*]}" "plan-big-execute-small none"
  assert_equal "${#_KIT_ABOUT[@]}" 2
  # The names are padded to the longest of these rows, not of the rows
  # before: the words of none start two columns after it.
  assert_equal "$_KIT_NAMEW" 22
  # It opens on the list with the cursor on its first row and the models,
  # once opened, with theirs on the worker.
  assert_equal "$_KIT_VIEW" list
  assert_equal "$_KIT_CUR" 0
  assert_equal "$_KIT_MCUR" 0
  run _kit_rows 0
  assert_line "  Box: main · other boxes: cleat kit <name> <box>"
  assert_line "  ▸ ● plan-big-execute-small"
  assert_line "    ○ none                    your own config, no kit                     now"
}

@test "kit screen: from 79 columns none has its words and now stands in column 75, in a narrower window now follows the names" {
  _kit_window 24 79
  _kit_load
  run _kit_rows 0
  assert_line "    ○ none                    your own config, no kit                     now"
  _kit_window 24 78
  run _kit_rows 0
  assert_line "    ○ none                     now"
  refute_output --partial "your own config, no kit"
  # The same column for the kit in effect.
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _kit_load
  run _kit_rows 1
  assert_line "    ○ plan-big-execute-small   now"
  _kit_window 24 79
  run _kit_rows 1
  assert_line "    ○ plan-big-execute-small                                              now"
}

@test "kit screen: no row of the list or of the models passes the last column but one where the dots, the ellipsis and the arrows are two columns wide" {
  local cols cur
  printf '[kits]\nworker_model = claude-sonnet-5-with-a-long-pinned-date-20270101\n' > "$CLEAT_GLOBAL_CONFIG"
  _box_kit_write "$CNAME" "plan-big-execute-small"
  for cols in 40 41 50 51 52 60 61 62 78 79 80 120; do
    _kit_window 24 "$cols"
    _kit_load
    for cur in 0 1; do
      _KIT_CUR="$cur"
      _kit_frame
      run _kit_widest_wide <<< "$_UI_F"
      assert [ "$output" -lt "$cols" ]
      _KIT_CUR=0
      _KIT_MCUR="$cur"
      _kit_models_frame
      run _kit_widest_wide <<< "$_UI_F"
      assert [ "$output" -lt "$cols" ]
    done
  done
}

@test "kit screen: the pane folds what a row is at 59 columns and a narrower window folds it to the window" {
  _kit_window 24 80
  _kit_load
  # 59 characters stand on one line. One more and the last word goes down.
  local w59 w60
  w59="$(printf 'w%.0s' $(seq 1 29)) $(printf 'v%.0s' $(seq 1 29))"
  w60="$(printf 'w%.0s' $(seq 1 29)) $(printf 'v%.0s' $(seq 1 30))"
  _KIT_ABOUT[0]="$w59 tail"
  run _kit_rows 0
  assert_line "    $w59"
  assert_line "    tail"
  _KIT_ABOUT[0]="$w60 tail"
  run _kit_rows 0
  assert_line "    $(printf 'w%.0s' $(seq 1 29))"
  assert_line "    $(printf 'v%.0s' $(seq 1 30)) tail"
  # At 50 columns the pane has 45 from column 5 and its lines are folded one
  # column short of that, so a last line that ends in an ellipsis is not cut
  # a second time.
  _kit_window 24 50
  _KIT_ABOUT[0]="$(printf 'a%.0s' $(seq 1 22)) $(printf 'b%.0s' $(seq 1 21)) cc"
  run _kit_rows 0
  assert_line "    $(printf 'a%.0s' $(seq 1 22)) $(printf 'b%.0s' $(seq 1 21))"
  assert_line "    cc"
  _KIT_ABOUT[0]="$(printf 'a%.0s' $(seq 1 22)) $(printf 'b%.0s' $(seq 1 22)) cc"
  run _kit_rows 0
  assert_line "    $(printf 'a%.0s' $(seq 1 22))"
  assert_line "    $(printf 'b%.0s' $(seq 1 22)) cc"
}

@test "kit: the description and README.md name the same worker model" {
  # The kits float on Claude Code's sonnet alias, the copy names the model it
  # resolves to. A sweep of that name must reach every place at once.
  local d r n=0 m
  d="$(_kit_description plan-big-execute-small)"
  m="$(printf '%s' "$d" | grep -oE 'Sonnet [0-9][0-9.]* by default' || true)"
  run printf '%s' "$m"
  assert_output "Sonnet 5.6 by default"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    n=$((n + 1))
    run printf '%s' "$r"
    assert_output "$m"
  done <<< "$(tr '\n' ' ' < "$PROJECT_ROOT/README.md" | tr -s ' ' | grep -oE 'Sonnet [0-9][0-9.]* by default' || true)"
  run test "$n" -ge 2
  assert_success
}

@test "kit screen: every kit description fits the pane whole at 80 columns" {
  local k
  for k in "${KNOWN_KITS[@]}"; do
    _ui_fold "$(_kit_description "$k")" "$_KIT_PANE_COLS" 99
    if [[ "${#_UI_FOLD[@]}" -gt "$_KIT_PANE_LINES" ]]; then
      echo "kit $k: its description folds to ${#_UI_FOLD[@]} lines, the pane holds $_KIT_PANE_LINES"
    fi
    run test "${#_UI_FOLD[@]}" -le "$_KIT_PANE_LINES"
    assert_success
  done
  # Drawn, the last line of the flagship's is whole: no ellipsis in the pane.
  _kit_window 24 80
  _kit_load
  run _kit_rows 0
  refute_output --partial "…"
}

@test "kit screen: a window too short for the whole pane shows fewer lines of it with the last cut by an ellipsis. Under ten rows no frame" {
  _kit_load
  # 15 lines need 16 rows: a frame leaves one row of what was above it.
  _kit_window 16 80
  _kit_measure
  assert_equal "$_KIT_PANE" 7
  _kit_window 15 80
  run _kit_rows 0
  assert_success
  assert_equal "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" 14
  _kit_measure
  assert_equal "$_KIT_PANE" 6
  # The sixth line of seven carries the rest and is cut.
  run _kit_rows 0
  run sed -n 12p <<< "$output"
  assert_output --regexp '^    rate, so heavy work burns your rate limit far slower\. Ada.*…$'
  # Ten rows: one line of the pane.
  _kit_window 10 80
  _kit_measure
  assert_equal "$_KIT_PANE" 1
  run _kit_rows 0
  assert_success
  assert_equal "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" 9
  run sed -n 7p <<< "$output"
  assert_output --regexp '^    Run your session on .*…$'
  run _kit_rows 0
  run sed -n 9p <<< "$output"
  assert_output "  ↑/↓ move  ⏎ choose  q cancel"
  # Nine rows hold no line of the pane: no frame, of the list or of the
  # models, which stand in the list's place.
  _kit_window 9 80
  run _kit_frame
  assert_failure
  run _kit_models_frame
  assert_failure
  # A kit more is a row more.
  _kit_window 10 80
  KNOWN_KITS=(plan-big-execute-small another-kit)
  _kit_load
  run _kit_frame
  assert_failure
  _kit_window 11 80
  run _kit_frame
  assert_success
}

@test "kit screen: the models are the kit as the title, the planner's line and a value row for the worker and for the scout" {
  _kit_window 24 80
  _kit_load
  run _kit_models_rows 0
  assert_success
  local f="$output"
  run sed -n 1p <<< "$f"
  assert_output "  Kit plan-big-execute-small (agent models, saved for every kitted box)"
  run sed -n 2p <<< "$f"
  assert_output "  planner = your session's model, not changed by the kit"
  run sed -n 3p <<< "$f"
  assert_output ""
  run sed -n 4p <<< "$f"
  assert_output "  ▸ worker  ‹ sonnet ›   (executes implementation chunks)"
  run sed -n 5p <<< "$f"
  assert_output "    scout     sonnet     (read-only exploration)"
  run sed -n 6p <<< "$f"
  assert_output ""
  run sed -n 7p <<< "$f"
  assert_output "  ↑/↓ move  ←/→ change  ⏎ enable kit  esc back  q cancel"
  # The value is bold between its arrows on the row under the cursor and
  # keeps its column on the other. The hint is dim at one column on both.
  _KIT_MCUR=0
  _kit_models_frame
  assert_equal "$_UI_N" 7
  run _kit_line 4
  assert_output --partial "‹ ${_UI_B}sonnet${_UI_R} ›"
  assert_output --partial "${_UI_D}(executes implementation chunks)${_UI_R}"
  run _kit_line 5
  refute_output --partial "‹"
  assert_output --partial "${_UI_D}(read-only exploration)${_UI_R}"
  # The cursor on the scout, whose model is the widest stop of the ring:
  # the hints stay where they were.
  _kit_turn scout prev
  run _kit_models_rows 1
  assert_line "    worker    sonnet     (executes implementation chunks)"
  assert_line "  ▸ scout   ‹ inherit ›  (read-only exploration)"
}

@test "kit screen: a model pinned by hand widens the value column of both rows and is cut by the window alone" {
  printf '[kits]\nscout_model = claude-sonnet-5-20270101\n' > "$CLEAT_GLOBAL_CONFIG"
  _kit_window 24 80
  _kit_load
  assert_equal "$_KIT_VALW" 24
  run _kit_models_rows 0
  assert_line "  ▸ worker  ‹ sonnet ›                    (executes implementation chunks)"
  assert_line "    scout     claude-sonnet-5-20270101    (read-only exploration)"
  # A narrow window takes the hint first: at 41 columns the value stands
  # whole with no hint beside it. One column fewer and it is cut, by the
  # window and by no number of the screen's own.
  _kit_window 24 41
  run _kit_models_rows 1
  assert_line "  ▸ scout   ‹ claude-sonnet-5-20270101 ›"
  assert_line "    worker    sonnet"
  _kit_window 24 40
  run _kit_models_rows 1
  assert_line "  ▸ scout   ‹ claude-sonnet-5-20270… ›"
  # The column is as wide as the widest stop of both rings, whichever role
  # holds it: pinned for the worker, the scout's row keeps the same column.
  printf '[kits]\nworker_model = claude-sonnet-5-20270101\n' > "$CLEAT_GLOBAL_CONFIG"
  _kit_window 24 80
  _kit_load
  assert_equal "$_KIT_VALW" 24
  run _kit_models_rows 0
  assert_line "  ▸ worker  ‹ claude-sonnet-5-20270101 ›  (executes implementation chunks)"
  assert_line "    scout     sonnet                      (read-only exploration)"
  # With no pin it is the longest stock choice, inherit.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _kit_load
  assert_equal "$_KIT_VALW" 7
}

@test "kit screen: the key hints of the models lose esc back under 61 columns and are the three that fit under 51" {
  _kit_load
  _kit_window 24 61
  run _kit_models_rows 0
  assert_line "  ↑/↓ move  ←/→ change  ⏎ enable kit  esc back  q cancel"
  _kit_window 24 60
  run _kit_models_rows 0
  assert_line "  ↑/↓ move  ←/→ change  ⏎ enable kit  q cancel"
  _kit_window 24 51
  run _kit_models_rows 0
  assert_line "  ↑/↓ move  ←/→ change  ⏎ enable kit  q cancel"
  _kit_window 24 50
  run _kit_models_rows 0
  assert_line "  ↑/↓ move  ⏎ enable kit  q cancel"
  # The list's fit the narrowest window whole.
  _kit_window 24 40
  run _kit_rows 0
  assert_line "  ↑/↓ move  ⏎ choose  q cancel"
  run _kit_models_rows 0
  assert_line "  ↑/↓ move  ⏎ enable kit  q cancel"
}

@test "kit: a role's model goes round the stock choices and a model pinned by hand is one stop more, after the last" {
  # The stops are the stock choices: sonnet, haiku, opus, inherit.
  _kit_ring worker sonnet
  assert_equal "${_KIT_WRING[*]}" "sonnet haiku opus inherit"
  assert_equal "$_KIT_WI" 0
  _kit_turn worker next
  assert_equal "${_KIT_WRING[_KIT_WI]}" "haiku"
  _kit_turn worker next
  assert_equal "${_KIT_WRING[_KIT_WI]}" "opus"
  _kit_turn worker next
  assert_equal "${_KIT_WRING[_KIT_WI]}" "inherit"
  _kit_turn worker next
  assert_equal "${_KIT_WRING[_KIT_WI]}" "sonnet"
  # A pin that is none of them is the stop after the last and the ring
  # opens on it, so it is within reach again once the value was turned.
  _kit_ring worker claude-sonnet-5
  assert_equal "${_KIT_WRING[*]}" "sonnet haiku opus inherit claude-sonnet-5"
  assert_equal "${_KIT_WRING[_KIT_WI]}" "claude-sonnet-5"
  # By its number, the fifth stop: a number under zero would read as the
  # last stop on a newer bash and as an error on bash 3.2.
  assert_equal "$_KIT_WI" 4
  _kit_turn worker next
  assert_equal "${_KIT_WRING[_KIT_WI]}" "sonnet"
  _kit_turn worker prev
  assert_equal "${_KIT_WRING[_KIT_WI]}" "claude-sonnet-5"
  # A ring opens on the stop its role is on.
  _kit_ring scout opus
  assert_equal "$_KIT_SI" 2
  assert_equal "${#_KIT_SRING[@]}" 4
}

@test "kit: the reverse of a model's ring mirrors the forward one, each role by itself" {
  _kit_ring worker sonnet
  _kit_ring scout sonnet
  _kit_turn worker prev
  assert_equal "${_KIT_WRING[_KIT_WI]}" "inherit"
  # The stop before the first is the last by its number, never a number
  # under zero, which only a newer bash reads as the last.
  assert_equal "$_KIT_WI" 3
  _kit_turn worker prev
  assert_equal "${_KIT_WRING[_KIT_WI]}" "opus"
  # The scout did not move with the worker and turns by itself.
  assert_equal "${_KIT_SRING[_KIT_SI]}" "sonnet"
  _kit_turn scout next
  assert_equal "${_KIT_SRING[_KIT_SI]}" "haiku"
  assert_equal "${_KIT_WRING[_KIT_WI]}" "opus"
  _kit_turn scout prev
  _kit_turn scout prev
  assert_equal "${_KIT_SRING[_KIT_SI]}" "inherit"
}

# ── The drawn screen: its keys ──────────────────────────────────────────────
# The real loop under the kit's key seam (ui_keys, test/setup.bash): the
# screen reads its keys through _ui_key and nothing else.

@test "kit: TUI picker ENTER on a kit → models screen ENTER enables it" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys ENTER ENTER
  run _kit_picker_tui
  assert_success
  assert_output --partial "enabled for box"
  refute_output --partial "Cancelled."
  # The region is closed before the closing lines: the cursor under the
  # frame with one blank line between and shown again.
  assert_output --partial $'\n\n\033[?25h'
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
}

@test "kit: TUI picker RIGHT selects like ENTER" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys RIGHT ENTER
  run _kit_picker_tui
  assert_success
  assert_output --partial "enabled for box"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
}

@test "kit: TUI models SPACE cycles the worker model and saves it to the RIGHT role" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # ENTER (pick kit) → SPACE (cursor 0 = worker: sonnet→haiku) → ENTER (save)
  ui_keys ENTER SPACE ENTER
  run _kit_picker_tui
  assert_success
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
  # scout untouched (swap-guard: worker override must not land as scout_model)
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits scout_model
  assert_output ""
}

@test "kit: TUI models RIGHT cycles the worker model like SPACE" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys ENTER RIGHT ENTER
  run _kit_picker_tui
  assert_success
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits scout_model
  assert_output ""
}

@test "kit: TUI models LEFT cycles the model backwards" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # ENTER (pick kit) → LEFT (cursor 0 = worker: sonnet→inherit, no pin, so
  # the ring wraps to the last stock choice) → ENTER (save)
  ui_keys ENTER LEFT ENTER
  run _kit_picker_tui
  assert_success
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "inherit"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits scout_model
  assert_output ""
}

@test "kit: TUI models DOWN moves to the scout, whose model the arrows then turn. UP goes back to the worker" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # Down twice stays on the scout: haiku there. Up twice stays on the
  # worker: opus there, two stops on.
  ui_keys ENTER DOWN DOWN RIGHT UP UP RIGHT RIGHT ENTER
  run _kit_picker_tui
  assert_success
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits scout_model
  assert_output "haiku"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "opus"
}

@test "kit: TUI picker DOWN to 'none' + ENTER disables an enabled kit" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _kit_window 24 80
  # Down past the last row stays on it and the right arrow chooses as enter
  # does.
  ui_keys DOWN DOWN DOWN RIGHT
  run _kit_picker_tui
  assert_success
  assert_output --partial "disabled"
  # The region is closed before the line that says so: the cursor under the
  # frame with one blank line between and shown again.
  assert_output --regexp $'\n\n\033\\[\\?25h.*disabled'
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  # Up past the first row stays on it: the kit, whose models open.
  ui_keys UP UP ENTER QUIT
  run _kit_picker_tui
  run _kit_plain <<< "$output"
  assert_output --partial "  Kit plan-big-execute-small (agent models, saved for every kitted box)"
  refute_output --partial "disabled"
}

@test "kit: TUI picker q cancels with nothing written" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys QUIT
  run _kit_picker_tui
  assert_success
  assert_output --partial "Cancelled."
  # The region is closed before the closing line: the cursor under the
  # frame with one blank line between and shown again.
  assert_output --regexp $'\n\n\033\\[\\?25h.*Cancelled\\.'
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  # Esc on the list is q: there is no level above it. It is the one key the
  # screen reads.
  ui_keys ESC
  run _kit_picker_tui
  assert_success
  assert_output --partial "Cancelled."
  run cat "$TEST_TEMP/kp"
  assert_output "1"
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "kit: TUI picker survives PgUp without cancelling" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # OTHER stands in for a key sequence the reader does not know, like PgUp
  # (\033[5~). On the list and on the models it is no key at all: only the
  # q at the end leaves, once.
  ui_keys OTHER ENTER OTHER QUIT
  run _kit_picker_tui
  assert_success
  local out="$output"
  run grep -c "Cancelled\." <<< "$out"
  assert_output "1"
  run _kit_plain <<< "$out"
  assert_output --partial "  Kit plan-big-execute-small"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
}

@test "kit: TUI models q cancels without enabling (kit picked, models cancelled)" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys ENTER RIGHT QUIT
  run _kit_picker_tui
  assert_success
  assert_output --partial "Cancelled."
  # q leaves the whole screen from the models: it is the last key read and
  # the list is not drawn a second time.
  run cat "$TEST_TEMP/kp"
  assert_output "3"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  # The model that was turned is not written either.
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
}

@test "kit: TUI models esc goes back to the list with the models as they were turned and nothing written" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # The worker turned to haiku, esc, then q on the list: one Cancelled, no
  # file. The list is drawn again after the models.
  ui_keys ENTER RIGHT ESC QUIT
  run _kit_picker_tui
  assert_success
  local out
  out="$(tr '\r' '\n' <<< "$output" | _kit_plain)"
  run grep -c "Cancelled\." <<< "$out"
  assert_output "1"
  run grep -c "^  Cleat kits (curated Claude pre-configurations)" <<< "$out"
  assert_output "2"
  run grep -c "^  ▸ worker  ‹ haiku ›" <<< "$out"
  assert_output "1"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  # Back in the models the worker is still on haiku: enter saves it.
  ui_keys ENTER RIGHT ESC ENTER ENTER
  run _kit_picker_tui
  assert_success
  assert_output --partial "enabled for box"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
}

@test "kit: TUI the models are drawn in the place of the list, in one region" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  ui_keys ENTER ESC QUIT
  _kit_picker_tui > "$TEST_TEMP/frames" < /dev/null
  # One region: the cursor is hidden once, as it opens.
  run grep -o $'\033\\[?25l' "$TEST_TEMP/frames"
  assert_equal "${#lines[@]}" 1
  # Three frames, each one write that ends in an erase below it: the list,
  # the models, the list again.
  run grep -o $'\033\\[J' "$TEST_TEMP/frames"
  assert_equal "${#lines[@]}" 3
  # The list's paint ends with the cursor back on its first line, 14 lines
  # up. The models are written from there with nothing between: where
  # they were printed under the list until 2026-11 and two lines of key
  # hints showed.
  run grep -c $'\r\033\\[14A  \033\\[1mKit plan-big-execute-small' "$TEST_TEMP/frames"
  assert_output "1"
  # The models' paint ends 6 lines up and the list follows from there.
  run grep -c $'\r\033\\[6A  \033\\[1mCleat kits' "$TEST_TEMP/frames"
  assert_output "1"
}

@test "kit: TUI a key writes one frame and forks nothing" {
  trap - DEBUG
  # Until 2026-11 every key of cleat kit ran the key reader in a subshell
  # and the list folded its description through fold and a here-document.
  # In the models every turn of a value was a command substitution. The
  # real loop runs over both screens with a DEBUG trap armed from its first
  # key, as the test of cleat config does. Enter on a kit asks the engine
  # whether the box predates kits: the two questions are functions here and
  # answer with no process.
  mock_docker_ps ""
  mock_docker_ps_a ""
  local words log="$TEST_TEMP/forks" me
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  me="${BASHPID:-}"
  : > "$log"
  _fk_trap() {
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
  # The list down and up, into the models, every key of both rows, back by
  # esc, in again, a key that does nothing, then q.
  K=(DOWN DOWN UP UP LEFT SPACE OTHER ENTER RIGHT RIGHT LEFT SPACE DOWN RIGHT LEFT SPACE UP OTHER ESC DOWN UP RIGHT LEFT QUIT)
  KI=0
  _ui_key() {
    if [ "$KI" = 0 ]; then
      : > "$DOCKER_CALLS"
      set -T
      trap '_fk_trap' DEBUG
    fi
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
  }
  _kit_window 24 80
  ui_window "24 80"
  UI_READS=0
  _kit_picker_tui > "$TEST_TEMP/frames" < /dev/null
  trap - DEBUG
  set +T
  run cat "$log"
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

@test "kit: TUI a window too small for the frame, or a terminal that takes no escape sequence, runs the typed form" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  local size
  # The list needs 10 rows and 40 columns.
  for size in "9 80" "24 39"; do
    _kit_window $size
    ui_keys ENTER
    run _kit_picker_tui <<< "q"
    assert_success
    assert_output --partial "\"done\" to save, \"q\" to cancel"
    assert_output --partial "Cancelled."
    # No frame was drawn: a region hides the cursor as it opens and every
    # frame it paints ends in ESC[J.
    refute_output --partial $'\033[?25l'
    refute_output --partial $'\033[J'
  done
  # One row more, one column more and the frame is drawn.
  for size in "10 80" "24 40"; do
    _kit_window $size
    ui_keys QUIT
    run _kit_picker_tui <<< "q"
    assert_output --partial $'\033[?25l'
    refute_output --partial "\"done\" to save"
  done
  _kit_window 24 80
  _ui_terminal() { return 1; }
  ui_keys ENTER
  run _kit_picker_tui <<< "q"
  assert_output --partial "\"done\" to save, \"q\" to cancel"
  refute_output --partial $'\033[?25l'
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
}

@test "kit: TUI a window too small says so once before the typed form, at open and when it becomes too small while the screen stands" {
  # Until 2026-12 the typed form came with no word and read as a crash.
  mock_docker_ps ""
  mock_docker_ps_a ""
  local size
  # At open: rows too few, then columns too few.
  for size in "9 80" "24 39"; do
    _kit_window $size
    ui_keys QUIT
    _kit_picker_tui > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 1
    # Under one blank line, with the mark of a note, then the typed form's
    # own blank line and its title.
    run _kit_plain < "$TEST_TEMP/out"
    assert_line --index 0 "  ▸ $UI_SMALL_LINE"
    assert_line --index 1 --partial "  Cleat kits"
  done
  # While the list stands and while the models stand: once, after the
  # frame was erased.
  local first
  for first in OTHER ENTER; do
    _kit_window 24 80
    K=("$first" SHRINK DOWN)
    KI=0
    _ui_key() {
      _UI_KEY="${K[$KI]:-QUIT}"
      KI=$((KI + 1))
      if [ "$_UI_KEY" = SHRINK ]; then
        _term_rows() { echo 9; }
        _UI_KEY=OTHER
      fi
    }
    _kit_picker_tui > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 1
    run grep -c $'\r\033\[1A\033\[J\033\[?25h$' "$TEST_TEMP/out"
    assert_output 1
    run awk '/\033\[1A\033\[J/ { e = NR } /The window is too small/ { s = NR } /Cleat kits/ { h = NR } END { print (e < s && s < h) }' "$TEST_TEMP/out"
    assert_output 1
  done
  # A screen that closes for another reason says nothing.
  _kit_window 24 80
  ui_keys QUIT
  _kit_picker_tui > "$TEST_TEMP/out" <<< "q"
  run ui_small_count "$TEST_TEMP/out"
  assert_output 0
}

@test "kit: TUI where the terminal is why no screen is drawn nothing is said and the typed form is the same bytes" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 9 39
  _kit_picker_text > "$TEST_TEMP/plain.out" <<< "q"
  local why
  for why in pipe dumb unsized; do
    ui_not_drawn_for "$why"
    ui_keys QUIT
    _kit_picker_tui > "$TEST_TEMP/out" <<< "q"
    run ui_small_count "$TEST_TEMP/out"
    assert_output 0
    run cmp "$TEST_TEMP/plain.out" "$TEST_TEMP/out"
    assert_success
  done
}

@test "kit: TUI a window made too small while the models stand hands the kit that was chosen and the models as turned to the typed form" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # The kit chosen and its worker turned to haiku, then the window shrinks
  # to 9 rows: the next frame reads it and finds no room for a frame.
  K=(ENTER RIGHT SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_rows() { echo 9; }
      _UI_KEY=OTHER
    fi
  }
  _kit_picker_tui > "$TEST_TEMP/out" <<< "done"
  # The region is closed with its frame erased: up onto the blank line it
  # opened with and everything below erased, then the cursor shown.
  run grep -c $'\r\033\\[1A\033\\[J\033\\[?25h' "$TEST_TEMP/out"
  assert_output "1"
  run _kit_plain < "$TEST_TEMP/out"
  assert_output --partial "  models: worker=haiku scout=sonnet"
  assert_output --partial "    selection: plan-big-execute-small"
  assert_output --partial "enabled for box"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
  # The window made 30 columns wide while the models stand: the line that
  # names the kit chosen on the drawn screen is 37 columns and is cut to the
  # window, as every line of the typed form is from 28 columns. It was the
  # one of the three places that say selection: which no test read in a
  # narrow window, since a typed name takes another.
  # No kit on the box again, so the chosen one is not what the list marks.
  _box_kit_remove "$CNAME"
  _kit_window 24 80
  K=(ENTER SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_cols() { echo 30; }
      _UI_KEY=OTHER
    fi
  }
  _kit_picker_tui > "$TEST_TEMP/out" <<< "q"
  run _kit_plain < "$TEST_TEMP/out"
  assert_line "    selection: plan-big-exe…"
  refute_output --partial "selection: plan-big-execute-small"
}

@test "kit: TUI a window made too small while the list stands hands the typed form the kit the box has, not the row under the cursor" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _kit_window 24 80
  # The cursor on the kit and nothing chosen: done then enables nothing.
  K=(SHRINK DOWN)
  KI=0
  _ui_key() {
    _UI_KEY="${K[$KI]:-QUIT}"
    KI=$((KI + 1))
    if [ "$_UI_KEY" = SHRINK ]; then
      _term_cols() { echo 39; }
      _UI_KEY=OTHER
    fi
  }
  _kit_picker_tui > "$TEST_TEMP/out" <<< "done"
  run _kit_plain < "$TEST_TEMP/out"
  assert_output --partial "\"done\" to save, \"q\" to cancel"
  refute_output --partial "selection:"
  assert_output --partial "No kit enabled. Models saved."
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
}

@test "kit: TUI enter on a kit of a box made before kits ends the screen with the offer to rebuild under its frame" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 1; }
  # What was typed at the frame is dropped before the question: the drain
  # is asked for. Off a terminal it drops nothing, so its call is noted.
  _ui_drain() { _UI_DRAIN=0; echo "DRAINED"; }
  _kit_window 24 80
  ui_keys ENTER ENTER
  run _kit_picker_tui <<< "n"
  assert_success
  local out
  out="$(_kit_plain <<< "$output")"
  # No models: the screen ended at the first enter.
  run grep -c "agent models" <<< "$out"
  assert_output "0"
  run grep -c "needs a rebuild" <<< "$out"
  assert_output "1"
  # One blank line between the frame's key hints and the offer, which is
  # the one the region leaves under a frame it keeps.
  run grep -A2 "↑/↓ move  ⏎ choose  q cancel" <<< "$out"
  assert_line --index 1 --partial "This box was created before kits existed"
  run grep -B1 "Rebuild now?" <<< "$out"
  assert_line --index 0 "DRAINED"
  run grep -c "Kept as is. Nothing changed." <<< "$out"
  assert_output "1"
  run test -e "$CLEAT_KITS_DIR/$CNAME"
  assert_failure
  # A yes rebuilds: the box is removed and the kit is on for the next one.
  ui_keys ENTER
  run _kit_picker_tui <<< "y"
  assert_success
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
  run grep -q "^docker rm -f $CNAME" "$DOCKER_CALLS"
  assert_success
  # The direct grammar keeps its own blank line above the offer.
  run cmd_kit plan-big-execute-small <<< "n"
  run sed -n 1p <<< "$output"
  assert_output ""
}

@test "kit: TUI a box that gained its kit mounts between the key and the offer gets the kit with the models as saved" {
  mock_docker_ps ""
  mock_docker_ps_a "$CNAME"
  # No mounts when the screen asks, mounts when the offer asks again.
  echo 0 > "$TEST_TEMP/asked"
  _container_has_kit_mounts() {
    local n
    n="$(cat "$TEST_TEMP/asked")"
    echo $(( n + 1 )) > "$TEST_TEMP/asked"
    [ "$n" -ge 1 ]
  }
  _box_has_live_agent() { return 1; }
  _kit_window 24 80
  ui_keys ENTER
  run _kit_picker_tui < /dev/null
  assert_success
  refute_output --partial "needs a rebuild"
  assert_output --partial "enabled for box"
  run _box_kit_read "$CNAME"
  assert_output "plan-big-execute-small"
}

# ── [kits] config writer ─────────────────────────────────────────────────────

@test "kit: writer emits [kits] with only the non-default keys" {
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" haiku sonnet
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output "[kits]
worker_model = haiku"
}

@test "kit: writer omits the [kits] section entirely when both are defaults" {
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" haiku sonnet
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" sonnet sonnet
  run grep -c "kits" "$CLEAT_GLOBAL_CONFIG"
  assert_output "0"
}

@test "kit: writer preserves [caps] and [resources] sections" {
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
ssh
[resources]
memory = 8g
[kits]
worker_model = opus
EOF
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" haiku haiku
  run _read_caps_from_file "$CLEAT_GLOBAL_CONFIG"
  assert_output "git
ssh"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" resources memory
  assert_output "8g"
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "haiku"
  # the old [kits] key was replaced, not duplicated
  run grep -c "worker_model" "$CLEAT_GLOBAL_CONFIG"
  assert_output "1"
}

@test "kit: writer survives strict mode with default models (regression: silent death on done)" {
  # A false `[[ ]] && echo` as the writer's last list made the function return
  # 1 and killed the strict-mode text picker on "done". Exercised end to end
  # by the smoke test; guarded here at function level.
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" sonnet sonnet
  run _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" sonnet sonnet
  assert_success
}

@test "kit: help flag prints usage" {
  run cmd_kit --help
  assert_success
  assert_output --partial "cleat kit <name> [box]"
}

# ── Launch summary ───────────────────────────────────────────────────────────

@test "kit: launch summary shows the enabled kit" {
  resolve_caps "$TEST_TEMP/project" readonly
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run _print_summary_block "$CNAME" "$TEST_TEMP/project"
  assert_output --partial "Kit:"
  assert_output --partial "plan-big-execute-small"
}

@test "kit: launch summary omits the Kit line when no kit is enabled" {
  resolve_caps "$TEST_TEMP/project" readonly
  run _print_summary_block "$CNAME" "$TEST_TEMP/project"
  refute_output --partial "Kit:"
}

@test "kit: a tampered selection file is printed as data, not interpreted" {
  # Selection files are hand-editable; backslash escapes must never be
  # expanded on output (echo -e would turn \n into a newline).
  resolve_caps "$TEST_TEMP/project" readonly
  mkdir -p "$CLEAT_KITS_DIR"
  printf '%s\n' 'bad\nkit' > "$CLEAT_KITS_DIR/$CNAME"
  run _print_summary_block "$CNAME" "$TEST_TEMP/project"
  assert_output --partial 'bad\nkit'
}

# ── Nuke ─────────────────────────────────────────────────────────────────────

@test "kit: nuke wipes the kit selections dir" {
  mock_docker_ps ""
  mock_docker_ps_a ""
  _box_kit_write "$CNAME" "plan-big-execute-small"
  run cmd_nuke <<< "nuke"
  [ ! -d "$CLEAT_KITS_DIR" ]
}

# ── ~/.claude containment (concept/34 Follow-up 13) ──────────────────────────

@test "containment: cmd_run masks the projects dir with a generated parent" {
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  # the generated parent is mounted read-only, so the agent cannot create a
  # sibling project key
  run assert_docker_run_has "$CNAME" "$CNAME/home/projects:/home/coder/.claude/projects:ro"
  assert_success
  # and the HOST projects dir is never mounted at that path
  run assert_docker_run_lacks "$CNAME" "$HOME/.claude/projects:/home/coder/.claude/projects"
  assert_success
}

@test "containment: this box's own session dir stays writable inside the masked parent" {
  # --continue and --resume depend on it. A read-only parent with a writable
  # child is a verified Docker shape, so the mask must not cost the session.
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$CNAME" ":/home/coder/.claude/projects/-workspace"
  assert_success
  run assert_docker_run_lacks "$CNAME" ":/home/coder/.claude/projects/-workspace:ro"
  assert_success
}

@test "containment: cross-project dirs are backed by this box, not the host" {
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local d
  for d in file-history paste-cache uploads backups shell-snapshots sessions tasks jobs hooks; do
    run assert_docker_run_has "$CNAME" "$CNAME/home/$d:/home/coder/.claude/$d"
    assert_success
    run assert_docker_run_lacks "$CNAME" "$HOME/.claude/$d:/home/coder/.claude/$d"
    assert_success
  done
}

@test "containment: the generated projects parent holds only this project's keys" {
  # Seed a sibling project on the host WITH content. Without it the isolated
  # test HOME has nothing to leak, so a mutation that seeds the overlay from
  # the host would copy nothing and go MISSED. The file also matters: the
  # prune loop uses rmdir, which cannot remove a non-empty leaked directory.
  mkdir -p "$HOME/.claude/projects/-Users-someone-other-project"
  echo "SECRET" > "$HOME/.claude/projects/-Users-someone-other-project/t.jsonl"
  _generate_home_overlay "$CNAME" "/Users/someone/myproj" "key-abc"
  run bash -c "ls -A \"$CLEAT_RUN_DIR/$CNAME/home/projects\" | sort | tr '\n' ' '"
  assert_output "-Users-someone-myproj -workspace "
}

@test "containment: regen prunes a session key the box no longer owns" {
  _generate_home_overlay "$CNAME" "/Users/someone/myproj" "key-abc"
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/home/projects/-Users-someone-OTHER"
  _generate_home_overlay "$CNAME" "/Users/someone/myproj" "key-abc"
  [ ! -e "$CLEAT_RUN_DIR/$CNAME/home/projects/-Users-someone-OTHER" ]
}

@test "containment: host mask targets are pre-created for virtiofs" {
  local d
  for d in file-history paste-cache uploads backups shell-snapshots sessions tasks jobs hooks; do
    rm -rf "$HOME/.claude/$d"
  done
  run _ensure_kit_mask_targets
  assert_success
  for d in file-history paste-cache uploads backups shell-snapshots sessions tasks jobs hooks; do
    [ -d "$HOME/.claude/$d" ] || { echo "missing host target: $d"; return 1; }
  done
}

@test "containment: a wrong-type overlay entry is self-healed, not written through" {
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/home"
  ln -s "$TEST_TEMP" "$CLEAT_RUN_DIR/$CNAME/home/file-history"
  _generate_home_overlay "$CNAME" "/Users/someone/myproj" "key-abc"
  [ ! -L "$CLEAT_RUN_DIR/$CNAME/home/file-history" ]
  [ -d "$CLEAT_RUN_DIR/$CNAME/home/file-history" ]
}

# Audit every ~/.claude mount on the last recorded docker run for $1. Prints one
# line per violation and nothing when the shape is clean. $2 is one more target,
# relative to /home/coder/.claude, that may be writable (the docker cap's
# host-path session key). Three rules:
#   (a) the host's ~/.claude is mounted exactly once, at /home/coder/.claude
#   (b) every writable target under /home/coder/.claude is on the allowlist
#   (c) every writable source inside the host's ~/.claude is this project's own
#       session dir. The input history source is host-only, outside ~/.claude,
#       because a file bound from inside a writable mount is a name the box can
#       swap for a link
_claude_home_mount_audit() {
  local cname="$1" extra="${2:-}"
  local line tok prev="" spec rest src dst opt rel roots=0
  local key allow
  key="$(_derive_project_session_key "$TEST_TEMP/project")"
  allow=" settings.json history.jsonl projects/-workspace $_CLAUDE_PRIVATE_DIRS $extra "
  line="$(grep "^docker run " "$DOCKER_CALLS" | grep "$cname" | tail -1)"
  [ -n "$line" ] || { echo "no docker run recorded for $cname"; return 0; }
  set -f
  for tok in $line; do
    if [ "$prev" = "-v" ]; then
      spec="$tok"
      src="${spec%%:*}"
      rest="${spec#*:}"
      dst="${rest%%:*}"
      opt=""
      [ "$rest" != "$dst" ] && opt="${rest#*:}"
      if [ "$src" = "$HOME/.claude" ]; then
        roots=$((roots + 1))
        [ "$dst" = "/home/coder/.claude" ] || echo "the host ~/.claude is also mounted at $dst"
      fi
      if [ "$opt" != "ro" ]; then
        case "$dst" in
          /home/coder/.claude/*)
            rel="${dst#/home/coder/.claude/}"
            case "$allow" in *" $rel "*) ;; *) echo "writable target outside the allowlist: $rel" ;; esac ;;
        esac
        case "$src" in
          "$HOME/.claude/projects/$key") ;;
          "$HOME/.claude/"*) echo "writable source inside the host ~/.claude: ${src#$HOME/}" ;;
        esac
      fi
    fi
    prev="$tok"
  done
  set +f
  [ "$roots" -eq 1 ] || echo "the host ~/.claude is mounted $roots times"
  return 0
}

@test "containment: no writable mount under the box ~/.claude outside the allowlist" {
  pin_box_linux
  # The masks are a list of leaves. A second writable bind of the host's
  # ~/.claude, or of anything inside it, sidesteps every one of them while
  # every per-name test stays green, so the guard is over the whole mount shape.
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run _claude_home_mount_audit "$CNAME"
  assert_output ""
}

@test "containment: the docker cap adds only its host-path session key to the writable allowlist" {
  pin_box_linux
  mock_docker_images "cleat"
  _CLI_CAPS=(docker)
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local hostkey
  hostkey="$(_claude_session_key "$TEST_TEMP/project")"
  run assert_docker_run_has "$CNAME" ":/home/coder/.claude/projects/$hostkey"
  assert_success
  run _claude_home_mount_audit "$CNAME" "projects/$hostkey"
  assert_output ""
}

@test "write_kits: an indented [kits] header is replaced, not duplicated" {
  # Same writer/reader header-matching parity bug as [caps] and [resources]:
  # readers trim, this writer did not, so an indented header produced a second
  # [kits] section and the stale first one won every read.
  printf ' [kits]\nworker_model = haiku\n' > "$CLEAT_GLOBAL_CONFIG"
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" opus sonnet
  [ "$(grep -c '\[kits\]' "$CLEAT_GLOBAL_CONFIG")" -eq 1 ] \
    || { echo "duplicate [kits]:"; cat "$CLEAT_GLOBAL_CONFIG"; return 1; }
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_success
  assert_output "opus"
}

@test "kit overlay: a symlink nested in a command dir is copied as a link, never followed" {
  # SECURITY, the same property _fork_copy_tree protects for the workspace
  # ("never add -L or -H"). The commands pass-through used a blanket `cp -RL`,
  # which dereferences at every depth, so `mycommands/keys -> ~/.ssh` copied
  # real host secret BYTES into the overlay. A copied symlink instead points at
  # a host path that does not exist inside the box, so it simply dangles there.
  mkdir -p "$TEST_TEMP/secretstore"
  echo "PRIVATE-KEY-MATERIAL" > "$TEST_TEMP/secretstore/id_rsa"
  mkdir -p "$HOME/.claude/commands/deploy"
  echo "# a command" > "$HOME/.claude/commands/deploy/go.md"
  ln -s "$TEST_TEMP/secretstore" "$HOME/.claude/commands/deploy/keys"

  _generate_kit_overlay "testbox"
  local out="$CLEAT_RUN_DIR/testbox/kit/commands"
  [ -f "$out/deploy/go.md" ] || { echo "the real command did not copy"; return 1; }
  [ -L "$out/deploy/keys" ] || { echo "nested link was dereferenced into the overlay"; return 1; }
  [ ! -f "$out/deploy/keys/id_rsa" ] || true
  # the decisive check: no real key bytes anywhere under the overlay
  run grep -rl "PRIVATE-KEY-MATERIAL" "$out"
  assert_failure
}

@test "kit overlay: a top-level symlinked command is still followed, for dotfile repos" {
  # The compatibility half: people symlink their whole commands dir or single
  # command files out of a dotfiles repo, and a copied link would be dead
  # inside the box.
  mkdir -p "$TEST_TEMP/dotfiles"
  echo "# from dotfiles" > "$TEST_TEMP/dotfiles/review.md"
  mkdir -p "$HOME/.claude/commands"
  ln -s "$TEST_TEMP/dotfiles/review.md" "$HOME/.claude/commands/review.md"

  _generate_kit_overlay "testbox2"
  run cat "$CLEAT_RUN_DIR/testbox2/kit/commands/review.md"
  assert_success
  assert_output --partial "from dotfiles"
}

@test "write_kits: a BOM'd [kits] header is replaced, not duplicated" {
  printf '\xef\xbb\xbf[kits]\nworker_model = haiku\n' > "$CLEAT_GLOBAL_CONFIG"
  _write_kits_to_file "$CLEAT_GLOBAL_CONFIG" opus sonnet
  [ "$(grep -c '\[kits\]' "$CLEAT_GLOBAL_CONFIG")" -eq 1 ]
  run _read_section_from_file "$CLEAT_GLOBAL_CONFIG" kits worker_model
  assert_output "opus"
}

# ── The section for Claude (concept/34, the fourth layer, round K) ──────────
# The words are the maintainer's: the heredoc is held against the approved
# block and each combination against a golden of its render. The facts come
# from the box's mounts, never from the caps of this launch. A compose reuses
# what the last launch stored.

_cs_fix() { printf '%s' "$PROJECT_ROOT/test/fixtures/cleat_section/$1"; }
_cs_full() {
  printf '%s' "their git identity (~/.gitconfig, read only), their SSH keys (~/.ssh, read only), their SSH agent, their GitHub CLI login (gh), their Docker engine (containers you start run on their machine, outside this box), environment variables they set for this project"
}
# The mounts a launch read for the box, as _emd_box_dests keeps them.
_cs_dests() {
  _BOX_MOUNTS_OF="$CNAME"
  _BOX_MOUNT_DESTS="$1"
}
_cs_section() { cat "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"; }

@test "section: the heredoc is the approved block, byte for byte" {
  run diff <(_cleat_section_text) "$(_cs_fix approved.txt)"
  assert_success
}

@test "section: each combination renders as its golden" {
  run diff <(_cleat_section_claude_md main Mac 0 0 "" 0) "$(_cs_fix main-mac-plain.txt)"
  assert_success
  run diff <(_cleat_section_claude_md dev "Linux machine" 0 1 "$(_cs_full)" 1) "$(_cs_fix dev-linux-docker-caged-full.txt)"
  assert_success
  run diff <(_cleat_section_claude_md feat "Windows machine, under WSL2" 1 1 "their SSH keys (~/.ssh, read only)" 0) "$(_cs_fix fork-wsl-docker-ssh.txt)"
  assert_success
  run diff <(_cleat_section_claude_md main "Linux machine" 0 0 "their git identity (~/.gitconfig, read only)" 1) "$(_cs_fix main-linux-caged-git.txt)"
  assert_success
  run diff <(_cleat_section_claude_md feature-branch-number-twelve Mac 1 0 "$(_cs_full)" 0) "$(_cs_fix long-name-fork-full.txt)"
  assert_success
}

@test "section: the main box on a Mac reads the approved words with nothing left to fill in" {
  run _cleat_section_claude_md main Mac 0 0 "" 0
  assert_line "- This session runs in a Cleat box named main: a Linux Docker container on the"
  assert_line "  \`cleat open <port>\` with your port, in the project folder on their machine."
  assert_line "  settings and nothing else. SSH keys, cloud credentials and"
  refute_output --partial "<box>"
  refute_output --partial "LIST"
  refute_output --partial "["
}

@test "section: no line of a render is wider than 78 columns, a command in backquotes is never cut" {
  local f
  for f in "$(_cleat_section_claude_md feature-branch-number-twelve "Windows machine, under WSL2" 0 1 "$(_cs_full)" 1)" \
           "$(_cleat_section_claude_md abcdefghijklmnopqrstuvwxyz01234 Mac 1 1 "$(_cs_full)" 1)"; do
    run awk 'length($0) > 78 { print "wide: " $0 }' <<< "$f"
    assert_output ""
    run awk '{ n = gsub(/`/, "`"); if (n % 2) print "cut: " $0 }' <<< "$f"
    assert_output ""
  done
}

@test "section: it never names trust, untrust, config or a trust switch" {
  # The one config it names is part of the file name ~/.gitconfig.
  run _cleat_section_claude_md dev "Linux machine" 0 1 "$(_cs_full)" 1
  refute_output --partial "trust"
  refute_output --regexp '(^|[ `(])config'
  refute_output --partial "CLEAT_TRUST"
  run _cleat_section_claude_md feat Mac 1 1 "$(_cs_full)" 1
  refute_output --partial "trust"
  refute_output --regexp '(^|[ `(])config'
}

@test "section: the layer follows the user's bytes and the host's own CLAUDE.md is left as it was" {
  printf 'MY GLOBAL RULES\nkeep this line\n' > "$HOME/.claude/CLAUDE.md"
  touch -t 202001020304 "$HOME/.claude/CLAUDE.md"
  cp -p "$HOME/.claude/CLAUDE.md" "$TEST_TEMP/host-before"
  local before
  before="$(_path_mtime "$HOME/.claude/CLAUDE.md")"
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  _generate_kit_overlay "$CNAME"
  run sed -n '1,6p' "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output $'MY GLOBAL RULES\nkeep this line\n\n# ── Cleat session context ──\n\n# You are running inside Cleat'
  run cmp "$HOME/.claude/CLAUDE.md" "$TEST_TEMP/host-before"
  assert_success
  run _path_mtime "$HOME/.claude/CLAUDE.md"
  assert_output "$before"
}

@test "section: the layers stand in order: the user's, the section, box notes, provisioning, the kit" {
  printf 'MY GLOBAL RULES\n' > "$HOME/.claude/CLAUDE.md"
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  _generate_kit_overlay "$CNAME"
  run awk '/^MY GLOBAL RULES$/{u=NR} /Cleat session context/{s=NR} /Cleat box notes/{n=NR} /Cleat box provisioning/{p=NR} END{exit !(u && s && n && p && u < s && s < n && n < p)}' \
    "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_success
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run awk '/^MY GLOBAL RULES$/{u=NR} /Cleat session context/{s=NR} /Cleat box notes/{n=NR} /Cleat box provisioning/{p=NR} /Cleat kit:/{k=NR} END{exit !(u && s && n && p && k && u < s && s < n && n < p && p < k)}' \
    "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_success
  run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "1"
}

@test "section: switched off, the compose is byte for byte what the base composed, with a kit and without" {
  printf 'MY GLOBAL RULES\nkeep this line\n' > "$HOME/.claude/CLAUDE.md"
  printf '[claude]\ncleat-section = off\n' > "$CLEAT_GLOBAL_CONFIG"
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n/home/coder/.ssh\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  _generate_kit_overlay "$CNAME"
  run cmp "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" "$(_cs_fix base-vanilla.md)"
  assert_success
  _box_kit_write "$CNAME" "plan-big-execute-small"
  _generate_kit_overlay "$CNAME"
  run cmp "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md" "$(_cs_fix base-kit.md)"
  assert_success
}

@test "section: on, empty or a missing switch keeps the layer, any other value keeps it and says so once" {
  printf 'MY GLOBAL RULES\nkeep this line\n' > "$HOME/.claude/CLAUDE.md"
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  local v
  for v in "" "[claude]\ncleat-section = on\n" "[claude]\ncleat-section =\n" "[claude]\ncleat-section = no\n"; do
    printf "$v" > "$CLEAT_GLOBAL_CONFIG"
    _generate_kit_overlay "$CNAME"
    run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
    assert_output "1"
  done
  run _cleat_section_switch_warn
  assert_output --partial "[claude] cleat-section takes on or off. Keeping it on."
  _cleat_section_switch_warn > "$TEST_TEMP/w1"
  _cleat_section_switch_warn > "$TEST_TEMP/w2"
  run cat "$TEST_TEMP/w1" "$TEST_TEMP/w2"
  assert_equal "${#lines[@]}" 1
  printf '[claude]\ncleat-section = off\n' > "$CLEAT_GLOBAL_CONFIG"
  _CLEAT_SECTION_WARNED=0
  run _cleat_section_switch_warn
  assert_output ""
}

@test "section: the facts come from the box's mounts, never from the caps of this launch" {
  # A declined recreate: the box was made with ssh and git, the config no
  # longer names them.
  ACTIVE_CAPS=()
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n/home/coder/.gitconfig\n/home/coder/.ssh\n/tmp/ssh-agent.sock\n/home/coder/.config/gh\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  assert_output --partial "settings, and: their git identity (~/.gitconfig, read only), their SSH keys"
  assert_output --partial "their SSH agent, their GitHub CLI login (gh)."
  refute_output --partial "Docker engine"
  # The reverse: the config names them, the box was made without them.
  ACTIVE_CAPS=(git ssh gh docker)
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  assert_output --partial "settings and nothing else."
  refute_output --partial "CLEAT_HOST_PROJECT"
}

@test "section: docker from its socket or from the workspace at its host path, env from this launch" {
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n/var/run/docker.sock\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  assert_output --partial "mounted at \$CLEAT_HOST_PROJECT, its path on their"
  assert_output --partial "settings, and: their Docker engine (containers you start run on their"
  # A remote engine: no socket, the workspace at its host path all the same.
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'"$TEST_TEMP/project"$'\n'
  _RESOLVED_ENV_ARGS=(-e "A=1")
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  assert_output --partial "mounted at \$CLEAT_HOST_PROJECT, its path on their"
  assert_output --partial "environment variables they set for this project."
  _RESOLVED_ENV_ARGS=()
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  refute_output --partial "environment variables"
  refute_output --partial "CLEAT_HOST_PROJECT"
}

@test "section: a fork box is told of its copy, its docker mount is the copy's path" {
  _box_is_fork() { return 0; }
  _fork_dir() { printf '%s' "$TEST_TEMP/forks/copy"; }
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'"$TEST_TEMP/forks/copy"$'\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" feat
  run _cs_section
  assert_output --partial "- /workspace is a copy of the user's project made for this fork box."
  refute_output --partial "the user's real project folder"
  refute_output --partial "Their machine may use this folder too."
  assert_output --partial "mounted at \$CLEAT_HOST_PROJECT"
  assert_output --partial "/workspace/.cleat.work/feat/"
  assert_output --partial "\`cleat open --box feat <port>\`"
}

@test "section: the host system, the box name and the cage come from what the box is" {
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _is_macos() { return 0; }
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run _cs_section
  assert_output --partial "user's Mac. Claude Code runs"
  refute_output --partial "This box is caged"
  _is_macos() { return 1; }
  _is_wsl() { return 0; }
  _egress_fragment_resolution() { printf 'strict\nexample.com'; return 0; }
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" dev
  run _cs_section
  assert_output --partial "user's Windows machine, under WSL2. Claude Code runs"
  assert_output --partial "named dev: a Linux"
  assert_output --partial "- This box is caged: every connection goes through Cleat's egress gateway."
  _is_wsl() { return 1; }
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" dev
  run _cs_section
  assert_output --partial "user's Linux machine. Claude Code runs"
}

@test "section: mounts that cannot be read store no section" {
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  [ -f "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section" ]
  _emd_box_dests() { return 1; }
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run test -e "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  assert_failure
  _generate_kit_overlay "$CNAME"
  run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "0"
}

@test "section: a compose takes the stored text as it is: cleat kit and the egress refresh never resolve their own" {
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit"
  printf 'STORED BY THE LAST LAUNCH\n' > "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  ACTIVE_CAPS=()
  mock_docker_ps "$CNAME"
  mock_docker_ps_a "$CNAME"
  _container_has_kit_mounts() { return 0; }
  _box_has_live_agent() { return 1; }
  run cmd_kit plan-big-execute-small <<< "y"
  assert_success
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial $'# ── Cleat session context ──\n\nSTORED BY THE LAST LAUNCH'
  printf 'STORED AGAIN\n' > "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  container_exists() { return 0; }
  _egress_fragment_refresh "$CNAME"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output --partial "STORED AGAIN"
  refute_output --partial "STORED BY THE LAST LAUNCH"
}

@test "section: a stored text that is a link or over 8 KiB adds no layer" {
  mkdir -p "$CLEAT_RUN_DIR/$CNAME/kit"
  printf 'ELSEWHERE\n' > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  _generate_kit_overlay "$CNAME"
  run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "0"
  rm -f "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  head -c 8193 /dev/zero | tr '\0' 'x' > "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  _generate_kit_overlay "$CNAME"
  run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "0"
}

@test "section: a project .cleat cannot switch the section off" {
  mkdir -p "$TEST_TEMP/project"
  printf '[claude]\ncleat-section = off\n' > "$TEST_TEMP/project/.cleat"
  _cs_dests $'/home/coder/.claude/CLAUDE.md\n'
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  _generate_kit_overlay "$CNAME"
  run grep -c "Cleat session context" "$CLEAT_RUN_DIR/$CNAME/kit/CLAUDE.md"
  assert_output "1"
}

@test "section: a launch writes it from the mounts its check of the kit mask read, with no docker call of its own" {
  printf '/home/coder/.claude/CLAUDE.md\n/home/coder/.ssh\n' > "$DOCKER_MOCK_DIR/inspect_output"
  _BOX_MOUNTS_OF=""
  _container_has_kit_mounts "$CNAME"
  local before
  before="$(wc -l < "$DOCKER_CALLS")"
  _cleat_section_write "$CNAME" "$TEST_TEMP/project" main
  run wc -l < "$DOCKER_CALLS"
  assert_equal "$((output))" "$((before))"
  run _cs_section
  assert_output --partial "settings, and: their SSH keys (~/.ssh, read only)."
}

# Round L (Y16): the section's writer and the compose of one launch take the
# cage answer once. A caged launch of each path makes as many docker calls
# with the section on as with it off. The cage is stood in for by its pieces
# outside this answer, the same way for both counts.
_l7_caged() {
  _EGRESS_ENFORCING=1
  _egress_resolve() { _EG_MODE=strict; _EG_HOSTS="a.example"; return 0; }
  _egress_label_read() { docker inspect --format '{{index .Config.Labels "sh.cleat.egress-hash"}}' "$1" >/dev/null 2>&1; _EG_LABEL_SET=1; return 0; }
  _egress_require() { return 0; }
  _egress_engine_kind() { printf 'desktop-macos'; }
  _daemon_up() { return 0; }
  _egress_start_gateway() { return 0; }
  _egress_precreate_check() { return 0; }
  _egress_image_has_relay() { return 0; }
  _egress_gateway_image_ensure() { return 0; }
  _egress_mark_creating() { return 0; }
  _egress_sock_volume_create() { return 0; }
  _egress_render_policy() { return 0; }
  _egress_gateway_run() { return 0; }
  _egress_refuse_before_teardown() { return 0; }
  _egress_recreate_offer() { return 1; }
  _egress_unstart() { return 0; }
  _egress_teardown() { return 0; }
  _maybe_run_setup() { return 0; }
  _maybe_gate_on_disk_fill() { return 0; }
  exec_claude() { return 0; }
  _print_summary_block() { return 0; }
}
_l7_count() {                            # <on|off> <verb>
  printf '[claude]\ncleat-section = %s\n' "$1" > "$CLEAT_GLOBAL_CONFIG"
  : > "$DOCKER_CALLS"
  ( "$2" "$TEST_TEMP/project" ) >/dev/null 2>&1 || true
  wc -l < "$DOCKER_CALLS" | tr -d ' '
}

@test "section: a caged launch makes no docker call more with the section on than off, on each path" {
  local v on off labels
  _l7_caged
  mock_docker_images "cleat"
  printf '/workspace\n/home/coder/.claude/CLAUDE.md\n' > "$DOCKER_MOCK_DIR/inspect_output"
  for v in cmd_start cmd_resume cmd_claude cmd_run; do
    if [ "$v" = cmd_run ]; then mock_docker_ps ""; mock_docker_ps_a ""; else mock_docker_ps "$CNAME"; mock_docker_ps_a "$CNAME"; fi
    _BOX_MOUNTS_OF=""
    off="$(_l7_count off "$v")"
    _BOX_MOUNTS_OF=""
    on="$(_l7_count on "$v")"
    labels="$(grep -c 'Labels "sh.cleat.egress-hash"' "$DOCKER_CALLS" || true)"
    # The box the stub runs never shows in its list, so the create reads no
    # label: the count of its other calls is compared all the same.
    [ "$v" != cmd_run ] || labels=1
    run printf '%s on %s off %s labels %s' "$v" "$on" "$off" "$labels"
    assert_output "$v on $off off $off labels 1"
  done
}

@test "section: the create of a caged box takes the cage answer again after the box exists" {
  # The compose before the create reads no label (there is no box yet). The
  # create makes the label, so its section takes the answer again. Here the
  # box the create made carries no label of a cage, which the section must
  # then say, whatever the compose before it was told.
  _l7_caged
  _egress_label_read() { _EG_LABEL_SET=0; return 0; }
  mock_docker_images "cleat"
  mock_docker_ps ""
  mock_docker_ps_a ""
  # After the mocks, which set their own: the box is there once it was run.
  container_exists() { grep -q '^docker run -d ' "$DOCKER_CALLS" 2>/dev/null; }
  printf '[claude]\ncleat-section = on\n' > "$CLEAT_GLOBAL_CONFIG"
  : > "$DOCKER_CALLS"
  ( cmd_run "$TEST_TEMP/project" ) >/dev/null 2>&1 || true
  run grep -c '^docker run -d ' "$DOCKER_CALLS"
  assert_output "1"
  run cat "$CLEAT_RUN_DIR/$CNAME/kit/.cleat-section"
  assert_output --partial "This session runs in a Cleat box named main"
  refute_output --partial "This box is caged"
}

# ── On a Mac a box has a Claude folder of its own ───────────────────────────
#
# Launches of the real binary, each from a home folder made fresh at one path
# (home_launch). The session key is the one of the launch's own project.

_OWN_MODES="plain named fork caged git ssh gh hooks docker env caps"

_own_key() {                             # <mode>
  local box=main
  case "$1" in named|fork) box=b2 ;; esac
  HOME="$HL_HOME" _derive_project_session_key "$HL_PROJECT" "$box"
}

_own_audit() {                           # <out> <mode>
  local ws="$HL_PROJECT"
  if [ "$2" = fork ]; then ws="$HL_HOME/.config/cleat/forks/$HL_CNAME"; fi
  _box_shape_audit "$(cat "$1/line")" "$HL_HOME" "$HL_CNAME" "$(_own_key "$2")" "$ws"
}

# The arguments of -v and -e of a recorded line, one a row, in order.
_own_args() {                            # <out>
  local tok prev=""
  set -f
  for tok in $(cat "$1/line"); do
    case "$prev" in -v | -e) printf '%s %s\n' "$prev" "$tok" ;; esac
    prev="$tok"
  done
  set +f
}

@test "own home: no box made on a Mac is given the host's Claude folder or a file inside a host folder" {
  local mode
  use_docker_stub
  pin_host_mac
  for mode in $_OWN_MODES; do
    home_launch "$CLI" "$mode" "$TEST_TEMP/own-$mode"
    run _own_audit "$TEST_TEMP/own-$mode" "$mode"
    assert_success
    assert_output ""
  done
}

@test "own home: a box made on a Mac gets every bind of a Linux box but the one of the folder and three more" {
  local mode run want cli="$CLI"
  use_docker_stub
  # One host for both, so the two lines differ in the shape alone.
  pin_host_mac
  pin_box_linux_cli
  for mode in plain caps named fork caged; do
    home_launch "$CLI" "$mode" "$TEST_TEMP/lx-$mode"
    home_launch "$cli" "$mode" "$TEST_TEMP/mac-$mode"
    run="$HL_HOME/.config/cleat/run/$HL_CNAME"
    _own_args "$TEST_TEMP/lx-$mode" > "$TEST_TEMP/lx"
    _own_args "$TEST_TEMP/mac-$mode" > "$TEST_TEMP/mac"
    want="$(printf '< %s\n' "-v $HL_HOME/.claude:/home/coder/.claude"
      printf '> %s\n' "-v $run/home/plans:/home/coder/.claude/plans" \
        "-v $HL_HOME/.config/cleat/login:/home/coder/.cleat-login" \
        "-e CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-login")"
    run grep '^[<>]' <<< "$(diff "$TEST_TEMP/lx" "$TEST_TEMP/mac")"
    assert_output "$want"
  done
}

@test "own home: the guard over the mounts names each fault it is there for" {
  local h="$TEST_TEMP/g/home" ws="$TEST_TEMP/g/p" r ok line fault want
  r="$h/.config/cleat/run/cleat-x"
  mkdir -p "$h/.claude/plugins" "$h/.claude/projects/k" "$h/.claude/skills" "$r/settings" "$r/hookbridge" "$ws"
  : > "$r/settings/settings.json"
  : > "$r/settings/project-settings.json"
  : > "$h/.claude/settings.json"
  ln -s "$h/.claude" "$TEST_TEMP/g/link"
  ln -s "$h/.claude/skills" "$TEST_TEMP/g/skills"
  ln -s "$TEST_TEMP/g/link/settings.json" "$TEST_TEMP/g/file"
  ok="docker run -v $ws:/workspace -v $r/settings/settings.json:/home/coder/.claude/settings.json"
  ok="$ok -v $h/.claude/plugins:/home/coder/.claude/plugins:ro -v $h/.claude/projects/k:/home/coder/.claude/projects/-workspace"
  ok="$ok -v $r/settings/project-settings.json:/workspace/.claude/settings.json -v $ws:$ws"
  run _box_shape_audit "$ok cleat" "$h" cleat-x k "$ws"
  assert_output ""
  while IFS='|' read -r fault want; do
    run _box_shape_audit "$ok $fault cleat" "$h" cleat-x k "$ws"
    assert_line "$want"
  done <<ROWS
-v $r/base:/home/coder/.claude|G1 $r/base is bound at /home/coder/.claude
--mount type=bind,source=$r/base,target=/mnt/m|G0 a bind is written as --mount
--mount=type=bind,source=$r/base,target=/mnt/m|G0 a bind is written as --mount
--volume $r/base:/mnt/v|G0 a bind is written as --volume
--volume=$r/base:/mnt/v|G0 a bind is written as --volume
-v=$r/base:/mnt/v|G0 a bind is written as -v
-v $r/base:/home/coder/.claude/|G1 $r/base is bound at /home/coder/.claude
-v $TEST_TEMP/g/skills:/mnt/l:ro|G3 $TEST_TEMP/g/skills leads into the host's Claude folder
-v $TEST_TEMP/g/link/projects:/mnt/l:ro|G3 $TEST_TEMP/g/link/projects leads into the host's Claude folder
-v $TEST_TEMP/g/file:/mnt/f:ro|G3 $TEST_TEMP/g/file leads into the host's Claude folder
-v $h/.claude:/mnt/x|G2 the host's Claude folder is bound at /mnt/x
-v $TEST_TEMP/g/link:/mnt/y:ro|G2 the host's Claude folder is bound at /mnt/y
-v $h/.claude/plugins:/mnt/p|G3 plugins is writable
-v $h/.claude/projects:/mnt/a:ro|G3 $h/.claude/projects is bound
-v $h/.claude/skills:/mnt/s:ro|G3 $h/.claude/skills is bound
-v $r/settings/settings.json:/workspace/x.json|G4 the file /workspace/x.json lies in the writable /workspace
-v $r/settings/settings.json:/workspace/.claude/settings.json|G4 the file /workspace/.claude/settings.json lies in the writable /workspace
-v $r/settings:$ws/sub|G5 $ws/sub lies under the workspace at its host path
-v $r/settings:${ws%/*}|G5 ${ws%/*} lies over the workspace at its host path
-v $r:/mnt/r|G6 $r holds the folder of the hook bridge
-v $r/hookbridge:/mnt/h:ro|G6 $r/hookbridge is in the folder of the hook bridge
ROWS
  run _box_shape_audit "" "$h" cleat-x k "$ws"
  assert_output "no docker run line"
}

@test "own home: plans is a folder of the box's own on a Mac and is not made on Linux" {
  mock_docker_images "cleat"
  pin_host_mac
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$CNAME" "-v $CLEAT_RUN_DIR/$CNAME/home/plans:/home/coder/.claude/plans "
  assert_success
  run test -d "$CLEAT_RUN_DIR/$CNAME/home/plans"
  assert_success
  # A link in the place of the folder is never written through.
  rmdir "$CLEAT_RUN_DIR/$CNAME/home/plans"
  mkdir -p "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$CLEAT_RUN_DIR/$CNAME/home/plans"
  _generate_home_overlay "$CNAME" "$TEST_TEMP/project" k
  run test -L "$CLEAT_RUN_DIR/$CNAME/home/plans"
  assert_failure
  pin_box_linux
  rmdir "$CLEAT_RUN_DIR/$CNAME/home/plans"
  : > "$DOCKER_CALLS"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run test -e "$CLEAT_RUN_DIR/$CNAME/home/plans"
  assert_failure
  run assert_docker_run_lacks "$CNAME" "/home/coder/.claude/plans"
  assert_success
}

@test "host global config: on a Mac the note says which box could write the file" {
  printf '{}\n' > "$HOME/.claude/.config.json"
  pin_host_mac
  run _maybe_note_host_global_config
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Cleat never creates it. A box of an older Cleat could write it."
  assert_line --index 2 "    Read it before you run claude on this machine."
  # A box made before still has the folder.
  mock_docker_ps_filter "cleat-x-0f459ff8" "name=^cleat-" "volume=/home/coder/.claude"
  _OLD_BOXES_READ=""
  run _maybe_note_host_global_config
  # The whole warning is amber.
  assert_line --index 1 --partial "$(echo -e "${AMBER}")Cleat never creates it."
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 1 "    Cleat never creates it. A box of an older Cleat can still write it."
  assert_line --index 2 "    Read it before you run claude on this machine."
  # On Linux every box can.
  pin_box_linux
  run _maybe_note_host_global_config
  assert_output --partial "A box can write that file and Cleat cannot mask it."
}

# ── A name of the Claude folder that is a link ──────────────────────────────
#
# On Linux and WSL2 a box mounts the user's ~/.claude and is given something of
# its own at 35 names of it. A launch refuses while one of them is a link.

_CN_NAMES="settings.json projects history.jsonl CLAUDE.md agents commands skills plugins
file-history paste-cache uploads backups shell-snapshots session-env daemon seed-admin sessions tasks jobs hooks
workflows routines rules output-styles themes cowork_plugins project-settings local-settings local
scheduled_tasks.json launch.json loop.md keybindings.json settings.local.json daemon.json"

# The look alone, without the colours.
_cn_look() {
  local rc=0
  _claude_names_no_link > "$TEST_TEMP/cn.out" 2>&1 || rc=$?
  sed $'s/\033\\[[0-9;]*m//g' "$TEST_TEMP/cn.out"
  return "$rc"
}

# The first <n> names as links, every other one gone.
_cn_links() {                            # <n>
  local n i=0
  rm -rf "$HOME/.claude"
  mkdir -p "$HOME/.claude"
  for n in $_CN_NAMES; do
    [[ $i -lt $1 ]] || break
    ln -s "$TEST_TEMP/gone" "$HOME/.claude/$n"
    i=$((i + 1))
  done
}

@test "claude names: a launch refuses each name of the Claude folder that is a link, whatever it leads to" {
  pin_box_linux
  local n to seen=0
  mkdir -p "$TEST_TEMP/a-folder"
  echo mine > "$TEST_TEMP/a-file"
  for n in $_CN_NAMES; do
    for to in a-file a-folder nowhere; do
      _cn_links 0
      ln -s "$TEST_TEMP/$to" "$HOME/.claude/$n"
      run _cn_look
      assert_failure 1
      assert_line --index 0 "  ✖ ~/.claude/$n is a link. A box could replace it."
      assert_line --index 1 "    Not your link? Read what it leads to before anything else."
      assert_line --index 2 "    Yours? Put a real file or folder in its place, then rerun."
      assert_equal "${#lines[@]}" 3
      seen=$((seen + 1))
    done
  done
  assert_equal "$seen" 105
}

@test "claude names: real files and folders pass, with links inside a folder too" {
  pin_box_linux
  local n
  _cn_links 0
  run _cn_look
  assert_success
  assert_output ""
  for n in $_CN_NAMES; do
    case "$n" in
      *.*) echo mine > "$HOME/.claude/$n" ;;
      *) mkdir "$HOME/.claude/$n"; ln -s "$TEST_TEMP/gone" "$HOME/.claude/$n/linked" ;;
    esac
  done
  run _cn_look
  assert_success
  assert_output ""
}

@test "claude names: the other linked names stand in one row that ends in a count where it is full" {
  pin_box_linux
  local n row names more
  _cn_links 2
  run _cn_look
  assert_failure 1
  assert_line --index 0 "  ✖ ~/.claude/settings.json is a link. A box could replace it."
  assert_line --index 1 "    Links there too: projects"
  _cn_links 5
  run _cn_look
  assert_line --index 1 "    Links there too: projects, history.jsonl, CLAUDE.md, agents"
  _cn_links 35
  run _cn_look
  assert_line --index 1 "    Links there too: projects, history.jsonl, CLAUDE.md, agents and 30 more"
  # However many there are, the row is no wider than 78 columns and each name
  # is in it or in its count.
  for (( n = 2; n <= 35; n++ )); do
    _cn_links "$n"
    run _cn_look
    assert_failure 1
    assert_equal "${#lines[@]}" 4
    row="${lines[1]#    Links there too: }"
    more=0
    case "$row" in *" more") more="${row% more}"; more="${more##* and }"; row="${row% and *}" ;; esac
    names="${row//[^,]/}"
    assert_equal "$n: $(( ${#names} + 1 + more ))" "$n: $(( n - 1 ))"
    run awk 'length($0) > 78' <<< "$(printf '%s\n' "${lines[@]}")"
    assert_output ""
  done
}

@test "claude names: a row takes the last name that fits and no more" {
  pin_box_linux
  local n row
  # The row of these is 78 columns wide.
  _cn_links 0
  for n in settings.json file-history paste-cache shell-snapshots daemon hooks; do
    ln -s "$TEST_TEMP/gone" "$HOME/.claude/$n"
  done
  run _cn_look
  row="    Links there too: file-history, paste-cache, shell-snapshots, daemon, hooks"
  assert_line --index 1 "$row"
  ln -s "$TEST_TEMP/gone" "$HOME/.claude/loop.md"
  run _cn_look
  assert_line --index 1 "    Links there too: file-history, paste-cache, shell-snapshots and 3 more"
}

@test "claude names: a running spinner is cleared before the refusal" {
  pin_box_linux
  _spin_clear() { echo "CLEARED"; }
  _cn_links 1
  run _cn_look
  assert_failure 1
  assert_line --index 0 "CLEARED"
  _cn_links 0
  run _cn_look
  assert_success
  assert_output ""
}

@test "claude names: a host whose boxes have a Claude folder of their own refuses none" {
  pin_host_mac
  _BOX_CLAUDE_OWN=""
  _cn_links 35
  run _cn_look
  assert_success
  assert_output ""
}

@test "claude names: the look and the mounts of a box name the same 35 targets" {
  pin_box_linux
  local n t seen=0
  mock_docker_images "cleat"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  t="$(docker_run_line_for "$CNAME" | grep -oE ' [^ ]+:/home/coder/[.]claude/[^: ]+' | sed 's|.*:/home/coder/[.]claude/||' | sort -u)"
  for n in $t; do
    case "$n" in projects/*) continue ;; esac
    _cn_links 0
    ln -s "$TEST_TEMP/gone" "$HOME/.claude/$n"
    run _cn_look
    assert_failure 1
    assert_line --index 0 "  ✖ ~/.claude/$n is a link. A box could replace it."
    seen=$((seen + 1))
  done
  assert_equal "$seen" 35
}
