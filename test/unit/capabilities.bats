#!/usr/bin/env bats
load "../setup"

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

  # Disable clipboard and update check for cmd_ tests
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
  show_first_run_tip() { true; }
}

teardown() { _common_teardown; }

# ── git capability: docker run mounts ────────────────────────────────────

@test "git cap: mounts ~/.gitconfig read-only when enabled" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" ".gitconfig:/home/coder/.gitconfig:ro"
  assert_success
}

@test "git cap: skips gitconfig mount when ~/.gitconfig doesn't exist" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  local orig_home="$HOME"
  HOME="$TEST_TEMP/fakehome"
  mkdir -p "$HOME"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".gitconfig:/home/coder/.gitconfig"
  assert_success

  HOME="$orig_home"
}

@test "git cap: does not mount ssh keys" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.ssh"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".ssh:/home/coder/.ssh"
  assert_success
}

@test "no git cap: does not mount gitconfig" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".gitconfig:/home/coder/.gitconfig"
  assert_success
}

# ── ssh capability: docker run mounts ────────────────────────────────────

@test "ssh cap: mounts ~/.ssh read-only when enabled" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.ssh"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" ".ssh:/home/coder/.ssh:ro"
  assert_success
}

@test "ssh cap: skips ssh mount when ~/.ssh doesn't exist" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  local orig_home="$HOME"
  HOME="$TEST_TEMP/fakehome"
  mkdir -p "$HOME"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".ssh:/home/coder/.ssh"
  assert_success

  HOME="$orig_home"
}

@test "ssh cap: does not mount gitconfig" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".gitconfig:/home/coder/.gitconfig"
  assert_success
}

@test "no ssh cap: does not mount ssh keys" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.ssh"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".ssh:/home/coder/.ssh"
  assert_success
}

@test "ssh cap: SSH agent forwarding when SSH_AUTH_SOCK is a socket" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF
  local sock_path="$TEST_TEMP/ssh-test.sock"
  # Create a real Unix socket. Use nc -lU if available, fall back to python3.
  if command -v nc &>/dev/null && nc -h 2>&1 | grep -q '\-U'; then
    nc -lU "$sock_path" &
    local sock_pid=$!
  elif command -v python3 &>/dev/null; then
    python3 -c "
import socket, sys, time
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1])
s.listen(1)
time.sleep(30)
" "$sock_path" &
    local sock_pid=$!
  else
    skip "No tool available to create Unix socket"
  fi
  # Wait for the socket file to appear
  for _i in 1 2 3 4 5; do [[ -S "$sock_path" ]] && break; sleep 0.1; done
  [[ -S "$sock_path" ]] || { kill "$sock_pid" 2>/dev/null; skip "Socket creation timed out"; }

  SSH_AUTH_SOCK="$sock_path"

  run cmd_run "$TEST_TEMP/project"
  # End the listener before any assert: a failed assert leaves the test and
  # nc -lU would wait for a connection for ever, holding bats with it.
  kill "$sock_pid" 2>/dev/null || true
  wait "$sock_pid" 2>/dev/null || true
  assert_success
  run assert_docker_run_has "$cname" "SSH_AUTH_SOCK=/tmp/ssh-agent.sock"
  assert_success
  run assert_docker_run_has "$cname" "$sock_path:/tmp/ssh-agent.sock"
  assert_success
  # The section for Claude names the agent from the mounts this create made.
  run cat "$CLEAT_RUN_DIR/$cname/kit/.cleat-section"
  assert_output --partial "their SSH agent"

  kill "$sock_pid" 2>/dev/null || true
  unset SSH_AUTH_SOCK
}

@test "ssh cap: no SSH forwarding when SSH_AUTH_SOCK unset" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF
  unset SSH_AUTH_SOCK

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" "SSH_AUTH_SOCK"
  assert_success
}

@test "ssh cap: no SSH forwarding when SSH_AUTH_SOCK is not a socket" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
ssh
EOF
  SSH_AUTH_SOCK="$TEST_TEMP/not-a-socket"
  touch "$SSH_AUTH_SOCK"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" "SSH_AUTH_SOCK"
  assert_success

  unset SSH_AUTH_SOCK
}

@test "git+ssh caps together: mounts both gitconfig and ssh" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.ssh"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
ssh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" ".gitconfig:/home/coder/.gitconfig:ro"
  assert_success
  run assert_docker_run_has "$cname" ".ssh:/home/coder/.ssh:ro"
  assert_success
}

# ── gh capability: docker run mounts ─────────────────────────────────────

@test "gh cap: mounts ~/.config/gh read-write when enabled" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
gh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  # Read-write (no :ro) so `gh auth login` writes tokens back to host
  run assert_docker_run_has "$cname" ".config/gh:/home/coder/.config/gh"
  assert_success
  # Must NOT have :ro flag
  run assert_docker_run_lacks "$cname" ".config/gh:/home/coder/.config/gh:ro"
  assert_success
}

@test "gh cap: creates ~/.config/gh if missing" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  local orig_home="$HOME"
  HOME="$TEST_TEMP/fakehome"
  mkdir -p "$HOME"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
gh
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  # Dir should be created by cmd_run
  [[ -d "$HOME/.config/gh" ]] || {
    echo "~/.config/gh was not created"
    return 1
  }
  run assert_docker_run_has "$cname" ".config/gh:/home/coder/.config/gh"
  assert_success

  HOME="$orig_home"
}

@test "no gh cap: does not mount gh config" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.config/gh"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" ".config/gh:/home/coder/.config/gh"
  assert_success
}

# ── docker capability: docker run mounts ──────────────────────────────────
#
# Design rationale: concept/15-docker-capability.md. Opt-in only. When active,
# the host docker socket is mounted (sibling containers), the project is
# bind-mounted at its HOST path (in addition to /workspace) so `$(pwd)`
# returns a host-valid path inside the container, and workdir is set to that
# host path. Also exports CLEAT_HOST_PROJECT for scripts.

@test "docker cap: mounts /var/run/docker.sock when enabled" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  # Pin a host-local daemon whose socket resolves to /var/run/docker.sock so the
  # bound source is deterministic on every leg of the host matrix.
  unset DOCKER_HOST
  _docker_pool_is_vm() { return 1; }
  _docker_context_endpoint() { echo "unix:///var/run/docker.sock"; }

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
}

# ── Engine-aware docker socket (rootless / Colima / remote) + missing-socket
# guard. The cap must bind the REAL host socket for the active engine, never a
# blind /var/run/docker.sock, and must NEVER bind a missing source (which makes
# the engine create a phantom directory on the host). Source: DOCKER_HOST wins
# over the active context. See _resolve_host_docker_sock / _host_sock_is_live.

@test "docker cap: host-local rootless daemon binds the real /run/user/<uid> socket" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  _docker_pool_is_vm() { return 1; }   # host-local daemon (native Linux rootless)
  _docker_context_endpoint() { echo "unix:///run/user/1000/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/run/user/1000/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: a VM-backed daemon (Colima/Docker Desktop) binds the in-VM socket, not the host forward" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  # A VM daemon's real socket is /var/run/docker.sock INSIDE the VM; the host
  # context path (~/.colima/...) is only a forward the VM cannot bind. cleat
  # must bind the in-VM path, NEVER the resolved host path.
  _docker_pool_is_vm() { return 0; }
  _docker_context_endpoint() { echo "unix:///Users/dev/.colima/default/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" ".colima"
  assert_success
}

@test "docker cap: DOCKER_HOST wins over the context for the socket source" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }   # host-local daemon
  _docker_context_endpoint() { echo "unix:///var/run/docker.sock"; }   # would lose
  export DOCKER_HOST="unix:///run/user/1000/docker.sock"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/run/user/1000/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: a missing socket is NOT mounted (no phantom host directory)" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  _docker_pool_is_vm() { return 1; }   # host-local daemon (guard only applies here)
  _docker_context_endpoint() { echo "unix:///run/user/1000/docker.sock"; }
  _host_sock_is_live() { return 1; }    # the socket is absent on the host
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "no live Docker socket"
  run assert_docker_run_lacks "$cname" ":/var/run/docker.sock"
  assert_success
}

@test "docker cap: a remote (tcp) daemon passes DOCKER_HOST instead of a socket bind" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  export DOCKER_HOST="tcp://10.0.0.5:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  # A plain (non-TLS) tcp daemon on :2375 must NOT trigger the TLS-certs warning.
  refute_output --partial "TLS"
  run assert_docker_run_has "$cname" "DOCKER_HOST=tcp://10.0.0.5:2375"
  assert_success
  run assert_docker_run_lacks "$cname" ":/var/run/docker.sock"
  assert_success
}

