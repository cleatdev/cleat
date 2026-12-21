#!/bin/bash
# portlint: linux-only, it runs inside the bottle
# test/e2e/lib/engine-bottle.sh: takes the Docker engine of a bottle away and
# brings it back. A bottle is the disposable Linux host test/e2e/bottle.sh
# makes: dockerd runs as a plain process there, started by engine-init.
#
# LINUX ONLY. It uses /proc, cgroup v2 files, pgrep and GNU tools. It runs
# inside the bottle, never on a Mac. It refuses to run where the file
# /etc/cleat-e2e-owned-engine is missing, because every verb but state ends
# every container on the engine.
#
#   engine-bottle.sh state           prints up or down
#   engine-bottle.sh stop            the daemon is asked to end, as a quit asks
#                                    it. It stops its containers first. Returns
#                                    once it is gone
#   engine-bottle.sh crash           the machine under the engine dies. See below
#   engine-bottle.sh start           starts the daemon and returns once it answers
#   engine-bottle.sh freeze <secs>   nothing of the engine runs for that long
#   engine-bottle.sh describe        what each verb models and what it cannot show
#
# This is the driver contract of test/e2e/egress-engine.sh. A driver for
# another engine is a program that takes the same six verbs.
#
# stop, crash and freeze end or halt EVERY container of the engine. So each of
# the three first lists the containers and refuses when one is there that the
# caller did not name as its own in CLEAT_E2E_ENGINE_MINE (container names,
# space separated). An engine with no container needs no names. The list is
# asked of the engine behind /var/run/docker.sock, by that path, because that
# is the engine these verbs act on, whatever DOCKER_HOST or the docker context
# point at.
#
# crash, the model. A virtual machine that dies takes the daemon, containerd,
# every shim and every process of every container with it in one instant. No
# process gets a signal it can handle and nobody is left to write an exit
# status down. So the verb kills the daemon side first with SIGKILL, then
# every container through its cgroup, then empties what a reboot would have
# emptied: the mounts, the state under /run and the bridges. What it cannot
# model is written under describe.
#
# freeze, the model. A machine asleep runs nothing. The verb freezes every
# container through the cgroup freezer and stops the daemon, containerd and
# the shims with SIGSTOP, waits, then lets all of it go on.
#
# A daemon that systemd owns (a hosted CI runner) comes back by itself: its
# unit restarts it and its socket unit starts it at the next question. There
# stop and start act on docker.socket and docker.service together. freeze
# needs the containers under the cgroup of the cgroupfs driver, which such a
# host does not use: it ends with status 3 and says it cannot, so that a case
# reads as not run on this host and never as a failure.
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

MARK=/etc/cleat-e2e-owned-engine
LOG=/var/log/dockerd.log
PIDFILE=/run/engine.pid
CG=/sys/fs/cgroup/docker

die() { printf 'engine-bottle: %s\n' "$*" >&2; exit 2; }
# What this driver cannot do on this host, as against a fault: status 3.
cannot() { printf 'engine-bottle: cannot on this host: %s\n' "$*" >&2; exit 3; }

verb="${1:-}"
case "$verb" in
  state|stop|crash|start|freeze|describe) ;;
  *) die "usage: engine-bottle.sh state|stop|crash|start|freeze <secs>|describe" ;;
esac

if [ "$verb" = describe ]; then
  cat <<'EOF'
driver: bottle (a Linux dockerd run as a plain process in a privileged container)
stop:   SIGTERM to dockerd. It stops every container, then ends. A Docker Desktop quit that completes looks like this.
crash:  SIGKILL to dockerd, containerd and every shim, then every container process through cgroup.kill, then the mounts, /run state and bridges are removed. Models a VM that dies.
freeze: the cgroup freezer on every container and SIGSTOP on dockerd, containerd and the shims. Models a machine asleep.
not shown by crash: writes the dead machine had not flushed to disk, packet filter rules a reboot would have emptied, anything Docker Desktop does around its VM (its own restart of the engine, its error window).
on a daemon of systemd: stop and start act on docker.socket and docker.service together, freeze ends with status 3 (no cgroup of the cgroupfs driver).
not shown by freeze: the kernel keeps running, so the clocks do not stop, open TCP connections stay answered and no network goes away. A real sleep stops the monotonic clock, lets the far ends of open connections give up and can bring the machine back on another network.
EOF
  exit 0
