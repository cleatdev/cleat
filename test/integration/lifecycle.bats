#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Integration: full container lifecycle against REAL Docker.
#
# These tests are the backstop for platform bugs. They use the real cleat
# binary against a real Docker daemon and verify end-to-end behavior.
#
# Skipped if docker is unavailable.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup_file() {
  if ! command -v docker &>/dev/null; then
    skip "docker not available"
  fi
  if ! docker info &>/dev/null; then
    skip "docker daemon not reachable"
  fi

  # Build the image once for all tests in this file
  local repo_root
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # Keep the build output. Throwing it away is how a broken image becomes a run
  # that skips all eight tests and still exits 0. Declare before assigning:
  # `local x="$(cmd)"` reports local's status, never the command's.
  local _build_log
  _build_log="$(docker build -q -t cleat -f "$repo_root/docker/Dockerfile" "$repo_root/docker/" 2>&1)" || {
    echo "# docker build failed, nothing below was tested:" >&3
    echo "$_build_log" | sed 's/^/#   /' >&3
    skip "could not build cleat image"
  }
}

setup() {
  _common_setup
  INT_PROJECT="$TEST_TEMP/int-project"
  mkdir -p "$INT_PROJECT"

  # Use a unique container name so tests don't collide
  INT_CNAME="cleat-int-$(date +%s)-$$"
  export INT_CNAME
}

teardown() {
  # Best-effort cleanup of any container created by this test
  docker rm -f "$INT_CNAME" >/dev/null 2>&1 || true
  # The image this tree built goes back under its name after a test of a
  # box's own image, also one that stopped half way.
  if docker image inspect cleat-int-base >/dev/null 2>&1; then
    docker tag cleat-int-base cleat >/dev/null 2>&1 || true
    docker rmi cleat-int-current cleat-int-base >/dev/null 2>&1 || true
  fi
  # Also remove the default cleat-named container if any
  local default_name
  default_name="$(int_cname 2>/dev/null)"
  [[ -n "$default_name" ]] && docker rm -f "$default_name" >/dev/null 2>&1 || true
  # Remove any box containers for this project (main cname is the prefix).
  if [[ -n "$default_name" ]]; then
    docker ps -aq --filter "name=^${default_name}" 2>/dev/null | while read -r _c; do
      [[ -n "$_c" ]] && docker rm -f "$_c" >/dev/null 2>&1 || true
    done
  fi
  _common_teardown
}

# ── Smoke: cleat --help works on the real binary ────────────────────────────

@test "integration: cleat --help runs against real system" {
  run "$CLI" --help
  assert_success
  assert_output --partial "Cleat"
}

# ── v0.6.5 regression: fresh container creation works on real Docker ─────────
# This is the test that would have caught v0.6.5 at integration level. On
# macOS Docker Desktop, this test would fail without the fix because the
# virtiofs nested bind-mount would error. On Linux, it passes even without
# the fix (Docker creates stub files on the host). The test is valuable on
# macOS runners and as documentation.

@test "integration: cleat run with .claude/ but no settings.json creates container" {
  mkdir -p "$INT_PROJECT/.claude"
  # Intentionally no settings.json or settings.local.json

  # Enable hooks cap so the project overlay code path runs
  export XDG_CONFIG_HOME="$TEST_TEMP/xdg"
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  cat > "$XDG_CONFIG_HOME/cleat/config" << 'EOF'
[caps]
hooks
EOF

  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  refute_output --partial "outside of rootfs"
  refute_output --partial "Container failed to start"
}

# ── v0.6.3 end-to-end: .cleat.env values visible inside shell ───────────────
# This is the test that would have caught the v0.6.3 env passthrough bug.
# Unit tests can verify the docker command is correctly built, but only an
# integration test can verify the value actually reaches the container process.

@test "integration: .cleat.env DATABASE_URL is visible via cleat shell" {
  cat > "$INT_PROJECT/.cleat.env" << 'EOF'
DATABASE_URL=postgres://integration-test/db
EOF
  cat > "$INT_PROJECT/.cleat" << 'EOF'
[caps]
env
EOF

  # Start a container for this project. Real docker.
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success

  # Non-interactive shell: feed a command to cleat shell via stdin
  local cname
  cname="$(int_cname)"
  run docker exec "$cname" printenv DATABASE_URL
  assert_success
  assert_output "postgres://integration-test/db"
}