@test "docker cap: Colima on Linux is detected as a VM, binds the in-VM socket not the host forward" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  # A Linux host running Colima: not macOS, not Docker Desktop (the in-VM
  # `docker info` names the guest distro), but the daemon IS in a Lima VM. The
  # context socket is the host forward path under $HOME; the daemon resolves
  # binds in-VM at /var/run/docker.sock. _docker_pool_is_vm detects this by the
  # socket living under the user's HOME dot-dir.
  _is_macos() { return 1; }
  _is_docker_desktop() { return 1; }
  _docker_context_endpoint() { echo "unix://$HOME/.colima/default/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" ".colima"
  assert_success
}

@test "docker cap: Rancher Desktop (~/.rd) on Linux is detected as a VM" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  _is_macos() { return 1; }
  _is_docker_desktop() { return 1; }
  _docker_context_endpoint() { echo "unix://$HOME/.rd/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" ".rd/docker.sock"
  assert_success
}

@test "docker cap: plain Lima (~/.lima) on Linux is detected as a VM" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  _is_macos() { return 1; }
  _is_docker_desktop() { return 1; }
  _docker_context_endpoint() { echo "unix://$HOME/.lima/default/sock/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" ".lima"
  assert_success
}

@test "docker cap: an incidental .rd segment NOT under HOME stays host-local, not the guardless VM bind" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  unset DOCKER_HOST
  # A native/rootless daemon whose socket path merely CONTAINS a /.rd/ segment
  # but is NOT under $HOME must NOT be misclassified as a VM. The VM branch binds
  # /var/run/docker.sock with no liveness guard, so misrouting here risks a
  # phantom host directory. It must take the guarded host-local branch and bind
  # the resolved socket path itself.
  _is_macos() { return 1; }
  _is_docker_desktop() { return 1; }
  _docker_context_endpoint() { echo "unix:///opt/.rd/docker.sock"; }
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/opt/.rd/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: a trailing slash on DOCKER_HOST still binds the real socket" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }   # host-local daemon
  # An env-file DOCKER_HOST often carries a trailing slash; the socket bind
  # source must still be the clean /var/run/docker.sock, not .../docker.sock/.
  export DOCKER_HOST="unix:///var/run/docker.sock/"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: a TLS remote (tcp :2376) warns that client certs are not forwarded" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  export DOCKER_HOST="tcp://10.0.0.5:2376"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "TLS"
  run assert_docker_run_has "$cname" "DOCKER_HOST=tcp://10.0.0.5:2376"
  assert_success
}

@test "docker cap: a loopback tcp DOCKER_HOST binds the host socket, never forwards 127.0.0.1" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  # A local daemon reached over loopback TCP (dockerd -H tcp://127.0.0.1:2375, a
  # socket-proxy, or Docker Desktop's "expose without TLS" as used from WSL2) is
  # HOST-LOCAL. Through v1.4.2 it got the unconditional socket bind and worked.
  # Forwarding DOCKER_HOST instead would point the box at its OWN loopback.
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }   # the host socket is there
  export DOCKER_HOST="tcp://127.0.0.1:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" "DOCKER_HOST=tcp://127.0.0.1:2375"
  assert_success
}

@test "docker cap: a loopback tcp DOCKER_HOST with no host socket warns instead of pretending" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 1; }   # no socket to fall back on
  export DOCKER_HOST="tcp://localhost:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "loopback"
}

@test "docker cap: IPv6 loopback [::1] binds the host socket like 127.0.0.1" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }
  export DOCKER_HOST="tcp://[::1]:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" "DOCKER_HOST="
  assert_success
}

@test "docker cap: the whole 127/8 block counts as loopback (socket-proxy on 127.0.0.2)" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }
  export DOCKER_HOST="tcp://127.0.0.2:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: LOCALHOST is loopback too (DNS names are case-insensitive)" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }
  export DOCKER_HOST="tcp://LOCALHOST:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
}

@test "docker cap: a DNS name that merely starts with 127. stays remote" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }   # a host socket exists but must NOT be used
  export DOCKER_HOST="tcp://127.0.0.1.example.com:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "DOCKER_HOST=tcp://127.0.0.1.example.com:2375"
  assert_success
  run assert_docker_run_lacks "$cname" ":/var/run/docker.sock"
  assert_success
}

@test "docker cap: an empty HOME never turns a bare /.colima path into a VM match" {
  # An empty HOME would degenerate the Lima anchor to /.colima/*, reopening the
  # over-match the anchor exists to close. The guard answers host-local instead.
  _is_macos() { return 1; }
  _is_docker_desktop() { return 1; }
  _docker_context_endpoint() { echo "unix:///.colima/default/docker.sock"; }
  # The endpoint is asked only where DOCKER_HOST is unset, so the guard of setup.bash goes.
  unset DOCKER_HOST
  local _saved_home="$HOME"
  HOME=""
  run _docker_pool_is_vm
  HOME="$_saved_home"
  assert_failure
}

@test "docker cap: a routable tcp daemon is still treated as remote, not loopback" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }   # a host socket exists but must NOT be used
  export DOCKER_HOST="tcp://10.0.0.5:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "DOCKER_HOST=tcp://10.0.0.5:2375"
  assert_success
  run assert_docker_run_lacks "$cname" ":/var/run/docker.sock"
  assert_success
}

@test "docker cap: DOCKER_TLS_VERIFY set warns even on a non-2376 tcp port" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  # TLS can run on any port; DOCKER_TLS_VERIFY is the authoritative signal. The
  # warn must fire off it, not only off the :2376 convention.
  export DOCKER_HOST="tcp://10.0.0.5:9999"
  export DOCKER_TLS_VERIFY=1
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "TLS"
  run assert_docker_run_has "$cname" "DOCKER_HOST=tcp://10.0.0.5:9999"
  assert_success
}

@test "docker cap: bind-mounts project at its host path (identity mount)" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  # Project path mounted at its host path inside the container, so
  # $(pwd), `.`, and absolute host paths all resolve on the host daemon.
  run assert_docker_run_has "$cname" "$TEST_TEMP/project:$TEST_TEMP/project"
  assert_success
}

@test "docker cap: keeps /workspace mount alongside host-path mount" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  # /workspace still valid, preserves existing muscle memory
  run assert_docker_run_has "$cname" "$TEST_TEMP/project:/workspace"
  assert_success
}

@test "docker cap: sets workdir to host path and exports CLEAT_HOST_PROJECT" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "--workdir $TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "CLEAT_HOST_PROJECT=$TEST_TEMP/project"
  assert_success
}

@test "no docker cap: does not mount docker socket or set host workdir" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" "/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" "--workdir $TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" "CLEAT_HOST_PROJECT="
  assert_success
}

@test "docker cap: via --cap flag (session-only) mounts socket" {
  # The cap mounts the socket DOCKER_HOST names, the default one where it is unset.
  unset DOCKER_HOST
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  _CLI_CAPS=(docker)

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_has "$cname" "$TEST_TEMP/project:$TEST_TEMP/project"
  assert_success
}

@test "docker cap: description mentions sandbox-break tradeoff" {
  # The cap picker describes every capability; docker's description must be
  # honest about the security tradeoff so users know what they're opting in to.
  run _cap_description docker
  assert_success
  assert_output --partial "breaks sandbox"
}

@test "docker cap + git cap together: both mounts present" {
  # The cap mounts the socket DOCKER_HOST names, the default one where it is unset.
  unset DOCKER_HOST
  # Combining caps shouldn't have any cross-interaction. docker mount and
  # git mount should both appear in docker run args.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  touch "$HOME/.gitconfig"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
docker
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_has "$cname" ".gitconfig:/home/coder/.gitconfig:ro"
  assert_success
}

# ── --cap CLI flag ─────────────────────────────────────────────────────────

@test "--cap flag: enables cap for session without config" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "$HOME/.ssh"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  # Use --cap ssh via _CLI_CAPS
  _CLI_CAPS=(ssh)

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" ".ssh:/home/coder/.ssh:ro"
  assert_success
}

# ── env capability: env file parsing ───────────────────────────────────────

@test "parse_env_file: returns empty for missing file" {
  run _parse_env_file "$TEST_TEMP/nonexistent"
  assert_success
  assert_output ""
}

@test "parse_env_file: reads KEY=VALUE entries" {
  cat > "$TEST_TEMP/envfile" << 'EOF'
FOO=bar
BAZ=qux
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_line --index 0 "FOO=bar"
  assert_line --index 1 "BAZ=qux"
}

