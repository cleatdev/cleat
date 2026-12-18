#!/bin/bash
set -e

HOST_UID="${HOST_UID:-1000}"
HOST_GID="${HOST_GID:-1000}"

# Validate UID/GID are numeric to prevent sed injection
if ! [[ "$HOST_UID" =~ ^[0-9]+$ ]] || ! [[ "$HOST_GID" =~ ^[0-9]+$ ]]; then
  echo "ERROR: HOST_UID and HOST_GID must be numeric (got UID='$HOST_UID', GID='$HOST_GID')" >&2
  exit 1
fi

# Clear stale clipboard-daemon runtime files left in this container's writable
# layer by a previous session. /tmp survives `docker stop`/`docker start`, so a
# file created under a different (pre-remap) uid could otherwise persist and
# wedge the next clip-daemon. As root we can remove them regardless of owner,
# guaranteeing a clean slate. Covers both the current per-uid dirs and the
# legacy bare paths used before v0.13.1. This runs before the remap: a session
# waits for the remap (_wait_for_coder_remap) and may start clip-daemon the
# moment it is visible, so a cleanup after it could remove the new daemon's
# files.
rm -rf /tmp/cleat-run-* /tmp/clip.sock /tmp/clip-daemon.pid /tmp/clip-handler 2>/dev/null || true

# Docker capability: when /var/run/docker.sock is mounted (docker cap active),
# the socket is group-owned by the host's docker GID (typically 999 on Linux).
# The coder user's GID has been remapped to HOST_GID, which generally isn't
# the docker GID, so coder can't talk to the socket. Resolve this by ensuring
# a group exists with the socket's GID and making coder a member.
# It is called once, right after the remap below and before the caged block
# and every ownership fixup. A session of a box with the docker capability
# waits for nothing but the remap. The fixups can take seconds.
_ep_sock_group() {
if [ -S /var/run/docker.sock ]; then
  SOCK_GID=$(stat -c '%g' /var/run/docker.sock 2>/dev/null || echo "")
  # Skip when the socket GID already matches coder's primary group (no-op).
  if [ -n "$SOCK_GID" ] && [[ "$SOCK_GID" =~ ^[0-9]+$ ]] && [ "$SOCK_GID" != "$(id -g coder)" ]; then
    SOCK_GROUP=$(getent group "$SOCK_GID" | cut -d: -f1)
    if [ -z "$SOCK_GROUP" ]; then
      # Re-point an existing docker-host group to the CURRENT socket GID rather
      # than leaving a stale group and adding a second: idempotent across the
      # Docker Desktop restarts that renumber the socket GID. See concept/15.
      if getent group docker-host >/dev/null 2>&1; then
        groupmod -g "$SOCK_GID" docker-host 2>/dev/null || true
      else
        groupadd -g "$SOCK_GID" docker-host 2>/dev/null || true
      fi
      SOCK_GROUP=$(getent group "$SOCK_GID" | cut -d: -f1)
    fi
    [ -n "$SOCK_GROUP" ] && usermod -aG "$SOCK_GROUP" coder 2>/dev/null || true
  fi
fi
}

# Remap coder UID/GID to match host user if they differ
CURRENT_UID=$(id -u coder)
CURRENT_GID=$(id -g coder)

if [ "$CURRENT_GID" != "$HOST_GID" ]; then
  sed -i "s/^coder:x:${CURRENT_GID}:/coder:x:${HOST_GID}:/" /etc/group
  sed -i "s/^coder:\([^:]*\):\([^:]*\):${CURRENT_GID}:/coder:\1:\2:${HOST_GID}:/" /etc/passwd
fi

if [ "$CURRENT_UID" != "$HOST_UID" ]; then
  sed -i "s/^coder:x:${CURRENT_UID}:/coder:x:${HOST_UID}:/" /etc/passwd
fi

# The group of the Docker socket. This call must stay after the last sed -i of
# /etc/group and /etc/passwd above: the block compares the socket's group with
# coder's primary group, which is the host's only once the remap is written.
# It must stay before the caged block and every fixup below. Until image spec 7
# it came last, after chown -R had copied the whole Claude Code binary into the
# box's writable layer, which took seconds on a slow disk.
_ep_sock_group