# ── Boxes (concept/20-boxes.md): two boxes over one live workspace ──────────

@test "integration: two boxes are distinct containers sharing one /workspace; describe never recreates" {
  cd "$INT_PROJECT"
  local main_cname az_cname
  main_cname="$(int_cname main)"
  az_cname="$(int_cname az)"

  run "$CLI" run
  assert_success
  run "$CLI" run az
  assert_success

  # Two distinct, really-existing containers for this one project.
  [[ "$main_cname" != "$az_cname" ]] || { echo "names collided"; return 1; }
  docker inspect "$main_cname" >/dev/null 2>&1 || { echo "main container missing"; return 1; }
  docker inspect "$az_cname"   >/dev/null 2>&1 || { echo "az container missing"; return 1; }

  # Both bind-mount the SAME host path at /workspace: the live shared tree.
  local m_src a_src
  m_src="$(docker inspect "$main_cname" --format '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}')"
  a_src="$(docker inspect "$az_cname"   --format '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}')"
  [[ -n "$m_src" && "$m_src" == "$a_src" ]] || { echo "workspace mounts differ: '$m_src' vs '$a_src'"; return 1; }

  # The az box carries the sh.cleat.box label.
  run docker inspect "$az_cname" --format '{{index .Config.Labels "sh.cleat.box"}}'
  assert_output "az"

  # `cleat describe` must NOT recreate the container (host-side metadata): the
  # writable layer (e.g. an `az login`) must survive. Verify the container ID
  # is unchanged across a describe.
  local before after
  before="$(docker inspect --format '{{.Id}}' "$az_cname")"
  "$CLI" describe az "cloud box" >/dev/null
  after="$(docker inspect --format '{{.Id}}' "$az_cname")"
  [[ "$before" == "$after" ]] || { echo "describe recreated the container!"; return 1; }

  docker rm -f "$main_cname" "$az_cname" >/dev/null 2>&1 || true
}

# ── Docker capability (concept/15): coder reaches the host daemon; heal is safe ──

@test "integration: docker cap, coder reaches the daemon, and the self-heal is idempotent" {
  cd "$INT_PROJECT"
  run "$CLI" --cap docker run
  assert_success
  local cname
  cname="$(int_cname)"

  # The entrypoint adds coder to the socket's owning group at container start so
  # coder can reach the mounted /var/run/docker.sock. Up to image spec 6 it did
  # so last, after chown -R ~/.local, which copied the whole Claude Code binary
  # (about 400 MB) into a fresh box's writable layer and synced it. A
  # non-interactive run does not heal the group from the host, so until then
  # nothing had added it. On a slow runner disk that took longer than the five
  # seconds this test used to poll. CI run 12 failed with coder outside the
  # group. From spec 7 the group comes right after the remap, before every
  # fixup. The group of the socket must be in `id coder` within the bound. The
  # wait for the hand over to su (the child of the init) stays before the
  # probe, bounded at two minutes. This still fails hard (with diagnostics) if
  # coder cannot connect once the entrypoint is done.
  local ep="" i grp=""
  for i in $(seq 1 240); do
    grp="$(docker exec "$cname" sh -c 'g=$(stat -c %g /var/run/docker.sock) && id -G coder | tr " " "\n" | grep -qx "$g" && echo in-group' 2>/dev/null)" || grp=""
    [ "$grp" = in-group ] && break
    sleep 0.5
  done
  run echo "${grp:-coder is not in the group of the socket within two minutes: $(docker exec "$cname" id coder 2>&1)}"
  assert_output "in-group"
  for i in $(seq 1 240); do
    ep="$(docker exec "$cname" sh -c 'for c in $(cat /proc/1/task/1/children 2>/dev/null); do tr "\0" " " < "/proc/$c/cmdline"; echo; done' 2>/dev/null)" || ep=""
    case "$ep" in *entrypoint.sh*) sleep 0.5 ;; *) break ;; esac
  done
  local ok=""
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if docker exec "$cname" runuser -u coder -- docker version >/dev/null 2>&1; then ok=1; break; fi
    sleep 0.5
  done
  if [ -z "$ok" ]; then
    # `stat -c` is GNU only. BSD stat (macOS) needs -f with different verbs, and
    # a diagnostic that itself errors out just hides the failure it exists for.
    if stat -c '%g' . >/dev/null 2>&1; then
      echo "DIAG host-sock:  $(stat -c '%g %U:%G %a' /var/run/docker.sock 2>&1)"
    else
      echo "DIAG host-sock:  $(stat -f '%g %Su:%Sg %Lp' /var/run/docker.sock 2>&1)"
    fi
    echo "DIAG entrypoint: ${ep:-none}"
    echo "DIAG in-sock:    $(docker exec "$cname" stat -c '%g %U:%G %a' /var/run/docker.sock 2>&1)"
    echo "DIAG coder-id:   $(docker exec "$cname" id coder 2>&1)"
    echo "DIAG runuser-id: $(docker exec "$cname" runuser -u coder -- id 2>&1)"
    echo "DIAG as-root:    $(docker exec "$cname" docker version 2>&1 | tail -2)"
    echo "DIAG as-coder:   $(docker exec "$cname" runuser -u coder -- docker version 2>&1 | tail -2)"
  fi

  # coder can talk to the host daemon through the mounted /var/run/docker.sock.
  run docker exec "$cname" runuser -u coder -- docker version
  assert_success

  # The per-exec self-heal must be idempotent: re-running it on an already-OK
  # container keeps coder's access working (doesn't strip the group / break it).
  cli_call _heal_docker_sock "$cname"
  run docker exec "$cname" runuser -u coder -- docker version
  assert_success

  docker rm -f "$cname" >/dev/null 2>&1 || true
}

