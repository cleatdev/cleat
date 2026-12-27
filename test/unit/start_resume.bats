#!/usr/bin/env bats
load "../setup"
setup() {
  _common_setup
  use_docker_stub
  source_cli
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
}
teardown() {
  # The process that stands for a session of another terminal. A run
  # that is read through a pipe would wait for it.
  [ -z "${OB_PID:-}" ] || kill "$OB_PID" 2>/dev/null || true
  _common_teardown
}

@test "start: full flow: builds, runs, execs with --dangerously-skip-permissions" {
  mkdir -p "$TEST_TEMP/project"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  run docker_build_calls
  assert_output --partial "docker build"
  run docker_run_calls
  assert_output --partial "docker run"
  run assert_docker_exec_has "--dangerously-skip-permissions"
  assert_success
}

@test "start: restarts stopped container instead of creating new" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }  # container exists but NOT running
  mock_docker_ps_a "$cname"
  # Settings overlay must exist or stale-mount check triggers recreation
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"

  run cmd_start "$TEST_TEMP/project"
  assert_output --partial "Container started"
  run docker_calls
  assert_output --partial "docker start $cname"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "start: skips build when image exists" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  run cmd_start "$TEST_TEMP/project"
  run docker_build_calls
  refute_output --partial "docker build"
}

@test "start: does not re-run if container already running" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"

  run cmd_start "$TEST_TEMP/project"
  run docker_run_calls
  refute_output --partial "docker run"
}

@test "resume: creates container when none exists and continues" {
  # Session files live on the host and survive cleat rm, so cleat resume
  # now auto-creates a fresh container instead of erroring out. Claude is
  # launched with --continue so the user picks up where they left off.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "No container for this project. Creating fresh"
  # docker run was invoked (container creation happened).
  run grep "^docker run" "$DOCKER_CALLS"
  assert_success

  rm -rf "$CLEAT_RUN_DIR/${cname}/settings" "$CLEAT_RUN_DIR/${cname}/hooks"
}

@test "resume: restarts stopped container with --continue" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }  # container exists but NOT running
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"

  run cmd_resume "$TEST_TEMP/project"
  assert_output --partial "Session resumed"
  run assert_docker_exec_has "--continue"
  assert_success
  run assert_docker_exec_has "--dangerously-skip-permissions"
  assert_success
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "resume: folds an in-box login from another box into a stopped box (login once, every box)" {
  # cmd_resume must refresh the per-project claude.json before docker start,
  # exactly like cmd_start, so a login done in another box carries in on resume
  # too. Without the cmd_resume-side call this assertion fails while every other
  # test stays green (the cmd_start test cannot see a resume-only regression).
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  rm -f "${HOME}/.claude.json"
  mkdir -p "$CLEAT_PROJECTS_DIR/box-login-elsewhere"
  echo '{"oauthAccount":{"emailAddress":"resume@login.dev"},"userID":"ur"}' > "$CLEAT_PROJECTS_DIR/box-login-elsewhere/claude.json"
  local key
  key="$(_derive_project_session_key "$TEST_TEMP/project" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  echo '{"projects":{}}' > "$CLEAT_PROJECTS_DIR/$key/claude.json"

  run cmd_resume "$TEST_TEMP/project"
  assert_output --partial "Session resumed"
  run jq -r '.oauthAccount.emailAddress' "$CLEAT_PROJECTS_DIR/$key/claude.json"
  assert_output "resume@login.dev"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "resume: attaches to running container without restarting" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"

  run cmd_resume "$TEST_TEMP/project"
  run docker_calls
  refute_output --partial "docker start"
  run assert_docker_exec_has "--continue"
  assert_success
}

@test "start: docker start failure does not orphan spinner (set -e safe)" {
  # Regression test: when docker start fails under set -euo pipefail,
  # the spinner must be stopped and not left running in the background.
  # The actual binary runs with set -e (unlike sourced tests).
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  export DOCKER_EXIT_CODE=1  # docker start will fail

  run cmd_start "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Container failed to start"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "start: docker start failure shows docker error and recovery hint" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  export DOCKER_EXIT_CODE=1
  export DOCKER_STDERR="Error response from daemon: network bridge not found"

  run cmd_start "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Container failed to start"
  assert_output --partial "network bridge not found"
  assert_output --partial "cleat rm"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "start: a no at Remove container and start fresh keeps the container and says so. Enter takes the default, which is yes" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  export DOCKER_EXIT_CODE=1
  _is_tty() { return 0; }
  # Every docker call fails here, the read of the box's labels too. What a
  # failed read refuses is held in egress_require.bats.
  _egress_refuse_before_teardown() { return 0; }
  # A no: the command ends there with one line that says what was kept.
  run cmd_start "$TEST_TEMP/project" <<< "n"
  assert_failure
  assert_output --partial "    Remove container and start fresh? [Y/n] "
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial "▸ Kept $cname. Run cleat rm then cleat to start fresh."
  refute_output --partial "Removed"
  # Every recorded call begins with the word docker.
  run grep -c "^docker rm " "$DOCKER_CALLS"
  assert_output 0
  # The end of input is a no as well.
  run cmd_start "$TEST_TEMP/project" < /dev/null
  assert_failure
  refute_output --partial "Removed"
  # Enter: the default is yes and the container goes.
  run cmd_start "$TEST_TEMP/project" <<< ""
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --partial "✔ Removed $cname."
  refute_output --partial "Kept"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "resume: docker start failure shows helpful error with reason" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  export DOCKER_EXIT_CODE=1
  export DOCKER_STDERR="Error response from daemon: OCI runtime create failed"

  run cmd_resume "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Container failed to start"
  assert_output --partial "OCI runtime create failed"
  assert_output --partial "cleat rm"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "start: stale mounts auto-recreate container after reboot" {
  # After host reboot, /tmp is cleared: settings overlay dir is gone.
  # cmd_start should detect this and silently recreate instead of failing.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  # Do NOT create settings overlay dir, simulates post-reboot state

  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Recreating container"
  assert_output --partial "host paths changed"
  # Should have removed old container and created new one via docker run
  run docker_calls
  assert_output --partial "docker rm -f $cname"
  assert_output --partial "docker run"
  refute_output --partial "docker start $cname"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings" "$CLEAT_RUN_DIR/${cname}/clip"
}

@test "resume: stale mounts auto-recreate and continue (sessions live on host)" {
  # After paths rotate (reboot, partial /tmp cleanup, SSH-socket rotation),
  # resume can't docker-start the stale container, but sessions live on the
  # host, so it recreates transparently and continues with --continue instead
  # of erroring out and dead-ending the user.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  # Do NOT create settings overlay dir, simulates post-reboot state

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Recreating container"
  assert_output --partial "host paths changed"
  run docker_calls
  assert_output --partial "docker rm -f $cname"
  assert_output --partial "docker run"
  refute_output --partial "docker start $cname"
  run assert_docker_exec_has "--continue"
  assert_success
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings" "$CLEAT_RUN_DIR/${cname}/clip"
}

# ── _container_bind_sources_present (vanished bind-source detection) ──────────
# Detects when a baked-in bind-mount source no longer exists on the host, so the
# caller can recreate instead of letting `docker start` abort with an opaque OCI
# "not a directory" error. The headline trigger is the macOS SSH agent socket,
# whose launchd path rotates on every reboot.

@test "bind-sources: present when every bind source exists on the host" {
  touch "$TEST_TEMP/sock"
  mock_docker_inspect "$(printf 'bind|%s\nbind|%s\n' "$TEST_TEMP" "$TEST_TEMP/sock")"
  run _container_bind_sources_present "cleat-x"
  assert_success
}

@test "bind-sources: stale when a bind source has vanished (rotated SSH socket)" {
  # The launchd SSH-agent socket dir is regenerated each reboot, so the recorded
  # source path no longer resolves on the host.
  mock_docker_inspect "$(printf 'bind|%s\nbind|%s\n' \
    "$TEST_TEMP" "$TEST_TEMP/run/com.apple.launchd.GONE/Listeners")"
  run _container_bind_sources_present "cleat-x"
  assert_failure
}

@test "bind-sources: ignores non-bind mounts (volumes/tmpfs have no host source)" {
  # A volume Source under docker's internal dir won't exist on the host, but a
  # non-bind mount must NEVER be treated as a vanished source.
  mock_docker_inspect "$(printf 'volume|%s\ntmpfs|\n' "/var/lib/docker/volumes/x/_data")"
  run _container_bind_sources_present "cleat-x"
  assert_success
}

# ── _history_bind_in_session_dir (boxes created before the history store) ─────
# A box whose recorded input history source sits inside its recorded session-dir
# source mounts a name the box can replace, so the start recreates it once.

@test "history bind: legacy when its source sits inside the session-dir source" {
  local s="$HOME/.claude/projects/proj-12345678"
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$s/history.jsonl" "$s")"
  run _history_bind_in_session_dir "cleat-x"
  assert_success
}

@test "history bind: not legacy for the host-only store" {
  local s="$HOME/.claude/projects/proj-12345678"
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$CLEAT_HISTORY_DIR/proj-12345678/history.jsonl" "$s")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
}

@test "history bind: not legacy with no history mount, an empty inspect or bind|src blob lines" {
  local s="$HOME/.claude/projects/proj-12345678"
  mock_docker_inspect "$(printf 'S%s\n' "$s")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
  mock_docker_inspect "$(printf 'H%s\n' "$s/history.jsonl")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
  mock_docker_inspect ""
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
  # The sibling checks' line shape never reads as a history or session line.
  mock_docker_inspect "$(printf 'bind|%s\nbind|%s\n' "$s/history.jsonl" "$s")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
  # An unreadable inspect fails open, like the siblings.
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$s/history.jsonl" "$s")"
  DOCKER_EXIT_CODE=1 run _history_bind_in_session_dir "cleat-x"
  assert_failure
}

@test "history bind: paths holding | spaces and glob characters compare literally" {
  local s="$TEST_TEMP/a b|c"
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$s/history.jsonl" "$s")"
  run _history_bind_in_session_dir "cleat-x"
  assert_success
  # As patterns these session sources would match; as paths they do not.
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$TEST_TEMP/pX/history.jsonl" "$TEST_TEMP/p*")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
  mock_docker_inspect "$(printf 'H%s\nS%s\n' "$TEST_TEMP/p1/history.jsonl" "$TEST_TEMP/p[1]")"
  run _history_bind_in_session_dir "cleat-x"
  assert_failure
}

# Docker auto-creates a deleted file bind source as a directory, as for the
# per-project claude.json. The start must recreate rather than hit OCI.
@test "overlay intact: a directory at the history store source forces a recreate" {
  mkdir -p "$CLEAT_RUN_DIR/cleat-x/settings"
  mkdir -p "$CLEAT_HISTORY_DIR/proj-12345678/history.jsonl"
  mock_docker_inspect "$CLEAT_HISTORY_DIR/proj-12345678/history.jsonl"
  run _settings_overlay_intact "cleat-x"
  assert_failure
  rm -rf "$CLEAT_HISTORY_DIR/proj-12345678/history.jsonl"
  : > "$CLEAT_HISTORY_DIR/proj-12345678/history.jsonl"
  run _settings_overlay_intact "cleat-x"
  assert_success
}

@test "no arguments to main defaults to start" {
  mock_docker_images "cleat"
  run bash -c '
    export DOCKER_PS_OUTPUT="" DOCKER_PS_A_OUTPUT="" DOCKER_IMAGES_OUTPUT="cleat"
    export DOCKER_CALLS="'"$DOCKER_CALLS"'" PATH="'"$MOCK_BIN"':$PATH"
    source "'"$CLI"'"
    _host_clip_cmd() { echo ""; }
    check_for_update() { true; }
    check_drift() { true; }
    _resolve_config_drift() { true; }
    main
  '
  run docker_run_calls
  assert_output --partial "docker run"
}

# ── Resume target: conversation and model (B14) ─────────────────────────────

_rs_mine="11111111-1111-4111-8111-111111111111"
_rs_other="22222222-2222-4222-8222-222222222222"

# A minimal transcript in Claude Code 2.1.270's shape. $1 dir, $2 id, $3 the
# assistant model, $4 the cost-state usage key (what the run really ran).
_rs_conv() {
  mkdir -p "$1"
  printf '%s\n' \
    '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"hi"},"uuid":"u1","timestamp":"2026-09-13T10:00:00.000Z","entrypoint":"cli","sessionId":"'"$2"'"}' \
    '{"parentUuid":"u1","isSidechain":false,"message":{"id":"m1","type":"message","role":"assistant","model":"'"$3"'","content":[{"type":"text","text":"ok"}]},"type":"assistant","uuid":"u2","timestamp":"2026-09-13T10:00:01.000Z","entrypoint":"cli","sessionId":"'"$2"'"}' \
    '{"type":"cost-state","sessionId":"'"$2"'","modelUsage":{"'"$4"'":{"inputTokens":1}}}' > "$1/$2.jsonl"
}

@test "resume: names the newest saved conversation instead of passing --continue" {
  mkdir -p "$TEST_TEMP/project"
  local cname sdir
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  sdir="$(_sessions_key_dir "$TEST_TEMP/project" main)"
  _rs_conv "$sdir" "$_rs_other" claude-sonnet-5 claude-sonnet-5
  touch -t 202601010000 "$sdir/$_rs_other.jsonl"
  _rs_conv "$sdir" "$_rs_mine" claude-sonnet-5 claude-sonnet-5

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  run assert_docker_exec_has "--dangerously-skip-permissions --resume $_rs_mine"
  assert_success
  run grep -F -- "--continue" "$DOCKER_CALLS"
  assert_failure
}

@test "resume: starts a new conversation when the only one is open in another terminal" {
  mkdir -p "$TEST_TEMP/project"
  local cname sdir
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  sdir="$(_sessions_key_dir "$TEST_TEMP/project" main)"
  _rs_conv "$sdir" "$_rs_other" claude-opus-5 "claude-opus-5[1m]"
  _box_live_session_ids() { printf '%s\n' "22222222-2222-4222-8222-222222222222"; }

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "open in another terminal. Starting a new one."
  run grep -E -- "--continue|--resume" "$DOCKER_CALLS"
  assert_failure
}

@test "resume: a live session with no saved conversation keeps --continue and says nothing" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  _box_live_session_ids() { printf '%s\n' "22222222-2222-4222-8222-222222222222"; }

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  refute_output --partial "open in another terminal"
  run assert_docker_exec_has "--dangerously-skip-permissions --continue"
  assert_success
}