# A caged box (concept/46): only a box created under an egress policy has the
# gateway's socket volume mounted at /run/cleat-egress, and the image never
# creates that directory, so the mount is the signal. Box root cannot fake a
# mount without CAP_SYS_ADMIN. Nothing here carries security weight: the box
# has no network, and these only point its tools at the relay. Every write is
# `|| true`, so none can block a start. The relay starts after the uid remap,
# as coder, on every start of the box. It starts before the ownership fixups
# below. chown -R walks the whole bind-mounted ~/.claude, which takes longer
# the more the user keeps there. The launch gate waits only ten seconds for
# the relay's first heartbeat. The supervisor never exits, so it runs in the
# background: in the foreground every fixup below would wait on it forever.
# None of them touches the relay's lock, its log or /run/cleat-egress. The apt
# sources are never touched and NODE_OPTIONS is never set.
if mountpoint -q /run/cleat-egress 2>/dev/null; then
  printf 'Acquire::https::Proxy "http://127.0.0.1:3128";\nAcquire::http::Proxy "http://127.0.0.1:3128";\n' \
    | tee /etc/apt/apt.conf.d/99cleat-egress-proxy >/dev/null 2>&1 || true
  mkdir -p /etc/xdg/pip /usr/local/etc 2>/dev/null || true
  printf '[global]\nproxy = http://127.0.0.1:3128\n' | tee /etc/xdg/pip/pip.conf >/dev/null 2>&1 || true
  printf 'https-proxy=http://127.0.0.1:3128\nproxy=http://127.0.0.1:3128\n' \
    | tee /usr/local/etc/npmrc >/dev/null 2>&1 || true
  git config --system http.proxy http://127.0.0.1:3128 2>/dev/null || true
  # sudo resets the environment, so curl, wget and an installer script under
  # sudo lost the relay's address and failed on every host. This keeps the
  # variables a caged session carries, and nothing else: one Defaults line
  # that names no user, no command and no path. coder already has sudo for
  # everything, so it grants nothing. 0440 is the mode sudo documents.
  printf 'Defaults env_keep += "HTTPS_PROXY https_proxy http_proxy NO_PROXY no_proxy NODE_USE_ENV_PROXY"\n' \
    | tee /etc/sudoers.d/cleat-egress >/dev/null 2>&1 || true
  chmod 0440 /etc/sudoers.d/cleat-egress 2>/dev/null || true
  # With no network Docker writes no line for the box's own name, so sudo
  # warns "unable to resolve host" before every command, [setup] lines
  # included. The box's root could add the line itself: this only quiets it.
  _cleat_host="$(hostname 2>/dev/null || true)"
  if [ -n "$_cleat_host" ] && ! grep -qwF -- "$_cleat_host" /etc/hosts 2>/dev/null; then
    printf '127.0.1.1\t%s\n' "$_cleat_host" | tee -a /etc/hosts >/dev/null 2>&1 || true
  fi
  # The relay's lock and log sit in the sticky /tmp, which survives a stop.
  # A lock left by the last run would make the new relay exit as a duplicate.
  # The log is the relay's own, opened as coder: -h, so a link planted in its
  # place is never followed as root.
  rm -f /tmp/cleat-egress-shim.lock 2>/dev/null || true
  chown -h "$HOST_UID:$HOST_GID" /tmp/cleat-egress-shim.log 2>/dev/null || true
  runuser -u coder -- /usr/local/bin/cleat-egress-shim </dev/null >/dev/null 2>&1 &
fi

chown "$HOST_UID:$HOST_GID" /home/coder

