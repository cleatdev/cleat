#!/bin/bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/lib/engine-desktop-mac.sh: takes Docker Desktop on macOS away and
# brings it back. It is a driver of test/e2e/egress-engine.sh, like
# engine-bottle.sh beside it: a program that takes the verbs state, stop,
# crash, start, freeze <secs> and describe.
#
#   ./test/e2e/egress-engine.sh --driver "$PWD/test/e2e/lib/engine-desktop-mac.sh" \
#       --only G01,G02,G03,G04,G05,G06,G07,G10
#
# IT QUITS DOCKER DESKTOP AND KILLS ITS VM, which ends every container on the
# Mac. It refuses to run unless the file /etc/cleat-e2e-owned-engine exists.
# On a developer's Mac that file never exists. The macOS CI job creates it on
# a runner that is thrown away after the job. That is the only place this
# driver is meant to run.
#
# A SECOND RULE BESIDE THAT FILE. stop and crash end every container Docker
# Desktop runs. So each of the two first lists the containers and refuses
# when one is there that the caller did not name as its own in
# CLEAT_E2E_ENGINE_MINE (container names, space separated). That is the rule
# of the bottle's driver beside this one and egress-engine.sh names its box
# and its gateway there. An engine that holds no container needs no names.
# So the file alone arms nothing while somebody's container is on the Mac.
#
# RUN ON THE HOSTED macOS RUNNER OF CI ONLY, never on a person's Mac. It was
# written on Linux. Its logic is tested there against stand-ins
# (test/unit/e2e_check.bats), which proves what it does with the answers it
# expects and not that a Mac gives those answers. What a Mac answers was
# first seen on that runner on 2026-12-08 (macOS 15 on Intel, Docker Desktop
# 4.96.3). SEEN below is what it showed. What each verb rests on:
#   stop    The quit Apple event to the application com.docker.docker, which
#           is what Quit in the menu sends. SEEN: osascript sends it on a
#           hosted runner with no window clicked. When it is refused,
#           or the engine still answers a minute later, the verb falls back
#           to `docker desktop stop` and says so. Whether that command does
#           to running containers what Quit does is not known either.
#           SEEN on the hosted runner (2026-12-08): the event is taken, the
#           VM goes and the engine stops answering, but programs of the
#           application run on for minutes. A session of cleat stayed open
#           through that and a start found an application that still ran. A
#           quit is over when nothing of the application runs, so the verb
#           waits for that too and falls back the same way when it does not
#           come. Its last line names what still runs after both
#   crash   SIGKILL to the process that holds the VM. SEEN: on the runner
#           it is com.docker.virtualization. The other names are guesses. The
#           verb looks for com.docker.virtualization (the Apple
#           Virtualization framework), com.docker.krun (Docker VMM),
#           com.docker.hyperkit and qemu-system. Only a process whose
#           program sits inside Docker.app counts. Another tool's virtual
#           machine carries the same names (Colima, Lima and UTM all run a
#           qemu-system) and is nobody's to kill here. SEEN too: ps
#           prints the whole path of a program in its comm column on macOS
#           and Docker Desktop's VM program sits under
#           Docker.app/Contents. When the verb finds none it prints what
#           runs of Docker Desktop and fails, so nothing is killed on a
#           wrong guess. Docker Desktop itself stays up. SEEN: it shows an
#           error dialog of its own, holds the connection of a session that
#           was open and does not start the VM again within 45 seconds. The
#           verb fails when the engine still answers afterwards and says so
#   start   When the application runs and the engine does not answer, the
#           verb first waits to see whether Docker Desktop brings the engine
#           back by itself, then asks for `docker desktop restart`. When the
#           application does not run it is opened. SEEN: the dialog of a
#           killed VM holds neither back
#   freeze  NOT MODELLED. The verb fails. A stopped VM process is not a Mac
#           asleep and a hosted runner has no lid. That step stays manual
# Every verb prints which of its ways it took, so the log of the first run
# settles each guess. Every command it runs to stop, crash or start (osascript,
# docker desktop stop, docker desktop restart, open, kill) is printed with its
# status and the first twenty lines of what it said on stdout and stderr, so
# a run on a Mac shows why a verb failed. A verb that fails names them in its
# last line. The first run on a runner (2026-11-30) could not stop the engine
# and threw those words away: "osascript ended with 1" was all it knew.
#
# Written for bash 3.2 and BSD tools. There is no timeout(1) on a Mac: a
# command that may never return runs beside the shell and is ended after a
# bound.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