@test "resume: a configured model suppresses the 1M carry (env pin or settings)" {
  # Claude Code loses [1m] only when no model is configured. With one configured,
  # its own restore is the user's choice (opusplan[1m] switches models by mode).
  mkdir -p "$TEST_TEMP/project/.claude"
  local cname sdir
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  sdir="$(_sessions_key_dir "$TEST_TEMP/project" main)"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 "claude-opus-5[1m]"

  _CLI_ENVS=("ANTHROPIC_MODEL=claude-sonnet-5")
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  run assert_docker_exec_has "--resume $_rs_mine"
  assert_success
  run grep -F -- "--model" "$DOCKER_CALLS"
  assert_failure

  _CLI_ENVS=()
  : > "$DOCKER_CALLS"
  printf '{\n  "model" : "opusplan[1m]"\n}\n' > "$TEST_TEMP/project/.claude/settings.local.json"
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  run assert_docker_exec_has "--resume $_rs_mine"
  assert_success
  run grep -F -- "--model" "$DOCKER_CALLS"
  assert_failure

  printf '{}' > "$TEST_TEMP/project/.claude/settings.local.json"
  : > "$DOCKER_CALLS"
  printf '{"env":{"ANTHROPIC_MODEL":"claude-sonnet-5"}}' > "$HOME/.claude/settings.json"
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  run grep -F -- "--model" "$DOCKER_CALLS"
  assert_failure
}

@test "resume pick: skips a transcript with no conversation, a sidechain and a claude -p session" {
  local sdir="$TEST_TEMP/sessions" a b c
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 claude-opus-5
  touch -t 202601010000 "$sdir/$_rs_mine.jsonl"
  a="33333333-3333-4333-8333-333333333333"
  b="44444444-4444-4444-8444-444444444444"
  c="55555555-5555-4555-8555-555555555555"
  printf '%s\n' '{"type":"custom-title","customTitle":"x","sessionId":"'"$a"'"}' > "$sdir/$a.jsonl"
  printf '%s\n' '{"parentUuid":null,"isSidechain":true,"type":"user","sessionId":"'"$b"'"}' > "$sdir/$b.jsonl"
  printf '%s\n' '{"parentUuid":null,"isSidechain":false,"type":"user","entrypoint":"sdk-cli","sessionId":"'"$c"'"}' > "$sdir/$c.jsonl"

  run _resume_pick_session "$sdir" ""
  assert_success
  assert_output "$_rs_mine"
}

@test "resume pick: never follows a symlinked transcript or a non-session file" {
  local sdir="$TEST_TEMP/sessions" link="66666666-6666-4666-8666-666666666666"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 claude-opus-5
  touch -t 202601010000 "$sdir/$_rs_mine.jsonl"
  _rs_conv "$TEST_TEMP/elsewhere" "$link" claude-opus-5 claude-opus-5
  ln -s "$TEST_TEMP/elsewhere/$link.jsonl" "$sdir/$link.jsonl"
  printf '%s\n' '{"parentUuid":null,"type":"user"}' > "$sdir/history.jsonl"

  run _resume_pick_session "$sdir" ""
  assert_output "$_rs_mine"
}

@test "resume carry: the 1M form only when the run recorded its usage under it" {
  local sdir="$TEST_TEMP/sessions"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 "claude-opus-5[1m]"
  run _resume_model_carry "$sdir/$_rs_mine.jsonl"
  assert_output "claude-opus-5[1m]"

  # Switched to Sonnet mid-conversation: the last assistant model has no 1M record.
  _rs_conv "$sdir" "$_rs_other" claude-sonnet-5 "claude-opus-5[1m]"
  run _resume_model_carry "$sdir/$_rs_other.jsonl"
  assert_output ""
}

@test "resume carry: skips a synthetic error message and refuses a malformed model id" {
  local sdir="$TEST_TEMP/sessions"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 "claude-opus-5[1m]"
  # A usage-limit reply is an assistant record with model <synthetic>.
  printf '%s\n' '{"parentUuid":"u2","isSidechain":false,"message":{"id":"x","type":"message","role":"assistant","model":"<synthetic>","content":[]},"type":"assistant","isApiErrorMessage":true}' >> "$sdir/$_rs_mine.jsonl"
  run _resume_model_carry "$sdir/$_rs_mine.jsonl"
  assert_output "claude-opus-5[1m]"

  _rs_conv "$sdir" "$_rs_other" 'claude-x;touch' 'claude-x;touch[1m]'
  run _resume_model_carry "$sdir/$_rs_other.jsonl"
  assert_output ""
}

@test "resume probe: reports only sessions whose process is alive with the recorded start time" {
  local d="$TEST_TEMP/sess" pr="$TEST_TEMP/proc"
  mkdir -p "$d" "$pr/101" "$pr/102" "$pr/104" "$pr/105"
  # Field 22 (starttime) is the 20th after "pid (comm) "; the comm holds ") ".
  printf '101 (cl) aude) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 11 0 555 0\n' > "$pr/101/stat"
  printf '102 (claude) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 11 0 555 0\n' > "$pr/102/stat"
  printf '104 (claude) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 11 0 888 0\n' > "$pr/104/stat"
  printf '105 (claude) S 1 1 1 0 -1 4194560 1 0 0 0 0 0 0 0 20 0 11 0 999 0\n' > "$pr/105/stat"
  printf '{"pid":101,"sessionId":"%s","procStart":"555"}' "$_rs_mine" > "$d/101.json"
  # pid reused after a restart: the start time does not match
  printf '{"pid":102,"sessionId":"33333333-3333-4333-8333-333333333333","procStart":"777"}' > "$d/102.json"
  # left behind by a SIGKILL: no process at all
  printf '{"pid":103,"sessionId":"44444444-4444-4444-8444-444444444444","procStart":"1"}' > "$d/103.json"
  # pretty-printed is read the same
  printf '{\n  "pid": 104,\n  "sessionId": "%s",\n  "procStart": "888"\n}\n' "$_rs_other" > "$d/104.json"
  # a symlink is never read through
  printf '{"pid":105,"sessionId":"55555555-5555-4555-8555-555555555555","procStart":"999"}' > "$TEST_TEMP/target.json"
  ln -s "$TEST_TEMP/target.json" "$d/105.json"

  run sh -c "$_RESUME_LIVE_PROBE" _ "$d" "$pr"
  assert_success
  assert_output "$(printf '%s\n%s' "$_rs_mine" "$_rs_other")"
}

@test "resume probe: box output that is not a session id is dropped" {
  mkdir -p "$TEST_TEMP/fakebin"
  printf '#!/bin/sh\nprintf "%%s\\n" "not-a-uuid" "%s" "\\$(touch x)" ""\n' "$_rs_mine" > "$TEST_TEMP/fakebin/docker"
  chmod +x "$TEST_TEMP/fakebin/docker"
  PATH="$TEST_TEMP/fakebin:$PATH" run _box_live_session_ids cleat-x
  assert_success
  assert_output "$_rs_mine"
}

@test "resume probe: a stalled box answer is bounded on a host with no timeout(1)" {
  # A stock Mac has no timeout or gtimeout. The probe only bounded itself when
  # `timeout` was on PATH, so a wedged docker exec hung cleat resume for as long
  # as it stalled. perl is on every Mac, and _run_bounded falls back to it.
  command -v perl >/dev/null 2>&1 || skip "needs perl for the fallback bound"
  command() {
    if [ "$1" = "-v" ] && { [ "$2" = "timeout" ] || [ "$2" = "gtimeout" ]; }; then return 1; fi
    builtin command "$@"
  }
  mkdir -p "$TEST_TEMP/fakebin"
  printf '#!/bin/sh\nexec sleep 15\n' > "$TEST_TEMP/fakebin/docker"
  chmod +x "$TEST_TEMP/fakebin/docker"
  _RESUME_PROBE_BOUND_S=1
  local t0=$SECONDS took
  PATH="$TEST_TEMP/fakebin:$PATH" run _box_live_session_ids cleat-x
  took=$(( SECONDS - t0 ))
  assert_success
  assert_output ""
  [ "$took" -le 10 ] || { echo "a probe bounded at 1s took ${took}s"; return 1; }
}

@test "resume pick skips a conversation that is reopening after an account switch" {
  # Terminal 1 is reopening $_rs_mine (the newest) after a live account switch:
  # a live kind=claude marker plus a valid handoff ticket naming its sid. cleat
  # resume in a second terminal must NOT open it (two writers on one transcript);
  # it opens the older $_rs_other instead. See _handoff_reopening_sids (5.7).
  mkdir -p "$TEST_TEMP/project"
  local cname sdir execid
  cname="$(container_name_for "$TEST_TEMP/project")"
  is_running() { return 1; }
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  sdir="$(_sessions_key_dir "$TEST_TEMP/project" main)"
  _rs_conv "$sdir" "$_rs_other" claude-sonnet-5 claude-sonnet-5
  touch -t 202601010000 "$sdir/$_rs_other.jsonl"
  _rs_conv "$sdir" "$_rs_mine" claude-sonnet-5 claude-sonnet-5   # newest

  # Mark $_rs_mine as reopening: a live marker and a ticket for its sid.
  execid="deadbeef1234cafe"
  printf 'kind=claude exec=%s\n' "$execid" > "$CLEAT_RUN_DIR/${cname}/.attached.$$"
  _handoff_ticket_write "$cname" "$execid" ready "$_rs_mine" default

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  run assert_docker_exec_has "--dangerously-skip-permissions --resume $_rs_other"
  assert_success
  run grep -F -- "--resume $_rs_mine" "$DOCKER_CALLS"
  assert_failure
}

# ── Round S: cleat resume [box] --id <id> (B-50, B-51) ─────────────────────
# main is run as the binary runs it. Every step after the parse that a wrong
# id must never reach says its name, so a test sees how far it got.
s_main_setup() {
  load "../lib/egress_fixtures"
  S_P="$HOME/proj"; mkdir -p "$S_P"; cd "$S_P"
  _maybe_prompt_cli_update() { echo "STEP:update-offer"; }
  _maybe_warn_multiple_installs() { :; }
  _ensure_daemon() { echo "STEP:daemon"; }
  _maybe_sweep_idle_boxes() { echo "STEP:sweep:$#:$*"; }
  _maybe_check_docker_pressure() { :; }
  _maybe_show_release_highlight() { :; }
  _maybe_announce_docker_ready() { :; }
  _maybe_hold_release_news() { :; }
  _maybe_gate_on_docker_config() { :; }
  cmd_resume() { echo "RESUME box=${_BOX} uuid=${_RESUME_ID_UUID:-}"; }
  S_ID="3f2a9c1e-0000-4000-8000-000000000001"
  S_DIR="$(_sessions_key_dir "$S_P" main)"
  : > "$DOCKER_CALLS"
}
s_no_step() {
  refute_output --partial "STEP:"
  refute_output --partial "RESUME"
  run cat "$DOCKER_CALLS"
  assert_output ""
}

@test "resume --id: a second --id, an empty one and a wrong shape end with 1 before the update offer, Docker and the sweep" {
  s_main_setup
  run main resume --id 3f2a9c1e --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Give --id once."
  s_no_step
  run main resume --id
  assert_failure 1
  run _plain "$output"
  assert_output --partial "--id needs a session id."
  s_no_step
  run main resume --id=
  assert_failure 1
  run _plain "$output"
  assert_output --partial "--id needs a session id."
  s_no_step
  run main resume --id ""
  assert_failure 1
  run _plain "$output"
  s_no_step
  run main resume --id zz
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Not a session id: zz"
  s_no_step
  run main resume --id 3f2a
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Too short: 3f2a"
  s_no_step
}

@test "resume --id: a bare word names a box and only the flag names an id, even where a box of that name exists" {
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  mkdir -p "$(_sessions_key_dir "$S_P" 3f2a9c1e)"
  run main resume 3f2a9c1e
  assert_success
  run _plain "$output"
  assert_output --partial "RESUME box=3f2a9c1e uuid="
  refute_output --partial "uuid=$S_ID"
  run main resume --id 3f2a9c1e
  assert_success
  run _plain "$output"
  assert_output --partial "RESUME box=main uuid=$S_ID"
}