@test "parse_env_file: skips comments and empty lines" {
  cat > "$TEST_TEMP/envfile" << 'EOF'
# comment
FOO=bar

# another comment
BAZ=qux
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_line --index 0 "FOO=bar"
  assert_line --index 1 "BAZ=qux"
}

@test "parse_env_file: resolves bare KEY from host env" {
  export TEST_CLEAT_VAR="hello"
  cat > "$TEST_TEMP/envfile" << 'EOF'
TEST_CLEAT_VAR
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_output "TEST_CLEAT_VAR=hello"
  unset TEST_CLEAT_VAR
}

@test "parse_env_file: skips bare KEY when not set on host" {
  unset NONEXISTENT_CLEAT_VAR 2>/dev/null || true
  cat > "$TEST_TEMP/envfile" << 'EOF'
NONEXISTENT_CLEAT_VAR
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_output ""
}

@test "parse_env_file: skips bare KEY with invalid variable name" {
  cat > "$TEST_TEMP/envfile" << 'EOF'
123INVALID
my-var
MY VARIABLE
_VALID_KEY
EOF
  export _VALID_KEY="yes"
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  # Only _VALID_KEY should resolve. The others have invalid variable names
  assert_output "_VALID_KEY=yes"
  unset _VALID_KEY
}

@test "parse_env_file: handles values with = sign" {
  cat > "$TEST_TEMP/envfile" << 'EOF'
DATABASE_URL=postgres://user:pass@host:5432/db
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_output "DATABASE_URL=postgres://user:pass@host:5432/db"
}

@test "parse_env_file: handles CRLF line endings" {
  printf 'FOO=bar\r\nBAZ=qux\r\n' > "$TEST_TEMP/envfile"
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_line --index 0 "FOO=bar"
  assert_line --index 1 "BAZ=qux"
}

@test "parse_env_file: reads last line without trailing newline" {
  printf 'FOO=bar\nBAZ=qux' > "$TEST_TEMP/envfile"
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_line --index 0 "FOO=bar"
  assert_line --index 1 "BAZ=qux"
}

@test "parse_env_file: skips empty key (=VALUE line)" {
  cat > "$TEST_TEMP/envfile" << 'EOF'
=should_skip
VALID=ok
EOF
  run _parse_env_file "$TEST_TEMP/envfile"
  assert_success
  assert_output "VALID=ok"
}

# ── env capability: docker run args ────────────────────────────────────────

@test "env cap: passes env vars from global env file to docker run" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
env
EOF
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
MY_TOKEN=secret123
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "MY_TOKEN=secret123"
  assert_success
}

@test "env cap: passes env vars from project .cleat.env" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
env
EOF
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
PROJECT_VAR=hello
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "PROJECT_VAR=hello"
  assert_success
}

@test "no env cap: ignores env files even when present" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  # env cap NOT enabled, but files exist
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
SHOULD_NOT_APPEAR=true
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_lacks "$cname" "SHOULD_NOT_APPEAR"
  assert_success
}

@test "env cap: project env overrides global env (last wins)" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
env
EOF
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
SHARED_KEY=global_value
EOF
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
SHARED_KEY=project_value
EOF

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "SHARED_KEY=project_value"
  assert_success
}

@test "parse_env_file: entries mode keeps bare names unresolved in file order" {
  export TEST_CLEAT_VAR="hello"
  printf 'A=1\nTEST_CLEAT_VAR\nmy-var\n# c\nB=2\n' > "$TEST_TEMP/envfile"
  run _parse_env_file "$TEST_TEMP/envfile" entries
  unset TEST_CLEAT_VAR
  assert_success
  assert_output "$(printf 'A=1\nTEST_CLEAT_VAR\nB=2')"
}

@test "env cap: a bare key in ~/.config/cleat/env inherits with no trust asked" {
  # The global file is the user's own: its bare keys never need approval, even
  # while the project is untrusted and nothing can be asked.
  unset CLEAT_TRUST_PROJECT
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'R154_GLOBAL_BARE\n' > "$CLEAT_GLOBAL_ENV"
  printf 'R154_PROJECT_BARE\n' > "$TEST_TEMP/project/.cleat.env"
  export R154_GLOBAL_BARE=global-host-value R154_PROJECT_BARE=project-host-value
  _is_tty() { return 1; }
  run cmd_run "$TEST_TEMP/project"
  unset R154_GLOBAL_BARE R154_PROJECT_BARE
  assert_success
  run assert_docker_run_has "$cname" "R154_GLOBAL_BARE=global-host-value"
  assert_success
  run assert_docker_run_lacks "$cname" "project-host-value"
  assert_success
}

@test "env cap: a symlinked ~/.config/cleat/env is still read" {
  # Dotfile managers link the global file. Only project env files refuse links.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project" "$TEST_TEMP/dotfiles"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'LINKED_GLOBAL=yes\n' > "$TEST_TEMP/dotfiles/env"
  rm -f "$CLEAT_GLOBAL_ENV"
  ln -s "$TEST_TEMP/dotfiles/env" "$CLEAT_GLOBAL_ENV"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "LINKED_GLOBAL=yes"
  assert_success
}

@test "env summary: counts only what the project env file passes" {
  unset CLEAT_TRUST_PROJECT
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'A=1\nR154_COUNTED\n' > "$TEST_TEMP/project/.cleat.env"
  export R154_COUNTED=v
  _is_tty() { return 1; }
  _BOX=main
  resolve_caps "$TEST_TEMP/project" > "$TEST_TEMP/sum.out" 2>&1
  run _env_summary_inline "$TEST_TEMP/project"
  assert_output --partial "1 from .cleat.env"
  export CLEAT_TRUST_PROJECT=1
  _CFG_DONE=""
  resolve_caps "$TEST_TEMP/project" > "$TEST_TEMP/sum.out" 2>&1
  run _env_summary_inline "$TEST_TEMP/project"
  unset R154_COUNTED
  assert_output --partial "2 from .cleat.env"
}

# ── --env and --env-file flags ─────────────────────────────────────────────

@test "--env flag: passes KEY=VALUE without env cap" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  _CLI_ENVS=("MY_FLAG=value")

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "MY_FLAG=value"
  assert_success
}

@test "--env flag: inherits bare KEY from host" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  export CLI_ENV_TEST_VAR="inherited"
  _CLI_ENVS=("CLI_ENV_TEST_VAR")

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "CLI_ENV_TEST_VAR=inherited"
  assert_success
  unset CLI_ENV_TEST_VAR
}

@test "--env-file flag: loads from specified file without env cap" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  cat > "$TEST_TEMP/custom.env" << 'EOF'
CUSTOM_VAR=from_file
EOF
  _CLI_ENV_FILES=("$TEST_TEMP/custom.env")

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "CUSTOM_VAR=from_file"
  assert_success
}

@test "--env-file flag: fails for nonexistent file" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"

  _CLI_ENV_FILES=("$TEST_TEMP/nonexistent.env")

  run cmd_run "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Env file not found"
}

# ── Docker labels ──────────────────────────────────────────────────────────

@test "run: stores config-hash label on container" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  # Stored with the storage-format prefix (v2:) so a later formula change is
  # detectable instead of mistaken for real drift. See _CONFIG_FP_VERSION.
  run assert_docker_run_has "$cname" "sh.cleat.config-hash=v2:"
  assert_success
}

@test "run: stores version label on container" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"

  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "sh.cleat.version=$VERSION"
  assert_success
}

@test "build: stores version label on image" {
  run cmd_build
  assert_success
  run docker_build_calls
  assert_output --partial "sh.cleat.version=$VERSION"
}

@test "rebuild: stores version label on image" {
  run cmd_rebuild
  run docker_build_calls
  assert_output --partial "sh.cleat.version=$VERSION"
}

# ── Config fingerprint ─────────────────────────────────────────────────────

@test "fingerprint: changes when caps change" {
  ACTIVE_CAPS=()
  _RESOLVED_ENV_ARGS=()
  local hash1
  hash1="$(compute_config_fingerprint)"

  ACTIVE_CAPS=(git)
  local hash2
  hash2="$(compute_config_fingerprint)"

  [[ "$hash1" != "$hash2" ]]
}

@test "fingerprint: changes when env keys change" {
  ACTIVE_CAPS=(env)
  _RESOLVED_ENV_ARGS=(-e "FOO=bar")
  local hash1
  hash1="$(compute_config_fingerprint)"

  _RESOLVED_ENV_ARGS=(-e "FOO=bar" -e "BAZ=qux")
  local hash2
  hash2="$(compute_config_fingerprint)"

  [[ "$hash1" != "$hash2" ]]
}