MARK=/etc/cleat-e2e-owned-engine
APP_ID=com.docker.docker
# The names a process that holds the VM may carry, one for each VM manager.
VM_NAMES="com.docker.virtualization com.docker.krun com.docker.hyperkit qemu-system"
# Seconds. A test shortens them.
ANSWER_BOUND="${CLEAT_E2E_DESKTOP_ANSWER:-20}"   # one docker info
QUIT_WAIT="${CLEAT_E2E_DESKTOP_QUIT_WAIT:-60}"   # the quit event to take hold
STOP_WAIT="${CLEAT_E2E_DESKTOP_STOP_WAIT:-180}"  # docker desktop stop
DOWN_WAIT="${CLEAT_E2E_DESKTOP_DOWN_WAIT:-30}"   # the engine gone after it
GONE_WAIT="${CLEAT_E2E_DESKTOP_GONE_WAIT:-30}"   # the application gone after the quit event
CRASH_WAIT="${CLEAT_E2E_DESKTOP_CRASH_WAIT:-30}" # the engine to stop answering
HEAL_WAIT="${CLEAT_E2E_DESKTOP_HEAL_WAIT:-45}"   # the engine back by itself
START_WAIT="${CLEAT_E2E_DESKTOP_START_WAIT:-300}" # a start or a restart

die() { printf 'engine-desktop-mac: %s\n' "$*" >&2; exit 2; }

verb="${1:-}"
case "$verb" in
  state|stop|crash|start|freeze|describe) ;;
  *) die "usage: engine-desktop-mac.sh state|stop|crash|start|freeze <secs>|describe" ;;
esac

if [ "$verb" = describe ]; then
  cat <<'EOF'
driver: Docker Desktop on macOS. Run on the hosted macOS runner of CI only, never on a person's Mac.
stop:   the quit Apple event to com.docker.docker, as Quit in the menu sends it. docker desktop stop when the event is refused, changes nothing in a minute or leaves the application running.
crash:  SIGKILL to the process that holds the VM, found by its name among the programs inside Docker.app only. Docker Desktop itself stays up.
crash leaves a session: open. Docker Desktop itself stays up behind its own error dialog and holds the connection of a session, as it did on a real Mac.
freeze: not modelled. The verb fails. A lid sleep stays a step for a person.
autostart: yes
not shown by stop: a quit that a person cancels in a dialog. Nor whether docker desktop stop treats running containers as the menu does.
not shown by crash: a Mac that loses power. The host stays up, so Docker Desktop may start the VM again by itself or show a dialog.
EOF
  exit 0
fi

# The harness runs its cases under a HOME and a PATH of its own. The docker
# CLI finds its desktop command through $HOME/.docker/cli-plugins. The PATH
# of the cases begins with stand-ins for open and osascript that do nothing
# and end with 1, so that the cleat under test opens no browser. So every
# command here runs under the user's own home and the user's own PATH, which
# the harness names in CLEAT_E2E_USER_HOME and CLEAT_E2E_USER_PATH. Under
# those of the cases every stop and every restart of the first runs on a
# runner read "docker: unknown command: docker desktop", the quit event and
# the open ended with 1 and no word, and no case ever saw the engine go away
# and come back.
if [ -n "${CLEAT_E2E_USER_HOME:-}" ] && [ -d "$CLEAT_E2E_USER_HOME" ]; then
  HOME="$CLEAT_E2E_USER_HOME"
  export HOME
fi
if [ -n "${CLEAT_E2E_USER_PATH:-}" ]; then
  PATH="$CLEAT_E2E_USER_PATH"
  export PATH
fi

[ -f "$MARK" ] || die "refused: $MARK is missing, so this Docker Desktop is not one a test owns. This driver quits it and kills its VM, which ends every container on the Mac"
[ "$(uname -s 2>/dev/null)" = Darwin ] || die "macOS only"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"

# A command that may never return, ended after a bound. 124 when it was.
# What it prints goes to the file BOUNDED_OUT names and its stderr to the one
# BOUNDED_ERR names, both nowhere unless a caller sets them for one call.
BOUNDED_OUT=/dev/null
BOUNDED_ERR=/dev/null
bounded() {                              # <secs> <command...>
  local secs="$1" p i=0
  shift
  # One file for both is opened once: two opens of it would each write
  # from its start and the second would overwrite the first.
  if [ "$BOUNDED_ERR" = "$BOUNDED_OUT" ]; then
    "$@" > "$BOUNDED_OUT" 2>&1 < /dev/null &
  else
    "$@" > "$BOUNDED_OUT" 2> "$BOUNDED_ERR" < /dev/null &
  fi
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [ "$i" -ge $((secs * 5)) ]; then
      kill -KILL "$p" 2>/dev/null
      wait "$p" 2>/dev/null
      return 124
    fi
    sleep 0.2
    i=$((i + 1))
  done
  wait "$p"
}