@test "resume --id: the flag stands before or after the box or as --id= while the sweep gets the box alone" {
  s_main_setup
  local d; d="$(_sessions_key_dir "$S_P" dev)"
  _rs_conv "$d" "$S_ID" claude-opus-5 claude-opus-5
  run main resume dev --id 3f2a9c1e
  assert_success
  run _plain "$output"
  assert_output --partial "STEP:sweep:1:dev"
  assert_output --partial "RESUME box=dev uuid=$S_ID"
  run main resume --id 3f2a9c1e dev
  run _plain "$output"
  assert_output --partial "STEP:sweep:1:dev"
  assert_output --partial "RESUME box=dev uuid=$S_ID"
  run main r --id=3f2a9c1e-0000 dev
  run _plain "$output"
  assert_output --partial "RESUME box=dev uuid=$S_ID"
  # Only the named box's key dir: main has no such conversation.
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "No conversation of this box matches 3f2a9c1e."
}

@test "resume --id: each refusal of the resolve is said with no docker call" {
  s_main_setup
  local other="3f2a9c1e-1111-4111-8111-111111111111"
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "No conversation of this box matches 3f2a9c1e."
  assert_output --partial "Run cleat session to see the ids."
  s_no_step
  run main resume dev --id 3f2a9c1e
  run _plain "$output"
  assert_output --partial "Run cleat session dev to see the ids."
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  _rs_conv "$S_DIR" "$other" claude-opus-5 claude-opus-5
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Ambiguous: 3f2a9c1e matches more than one session."
  assert_output --partial "$other"
  s_no_step
  rm -f "$S_DIR/$other.jsonl"
  printf '{"type":"custom-title","customTitle":"x"}\n' > "$S_DIR/$S_ID.jsonl"
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e has no conversation to resume."
  s_no_step
  rm -f "$S_DIR/$S_ID.jsonl"
  _rs_conv "$TEST_TEMP/elsewhere" "$S_ID" claude-opus-5 claude-opus-5
  ln -s "$TEST_TEMP/elsewhere/$S_ID.jsonl" "$S_DIR/$S_ID.jsonl"
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e is no regular file. cleat does not open it."
  s_no_step
  rm -f "$S_DIR/$S_ID.jsonl"
  local t; t="$(_sessions_trash_dir "$S_DIR")"; mkdir -p "$t/20260101000000-$S_ID"
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e is in the trash."
  assert_output --partial "Put it back with: cleat session restore 3f2a9c1e"
  s_no_step
}

@test "resume --id: no other verb takes --id" {
  s_main_setup
  run main start --id 3f2a9c1e
  assert_failure
  refute_output --partial "RESUME"
  parse_global_flags --id 3f2a9c1e resume
  assert_equal "${_REMAINING_ARGS[0]}" "--id"
}

@test "resume --id: cmd_resume resumes exactly the conversation the id names" {
  local p="$TEST_TEMP/project" sdir
  mkdir -p "$p"
  mock_docker_images "cleat"
  sdir="$(_sessions_key_dir "$p" main)"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 claude-opus-5
  _rs_conv "$sdir" "$_rs_other" claude-opus-5 claude-opus-5
  touch -t 202601010000 "$sdir/$_rs_mine.jsonl"
  _RESUME_ID_UUID="$_rs_mine"
  run cmd_resume "$p"
  assert_success
  run assert_docker_exec_has "--resume $_rs_mine"
  assert_success
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
}

# ── Round S: a conversation open in another terminal is refused (B-52) ────
s_live_pid() { sleep 300 & S_PID=$!; }
s_marker() {                             # <pid> <sid> [<tty>]
  local d="$CLEAT_RUN_DIR/$(container_name_for "$S_P" main)"
  mkdir -p "$d"
  printf 'kind=claude exec=\ngen=%s\nsid=%s\ntty=%s\n' "$_HELPER_GEN" "$2" "${3:-}" > "$d/.attached.$1"
}

@test "resume --id: a live marker of that conversation refuses before Docker and names its terminal" {
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  s_live_pid
  s_marker "$S_PID" "$S_ID" /dev/ttys004
  run main resume --id 3f2a9c1e
  kill "$S_PID" 2>/dev/null || true
  wait "$S_PID" 2>/dev/null || true
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e is open in another terminal: /dev/ttys004"
  assert_output --partial "Use that terminal, or end the session there first."
  s_no_step
}

@test "resume --id: a marker with no terminal refuses with the box, a dead one or another conversation refuses nothing" {
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  s_live_pid
  s_marker "$S_PID" "$S_ID"
  run main resume --id 3f2a9c1e
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e is open in another terminal of this box."
  s_marker "$S_PID" "3f2a9c1e-9999-4999-8999-999999999999" /dev/ttys004
  run main resume --id 3f2a9c1e
  kill "$S_PID" 2>/dev/null || true
  wait "$S_PID" 2>/dev/null || true
  assert_success
  assert_output --partial "RESUME box=main uuid=$S_ID"
  # The pid is dead now: a killed session leaves its marker behind.
  s_marker "$S_PID" "$S_ID" /dev/ttys004
  run main resume --id 3f2a9c1e
  assert_success
  assert_output --partial "RESUME box=main uuid=$S_ID"
}

@test "resume --id: the live sessions the box reports refuse, a probe that cannot answer refuses nothing" {
  local p="$TEST_TEMP/project" sdir cname
  load "../lib/egress_fixtures"
  mkdir -p "$p"
  mock_docker_images "cleat"
  cname="$(container_name_for "$p" main)"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  sdir="$(_sessions_key_dir "$p" main)"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 claude-opus-5
  _RESUME_ID="11111111"; _RESUME_ID_UUID="$_rs_mine"
  _box_live_session_ids() { printf '%s\n' "$_rs_other" "$_rs_mine"; }
  run cmd_resume "$p"
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 11111111 is open in another terminal of this box."
  run grep -c -- "--resume" "$DOCKER_CALLS"
  assert_output "0"
  : > "$DOCKER_CALLS"
  _box_live_session_ids() { :; }
  run cmd_resume "$p"
  assert_success
  run assert_docker_exec_has "--resume $_rs_mine"
  assert_success
}

@test "resume --id: the second refusal comes before the box is touched or anything of a session is said" {
  # Round L (Z4): a refusal by the box's list of live sessions or by a marker
  # met only now announces nothing and leaves the box as it found it.
  local p="$TEST_TEMP/project" sdir cname
  load "../lib/egress_fixtures"
  mkdir -p "$p"
  mock_docker_images "cleat"
  cname="$(container_name_for "$p" main)"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  mkdir -p "$CLEAT_RUN_DIR/${cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  sdir="$(_sessions_key_dir "$p" main)"
  _rs_conv "$sdir" "$_rs_mine" claude-opus-5 claude-opus-5
  _RESUME_ID="11111111"; _RESUME_ID_UUID="$_rs_mine"
  _box_live_session_ids() { printf '%s\n' "$_rs_mine"; }
  : > "$DOCKER_CALLS"
  run cmd_resume "$p"
  assert_failure 1
  run _plain "$output"
  assert_output "  ✖ Session 11111111 is open in another terminal of this box."
  # No docker call that changes, starts or enters the box.
  run grep -E '^docker (start|stop|rm|run|create|exec|kill|restart) ' "$DOCKER_CALLS"
  assert_failure
  # A stopped box with a live marker of that conversation stays stopped.
  mock_docker_ps ""
  _box_live_session_ids() { echo "PROBED" >> "$TEST_TEMP/probed"; }
  local d="$CLEAT_RUN_DIR/$cname"
  sleep 300 &
  local pid=$!
  printf 'kind=claude exec=\ngen=%s\nsid=%s\ntty=/dev/ttys009\n' "$_HELPER_GEN" "$_rs_mine" > "$d/.attached.$pid"
  : > "$DOCKER_CALLS"
  run cmd_resume "$p"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 11111111 is open in another terminal: /dev/ttys009"
  refute_output --partial "Session resumed"
  run grep -E '^docker (start|stop|rm|run|create|exec|kill|restart) ' "$DOCKER_CALLS"
  assert_failure
  run test -e "$TEST_TEMP/probed"
  assert_failure
}

@test "resume --id: a conversation another live terminal moved to by /clear is refused by its hook's file" {
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  s_live_pid
  s_marker "$S_PID" "3f2a9c1e-9999-4999-8999-999999999999" /dev/ttys004
  local d="$CLEAT_RUN_DIR/$(container_name_for "$S_P" main)/clip"
  mkdir -p "$d"
  printf '%s\n' "$S_ID" > "$d/.session.$S_PID"
  run main resume --id 3f2a9c1e-0000
  kill "$S_PID" 2>/dev/null || true
  wait "$S_PID" 2>/dev/null || true
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 3f2a9c1e-0000 is open in another terminal: /dev/ttys004"
  s_no_step
}

# Round L (Z2): the file of Cleat's hook for a live session stands for that
# session once it names a conversation of the box. Marker X, hook file Y.
S_Y="7b3e5d21-0000-4000-8000-000000000002"
s_hook_file() {                          # <pid> <text>
  local d="$CLEAT_RUN_DIR/$(container_name_for "$S_P" main)/clip"
  mkdir -p "$d"
  printf '%s' "$2" > "$d/.session.$1"
}

@test "resume --id: after a /clear the conversation a live terminal left goes on and the one it runs is refused" {
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  _rs_conv "$S_DIR" "$S_Y" claude-opus-5 claude-opus-5
  s_live_pid
  s_marker "$S_PID" "$S_ID" /dev/ttys004
  s_hook_file "$S_PID" "$S_Y"
  local rc1 out1
  # The pid ends before any assert: one left alive would hold the run.
  run main resume --id 3f2a9c1e
  rc1="$status"; out1="$output"
  run main resume --id 7b3e5d21
  kill "$S_PID" 2>/dev/null || true
  wait "$S_PID" 2>/dev/null || true
  assert_failure 1
  run _plain "$output"
  assert_output --partial "Session 7b3e5d21 is open in another terminal: /dev/ttys004"
  run printf 'status %s\n%s' "$rc1" "$out1"
  assert_line --index 0 "status 0"
  assert_output --partial "RESUME box=main uuid=$S_ID"
}

@test "resume --id: a hook file that is a link, a FIFO, too long, of another shape or names no transcript leaves the marker's id refused" {
  local d shape got=""
  s_main_setup
  _rs_conv "$S_DIR" "$S_ID" claude-opus-5 claude-opus-5
  _rs_conv "$S_DIR" "$S_Y" claude-opus-5 claude-opus-5
  s_live_pid
  s_marker "$S_PID" "$S_ID" /dev/ttys004
  d="$CLEAT_RUN_DIR/$(container_name_for "$S_P" main)/clip"
  mkdir -p "$d"
  printf '%s' "$S_Y" > "$TEST_TEMP/y-file"
  for shape in link fifo long upper none; do
    rm -f "$d/.session.$S_PID"
    case "$shape" in
      link) ln -s "$TEST_TEMP/y-file" "$d/.session.$S_PID" ;;
      fifo) mkfifo "$d/.session.$S_PID" ;;
      long) s_hook_file "$S_PID" "$S_Y$(printf '%0200d' 0)" ;;
      upper) s_hook_file "$S_PID" "7B3E5D21-0000-4000-8000-000000000002" ;;
      none) s_hook_file "$S_PID" "9c9c9c9c-0000-4000-8000-000000000009" ;;
    esac
    run swap_call 10 "$d/.session.$S_PID" main resume --id 3f2a9c1e
    got="$got $shape $(_plain "$output" | grep -c 'Session 3f2a9c1e is open in another terminal: /dev/ttys004' || true)"
  done
  # The pid ends before any assert: one left alive would hold the run.
  kill "$S_PID" 2>/dev/null || true
  wait "$S_PID" 2>/dev/null || true
  run printf '%s' "$got"
  assert_output " link 1 fifo 1 long 1 upper 1 none 1"
}

# ── How a box was made: with the host's whole Claude folder or its own ──────

_BH_DESTS='{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}'
_BH_FILTER=("name=^cleat-" "volume=/home/coder/.claude")