@test "fingerprint: stable with same config" {
  ACTIVE_CAPS=(git env)
  _RESOLVED_ENV_ARGS=(-e "FOO=bar")
  local hash1 hash2
  hash1="$(compute_config_fingerprint)"
  hash2="$(compute_config_fingerprint)"
  [[ "$hash1" == "$hash2" ]]
}

@test "fingerprint: stable regardless of cap order" {
  # Caps are sorted before hashing, so (git ssh) and (ssh git) must match.
  # Without the sort, a reordered cap list would fire a false drift notice.
  _RESOLVED_ENV_ARGS=()
  ACTIVE_CAPS=(git ssh); local h1; h1="$(compute_config_fingerprint)"
  ACTIVE_CAPS=(ssh git); local h2; h2="$(compute_config_fingerprint)"
  [[ "$h1" == "$h2" ]]
}

@test "fingerprint: stable regardless of env-arg order" {
  # Env keys are sorted INSIDE compute_config_fingerprint, so a different arg
  # order (refactor, new env source) can't drift the hash. Guards against the
  # false "caps or env keys differ" notice on an otherwise-unchanged setup.
  ACTIVE_CAPS=(env)
  _RESOLVED_ENV_ARGS=(-e "FOO=1" -e "BAR=2"); local h1; h1="$(compute_config_fingerprint)"
  _RESOLVED_ENV_ARGS=(-e "BAR=2" -e "FOO=1"); local h2; h2="$(compute_config_fingerprint)"
  [[ "$h1" == "$h2" ]]
}

@test "fingerprint: ignores env values (only keys matter)" {
  # Env VALUES are deliberately excluded: they're passed at exec time, not baked
  # into the container, so a value change must NOT force a recreate.
  ACTIVE_CAPS=(env)
  _RESOLVED_ENV_ARGS=(-e "FOO=old"); local h1; h1="$(compute_config_fingerprint)"
  _RESOLVED_ENV_ARGS=(-e "FOO=new"); local h2; h2="$(compute_config_fingerprint)"
  [[ "$h1" == "$h2" ]]
}

# ── Config drift resolution ────────────────────────────────────────────────
#
# _resolve_config_drift is the interactive fix path users hit after
# `cleat config --enable <cap>` followed by `cleat`. The goal is to detect
# the cap change, prompt to recreate, and clean up so the caller's existing
# "no container" branch (cmd_run) rebuilds with the new caps.

@test "_resolve_config_drift: no-op when container does not exist" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 1; }
    _resolve_config_drift "cleat-foo" ""
  '
  assert_success
  refute_output --partial "Config changed"
}

@test "_resolve_config_drift: no-op when hashes match" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:abc123"; }
    compute_config_fingerprint() { echo "abc123"; }
    _resolve_config_drift "cleat-foo" ""
  '
  assert_success
  refute_output --partial "Config changed"
}

@test "_resolve_config_drift: the headline above the question is folded for a person at a window of 80 columns" {
  # Config changed since <box> was created: <why> is wider than 80 columns
  # with any container name. Until 2026-11 the window broke it at its edge.
  # In a shell of its own, as every drift test of this file: setup() puts a
  # stand-in in the function's place.
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:old"; }
    compute_config_fingerprint() { echo "new"; }
    _is_tty() { return 0; }
    _term_size() { printf "24 80"; }
    _resolve_config_drift "cleat-foo-12345678" "" <<< "n"
  '
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line --index 0 "  ▸ Config changed since cleat-foo-12345678 was created: its capabilities,"
  assert_line --index 1 "    environment, or resource limits differ from your current setup"
}

@test "_resolve_config_drift: non-TTY prints warning notice and continues" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:old"; }
    compute_config_fingerprint() { echo "new"; }
    _is_tty() { return 1; }
    _resolve_config_drift "cleat-foo" ""
  '
  assert_success
  assert_output --partial "Config changed"
  assert_output --partial "cleat rm && cleat"
  # Plain text now, not a bordered _notice_box.
  refute_output --partial "┌"
}

@test "_resolve_config_drift: message names caps/env/resources (not just caps or env)" {
  # v0.16.4: explicitly-configured [resources] can drift too, so the message must
  # not claim only "caps or env keys" changed (the old, misleading wording).
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:old"; }
    compute_config_fingerprint() { echo "new"; }
    _is_tty() { return 0; }
    _resolve_config_drift "cleat-foo" "" <<< "n"
  '
  assert_output --partial "resource limits"
  refute_output --partial "caps or env keys"
}

@test "_resolve_config_drift: TTY + accept removes the container" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:old"; }
    compute_config_fingerprint() { echo "new"; }
    _is_tty() { return 0; }
    is_running() { return 1; }
    export DOCKER_CALLS="'"$DOCKER_CALLS"'" PATH="'"$MOCK_BIN"':$PATH"
    _resolve_config_drift "cleat-foo" "" <<< "y"
  '
  assert_success
  assert_output --partial "Removed"
  run cat "$DOCKER_CALLS"
  assert_output --partial "rm -f cleat-foo"
}

@test "_resolve_config_drift: TTY + decline keeps the container" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v2:old"; }
    compute_config_fingerprint() { echo "new"; }
    _is_tty() { return 0; }
    is_running() { return 1; }
    export DOCKER_CALLS="'"$DOCKER_CALLS"'" PATH="'"$MOCK_BIN"':$PATH"
    _resolve_config_drift "cleat-foo" "" <<< "n"
  '
  assert_success
  assert_output --partial "Skipped"
  run cat "$DOCKER_CALLS"
  refute_output --partial "rm -f cleat-foo"
}

@test "_resolve_config_drift: legacy hash (no version prefix) is never nagged" {
  # A container created before the v0.16.4 fingerprint format carries a bare hash
  # we can't reconstruct. Treating a mismatch against it as drift was the source
  # of the false recreate on a CLI upgrade, so legacy hashes are left alone: the
  # box keeps working and adopts the current format on its next real recreate.
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "deadbeef0badf00d"; }
    compute_config_fingerprint() { echo "totally-different"; }
    _is_tty() { return 0; }
    _resolve_config_drift "cleat-foo" "" <<< "y"
  '
  assert_success
  refute_output --partial "Config changed"
}

@test "_resolve_config_drift: a newer/unknown format prefix is also left alone" {
  # Only the EXACT current format (v2:) is comparable; a v3:/v99: hash from a
  # future CLI must not be mistaken for drift by an older binary.
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo "v99:whatever"; }
    compute_config_fingerprint() { echo "abc123"; }
    _is_tty() { return 0; }
    _resolve_config_drift "cleat-foo" "" <<< "y"
  '
  assert_success
  refute_output --partial "Config changed"
}

@test "_resolve_config_drift: absent config-hash label is a no-op" {
  run bash -c '
    source "'"$CLI"'"
    container_exists() { return 0; }
    _container_config_hash() { echo ""; }
    compute_config_fingerprint() { echo "abc123"; }
    _is_tty() { return 0; }
    _resolve_config_drift "cleat-foo" "" <<< "y"
  '
  assert_success
  refute_output --partial "Config changed"
}

# ── Caps categorization (mount / sandbox) ──────────────────────────────────
#
# Active caps display groups by behavior, same UI on the landing page.
# These tests pin the category mapping and the renderer's behavior so a
# refactor that drops a cap from its category, or breaks the multi-line
# layout, fails loudly. The visual is part of the brand: it teaches users
# that the docker cap is sandbox-breaking.

@test "_cap_category: mount caps are mount" {
  local cap
  for cap in git ssh env hooks gh; do
    run _cap_category "$cap"
    assert_success
    assert_output "mount"
  done
}

@test "_cap_category: docker is sandbox" {
  run _cap_category docker
  assert_success
  assert_output "sandbox"
}

@test "_caps_bucket_active: splits ACTIVE_CAPS by category" {
  ACTIVE_CAPS=(git docker ssh)
  _caps_bucket_active
  [[ "${_CAPS_MOUNT[*]}"   == "git ssh" ]] || { echo "mount: ${_CAPS_MOUNT[*]}"; return 1; }
  [[ "${_CAPS_SANDBOX[*]}" == "docker" ]]  || { echo "sandbox: ${_CAPS_SANDBOX[*]}"; return 1; }
}

@test "_print_caps: silent when ACTIVE_CAPS is empty" {
  ACTIVE_CAPS=()
  run _print_caps
  assert_output ""
}