engine_answers() { bounded "$ANSWER_BOUND" docker info; }

# A command of a verb, run and told: its status and the first twenty lines of
# what it printed, each cut to 200 characters, go to stdout under a line that
# names it. TOLD gathers "name (status)" for the verb's last line. <secs> 0
# runs the command with no bound, as open always ran.
TOLD=""
told() {                                 # <name> <secs> <command...>
  local name="$1" secs="$2" tmp rc=0
  shift 2
  tmp="$(mktemp "${TMPDIR:-/tmp}/cleat-e2e-desktop.XXXXXX")" || tmp=/dev/null
  if [ "$secs" = 0 ]; then
    "$@" > "$tmp" 2>&1 < /dev/null || rc=$?
  else
    BOUNDED_OUT="$tmp" BOUNDED_ERR="$tmp"
    bounded "$secs" "$@" || rc=$?
    BOUNDED_OUT=/dev/null BOUNDED_ERR=/dev/null
  fi
  if [ "$rc" = 124 ] && [ "$secs" != 0 ]; then
    printf -- '- %s: status 124, ended after %s s. It said:\n' "$name" "$secs"
  else
    printf -- '- %s: status %s. It said:\n' "$name" "$rc"
  fi
  if [ -s "$tmp" ]; then
    LC_ALL=C awk 'NR <= 20 { print "    | " substr($0, 1, 200) } END { if (NR > 20) print "    | (" NR - 20 " more lines not shown)" }' "$tmp"
  else
    printf '    | (nothing)\n'
  fi
  [ "$tmp" = /dev/null ] || rm -f "$tmp"
  TOLD="$TOLD${TOLD:+, }$name ($rc)"
  return "$rc"
}

wait_down() {                            # <secs>: 0 once the engine no longer answers
  local end=$((SECONDS + $1))
  while engine_answers; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 1
  done
  return 0
}
wait_up() {                              # <secs>: 0 once the engine answers
  local end=$((SECONDS + $1))
  until engine_answers; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 1
  done
  return 0
}

# The containers Docker Desktop holds that the caller did not name as its
# own, in OTHERS. 0 when there is none, 1 when there is one, 2 when the list
# could not be read.
OTHERS=""
others() {
  local list n tmp rc=0 mine=" ${CLEAT_E2E_ENGINE_MINE:-} "
  OTHERS=""
  tmp="$(mktemp "${TMPDIR:-/tmp}/cleat-e2e-desktop.XXXXXX")" || return 2
  BOUNDED_OUT="$tmp"
  bounded "$ANSWER_BOUND" docker ps -a --format '{{.Names}}' || rc=2
  BOUNDED_OUT=/dev/null
  list="$(cat "$tmp" 2>/dev/null)"
  rm -f "$tmp"
  [ "$rc" = 0 ] || return 2
  for n in $list; do
    case "$mine" in *" $n "*) ;; *) OTHERS="$OTHERS $n" ;; esac
  done
  [ -z "$OTHERS" ]
}
# The guard of the two verbs that end every container. It runs before
# anything is sent or signalled.
guard() {                                # <verb>
  local rc=0
  others || rc=$?
  [ "$rc" != 2 ] || die "refused: docker did not answer the container listing, so nobody can say whose containers this Docker Desktop holds. Nothing was done"
  [ "$rc" = 0 ] || die "refused: this Docker Desktop holds a container the caller did not name as its own:$OTHERS
  $1 ends every container on the Mac. Nothing was done.
  Name each container that is yours in CLEAT_E2E_ENGINE_MINE, or remove the others first."
}