@test "box home: the state of one box is read from its mounts and an answer that did not come is unread" {
  local n want loc
  mock_docker_inspect_field cleat-old "$_BH_DESTS" '/workspace\n/home/coder/.claude\n/home/coder/.claude/settings.json'
  mock_docker_inspect_field cleat-own "$_BH_DESTS" '/workspace\n/home/coder/.claude/settings.json\n/home/coder/.claude.json'
  mock_docker_inspect_field cleat-empty "$_BH_DESTS" '\n'
  # Words with a slash in them are no list of paths, before or after a path.
  mock_docker_inspect_field cleat-words "$_BH_DESTS" 'error reading /var/lib/x'
  mock_docker_inspect_field cleat-half "$_BH_DESTS" '/workspace\n/home/coder/.claude\ntemplate: no such field'
  mock_docker_inspect_field cleat-gaps "$_BH_DESTS" '\n/workspace\n\n/home/coder/.claude.json\n\n'
  # Nor is a list with a control character in it: the whole folder is mounted
  # in the first of them and its line does not say so. The stand-in takes \n for
  # a line break and any other byte as it is.
  mock_docker_inspect_field cleat-cr "$_BH_DESTS" $'/workspace\r\\n/home/coder/.claude\r\\n/home/coder/.claude.json\r'
  mock_docker_inspect_field cleat-tab "$_BH_DESTS" $'/workspace\\n/home/coder/.claude\t/x\\n/home/coder/.claude.json'
  mock_docker_inspect_field cleat-esc "$_BH_DESTS" $'/workspace\\n/home/coder/.claude\033[0m\\n/home/coder/.claude.json'
  mock_docker_inspect_field cleat-end "$_BH_DESTS" $'/workspace\\n/home/coder/.claude\\n/home/coder/.claude.json\r'
  # A blank and a letter with an accent are none.
  mock_docker_inspect_field cleat-names "$_BH_DESTS" $'/workspace\\n/srv/a b\\n/srv/\303\251\\n/home/coder/.claude'
  # Nor is a letter whose bytes read as control characters in some locale: a
  # next line sign and an upper case letter with an accent.
  mock_docker_inspect_field cleat-nel "$_BH_DESTS" $'/workspace\\n/srv/a\302\205b\\n/home/coder/.claude.json'
  mock_docker_inspect_field cleat-nel-old "$_BH_DESTS" $'/workspace\\n/srv/a\302\205b\\n/home/coder/.claude'
  mock_docker_inspect_field cleat-upper "$_BH_DESTS" $'/workspace\\n/srv/\303\211t\303\251\\n/home/coder/.claude.json'
  mock_docker_inspect_field cleat-upper-old "$_BH_DESTS" $'/workspace\\n/srv/\303\211t\303\251\\n/home/coder/.claude'
  printf '%s\n' cleat-old cleat-own cleat-empty cleat-mute cleat-words cleat-half cleat-gaps \
    cleat-cr cleat-tab cleat-esc cleat-end cleat-names cleat-nel cleat-nel-old \
    cleat-upper cleat-upper-old > "$DOCKER_MOCK_DIR/ps_a_output"
  # The same answer whatever the locale of the user is, with the collation the
  # top of the CLI pins.
  for loc in C "$(ui_utf8_locale)"; do
    unset LC_ALL
    export LC_CTYPE="$loc"
    while read -r n want; do
      _BOX_HOME_OF=""
      _BOX_MOUNTS_OF=""
      _box_home_state "$n"
      assert_equal "$loc $n $_BOX_HOME $_BOX_HOME_OF" "$loc $n $want $n"
    done <<ROWS
cleat-old old
cleat-own own
cleat-empty unread
cleat-mute unread
cleat-words unread
cleat-half unread
cleat-gaps own
cleat-cr unread
cleat-tab unread
cleat-esc unread
cleat-end unread
cleat-names old
cleat-nel own
cleat-nel-old old
cleat-upper own
cleat-upper-old old
cleat-gone absent
ROWS
  done
  # Docker that answers neither question proves nothing.
  export DOCKER_PS_EXIT_CODE=1
  _box_home_state cleat-gone2
  assert_equal "$_BOX_HOME" unread
}

# Every byte but the one that ends a text stands alone in the middle of a path.
@test "box home: a byte below a blank or a delete makes an answer no list of paths and no other byte does" {
  local i oct ch loc took want=""
  for ((i = 32; i < 256; i++)); do [[ $i -eq 127 ]] || want+=" $i"; done
  # The line break parts two paths here.
  want=" 10$want"
  for loc in C "$(ui_utf8_locale)"; do
    unset LC_ALL
    export LC_CTYPE="$loc"
    took=""
    for ((i = 1; i < 256; i++)); do
      printf -v oct '%03o' "$i"
      printf -v ch "\\$oct"
      if _lines_are_paths "/srv/a${ch}/b"; then took+=" $i"; fi
    done
    assert_equal "$loc$took" "$loc$want"
  done
}

@test "box home: a list of some thousand mounts is read at once" {
  local i list=""
  for ((i = 0; i < 4000; i++)); do list+="/srv/some/long/path/of/a/mount/$i"$'\n'; done
  SECONDS=0
  run _lines_are_paths "$list"
  assert_success
  run _lines_are_paths "$list/srv/a"$'\r'
  assert_failure
  run test "$SECONDS" -lt 20
  assert_success
}

@test "box home: the state of a box is asked once and the empty answer is kept for nobody" {
  mock_docker_inspect_field cleat-old "$_BH_DESTS" '/workspace\n/home/coder/.claude'
  mock_docker_inspect_field cleat-empty "$_BH_DESTS" '\n'
  _box_home_state cleat-old
  : > "$DOCKER_CALLS"
  _box_home_state cleat-old
  assert_equal "$_BOX_HOME" old
  run docker_calls
  assert_output ""
  _box_home_state cleat-empty
  assert_equal "$_BOX_MOUNTS_OF" ""
}

@test "box home: the list of the boxes with the whole folder is one docker call and none on Linux" {
  pin_host_mac
  mock_docker_ps_filter "$(printf 'cleat-a-1|running\ncleat-b_2|exited\ncleat-c.3|paused\ncleat-d|created\ncleat-e|dead\ncleat-f|restarting')" "${_BH_FILTER[@]}"
  : > "$DOCKER_CALLS"
  _old_boxes_read
  assert_equal "$_OLD_BOXES_READ" 1
  _old_boxes_running
  assert_equal "$_OLD_RUNNING" 3
  # The box of this launch is left out by its whole name.
  _old_boxes_running cleat-a-1
  assert_equal "$_OLD_RUNNING" 2
  _old_boxes_running cleat-a
  assert_equal "$_OLD_RUNNING" 3
  _old_boxes_read
  _old_box_exists
  run docker_calls
  assert_output "docker ps -a --filter name=^cleat- --filter volume=/home/coder/.claude --format {{.Names}}|{{.State}}"
  # On Linux every box is made that way: none is old and nothing is asked.
  pin_box_linux
  _OLD_BOXES_READ=""
  : > "$DOCKER_CALLS"
  run _old_box_exists
  assert_failure
  run docker_calls
  assert_output ""
}

@test "box home: an answer about the boxes that is no list counts as one that is there" {
  pin_host_mac
  local bad
  for bad in 'some-other|running' 'cleat-a|running|x' 'cleat-a' 'cleat-a|' "$(printf 'cleat-a|exited\ncleat-b|two words')"; do
    mock_docker_ps_filter "$bad" "${_BH_FILTER[@]}"
    _OLD_BOXES_READ=""
    _old_boxes_read
    assert_equal "$bad: $_OLD_BOXES_READ $_OLD_BOXES" "$bad: 0 "
    run _old_box_exists
    assert_success
  done
  mock_docker_ps_filter "" "${_BH_FILTER[@]}"
  _OLD_BOXES_READ=""
  run _old_box_exists
  assert_failure
  export DOCKER_PS_EXIT_CODE=1
  _OLD_BOXES_READ=""
  run _old_box_exists
  assert_success
}

# ── A box with a Claude folder of its own: its login and its session folder ──

# A stopped or a missing box of the project on a Mac.
_om_box() {                              # stopped|none|running
  pin_host_mac
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  cname="$(container_name_for "$TEST_TEMP/project")"
  rm -f "$DOCKER_MOCK_DIR/ps_output" "$DOCKER_MOCK_DIR/ps_a_output"
  is_running() { return 1; }
  container_exists() { return 1; }
  if [ "$1" != none ]; then
    mock_docker_ps_a "$cname"
    mock_docker_inspect_field "$cname" "$_BH_DESTS" '/workspace\n/home/coder/.claude/settings.json'
    mkdir -p "$CLEAT_RUN_DIR/$cname/settings"
    echo '{}' > "$CLEAT_RUN_DIR/$cname/settings/settings.json"
  fi
  if [ "$1" = running ]; then is_running() { return 0; }; fi
  exec_claude() { echo "SESSION"; }
  : > "$DOCKER_CALLS"
}

_om_plain() { sed $'s/\033\\[[0-9;]*m//g' <<< "$output"; }

_om_no_box_call() {
  run grep -E '^docker (run|start|stop|rm|pull) ' "$DOCKER_CALLS"
  assert_output ""
}

@test "own home: a login folder that is gone is made before the start checks and costs no recreate" {
  local v
  for v in cmd_start cmd_resume; do
    _om_box stopped
    mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Type}}|{{.Source}}{{"\n"}}{{end}}' "bind|$CLEAT_LOGIN_DIR"
    mv "$CLEAT_LOGIN_DIR" "$TEST_TEMP/gone.$v" 2>/dev/null || true
    run "$v" "$TEST_TEMP/project"
    assert_success
    assert_output --partial "SESSION"
    refute_output --partial "Recreating container"
    run grep -c "^docker start $cname" "$DOCKER_CALLS"
    assert_output "1"
    run bash -c 'stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"' _ "$CLEAT_LOGIN_DIR"
    assert_output "700"
  done
}

@test "own home: run, start and resume stop when the login folder cannot be made and touch no box" {
  local v st kind
  for kind in file link; do
    for st in stopped none; do
      for v in cmd_run cmd_start cmd_resume; do
        _om_box "$st"
        mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Type}}|{{.Source}}{{"\n"}}{{end}}' "bind|$CLEAT_LOGIN_DIR"
        rm -rf "$CLEAT_LOGIN_DIR"
        if [ "$kind" = file ]; then : > "$CLEAT_LOGIN_DIR"; else ln -s "$TEST_TEMP/nowhere" "$CLEAT_LOGIN_DIR"; fi
        run "$v" "$TEST_TEMP/project"
        assert_failure 1
        run _om_plain
        assert_output --partial "  ✖ Cleat cannot make the folder that holds the login of your boxes.
    Check that ~/.config/cleat is yours, then run the command again."
        # The first refusal ends it: no other step says it again.
        run grep -c "Cleat cannot make the folder" <<< "$output"
        assert_output "1"
        _om_no_box_call
        rm -f "$CLEAT_LOGIN_DIR"
      done
    done
  done
}

@test "own home: a login that could not be copied is said once by a start" {
  _om_box stopped
  { printf '{"a":"'; head -c "$_ACCOUNT_CRED_MAX_BYTES" /dev/zero | tr '\0' a; printf '"}'; } > "$HOME/.claude/.credentials.json"
  # The real seed runs too: the third caller of the copy.
  exec_claude() { _seed_macos_credentials; echo "SESSION"; }
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "SESSION"
  run grep -c 'The login of your boxes was not copied' <<< "$output"
  assert_output "1"
}

_om_link() {                             # a link where the session folder goes
  key="$(_derive_project_session_key "$TEST_TEMP/project" main)"
  mkdir -p "$HOME/.claude/projects" "$TEST_TEMP/linked"
  rm -rf "$HOME/.claude/projects/$key"
  ln -s "$TEST_TEMP/linked" "$HOME/.claude/projects/$key"
}

_om_refused() {
  assert_failure 1
  run _om_plain
  assert_output --partial "  ✖ Not starting: the session folder of this project is a link.
    Make it a real folder again, then start:
    ~/.claude/projects/$key"
  run ls -A "$TEST_TEMP/linked"
  assert_output ""
}

@test "own home: a session folder that is a link is refused before anything is made or removed" {
  local v st key
  for st in stopped none; do
    for v in cmd_run cmd_start cmd_resume; do
      _om_box "$st"
      _om_link
      # A drift would be asked about: the refusal comes first.
      _resolve_config_drift() { echo "DRIFT ASKED"; }
      run "$v" "$TEST_TEMP/project"
      refute_output --partial "DRIFT ASKED"
      _om_refused
      _om_no_box_call
    done
  done
  # A box that runs has its folder: a start enters it.
  _om_box running
  _om_link
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "SESSION"
}

@test "own home: a link that comes while the launch waits is refused right before the bind" {
  local v key
  # During the pull of the image, before the create.
  _om_box none
  image_exists() { return 1; }
  _do_pull() { _om_link; }
  key="$(_derive_project_session_key "$TEST_TEMP/project" main)"
  run cmd_run "$TEST_TEMP/project"
  _om_refused
  _om_no_box_call
  # While a question waits that is answered no, before the start of the box.
  for v in cmd_start cmd_resume; do
    _om_box stopped
    rm -f "$HOME/.claude/projects/$key"
    _resolve_config_drift() { _om_link; }
    run "$v" "$TEST_TEMP/project"
    _om_refused
    _om_no_box_call
  done
}

@test "own home: on Linux a session folder that is a link is followed as before" {
  local key
  _om_box none
  pin_box_linux
  _om_link
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "-v $HOME/.claude/projects/$key:/home/coder/.claude/projects/-workspace"
  assert_success
}

# ── A box of an older Cleat ─────────────────────────────────────────────────