fi

[ -f "$MARK" ] || die "refused: $MARK is missing, so this engine is not one a test owns"
[ "$(uname -s)" = Linux ] || die "Linux only"

# The engine this driver acts on, by its socket. Each question has a bound: a
# daemon left stopped in the middle of a freeze takes it and never answers.
dk() { timeout "$1" docker -H unix:///var/run/docker.sock "${@:2}"; }
engine_answers() { dk 10 info >/dev/null 2>&1; }

if [ "$verb" = state ]; then
  if engine_answers; then echo up; else echo down; fi
  exit 0
fi

# The guard of the three verbs that reach every container. It runs before the
# step to root and again after it, with the names handed over.
OTHERS=""
others() {
  local list n mine=" ${CLEAT_E2E_ENGINE_MINE:-} "
  OTHERS=""
  list="$(dk 20 ps -a --format '{{.Names}}' 2>/dev/null)" || return 2
  for n in $list; do
    case "$mine" in *" $n "*) ;; *) OTHERS="$OTHERS $n" ;; esac
  done
  [ -z "$OTHERS" ]
}
case "$verb" in
  stop|crash|freeze)
    # A stop with no daemon running has nothing to end and says so below.
    if [ "$verb" != stop ] || pgrep -x dockerd >/dev/null 2>&1; then
      grc=0
      others || grc=$?
      [ "$grc" != 2 ] || die "refused: the engine does not answer, so nobody can say whose containers it holds. Nothing was done. Start it first: $0 start"
      [ "$grc" = 0 ] || die "refused: this engine holds a container the caller did not name as its own:$OTHERS
  $verb ends or halts every container of the engine. Nothing was done.
  Name each container that is yours in CLEAT_E2E_ENGINE_MINE, or remove the others first."
    fi ;;
esac

# Everything below signals root's processes and writes cgroup files.
if [ "$(id -u)" != 0 ]; then
  command -v sudo >/dev/null 2>&1 || die "needs root and there is no sudo"
  exec sudo -n /usr/bin/env CLEAT_E2E_ENGINE_MINE="${CLEAT_E2E_ENGINE_MINE:-}" /bin/bash "$0" "$@"
fi

daemon_pids() { pgrep -x dockerd; pgrep -x containerd; }
# The daemon is a unit of systemd: systemd runs here and knows docker.service.
systemd_owned() {
  [ -d /run/systemd/system ] || return 1
  command -v systemctl >/dev/null 2>&1 || return 1
  systemctl cat docker.service >/dev/null 2>&1
}
# The comm of containerd-shim-runc-v2 is cut to fifteen characters by the kernel.
shim_pids() { pgrep -x containerd-shim; }