@test "_print_caps: single-line form when only mount caps" {
  # Only one category active → legacy single-line layout, no per-category block.
  ACTIVE_CAPS=(git ssh env hooks)
  run _print_caps
  assert_output --partial "Caps:"
  assert_output --partial "git, ssh, env, hooks"
  refute_output --partial "mount:"
  refute_output --partial "sandbox:"
}

@test "_print_caps: single-line form when only docker (sandbox)" {
  ACTIVE_CAPS=(docker)
  run _print_caps
  assert_output --partial "Caps:"
  assert_output --partial "docker"
  refute_output --partial "sandbox:"
}

@test "_print_caps: multi-line block when both categories active" {
  ACTIVE_CAPS=(git docker)
  run _print_caps
  assert_output --partial "Caps:"
  assert_output --partial "mount:"
  assert_output --partial "sandbox:"
  assert_output --partial "(breaks isolation)"
}

@test "_print_summary_block: renders categorized caps when categories span" {
  ACTIVE_CAPS=(git docker)
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "Caps:"
  assert_output --partial "mount:"
  assert_output --partial "sandbox:"
  assert_output --partial "git"
  assert_output --partial "docker"
}

# B-28 of round Q: while the project switch is set and the project has a
# .cleat, the summary names it in an amber row between Caps and Egress.
@test "_print_summary_block: the project switch is named in an amber row under Caps while it is set" {
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\ngit\n' > "$TEST_TEMP/project/.cleat"
  touch "$HOME/.gitconfig"
  export CLEAT_TRUST_PROJECT=1
  _is_interactive() { return 1; }
  resolve_caps "$TEST_TEMP/project" > /dev/null 2>&1
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_line "  $(printf '%b' "$DIM")Config:$(printf '%b' "$RESET")     $(printf '%b' "$AMBER").cleat approved by CLEAT_TRUST_PROJECT=1$(printf '%b' "$RESET")"
  # Right under the Caps row.
  run awk '/Caps:/ { c = NR } /Config:/ { print NR - c }' <<< "$output"
  assert_output "1"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  # The flag of the command line the same.
  unset CLEAT_TRUST_PROJECT
  _CLI_TRUST_PROJECT=1
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial ".cleat approved by CLEAT_TRUST_PROJECT=1"
  # No switch: no row. A project with no .cleat: no row.
  _CLI_TRUST_PROJECT=0
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Config:"
  rm -f "$TEST_TEMP/project/.cleat"
  export CLEAT_TRUST_PROJECT=1
  _CFG_DONE=""
  resolve_caps "$TEST_TEMP/project" > /dev/null 2>&1
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Config:"
}

@test "_print_summary_block: renders single-line caps when only mount" {
  ACTIVE_CAPS=(git ssh)
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "Caps:"
  assert_output --partial "git, ssh"
  refute_output --partial "mount:"
}

# ── Startup output ─────────────────────────────────────────────────────────

@test "startup: prints active caps" {
  ACTIVE_CAPS=(git env)
  run _print_startup_caps
  assert_output --partial "Caps:"
  assert_output --partial "git, env"
}

@test "startup: silent when no caps" {
  ACTIVE_CAPS=()
  run _print_startup_caps
  assert_output ""
}

# ── Status shows caps ─────────────────────────────────────────────────────

@test "status: shows active capabilities" {
  mkdir -p "$TEST_TEMP/project"
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
EOF
  run cmd_status "$TEST_TEMP/project"
  assert_output --partial "git"
  assert_output --partial "Caps:"
}

@test "status: shows 'none' when no caps enabled" {
  mkdir -p "$TEST_TEMP/project"
  run cmd_status "$TEST_TEMP/project"
  assert_output --partial "none"
}

# m-e of the check e2a: cleat status kept the red guard row while the launch
# summary showed it amber for a value of the user's own other than 1. Status
# follows the rule of the summary, from the same read.
@test "status: the guard row is amber with the user's own value and red without, as the launch summary shows it" {
  local red amber cname
  mkdir -p "$TEST_TEMP/project"
  red="$(echo -e "${RED}${BOLD}even-more-dangerous")"
  amber="$(echo -e "${AMBER}${BOLD}even-more-dangerous")"
  printf '[caps]\neven-more-dangerous\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_status "$TEST_TEMP/project"
  assert_success
  assert_output --partial "$red"
  assert_output --partial "(No prompt on risky rm or Chrome actions)"
  # His own value other than 1 in the env file a session's exec carries.
  printf '[caps]\neven-more-dangerous\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$(dirname "$CLEAT_GLOBAL_ENV")"
  printf 'CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0\n' > "$CLEAT_GLOBAL_ENV"
  run cmd_status "$TEST_TEMP/project"
  assert_success
  assert_output --partial "$amber"
  assert_output --partial "(your own value kept: the prompt stays)"
  refute_output --partial "$red"
  # The value the box was created with, frozen in its Config.Env.
  rm -f "$CLEAT_GLOBAL_ENV"
  printf '[caps]\neven-more-dangerous\n' > "$CLEAT_GLOBAL_CONFIG"
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_inspect_field "$cname" '{{range .Config.Env}}{{println .}}{{end}}' \
    'PATH=/usr/bin\nCLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0'
  run cmd_status "$TEST_TEMP/project"
  assert_success
  assert_output --partial "$amber"
  refute_output --partial "$red"
}

# ── IPv6 loopback spellings ──────────────────────────────────────────────────
# Only the literal [::1] matched, so an expanded, zone-scoped or v4-mapped
# spelling of the same loopback address classified REMOTE and the docker
# capability forwarded DOCKER_HOST into a box where ::1 means the box itself.

@test "docker cap: an expanded IPv6 loopback binds the host socket like [::1]" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  _docker_pool_is_vm() { return 1; }
  _host_sock_is_live() { return 0; }
  export DOCKER_HOST="tcp://[0:0:0:0:0:0:0:1]:2375"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "/var/run/docker.sock:/var/run/docker.sock"
  assert_success
  run assert_docker_run_lacks "$cname" "DOCKER_HOST="
  assert_success
}

@test "endpoint loopback: every loopback spelling is recognised" {
  run _endpoint_is_loopback "tcp://[::1]:2375";                 assert_success
  run _endpoint_is_loopback "tcp://[0:0:0:0:0:0:0:1]:2375";     assert_success
  run _endpoint_is_loopback "tcp://[::1%eth0]:2375";            assert_success
  run _endpoint_is_loopback "tcp://[::FFFF:127.0.0.1]:2375";    assert_success
}

@test "endpoint loopback: a wildcard or routable IPv6 address stays remote" {
  # [::] is the wildcard, not loopback: mapping it would bind the box to
  # something the host never meant to share.
  run _endpoint_is_loopback "tcp://[::]:2375";                  assert_failure
  run _endpoint_is_loopback "tcp://[fe80::1]:2375";             assert_failure
  run _endpoint_is_loopback "tcp://[::11]:2375";                assert_failure
  run _endpoint_is_loopback "tcp://[::ffff:127.0.0.1.evil.example]:2375"; assert_failure
}

@test "endpoint loopback: an unclosed bracket is malformed, not loopback" {
  run _endpoint_is_loopback "tcp://[::1"
  assert_failure
}

# ── even-more-dangerous capability (guard category) ─────────────────────────
# even-more-dangerous (unsafe-rm until A2) sets Claude Code's own switch of its bypass-immune "dangerous rm"
# prompt on the exec of a session (exec_claude.bats holds the exec line). It
# writes no PermissionRequest hook: any such hook turns that switch off. It is
# global/CLI only (never from a project .cleat) and renders in a red "guard"
# category. See concept/42-unsafe-rm.md.

@test "_cap_category: even-more-dangerous is guard" {
  run _cap_category even-more-dangerous
  assert_success
  assert_output "guard"
}

@test "_cap_description: even-more-dangerous says what runs without a prompt" {
  run _cap_description even-more-dangerous
  assert_success
  assert_output "No prompt on risky rm or Chrome actions"
}

@test "even-more-dangerous is a known capability and unsafe-rm is not a second one" {
  run printf '%s\n' "${KNOWN_CAPS[@]}"
  assert_line "even-more-dangerous"
  refute_line "unsafe-rm"
}

@test "_caps_bucket_active: buckets even-more-dangerous into guard" {
  ACTIVE_CAPS=(git even-more-dangerous docker)
  _caps_bucket_active
  run printf '%s|' "${_CAPS_GUARD[@]}" "${_CAPS_MOUNT[@]}" "${_CAPS_SANDBOX[@]}"
  assert_output "even-more-dangerous|git|docker|"
}

