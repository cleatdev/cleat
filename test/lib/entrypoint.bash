# Helpers of the tests of docker/entrypoint.sh (test/unit/entrypoint.bats and
# its regression in regressions.bats). Per the project rule for scripts that
# run outside the CLI, a test runs a copy of the script with its paths moved
# into the test's own folder and the privileged commands stubbed. A test that
# loads this calls _ep_teardown in its teardown.

# The paths of docker/entrypoint.sh that a test moves into folders of its own,
# listed once: each line is the original, a tab, then the place it moves to.
# Nothing else of the copy differs from the original (a test holds that). The
# socket goes under a short folder of /tmp: a socket's path holds 104 bytes on
# a Mac, where the temp folder of a test is long.
_ep_rewrites() {
  printf '%s\t%s\n' \
    /home/coder "$EP_ROOT/home/coder" \
    /var/run/docker.sock "$EP_SOCK" \
    /workspace "$EP_ROOT/workspace"
}

# _ep_copy: writes the copy of the entrypoint to $EP_SCRIPT. EP_ROOT is a
# physical path, since a chown that find starts in a folder reads it so.
_ep_copy() {
  EP_ORIG="$BATS_TEST_DIRNAME/../../docker/entrypoint.sh"
  EP_ROOT="$(cd "$TEST_TEMP" && pwd -P)/ep"
  EP_SOCK_DIR="$(mktemp -d /tmp/ep.XXXXXX)"
  EP_SOCK="$EP_SOCK_DIR/docker.sock"
  EP_SCRIPT="$TEST_TEMP/entrypoint.sh"
  export EP_ROOT
  _ep_rewrites > "$TEST_TEMP/ep-rewrites"
  awk -F '\t' '
    NR == FNR { from[NR] = $1; to[NR] = $2; n = NR; next }
    {
      line = $0
      for (k = 1; k <= n; k++) {
        out = ""
        while ((i = index(line, from[k])) > 0) {
          out = out substr(line, 1, i - 1) to[k]
          line = substr(line, i + length(from[k]))
        }
        line = out line
      }
      print line
    }' "$TEST_TEMP/ep-rewrites" "$EP_ORIG" > "$EP_SCRIPT"
}

# _ep_home: the fake home of the image under $EP_ROOT, owned by the runner. Its
# group is set by hand: on BSD a new file takes the group of its folder.
#   .local/bin/claude                    a link to the versioned binary
#   .local/share/claude/versions/9.9.9   the binary, a plain file
#   .local/state/claude/x                a plain file
#   .cache/claude/staging and .npm/_cacache    folders
#   .npm/x.log                           a plain file
_ep_home() {
  local h="$EP_ROOT/home/coder"
  mkdir -p "$h/.local/bin" "$h/.local/share/claude/versions" "$h/.local/state/claude" \
    "$h/.cache/claude/staging" "$h/.npm/_cacache" "$h/.claude" "$h/.config" "$EP_ROOT/workspace"
  printf 'binary\n' > "$h/.local/share/claude/versions/9.9.9"
  ln -s "$h/.local/share/claude/versions/9.9.9" "$h/.local/bin/claude"
  printf 'x\n' > "$h/.local/state/claude/x"
  printf 'x\n' > "$h/.npm/x.log"
  find "$EP_ROOT" -exec chgrp -h "$(id -g)" {} +
}

# _ep_foreign_ids: a uid and a gid that own nothing of the fake home and differ
# from the image's 1000, so the remap runs. 501:20, the ids of a Mac, with one
# added to each that the runner itself has (a Mac runner is 501:20).
_ep_foreign_ids() {
  local u=501 g=20
  [ "$(id -u)" != 501 ] || u=502
  [ "$(id -g)" != 20 ] || g=21
  printf '%s:%s' "$u" "$g"
}

