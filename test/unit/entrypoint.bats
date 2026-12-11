#!/usr/bin/env bats
# Tests for docker/entrypoint.sh: the runtime UID/GID remap and the ownership
# fixups that follow it. Per the project rule for scripts that run outside the
# CLI, we execute a copy of entrypoint.sh with its paths moved into the test's
# folder and the privileged commands stubbed (chown/sed/usermod/id/su), so we
# can assert behavior without root or a real container. The helpers are in
# test/lib/entrypoint.bash.
load "../setup"
load "../lib/egress_shim"
load "../lib/entrypoint"

setup() { _common_setup; }
teardown() {
  if [ -n "${SHIM_DIR:-}" ]; then _shim_stop; fi
  _ep_teardown
  _common_teardown
}

@test "entrypoint: the copy under test differs from the original only on the lines of its rewritten paths" {
  _ep_copy
  local want got
  want="$(awk -F '\t' 'NR == FNR { from[NR] = $1; n = NR; next } { for (k = 1; k <= n; k++) if (index($0, from[k])) { print FNR; next } }' "$TEST_TEMP/ep-rewrites" "$EP_ORIG")"
  got="$(awk 'NR == FNR { a[FNR] = $0; n = FNR; next } { if (a[FNR] != $0) print FNR; m = FNR } END { if (m != n) print "lines " n " and " m }' "$EP_ORIG" "$EP_SCRIPT")"
  run echo "$got"
  assert_output "$want"
  # Past its new places the copy names none of the original paths, so no
  # test reaches the runner's own home, socket or workspace.
  run awk -F '\t' 'NR == FNR { from[NR] = $1; to[NR] = $2; n = NR; next }
    { line = $0
      for (k = 1; k <= n; k++) { while ((i = index(line, to[k])) > 0) line = substr(line, 1, i - 1) substr(line, i + length(to[k])) }
      for (k = 1; k <= n; k++) if (index(line, from[k])) print FNR ": " from[k] }' "$TEST_TEMP/ep-rewrites" "$EP_SCRIPT"
  assert_output ""
}

# The relay launch is backgrounded, so its record can land after the
# entrypoint returns. Waits up to 5 s for it.
_await_runuser() {
  local i=0
  while [ ! -s "$RUNUSER_LOG" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}

@test "entrypoint: chowns ~/.local so the runtime user can run claude update" {
  _run_entrypoint
  assert_success
  run _ep_chowned "$EP_IDS"
  # The native updater writes the launcher symlink + versioned binaries under
  # ~/.local. Without this chown the remapped user hits EACCES.
  assert_line "/home/coder/.local/bin"
  assert_line "/home/coder/.local/share/claude/versions"
}

@test "entrypoint: still chowns ~/.claude (auth/sessions) after the remap" {
  _run_entrypoint
  run cat "$CHOWN_LOG"
  assert_output --partial "/home/coder/.claude"
}

@test "entrypoint: chowns ~/.cache so the Claude installer can stage downloads" {
  _run_entrypoint
  assert_success
  run cat "$CHOWN_LOG"
  # The native installer stages each build under ~/.cache/claude/staging before
  # moving it into ~/.local. Baked owned by the build UID and not host-mounted,
  # so without this chown the remapped runtime user hits
  #   EACCES: permission denied, mkdir '/home/coder/.cache/claude/staging/...'
  # and `cleat upgrade-claude` / the on-start update prompt fail.
  run _ep_chowned "$EP_IDS"
  assert_line "/home/coder/.cache/claude/staging"
}

@test "entrypoint: chowns ~/.npm so npm can write its cache" {
  _run_entrypoint
  assert_success
  run cat "$CHOWN_LOG"
  # The image build creates ~/.npm owned by the build UID and it is not
  # host-mounted, so without this chown every npm install that reaches the
  # cache dies with EACCES on ~/.npm/_cacache on any host whose UID is not
  # 1000, which is every macOS host.
  run _ep_chowned "$EP_IDS"
  assert_line "/home/coder/.npm/_cacache"
}

@test "entrypoint: chowns the shell rc files so a setup payload can put a tool on PATH" {
  _run_entrypoint
  assert_success
  run cat "$CHOWN_LOG"
  # The rc files come from useradd's skel owned by the build UID (1000) and are
  # not host-mounted, so before this every host whose UID is not 1000 (i.e.
  # every macOS host) got EACCES appending to them. Every provisioning tool that
  # puts itself on PATH does exactly that: rustup amends ~/.profile, the dotnet
  # install script appends to ~/.bashrc. A [setup] payload runs `bash -e`, so
  # that EACCES aborted the whole payload. Reproduced in Docker on a 501:20 host.
  assert_output --partial "/home/coder/.bashrc"
  assert_output --partial "/home/coder/.profile"
}

@test "entrypoint: chowns ~/.config so a tool can create its config dir" {
  _run_entrypoint
  assert_success
  run cat "$CHOWN_LOG"
  # Built as 1000 (the Dockerfile mkdirs .config/gh), not host-mounted at this
  # level, so `mkdir ~/.config/<tool>` was EACCES after the remap.
  assert_output --partial "/home/coder/.config"
}

@test "entrypoint: chowns ~/.config NON-recursively so the gh mount keeps host ownership" {
  _run_entrypoint
  assert_success
  # The gh capability bind-mounts the host's ~/.config/gh over the subdirectory.
  # A recursive chown would rewrite the ownership of the user's REAL host files,
  # so the .config chown must never gain -R. Chowning the parent alone is what
  # lets the runtime user create new entries alongside the mount. This is the
  # assertion a future "tidy the chowns into one -R" refactor must trip over.
  local line
  line="$(grep -- '/home/coder/.config' "$CHOWN_LOG" | head -1)"
  [[ -n "$line" ]] || { echo "no chown recorded for /home/coder/.config"; return 1; }
  case "$line" in
    *-R*) echo "chown of ~/.config is recursive, which rewrites the host's ~/.config/gh: $line"; return 1 ;;
  esac
}