@test "_print_caps: guard cap always shows its disable note, even alone" {
  # A guard cap must never fall into the terse single-line path: the note that
  # it disables a safety prompt has to be on screen every launch.
  ACTIVE_CAPS=(even-more-dangerous)
  run _print_caps
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  Caps:
    guard:    even-more-dangerous (No prompt on risky rm or Chrome actions)"
  _ui_width "    guard:    even-more-dangerous (No prompt on risky rm or Chrome actions)"
  assert [ "$_UI_T" -le 78 ]
}

# m8 of the repair: the guard row is red only when the exec of the session
# carries the value 1, Cleat's or the user's own. A value of the user's other
# than 1 is kept, so Claude Code still asks: the row says so in amber.
_emd_guard_row() {                       # <value args...>
  mkdir -p "$TEST_TEMP/project"
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps "$TEST_TEMP/project"
  _RESOLVED_ENV_ARGS=("$@")
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  EMD_ROW="$(grep 'guard:' <<< "$output")"
}

@test "even-more-dangerous: the guard row is red only when the exec carries the value 1" {
  local red amber
  red="$(echo -e "${RED}${BOLD}even-more-dangerous")"
  amber="$(echo -e "${AMBER}${BOLD}even-more-dangerous")"
  # Cleat's own 1 and the user's own 1.
  _emd_guard_row
  run printf '%s' "$EMD_ROW"
  assert_output --partial "$red"
  assert_output --partial "(No prompt on risky rm or Chrome actions)"
  _emd_guard_row -e "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1"
  run printf '%s' "$EMD_ROW"
  assert_output --partial "$red"
  assert_output --partial "No prompt on risky rm"
  # The user's own other value, from his variables or from the box, the
  # last one of the exec line winning.
  local v
  for v in 0 "" true; do
    _emd_guard_row -e "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=$v"
    run printf '%s' "$EMD_ROW"
    assert_output --partial "$amber"
    assert_output --partial "(your own value kept: the prompt stays)"
    refute_output --partial "No prompt on risky rm"
  done
  _emd_guard_row -e "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1" -e "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0"
  run printf '%s' "$EMD_ROW"
  assert_output --partial "your own value kept"
  mock_docker_inspect "PATH=/usr/bin
CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0"
  _emd_guard_row
  run printf '%s' "$EMD_ROW"
  assert_output --partial "your own value kept"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$EMD_ROW"
  _ui_width "$output"
  assert [ "$_UI_T" -le 78 ]
}

@test "even-more-dangerous: the summary leaves the pair of the exec to exec_claude" {
  mkdir -p "$TEST_TEMP/project"
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps "$TEST_TEMP/project"
  _EMD_ENV=()
  _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project" >/dev/null 2>&1
  run printf '%s' "${_EMD_ENV[@]+"${_EMD_ENV[@]}"}"
  assert_output ""
}

# The default (E4 of its job): off. With no config and no --cap the capability
# is off, so Claude Code's prompt before a dangerous rm stays.
@test "even-more-dangerous: off by default, with no config and no --cap" {
  rm -f "$CLEAT_GLOBAL_CONFIG"
  _CLI_CAPS=()
  resolve_caps "$TEST_TEMP/project"
  run cap_is_active even-more-dangerous
  assert_failure
  run _emd_exec_env some-box
  assert_success
  run printf '%s' "${_EMD_ENV[@]+"${_EMD_ENV[@]}"}"
  assert_output ""
  run cmd_config --list
  assert_success
  assert_output --regexp '·[^✔]*even-more-dangerous'
  refute_output --partial "✔"
}

# ── resolve_caps: even-more-dangerous source restriction ─────────────────────
# Its name until A2, unsafe-rm, is read everywhere a capability name is read
# and means the new capability. A file that names both holds one capability.

@test "resolve_caps: even-more-dangerous from the global config is active under either name" {
  local name
  for name in even-more-dangerous unsafe-rm; do
    printf '[caps]\n%s\n' "$name" > "$CLEAT_GLOBAL_CONFIG"
    resolve_caps "$TEST_TEMP/project"
    run printf '%s\n' "${ACTIVE_CAPS[@]}"
    assert_output "even-more-dangerous"
  done
}

@test "resolve_caps: a global config that names both names holds one capability" {
  printf '[caps]\r\nunsafe-rm\r\ngit\r\neven-more-dangerous\r\n' > "$CLEAT_GLOBAL_CONFIG"
  resolve_caps "$TEST_TEMP/project"
  run printf '%s\n' "${ACTIVE_CAPS[@]}"
  assert_output "even-more-dangerous
git"
}

@test "resolve_caps: even-more-dangerous from --cap is active under either name" {
  local name
  for name in even-more-dangerous unsafe-rm; do
    _CLI_CAPS=()
    parse_global_flags --cap "$name" status
    resolve_caps "$TEST_TEMP/project"
    run printf '%s\n' "${ACTIVE_CAPS[@]}"
    assert_output "even-more-dangerous"
  done
}

@test "resolve_caps: even-more-dangerous from a project .cleat is IGNORED under either name (guard cannot be self-granted)" {
  # docker in the SAME file DOES apply, proving the drop is specific to the guard
  # cap and not a trust failure. The caged agent can write .cleat, so a project
  # file must never be able to disarm the delete guard.
  local name
  mkdir -p "$TEST_TEMP/project"
  for name in even-more-dangerous unsafe-rm; do
    printf '[caps]\ndocker\n%s\n' "$name" > "$TEST_TEMP/project/.cleat"
    _BOX="main"
    _WARNED_UNSAFE_RM_FILES=""
    resolve_caps "$TEST_TEMP/project" auto
    run cap_is_active docker
    assert_success
    run cap_is_active even-more-dangerous
    assert_failure
  done
}

# Round H (H1): a project .cleat that names the rm capability no longer gets
# a line of its own that says it is ignored. A person is asked about it,
# under the one name. Off a terminal, under the switch too, the line of
# what was not applied names it.
@test "resolve_caps: a project .cleat requesting even-more-dangerous is named off a terminal under its one name" {
  local name
  mkdir -p "$TEST_TEMP/project"
  for name in even-more-dangerous unsafe-rm; do
    printf '[caps]\ngit\n%s\n' "$name" > "$TEST_TEMP/project/.cleat"
    _BOX="main"
    _CFG_DONE=""
    run resolve_caps "$TEST_TEMP/project"
    run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
    assert_output --partial "Not applied from .cleat, no terminal to ask: even-more-dangerous"
    refute_output --partial "Ignoring"
    refute_output --partial "unsafe-rm"
  done
}

# The question names the rm capability on a row of its own in the one
# description of the capability, never in the row of host access.
@test "resolve_caps: the question asks about even-more-dangerous on its row, Deletes, in the capability's own words" {
  mkdir -p "$TEST_TEMP/project"
  unset CLEAT_TRUST_PROJECT
  printf '[caps]\ngit\nunsafe-rm\n' > "$TEST_TEMP/project/.cleat"
  _BOX="main"
  _CFG_DONE=""
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
  _term_size() { printf '30 80'; }
  run resolve_caps "$TEST_TEMP/project" <<< "n"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Host access     git"
  assert_line "    Deletes         $(_cap_description even-more-dangerous)"
  run cap_is_active even-more-dangerous
  assert_failure
}

@test "resolve_caps: the line of even-more-dangerous off a terminal prints once per launch" {
  # A launch resolves caps more than once (cmd_start and the drift check).
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\nunsafe-rm\n' > "$TEST_TEMP/project/.cleat"
  _BOX="main"
  resolve_caps "$TEST_TEMP/project" > "$TEST_TEMP/rc1" 2>&1
  resolve_caps "$TEST_TEMP/project" > "$TEST_TEMP/rc2" 2>&1
  run grep -c "even-more-dangerous" "$TEST_TEMP/rc1" "$TEST_TEMP/rc2"
  assert_line "$TEST_TEMP/rc1:1"
  assert_line "$TEST_TEMP/rc2:0"
  run cap_is_active even-more-dangerous; assert_failure
}

@test "resolve_caps: even-more-dangerous is stripped from a PER-BOX project section too" {
  mkdir -p "$TEST_TEMP/project"
  printf '[caps]\ngit\n[box.dev.caps]\ndocker\nunsafe-rm\n' > "$TEST_TEMP/project/.cleat"
  _BOX="dev"
  resolve_caps "$TEST_TEMP/project"
  run cap_is_active docker;    assert_success
  run cap_is_active even-more-dangerous; assert_failure
}