wait_gone() {                            # <secs> : every dockerd gone
  local i=0
  while [ "$i" -lt $(( $1 * 5 )) ]; do
    pgrep -x dockerd >/dev/null 2>&1 || return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

container_procs() {
  local f n=0 c
  for f in "$CG"/*/cgroup.procs; do
    [ -e "$f" ] || continue
    case "$f" in */buildkit/*) continue ;; esac
    c="$(wc -l < "$f" 2>/dev/null || echo 0)"
    n=$((n + c))
  done
  echo "$n"
}

case "$verb" in
  stop)
    p="$(pgrep -x dockerd | head -n 1)"
    if systemd_owned; then
      # Its socket first, so that no question starts the daemon again.
      systemctl stop docker.socket docker.service || die "systemctl could not stop docker.socket and docker.service"
      wait_gone 90 || die "dockerd did not end within 90 s of systemctl stop"
      echo "stopped: systemctl stopped docker.socket and docker.service, ${p:-no} dockerd ran before"
      exit 0
    fi
    [ -n "$p" ] || { echo "the engine was already down"; exit 0; }
    kill -TERM "$p" 2>/dev/null
    wait_gone 90 || die "dockerd did not end within 90 s of SIGTERM"
    echo "stopped: dockerd ended on SIGTERM, $(container_procs) container processes left"
    ;;

  crash)
    # shellcheck disable=SC2046
    kill -KILL $(daemon_pids) $(shim_pids) 2>/dev/null
    for k in "$CG"/*/cgroup.kill; do
      [ -e "$k" ] || continue
      case "$k" in */buildkit/*) continue ;; esac
      echo 1 > "$k" 2>/dev/null
    done
    i=0
    while [ "$(container_procs)" != 0 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    left="$(container_procs)"
    # What a reboot empties. Deepest mount first.
    awk '$2 ~ "^/var/lib/docker/" || $2 ~ "^/run/docker/" || $2 ~ "^/var/run/docker/" { print $2 }' /proc/mounts \
      | LC_ALL=C sort -r | while IFS= read -r m; do umount -l "$m" 2>/dev/null; done
    rm -rf /run/docker /run/containerd /var/run/docker /var/run/docker.sock /var/run/docker.pid "$PIDFILE"
    for d in "$CG"/*/; do
      [ -d "$d" ] || continue
      case "$d" in */buildkit/) continue ;; esac
      find "$d" -depth -type d -exec rmdir {} \; 2>/dev/null
    done
    for l in $(ip -o link show type bridge 2>/dev/null | awk -F': ' '{ print $2 }'); do
      case "$l" in docker0|br-*) ip link delete "$l" 2>/dev/null ;; esac
    done
    mounts="$(grep -c '/var/lib/docker/\|/run/docker/' /proc/mounts)"
    [ "$left" = 0 ] || die "crash left $left container processes alive"
    pgrep -x dockerd >/dev/null 2>&1 && die "crash left a dockerd alive"
    echo "crashed: no daemon, no shim, 0 container processes, $mounts mounts left under docker"
    ;;

  start)
    # A freeze that was killed with no chance to thaw leaves the daemon side
    # stopped and the containers frozen. Letting both go on harms nothing that
    # runs.
    # shellcheck disable=SC2046
    kill -CONT $(daemon_pids) $(shim_pids) 2>/dev/null
    [ ! -e "$CG/cgroup.freeze" ] || echo 0 > "$CG/cgroup.freeze" 2>/dev/null
    if pgrep -x dockerd >/dev/null 2>&1; then
      engine_answers && { echo "the engine was already up"; exit 0; }
    elif systemd_owned; then
      systemctl start docker.socket docker.service || die "systemctl could not start docker.socket and docker.service"
    else
      rm -f /var/run/docker.pid /var/run/docker.sock /run/containerd/containerd.pid 2>/dev/null
      # Its own session and no descriptor of the caller, so it outlives the
      # command that started it and never holds a pipe open.
      setsid /bin/bash -c "dockerd >>$LOG 2>&1 & echo \$! > $PIDFILE" </dev/null >/dev/null 2>&1
    fi
    i=0
    while [ "$i" -lt 120 ]; do
      engine_answers && { echo "started: the engine answers after $((i / 2)) s"; exit 0; }
      sleep 0.5
      i=$((i + 1))
    done
    die "the engine did not answer within 60 s of its start (see $LOG)"
    ;;

  freeze)
    secs="${2:-}"
    case "$secs" in ""|*[!0-9]*) die "freeze needs a number of seconds" ;; esac
    [ -e "$CG/cgroup.freeze" ] || cannot "no $CG/cgroup.freeze: no container was ever made, or the cgroup driver is not cgroupfs"
    stopped=""
    sp=""
    thaw() {
      # shellcheck disable=SC2086
      [ -z "$stopped" ] || kill -CONT $stopped 2>/dev/null
      echo 0 > "$CG/cgroup.freeze" 2>/dev/null
      [ -z "$sp" ] || kill "$sp" 2>/dev/null
    }
    # Whatever ends this script, the engine goes on.
    trap 'thaw; exit 143' TERM INT HUP
    echo 1 > "$CG/cgroup.freeze" || die "could not freeze $CG"
    stopped="$( { daemon_pids; shim_pids; } | tr '\n' ' ')"
    # shellcheck disable=SC2086
    kill -STOP $stopped 2>/dev/null
    i=0
    while ! grep -q '^frozen 1' "$CG/cgroup.events" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    grep -q '^frozen 1' "$CG/cgroup.events" 2>/dev/null || { thaw; die "the containers did not freeze"; }
    echo "frozen at $(date -u +%Y-%m-%dT%H:%M:%SZ) for $secs s"
    # Beside the shell: bash holds a trap back until a command in front ends.
    sleep "$secs" &
    sp=$!
    wait "$sp"
    sp=""
    thaw
    trap - TERM INT HUP
    echo "thawed at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    ;;
esac
exit 0