@test "entrypoint: clears stale clipboard runtime files before dropping to coder" {
  # v0.13.1: a hard-killed prior session can leave a foreign-owned clip socket in
  # the sticky /tmp (it survives docker stop/start). As root, the entrypoint must
  # remove it so the next clip-daemon starts clean: otherwise the runtime user
  # can't unlink it and clip-daemon spews EPERM every launch.
  _run_entrypoint
  assert_success
  run cat "$RM_LOG"
  assert_output --partial "/tmp/clip.sock"
}

@test "entrypoint: rejects a non-numeric HOST_UID" {
  local stubs="$TEST_TEMP/stubs"
  _ep_copy
  mkdir -p "$stubs"
  printf '#!/bin/sh\nexit 0\n' > "$stubs/su"
  chmod +x "$stubs"/*
  run env PATH="$stubs:$PATH" HOST_UID="0; rm -rf /" HOST_GID=501 bash "$EP_SCRIPT"
  assert_failure
  assert_output --partial "must be numeric"
}

# ── The order of the start and the walks of the image's folders (spec 7) ────

@test "entrypoint: the socket's group comes right after the remap, before the caged block and every fixup" {
  # A session of a box with the docker capability waits only for the remap.
  # The group came last until spec 7, after the fixups had copied the whole
  # Claude Code binary into the box's layer.
  _ep_copy
  _ep_socket
  STAT_GID=999 GETENT_LINE="docker-host:x:999:" MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run grep -c '^usermod -aG docker-host coder$' "$ORDER_LOG"
  assert_output "1"
  run awk '/^sed / { s = NR } /^usermod / && !u { u = NR } /^rm -f \/tmp\/cleat-egress-shim/ && !r { r = NR } /^(chown|find) / && !c { c = NR } END { print (s > 0 && u > s && r > u && c > u) ? "ordered" : "s=" s " u=" u " r=" r " c=" c }' "$ORDER_LOG"
  assert_output "ordered"
  # The walk of ~/.local comes before the recursive chown of ~/.claude, which
  # walks the host's bind mount and can be slow (E1 and P13).
  run awk '/^find \/home\/coder\/[.]local$/ && !f { f = NR } /^chown -R .*\/home\/coder\/[.]claude$/ && !c { c = NR } END { print (f > 0 && c > f) ? "ordered" : "f=" f " c=" c }' "$ORDER_LOG"
  assert_output "ordered"
}

@test "entrypoint: the stale clipboard files are cleared before the remap" {
  # A session may start clip-daemon the moment the remap is visible. A cleanup
  # after the remap could remove the new daemon's files.
  _run_entrypoint
  assert_success
  run awk '/^rm .*\/tmp\/clip[.]sock/ && !r { r = NR } /^sed / && !s { s = NR } END { print (r > 0 && s > r) ? "ordered" : "r=" r " s=" s }' "$ORDER_LOG"
  assert_output "ordered"
}

@test "entrypoint: at the box user's own ids nothing under ~/.local, ~/.cache or ~/.npm is chowned" {
  # A change of owner copies a file of the image into the box's own layer,
  # even to the owner it already has. A box of the image's own uid copies none.
  EP_IDS="$(id -u):$(id -g)"
  _run_entrypoint
  assert_success
  run grep -E ' /home/coder/[.](local|cache|npm)( |/|$)' "$CHOWN_LOG"
  assert_output ""
}

@test "entrypoint: at other ids every folder, link and file of the walks is chowned with -h and the binary never" {
  _run_entrypoint
  assert_success
  run _ep_chowned "$EP_IDS"
  assert_output "/home/coder/.cache
/home/coder/.cache/claude
/home/coder/.cache/claude/staging
/home/coder/.local
/home/coder/.local/bin
/home/coder/.local/bin/claude
/home/coder/.local/share
/home/coder/.local/share/claude
/home/coder/.local/share/claude/versions
/home/coder/.local/state
/home/coder/.local/state/claude
/home/coder/.local/state/claude/x
/home/coder/.npm
/home/coder/.npm/_cacache
/home/coder/.npm/x.log"
  # The binary is read and run by every user, never handed over.
  run grep -c 'share/claude/versions/9[.]9[.]9' "$CHOWN_LOG"
  assert_output "0"
}

@test "entrypoint: an entry whose uid alone or gid alone is not the box user's is handed over" {
  local own_u own_g f ids
  own_u="$(id -u)"
  own_g="$(id -g)"
  f="$(_ep_foreign_ids)"
  for ids in "$own_u:${f#*:}" "${f%%:*}:$own_g"; do
    EP_IDS="$ids"
    _run_entrypoint
    assert_success
    run _ep_chowned "$ids"
    assert_line "/home/coder/.local/bin"
    assert_line "/home/coder/.cache/claude"
    assert_line "/home/coder/.npm/_cacache"
  done
}

@test "entrypoint: the walks name only predicates that GNU and BSD find both take" {
  # The box runs GNU find. These tests run the script's find on a Mac too,
  # where BSD find refuses a predicate of GNU's own. Every predicate of every
  # find command of the script is one of the set both take. The command that
  # -execdir runs is not read. Prints each other one by its line.
  run awk '
    /^[ \t]*find / { on = 1 }
    on {
      for (i = 1; i <= NF; i++) {
        t = $i
        if (cmd) { if (t == "{}" || t == "+" || t == "\\;") cmd = 0; continue }
        if (t == "-execdir" || t == "-exec") { cmd = 1; continue }
        if (t ~ /^-/ && t !~ /^-(xdev|type|path|uid|gid|o|a)$/) print NR ": " t
      }
      if ($NF != "\\") { on = 0; cmd = 0 }
    }' "$BATS_TEST_DIRNAME/../../docker/entrypoint.sh"
  assert_output ""
  # It reads every walk: the three of the image's folders.
  run grep -c '^find /home/coder/' "$BATS_TEST_DIRNAME/../../docker/entrypoint.sh"
  assert_output "3"
  # Each walk of the home stays on its own file system and runs each chown in
  # the entry's own folder (E2 and P13 of the rulings of the image round):
  # each of the three holds -xdev and -execdir. Prints the start of a walk
  # that lacks one.
  run awk '
    /^find \/home\/coder\// { on = 1; cmd = ""; start = $2 }
    on {
      cmd = cmd " " $0
      if ($NF != "\\") {
        if (cmd !~ / -xdev( |$)/) print start ": no -xdev"
        if (cmd !~ / -execdir( |$)/) print start ": no -execdir"
        on = 0
      }
    }' "$BATS_TEST_DIRNAME/../../docker/entrypoint.sh"
  assert_output ""
}

# ── The egress relay in a caged box (EGRESS-SPEC.md 8.6, concept/46) ─────────

@test "entrypoint: starts the egress relay as coder when the socket volume is mounted" {
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  _await_runuser
  run cat "$RUNUSER_LOG"
  assert_output "-u coder -- /usr/local/bin/cleat-egress-shim"
}

@test "entrypoint: starts no relay and writes no proxy file without the socket volume" {
  _run_entrypoint
  assert_success
  # The proxy files are written in the foreground, so empty now is empty.
  run cat "$TEE_LOG" "$GIT_LOG" "$MKDIR_LOG" "$CHMOD_LOG"
  assert_output ""
  # The launch is backgrounded: give a wrongly started one time to land.
  sleep 0.5
  [ ! -e "$RUNUSER_LOG" ]
  run cat "$RM_LOG"
  refute_output --partial "cleat-egress-shim"
}

@test "entrypoint: a caged box names itself in /etc/hosts so sudo stays quiet" {
  # With no network Docker writes no line for the box's own name, and sudo
  # printed "unable to resolve host" before every command, [setup] included.
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run cat "$TEE_LOG"
  assert_output --partial "== -a /etc/hosts"
  assert_output --partial $'127.0.1.1\t0f1e2d3c4b5a'
}

@test "entrypoint: a caged box adds no hosts line for a name /etc/hosts already holds" {
  HOSTNAME_OUT=localhost MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run cat "$TEE_LOG"
  refute_output --partial "/etc/hosts"
}

@test "entrypoint: clears a stale relay lock and hands the relay log to coder without following a link" {
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run cat "$RM_LOG"
  assert_output --partial "-f /tmp/cleat-egress-shim.lock"
  run cat "$CHOWN_LOG"
  assert_output --partial "-h $EP_IDS /tmp/cleat-egress-shim.log"
}

@test "entrypoint: the relay starts after the uid remap" {
  # Before the remap, runuser -u coder would resolve coder to the build uid and
  # the relay would reach the socket as someone the host never chose. The
  # launch is backgrounded, so its own record could race a later sed. The
  # relay's log is handed over in the foreground just before it, which pins
  # the block's place.
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  _await_runuser
  run awk '/^sed .*\/etc\/passwd/ { s = NR } /^chown -h .*cleat-egress-shim[.]log/ { l = NR } /^runuser / { r = NR } END { print (s > 0 && l > s && r > s) ? "ordered" : "s=" s " l=" l " r=" r }' "$ORDER_LOG"
  assert_output "ordered"
}

@test "entrypoint: a caged box gets every ownership fixup while its relay keeps running" {
  # The relay is set up before the ownership fixups. Its supervisor never
  # exits, so a launch that held the script up would leave every fixup undone
  # on any host whose uid is not the image's 1000. Here the relay stays up
  # until the script is over.
  _run_entrypoint
  assert_success
  local plain i=0
  plain="$(cat "$CHOWN_LOG")"
  RUNUSER_HOLD="$TEST_TEMP/relay.release" MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  touch "$TEST_TEMP/relay.release"
  while ! grep -q '^runuser end$' "$ORDER_LOG" && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  # The script reached su while the relay was still up.
  run awk '/^runuser end$/ { e = NR } /^su / { s = NR } END { print (s > 0 && e > s) ? "ordered" : "e=" e " s=" s }' "$ORDER_LOG"
  assert_output "ordered"
  # Every fixup an uncaged box gets, with the same remapped ids. The relay's
  # own log is the one extra.
  run grep -v -F -- "-h $EP_IDS /tmp/cleat-egress-shim.log" "$CHOWN_LOG"
  assert_output "$plain"
}

@test "entrypoint: the relay is set up before the recursive chowns" {
  # chown -R walks the whole bind-mounted ~/.claude. On a large one it can
  # outlast the gate's ten second wait for a first heartbeat. The gate then
  # names a relay that is only late. The relay's own log is handed over just
  # before it starts, in the foreground, so its place is deterministic.
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run awk '/^chown -h .*cleat-egress-shim[.]log/ { l = NR } /^chown -R .*\/home\/coder\/[.]claude$/ { c = NR } END { print (l > 0 && c > l) ? "ordered" : "l=" l " c=" c }' "$ORDER_LOG"
  assert_output "ordered"
}

@test "entrypoint: a caged box gets proxy config for apt, npm, pip and git" {
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run cat "$TEE_LOG"
  assert_output "== /etc/apt/apt.conf.d/99cleat-egress-proxy
Acquire::https::Proxy \"http://127.0.0.1:3128\";
Acquire::http::Proxy \"http://127.0.0.1:3128\";
== /etc/xdg/pip/pip.conf
[global]
proxy = http://127.0.0.1:3128
== /usr/local/etc/npmrc
https-proxy=http://127.0.0.1:3128
proxy=http://127.0.0.1:3128
== /etc/sudoers.d/cleat-egress
Defaults env_keep += \"HTTPS_PROXY https_proxy http_proxy NO_PROXY no_proxy NODE_USE_ENV_PROXY\"
== -a /etc/hosts
127.0.1.1	0f1e2d3c4b5a"
  run cat "$GIT_LOG"
  assert_output "config --system http.proxy http://127.0.0.1:3128"
  run cat "$MKDIR_LOG"
  assert_output "-p /etc/xdg/pip /usr/local/etc"
}

@test "entrypoint: a caged box keeps the relay's address under sudo" {
  # sudo resets the environment, so curl, wget and any installer script run
  # under it lost the relay's address and failed with "Could not resolve
  # host", which reads as a broken box and leaves no log row. apt, pip, npm
  # and git were fine: they read the files above. Measured on the real engine.
  # The file is one Defaults line that keeps six variables. It names no user,
  # no command and no path, so it widens nobody's rights.
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  local want='Defaults env_keep += "HTTPS_PROXY https_proxy http_proxy NO_PROXY no_proxy NODE_USE_ENV_PROXY"'
  run awk '/^== / { on = ($2 == "/etc/sudoers.d/cleat-egress"); next } on' "$TEE_LOG"
  assert_output "$want"
  # sudo refuses a sudoers file that group or others can write. 0440 is the
  # mode it documents for one.
  run cat "$CHMOD_LOG"
  assert_output "0440 /etc/sudoers.d/cleat-egress"
  # Where sudo is installed, its own parser reads the line. A file sudo
  # cannot parse would break every sudo in the box.
  awk '/^== / { on = ($2 == "/etc/sudoers.d/cleat-egress"); next } on' "$TEE_LOG" > "$TEST_TEMP/cleat-egress.sudoers"
  if command -v visudo >/dev/null 2>&1; then
    run visudo -cf "$TEST_TEMP/cleat-egress.sudoers"
    assert_success
  fi
}

@test "entrypoint: a caged box never rewrites the apt sources or sets NODE_OPTIONS" {
  # The sources were switched to https in the image. Box root can edit them
  # anyway, so rewriting them here would claim a protection that is not there.
  # The runner's own NODE_OPTIONS (a Claude Code session sets one) is not ours.
  unset NODE_OPTIONS
  MOUNTPOINT_RC=0 _run_entrypoint
  assert_success
  run cat "$TEE_LOG" "$ORDER_LOG" "$GIT_LOG"
  refute_output --partial "sources"
  # exec_claude sets the heap size per exec. A value here would reach every
  # shell the box starts and could only disagree with it.
  run grep '^su ' "$ORDER_LOG"
  assert_output "su NODE_OPTIONS=unset"
  run cat "$TEE_LOG"
  refute_output --partial "node-options"
}

# ── The relay supervisor itself (docker/cleat-egress-shim) ──────────────────
# The helpers that run it live in test/lib/egress_shim.bash.

@test "egress shim: relays loopback 3128 into the proxy socket with bounded children" {
  _shim_setup
  _shim_start
  _shim_await "$SOCAT_LOG" '^listen'
  _shim_stop
  run grep '^listen' "$SOCAT_LOG"
  assert_output --partial "-T 900 TCP-LISTEN:3128,fork,max-children=128,backlog=256,reuseaddr,bind=127.0.0.1 UNIX-CONNECT:$SHIM_SOCK"
  # It never writes where the gateway's socket lives.
  run ls -A "$SHIM_DIR/run-egress"
  assert_output ""
}

@test "egress shim: a relay that dies is started again" {
  _shim_setup
  SOCAT_HOLD=0 SOCAT_RC=1 _shim_start
  _shim_await "$SOCAT_LOG" '^listen' 2
  _shim_await "$SHIM_LOG" 'relay exited rc=1'
  _shim_stop
  run grep -c '^listen' "$SOCAT_LOG"
  [ "$output" -ge 2 ]
  run cat "$SHIM_LOG"
  assert_output --partial "relay started pid="
  assert_output --partial "relay exited rc=1"
}

@test "egress shim: the heartbeat asks for the reserved target and never as a selftest" {
  _shim_setup
  _shim_start
  _shim_await "$SOCAT_LOG" '^beat'
  _shim_stop
  # One beat or more, each the same 79 bytes: compare the first.
  run head -c 79 "$BEAT_LOG"
  assert_output "$(printf 'CONNECT cleat-gateway.invalid:443 HTTP/1.1\r\nHost: cleat-gateway.invalid:443\r\n\r\n')"
  run grep -ci 'selftest' "$BEAT_LOG"
  assert_output "0"
  run grep -m1 '^beat' "$SOCAT_LOG"
  assert_output --partial " - TCP:127.0.0.1:3128"
  run head -1 "$TIMEOUT_LOG"
  assert_output --partial "3 socat - TCP:127.0.0.1:3128"
}

@test "egress shim: a second supervisor exits while one holds the lock" {
  _shim_setup
  FLOCK_RC=1 _shim_run_bounded
  run echo "$SHIM_RC"
  assert_output "0"
  run cat "$FLOCK_LOG"
  assert_output "-n 9"
  [ ! -e "$SOCAT_LOG" ]
  [ ! -e "$SHIM_LOG" ]
}

@test "egress shim: neither the relay nor the heartbeat inherits the lock descriptor" {
  # A relay holding fd 9 would outlive a dead supervisor and keep the lock, so
  # every later start would exit as already running with nothing supervising.
  _shim_setup
  _shim_start
  _shim_await "$SOCAT_LOG" '^listen'
  _shim_await "$SOCAT_LOG" '^beat'
  _shim_stop
  run grep -c 'fd9=open' "$SOCAT_LOG"
  assert_output "0"
  run grep -c '^listen fd9=closed' "$SOCAT_LOG"
  [ "$output" -ge 1 ]
  run grep -c '^beat fd9=closed' "$SOCAT_LOG"
  [ "$output" -ge 1 ]
}

@test "egress shim: --beat sends one heartbeat and takes no lock" {
  _shim_setup
  _shim_run_bounded --beat
  run echo "$SHIM_RC"
  assert_output "0"
  run grep -c '^beat' "$SOCAT_LOG"
  assert_output "1"
  run grep -c '^listen' "$SOCAT_LOG"
  assert_output "0"
  [ ! -e "$FLOCK_LOG" ]
  [ ! -e "$SHIM_LOCK" ]
}

@test "egress shim: a log past 1 MiB is emptied before the relay starts" {
  # socat logs a line per failed connection while the gateway is down.
  _shim_setup
  head -c 1048577 /dev/zero | tr '\0' x > "$SHIM_LOG"
  _shim_start
  _shim_await "$SHIM_LOG" 'relay started'
  _shim_stop
  run wc -c < "$SHIM_LOG"
  [ "$(printf '%s' "$output" | tr -d ' ')" -lt 1000 ]
  # A log at the cap is left alone.
  head -c 1048576 /dev/zero | tr '\0' x > "$SHIM_LOG"
  _shim_start
  _shim_await "$SHIM_LOG" 'relay started'
  _shim_stop
  run wc -c < "$SHIM_LOG"
  [ "$(printf '%s' "$output" | tr -d ' ')" -gt 1048576 ]
}

@test "egress shim: a stop signal still ends the supervisor and its heartbeat loop for good" {
  # Both start themselves again from an EXIT trap, which bash runs on a signal
  # too. TERM must still end them and never start them again.
  local sup beats i=0 sup_left=no beats_left=no
  _shim_setup
  SOCAT_HOLD=30 _shim_start
  _shim_await "$SOCAT_LOG" '^listen'
  _shim_await "$SOCAT_LOG" '^beat'
  sup="$(cat "$SHIM_DIR/sup.pid")"
  beats="$(cat "$TIMEOUT_LOG.ppid")"
  kill -TERM "$beats" "$sup"
  while { kill -0 "$sup" || kill -0 "$beats"; } 2>/dev/null && [ "$i" -lt 30 ]; do
    sleep 0.1; i=$((i + 1))
  done
  kill -0 "$sup" 2>/dev/null && sup_left=yes
  kill -0 "$beats" 2>/dev/null && beats_left=yes
  _shim_stop
  run echo "supervisor $sup_left, heartbeat loop $beats_left"
  assert_output "supervisor no, heartbeat loop no"
  run grep -c 'started again in place' "$SHIM_LOG"
  assert_output "0"
}

@test "egress shim: the fourth quick end in a row is the last one, never a spin" {
  # A fork that fails at once is never retried by bash, so a supervisor that
  # started itself again after every end could spin. USR1 ends it the way a
  # failed fork does, through its EXIT trap, well inside five seconds each time.
  local sup n i=0 left=no
  _shim_setup
  SOCAT_HOLD=30 _shim_start
  sup="$(cat "$SHIM_DIR/sup.pid")"
  for n in 1 2 3; do
    _shim_await "$SOCAT_LOG" '^listen' "$n"
    kill -USR1 "$sup"
    _shim_await "$SHIM_LOG" 'started again in place' "$n"
  done
  _shim_await "$SOCAT_LOG" '^listen' 4
  kill -USR1 "$sup"
  while kill -0 "$sup" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 "$sup" 2>/dev/null && left=yes
  _shim_stop
  run echo "supervisor left: $left"
  assert_output "supervisor left: no"
  run grep -c 'started again in place' "$SHIM_LOG"
  assert_output "3"
}

@test "egress shim: a heartbeat loop carries its count of quick ends through each restart and stops at the fourth" {
  # The heartbeat loop starts itself again the way the supervisor does, so it
  # has the same bound. Its count rides on its command line from one shell to
  # the next. Dropped there, a loop whose fork fails at once restarts forever.
  # Each restart is awaited until the new shell beats, so its trap is set.
  local sup beats relay n c i=0 left=no sup_left=no
  _shim_setup
  SOCAT_HOLD=30 _shim_start
  _shim_await "$SOCAT_LOG" '^beat'
  sup="$(cat "$SHIM_DIR/sup.pid")"
  beats="$(cat "$TIMEOUT_LOG.ppid")"
  relay="$(head -1 "$SOCAT_LOG.pids")"
  for n in 1 2 3; do
    kill -USR1 "$beats"
    _shim_await_cmdline "$beats" "--beats $relay $n"
    c="$(grep -c '^beat' "$SOCAT_LOG")" || c=0
    _shim_await "$SOCAT_LOG" '^beat' "$((c + 1))"
  done
  kill -USR1 "$beats"
  while kill -0 "$beats" 2>/dev/null && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  kill -0 "$beats" 2>/dev/null && left=yes
  kill -0 "$sup" 2>/dev/null && sup_left=yes
  _shim_stop
  run echo "heartbeat loop left: $left"
  assert_output "heartbeat loop left: no"
  # Only the loop stopped. Its supervisor still holds the lock.
  run echo "supervisor left: $sup_left"
  assert_output "supervisor left: yes"
}

@test "egress shim: an end after five seconds starts the count of quick ends again" {
  # Only quick ends in a row stop a shell. Without the reset, the fourth pid
  # exhaustion in a box's life, hours apart, would stop its relay for good.
  local sup n line
  _shim_setup
  SOCAT_HOLD=30 _shim_start
  sup="$(cat "$SHIM_DIR/sup.pid")"
  for n in 1 2 3; do
    _shim_await "$SOCAT_LOG" '^listen' "$n"
    kill -USR1 "$sup"
    _shim_await "$SHIM_LOG" 'started again in place' "$n"
  done
  _shim_await "$SOCAT_LOG" '^listen' 4
  # SECONDS counts whole seconds, so 5.5 s is past five whatever the start.
  sleep 5.5
  kill -USR1 "$sup"
  _shim_await "$SHIM_LOG" 'started again in place' 4
  _shim_await_cmdline "$sup" "--again 0"
  line="$(_shim_cmdline "$sup")"
  _shim_stop
  run echo "$line"
  assert_output "bash $SHIM --again 0"
  run grep -c 'started again in place' "$SHIM_LOG"
  assert_output "4"
}