# Claude Code's binary store lives in ~/.local (the launcher symlink in
# ~/.local/bin and the versioned binaries in ~/.local/share/claude). It is
# baked at build time owned by the build UID and is NOT host-mounted. After
# the UID remap above the runtime user must own its folders, or `claude
# update` and the on-launch auto-updater fail with EACCES (and `claude doctor`
# reports a broken install). NB: ~/.local is in the container's writable
# layer, so updates made this way are ephemeral. They revert on `cleat
# rm`/recreate. The durable path is `cleat upgrade-claude` / the on-start
# update prompt, which commit the new version into the image.
#
# The binaries themselves are never touched. A change of owner is a change of
# a file's attributes. overlayfs copies a file of the image into the box's
# own layer at any such change, even to the owner it already has. A chown -R
# here copied the whole binary into every fresh box. Every user may read and
# run them (the image build checks that). An update only makes, renames and
# removes entries in folders the runtime user owns. An entry the
# runtime user already owns is skipped, so a box of the image's own uid copies
# nothing up. -h changes a link itself, never what it names. -execdir runs
# each chown inside the entry's own folder. -xdev keeps the walk off any mount.
# This walk comes before the recursive chown of ~/.claude below, which walks
# the host's bind mount and can be slow.
find /home/coder/.local -xdev \
  ! \( -type f -path '/home/coder/.local/share/claude/versions/*' \) \
  \( ! -uid "$HOST_UID" -o ! -gid "$HOST_GID" \) \
  -execdir chown -h "$HOST_UID:$HOST_GID" {} + 2>/dev/null || true

chown -R "$HOST_UID:$HOST_GID" /home/coder/.claude 2>/dev/null || true
chown "$HOST_UID:$HOST_GID" /home/coder/.claude.json 2>/dev/null || true
chown "$HOST_UID:$HOST_GID" /workspace 2>/dev/null || true

# Claude Code's native installer stages each downloaded build under
# ~/.cache/claude/staging before atomically moving it into ~/.local. Like
# ~/.local it is baked at build time owned by the build UID and is NOT
# host-mounted, so after the remap above the runtime user can't mkdir there.
# Without this chown the installer dies with
#   EACCES: permission denied, mkdir '/home/coder/.cache/claude/staging/...'
# breaking `cleat upgrade-claude`, the on-start update prompt and a manual
# in-container `claude update`. Hand it over so staging can write: the same
# walk as ~/.local, which skips what the runtime user already owns.
find /home/coder/.cache -xdev \( ! -uid "$HOST_UID" -o ! -gid "$HOST_GID" \) \
  -execdir chown -h "$HOST_UID:$HOST_GID" {} + 2>/dev/null || true

# npm's cache and logs live in ~/.npm, which the image build creates owned by
# the build UID and which is NOT host-mounted. After the remap every npm
# install that reaches the cache dies with EACCES on ~/.npm/_cacache, on any
# host whose UID is not 1000, which is every macOS host. The same walk again.
find /home/coder/.npm -xdev \( ! -uid "$HOST_UID" -o ! -gid "$HOST_GID" \) \
  -execdir chown -h "$HOST_UID:$HOST_GID" {} + 2>/dev/null || true

# The shell rc files (from useradd's skel) and ~/.config are created at build
# time owned by the build UID and are NOT host-mounted, so after the remap the
# runtime user cannot write them. Every provisioning tool that puts itself on
# PATH trips over exactly this: rustup amends ~/.profile, uv and the dotnet
# install script append to ~/.bashrc, and anything writing ~/.config/<tool>
# needs to create a directory inside ~/.config. Under a `[setup]` payload
# (which runs `bash -e`) that EACCES is a hard abort, so provisioning fails on
# any host whose UID is not the image's 1000, which is every macOS host.
# Reproduced on a 501:20 host: append to ~/.bashrc and mkdir ~/.config/fish
# both fail, while creating a NEW directory in ~ succeeds (the home dir itself
# is chowned above).
#
# .config is chowned NON-recursively on purpose. The gh capability bind-mounts
# the host's ~/.config/gh over the subdirectory, and recursing would rewrite
# the ownership of the user's real host files. Chowning the parent is all that
# is needed: it lets the runtime user create new entries alongside the mount.
chown "$HOST_UID:$HOST_GID" \
  /home/coder/.bashrc \
  /home/coder/.profile \
  /home/coder/.bash_logout \
  /home/coder/.config 2>/dev/null || true

if [ $# -eq 0 ]; then
  exec su -s /bin/bash coder
else
  exec su -s /bin/bash coder -c "$(printf ' %q' "$@" | cut -c2-)"
fi