# ── Base image (concept/14): ships the expected Node major ───────────────────

@test "integration: base image ships Node 24" {
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  local cname
  cname="$(int_cname)"
  run docker exec "$cname" node --version
  assert_success
  [[ "$output" == v24* ]] || { echo "expected Node 24, got: $output"; return 1; }
}

# ── Kits (concept/34): merged read-only view in the box, host untouched ──────
# Only an integration test can prove the three load-bearing claims at once:
# the mask is truly read-only from inside the cage (mount-level, even as
# root), the merge is what Claude actually reads, and a `kit off` lands in a
# RUNNING container without a restart (the inode-stable in-place rewrite).

@test "integration: kitted box sees the merged view read-only; host untouched; kit off lands live" {
  cd "$INT_PROJECT"
  local cname
  cname="$(int_cname)"

  # Host global memory + a personal agent that must survive the merge.
  echo "MY GLOBAL RULES" > "$HOME/.claude/CLAUDE.md"
  mkdir -p "$HOME/.claude/agents"
  echo "mine" > "$HOME/.claude/agents/my-agent.md"
  mkdir -p "$HOME/.claude/skills/my-skill"
  echo "MY OWN SKILL" > "$HOME/.claude/skills/my-skill/SKILL.md"

  # Enable the kit (piped confirm), then create the box.
  run bash -c "echo y | '$CLI' kit plan-big-execute-small"
  assert_success
  run "$CLI" run
  assert_success

  # Inside the box: user content first, then box notes, kit section appended.
  run docker exec "$cname" head -1 /home/coder/.claude/CLAUDE.md
  assert_output "MY GLOBAL RULES"
  run docker exec "$cname" cat /home/coder/.claude/CLAUDE.md
  assert_output --partial "Cleat box notes"
  assert_output --partial "Cleat kit: plan-big-execute-small"

  # Agents: the user's own beside the kit's.
  run docker exec "$cname" ls /home/coder/.claude/agents
  assert_output --partial "my-agent.md"
  assert_output --partial "kit-worker.md"

  # Every instruction-surface mask is read-only from inside the cage, even as
  # root: memory, subagents, slash commands, skills AND plugins. skills is the
  # one that shipped writable (found 2026-07-25 by exactly this probe run by
  # hand: touch ~/.claude/skills/.probe succeeded while the commands probe
  # returned "Read-only file system"). It matters most because Claude Code
  # auto-loads whatever sits there and can invoke it with no user action.
  run docker exec "$cname" sh -c 'echo pwned >> /home/coder/.claude/CLAUDE.md'
  assert_failure
  run docker exec "$cname" sh -c 'echo pwned > /home/coder/.claude/agents/evil.md'
  assert_failure
  run docker exec "$cname" sh -c 'echo pwned > /home/coder/.claude/commands/evil.md'
  assert_failure
  run docker exec "$cname" sh -c 'mkdir -p /home/coder/.claude/skills/evil'
  assert_failure
  run docker exec "$cname" sh -c 'echo pwned > /home/coder/.claude/plugins/evil.json'
  assert_failure

  # ...and the box can still READ the user's own skills through the seed copy.
  run docker exec "$cname" cat /home/coder/.claude/skills/my-skill/SKILL.md
  assert_output --partial "MY OWN SKILL"


  # The host is untouched: no kit content in the real ~/.claude.
  run cat "$HOME/.claude/CLAUDE.md"
  assert_output "MY GLOBAL RULES"
  [ ! -e "$HOME/.claude/agents/kit-worker.md" ]

  # `kit off` regenerates in place: the RUNNING container's bind (same inode)
  # drops the kit section immediately, no restart. The box notes remain: they
  # ride every composed CLAUDE.md, kit or not.
  run bash -c "'$CLI' kit off"
  assert_success
  run docker exec "$cname" head -1 /home/coder/.claude/CLAUDE.md
  assert_output "MY GLOBAL RULES"
  run docker exec "$cname" cat /home/coder/.claude/CLAUDE.md
  refute_output --partial "Cleat kit:"
  assert_output --partial "Cleat box notes"
  run docker exec "$cname" ls /home/coder/.claude/agents
  refute_output --partial "kit-worker.md"

  docker rm -f "$cname" >/dev/null 2>&1 || true
}