# ── cmd_run wiring ──────────────────────────────────────────────────────────

@test "run: --cap even-more-dangerous writes no PermissionRequest hook into the box settings overlay" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "${HOME}/.claude"; echo '{"model":"opus"}' > "${HOME}/.claude/settings.json"
  _CLI_CAPS=(even-more-dangerous)
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local overlay="$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  run jq -r '.model' "$overlay"
  assert_output "opus"
  run jq -r '.hooks.PermissionRequest // "none"' "$overlay"
  assert_output "none"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings" "$CLEAT_RUN_DIR/${cname}/hooks"
}

# The PermissionRequest hook an older Cleat wrote for unsafe-rm, as it wrote it.
_urm_old_hook_overlay() {
  jq '.hooks.PermissionRequest = [{matcher: "Bash", hooks: [{type: "command", command: "python3 -c \u0027import sys\u0027"}]}]' \
    <<< '{"model":"opus"}' > "$1"
}

@test "resume: a box an older Cleat started with the unsafe-rm hook loses it at its next session, the capability on" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  mkdir -p "${HOME}/.claude"; echo '{"model":"opus"}' > "${HOME}/.claude/settings.json"
  _CLI_CAPS=(even-more-dangerous)
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  local overlay_dir="$CLEAT_RUN_DIR/${cname}/settings"
  mkdir -p "$overlay_dir"
  _urm_old_hook_overlay "$overlay_dir/settings.json"
  run jq -r '.hooks.PermissionRequest[0].matcher' "$overlay_dir/settings.json"
  assert_output "Bash"
  mock_docker_ps "$cname"
  exec_claude() { return 0; }

  cmd_resume "$TEST_TEMP/project"

  run jq -r '.hooks.PermissionRequest // "none"' "$overlay_dir/settings.json"
  assert_output "none"
  run jq -r '.model' "$overlay_dir/settings.json"
  assert_output "opus"
  run cat "$DOCKER_CALLS"
  refute_output --partial "docker rm"
  refute_output --partial "docker run"
  rm -rf "$overlay_dir" "$CLEAT_RUN_DIR/${cname}/hooks"
}

@test "run: without even-more-dangerous the box settings overlay has no PermissionRequest hook" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local overlay="$CLEAT_RUN_DIR/${cname}/settings/settings.json"
  [[ -f "$overlay" ]] || { echo "no overlay at $overlay"; return 1; }
  run jq -r '.hooks.PermissionRequest // "none"' "$overlay"
  assert_output "none"
  rm -rf "$CLEAT_RUN_DIR/${cname}/settings" "$CLEAT_RUN_DIR/${cname}/hooks"
}

# ── even-more-dangerous where a PermissionRequest hook reaches the box (A2) ───
# Any PermissionRequest hook turns Claude Code's switch off, even one that
# matches nothing (measured). With the capability on, the launch summary says
# in one line that the prompt is still on and where the hook is. Cleat never
# falls back to a hook of its own. The line is decided from what the box is
# given: the overlay of the global settings. Per project settings file, the
# overlay mounted over it or the project's own file where none is mounted. Every test makes the box through cmd_run, then prints the summary.

_emd_pr_settings() {                     # <file> <hook type>
  mkdir -p "$(dirname "$1")"
  printf '{"model":"opus","hooks":{"PermissionRequest":[{"matcher":"Nothing","hooks":[{"type":"%s","command":"true"}]}]}}\n' "$2" > "$1"
}

# Makes the box of the project with the capabilities named, in this shell, so
# what cmd_run knows of its mounts is kept for the summary.
_emd_create() {                          # <caps...>
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  _CLI_CAPS=("$@")
  EMD_CN="$(container_name_for "$TEST_TEMP/project")"
  cmd_run "$TEST_TEMP/project" >/dev/null 2>&1
}

_emd_summary() {
  run _print_summary_block "$EMD_CN" "$TEST_TEMP/project"
}

_emd_line() {                            # <where>
  warn "Prompt still on: PermissionRequest hook in $1"
}

@test "even-more-dangerous: a project settings file whose hooks the create stripped gives no line, the hooks capability off" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  local f
  for f in settings.json settings.local.json; do
    rm -rf "$TEST_TEMP/project/.claude"
    _emd_pr_settings "$TEST_TEMP/project/.claude/$f" command
    _emd_create even-more-dangerous
    run jq -c '.hooks // "none"' "$CLEAT_RUN_DIR/$EMD_CN/settings/project-$f"
    assert_output '"none"'
    _emd_summary
    assert_success
    assert_output --partial "even-more-dangerous"
    refute_output --partial "PermissionRequest"
  done
}

@test "even-more-dangerous: a project settings file that appeared after the create is named in the line, a hook of any type" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  local f t
  for f in settings.json settings.local.json; do
    for t in command prompt; do
      rm -rf "$TEST_TEMP/project/.claude"
      _emd_create even-more-dangerous
      _emd_pr_settings "$TEST_TEMP/project/.claude/$f" "$t"
      _emd_summary
      assert_success
      assert_line "$(_emd_line ".claude/$f")"
      run grep -c "PermissionRequest" <<< "$output"
      assert_output "1"
    done
  done
}

@test "even-more-dangerous: with the docker capability a project settings file present at create is named, the box starting in the host path" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  local f
  for f in settings.json settings.local.json; do
    rm -rf "$TEST_TEMP/project/.claude"
    _emd_pr_settings "$TEST_TEMP/project/.claude/$f" command
    _emd_create even-more-dangerous docker
    # The overlay over /workspace is stripped, but Claude Code starts in the
    # workspace at its host path and reads the project's file there.
    run jq -c '.hooks // "none"' "$CLEAT_RUN_DIR/$EMD_CN/settings/project-$f"
    assert_output '"none"'
    run grep -c -e "--workdir $TEST_TEMP/project" "$DOCKER_CALLS"
    refute_output "0"
    _emd_summary
    assert_success
    assert_line "$(_emd_line ".claude/$f")"
    run grep -c "PermissionRequest" <<< "$output"
    assert_output "1"
  done
}

@test "even-more-dangerous: a project file that appeared after the create is read as it is though the refresh wrote an overlay of it" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  rm -rf "$TEST_TEMP/project/.claude"
  _emd_create even-more-dangerous hooks
  _emd_pr_settings "$TEST_TEMP/project/.claude/settings.json" prompt
  # The refresh of a start writes the forwarded overlay into the run dir,
  # mounted or not. This box was made without it, so Claude Code reads the
  # project's file, whose hook is of another type than a command.
  _refresh_settings_overlays "$EMD_CN" "$TEST_TEMP/project"
  run jq -c '.hooks.PermissionRequest[0].hooks' "$CLEAT_RUN_DIR/$EMD_CN/settings/project-settings.json"
  assert_output '[]'
  _emd_summary
  assert_success
  assert_line "$(_emd_line ".claude/settings.json")"
}

@test "even-more-dangerous: with the hooks capability a project file present at create is named, one with no command hook is not" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  local f
  for f in settings.json settings.local.json; do
    rm -rf "$TEST_TEMP/project/.claude"
    _emd_pr_settings "$TEST_TEMP/project/.claude/$f" command
    _emd_create even-more-dangerous hooks
    _emd_summary
    assert_success
    assert_line "$(_emd_line ".claude/$f")"
    # The overlay keeps the commands of a hook only: an entry of another type
    # reaches the box with no hook in it.
    rm -rf "$TEST_TEMP/project/.claude"
    _emd_pr_settings "$TEST_TEMP/project/.claude/$f" prompt
    _emd_create even-more-dangerous hooks
    _emd_summary
    assert_success
    refute_output --partial "PermissionRequest"
  done
}

@test "even-more-dangerous: a PermissionRequest hook of the host settings is named with the hooks capability and not without it" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  _emd_pr_settings "$HOME/.claude/settings.json" command
  _emd_create even-more-dangerous hooks
  _emd_summary
  assert_success
  assert_line "$(_emd_line "your Claude settings")"
  run grep -c "PermissionRequest" <<< "$output"
  assert_output "1"
  _emd_create even-more-dangerous
  _emd_summary
  assert_success
  refute_output --partial "PermissionRequest"
}