@test "box home: a box this launch made again leaves the list of old boxes" {
  local cname
  _om_box none
  # The list was read while the box was old. Another one of the same start
  # of its name is there too and stays.
  mock_docker_ps_filter "$cname|exited
$cname-b2|running" "${_BH_FILTER[@]}"
  _old_boxes_read
  cmd_run "$TEST_TEMP/project" > "$TEST_TEMP/said" 2>&1
  assert_equal "$_OLD_BOXES" "$cname-b2|running"$'\n'
  assert_equal "$_OLD_BOXES_READ" 1
  # With no other one none is left and the login goes to its one place.
  _OLD_BOXES="$cname|exited"$'\n'
  cmd_run "$TEST_TEMP/project" > "$TEST_TEMP/said" 2>&1
  run _old_box_exists
  assert_failure
}

@test "box home: how a box gets its Claude folder is asked of the host once a process and of no variable" {
  # A value of the caller's environment decides nothing.
  export _BOX_CLAUDE_OWN=yes
  source_cli
  _is_macos() { echo asked >> "$TEST_TEMP/asked"; return 1; }
  run _box_claude_home_own
  assert_failure
  : > "$TEST_TEMP/asked"
  _box_claude_home_own || true
  _box_claude_home_own || true
  run _box_claude_home_own
  assert_failure
  run cat "$TEST_TEMP/asked"
  assert_output "asked"
  _BOX_CLAUDE_OWN=""
  _is_macos() { return 0; }
  _box_claude_home_own
  _is_macos() { return 1; }
  run _box_claude_home_own
  assert_success
}

# One box of the project on a Mac, in a docker that remembers what it was told
# (use_box_engine). The answers of a launch that have nothing to do with it are
# out of the way.
_ob_box() {                              # <state> <old|own>
  _BOX="${_BOX:-main}"
  pin_host_mac
  use_box_engine
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  cname="$(container_name_for "$TEST_TEMP/project" "$_BOX")"
  mkdir -p "$CLEAT_RUN_DIR/$cname/settings"
  echo '{}' > "$CLEAT_RUN_DIR/$cname/settings/settings.json"
  engine_box "$cname" "$1" "$2"
  mock_docker_top "UID PID CMD" "501 1 /sbin/docker-init -- /entrypoint.sh bash" "501 7 bash"
  _maybe_prompt_image_rebuild() { :; }
  _maybe_prompt_claude_update() { :; }
  _egress_require() { return 0; }
  _wait_for_coder_remap() { :; }
  exec_claude() { echo "SESSION"; }
  _host_open_cmd() { echo ""; }
  rm -f "$CLEAT_RUN_DIR/$cname"/.attached.*
  : > "$DOCKER_CALLS"
}

# The seven verbs that enter a running box, one after the other. cleat setup
# finds a section that was approved. "Went on" is what each does last.
_OB_VERBS="start resume run claude shell login setup"
_ob_verb() {                             # <verb>
  case "$1" in
    setup)
      mkdir -p "$TEST_TEMP/project"
      printf '[setup]\necho provisioned\n' > "$TEST_TEMP/project/.cleat"
      ( export CLEAT_TRUST_SETUP=1; cd "$TEST_TEMP/project" && _CLEAT_CALLER_DIR="$TEST_TEMP/project" && cmd_setup ${_BOX:+"$_BOX"} ) ;;
    *) "cmd_$1" "$TEST_TEMP/project" ;;
  esac
}

_ob_went_on() {                          # <verb>
  case "$1" in
    start|resume|claude) assert_output --partial "SESSION" ;;
    run) assert_output --partial "already running for this project." ;;
    *) run grep -c "^docker exec .*$cname" "$DOCKER_CALLS"
       refute_output "0" ;;
  esac
}

# How often docker was told to <verb> the box.
_ob_calls() {                            # <verb>
  case "$1" in
    run) grep -cE "^docker (run|create) .*--name $cname " "$DOCKER_CALLS" ;;
    *) grep -cE "^docker $1 (-f )?$cname( |\$)" "$DOCKER_CALLS" ;;
  esac
  return 0
}

_ob_mounts_whole_folder() { grep -Fxq /home/coder/.claude "$BOX_ENGINE/boxes/$cname/mounts"; }

# The box as it stood: nothing was started, made, removed or stopped.
_ob_untouched() {                        # <state>
  run grep -E '^docker (run|create|start|stop|rm) ' "$DOCKER_CALLS"
  assert_output ""
  run engine_state "$cname"
  assert_output "$1"
}

# The box still runs and nothing removed or stopped it.
_ob_no_removal() {
  run grep -E '^docker (run|create|stop|rm) ' "$DOCKER_CALLS"
  assert_output ""
  run engine_state "$cname"
  assert_output "running"
}

@test "old box: a stopped one is made again once by start, resume and run, with its line and no question" {
  local v tty
  for tty in 0 1; do
    for v in start resume run; do
      _ob_box exited old
      eval "_is_interactive() { return $tty; }"
      _ui_ask() { echo "ASKED $2"; return 1; }
      # A question about a box that is made again whatever the answer.
      _resolve_config_drift() { container_exists "$1" && echo "ASKED drift"; return 0; }
      run "cmd_$v" "$TEST_TEMP/project"
      assert_success
      run _om_plain
      assert_line "  ▸ Box main is made again: its mounts are old."
      refute_output --partial "ASKED"
      refute_output --partial "No container for this project."
      run _ob_calls rm
      assert_output "1"
      run _ob_calls run
      assert_output "1"
      run _ob_calls start
      assert_output "0"
      run _ob_calls stop
      assert_output "0"
      run _ob_mounts_whole_folder
      assert_failure
      # The next start finds a box of its own and makes nothing.
      echo exited > "$BOX_ENGINE/boxes/$cname/state"
      : > "$DOCKER_CALLS"
      _resolve_config_drift() { :; }
      run cmd_start "$TEST_TEMP/project"
      assert_success
      refute_output --partial "is made again"
      run _ob_calls start
      assert_output "1"
      run _ob_calls run
      assert_output "0"
      run _ob_calls rm
      assert_output "0"
    done
  done
}

@test "old box: the copy of a fork box stays when the box is made again" {
  _BOX=trial
  _ob_box exited old
  _fork_mark "$cname"
  mkdir -p "$(_fork_dir "$cname")"
  echo kept > "$(_fork_dir "$cname")/work"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  run _om_plain
  assert_line "  ▸ Box trial is made again: its mounts are old."
  run _ob_calls run
  assert_output "1"
  run cat "$(_fork_dir "$cname")/work"
  assert_output "kept"
  run grep -c -- "-v $(_fork_dir "$cname"):/workspace" "$DOCKER_CALLS"
  assert_output "1"
}

@test "old box: a link where the session folder goes ends the launch and keeps the box" {
  local v key
  for v in start resume run; do
    _ob_box exited old
    _om_link
    run "cmd_$v" "$TEST_TEMP/project"
    _om_refused
    _ob_untouched exited
    rm -f "$HOME/.claude/projects/$key"
  done
}

@test "old box: the run folder of the box stays when it is made again" {
  _ob_box exited old
  local d="$CLEAT_RUN_DIR/$cname/home"
  mkdir -p "$d/plans" "$d/tasks"
  echo plan > "$d/plans/a.md"
  echo task > "$d/tasks/b.json"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "is made again"
  run cat "$d/plans/a.md" "$d/tasks/b.json"
  assert_output "plan
task"
}

@test "old box: a stopped box Docker does not speak of is not started, made, removed or stopped" {
  local v how
  for how in "fail-inspect" "empty-inspect" "fail-inspect fail-ps" "fail-ps"; do
    for v in start resume run; do
      _ob_box exited old
      rm -f "$BOX_ENGINE"/fail-* "$BOX_ENGINE"/empty-*
      for f in $how; do : > "$BOX_ENGINE/$f"; done
      run "cmd_$v" "$TEST_TEMP/project"
      assert_failure 1
      run _om_plain
      assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
      _ob_untouched exited
    done
  done
}

@test "old box: an answer that is no list of mounts lets no box start and is named at one that runs" {
  local v
  for v in start resume run; do
    _ob_box exited old
    echo "error reading /var/lib/x" > "$BOX_ENGINE/odd-inspect"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    run _om_plain
    assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
    _ob_untouched exited
  done
  for v in $_OB_VERBS; do
    _ob_box running old
    _is_interactive() { return 0; }
    run _ob_verb "$v" <<< y
    assert_success
    refute_output --partial "[Y/n]"
    run _om_plain
    printf '%s\n' "$output" > "$TEST_TEMP/said"
    _ob_went_on "$v"
    run grep -cFx "  ! Docker did not say how box main was made." "$TEST_TEMP/said"
    assert_output "1"
    _ob_no_removal
  done
}

@test "old box: a box that stopped after the first look is looked at again before it is started" {
  local v
  for v in start resume; do
    _ob_box running old
    _resolve_config_drift() { echo exited > "$BOX_ENGINE/boxes/$cname/state"; }
    run "cmd_$v" "$TEST_TEMP/project"
    assert_success
    run _om_plain
    assert_line "  ▸ Box main is made again: its mounts are old."
    refute_output --partial "No container for this project."
    run _ob_calls start
    assert_output "0"
    run _ob_calls run
    assert_output "1"
    # The same with a box Docker does not speak of.
    _ob_box running old
    : > "$BOX_ENGINE/fail-inspect"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    run _om_plain
    assert_output --partial "  ✖ Docker did not say how box main was made."
    _ob_untouched exited
    rm -f "$BOX_ENGINE/fail-inspect"
  done
}

@test "old box: a box that runs by the time it would be removed is kept" {
  local v how
  # The same where Docker does not say how that box was made, or whether it runs.
  for how in started started-mute unlisted; do
    for v in start resume run; do
      _ob_box exited old
      _ob_meanwhile "$how"
      run "cmd_$v" "$TEST_TEMP/project"
      assert_failure 1
      run _om_plain
      assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
      refute_output --partial "is made again"
      if [[ "$how" == unlisted ]]; then _ob_untouched exited; else _ob_untouched running; fi
    done
  done
}

# What another terminal does once while the refusal of the gate is looked for,
# which can take as long as a pull.
_ob_meanwhile() {                        # <what>
  OB_WHAT="$1"
  rm -f "$TEST_TEMP/meanwhile" "$BOX_ENGINE"/fail-*
  _egress_refuse_before_teardown() {
    [[ ! -e "$TEST_TEMP/meanwhile" ]] || return 0
    : > "$TEST_TEMP/meanwhile"
    case "$OB_WHAT" in
      remade) engine_box "$cname" exited own ;;
      remade-running) engine_box "$cname" running own ;;
      started) echo running > "$BOX_ENGINE/boxes/$cname/state" ;;
      started-mute) echo running > "$BOX_ENGINE/boxes/$cname/state"; : > "$BOX_ENGINE/fail-inspect" ;;
      unlisted) : > "$BOX_ENGINE/fail-ps" ;;
      mute) : > "$BOX_ENGINE/fail-inspect" ;;
      gone) rm -r "$BOX_ENGINE/boxes/$cname" ;;
    esac
  }
}

@test "old box: a stopped box that another terminal made again meanwhile is started as it is" {
  local v
  for v in start resume; do
    _ob_box exited old
    _ob_meanwhile remade
    run "cmd_$v" "$TEST_TEMP/project"
    assert_success
    assert_output --partial "SESSION"
    refute_output --partial "is made again"
    refute_output --partial "No container for this project."
    run _ob_calls start
    assert_output "1"
    run _ob_calls rm
    assert_output "0"
    run _ob_calls run
    assert_output "0"
    run _ob_mounts_whole_folder
    assert_failure
  done
  # cleat run says no such line either. It makes a stopped box again in every
  # case, so what the gate itself did is asked of the gate.
  _ob_box exited old
  _ob_meanwhile remade
  run cmd_run "$TEST_TEMP/project"
  assert_success
  refute_output --partial "its mounts are old"
  _ob_box exited old
  _ob_meanwhile remade
  _OLD_BOX_REMADE=0
  _OLD_BOXES_READ=1
  _OLD_BOXES="$cname|exited"$'\n'"cleat-other-0a0a0a0a|running"$'\n'
  _old_box_gate "$cname" "$TEST_TEMP/project" create > "$TEST_TEMP/said" 2>&1
  _ob_untouched exited
  run cat "$TEST_TEMP/said"
  assert_output ""
  assert_equal "$_OLD_BOXES" "cleat-other-0a0a0a0a|running"$'\n'
  assert_equal "$_OLD_BOX_REMADE" 0
}

# The verb found the box stopped by then. What it would do next is for a box it
# starts itself.
@test "old box: start and resume keep a box that another terminal made again and started meanwhile" {
  local v how d
  local sources='{{range .Mounts}}{{.Type}}|{{.Source}}{{"\n"}}{{end}}'
  # At the first call of the gate and at the second one, for a box that ran at
  # the first and stopped before the second. There also with a folder of the
  # host gone that the new box binds and with a conversation to open.
  for how in first second second-source second-conversation; do
    for v in start resume; do
      _resolve_config_drift() { :; }
      if [[ "$how" == first ]]; then
        _ob_box exited old
      else
        _ob_box running old
        _resolve_config_drift() { echo exited > "$BOX_ENGINE/boxes/$cname/state"; }
      fi
      case "$how" in
        second-source) mock_docker_inspect_field "$cname" "$sources" "bind|$TEST_TEMP/gone" ;;
        second-conversation)
          mock_docker_inspect_field "$cname" "$sources" ""
          d="$(_sessions_key_dir "$TEST_TEMP/project" main)"
          _rs_conv "$d" "$_rs_mine" claude-opus-4-8 claude-opus-4-8 ;;
      esac
      _ob_meanwhile remade-running
      run "cmd_$v" "$TEST_TEMP/project"
      assert_failure 1
      run _om_plain
      assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
      refute_output --partial "is made again"
      refute_output --partial "SESSION"
      if [[ "$how" == first ]]; then
        refute_output --partial "needs a recreate"
      else
        assert_output --partial "Box main needs a recreate: its mounts are old."
      fi
      _ob_untouched running
      run grep -c "^docker exec " "$DOCKER_CALLS"
      assert_output "0"
      run _ob_mounts_whole_folder
      assert_failure
    done
  done
}