# The process ids that hold the VM, on one line. Empty when none was found.
# A process counts only when its program sits inside Docker.app and the name
# of that program starts with one of VM_NAMES. The whole command line is not
# searched: a qemu-system of Colima, Lima or UTM, or an editor with a file of
# such a name open, is not Docker Desktop's VM.
vm_pids() {
  ps -axo pid=,comm= 2>/dev/null | awk -v names="$VM_NAMES" '
    BEGIN { n = split(names, want, " ") }
    {
      pid = $1
      path = $0
      sub(/^[ \t]*[0-9]+[ \t]+/, "", path)
      if (index(path, "/Docker.app/Contents/") == 0) next
      base = path
      sub(/.*\//, "", base)
      for (i = 1; i <= n; i++) if (index(base, want[i]) == 1) { print pid; next }
    }' | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ *$//'
}
# True when anything of the application runs, the VM or not.
app_running() { pgrep -f 'Docker\.app/Contents/MacOS/' >/dev/null 2>&1; }
wait_app_gone() {                        # <secs>: 0 once nothing of the application runs
  local end=$((SECONDS + $1))
  while app_running; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 1
  done
  return 0
}
# What runs of Docker Desktop, for a message. Never fails.
desktop_procs() {
  local out
  # shellcheck disable=SC2009
  out="$(ps -axo pid=,comm= 2>/dev/null | grep -i docker | sed 's/^ *//' | tr '\n' ',' | sed 's/,$//')"
  printf '%s' "${out:-nothing with docker in its name, or ps gave nothing}"
}
# The names of some process ids, for a message.
names_of() {                             # <pids...>
  local p out="" n
  for p in "$@"; do
    n="$(ps -o comm= -p "$p" 2>/dev/null | sed 's|.*/||')"
    out="$out ${n:-pid $p}"
  done
  printf '%s' "${out# }"
}

case "$verb" in
  state)
    if engine_answers; then echo up; else echo down; fi
    ;;

  stop)
    engine_answers || { echo "the engine was already down"; exit 0; }
    guard stop
    how="the quit Apple event" why=""
    rc=0
    told osascript 30 osascript -e "tell application id \"$APP_ID\" to quit" || rc=$?
    if [ "$rc" != 0 ]; then
      why="osascript ended with $rc"
    elif ! wait_down "$QUIT_WAIT"; then
      why="the engine still answered $QUIT_WAIT s after the quit Apple event"
    elif ! wait_app_gone "$GONE_WAIT"; then
      why="the application still ran $GONE_WAIT s after the quit Apple event"
    fi
    if [ -n "$why" ]; then
      how="docker desktop stop ($why)"
      told "docker desktop stop" "$STOP_WAIT" docker desktop stop || true
      wait_down "$DOWN_WAIT" || die "the engine still answers after the quit Apple event and after docker desktop stop ($why). Commands: $TOLD"
    fi
    left="$(vm_pids)"
    echo "stopped: by $how. Processes that hold a VM afterwards: ${left:-none}"
    if app_running; then echo "still running of Docker Desktop afterwards: $(desktop_procs)"; fi
    ;;

  crash)
    guard crash
    pids="$(vm_pids)"
    [ -n "$pids" ] || die "found no process that holds the VM (looked inside Docker.app for: $VM_NAMES). What runs of Docker Desktop: $(desktop_procs)"
    # shellcheck disable=SC2086
    what="$(names_of $pids)"
    # shellcheck disable=SC2086
    told "kill -KILL $pids" 0 kill -KILL $pids || true
    wait_down "$CRASH_WAIT" || die "SIGKILL went to $pids ($what) and the engine still answers $CRASH_WAIT s later: that process is not the VM, or Docker Desktop started a new one at once. Commands: $TOLD"
    echo "crashed: SIGKILL to $pids ($what). The engine no longer answers. Docker Desktop itself was left running"
    ;;

  start)
    engine_answers && { echo "the engine was already up"; exit 0; }
    if app_running; then
      if wait_up "$HEAL_WAIT"; then
        echo "started: Docker Desktop brought the engine back by itself within $HEAL_WAIT s"
        exit 0
      fi
      how="docker desktop restart (the application ran and the engine did not come back in $HEAL_WAIT s)"
      told "docker desktop restart" "$START_WAIT" docker desktop restart || true
    else
      how="open on the application"
      told open 0 open -g -b "$APP_ID" || die "open could not start $APP_ID. Commands: $TOLD"
    fi
    wait_up "$START_WAIT" || die "the engine did not answer within $START_WAIT s of $how. Commands: $TOLD. What runs of Docker Desktop: $(desktop_procs)"
    echo "started: by $how"
    ;;

  freeze)
    die "freeze is not modelled for Docker Desktop on macOS. A stopped VM process is not a Mac asleep and a hosted runner has no lid, so the sleep step stays one for a person"
    ;;
esac
exit 0