# _ep_abs_path: the runner's PATH with every relative entry dropped. GNU find
# refuses -execdir under a PATH that names a relative folder.
_ep_abs_path() {
  local IFS=: p out=""
  for p in $PATH; do
    case "$p" in /*) out="$out:$p" ;; esac
  done
  printf '%s' "${out#:}"
}

# Run the copy of entrypoint.sh with the host ids of EP_IDS (default: ids that
# own nothing of the fake home, which forces the remap path) and every
# privileged command stubbed. chown records every call, its paths given back
# whole and without the test's own folder (a chown that find started in a
# folder gets a name in it). find is the runner's own, so its tests of an
# owner read the fake home. The other privileged commands are harmless no-ops.
# The final `exec su` is replaced by a stub that exits 0.
#
# The egress branch's commands are stubbed for EVERY test, so a runner that is
# root (the WSL2 leg) never writes the real /etc. mountpoint answers
# $MOUNTPOINT_RC (default 1, an uncaged box) for /run/cleat-egress only. chmod
# is a stub too, so the sudoers file's mode is read from its log. sed, chown,
# find, rm, runuser and the socket's group commands also append to one
# ORDER_LOG, so a test can read their order. stat answers $STAT_GID for the
# socket's group and getent knows one group, $GETENT_LINE, by its gid. With
# RUNUSER_HOLD set the runuser stub stays up like the real supervisor, until
# that file exists or 3 s pass, then records `runuser end`.
_run_entrypoint() {
  local stubs="$TEST_TEMP/stubs" ids real_find
  [ -n "${EP_SCRIPT:-}" ] || _ep_copy
  [ -d "$EP_ROOT/home/coder" ] || _ep_home
  ids="${EP_IDS:-$(_ep_foreign_ids)}"
  EP_IDS="$ids"
  real_find="$(command -v find)"
  mkdir -p "$stubs"
  CHOWN_LOG="$TEST_TEMP/chown.log"; : > "$CHOWN_LOG"; export CHOWN_LOG
  RM_LOG="$TEST_TEMP/rm.log"; : > "$RM_LOG"; export RM_LOG
  TEE_LOG="$TEST_TEMP/tee.log"; : > "$TEE_LOG"; export TEE_LOG
  GIT_LOG="$TEST_TEMP/git.log"; : > "$GIT_LOG"; export GIT_LOG
  MKDIR_LOG="$TEST_TEMP/mkdir.log"; : > "$MKDIR_LOG"; export MKDIR_LOG
  CHMOD_LOG="$TEST_TEMP/chmod.log"; : > "$CHMOD_LOG"; export CHMOD_LOG
  RUNUSER_LOG="$TEST_TEMP/runuser.log"; rm -f "$RUNUSER_LOG"; export RUNUSER_LOG
  ORDER_LOG="$TEST_TEMP/order.log"; : > "$ORDER_LOG"; export ORDER_LOG
  MOUNTPOINT_RC="${MOUNTPOINT_RC:-1}"; export MOUNTPOINT_RC
  HOSTNAME_OUT="${HOSTNAME_OUT:-}"; export HOSTNAME_OUT
  RUNUSER_HOLD="${RUNUSER_HOLD:-}"; export RUNUSER_HOLD
  STAT_GID="${STAT_GID:-}"; export STAT_GID
  GETENT_LINE="${GETENT_LINE:-}"; export GETENT_LINE
  EP_REAL_FIND="$real_find"; export EP_REAL_FIND

  cat > "$stubs/chown" <<'SH'
#!/bin/sh
line=""
for a in "$@"; do
  case "$a" in
    -*|*:*|/*) ;;
    *) a="$(pwd -P)/${a#./}" ;;
  esac
  case "$a" in
    "$EP_ROOT"/*) a="${a#"$EP_ROOT"}" ;;
  esac
  line="$line${line:+ }$a"
done
echo "$line" >> "$CHOWN_LOG"
echo "chown $line" >> "$ORDER_LOG"
exit 0
SH
  cat > "$stubs/find" <<'SH'
#!/bin/sh
start="$1"
case "$start" in
  "$EP_ROOT"/*) start="${start#"$EP_ROOT"}" ;;
esac
echo "find $start" >> "$ORDER_LOG"
# The box's find (GNU) runs -execdir for the folder a walk starts from in
# that folder's parent. A Mac's find (BSD) runs it in the folder find itself
# was started in, with the bare name. Started in the parent, both run there.
case "$1" in
  /*/*) cd "${1%/*}" || exit 1 ;;