@test "old box: cleat run keeps a box that another terminal made again and started meanwhile" {
  _ob_box exited old
  _ob_meanwhile remade-running
  run cmd_run "$TEST_TEMP/project"
  assert_failure 1
  run _om_plain
  assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
  _ob_untouched running
}

@test "old box: a stopped box Docker does not describe any more right before the removal is kept" {
  local v
  for v in start resume run; do
    _ob_box exited old
    _ob_meanwhile mute
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    run _om_plain
    assert_output --partial "  ✖ Docker did not say how box main was made.
    Check that Docker is healthy, then run the command again."
    refute_output --partial "is made again"
    _ob_untouched exited
  done
}

@test "old box: a stopped box that went meanwhile is made and nothing is removed by its name" {
  local v
  for v in start resume run; do
    _ob_box exited old
    _ob_policy_pieces
    _ob_meanwhile gone
    run "cmd_$v" "$TEST_TEMP/project"
    assert_success
    run _om_plain
    assert_line "  ▸ Box main is made again: its mounts are old."
    refute_output --partial "No container for this project."
    _ob_nothing_taken
    run _ob_calls run
    assert_output "1"
    run engine_state "$cname"
    assert_output "running"
  done
  # Another terminal makes the new one right after Docker said there is none.
  # It is entered as it stands. cleat run makes a box in every case.
  for v in start resume; do
    _ob_box exited old
    _ob_policy_pieces
    _ob_meanwhile gone
    _egress_box_absent() { engine_box "$cname" running own; }
    run "cmd_$v" "$TEST_TEMP/project"
    assert_success
    assert_output --partial "SESSION"
    _ob_nothing_taken
    run _ob_calls run
    assert_output "0"
    run engine_state "$cname"
    assert_output "running"
  done
}

@test "old box: a folder the new box needs that cannot be made keeps the old one" {
  local v
  for v in start resume run; do
    _ob_box exited old
    rm -rf "$CLEAT_LOGIN_DIR"
    : > "$CLEAT_LOGIN_DIR"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    assert_output --partial "Cleat cannot make the folder that holds the login of your boxes."
    _ob_untouched exited
    rm -f "$CLEAT_LOGIN_DIR"
    # The same for the folder of plugins, a link to nothing.
    rm -rf "$HOME/.claude/plugins"
    ln -s "$TEST_TEMP/nowhere" "$HOME/.claude/plugins"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    run _om_plain
    assert_line "  ✖ ~/.claude/plugins is a broken symlink. Fix or remove it, then rerun."
    _ob_untouched exited
    rm -f "$HOME/.claude/plugins"
    # A file stands there.
    : > "$HOME/.claude/plugins"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    run _om_plain
    assert_line "  ✖ ~/.claude/plugins is not a directory. Move or remove it, then rerun."
    _ob_untouched exited
    rm -f "$HOME/.claude/plugins"
    # The folder cannot be made at all: a file stands where its parent goes.
    mv "$HOME/.claude" "$TEST_TEMP/claude.kept"
    : > "$HOME/.claude"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    refute_output --partial "mkdir:"
    run _om_plain
    assert_line "  ✖ Could not create ~/.claude/plugins. Check its permissions, then rerun."
    refute_output --partial "is made again"
    _ob_untouched exited
    rm -f "$HOME/.claude"
    mv "$TEST_TEMP/claude.kept" "$HOME/.claude"
    # The session folder of the box.
    rm -rf "$HOME/.claude/projects"
    : > "$HOME/.claude/projects"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    refute_output --partial "mkdir:"
    run _om_plain
    assert_output --partial "  ✖ Could not make the session folder of box main.
    Check the permissions of ~/.claude/projects, then rerun."
    refute_output --partial "is made again"
    _ob_untouched exited
    rm -f "$HOME/.claude/projects"
  done
}

@test "old box: a yes at a running one whose folders cannot be made keeps it" {
  local v
  for v in start resume run claude shell login; do
    _ob_box running old
    _is_interactive() { return 0; }
    rm -rf "$HOME/.claude/projects"
    : > "$HOME/.claude/projects"
    run _ob_verb "$v" <<< y
    assert_failure 1
    refute_output --partial "mkdir:"
    run _om_plain
    assert_output --partial "  ✖ Could not make the session folder of box main.
    Check the permissions of ~/.claude/projects, then rerun."
    refute_output --partial "Recreating box"
    _ob_no_removal
    rm -f "$HOME/.claude/projects"
    # The folder of plugins alone, whoever runs this test.
    mkdir() {
      case "$*" in *"/.claude/plugins") echo "mkdir: cannot create directory" >&2; return 1 ;; esac
      command mkdir "$@"
    }
    run _ob_verb "$v" <<< y
    unset -f mkdir
    assert_failure 1
    refute_output --partial "mkdir:"
    run _om_plain
    assert_output --partial "  ✖ Could not create ~/.claude/plugins. Check its permissions, then rerun."
    refute_output --partial "Recreating box"
    _ob_no_removal
  done
}

@test "old box: a running one is named and never stopped off a terminal or while a session is in it" {
  local v how
  sleep 200 >/dev/null 2>&1 3>&- &
  OB_PID=$!
  for how in pipe session forward agent; do
    for v in $_OB_VERBS; do
      _ob_box running old
      _ui_ask() { echo "ASKED $2"; return 0; }
      _is_interactive() { return 0; }
      _box_has_live_forward() { return 1; }
      case "$how" in
        pipe) _is_interactive() { return 1; } ;;
        session) printf 'kind=claude exec=\ngen=%s\n' "$_HELPER_GEN" > "$CLEAT_RUN_DIR/$cname/.attached.$OB_PID" ;;
        forward) _box_has_live_forward() { return 0; } ;;
        agent) mock_docker_top "UID PID CMD" "501 7 claude --dangerously-skip-permissions" ;;
      esac
      run _ob_verb "$v"
      assert_success
      run _om_plain
      assert_output --partial "  ! Box main needs a recreate: its mounts are old.
    End its sessions and stop it. Its next start makes it again:
    cleat stop"
      refute_output --partial "ASKED"
      refute_output --partial "predates"
      _ob_went_on "$v"
      _ob_no_removal
    done
  done
}

@test "old box: cleat setup names a running one and asks nothing at a terminal" {
  _ob_box running old
  _is_interactive() { return 0; }
  run _ob_verb setup <<< y
  assert_success
  run _om_plain
  assert_output --partial "  ! Box main needs a recreate: its mounts are old."
  refute_output --partial "[Y/n]"
  _ob_went_on setup
  _ob_no_removal
}

@test "old box: a yes makes a running one again and the verb goes on, a no and the end of input keep it" {
  local v said
  for v in start resume run claude shell login; do
    for said in "" y; do
      _ob_box running old
      _is_interactive() { return 0; }
      run _ob_verb "$v" <<< "$said"
      assert_success
      run _om_plain
      assert_output --partial "  ! Box main needs a recreate: its mounts are old.
    The project, the login and the conversations stay.
    What was installed in the box goes.
    Recreate box main now? [Y/n]"
      assert_output --partial "  ▸ Recreating box main."
      refute_output --partial "is made again"
      refute_output --partial "No container for this project."
      case "$v" in
        start|resume|claude) assert_output --partial "SESSION" ;;
        shell|login)
          run grep -c "^docker exec .*$cname" "$DOCKER_CALLS"
          refute_output "0" ;;
      esac
      run _ob_calls stop
      assert_output "1"
      run _ob_calls rm
      assert_output "1"
      run _ob_calls run
      assert_output "1"
      run _ob_mounts_whole_folder
      assert_failure
      run engine_state "$cname"
      assert_output "running"
    done
    _ob_box running old
    _is_interactive() { return 0; }
    run _ob_verb "$v" <<< n
    assert_success
    run _om_plain
    assert_output --partial "  ▸ Kept box main. The next launch asks again.
    End its sessions and stop it. Its next start makes it again:
    cleat stop"
    _ob_went_on "$v"
    _ob_no_removal
    _ob_box running old
    _is_interactive() { return 0; }
    run _ob_verb "$v" < /dev/null
    assert_success
    refute_output --partial "Recreating box"
    _ob_went_on "$v"
    _ob_no_removal
  done
}

# What another terminal does while the question of the gate stands: the box is
# asked about, <what> happens and the answer is read after it.
_ob_yes_after() {                        # <verb> <what>
  _ob_question "$2"
  run _ob_verb "$1" <<< y
}

_ob_question() {                         # <what>
  OB_WHAT="$1"
  _is_interactive() { return 0; }
  _box_has_live_forward() { [[ -e "$TEST_TEMP/forward" ]]; }
  _ui_drain() {
    case "$OB_WHAT" in
      session|remade) printf 'kind=claude exec=\ngen=%s\n' "$_HELPER_GEN" > "$CLEAT_RUN_DIR/$cname/.attached.$OB_PID" ;;
      forward) : > "$TEST_TEMP/forward" ;;
      agent) mock_docker_top "UID PID CMD" "501 7 claude --dangerously-skip-permissions" ;;
      mute) : > "$BOX_ENGINE/fail-inspect" ;;
      stopped) echo exited > "$BOX_ENGINE/boxes/$cname/state"; rm -f "$DOCKER_MOCK_DIR/top_output" ;;
      # Its session stands on the host still.
      stopped-session)
        echo exited > "$BOX_ENGINE/boxes/$cname/state"
        printf 'kind=claude exec=\ngen=%s\n' "$_HELPER_GEN" > "$CLEAT_RUN_DIR/$cname/.attached.$OB_PID" ;;
      remade-stopped) engine_box "$cname" exited own ;;
      mute-stopped) echo exited > "$BOX_ENGINE/boxes/$cname/state"; : > "$BOX_ENGINE/fail-inspect" ;;
      unlisted) : > "$BOX_ENGINE/fail-ps" ;;
      # It stops right after an agent was seen in it.
      ending) _box_has_live_agent() { echo exited > "$BOX_ENGINE/boxes/$cname/state"; } ;;
      gone) [[ ! -d "$BOX_ENGINE/boxes/$cname" ]] || [[ -e "$TEST_TEMP/went" ]] || rm -r "$BOX_ENGINE/boxes/$cname"; : > "$TEST_TEMP/went" ;;
    esac
    if [[ "$OB_WHAT" == remade ]]; then engine_box "$cname" running own; fi
  }
}

@test "old box: a yes stops nothing when a session, a forward or an agent came while the question stood" {
  local v how
  sleep 200 >/dev/null 2>&1 3>&- &
  OB_PID=$!
  for how in session forward agent; do
    for v in start resume run claude shell login; do
      _ob_box running old
      rm -f "$TEST_TEMP/forward"
      _ob_yes_after "$v" "$how"
      assert_success
      run _om_plain
      assert_output --partial "    Recreate box main now? [Y/n]"
      assert_output --partial "  ▸ Kept box main. The next launch asks again.
    End its sessions and stop it. Its next start makes it again:
    cleat stop"
      refute_output --partial "Recreating box"
      _ob_went_on "$v"
      _ob_no_removal
    done
  done
}

@test "old box: a yes leaves a box alone that another terminal made again while the question stood" {
  local v
  sleep 200 >/dev/null 2>&1 3>&- &
  OB_PID=$!
  for v in start resume run claude shell login; do
    _ob_box running old
    _ob_yes_after "$v" remade
    assert_success
    run _om_plain
    assert_output --partial "    Recreate box main now? [Y/n]"
    refute_output --partial "Recreating box"
    refute_output --partial "Kept box"
    refute_output --partial "Docker did not say"
    _ob_went_on "$v"
    _ob_no_removal
    run _ob_mounts_whole_folder
    assert_failure
  done
  # It is on no list of old boxes any more, so it keeps no hook of its session.
  _ob_box running old
  _is_interactive() { return 0; }
  _ui_drain() { engine_box "$cname" running own; }
  _OLD_BOXES_READ=1
  _OLD_BOXES="$cname|running"$'\n'"cleat-other-0a0a0a0a|running"$'\n'
  _old_box_gate "$cname" "$TEST_TEMP/project" claude <<< y > /dev/null
  assert_equal "$_OLD_BOXES" "cleat-other-0a0a0a0a|running"$'\n'
  assert_equal "$_OLD_BOX_REMADE" 0
}

@test "old box: a yes stops nothing when Docker does not describe the box any more" {
  local v
  for v in start resume run claude shell login; do
    _ob_box running old
    rm -f "$BOX_ENGINE/fail-inspect"
    _ob_yes_after "$v" mute
    assert_success
    run _om_plain
    assert_output --partial "    Recreate box main now? [Y/n]"
    assert_output --partial "  ! Docker did not say how box main was made."
    refute_output --partial "Recreating box"
    refute_output --partial "Kept box"
    _ob_went_on "$v"
    _ob_no_removal
  done
}