# ── v1.5.4: the input history bind source is host-only ──────────────────────
# The box plants a relative link at the old history name inside its session
# dir, which it mounts read-write. From there ../../../ is the host $HOME. A
# plain `docker start` (what a dashboard start runs) re-resolves every recorded
# bind source, so only a real engine can show the link is inert. The recreate
# through cleat must not follow it either.
@test "integration: a history link planted inside the box is inert after stop and start" {
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  local cname before
  cname="$(int_cname)"
  printf 'HOST-CANARY\n' > "$HOME/canary"
  touch -t 200001010000 "$HOME/canary"
  before="$(cli_call _path_mtime "$HOME/canary")"
  run docker exec "$cname" runuser -u coder -- bash -c \
    'cd /home/coder/.claude/projects/-workspace && rm -f history.jsonl && ln -s ../../../canary history.jsonl'
  assert_success

  docker stop "$cname" >/dev/null
  run docker start "$cname"
  assert_success
  run docker exec "$cname" cat /home/coder/.claude/history.jsonl
  refute_output --partial "HOST-CANARY"

  docker stop "$cname" >/dev/null
  run "$CLI" run
  assert_success
  run docker exec "$cname" cat /home/coder/.claude/history.jsonl
  refute_output --partial "HOST-CANARY"

  run cat "$HOME/canary"
  assert_output "HOST-CANARY"
  run cli_call _path_mtime "$HOME/canary"
  assert_output "$before"

  docker rm -f "$cname" >/dev/null 2>&1 || true
}

# ── v1.5.4: a stopped box starts again as the same container ───────────────
# Docker Desktop can report a box's bind sources under /host_mnt and cleat read
# them as gone, so a start made the box again (seen for caged boxes on a Mac).
# Only a real engine says which form it reports: each engine leg of CI runs
# this. A recreate fails with the mounts the engine reported for the stopped box.
@test "integration: a stopped box starts again as the same container" {
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  local cname before after mounts
  cname="$(int_cname)"
  before="$(docker inspect -f '{{.Id}}' "$cname")"
  run "$CLI" stop
  assert_success
  mounts="$(docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}} | {{end}}' "$cname")"
  # No terminal, so the session itself ends at once: what is asserted is what
  # happened before it.
  run _portable_timeout 180 "$CLI" start < /dev/null
  if [[ "$output" == *"Recreating container"* ]]; then
    echo "# the stopped box was made again. The engine reported: $mounts" >&3
  fi
  refute_output --partial "Recreating container"
  assert_output --partial "Claude launched"
  after="$(docker inspect -f '{{.Id}}' "$cname")"
  assert_equal "$after" "$before"
  docker rm -f "$cname" >/dev/null 2>&1 || true
}

