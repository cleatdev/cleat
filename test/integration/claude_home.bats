#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Integration: the Claude folder of a box on a Mac is its own, on REAL Docker.
#
# The unit suite proves the docker arguments. What it cannot prove is that the
# share of a Mac's engine gives a box no way to a file of the user's Claude
# folder. This file writes one file under each name that matters into the
# folder of a sandbox home and starts a real box. The box must find none of the
# host's files and nothing it writes in its own folder may reach the host. It
# is asked once more after a stop and a start.
#
# The helpers are in claude_home.bash and need no engine. On Linux and WSL2 a
# box has the folder of the host as before, so the case skips there and says so.
# On a Mac a skip is no pass: the steps of the workflow that run this file look
# for the passed case in its log.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "claude_home"

setup_file() {
  if [ "$(uname -s)" != Darwin ]; then
    skip "a box on this host mounts the Claude folder of the host"
  fi
  if ! docker info > /dev/null 2>&1; then
    skip "no Docker daemon answers"
  fi
  local repo_root _build_log
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # A build that failed fails the case: a skip would read as green.
  _build_log="$(docker build -q -t cleat -f "$repo_root/docker/Dockerfile" "$repo_root/docker/" 2>&1)" || {
    echo "# docker build failed, nothing below was tested:" >&3
    echo "$_build_log" | sed 's/^/#   /' >&3
    return 1
  }
}

# The PATH the CLI passes on every exec. runuser resets the environment.
INT_BOX_PATH="/home/coder/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

setup() {
  _common_setup
  INT_PROJECT="$TEST_TEMP/int-claude-home"
  mkdir -p "$INT_PROJECT"
}

teardown() {
  local c
  c="$(int_cname 2>/dev/null)" || c=""
  if [ -n "$c" ]; then docker rm -f "$c" > /dev/null 2>&1 || true; fi
  _common_teardown
}

# The box finds no file of the host and nothing it writes arrives there.
_ch_look() {                             # <container> <state of the host before>
  run docker exec -i -u coder "$1" sh -c "$CH_PROBE" <<< "$(ch_all_names)"
  assert_success
  assert_output "done"
  run ch_host_state "$HOME/.claude"
  assert_output "$2"
}

@test "integration: the box's Claude folder is its own" {
  local cname before id
  ch_plant "$HOME/.claude"
  before="$(ch_host_state "$HOME/.claude")"
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  cname="$(int_cname)"
  # What it was given.
  run docker inspect --format '{{range .Mounts}}{{println .Destination}}{{end}}' "$cname"
  assert_success
  assert_line "/home/coder/.claude/settings.json"
  assert_line "/home/coder/.cleat-login"
  refute_line "/home/coder/.claude"
  # The settings the box reads are the ones Cleat wrote for it.
  run docker exec -u coder "$cname" cat /home/coder/.claude/settings.json
  assert_success
  assert_output "$(cat "$HOME/.config/cleat/run/$cname/settings/settings.json")"
  # Its login goes into the folder the boxes share. The variable moves the login
  # alone.
  run docker exec "$cname" printenv CLAUDE_SECURESTORAGE_CONFIG_DIR
  assert_output "/home/coder/.cleat-login"
  run docker exec "$cname" runuser -u coder -- env PATH="$INT_BOX_PATH" claude auth status --json
  # auth status exits 1 when it reads signed out.
  [ "$status" -le 1 ] || { echo "auth status died: rc=$status"; echo "$output"; return 1; }
  assert_output --partial '"loggedIn": false'
  assert_output --partial '/home/coder/.claude/projects'
  run docker exec -u coder "$cname" sh -c 'echo probe > /home/coder/.cleat-login/.probe'
  assert_success
  run cat "$HOME/.config/cleat/login/.probe"
  assert_output "probe"

  _ch_look "$cname" "$before"

  # The same box after a stop and a start.
  id="$(docker inspect --format '{{.Id}}' "$cname")"
  run "$CLI" stop
  assert_success
  # The start ends at the session, which has no terminal here. The box is up.
  run "$CLI" start < /dev/null
  run docker inspect --format '{{.State.Running}} {{.Id}}' "$cname"
  assert_output "true $id"
  # What the first look wrote is the box's own and goes before the second.
  run docker exec -i -u coder "$cname" sh -c 'cd /home/coder/.claude && while IFS= read -r n; do rm -f "$n"; done' <<< "$(ch_all_names)"
  assert_success
  _ch_look "$cname" "$before"
}