@test "old box: a yes makes the box again that stopped or went while the question stood" {
  local v how
  for how in stopped gone; do
    for v in start claude shell; do
      _ob_box running old
      rm -f "$TEST_TEMP/went"
      _ob_yes_after "$v" "$how"
      assert_success
      run _om_plain
      assert_output --partial "  ▸ Recreating box main."
      refute_output --partial "Kept box"
      run _ob_calls run
      assert_output "1"
      run engine_state "$cname"
      assert_output "running"
    done
  done
}

@test "old box: a yes makes the box again that stopped and left the marker of a session on the host" {
  local v
  sleep 200 >/dev/null 2>&1 3>&- &
  OB_PID=$!
  for v in start resume run claude shell login; do
    _ob_box running old
    _ob_yes_after "$v" stopped-session
    assert_success
    run _om_plain
    assert_output --partial "  ▸ Recreating box main."
    refute_output --partial "Kept box"
    run _ob_calls run
    assert_output "1"
    run engine_state "$cname"
    assert_output "running"
  done
}

@test "old box: a yes stops nothing when Docker does not say whether the box runs" {
  local v
  for v in start resume claude shell login; do
    _ob_box running old
    rm -f "$BOX_ENGINE/fail-ps"
    _ob_yes_after "$v" unlisted
    assert_failure 1
    run _om_plain
    assert_output --partial "  ▸ Kept box main. The next launch asks again."
    refute_output --partial "Recreating box"
    refute_output --partial "is made again"
    _ob_no_removal
  done
}

# The pieces of a box behind a policy that stand on the host: with them a
# removal and a stop go to the gateway of the box too.
_ob_policy_pieces() { mkdir -p "$(_egress_policy_dir "$cname")"; }

# Nothing was stopped or removed by any name.
_ob_nothing_taken() {
  run grep -E '^docker (stop|rm|volume rm) ' "$DOCKER_CALLS"
  assert_output ""
}

@test "old box: a yes at a box that is gone stops and removes nothing by its name" {
  local v
  for v in start resume run claude shell login; do
    _ob_box running old
    _ob_policy_pieces
    rm -f "$TEST_TEMP/went"
    _ob_yes_after "$v" gone
    assert_success
    run _om_plain
    assert_output --partial "  ▸ Recreating box main."
    _ob_nothing_taken
    run _ob_calls run
    assert_output "1"
    run engine_state "$cname"
    assert_output "running"
  done
  # Another terminal makes the new box right after Docker said there is none.
  # cleat run makes a box in every case, so it is not among them.
  for v in start resume claude shell login; do
    _ob_box running old
    _ob_policy_pieces
    rm -f "$TEST_TEMP/went"
    _egress_box_absent() { engine_box "$cname" running own; }
    _ob_yes_after "$v" gone
    assert_success
    _ob_went_on "$v"
    _ob_nothing_taken
    run _ob_calls run
    assert_output "0"
    run engine_state "$cname"
    assert_output "running"
    run _ob_mounts_whole_folder
    assert_failure
  done
}

# cleat claude is told yes and the box is gone or was removed by the gate. Then
# <placed> stands under the name: a box of another terminal in that state, or
# none.
_ob_placed() {                           # <gone|old> <created|exited|running|none>
  local take=0
  OB_PLACED="$2"
  _ob_box running old
  _ob_policy_pieces
  _is_interactive() { return 0; }
  _ob_place() { [[ "$OB_PLACED" == none ]] || engine_box "$cname" "$OB_PLACED" own; }
  if [[ "$1" == gone ]]; then
    _ui_drain() { rm -r "$BOX_ENGINE/boxes/$cname"; }
    # Right after Docker said there is none.
    _egress_box_absent() { _ob_place; }
  else
    take=1
    _ui_drain() { :; }
    # Right after the removal.
    _egress_teardown() { docker rm -f "$1" > /dev/null; _ob_place; }
  fi
  run _ob_verb claude <<< y
  # Read before the asserts, which run commands of their own.
  OB_RC="$status"
  OB_OUT="$(_om_plain)"
  run _ob_calls rm
  assert_output "$take"
}

@test "old box: cleat claude enters a box another terminal made meanwhile only when it runs" {
  local how st
  for how in gone old; do
    # A box between its create and its start, or one that ended at once.
    for st in created exited; do
      _ob_placed "$how" "$st"
      assert_equal "$OB_RC" 1
      output="$OB_OUT"
      assert_output --partial "  ▸ Recreating box main."
      _ob_not_running claude
      refute_output --partial "SESSION"
      run grep -cE '^docker (exec|run|create|start) ' "$DOCKER_CALLS"
      assert_output "0"
      run engine_state "$cname"
      assert_output "$st"
    done
    _ob_placed "$how" running
    assert_equal "$OB_RC" 0
    output="$OB_OUT"
    assert_output --partial "SESSION"
    run _ob_calls run
    assert_output "0"
    _ob_placed "$how" none
    assert_equal "$OB_RC" 0
    output="$OB_OUT"
    assert_output --partial "SESSION"
    run _ob_calls run
    assert_output "1"
    run engine_state "$cname"
    assert_output "running"
  done
}

@test "old box: a box that is gone leaves what a removal leaves for the verb" {
  _ob_box running old
  _is_interactive() { return 0; }
  _ui_drain() { rm -r "$BOX_ENGINE/boxes/$cname"; }
  _OLD_BOXES_READ=1
  _OLD_BOXES="$cname|running"$'\n'"cleat-other-0a0a0a0a|running"$'\n'
  _old_box_gate "$cname" "$TEST_TEMP/project" claude <<< y > /dev/null
  assert_equal "$_OLD_BOX_REMADE" 1
  assert_equal "$_OLD_BOXES" "cleat-other-0a0a0a0a|running"$'\n'
  assert_equal "$_BOX_HOME_OF $_BOX_HOME $_BOX_MOUNTS_OF" "$cname absent "
}

# The two lines of a verb that needs a running box, for the output of the run.
_ob_not_running() {                      # <verb>
  if [[ "$1" == login ]]; then
    assert_output --partial "  ✖ Container $cname is not running.
    Start it:  cleat start
    Then sign in from inside the session with /login"
  else
    assert_output --partial "  ✖ Container $cname is not running.
    Start it with: cleat start"
  fi
}

@test "old box: after a yes that removed nothing no verb goes into a box that stopped meanwhile" {
  local v how
  for how in remade-stopped mute-stopped ending; do
    for v in claude shell login; do
      _ob_box running old
      rm -f "$BOX_ENGINE/fail-inspect"
      _ob_yes_after "$v" "$how"
      assert_failure 1
      run _om_plain
      assert_output --partial "    Recreate box main now? [Y/n]"
      refute_output --partial "Recreating box"
      case "$how" in
        mute-stopped) assert_output --partial "  ! Docker did not say how box main was made." ;;
        ending) assert_output --partial "  ▸ Kept box main. The next launch asks again." ;;
      esac
      _ob_not_running "$v"
      run grep -c "^docker exec" "$DOCKER_CALLS"
      assert_output "0"
      _ob_untouched exited
    done
  done
  # A start has a look of its own: it starts the new box as it is.
  for v in start resume; do
    _ob_box running old
    rm -f "$BOX_ENGINE/fail-inspect"
    _ob_yes_after "$v" remade-stopped
    assert_success
    assert_output --partial "SESSION"
    refute_output --partial "is not running"
    run _ob_calls start
    assert_output "1"
    run _ob_calls rm
    assert_output "0"
    run _ob_calls run
    assert_output "0"
  done
}

@test "old box: after a no or no answer no verb goes into a box that stopped meanwhile" {
  local v said
  for said in no end; do
    for v in claude shell login; do
      _ob_box running old
      _ob_question stopped
      if [[ "$said" == no ]]; then
        run _ob_verb "$v" <<< n
      else
        run _ob_verb "$v" < /dev/null
      fi
      assert_failure 1
      run _om_plain
      assert_output --partial "    Recreate box main now? [Y/n]"
      refute_output --partial "Recreating box"
      if [[ "$said" == no ]]; then
        assert_output --partial "  ▸ Kept box main. The next launch asks again."
      else
        refute_output --partial "Kept box"
      fi
      _ob_not_running "$v"
      run grep -c "^docker exec" "$DOCKER_CALLS"
      assert_output "0"
      _ob_untouched exited
    done
  done
}

# How often docker was asked whether the box runs, by its name.
_ob_looks() { grep -cFx "docker ps --filter name=^${cname}\$ --format {{.Names}}" "$DOCKER_CALLS"; }

@test "old box: the look behind the question is made once and only where it was put" {
  local v how
  sleep 200 >/dev/null 2>&1 3>&- &
  OB_PID=$!
  for v in claude shell login; do
    # Off a terminal, with a session in the box and where Docker does not
    # describe it nothing is asked. The one look is that of the verb.
    for how in off session mute; do
      _ob_box running old
      _is_interactive() { [[ "$how" != off ]]; }
      case "$how" in
        session) printf 'kind=claude exec=\ngen=%s\n' "$_HELPER_GEN" > "$CLEAT_RUN_DIR/$cname/.attached.$OB_PID" ;;
        mute) : > "$BOX_ENGINE/fail-inspect" ;;
      esac
      run _ob_verb "$v" <<< n
      assert_success
      refute_output --partial "[Y/n]"
      run _ob_looks
      assert_output "1"
      rm -f "$BOX_ENGINE/fail-inspect"
    done
    _ob_box running old
    _is_interactive() { return 0; }
    run _ob_verb "$v" <<< n
    assert_success
    assert_output --partial "[Y/n]"
    run _ob_looks
    assert_output "2"
  done
}

@test "old box: a box with a name is named in the question and in the command that stops it" {
  _BOX=trial
  _ob_box running old
  _fork_mark "$cname"
  mkdir -p "$(_fork_dir "$cname")"
  echo kept > "$(_fork_dir "$cname")/work"
  _is_interactive() { return 0; }
  run _ob_verb start <<< n
  run _om_plain
  assert_output --partial "    Recreate box trial now? [Y/n]"
  assert_line "    cleat stop trial"
  _ob_no_removal
  # A yes keeps the copy of a fork box.
  run _ob_verb start <<< y
  assert_success
  run _ob_calls run
  assert_output "1"
  run cat "$(_fork_dir "$cname")/work"
  assert_output "kept"
}

@test "old box: after a no a box that stops before the start is made again, with one question in all" {
  local v
  for v in start resume; do
    _ob_box running old
    _is_interactive() { return 0; }
    _resolve_config_drift() { echo exited > "$BOX_ENGINE/boxes/$cname/state"; }
    run _ob_verb "$v" <<< n
    assert_success
    run _om_plain
    assert_output --partial "  ▸ Kept box main. The next launch asks again."
    assert_line "  ▸ Box main is made again: its mounts are old."
    run grep -c "Recreate box" <<< "$output"
    assert_output "1"
    run _ob_calls start
    assert_output "0"
    run _ob_calls run
    assert_output "1"
  done
}

@test "old box: a yes at a box whose session folder is a link keeps it" {
  local v key
  for v in claude shell; do
    _ob_box running old
    _om_link
    _is_interactive() { return 0; }
    run _ob_verb "$v" <<< y
    assert_failure 1
    assert_output --partial "the session folder of this project is a link."
    _ob_no_removal
    rm -f "$HOME/.claude/projects/$key"
  done
}

@test "old box: a running box Docker does not speak of is entered with one line and no question" {
  local v how
  for how in fail-inspect empty-inspect; do
    for v in $_OB_VERBS; do
      _ob_box running old
      rm -f "$BOX_ENGINE"/fail-* "$BOX_ENGINE"/empty-*
      : > "$BOX_ENGINE/$how"
      _is_interactive() { return 0; }
      run _ob_verb "$v" <<< y
      assert_success
      refute_output --partial "[Y/n]"
      refute_output --partial "Check that Docker is healthy"
      run _om_plain
      printf '%s\n' "$output" > "$TEST_TEMP/said"
      _ob_went_on "$v"
      run grep -cFx "  ! Docker did not say how box main was made." "$TEST_TEMP/said"
      assert_output "1"
      _ob_no_removal
    done
  done
}

# ── The other boxes of an older Cleat, named once a launch ──────────────────