@test "even-more-dangerous: a box whose settings still hold the old hook of Cleat is named while the host file is not valid JSON" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  printf '{"model": "opus",,}\n' > "$HOME/.claude/settings.json"
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps "$TEST_TEMP/project"
  EMD_CN="$(container_name_for "$TEST_TEMP/project")"
  local dir="$CLEAT_RUN_DIR/$EMD_CN/settings"
  mkdir -p "$dir"
  jq '.hooks.PermissionRequest = [{matcher: "Bash", hooks: [{type: "command", command: "python3 -c x"}]}]' \
    <<< '{"model":"opus"}' > "$dir/settings.json"
  run _refresh_settings_overlays "$EMD_CN" "$TEST_TEMP/project"
  assert_output --partial "keeps the settings it already had"
  _emd_summary
  assert_success
  assert_line "$(_emd_line "your Claude settings")"
}

@test "even-more-dangerous: for a box that exists the mounts are those the start read, else one bounded inspect" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  mkdir -p "$TEST_TEMP/project"
  _emd_pr_settings "$TEST_TEMP/project/.claude/settings.json" command
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps "$TEST_TEMP/project"
  EMD_CN="$(container_name_for "$TEST_TEMP/project")"
  local dir="$CLEAT_RUN_DIR/$EMD_CN/settings" fmt='{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' asked=1
  # A start on a Mac reads them once more, to know a box of an older Cleat.
  if _box_claude_home_own; then asked=2; fi
  mkdir -p "$dir"
  echo '{}' > "$dir/settings.json"
  echo '{"model":"opus"}' > "$dir/project-settings.json"
  mock_docker_ps_a "$EMD_CN"
  # The box mounts the stripped overlay: no line. The summary asks the engine
  # nothing more than the start did.
  mock_docker_inspect "/workspace/.claude/settings.json"
  _maybe_note_missing_kit_masks "$EMD_CN" >/dev/null 2>&1
  _emd_summary
  assert_success
  refute_output --partial "PermissionRequest"
  run grep -c -F -- "$fmt" "$DOCKER_CALLS"
  assert_output "$asked"
  # A box without that mount reads the project's file: the line. Not known
  # from the start, so one inspect of its own.
  _BOX_MOUNTS_OF=""
  mock_docker_inspect "/workspace"
  _emd_summary
  assert_success
  assert_line "$(_emd_line ".claude/settings.json")"
  run grep -c -F -- "$fmt" "$DOCKER_CALLS"
  assert_output "$((asked + 1))"
}

# n1 of the check e2a round 1: the docker capability's branch of the hook
# line was held at create only. At a start of a box that exists the mounts
# are those the start read: the stripped overlay over /workspace and the
# workspace at its host path, where Claude Code starts and reads the
# project's file as it is.
@test "even-more-dangerous: with the docker capability a box that exists names the project file's hook from the mounts its start read" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  mkdir -p "$TEST_TEMP/project"
  _emd_pr_settings "$TEST_TEMP/project/.claude/settings.json" command
  _CLI_CAPS=(even-more-dangerous docker)
  resolve_caps "$TEST_TEMP/project"
  EMD_CN="$(container_name_for "$TEST_TEMP/project")"
  local dir="$CLEAT_RUN_DIR/$EMD_CN/settings" fmt='{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' asked=1
  # A start on a Mac reads them once more, to know a box of an older Cleat.
  if _box_claude_home_own; then asked=2; fi
  mkdir -p "$dir"
  echo '{}' > "$dir/settings.json"
  echo '{"model":"opus"}' > "$dir/project-settings.json"
  mock_docker_ps_a "$EMD_CN"
  mock_docker_inspect "/workspace/.claude/settings.json
$TEST_TEMP/project"
  _maybe_note_missing_kit_masks "$EMD_CN" >/dev/null 2>&1
  _emd_summary
  assert_success
  assert_line "$(_emd_line ".claude/settings.json")"
  run grep -c "PermissionRequest" <<< "$output"
  assert_output "1"
  # The summary asked the engine nothing more than the start did.
  run grep -c -F -- "$fmt" "$DOCKER_CALLS"
  assert_output "$asked"
}

@test "even-more-dangerous: no line about a hook with the capability off or with no PermissionRequest hook" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  _emd_pr_settings "$HOME/.claude/settings.json" command
  _emd_create hooks
  _emd_pr_settings "$TEST_TEMP/project/.claude/settings.json" command
  _emd_summary
  assert_success
  refute_output --partial "PermissionRequest"
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"true"}]}]}}\n' > "$HOME/.claude/settings.json"
  rm -rf "$TEST_TEMP/project/.claude"
  _emd_create even-more-dangerous hooks
  mkdir -p "$TEST_TEMP/project/.claude"
  printf '{"hooks":{"PermissionRequest":[]}}\n' > "$TEST_TEMP/project/.claude/settings.json"
  printf '{"hooks":{"PermissionRequest":[{"matcher":"x","hooks":[]}]}}\n' > "$TEST_TEMP/project/.claude/settings.local.json"
  _emd_summary
  assert_success
  assert_output --partial "even-more-dangerous"
  refute_output --partial "PermissionRequest"
}

@test "even-more-dangerous: a project settings file that is a link is not followed for the hook line" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  _emd_create even-more-dangerous
  _emd_pr_settings "$TEST_TEMP/elsewhere/settings.json" command
  mkdir -p "$TEST_TEMP/project/.claude"
  ln -s "$TEST_TEMP/elsewhere/settings.json" "$TEST_TEMP/project/.claude/settings.json"
  _emd_summary
  assert_success
  refute_output --partial "PermissionRequest"
}

@test "even-more-dangerous: the two lines of where the switch cannot work fit 78 columns as printed" {
  local l at
  for at in host settings.json settings.local.json; do
    _EMD_HOOK_AT="$at"
    l="$(_emd_hook_line)"
    _ui_width "  ! $l"
    assert [ "$_UI_T" -le 78 ]
    run printf '%s' "$l"
    refute_output --partial $'\xe2\x80\x94'
    refute_output --partial ";"
  done
  _ui_width "  ! $_EMD_OLD_CLAUDE_LINE"
  assert [ "$_UI_T" -le 78 ]
  _EMD_HOOK_AT=host
  run _emd_hook_line
  assert_output "Prompt still on: PermissionRequest hook in your Claude settings"
  _EMD_HOOK_AT=settings.local.json
  run _emd_hook_line
  assert_output "Prompt still on: PermissionRequest hook in .claude/settings.local.json"
  run printf '%s\n' "$_EMD_OLD_CLAUDE_LINE"
  assert_output "even-more-dangerous needs Claude Code 2.1.311: run cleat upgrade-claude."
}

# Round S: Cleat's own SessionStart hook is in every global overlay. It is no
# PermissionRequest hook, so it leaves Claude Code's switch of the rm prompt
# alone and the launch says nothing of a hook.
@test "even-more-dangerous: Cleat's own SessionStart hook in the overlay gives no line of a hook" {
  command -v jq >/dev/null 2>&1 || skip "the settings of the box are built with a JSON tool this host lacks"
  printf '{"model":"opus"}\n' > "$HOME/.claude/settings.json"
  _emd_create even-more-dangerous
  run jq -r '.hooks.SessionStart | length' "$CLEAT_RUN_DIR/$EMD_CN/settings/settings.json"
  assert_output "1"
  run _emd_hook_reaches_box "$EMD_CN" "$TEST_TEMP/project"
  assert_failure
  _emd_summary
  assert_success
  assert_output --partial "even-more-dangerous"
  refute_output --partial "PermissionRequest"
}

# X3 (c) of the closing round: with the capability off, the user's own value
# 1 (env file, --env-file, --env) rides the exec and the session runs without
# the prompt. The launch summary says so on the guard row the capability
# prints, red with its one description. A value other than 1 or none: no row.
@test "summary: the user's own value 1 with the capability off prints the guard row of the capability" {
  local red
  red="$(echo -e "${RED}${BOLD}even-more-dangerous")"
  ACTIVE_CAPS=(git)
  _RESOLVED_ENV_ARGS=("${_EMD_VAR}=1")
  run _print_summary_block "cleat-test-main"
  assert_output --partial "$red"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    guard:    even-more-dangerous ($(_cap_description even-more-dangerous))"
  _RESOLVED_ENV_ARGS=("${_EMD_VAR}=0")
  run _print_summary_block "cleat-test-main"
  refute_output --partial "even-more-dangerous"
  _RESOLVED_ENV_ARGS=()
  run _print_summary_block "cleat-test-main"
  refute_output --partial "even-more-dangerous"
  # With no capability at all the row stands alone under Caps.
  ACTIVE_CAPS=()
  _RESOLVED_ENV_ARGS=("${_EMD_VAR}=1")
  run _print_summary_block "cleat-test-main"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    guard:    even-more-dangerous ($(_cap_description even-more-dangerous))"
}