# ── v1.5.4: clipboard readiness is written inside the box ──────────────────
# The host used to touch .host-ready in the clip dir the box has read-write, so
# a link renamed over it had the host create or re-stamp a file the box chose.
# A docker exec as coder writes it now. Only a real engine shows that exec can
# write the mount as coder and that a planted link is replaced in the box.
@test "integration: clipboard readiness is written inside the box and a planted link is replaced there" {
  cd "$INT_PROJECT"
  run "$CLI" run
  assert_success
  local cname clip out
  cname="$(int_cname)"
  clip="$HOME/.config/cleat/run/$cname/clip"
  out="$TEST_TEMP/int-outside"
  mkdir -p "$out"
  rm -f "$clip/.host-ready"
  ln -s "$out/created" "$clip/.host-ready"

  run cli_call _clip_announce_ready "$cname"
  assert_success

  run test -L "$clip/.host-ready"
  assert_failure
  run test -f "$clip/.host-ready"
  assert_success
  run test -e "$out/created"
  assert_failure
  run docker exec "$cname" test -f /tmp/cleat-clip/.host-ready
  assert_success

  docker rm -f "$cname" >/dev/null 2>&1 || true
}

# ── The check of a box's own image ─────────────────────────────────────────
# A container carries its image's sh.cleat.image-spec in its own labels from
# its create on. It keeps it when the name moves to another image. A box is
# made here from a derived image one spec lower under the name cleat. Then
# the image this tree builds goes back under the name: a start off a terminal
# names the box in one line and starts the same container. With the derived
# image left under the name the image on the machine is older too, so a
# recreate could not help and nothing is said. The teardown puts the image of
# setup_file back under the name.

# The image this tree built, under a second name with the spec label a build
# of cleat gives it (the plain build of setup_file gives none). Then a
# derived image one spec lower goes under cleat.
_older_image_under_the_name() {
  local spec
  spec="$(awk -F= '/^_IMAGE_SPEC_VERSION=/ { v = $2 } END { print v + 0 }' "$CLI")"
  INT_OLDER_SPEC="$(( spec - 1 ))"
  docker tag cleat cleat-int-base || return 1
  printf 'FROM cleat-int-base\nLABEL sh.cleat.image-spec=%s\n' "$spec" \
    | docker build -q -t cleat-int-current -f - "$INT_PROJECT" >/dev/null || return 1
  printf 'FROM cleat-int-base\nLABEL sh.cleat.image-spec=%s\n' "$INT_OLDER_SPEC" \
    | docker build -q -t cleat -f - "$INT_PROJECT" >/dev/null || return 1
}

_current_image_back_under_the_name() {
  docker tag cleat-int-current cleat >/dev/null 2>&1 || true
}


@test "integration: a box made from an older image is named off a terminal and starts as the same container" {
  cd "$INT_PROJECT"
  _older_image_under_the_name
  run test -n "$INT_OLDER_SPEC"
  assert_success
  run "$CLI" run
  assert_success
  local cname before after
  cname="$(int_cname)"
  # The box carries the image's label, the older spec.
  run docker inspect -f '{{index .Config.Labels "sh.cleat.image-spec"}}' "$cname"
  assert_output "$INT_OLDER_SPEC"
  before="$(docker inspect -f '{{.Id}}' "$cname")"
  run "$CLI" stop
  assert_success
  _current_image_back_under_the_name
  run _portable_timeout 180 "$CLI" start < /dev/null
  # The words without their colours.
  run printf '%s' "$(printf '%s' "$output" | LC_ALL=C sed $'s/\033\\[[0-9;]*m//g')"
  assert_output --partial "$cname runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat"
  refute_output --partial "Recreate $cname now?"
  assert_output --partial "Claude launched"
  after="$(docker inspect -f '{{.Id}}' "$cname")"
  assert_equal "$after" "$before"
  docker rm -f "$cname" >/dev/null 2>&1 || true
}

@test "integration: a box made from the image still under the name is not named" {
  cd "$INT_PROJECT"
  _older_image_under_the_name
  run test -n "$INT_OLDER_SPEC"
  assert_success
  run "$CLI" run
  assert_success
  local cname before after
  cname="$(int_cname)"
  before="$(docker inspect -f '{{.Id}}' "$cname")"
  run "$CLI" stop
  assert_success
  # The derived image stays under the name: the image on the machine is as
  # old as the box, so a recreate could not help.
  run _portable_timeout 180 "$CLI" start < /dev/null
  refute_output --partial "older Cleat image"
  assert_output --partial "Claude launched"
  after="$(docker inspect -f '{{.Id}}' "$cname")"
  assert_equal "$after" "$before"
  docker rm -f "$cname" >/dev/null 2>&1 || true
}