@test "old boxes elsewhere: a launch counts every running one but its own, once. It goes on" {
  local v
  for v in start resume claude; do
    rm -rf "$TEST_TEMP/engine"
    _ob_box running old
    _is_interactive() { return 1; }
    # Its sibling of this project, one of another project, one that a name of
    # this project's hash hides in, one that is paused, two that do not run
    # and one with a folder of its own.
    engine_box "$cname-side" running old
    engine_box cleat-other-0a0a0a0a running old
    engine_box "cleat-${cname##*-}-0b0b0b0b" paused old
    engine_box cleat-gone-0c0c0c0c exited old
    engine_box cleat-made-0d0d0d0d created old
    engine_box cleat-new-0e0e0e0e running own
    _OLD_BOXES_READ=""
    : > "$DOCKER_CALLS"
    run _ob_verb "$v"
    assert_success
    assert_output --partial "SESSION"
    run _om_plain
    assert_line "  ! 3 other running boxes need a recreate. List them with:"
    assert_line "    cleat ps"
    run grep -c "volume=/home/coder/.claude" "$DOCKER_CALLS"
    assert_output "1"
    # One is one.
    rm -rf "$BOX_ENGINE/boxes/$cname-side" "$BOX_ENGINE/boxes/cleat-${cname##*-}-0b0b0b0b"
    run _ob_verb "$v"
    run _om_plain
    assert_line "  ! 1 other running box needs a recreate. List it with:"
    # None is no line.
    rm -rf "$BOX_ENGINE/boxes/cleat-other-0a0a0a0a"
    run _ob_verb "$v"
    refute_output --partial "other running"
    # Not told is said and stops nothing.
    : > "$BOX_ENGINE/fail-list"
    run _ob_verb "$v"
    assert_success
    assert_output --partial "SESSION"
    run _om_plain
    assert_line "  ! Docker did not say whether other boxes need a recreate."
  done
}

# ── A linked file of the host's Claude folder whose text a box gets ─────────

@test "linked file: a launch that makes a box on a Mac names the target whose text the box gets" {
  local esc=$'\033'
  _ob_box exited own
  # The target lies in the home folder of the test, so the line that names
  # it is as long under every temp folder. Under the one of a Mac a target
  # in the temp folder is cut at 72 columns before its name.
  mkdir -p "$HOME/dots"
  printf 'memory\n' > "$HOME/dots/mem${esc}[2J.md"
  printf '{}\n' > "$HOME/.claude/base.json"
  rm -f "$HOME/.claude/CLAUDE.md" "$HOME/.claude/settings.json"
  ln -s "$HOME/dots/mem${esc}[2J.md" "$HOME/.claude/CLAUDE.md"
  ln -s base.json "$HOME/.claude/settings.json"
  # A box that is only started again gets no line.
  run cmd_start "$TEST_TEMP/project"
  assert_success
  refute_output --partial "is a link."
  rm -r "$BOX_ENGINE/boxes/$cname"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "SESSION"
  refute_output --partial "mem${esc}[2J"
  # Amber on both of its rows.
  assert_output --partial "$(printf '%b' "    ${AMBER}~/.claude/base.json${RESET}")"
  run _om_plain
  assert_line "  ! ~/.claude/CLAUDE.md is a link. This box gets the text of its target:"
  assert_line "  ! ~/.claude/settings.json is a link. This box gets the text of its target:"
  assert_line "    ~/.claude/base.json"
  assert_line "    ~/dots/mem[2J.md"
  # A plain file and a link to nothing hand over no other file's text.
  rm -f "$HOME/.claude/CLAUDE.md" "$HOME/.claude/settings.json"
  printf 'mine\n' > "$HOME/.claude/CLAUDE.md"
  ln -s nowhere.json "$HOME/.claude/settings.json"
  rm -r "$BOX_ENGINE/boxes/$cname"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  refute_output --partial "is a link."
}

@test "linked file: a chain of links names the file at its end and no link on the way" {
  local i d="$TEST_TEMP/dots"
  _ob_box exited own
  mkdir -p "$d/deep"
  rm -f "$HOME/.claude/CLAUDE.md" "$HOME/.claude/settings.json"
  # Two links: one beside the first, then an absolute one.
  printf 'memory\n' > "$d/memory.md"
  ln -s mid "$HOME/.claude/CLAUDE.md"
  ln -s "$d/memory.md" "$HOME/.claude/mid"
  # Three: an absolute one, then two that count from the folder they lie in.
  printf '{}\n' > "$d/deep/last.json"
  ln -s "$d/one" "$HOME/.claude/settings.json"
  ln -s deep/two "$d/one"
  ln -s last.json "$d/deep/two"
  rm -r "$BOX_ENGINE/boxes/$cname"
  # The cut at 72 columns would take the name of the file in a long temp folder.
  _ui_cut() { _UI_T="$1"; }
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "SESSION"
  run _om_plain
  assert_output --partial "  ! ~/.claude/CLAUDE.md is a link. This box gets the text of its target:
    $d/memory.md
"
  assert_output --partial "  ! ~/.claude/settings.json is a link. This box gets the text of its target:
    $d/deep/last.json
"
  refute_output --partial "/mid"
  refute_output --partial "/one"
  refute_output --partial "/two"
  # A chain longer than the bound names the last target it reached.
  printf 'memory\n' > "$d/hop18"
  for (( i = 1; i < 18; i++ )); do ln -s "hop$((i + 1))" "$d/hop$i"; done
  rm -f "$HOME/.claude/CLAUDE.md"
  ln -s "$d/hop1" "$HOME/.claude/CLAUDE.md"
  run _note_linked_claude_files
  assert_success
  run _om_plain
  assert_line "    $d/hop16"
}

@test "linked file: a Linux host names no target and a launch there refuses the link" {
  _ob_box exited old
  pin_box_linux
  printf '{}\n' > "$TEST_TEMP/base.json"
  rm -f "$HOME/.claude/settings.json"
  ln -s "$TEST_TEMP/base.json" "$HOME/.claude/settings.json"
  run _note_linked_claude_files
  assert_success
  assert_output ""
  rm -r "$BOX_ENGINE/boxes/$cname"
  run cmd_start "$TEST_TEMP/project"
  assert_failure 1
  assert_output --partial "~/.claude/settings.json is a link. A box could replace it."
  refute_output --partial "This box gets the text"
  refute_output --partial "SESSION"
}

# ── A name of the Claude folder that is a link (Linux and WSL2) ─────────────

# A box of the project on a Linux host.
_cn_box() {                              # none|exited|running
  _ob_box "${1/none/exited}" old
  pin_box_linux
  if [ "$1" = none ]; then
    rm -r "$BOX_ENGINE/boxes/$cname"
    rm -rf "${CLEAT_RUN_DIR:?}/$cname"
  fi
  _cn_clear
}

_cn_clear() { rm -rf "$HOME/.claude"; mkdir -p "$HOME/.claude"; }

# A link of the user's, to a file or a folder of a dotfiles folder.
_cn_link() {                             # <name> <what it leads to>
  mkdir -p "$TEST_TEMP/dots/folder"
  echo '{}' > "$TEST_TEMP/dots/file"
  rm -rf "$HOME/.claude/$1"
  ln -s "$TEST_TEMP/dots/$2" "$HOME/.claude/$1"
}

# Every name below the two folders a launch writes to and what is in each file.
_cn_seen() {
  find "$HOME/.claude" "$CLEAT_CONFIG_DIR" | sort
  find "$HOME/.claude" "$CLEAT_CONFIG_DIR" -type f -exec cksum {} \; | sort
}

# The refusal, once, with no session behind it.
_cn_refused() {                          # <name>
  assert_failure 1
  refute_output --partial "SESSION"
  run _om_plain
  assert_output --partial "  ✖ ~/.claude/$1 is a link. A box could replace it.
    Not your link? Read what it leads to before anything else.
    Yours? Put a real file or folder in its place, then rerun."
  run grep -c " is a link[.]" <<< "$output"
  assert_output "1"
}

@test "claude names: cleat run with no box refuses a name that is a link before it makes anything" {
  local cname before
  _cn_box none
  _cn_link settings.json file
  before="$(_cn_seen)"
  run cmd_run "$TEST_TEMP/project"
  refute_output --partial "Image ready"
  _cn_refused settings.json
  _ob_untouched gone
  run _cn_seen
  assert_output "$before"
}

@test "claude names: cleat run refuses a link that leads nowhere and keeps the stopped box" {
  local cname before
  _cn_box exited
  _cn_link commands nowhere
  before="$(_cn_seen)"
  run cmd_run "$TEST_TEMP/project"
  _cn_refused commands
  _ob_untouched exited
  run _cn_seen
  assert_output "$before"
}

@test "claude names: start and resume refuse a name that is a link before they ask or make anything" {
  local cname before st v
  for st in exited none; do
    for v in cmd_start cmd_resume; do
      _cn_box "$st"
      _cn_link CLAUDE.md file
      # A changed config would be asked about: the refusal comes first.
      _resolve_config_drift() { echo "DRIFT ASKED"; }
      before="$(_cn_seen)"
      run "$v" "$TEST_TEMP/project"
      refute_output --partial "DRIFT ASKED"
      _cn_refused CLAUDE.md
      _ob_untouched "${st/none/gone}"
      run _cn_seen
      assert_output "$before"
    done
  done
}

@test "claude names: a start of a box older than the kits is refused too" {
  local cname v
  for v in cmd_start cmd_resume; do
    _cn_box exited
    run _container_has_kit_mounts "$cname"
    assert_failure
    _BOX_MOUNTS_OF=""
    _cn_link settings.json file
    run "$v" "$TEST_TEMP/project"
    _cn_refused settings.json
    _ob_untouched exited
  done
}

@test "claude names: a link that comes while cleat run waits is refused right before the bind" {
  local cname
  _cn_box none
  image_exists() { return 1; }
  # During the pull of the image.
  _do_pull() { _cn_link settings.json file; }
  run cmd_run "$TEST_TEMP/project"
  _cn_refused settings.json
  _ob_untouched gone
  run ls -A "$HOME/.claude"
  assert_output "settings.json"
}

@test "claude names: a link that comes while a start or a resume waits is refused right before the start" {
  local cname v
  for v in cmd_start cmd_resume; do
    _cn_box exited
    # While a question waits that is answered no.
    _resolve_config_drift() { _cn_link settings.json file; }
    run "$v" "$TEST_TEMP/project"
    refute_output --partial "A running box could replace it."
    _cn_refused settings.json
    _ob_untouched exited
    run ls -A "$HOME/.claude"
    assert_output "settings.json"
  done
}

@test "claude names: a box that runs is left as it is where a recreate question is owed" {
  local cname v
  # setup() put a stand-in in the place of the question about a changed config.
  source_cli
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  for v in cmd_start cmd_resume cmd_claude; do
    _cn_box running
    _is_tty() { return 0; }
    _container_config_hash() { printf 'v%s:old\negress=\nspec=\n' "$_CONFIG_FP_VERSION"; }
    # With no link the question is asked.
    run "$v" "$TEST_TEMP/project" <<< "n"
    assert_success
    assert_output --partial "Config changed"
    _ob_no_removal
    _cn_clear
    _cn_link settings.json file
    run "$v" "$TEST_TEMP/project" <<< "y"
    refute_output --partial "Config changed"
    _cn_refused settings.json
    _ob_no_removal
  done
}

@test "claude names: cleat egress off refuses before it writes the mode or removes the box" {
  local cname
  _cn_box running
  _CLEAT_CALLER_DIR="$TEST_TEMP/project"
  _egress_resolve() { _EG_MODE=strict; }
  _egress_label_read() { return 1; }
  _daemon_up() { return 0; }
  _egress_write_box_mode() { echo "write" >> "$TEST_TEMP/did"; }
  _cn_link settings.json file
  run cmd_egress_off "$cname" 1
  _cn_refused settings.json
  run test -e "$TEST_TEMP/did"
  assert_failure
  _ob_no_removal
}

@test "claude names: the recreate offer of the egress gate is not made over a link" {
  local cname rc=0
  _cn_box running
  _egress_on_terminal() { return 0; }
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  # It asks only in the shell of the launch, never in a subshell, so it runs
  # here with its output in a file. With no link it asks.
  _egress_recreate_offer "$cname" start > "$TEST_TEMP/o1.out" 2>&1 <<< "n" || true
  run cat "$TEST_TEMP/o1.out"
  assert_output --partial "under the policy now?"
  _cn_link settings.json file
  _egress_recreate_offer "$cname" start > "$TEST_TEMP/o2.out" 2>&1 <<< "y" || rc=$?
  assert_equal "$rc" 1
  run cat "$TEST_TEMP/o2.out"
  refute_output --partial "under the policy now?"
  run _om_plain
  assert_line --index 0 "  ✖ ~/.claude/settings.json is a link. A box could replace it."
  _ob_no_removal
}

@test "claude names: start, resume and claude name a link in amber and go on into a box that runs" {
  local cname v
  for v in cmd_start cmd_resume cmd_claude; do
    _cn_box running
    run "$v" "$TEST_TEMP/project"
    assert_success
    assert_output --partial "SESSION"
    refute_output --partial " is a link."
    refute_output --partial "Read what it leads to"
    # The longest name: neither row is wider than 78 columns.
    _cn_clear
    _cn_link scheduled_tasks.json file
    run "$v" "$TEST_TEMP/project"
    assert_success
    assert_output --partial "SESSION"
    assert_output --partial "$(printf '%b' "    ${AMBER}Read what it leads to before you run claude on this machine.${RESET}")"
    assert_output --partial "$(warn "~/.claude/scheduled_tasks.json is a link. A running box could replace it.")"
    run _om_plain
    assert_line "  ! ~/.claude/scheduled_tasks.json is a link. A running box could replace it."
    assert_line "    Read what it leads to before you run claude on this machine."
    refute_output --partial "A box could replace it."
    run grep -c " is a link[.]" <<< "$output"
    assert_output "1"
    _ob_no_removal
  done
}
