#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Integration: what the BUILT image does, against REAL Docker.
#
# Asserted on the image, never on the Dockerfile text, which would be a source
# grep. Unlike its siblings, a failed build FAILS this file rather than
# skipping it: every likely mistake in the https switch (a wrong path, the sed
# placed before ca-certificates is installed) surfaces as a failed build, and a
# skip reads as green. Only a missing docker or an unreachable daemon skips.
#
# Tagged apart from the image cleat runs, so this never replaces a user's own.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

IMAGE_TEST_TAG="cleat-imagetest"

setup_file() {
  if ! command -v docker &>/dev/null; then
    skip "docker not available"
  fi
  if ! docker info &>/dev/null; then
    skip "docker daemon not reachable"
  fi
  local repo_root _build_log
  repo_root="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  _build_log="$(docker build -q -t "$IMAGE_TEST_TAG" -f "$repo_root/docker/Dockerfile" "$repo_root/docker/" 2>&1)" || {
    echo "# docker build failed:" >&3
    echo "$_build_log" | sed 's/^/#   /' >&3
    false
  }
}

teardown_file() {
  docker rmi "$IMAGE_TEST_TAG" >/dev/null 2>&1 || true
}

setup() { _common_setup; IMAGE_TEST_BOXES=""; }
teardown() {
  local c
  for c in $IMAGE_TEST_BOXES; do docker rm -f "$c" >/dev/null 2>&1 || true; done
  _common_teardown
}

# One root shell in a throwaway container of the built image, entrypoint
# bypassed, nothing mounted.
_in_image() {
  docker run --rm --user root --entrypoint /bin/bash "$IMAGE_TEST_TAG" -c "$1"
}

@test "image: every Debian apt source is https" {
  run _in_image 'cat /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list 2>/dev/null | grep -E "^(URIs:|deb )"'
  assert_success
  assert_output --partial "URIs: https://deb.debian.org/debian"
  assert_output --partial "URIs: https://deb.debian.org/debian-security"
  refute_output --partial "http://"
}

@test "image: apt-get update fetches every Debian suite over https with no extra packages" {
  # apt-get update exits 0 even when every source fails to fetch, so the proof
  # is the fetched index and the absence of a fetch failure, never the rc.
  run _in_image 'apt-get update 2>&1; echo "--lists--"; ls /var/lib/apt/lists/; echo "--https--"; dpkg -s apt-transport-https >/dev/null 2>&1 && echo extra || echo none'
  assert_output --partial "https://deb.debian.org/debian bookworm InRelease"
  assert_output --partial "https://deb.debian.org/debian-security bookworm-security InRelease"
  refute_output --partial "http://deb.debian.org"
  refute_output --partial "Failed to fetch"
  refute_output --regexp "(^|[[:space:]])Err:"
  assert_output --partial "deb.debian.org_debian_dists_bookworm_InRelease"
  assert_output --partial "deb.debian.org_debian-security_dists_bookworm-security_InRelease"
  assert_line "none"
}

# ── A fresh box keeps the Claude Code binary out of its own layer (spec 7) ────
#
# A change of owner copies a file of the image into the container's own layer
# under overlayfs, even to the owner it already has. Until image spec 7 the
# entrypoint ran chown -R over ~/.local, so every fresh box at every uid held a
# whole copy of the binary. The figures are read with docker inspect --size,
# beside the engine's storage driver: under a driver that is not overlayfs the
# size says nothing either way, so the case skips there.

# _overlay_driver_or_skip: the engine's storage driver, or a skip that names it.
# overlay2 is the graph driver, overlayfs the snapshotter of the containerd
# image store. Both copy a file up at a change of owner.
_overlay_driver_or_skip() {
  IMAGE_TEST_DRIVER="$(docker info --format '{{.Driver}}' 2>/dev/null)"
  case "$IMAGE_TEST_DRIVER" in
    overlay2|overlayfs) ;;
    *) skip "the storage driver here is '${IMAGE_TEST_DRIVER:-unknown}', not overlayfs, so the size of a box's own layer shows no copy" ;;
  esac
}

# _fresh_box NAME UID:GID: a box of the built image the way cleat makes one
# (docker-init, the host ids passed in), its command a long sleep. The test
# adds NAME to IMAGE_TEST_BOXES first: under run this is a subshell.
_fresh_box() {
  docker run -d --init --name "$1" -e HOST_UID="${2%%:*}" -e HOST_GID="${2#*:}" \
    "$IMAGE_TEST_TAG" sleep 300 >/dev/null
}

# _await_handover NAME: waits until the entrypoint has handed over to su (the
# child of the init is no longer the script), bounded at two minutes.
_await_handover() {
  local ep="" i
  for i in $(seq 1 240); do
    ep="$(docker exec "$1" sh -c 'for c in $(cat /proc/1/task/1/children 2>/dev/null); do tr "\0" " " < "/proc/$c/cmdline"; echo; done' 2>/dev/null)" || ep=""
    case "$ep" in
      ""|*entrypoint.sh*) sleep 0.5 ;;
      *) return 0 ;;
    esac
  done
  echo "the entrypoint of $1 had not handed over after two minutes: ${ep:-nothing read}"
  return 1
}

# _small_layer RW BINARY: "small" when the layer RW is a number under a quarter
# of BINARY, else what it is.
_small_layer() {
  case "$2" in
    ''|*[!0123456789]*) echo "the size of the binary is not a number: '$2'"; return 0 ;;
  esac
  case "$1" in
    ''|*[!0123456789]*) echo "the size of the box's own layer is not a number: '$1'"; return 0 ;;
  esac
  if [ "$(( $1 * 4 ))" -lt "$2" ]; then echo small; else echo "the box's own layer is $1 bytes, the binary $2"; fi
}

@test "image: a fresh box keeps the Claude Code binary out of its own layer at a Mac's ids, at the image's and at the runner's" {
  _overlay_driver_or_skip
  local bin ids c rw n=0
  bin="$(_in_image 'stat -c %s "$(readlink -f /home/coder/.local/bin/claude)"')"
  run _small_layer 0 "$bin"
  assert_output "small"
  for ids in 501:20 1000:1000 "$(id -u):$(id -g)"; do
    n=$((n + 1))
    c="cleat-imagetest-box-$$-$n"
    IMAGE_TEST_BOXES="$IMAGE_TEST_BOXES $c"
    run _fresh_box "$c" "$ids"
    assert_success
    run _await_handover "$c"
    assert_success
    rw="$(docker inspect --size --format '{{.SizeRw}}' "$c" 2>/dev/null)"
    echo "# ids $ids, storage driver $IMAGE_TEST_DRIVER: the box's own layer $rw bytes, the binary $bin" >&3
    run _small_layer "$rw" "$bin"
    assert_output "small"
    # The box user, who owns the folders and not the binary, runs it and
    # writes where an update, a cache or a [setup] payload writes.
    run docker exec -u coder "$c" bash -c 'set -e
      /home/coder/.local/bin/claude --version
      touch /home/coder/.local/bin/cleat-imagetest
      touch /home/coder/.local/share/claude/versions/cleat-imagetest
      touch /home/coder/.cache/cleat-imagetest
      touch /home/coder/.npm/cleat-imagetest
      echo "# cleat-imagetest" >> /home/coder/.bashrc
      mkdir /home/coder/.config/cleat-imagetest
      echo writes-ok'
    assert_success
    assert_output --partial "(Claude Code)"
    assert_line "writes-ok"
    docker rm -f "$c" >/dev/null 2>&1 || true
  done
}