esac
exec "$EP_REAL_FIND" "$@"
SH
  printf '#!/bin/sh\necho 1000\nexit 0\n'                 > "$stubs/id"
  printf '#!/bin/sh\necho "sed $*" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/sed"
  printf '#!/bin/sh\nfor a; do last="$a"; done\n[ "$last" = /run/cleat-egress ] || exit 1\nexit "$MOUNTPOINT_RC"\n' > "$stubs/mountpoint"
  printf '#!/bin/sh\nexec 3>&-\necho "runuser $*" >> "$ORDER_LOG"\necho "$@" >> "$RUNUSER_LOG"\n[ -n "$RUNUSER_HOLD" ] || exit 0\ni=0\nwhile [ ! -e "$RUNUSER_HOLD" ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done\necho "runuser end" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/runuser"
  printf '#!/bin/sh\necho "== $*" >> "$TEE_LOG"\ncat >> "$TEE_LOG"\nexit 0\n' > "$stubs/tee"
  printf '#!/bin/sh\necho "$@" >> "$GIT_LOG"\nexit 0\n'   > "$stubs/git"
  printf '#!/bin/sh\necho "$@" >> "$MKDIR_LOG"\nexit 0\n' > "$stubs/mkdir"
  printf '#!/bin/sh\necho "$@" >> "$CHMOD_LOG"\nexit 0\n' > "$stubs/chmod"
  printf '#!/bin/sh\necho "usermod $*" >> "$ORDER_LOG"\nexit 0\n'  > "$stubs/usermod"
  printf '#!/bin/sh\necho "groupadd $*" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/groupadd"
  printf '#!/bin/sh\necho "groupmod $*" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/groupmod"
  printf '#!/bin/sh\n[ -n "$GETENT_LINE" ] && [ "$1 $2" = "group $STAT_GID" ] || exit 2\necho "$GETENT_LINE"\n' > "$stubs/getent"
  printf '#!/bin/sh\necho "$STAT_GID"\n'                  > "$stubs/stat"
  # The box's own name, never one the runner's real /etc/hosts holds.
  printf '#!/bin/sh\necho "${HOSTNAME_OUT:-0f1e2d3c4b5a}"\n' > "$stubs/hostname"
  printf '#!/bin/sh\necho "su NODE_OPTIONS=${NODE_OPTIONS-unset}" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/su"
  # Stub `rm` so the entrypoint's stale-runtime cleanup is observable AND can't
  # touch the real /tmp during tests (the dev box may have a live clip socket).
  printf '#!/bin/sh\necho "$@" >> "$RM_LOG"\necho "rm $*" >> "$ORDER_LOG"\nexit 0\n' > "$stubs/rm"
  chmod +x "$stubs"/*

  run env PATH="$stubs:$(_ep_abs_path)" HOST_UID="${ids%%:*}" HOST_GID="${ids#*:}" \
    CHOWN_LOG="$CHOWN_LOG" RM_LOG="$RM_LOG" bash "$EP_SCRIPT"
}

# _ep_socket: a real unix socket where the copy looks for Docker's.
_ep_socket() {
  python3 -c "import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "$EP_SOCK"
}

# _ep_chowned IDS: every path the recorded chown gave to IDS with -h, one a
# line, sorted by byte.
_ep_chowned() {
  awk -v ids="$1" '$1 == "-h" && $2 == ids { for (i = 3; i <= NF; i++) print $i }' "$CHOWN_LOG" | LC_ALL=C sort
}

# _ep_teardown: removes the socket's short folder, made by _ep_copy under /tmp
# and by no one else.
_ep_teardown() {
  case "${EP_SOCK_DIR:-}" in
    /tmp/ep.??????) rm -rf "$EP_SOCK_DIR" ;;
  esac
}
