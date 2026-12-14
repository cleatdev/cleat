#!/usr/bin/env bash
# shellcheck disable=SC2317
# (The cases are functions called by name, "c_$id", which shellcheck reads as
# code nobody reaches.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/egress-engine.sh: the Docker engine goes away under a caged session
# and comes back. What cleat prints in each state is read and judged against
# the pass lines of the manual release test (steps 3.1 to 3.4 and items 6 and
# 7 of the short list in COVERAGE.md).
#
#   ./test/e2e/bottle.sh run e2e test/e2e/egress-engine.sh --assume-validated
#
# IT STOPS AND KILLS THE DOCKER DAEMON. It refuses to run unless the file
# /etc/cleat-e2e-owned-engine exists, which says the engine was made for a
# test and holds nobody's work. A bottle (test/e2e/bottle.sh) has that file.
# A CI job on a throwaway runner creates it in a step.
#
# The file is the one switch. It is not the only care taken: an engine event
# ends every container on the engine, so the run stops before its first event,
# and before every later one, when the engine holds a container that is not
# the box or the gateway this run made. It names the container and touches
# nothing of it.
#
# The cage itself is made and removed by its neighbour egress-real.sh, under a
# sandbox root of this script's own, so the copy of the CLI, the image guard,
# the stand-ins for the Keychain and the browser and the teardown by exact
# name are the same code. This script adds the engine events and reads cleat.
#
# How the engine is taken away is a driver's business: a program that takes
# the verbs state, stop, crash, start, freeze <secs> and describe. The default
# is lib/engine-bottle.sh, for the Linux engine of a bottle.
#
# Written for bash 3.2 and BSD coreutils, like its neighbour, so that a driver
# for Docker Desktop can run it on a Mac. The default driver is Linux only.
# NOT YET SHOWN: no case of this script has run under bash 3.2, with BSD tools
# or on macOS. Under bash 3.2 it has run as far as --list and its refusals
# (test/unit/e2e_bottle.bats) and it parses. The claim stands on that and on
# reading until a Docker Desktop driver exists and has run the cases once.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS="$SELF_DIR/egress-real.sh"
PTYHOLD="$SELF_DIR/lib/ptyhold.py"
OWNED_MARK="/etc/cleat-e2e-owned-engine"
E2E_ROOT_MARK=".cleat-e2e-root"
E2E_CMD_BOUND="${CLEAT_E2E_CMD_BOUND:-120}"
REAL_HOME="${HOME:-}"

# id | known gap | what it proves
#   known gap: empty, or the finding that says the property does not hold yet.
#   Such a case is reported as "known" and never fails the run.
# The table sits in single quotes, so no title may hold an apostrophe.
CASES='
G01||a quit under an open session: the session ends by itself with an exit line and no Out of memory
G02||Docker down: cleat says Docker is not running and never refused, a deny is saved for later
G03||after a quit and reopen, before any cleat command: status says Gateway stopped, names its fix, never healthy
G04||the resume after a quit: gateway first, no relay alarm, the wall stands, a deny saved while down is in force
G05||a launch while Docker is down with autostart allowed says what it does and never says refused
G06||the machine under the engine dies under an open session: status says Gateway orphaned, never healthy
G07||the resume after that death keeps the gateway the daemon started, with no relay alarm
G08||a freeze under an open session: it stays attached, status reads healthy and listening within a minute
G09||a night in minutes: requests through three freezes and a quit, none lost outside a window the test opened
G10||a docker read that fails as a session starts: the session opens all the same, or cleat ends with words
G11||a box stopped or killed from outside under an open session: it ends with code 137 and no Out of memory
G12||a launch while a restarted gateway has not heard the relay yet waits for its beat and warns of nothing
'

usage() {
  cat <<'EOF'
test/e2e/egress-engine.sh: the engine goes away under a caged session.

  ./test/e2e/egress-engine.sh [options]

  --list               print the case ids and what each proves
  --check              say whether this engine may be used and stop: the file
                       is there, the engine answers and holds no container
                       that is not an earlier run's of this script
  --only <ids>         run a subset (comma or space separated)
  --keep               leave the box up afterwards and print the teardown command
  --assume-validated   handed to egress-real.sh: needed on every engine but
                       Docker Desktop on macOS
  --cleat <path>       the bin/cleat to test (default: this tree's)
  --driver <path>      the program that takes the engine away (default
                       lib/engine-bottle.sh)
  --freeze-secs <n>    how long G08 freezes the engine (default 120, the two
                       minutes of the manual step)
  --help

Environment:
  CLEAT_E2E_ENGINE_ROOT   sandbox root, default ~/.cleat-e2e-engine

It refuses to run where /etc/cleat-e2e-owned-engine is missing. It stops
before any engine event when the engine holds a container this run did not
make.
EOF
}

say()  { printf '%s\n' "$*"; }
die()  { printf '\negress-engine: %s\n' "$*" >&2; exit 2; }

E2E_ESC="$(printf '\033')"
E2E_BEL="$(printf '\007')"
# Colour and cursor sequences, then the title and query sequences Claude Code
# sends when it starts (ESC ] ... BEL), then whatever control byte is left.
strip_ansi() {
  LC_ALL=C sed -e "s/${E2E_ESC}\[[0-9;?<=>]*[A-Za-z]//g" -e "s/${E2E_ESC}\][^${E2E_BEL}]*${E2E_BEL}//g" \
    | LC_ALL=C tr -d '\033\r\007'
}

# A command with a time limit, without timeout(1), which macOS does not have.
bounded() {                              # <secs> <command...>
  local secs="$1" pid wd rc
  shift
  "$@" &
  pid=$!
  (
    trap 'kill "$sp" 2>/dev/null; exit 0' TERM
    sleep "$secs" &
    sp=$!
    wait "$sp"
    pkill -TERM -P "$pid" 2>/dev/null
    kill -TERM "$pid" 2>/dev/null
    sleep 2
    pkill -KILL -P "$pid" 2>/dev/null
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  wd=$!
  wait "$pid" 2>/dev/null
  rc=$?
  kill -TERM "$wd" 2>/dev/null
  wait "$wd" 2>/dev/null
  return "$rc"
}

# ── Arguments ────────────────────────────────────────────────────────────────
OPT_LIST=0 OPT_KEEP=0 OPT_ONLY="" OPT_ASSUME=0 OPT_CLEAT="" OPT_CHECK=0
DRIVER="$SELF_DIR/lib/engine-bottle.sh"
FREEZE_SECS=120
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --keep) OPT_KEEP=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; OPT_CLEAT="$2"; shift ;;
    --driver) [ $# -ge 2 ] || die "--driver needs a path"; DRIVER="$2"; shift ;;
    --freeze-secs) [ $# -ge 2 ] || die "--freeze-secs needs a number"; FREEZE_SECS="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done
case "$FREEZE_SECS" in ""|*[!0-9]*) die "--freeze-secs needs a number" ;; esac

IDS=() ; KNOWNS=() ; TITLES=()
while IFS='|' read -r c_id c_known c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); KNOWNS+=("$c_known"); TITLES+=("$c_title")
done <<EOF
$CASES
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if [ -n "${KNOWNS[$i]}" ]; then
      printf '%s  %s  (known gap: %s)\n' "${IDS[$i]}" "${TITLES[$i]}" "${KNOWNS[$i]}"
    else
      printf '%s  %s\n' "${IDS[$i]}" "${TITLES[$i]}"
    fi
    i=$((i + 1))
  done
  exit 0
fi

OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"
for want in $OPT_ONLY; do
  found=0
  for c_id in "${IDS[@]}"; do [ "$c_id" = "$want" ] && found=1; done
  [ "$found" = 1 ] || die "no such case: $want (see --list)"
done
selected() {                             # <id>
  [ -z "${OPT_ONLY// /}" ] && return 0
  case " $OPT_ONLY " in *" $1 "*) return 0 ;; esac
  return 1
}

# ── Before anything is touched ───────────────────────────────────────────────
[ -f "$OWNED_MARK" ] || die "refused: $OWNED_MARK is missing.
  This script stops and kills the Docker daemon, which ends every container on it.
  It runs only on an engine made for a test. Run it in a bottle:
    ./test/e2e/bottle.sh run e2e test/e2e/egress-engine.sh --assume-validated"
[ -f "$HARNESS" ] || die "its neighbour is missing: $HARNESS"
[ -f "$PTYHOLD" ] || die "the terminal helper is missing: $PTYHOLD"
[ -x "$DRIVER" ] || die "the engine driver is missing or not executable: $DRIVER"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
command -v python3 >/dev/null 2>&1 || die "python3 is not on PATH"
[ -n "$REAL_HOME" ] || die "HOME is not set"
# The driver talks to the engine's own tools as the user, under the user's own
# home and PATH. The cases run under the sandbox's HOME and under a PATH that
# begins with stand-ins for open and osascript. A driver would inherit both.
export CLEAT_E2E_USER_HOME="$REAL_HOME" CLEAT_E2E_USER_PATH="$PATH"

ROOT="${CLEAT_E2E_ENGINE_ROOT:-$REAL_HOME/.cleat-e2e-engine}"
case "$ROOT" in /*) ;; *) die "CLEAT_E2E_ENGINE_ROOT must be an absolute path: $ROOT" ;; esac
case "$ROOT" in *[!A-Za-z0-9/._-]*) die "CLEAT_E2E_ENGINE_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;; esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_ENGINE_ROOT must be a directory of its own, not $ROOT" ;;
esac
# The same rule as the neighbour: the root is a directory one of the two made.
if [ -e "$ROOT" ]; then
  if [ ! -d "$ROOT" ] || [ -L "$ROOT" ]; then die "the sandbox root is not a plain directory: $ROOT"; fi
  if [ ! -f "$ROOT/$E2E_ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "the sandbox root exists, is not empty and was not made by this harness: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$E2E_ROOT_MARK" || die "cannot write in $ROOT"

RUN_ID="$(date -u +%Y%m%d-%H%M%S)-$$"
LOGS="$ROOT/logs/engine-$RUN_ID"
mkdir -p "$LOGS" || die "cannot create $LOGS"
SBX="$ROOT/sbx"
SBX_HOME="$SBX/home"
PROJ="$SBX/proj/e2ecage"
CLEAT_COPY="$ROOT/cli/bin/cleat"
CFG_DIR="$SBX_HOME/.config/cleat"
CFG="$CFG_DIR/config"
CN="" GW="" VOL=""
SETUP_DONE=0
SESSION_PID=""

# ── The guard: the engine holds nothing but what this run made ───────────────
# stop, crash and freeze end or halt every container on the engine. So the
# list of containers is read before the cage is made and again before every
# such event. A name that is not this run's box or gateway stops the run
# there, with the engine untouched. Before the cage is made the only names let
# through are the two an earlier run of this script wrote down, which the
# setup then removes by exact name.
NAMES_FILE="$ROOT/engine-names"
FOREIGN=""
REFUSED=""
foreign_containers() {                   # <names that are this run's, space separated>
  local list n mine=" $1 "
  FOREIGN=""
  list="$(bounded 30 docker ps -a --format '{{.Names}}' 2>/dev/null)" || return 2
  for n in $list; do
    case "$mine" in *" $n "*) ;; *) FOREIGN="$FOREIGN $n" ;; esac
  done
  [ -z "$FOREIGN" ]
}
engine_guard() {                         # <when> <names that are this run's>
  local rc=0
  foreign_containers "$2" || rc=$?
  [ "$rc" = 0 ] && return 0
  if [ "$rc" = 2 ]; then
    REFUSED="refused, $1: docker did not answer the container listing, so nobody can say whose containers this engine holds."
  else
    REFUSED="refused, $1: this engine holds a container this run did not make:$FOREIGN
  The cases stop and kill the daemon, which ends every container on it. Nothing of it was touched.
  If it is what an earlier run left, remove it:  CLEAT_E2E_ROOT=$ROOT $HARNESS --teardown"
  fi
  exit 2
}

# ── The engine, through its driver ───────────────────────────────────────────
ENG_OUT=""
# Set when the driver could not start the engine. The run then stops after
# the case it happened in: every later case would wait for an engine that is
# not coming (on the first macOS runner three such waits cost 2732 s to say
# the same thing eight times). ENGINE_LOST_WORDS keeps what the driver said.
ENGINE_LOST=0
ENGINE_LOST_WORDS=""
eng() {                                  # <verb> [arg]
  local rc=0
  case "$1" in stop|crash|freeze) engine_guard "before the engine event $1" "$CN $GW" ;; esac
  # The driver is told the same two names and keeps the same rule by itself.
  ENG_OUT="$(CLEAT_E2E_ENGINE_MINE="$CN $GW" "$DRIVER" "$@" 2>&1)" || rc=$?
  { printf -- '--- engine %s (rc=%s) at %s\n' "$*" "$rc" "$(date -u +%H:%M:%S)"; printf '%s\n' "$ENG_OUT"; } >> "${CASE_LOG:-$LOGS/setup.log}"
  if [ "$1" = start ] && [ "$rc" != 0 ]; then
    ENGINE_LOST=1
    ENGINE_LOST_WORDS="$ENG_OUT"
  fi
  return "$rc"
}
engine_is_up() { [ "$("$DRIVER" state 2>/dev/null)" = up ]; }
# The engine's own clock, for comparing with the start times it records.
engine_now() { bounded 20 docker info --format '{{.SystemTime}}' 2>/dev/null | cut -c1-19; }

# ── Teardown: the engine up again, then the neighbour removes by exact name ──
harness() {                              # <egress-real.sh args...>
  local a=()
  [ "$OPT_ASSUME" = 1 ] && a+=(--assume-validated)
  [ -n "$OPT_CLEAT" ] && a+=(--cleat "$OPT_CLEAT")
  CLEAT_E2E_ROOT="$ROOT" HOME="$REAL_HOME" bash "$HARNESS" ${a[@]+"${a[@]}"} "$@"
}
# The box image has no pkill, so the shell's own kill walks /proc. A process
# counts as Claude Code by the same rule claude_count reads docker top with.
box_signal_claude() {                    # <TERM|KILL>
  docker exec -u 0 "$CN" sh -c 'for d in /proc/[0-9]*; do
    a="$(tr "\0" "\n" 2>/dev/null < "$d/cmdline" | head -n 1)"
    case "$a" in claude|*/claude) kill -'"$1"' "${d#/proc/}" 2>/dev/null ;; esac
  done; exit 0' >/dev/null 2>&1
}
session_kill() {
  local i=0
  if [ -n "$SESSION_PID" ] && kill -0 "$SESSION_PID" 2>/dev/null; then
    kill -TERM "$SESSION_PID" 2>/dev/null
    wait "$SESSION_PID" 2>/dev/null
  fi
  SESSION_PID=""
  # A session that lost its terminal can leave its Claude Code running in the
  # box. The next case counts new ones, so the old ones are gone before this
  # returns: one still on its way out would be counted and then missed.
  if [ -n "$CN" ] && engine_is_up && is_up "$CN"; then
    [ "$(claude_count)" = 0 ] && return 0
    box_signal_claude TERM
    while [ "$(claude_count)" != 0 ] && [ "$i" -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
    [ "$(claude_count)" = 0 ] || box_signal_claude KILL
    i=0
    while [ "$(claude_count)" != 0 ] && [ "$i" -lt 10 ]; do sleep 0.5; i=$((i + 1)); done
  fi
  return 0
}
TORN_DOWN=0
teardown() {
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  session_kill
  rm -rf "$ROOT/shim" "$ROOT/open-docker"
  # After a start that failed the driver is not asked a second time: its
  # words are printed and the run ends on them.
  if [ "$ENGINE_LOST" = 0 ]; then engine_is_up || "$DRIVER" start >/dev/null 2>&1; fi
  if [ "$SETUP_DONE" = 1 ]; then
    harness --teardown > "$LOGS/teardown.out" 2>&1 || true
  fi
}
on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$OPT_KEEP" = 1 ] && [ "$SETUP_DONE" = 1 ] && [ "$TORN_DOWN" = 0 ]; then
    session_kill
    engine_is_up || "$DRIVER" start >/dev/null 2>&1
    say ""
    say "Kept for debugging: $CN $GW"
    say "Remove it all:  CLEAT_E2E_ROOT=$ROOT $HARNESS --teardown"
  elif [ "$TORN_DOWN" = 0 ]; then
    # Said only when there is something to undo. A refusal before the cage
    # was made leaves nothing.
    if [ "$SETUP_DONE" = 1 ] || ! engine_is_up; then
      say ""
      say "Stopped early: starting the engine again and removing what this run made."
    fi
    teardown
  fi
  # A refusal of the guard is the last thing said, after the cleanup above.
  [ -z "$REFUSED" ] || printf '\negress-engine: %s\n' "$REFUSED" >&2
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ── Running things, with the evidence kept ───────────────────────────────────
CASE_ID="setup"
CASE_LOG="$LOGS/setup.log"
CASE_FAIL=0
CASE_GAP=0
CASE_NOTES=""
OUT=""
RC=0

x() {                                    # <label> <command...>
  local label="$1"
  shift
  OUT="$(bounded "$E2E_CMD_BOUND" "$@" 2>&1)"
  RC=$?
  OUT="$(printf '%s' "$OUT" | strip_ansi)"
  { printf -- '--- %s (rc=%s)\n' "$label" "$RC"; printf '%s\n' "$OUT"; } >> "$CASE_LOG"
}
cl_raw() {
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$PROJ" && exec "$CLEAT_COPY" "$@" ) </dev/null
}
xcl() { x "cleat $*" cl_raw "$@"; }

fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  {
    printf '      - %s\n' "$1"
    printf '%s\n' "$OUT" | grep -v '^$' | head -n 14 | cut -c1-200 | sed 's/^/          | /'
  } >> "$LOGS/$CASE_ID.fail"
}
gap() {
  CASE_GAP=$((CASE_GAP + 1))
  printf '      - %s\n' "$1" >> "$LOGS/$CASE_ID.gap"
}
remark() { CASE_NOTES="$CASE_NOTES${CASE_NOTES:+, }$1"; }
has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }
want_has() { has "$1" || fail "${2:-expected to read: $1}"; }
want_not() { if has "$1"; then fail "${2:-did not expect to read: $1}"; fi; }
want_rc() { [ "$RC" = "$1" ] || fail "${2:-expected exit status $1}, got $RC"; }
want_fail_rc() { [ "$RC" != 0 ] || fail "${1:-expected a refusal}, got exit status 0"; }
want_eq() { [ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"; }

is_up() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = true ]; }
gw_health() { docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null || true; }
started_at() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null | cut -c1-19; }
serving_lines() { docker logs "$GW" 2>&1 | grep -c 'cleat-gw: serving' || true; }
vol_facts() { docker volume inspect -f '{{.CreatedAt}} {{json .Labels}}' "$VOL" 2>/dev/null || true; }
relay_starts() { docker exec "$CN" grep -c 'relay started' /tmp/cleat-egress-shim.log 2>/dev/null || true; }
# Something listens on the relay's port inside the box.
relay_answers() { docker exec -u coder "$CN" bash -c 'exec 3<>/dev/tcp/127.0.0.1/3128' >/dev/null 2>&1; }

# Both containers as Docker holds them, one line for the log and four values.
R_GW="" R_GW_EXIT="" R_BOX="" R_BOX_EXIT=""
readings() {                             # <label>
  R_GW="$(docker inspect -f '{{.State.Status}}' "$GW" 2>/dev/null || echo missing)"
  R_GW_EXIT="$(docker inspect -f '{{.State.ExitCode}}' "$GW" 2>/dev/null || true)"
  R_BOX="$(docker inspect -f '{{.State.Status}}' "$CN" 2>/dev/null || echo missing)"
  R_BOX_EXIT="$(docker inspect -f '{{.State.ExitCode}}' "$CN" 2>/dev/null || true)"
  printf -- '--- readings, %s (engine event at %s, back at %s): gateway %s exit=%s health=%s restarts=%s started=%s | box %s exit=%s started=%s | volume %s\n' \
    "$1" "${EVENT_AT:-none}" "${BACK_AT:-not yet}" "$R_GW" "$R_GW_EXIT" "$(gw_health "$GW")" "$(docker inspect -f '{{.RestartCount}}' "$GW" 2>/dev/null || true)" "$(started_at "$GW")" \
    "$R_BOX" "$R_BOX_EXIT" "$(started_at "$CN")" "$(vol_facts)" >> "$CASE_LOG"
}

# The row cleat egress status must print for a state Docker holds. The words
# are those of _egress_status_gateway_row in bin/cleat.
row_for() {                              # <gateway status> <box status>
  case "$1" in
    running)
      if [ "$2" = running ]; then printf '%s' "Gateway healthy"
      else printf '%s' "! Gateway orphaned      running, but its box is not"; fi ;;
    exited|created|dead)
      if [ "$2" = running ]; then printf '%s' "✖ Gateway stopped       exited, "
      else printf '%s' "○ Gateway stopped       its box is stopped too"; fi ;;
    restarting) printf '%s' "Gateway" ;;
    *) printf '%s' "✖ Gateway missing       no gateway container for this box" ;;
  esac
}
# cleat egress status names the state Docker holds now. Docker is read just
# before and just after, because the daemon can start a gateway in between.
# Then either row is accepted. A box that is down never reads as healthy.
state_check() {                          # <label>
  local g1 b1 g2 b2 w1 w2
  readings "before status, $1"; g1="$R_GW"; b1="$R_BOX"
  xcl egress status
  readings "after status, $1"; g2="$R_GW"; b2="$R_BOX"
  w1="$(row_for "$g1" "$b1")"; w2="$(row_for "$g2" "$b2")"
  if [ "$b1" != running ] && [ "$b2" != running ]; then
    want_not "Gateway healthy" "$1: status reads Gateway healthy while the box is down"
  fi
  if ! has "$w1" && ! has "$w2"; then
    fail "$1: status does not name the state Docker holds (gateway $g2, box $b2). Expected: $w2"
  fi
}

# What the box sees: 200 from a listed host, the 403 and its body from another.
box_code() { docker exec -u coder "$CN" curl -sS -o /dev/null -w '%{http_code}' --max-time 20 -x http://127.0.0.1:3128 "https://$1/" 2>/dev/null; }
box_connect() { docker exec -u coder "$CN" bash -c "printf 'CONNECT $1:443 HTTP/1.1\r\nHost: $1:443\r\n\r\n' | socat -t 5 - TCP:127.0.0.1:3128"; }
want_reach() {                           # <label>
  local code
  code="$(box_code example.com)"
  if [ "$code" != 200 ]; then sleep 3; code="$(box_code example.com)"; fi
  printf -- '--- %s: example.com answers %s through the proxy\n' "$1" "$code" >> "$CASE_LOG"
  [ "$code" = 200 ] || { OUT="http code $code"; fail "$1: a listed host does not answer 200 through the proxy"; }
  x "$1: CONNECT example.org:443" box_connect example.org
  # The six lines of the manual step's p40_403, head and body.
  want_has "HTTP/1.1 403 cleat egress: example.org is not on the allowlist" "$1: an unlisted host is not refused with the 403 line"
  want_has "X-Cleat-Reason: policy" "$1: the refusal does not carry X-Cleat-Reason: policy"
  want_has "cleat egress: example.org is not on the allowlist." "$1: the refusal body does not open with its first sentence"
  want_has "This is a Cleat policy decision, not a network outage and not an" "$1: the refusal body does not say it is no outage"
  want_has "authentication failure." "$1: the refusal body does not say it is no authentication failure"
  want_has "Ask the user to run: cleat egress allow example.org" "$1: the refusal body does not name the fix"
}

# ── The session: the CLI under a real terminal, held in the background ───────
claude_count() { docker top "$CN" -eo pid,args 2>/dev/null | awk '$2 == "claude" || $2 ~ /\/claude$/ { n++ } END { print n + 0 }'; }
S_RAW=""
# Seconds a resumed session must outlive the moment its Claude Code is counted.
SESSION_HOLD="${CLEAT_E2E_SESSION_HOLD:-5}"
# SESSION_PATH, when set, is the PATH of the session alone: a case puts a
# docker of its own in front of cleat there and nowhere else.
SESSION_PATH=""
session_open() {                         # <tag> [cleat args...] : rc 0 once a new claude runs in the box
  local tag="$1" before i=0 hold
  shift
  S_RAW="$LOGS/$CASE_ID.$tag.raw"
  rm -f "$S_RAW" "$S_RAW.status" "$S_RAW.keys"
  before="$(claude_count)"
  ( cd "$PROJ" && PATH="${SESSION_PATH:-$PATH}" exec python3 "$PTYHOLD" --out "$S_RAW" --in "$S_RAW.keys" --max 1200 -- "$CLEAT_COPY" "$@" ) >/dev/null 2>&1 &
  SESSION_PID=$!
  printf -- '--- session %s opened: cleat %s (terminal bytes in %s)\n' "$tag" "$*" "$S_RAW" >> "$CASE_LOG"
  while [ "$i" -lt 90 ]; do
    [ -f "$S_RAW.status" ] && return 1
    if engine_is_up && [ "$(claude_count)" -gt "$before" ]; then
      # A resume that opened means one that stays open. A Claude Code that
      # ends at once (no conversation to continue, a transcript it would not
      # read) is counted by luck or not at all: G04 won that race on a runner
      # and G07 lost it. So a resume must still run a few seconds later. A
      # plain launch is not held: the five seconds moved the freeze of G08
      # and its bite relay-dead-after-thaw no longer bit (2026-11-30).
      hold=0
      case " $* " in *" resume "*) hold="$SESSION_HOLD" ;; esac
      i=0
      while [ "$i" -lt "$hold" ]; do
        sleep 1
        if [ -f "$S_RAW.status" ]; then
          printf -- '--- session %s ended %s s after Claude Code was counted in the box (status: %s)\n' \
            "$tag" "$((i + 1))" "$(cat "$S_RAW.status" 2>/dev/null)" >> "$CASE_LOG"
          return 1
        fi
        i=$((i + 1))
      done
      return 0
    fi
    sleep 1
    i=$((i + 1))
  done
  return 1
}
session_ended() { [ -f "$S_RAW.status" ]; }
session_wait_end() {                     # <secs>
  local i=0
  while [ "$i" -lt "$1" ]; do
    session_ended && { wait "$SESSION_PID" 2>/dev/null; SESSION_PID=""; return 0; }
    sleep 1
    i=$((i + 1))
  done
  return 1
}
# What of docker and of the engine's own programs runs on this host, into the
# case log: what a session that will not end is waiting on.
host_procs() {                           # <label>
  { printf -- '--- %s: the processes of docker and Docker Desktop on this host\n' "$1"
    # shellcheck disable=SC2009
    ps -axo pid=,ppid=,stat=,etime=,command= 2>/dev/null | grep -i -e docker -e virtualization -e cleat | grep -v -e 'grep -i' | cut -c1-220
  } >> "$CASE_LOG"
}
# True when the driver says so in a line of its describe.
driver_says() {                          # <pattern of grep>
  local d
  d="$("$DRIVER" describe 2>/dev/null)"
  grep -q "$1" <<EOF
$d
EOF
}
# What the terminal showed, colour stripped, into OUT and the case log.
session_text() {                         # <label>
  OUT="$(strip_ansi < "$S_RAW" 2>/dev/null | grep -v '^[[:space:]]*$')"
  { printf -- '--- %s: the terminal, last 25 lines (status: %s)\n' "$1" "$(cat "$S_RAW.status" 2>/dev/null || echo still open)"
    printf '%s\n' "$OUT" | tail -n 25 | cut -c1-200; } >> "$CASE_LOG"
}
# The launch region: what cleat printed before Claude Code drew its first screen.
launch_text() {                          # <label>
  session_text "$1"
  OUT="$(printf '%s\n' "$OUT" | awk '{ print } /Egress: /{ seen = 1 } seen && /───|Claude Code|Welcome/ { exit }' | head -n 60)"
}
# The session's end holds no line that blames memory, the policy or the shell.
want_clean_end() {                       # <label>
  want_not "Out of memory. The box hit its memory ceiling" "$1: the session end says Out of memory, though the box met no memory ceiling"
  want_not "denied by egress policy this session" "$1: the session end carries an egress report, with the daemon gone"
  want_not "Shim not listening" "$1: the session end says Shim not listening, with the daemon gone"
  want_not "unbound variable" "$1: the session ended on a shell error"
  want_not "syntax error" "$1: the session ended on a shell error"
}

# A request a second from inside the box, the way the manual run's probe loop
# does it once a minute. The box's own clock stamps each line.
# One probe loop at a time: a loop an earlier case left would double the
# requests a third party is sent and write into this case's log.
probe_stop() {
  docker exec -u 0 "$CN" sh -c 'for d in /proc/[0-9]*; do
    if tr "\0" " " 2>/dev/null < "$d/cmdline" | grep -q "[e]gress-probe.log"; then kill -KILL "${d#/proc/}" 2>/dev/null; fi
  done; exit 0' >/dev/null 2>&1
}
probe_start() {
  probe_stop
  docker exec "$CN" sh -c ': > /tmp/egress-probe.log; chmod 666 /tmp/egress-probe.log' 2>/dev/null
  docker exec -d -u coder "$CN" bash -c 'while :; do printf "%s %s\n" "$(date -u +%s)" "$(curl -s -o /dev/null -w %{http_code} --max-time 8 -x http://127.0.0.1:3128 https://example.com/)" >> /tmp/egress-probe.log; sleep 1; done'
}
probe_log() { docker exec "$CN" cat /tmp/egress-probe.log 2>/dev/null; }
# The probe asks a host on the public internet, because the gateway refuses
# every private address and so no container of the run can stand in for it.
# When a request failed where none should, the gateway's own record of those
# seconds goes into the case log: an allow row means it took the request, a
# denial row code=upstream means it could not reach the host and neither row
# means the request never arrived. The verdict stays a failure either way.
probe_evidence() {
  local held="$OUT" held_rc="$RC"
  { printf -- '--- the gateway, its last 80 lines (one allow row per request it took)\n'
    docker logs --tail 80 "$GW" 2>&1 | cut -c1-200; } >> "$CASE_LOG"
  xcl egress log
  OUT="$held"; RC="$held_rc"
}
box_epoch() { docker exec "$CN" date -u +%s 2>/dev/null; }

# ── The states a case starts from ────────────────────────────────────────────
# caged       the engine up, the box up, its gateway healthy, the base policy
# down-clean  the engine stopped the way a quit stops it, the cage was up
# back-clean  started again after that, no cleat command has run since
# back-crash  started again after its machine died, no cleat command since
PHASE="unknown"
EVENT_AT=""
BACK_AT=""
V_BEFORE=""
SERVING_BEFORE=""

policy_base() {
  cmp -s "$ROOT/base-config" "$CFG" 2>/dev/null && [ ! -e "$CFG_DIR/egress-boxes/$CN" ] && return 0
  cp "$ROOT/base-config" "$CFG" || return 1
  rm -f "$CFG_DIR/egress-boxes/$CN" "$CFG_DIR/egress-boxes/$CN.session"
  if is_up "$CN"; then xcl egress reload; fi
  return 0
}
to_caged() {
  local i=0
  session_kill
  if ! engine_is_up; then eng start || return 1; fi
  if [ "$PHASE" != caged ] || ! is_up "$CN" || [ "$(gw_health "$GW")" != healthy ]; then
    is_up "$CN" || xcl start
    while [ "$(gw_health "$GW")" != healthy ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
    [ "$(gw_health "$GW")" = healthy ] || xcl egress restart
  fi
  policy_base
  if ! is_up "$CN" || [ "$(gw_health "$GW")" != healthy ]; then return 1; fi
  # A relay an earlier case lost is brought back the way status names, so a
  # case never fails for what the one before it did.
  relay_answers || xcl egress restart --shim
  V_BEFORE="$(vol_facts)"
  SERVING_BEFORE="$(serving_lines)"
  PHASE=caged
}
to_down_clean() {
  [ "$PHASE" = down-clean ] && return 0
  if [ "$PHASE" != back-clean ]; then to_caged || return 1; fi
  EVENT_AT="$(engine_now)"
  eng stop || return 1
  PHASE=down-clean
}
to_back_clean() {
  [ "$PHASE" = back-clean ] && return 0
  to_down_clean || return 1
  eng start || return 1
  BACK_AT="$(engine_now)"
  PHASE=back-clean
}
to_back_crash() {
  [ "$PHASE" = back-crash ] && return 0
  to_caged || return 1
  EVENT_AT="$(engine_now)"
  eng crash || return 1
  eng start || return 1
  BACK_AT="$(engine_now)"
  PHASE=back-crash
}

# ── The conversation a resume opens ──────────────────────────────────────────
# cleat resume names the newest conversation of the box's session directory
# (_resume_pick_session in bin/cleat: a <uuid>.jsonl, not a side chain, with a
# parentUuid) and starts claude --resume <uuid>. With none it passes
# --continue and Claude Code says "No conversation found to continue" and ends
# at once. Until the Bypass Permissions answer was kept in the box's settings
# that session stayed open on the question, so the resumes of G04, G07 and
# G09 passed with no conversation at all. One is seeded here, in the
# directory cleat itself derives (_sessions_key_dir), in the shape Claude
# Code writes: a user turn and the answer to it.
SEED_ID="0e2e5eed-c0de-4a11-8e55-000000000001"
seed_conversation() {
  local dir now
  dir="$(cd "$PROJ" && bash -c 'source "$1" >/dev/null 2>&1; _sessions_key_dir "$(resolve_project "")" main' _ "$ROOT/cli/bin/cleat-source.sh" 2>/dev/null)"
  case "$dir" in "$SBX_HOME"/.claude/projects/?*) ;; *) return 1 ;; esac
  mkdir -p "$dir" || return 1
  now="$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"
  {
    printf '{"parentUuid":null,"isSidechain":false,"userType":"external","cwd":"/workspace","sessionId":"%s","version":"2.1.0","gitBranch":"","type":"user","message":{"role":"user","content":"Say hello."},"uuid":"0e2e5eed-c0de-4a11-8e55-0000000000a1","timestamp":"%s"}\n' "$SEED_ID" "$now"
    printf '{"parentUuid":"0e2e5eed-c0de-4a11-8e55-0000000000a1","isSidechain":false,"userType":"external","cwd":"/workspace","sessionId":"%s","version":"2.1.0","gitBranch":"","type":"assistant","message":{"id":"msg_e2e_seed","type":"message","role":"assistant","model":"<synthetic>","content":[{"type":"text","text":"Hello."}],"stop_reason":"end_turn","stop_sequence":null,"usage":{"input_tokens":0,"output_tokens":0}},"uuid":"0e2e5eed-c0de-4a11-8e55-0000000000a2","timestamp":"%s"}\n' "$SEED_ID" "$now"
  } > "$dir/$SEED_ID.jsonl" || return 1
  printf -- '--- seeded conversation %s in %s\n' "$SEED_ID" "$dir" >> "$LOGS/setup.log"
}

# ── Setup ────────────────────────────────────────────────────────────────────
# The release news of the CLI under test, counted as seen three times. Its
# first showing at a terminal holds the launch for a key and no case types one.
seed_news_seen() {                       # <the cleat whose news is counted>
  local id
  id="$(sed -n 's/^RELEASE_HIGHLIGHT_NEWS_ID="\(.*\)"$/\1/p' "$1")"
  [ -n "$id" ] || return 0
  mkdir -p "$XDG_CONFIG_HOME/cleat/state" \
    && printf '%s 3\n' "$id" > "$XDG_CONFIG_HOME/cleat/state/last_seen_version"
}

setup() {
  local t0=$SECONDS line v
  engine_is_up || "$DRIVER" start >/dev/null 2>&1 || die "the engine is down and the driver could not start it"
  v=""
  [ ! -f "$NAMES_FILE" ] || v="$(tr '\n' ' ' < "$NAMES_FILE")"
  engine_guard "before anything is made" "$v"
  if [ "$OPT_CHECK" = 1 ]; then
    say "ok: $OWNED_MARK is there, the engine answers and holds no container that is not this script's"
    TORN_DOWN=1
    rmdir "$LOGS" 2>/dev/null
    exit 0
  fi
  say "cleat egress, the engine going away"
  say "  driver           $DRIVER"
  "$DRIVER" describe 2>/dev/null | sed 's/^/    /'
  say "  sandbox          $ROOT"
  say "  logs:            $LOGS"
  say ""
  # The cage, made by the neighbour and kept. Whatever an earlier run of this
  # script left under the root is removed first, by the same exact names.
  harness --teardown > "$LOGS/setup-teardown.out" 2>&1 || true
  SETUP_DONE=1
  if ! harness --keep --only E01 > "$LOGS/setup-harness.out" 2>&1; then
    printf '%-5s %-5s %-76s %3ss\n' "FAIL" "setup" "egress-real.sh could not make the caged box" "$((SECONDS - t0))"
    tail -n 25 "$LOGS/setup-harness.out" | sed 's/^/          | /'
    return 1
  fi
  line="$(grep '^Kept for debugging: ' "$LOGS/setup-harness.out" | tail -n 1)"
  # shellcheck disable=SC2086
  set -- ${line#Kept for debugging: }
  CN="${1:-}"; GW="${2:-}"
  case "$CN" in cleat-e2ecage-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) die "the neighbour named a box this script will not act on: '$CN'" ;; esac
  case "$GW" in cleat-gw-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) die "the neighbour named a gateway this script will not act on: '$GW'" ;; esac
  VOL="$GW-sock"
  printf '%s\n%s\n' "$CN" "$GW" > "$NAMES_FILE" || die "cannot write $NAMES_FILE"
  if [ ! -x "$CLEAT_COPY" ] || [ ! -d "$PROJ" ] || [ ! -f "$ROOT/base-config" ]; then
    die "the neighbour's sandbox is not where this script expects it under $ROOT"
  fi
  # The sandbox the neighbour made, entered the way it enters it.
  for v in $(env | sed -n 's/^\(CLEAT_[A-Za-z0-9_]*\)=.*/\1/p'); do
    case "$v" in CLEAT_E2E_*) ;; *) unset "$v" ;; esac
  done
  export HOME="$SBX_HOME" TMPDIR="$SBX/tmp" XDG_CONFIG_HOME="$SBX_HOME/.config"
  export CLEAT_NO_IDLE_SWEEP=1 CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1
  export CLEAT_NO_AUTOSTART=1 CLEAT_NO_INSTALL_CHECK=1 CLEAT_NO_DOCKER_GATE=1 CLEAT_NO_DISK_GATE=1
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  export TERM=xterm-256color
  unset COLORTERM XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME
  seed_news_seen "$CLEAT_COPY" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"
  export PATH="$SBX/bin:$PATH"
  PHASE=caged
  seed_conversation || die "could not seed the conversation a resume opens under $SBX_HOME/.claude/projects"
  # What no line of this tree pins: the engine and the Claude Code in the box.
  # A run that turns red after one of them moved says so here.
  v="$(bounded 20 docker version --format '{{.Server.Version}} on {{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null)"
  say "  engine           ${v:-unknown}"
  v="$(bounded 30 docker exec -u coder -e HOME=/home/coder "$CN" /home/coder/.local/bin/claude --version 2>/dev/null | head -n 1)"
  say "  Claude Code      ${v:-unknown} (in the box image)"
  printf '%-5s %-5s %-76s %3ss\n' "ok" "setup" "box $CN and gateway $GW made by egress-real.sh" "$((SECONDS - t0))"
}

# ── Cases ────────────────────────────────────────────────────────────────────
# Steps 3.1a and 3.1b, item 6 "terminal one".
c_G01() {
  to_caged || { fail "the cage could not be brought up"; return 0; }
  session_open t1 || { session_text "the session that did not open"; fail "no session opened in the box"; return 0; }
  EVENT_AT="$(engine_now)"
  eng stop || { fail "the driver could not stop the engine"; return 0; }
  PHASE=down-clean
  if ! session_wait_end 60; then
    session_text "a minute after the quit"
    host_procs "a minute after the quit"
    fail "the session did not end by itself within a minute of the quit"
    session_kill
    return 0
  fi
  session_text "after the quit"
  want_clean_end "after a quit"
  if ! has "Claude exited with code" && ! has "Session ended"; then
    fail "the session ended with neither an exit line nor Session ended"
  fi
  remark "cleat: $(cat "$S_RAW.status"), last line: $(printf '%s\n' "$OUT" | tail -n 1 | sed 's/^ *//' | cut -c1-60)"
}

# Step 3.1-down, item 6 "Docker down".
c_G02() {
  local v
  to_down_clean || { fail "the engine could not be stopped"; return 0; }
  xcl
  want_fail_rc "cleat with Docker down should exit non-zero"
  want_has "Docker isn't running." "cleat does not say Docker isn't running"
  want_not "Egress refused" "cleat says Egress refused while Docker is down"
  xcl egress status
  want_rc 0 "cleat egress status with Docker down"
  want_has "○ Docker is not running, so the gateway cannot be asked." "egress status does not say Docker is not running"
  want_not "refused" "egress status says refused while Docker is down"
  want_not "Gateway " "egress status names a gateway state it cannot know"
  for v in "egress log" "egress test example.com" "egress reload" "egress restart" "resume" "start" "shell"; do
    # shellcheck disable=SC2086
    xcl $v
    want_fail_rc "cleat $v with Docker down should exit non-zero"
    if ! has "Docker is not running" && ! has "Docker isn't running"; then fail "cleat $v does not say Docker is not running"; fi
    want_not "refused" "cleat $v says refused while Docker is down"
  done
  xcl status
  want_has "Docker isn't running" "cleat status does not say Docker isn't running"
  want_not "refused" "cleat status says refused while Docker is down"
  xcl egress deny example.com
  want_rc 0 "cleat egress deny with Docker down"
  want_has "Saved to" "the deny was not saved"
  want_has "Docker did not answer, so no running box was given the change" "the save does not say no running box was given the change"
  cp "$ROOT/base-config" "$CFG"
}

# Step 3.1c, the clean case. Item 6 "Docker back".
c_G03() {
  to_back_clean || { fail "the engine could not be stopped and started"; return 0; }
  readings "after the reopen, before any cleat command"
  [ "$R_BOX" = running ] && fail "the box runs again after the reopen, though nothing started it"
  [ "$R_BOX_EXIT" = 255 ] && remark "box exit 255, the unclean shape"
  state_check "after a quit and reopen"
  # An engine whose quit ends its machine before its containers leaves the
  # other shape: the daemon starts the gateway again alone. state_check has
  # judged that row. The lines for the clean shape are asked only of it.
  if [ "$R_GW" != running ]; then
    want_has "○ Gateway stopped       its box is stopped too" "status does not say Gateway stopped with its box stopped too"
    want_eq "$(serving_lines)" "$SERVING_BEFORE" "the gateway's serving lines, one per start, though nothing started it since the quit"
  else
    remark "the daemon started the gateway again alone"
  fi
  want_has "cleat start" "status does not name cleat start as the fix"
  xcl status
  want_has "Egress:" "cleat status has no Egress row"
  want_not "Gateway healthy" "cleat status reads healthy while the box is down"
  xcl ps
  want_not "cleat-gw-" "cleat ps lists a gateway as a box"
  want_eq "$(vol_facts)" "$V_BEFORE" "the socket volume's CreatedAt and labels moved across the quit (W6)"
  remark "gateway $R_GW exit $R_GW_EXIT, box $R_BOX exit $R_BOX_EXIT"
}

# Step 3.1d and item 6 "the resume", with a deny saved while Docker was down.
c_G04() {
  local gs cs code kept=""
  to_down_clean || { fail "the engine could not be stopped"; return 0; }
  xcl egress deny example.com
  want_has "Docker did not answer, so no running box was given the change" "the deny saved while down does not say so"
  eng start || { fail "the driver could not start the engine"; return 0; }
  BACK_AT="$(engine_now)"
  PHASE=unknown
  # The two shapes of G03. An engine whose quit ends its machine before its
  # containers starts the gateway again alone, before any resume. That one
  # the resume has to keep, as G07 asks after a crash.
  readings "after the reopen, before the resume"
  [ "$R_GW" = running ] && kept="$(started_at "$GW")"
  if ! session_open t1 resume; then
    session_text "the resume that did not open"
    fail "cleat resume opened no session in the box"
    return 0
  fi
  PHASE=caged
  launch_text "the resume after a quit"
  want_has "Session resumed" "the resume after a quit does not say Session resumed"
  want_has "Egress:     strict" "the resume summary has no Egress row"
  want_not "Shim not listening" "the resume says Shim not listening"
  want_not "Egress refused" "the resume says Egress refused"
  gs="$(started_at "$GW")"; cs="$(started_at "$CN")"
  printf -- '--- order: reopen %s, gateway started %s, box started %s\n' "$BACK_AT" "$gs" "$cs" >> "$CASE_LOG"
  OUT="reopen $BACK_AT, gateway $gs (before the resume: ${kept:-not running}), box $cs"
  if [ -z "$gs" ] || [ "$gs" \> "$cs" ]; then fail "the gateway did not start before the box"; fi
  if [ -n "$kept" ]; then
    [ "$gs" = "$kept" ] || fail "the resume replaced the gateway the daemon had started again"
    remark "the daemon started the gateway again alone and the resume kept it"
  else
    [ ! "$gs" \< "$BACK_AT" ] || fail "the resume did not start the gateway again after the reopen"
  fi
  x "gw-admin path_ok" docker exec "$GW" /usr/local/bin/gw-admin path_ok
  want_has "true" "path_ok is not true after the resume"
  code="$(box_code example.com)"
  OUT="http code $code"
  [ "$code" = 000 ] || fail "example.com was denied while Docker was down and still answers $code after the resume"
  code="$(box_code github.com)"
  OUT="http code $code"
  case "$code" in 200|301|302) ;; *) fail "github.com, still listed, answers $code after the resume" ;; esac
  xcl egress allow example.com
  want_rc 0 "cleat egress allow example.com after the resume"
  want_reach "after the resume"
  session_kill
}

# Step 3.1e. Whether cleat can start the engine itself is the driver's to say.
c_G05() {
  local pass="$ROOT/open-docker" lpath="$PATH"
  to_down_clean || { fail "the engine could not be stopped"; return 0; }
  S_RAW="$LOGS/$CASE_ID.t1.raw"
  rm -f "$S_RAW" "$S_RAW.status"
  if driver_says '^autostart: *yes'; then
    # The PATH of the cases begins with an open that does nothing and ends
    # with 1, so that no case opens a browser. Under it cleat said "Could not
    # launch Docker Desktop" on the first run that got this far. The one call
    # cleat makes to start the engine goes to the user's own open. Any other
    # is refused as before.
    # An application takes the environment of whoever opens it. Opened under
    # the HOME of the cases, Docker Desktop came up as a new install of its
    # own with no box and no image in it, cleat went on to pull one and the
    # user's engine never came back. On a person's Mac cleat runs under the
    # person's home, so the call goes out under the user's own here too.
    rm -rf "$pass"
    mkdir -p "$pass" || { fail "cannot create $pass"; return 0; }
    cat > "$pass/open" <<'SH'
#!/bin/sh
[ "$*" = "-g -a Docker" ] || exit 1
[ -n "${CLEAT_E2E_USER_HOME:-}" ] || exit 1
HOME="$CLEAT_E2E_USER_HOME"
PATH="$CLEAT_E2E_USER_PATH"
export HOME PATH
unset TMPDIR XDG_CONFIG_HOME
exec open "$@"
SH
    chmod 0755 "$pass/open"
    lpath="$pass:$PATH"
  fi
  ( cd "$PROJ" && unset CLEAT_NO_AUTOSTART && PATH="$lpath" exec python3 "$PTYHOLD" --out "$S_RAW" --max 240 -- "$CLEAT_COPY" resume ) >/dev/null 2>&1 &
  SESSION_PID=$!
  if driver_says '^autostart: *yes'; then
    # An engine cleat can start: it says so, waits and opens the session.
    local i=0
    while [ "$i" -lt 200 ] && ! session_ended && ! { engine_is_up && [ "$(claude_count)" -gt 0 ]; }; do sleep 1; i=$((i + 1)); done
    session_text "cleat resume with Docker down, autostart allowed"
    want_has "Docker isn't running. Starting" "cleat does not say it starts Docker"
    want_has "Docker ready" "cleat does not say Docker is ready"
    want_not "Shim not listening" "the autostarted resume says Shim not listening"
    want_not "Egress refused" "the autostarted resume says Egress refused"
    if ! engine_is_up; then
      host_procs "after cleat said it would start Docker"
      fail "the engine is still down after cleat said it would start it"
    fi
    PHASE=unknown
    session_kill
    rm -rf "$pass"
  else
    # An engine that is root's to start: cleat names the command and stops.
    session_wait_end 60 || { session_text "a minute in"; fail "cleat resume with Docker down did not end within a minute"; session_kill; return 0; }
    session_text "cleat resume with Docker down, autostart allowed"
    want_has "Docker isn't running." "cleat does not say Docker isn't running"
    want_has "Start it with:" "cleat does not name the command that starts Docker"
    want_not "Egress refused" "cleat says Egress refused while Docker is down"
    want_not "unbound variable" "cleat ended on a shell error"
    case "$(cat "$S_RAW.status" 2>/dev/null)" in "exit 0") fail "cleat resume with Docker down exited 0" ;; esac
    engine_is_up && fail "the engine is up, though this driver says cleat cannot start it"
    remark "this engine is not cleat's to start: the hint path"
  fi
}

# Step 3.2, first half: the machine dies, the reads before any cleat command.
c_G06() {
  local i=0 seen_healthy=0
  to_caged || { fail "the cage could not be brought up"; return 0; }
  session_open t1 || { session_text "the session that did not open"; fail "no session opened in the box"; return 0; }
  EVENT_AT="$(engine_now)"
  eng crash || { fail "the driver could not crash the engine"; return 0; }
  PHASE=unknown
  if session_wait_end 60; then
    session_text "after the machine died"
    want_clean_end "after the machine died"
    remark "cleat: $(cat "$S_RAW.status"), last line: $(printf '%s\n' "$OUT" | tail -n 1 | sed 's/^ *//' | cut -c1-60)"
  else
    session_text "a minute after the machine died"
    # O1 of the first macOS runner: the session stayed open on its launch
    # summary. What it showed and what of docker still ran then, for the
    # next run to read (the workflow prints this block).
    { printf -- '--- a minute after the machine died: the terminal, last 40 lines\n'
      printf '%s\n' "$OUT" | tail -n 40 | cut -c1-200
      printf -- '--- a minute after the machine died: the processes of docker and Docker Desktop on this host\n'
      ps -axo pid=,ppid=,stat=,etime=,command= 2>/dev/null | grep -i -e docker -e virtualization -e cleat | grep -v -e 'grep -i' | cut -c1-220
    } >> "$CASE_LOG"
    # Docker Desktop stays up when its machine dies, behind an error dialog
    # of its own, and holds the session's connection. On a real Mac the
    # session stayed open until Docker Desktop was quit (the sitting of
    # 2026-12-01). Its driver says so. An engine that goes away whole ends
    # the session and a driver of such an engine says nothing of the kind.
    if driver_says '^crash leaves a session: *open'; then
      remark "the session stayed open after the machine died, as this driver says its engine leaves it"
    else
      fail "the session did not end by itself within a minute of the machine dying"
    fi
    session_kill
  fi
  eng start || { fail "the driver could not start the engine"; return 0; }
  BACK_AT="$(engine_now)"
  PHASE=back-crash
  readings "after the restart, before any cleat command"
  [ "$R_BOX" = running ] && fail "the box runs again after the machine died, though nothing started it"
  [ "$R_BOX_EXIT" = 255 ] || remark "box exit $R_BOX_EXIT, not the 255 the manual step expects"
  # The daemon brings the gateway back alone and its health goes from starting
  # to healthy while the box stays down. Status is read through that change.
  while [ "$i" -lt 12 ]; do
    state_check "after the machine died, read $((i + 1))"
    [ "$(gw_health "$GW")" = healthy ] && seen_healthy=$((seen_healthy + 1))
    [ "$seen_healthy" -ge 2 ] && break
    sleep 4
    i=$((i + 1))
  done
  if [ "$R_GW" = running ]; then
    want_has "! Gateway orphaned      running, but its box is not" "status does not say Gateway orphaned"
    [ "$seen_healthy" -ge 1 ] || remark "the gateway never read healthy in Docker within 48 s"
  else
    remark "the daemon did not bring the gateway back (gateway $R_GW)"
  fi
  want_has "cleat start" "status does not name cleat start as the fix"
  xcl ps
  want_not "cleat-gw-" "cleat ps lists a gateway as a box"
  if [ "$R_BOX_EXIT" = 255 ]; then
    want_has "Docker restarted; resume with: cleat resume" "cleat ps does not explain the 255 exit"
  fi
  want_eq "$(vol_facts)" "$V_BEFORE" "the socket volume's CreatedAt and labels moved across the crash (W6)"
}

# Step 3.2, second half, with the W5 note: the resume beside the gateway the
# daemon started again.
c_G07() {
  local kept="" gs cs
  to_back_crash || { fail "the engine could not be crashed and started"; return 0; }
  readings "before the resume"
  [ "$R_GW" = running ] && kept="$(docker inspect -f '{{.State.StartedAt}}' "$GW" 2>/dev/null)"
  PHASE=unknown
  if ! session_open t1 resume; then
    session_text "the resume that did not open"
    fail "cleat resume opened no session in the box"
    return 0
  fi
  PHASE=caged
  launch_text "the resume after the machine died"
  want_has "Session resumed" "the resume after the machine died does not say Session resumed"
  want_has "Egress:     strict" "the resume summary has no Egress row"
  want_not "Shim not listening" "the resume beside the daemon's gateway says Shim not listening (W5)"
  want_not "Egress refused" "the resume says Egress refused"
  gs="$(docker inspect -f '{{.State.StartedAt}}' "$GW" 2>/dev/null)"; cs="$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)"
  OUT="gateway $gs (before the resume: ${kept:-not running}), box $cs"
  printf -- '--- order: %s\n' "$OUT" >> "$CASE_LOG"
  if [ -n "$kept" ]; then
    [ "$gs" = "$kept" ] || fail "the resume replaced the gateway the daemon had started again"
  else
    remark "no gateway was running before the resume, so none could be kept"
  fi
  if [ -z "$gs" ] || [ ! "$gs" \< "$cs" ]; then fail "the gateway did not start before the box"; fi
  x "gw-admin path_ok" docker exec "$GW" /usr/local/bin/gw-admin path_ok
  want_has "true" "path_ok is not true after the resume"
  want_reach "after the resume"
  xcl egress status
  want_has "● Gateway healthy" "status does not read Gateway healthy after the resume"
  session_kill
}

# Item 7 and step 3.3: a sleep. The driver freezes everything of the engine.
c_G08() {
  local wake now first="" late=0 gap=0 size0 size1 i=0 line age
  to_caged || { fail "the cage could not be brought up"; return 0; }
  session_open t1 || { session_text "the session that did not open"; fail "no session opened in the box"; return 0; }
  probe_start
  sleep 6
  eng freeze "$FREEZE_SECS" || { fail "the driver could not freeze the engine"; return 0; }
  wake="$(box_epoch)"
  # Status, read until the relay is heard again. The manual line: within a
  # minute. A beat from before the freeze still reads as listening for ninety
  # seconds, so the row counts only once its age is no longer than the time
  # since the thaw.
  while [ "$i" -lt 14 ]; do
    xcl egress status
    now="$(box_epoch)"
    if has "● Shim listening" && has "● Gateway healthy"; then
      age="$(printf '%s\n' "$OUT" | sed -n 's/^.*Shim listening.*last seen \([0-9][0-9]*\)s ago.*$/\1/p' | head -n 1)"
      if [ -n "$age" ] && [ "$age" -le $((now - wake + 1)) ]; then first=$((now - wake)); break; fi
    fi
    sleep 5
    i=$((i + 1))
  done
  if [ -z "$first" ]; then
    fail "status did not read Gateway healthy and Shim listening, from a beat after the thaw, within 70 s"
  else
    [ "$first" -le 60 ] || fail "status read listening only $first s after the thaw"
    remark "listening $first s after a $FREEZE_SECS s freeze"
  fi
  # The session is still the same open session and still takes a key.
  if session_ended; then
    session_text "after the thaw"
    fail "the session ended across the freeze"
  else
    size0="$(wc -c < "$S_RAW" | tr -d ' ')"
    printf '\033[B' > "$S_RAW.keys"
    sleep 3
    size1="$(wc -c < "$S_RAW" | tr -d ' ')"
    OUT="terminal bytes before the key $size0, after $size1"
    printf -- '--- a key after the thaw: %s\n' "$OUT" >> "$CASE_LOG"
    [ "$size1" -gt "$size0" ] || fail "the session drew nothing when a key was pressed after the thaw"
  fi
  sleep 8
  # The probe log: a hole for the freeze, requests again after it and no
  # failed request later than a minute after the wake.
  OUT="$(probe_log)"
  printf -- '--- the probe log (%s lines), wake at %s\n%s\n' "$(printf '%s\n' "$OUT" | grep -c .)" "$wake" "$(printf '%s\n' "$OUT" | tail -n 30)" >> "$CASE_LOG"
  gap="$(printf '%s\n' "$OUT" | awk 'NF == 2 { if (p && $1 - p > g) g = $1 - p; p = $1 } END { print g + 0 }')"
  [ "$gap" -ge $((FREEZE_SECS - 10)) ] || fail "the probe log has no hole for the freeze (largest gap $gap s), so the box was not frozen"
  line="$(printf '%s\n' "$OUT" | awk -v w="$wake" 'NF == 2 && $1 >= w && $2 == 200 { n++ } END { print n + 0 }')"
  [ "$line" -ge 1 ] || fail "no request answered 200 after the thaw"
  late="$(printf '%s\n' "$OUT" | awk -v w="$wake" 'NF == 2 && $1 > w + 60 && $2 != 200 { n++ } END { print n + 0 }')"
  if [ "$late" != 0 ]; then
    fail "$late requests failed later than a minute after the thaw (the gateway's record of those seconds is in the case log)"
    probe_evidence
  fi
  probe_stop
  want_reach "after the thaw"
  session_kill
}

# Steps 3.4ev, 3.4lid, 3.4am and 3.4dd, with the hours taken out: what a night
# does to the cage that does not need the hours themselves.
c_G09() {
  local evening_vol evening_relay n=0 f0 f1 windows="" bad total morning_relay
  to_caged || { fail "the cage could not be brought up"; return 0; }
  session_open t1 || { session_text "the session that did not open"; fail "no session opened in the box"; return 0; }
  evening_vol="$(vol_facts)"; evening_relay="$(relay_starts)"
  probe_start
  # Thirty seconds awake between the freezes, so most of the night lies
  # outside every window and a request lost there is seen.
  while [ "$n" -lt 3 ]; do
    sleep 30
    f0="$(box_epoch)"
    eng freeze 25 || { fail "the driver could not freeze the engine"; return 0; }
    f1="$(box_epoch)"
    windows="$windows $f0:$((f1 + 10))"
    n=$((n + 1))
  done
  sleep 30
  xcl egress status
  want_has "● Gateway healthy" "the morning status does not read Gateway healthy"
  want_has "● Shim listening" "the morning status does not read Shim listening"
  x "gw-admin path_ok" docker exec "$GW" /usr/local/bin/gw-admin path_ok
  want_has "true" "path_ok is not true in the morning"
  session_ended && { session_text "the morning"; fail "the session ended during the night"; }
  morning_relay="$(relay_starts)"
  # Every request that failed sits inside a window the test opened: a freeze,
  # the nine seconds before it (a request is stamped when it starts and gives
  # up after eight) and the ten seconds after its thaw. Measured, a request
  # answers in the second of the thaw. The manual line: no minute without
  # egress that status did not name.
  OUT="$(probe_log)"
  total="$(printf '%s\n' "$OUT" | grep -c .)"
  bad="$(printf '%s\n' "$OUT" | awk -v ws="$windows" 'BEGIN { k = split(ws, w, " ") }
    NF == 2 && $2 != 200 { ok = 0; for (i = 1; i <= k; i++) { split(w[i], r, ":"); if ($1 >= r[1] - 9 && $1 <= r[2]) ok = 1 } if (!ok) print $1 ":" $2 }' | tr '\n' ' ')"
  printf -- '--- the probe log: %s lines, windows%s, failed outside a window: %s\n%s\n' "$total" "$windows" "${bad:-none}" "$(printf '%s\n' "$OUT" | awk '$2 != 200' | tail -n 20)" >> "$CASE_LOG"
  [ "$total" -ge 60 ] || fail "the probe logged only $total requests over the night"
  if [ -n "$bad" ]; then
    fail "requests failed outside every freeze and the ten seconds after it: $bad"
    probe_evidence
  fi
  remark "$total requests, $(printf '%s\n' "$OUT" | awk '$2 != 200 { n++ } END { print n + 0 }') failed inside the freezes, relay starts $evening_relay then $morning_relay"
  probe_stop
  # The quit and reopen after the night, read before any cleat command.
  EVENT_AT="$(engine_now)"
  eng stop || { fail "the driver could not stop the engine"; return 0; }
  PHASE=down-clean
  session_wait_end 60 || { fail "the session did not end by itself within a minute of the morning quit"; session_kill; }
  session_text "the morning quit"
  want_clean_end "after the morning quit"
  eng start || { fail "the driver could not start the engine"; return 0; }
  BACK_AT="$(engine_now)"
  PHASE=back-clean
  state_check "after the morning quit and reopen"
  want_eq "$(vol_facts)" "$evening_vol" "the socket volume's CreatedAt and labels moved since the evening (W6)"
  PHASE=unknown
  if session_open t2 resume; then
    PHASE=caged
    launch_text "the resume in the morning"
    want_has "Session resumed" "the morning resume does not say Session resumed"
    want_not "Shim not listening" "the morning resume says Shim not listening"
    want_not "Egress refused" "the morning resume says Egress refused"
    want_reach "after the morning resume"
    want_eq "$(vol_facts)" "$evening_vol" "the socket volume's CreatedAt and labels moved across the morning resume (W6)"
  else
    session_text "the morning resume that did not open"
    fail "cleat resume opened no session in the morning"
  fi
  session_kill
}

# Finding F1, fixed in the CLI. The engine going in the second a session
# starts cannot be timed, so the docker calls of that second are made to fail
# instead: the two reads of the box that come right after the launch summary
# (what the box was told at create, what it runs as). A docker of the case's
# own stands in front of cleat for the session alone.
g10_shim() {                             # <dir> <mode: told|probe|gone>
  local real
  real="$(command -v docker)"
  mkdir -p "$1"
  cat > "$1/docker" <<EOF
#!/bin/sh
# told, probe: one read of the remap wait fails, once. gone: from that read on
# every call fails the way a daemon that went away makes it fail.
if [ -f "$1/gone" ]; then
  echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?" >&2
  exit 1
fi
hit=0
case "$2:\$*" in
  probe:exec\ *\ id\ -u\ coder) hit=1 ;;
  told:inspect\ $CN\ --format\ *Config.Env*|gone:inspect\ $CN\ --format\ *Config.Env*) hit=1 ;;
esac
if [ "\$hit" = 1 ] && [ -f "$1/armed" ]; then
  rm -f "$1/armed"
  if [ "$2" = gone ]; then
    : > "$1/gone"
    echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?" >&2
  fi
  exit 1
fi
exec "$real" "\$@"
EOF
  chmod 0755 "$1/docker"
  rm -f "$1/gone"
  : > "$1/armed"
}
c_G10() {
  local shim="$ROOT/shim" after which st
  to_caged || { fail "the cage could not be brought up"; return 0; }
  # One read fails once and the engine is there: the session opens.
  for which in told probe; do
    g10_shim "$shim" "$which"
    SESSION_PATH="$shim:$PATH"
    if session_open "$which"; then
      session_text "a session start whose read ($which) failed once"
    else
      session_text "a session start whose read ($which) failed once and that did not open"
      fail "one failed read of the box ($which) as the session started and no session opened: cleat ended with $(cat "$S_RAW.status" 2>/dev/null || echo no status)"
    fi
    SESSION_PATH=""
    want_not "unbound variable" "a failed read ($which): cleat printed a shell error"
    want_not "syntax error" "a failed read ($which): cleat printed a shell error"
    [ ! -f "$shim/armed" ] || fail "the docker read this case fails ($which) was never made, so nothing was tested"
    session_kill
  done
  # The engine is gone from that read on: cleat ends by itself and says why.
  g10_shim "$shim" gone
  S_RAW="$LOGS/$CASE_ID.gone.raw"
  rm -f "$S_RAW" "$S_RAW.status"
  ( cd "$PROJ" && PATH="$shim:$PATH" exec python3 "$PTYHOLD" --out "$S_RAW" --max 90 -- "$CLEAT_COPY" ) >/dev/null 2>&1 &
  SESSION_PID=$!
  session_wait_end 100 || session_kill
  session_text "a session start whose engine went away at the first read"
  st="$(cat "$S_RAW.status" 2>/dev/null || echo no status)"
  if [ -f "$shim/armed" ]; then
    fail "the docker read this case fails (gone) was never made, so nothing was tested"
  else
    want_not "unbound variable" "the engine gone as the session started: cleat ended on a shell error"
    want_not "syntax error" "the engine gone as the session started: cleat ended on a shell error"
    want_not "Out of memory. The box hit its memory ceiling" "the engine gone as the session started: cleat says Out of memory"
    case "$st" in
      "exit "*) ;;
      *) fail "the engine gone as the session started: cleat did not end by itself ($st)" ;;
    esac
    # What came after the launch summary is where the reason has to be.
    after="$(printf '%s\n' "$OUT" | awk 'seen { print } /Egress: / { seen = 1 }')"
    case "$after" in
      *"Claude exited with code"*|*"Docker isn't running"*|*"Docker is not running"*) ;;
      *) fail "the engine gone as the session started: cleat ended with $st right after its launch summary and no line that says why" ;;
    esac
    remark "engine gone: $st, last line: $(printf '%s\n' "$OUT" | tail -n 1 | sed 's/^ *//' | cut -c1-70)"
  fi
  rm -rf "$shim"
  PHASE=unknown
}

# Step 3.1b's own line, finding F5 of the release test. 137 is any SIGKILL. A
# box stopped or killed from outside ends its session with 137 while the
# engine is up, which is what a docker stop, a cleat stop in another terminal
# and a Docker Desktop quit have in common. Only a box that met its memory
# ceiling may be told so. A quit of the bottle's engine ends the session with
# 255, so G01 never reaches the rule. This case does.
g11_end() {                              # <how> <docker verb...>
  local how="$1"
  shift
  to_caged || { fail "$how: the cage could not be brought up"; return 0; }
  session_open "$how" || { session_text "the session that did not open"; fail "$how: no session opened in the box"; return 0; }
  x "docker $* of the box, from outside, under the open session" docker "$@" "$CN"
  PHASE=unknown
  if ! session_wait_end 60; then
    session_text "a minute after docker $*"
    fail "$how: the session did not end by itself within a minute"
    session_kill
    return 0
  fi
  session_text "after docker $*"
  # The premise first: without a 137 the rule under test was never asked.
  want_has "Claude exited with code 137" "$how: the session did not end with code 137, so the Out of memory rule was not put to the test"
  # Not want_clean_end: the engine is up here, so an egress report at the
  # session's end would be a true one.
  want_not "Out of memory. The box hit its memory ceiling" "$how: the session end says Out of memory, though the box was $how and met no memory ceiling"
  want_not "unbound variable" "$how: the session ended on a shell error"
  want_not "syntax error" "$how: the session ended on a shell error"
}
c_G11() {
  g11_end "stopped" stop -t 2
  g11_end "killed" kill
  remark "cleat: $(cat "$S_RAW.status" 2>/dev/null), last line: $(printf '%s\n' "$OUT" | tail -n 1 | sed 's/^ *//' | cut -c1-60)"
}

# The gate's wait for a relay the gateway has not heard since the gateway
# started (the state the CLI calls -1). G07 cannot reach it: there the resume
# starts the box, whose new relay beats every second. Here the gateway alone
# is restarted under a running box, so the box's relay is an old one that
# beats every thirty seconds. To make the moment of the next beat a fact and
# not luck, the relay's beat loop is halted (the relay itself goes on serving)
# and the case sends the one beat, the way the relay sends its own.
#
# When it sends it is a fact too. The session's docker writes down every
# question the gate puts to the gateway about the relay, with its answer, and
# passes both on unchanged. The beat goes out three seconds after the gate
# first read -1, inside the ten it waits. So a run that passes has shown the
# wait: the gate read -1, went on asking, was told an age once the beat had
# come and opened the session with no advisory. A gate that does not wait
# prints its advisory at that first -1 and is never told an age. A run where
# the gate never read -1 fails as a premise that was not met, however slow the
# machine was.
box_beats_signal() {                     # <STOP|CONT>
  docker exec -u 0 "$CN" sh -c 'for d in /proc/[0-9]*; do
    if tr "\0" " " 2>/dev/null < "$d/cmdline" | grep -q "[c]leat-egress-shim --beats "; then kill -'"$1"' "${d#/proc/}" 2>/dev/null; fi
  done; exit 0' >/dev/null 2>&1
}
gw_shim_age() { docker exec "$GW" /usr/local/bin/gw-admin last_shim_seen 2>/dev/null | sed -n 's/^ok last_shim_seen //p' | tr -d '\r'; }
g12_shim() {                             # <dir>
  local real
  real="$(command -v docker)"
  mkdir -p "$1"
  rm -f "$1/beat"
  : > "$1/asked"
  cat > "$1/docker" <<SHIM_END
#!/bin/sh
# The gate's questions about the relay, written down with their answers.
case "\$*" in
  exec\ $GW\ /usr/local/bin/gw-admin\ last_shim_seen*)
    out="\$("$real" "\$@")"
    rc=\$?
    printf '%s %s\n' "\$(date -u +%s)" "\$out" >> "$1/asked"
    [ -z "\$out" ] || printf '%s\n' "\$out"
    exit \$rc ;;
esac
exec "$real" "\$@"
SHIM_END
  chmod 0755 "$1/docker"
}
c_G12() {
  local shim="$ROOT/shim" age i=0 t0 took beat_pid first asks
  to_caged || { fail "the cage could not be brought up"; return 0; }
  box_beats_signal STOP
  x "the gateway restarted from outside under the running box" docker restart -t 2 "$GW"
  while [ "$(gw_health "$GW")" != healthy ] && [ "$i" -lt 60 ]; do sleep 0.5; i=$((i + 1)); done
  age="$(gw_shim_age)"
  printf -- '--- the restarted gateway: health %s, last_shim_seen %s\n' "$(gw_health "$GW")" "${age:-no answer}" >> "$CASE_LOG"
  if [ "$(gw_health "$GW")" != healthy ] || ! is_up "$CN"; then
    box_beats_signal CONT
    fail "the gateway did not come back healthy under the running box"
    return 0
  fi
  if [ "$age" != -1 ]; then
    box_beats_signal CONT
    OUT="last_shim_seen ${age:-no answer}"
    fail "premise not met: the restarted gateway does not read as never having heard the relay, so the wait was not put to the test"
    return 0
  fi
  g12_shim "$shim"
  # The one beat, three seconds after the gate first read -1. Should the gate
  # never ask, the beat goes out after a minute all the same, so the box is
  # not left without one.
  (
    n=0
    while [ "$n" -lt 300 ] && ! grep -q ' ok last_shim_seen -1$' "$shim/asked" 2>/dev/null; do sleep 0.2; n=$((n + 1)); done
    sleep 3
    docker exec -u coder "$CN" /usr/local/bin/cleat-egress-shim --beat
    date -u +%s > "$shim/beat"
  ) >/dev/null 2>&1 &
  beat_pid=$!
  t0=$SECONDS
  SESSION_PATH="$shim:$PATH"
  if session_open t1; then
    SESSION_PATH=""
    took=$((SECONDS - t0))
    launch_text "a launch while the restarted gateway had not heard the relay"
    want_not "Shim not listening" "a launch while the restarted gateway had not yet heard the relay says Shim not listening, though the relay beat inside the gate's wait"
    want_not "Egress refused" "the launch beside the restarted gateway says Egress refused"
    want_has "Egress:     strict" "the launch summary has no Egress row"
  else
    SESSION_PATH=""
    took=""
    session_text "the launch that did not open"
    fail "no session opened beside the restarted gateway"
  fi
  wait "$beat_pid" 2>/dev/null
  box_beats_signal CONT
  # What the gate asked and was told. The first answer is the premise.
  first="$(sed -n '1s/^[0-9]* //p' "$shim/asked" 2>/dev/null)"
  asks="$(grep -c . "$shim/asked" 2>/dev/null || true)"
  OUT="$(cat "$shim/asked" 2>/dev/null)"
  { printf -- '--- what the gate asked the gateway about the relay (epoch, answer), %s questions, the beat sent at %s\n' "$asks" "$(cat "$shim/beat" 2>/dev/null || echo never)"
    printf '%s\n' "$OUT" | head -n 80; } >> "$CASE_LOG"
  if [ "$first" != "ok last_shim_seen -1" ]; then
    fail "premise not met: the gate's first reading of the relay was '${first:-no answer}', not -1, so its wait was not put to the test"
  elif [ -n "$took" ]; then
    # The session opened on a relay the gate had heard: one of its questions,
    # after the -1, was answered with an age.
    if grep -Eq ' ok last_shim_seen [0-9]+$' "$shim/asked" 2>/dev/null; then
      remark "the gate read -1 and asked $asks times until it heard the relay, the beat came 3 s after its first question, the session opened $took s after the launch began"
    else
      fail "no question of the gate was answered with a relay it had heard, so the session did not open on the beat the gate waited for"
    fi
  fi
  rm -rf "$shim"
  xcl egress status
  want_has "● Gateway healthy" "status does not read Gateway healthy after the launch"
  want_has "● Shim listening" "status does not read Shim listening after the launch"
  session_kill
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_FIXED=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_NOTES=""; OUT=""; RC=0
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.gap"
  "c_$id"
  session_kill
  N_RUN=$((N_RUN + 1))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  elif [ "$CASE_GAP" -gt 0 ]; then
    if [ -n "$known" ]; then
      word="known"; N_KNOWN=$((N_KNOWN + 1)); tail="known gap $known, expected to fail"
    else
      word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
    fi
  else
    word="ok"; N_OK=$((N_OK + 1))
    if [ -n "$known" ]; then N_FIXED=$((N_FIXED + 1)); tail="was known gap $known and HOLDS now: drop its mark"; fi
  fi
  [ -n "$CASE_NOTES" ] && tail="$tail${tail:+, }$CASE_NOTES"
  printf '%-5s %-5s %-76s %3ss%s\n' "$word" "$id" "$title" "$((SECONDS - t0))" "${tail:+  ($tail)}"
  if [ "$word" = FAIL ]; then
    cat "$LOGS/$id.fail" 2>/dev/null
    cat "$LOGS/$id.gap" 2>/dev/null
    say "      full evidence: $CASE_LOG"
  elif [ "$word" = known ]; then
    cat "$LOGS/$id.gap" 2>/dev/null
  fi
}

SETUP_OK=1
setup || SETUP_OK=0
NOT_RUN=""
if [ "$SETUP_OK" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if selected "${IDS[$i]}"; then
      if [ "$ENGINE_LOST" = 1 ]; then
        NOT_RUN="$NOT_RUN ${IDS[$i]}"
        printf '%-5s %-5s %-76s\n' "-" "${IDS[$i]}" "${TITLES[$i]}"
        say "      not run: no engine, the driver could not start it"
      else
        run_case "$i"
      fi
    fi
    i=$((i + 1))
  done
fi
if [ "$ENGINE_LOST" = 1 ]; then
  say ""
  say "The engine did not come back, so the run stopped. The driver said:"
  printf '%s\n' "$ENGINE_LOST_WORDS" | sed 's/^/  | /'
fi

say ""
LEFT=""
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep)."
else
  teardown
  for _v in "$CN" "$GW"; do
    [ -n "$_v" ] && docker inspect "$_v" >/dev/null 2>&1 && LEFT="$LEFT $_v"
  done
  [ -n "$VOL" ] && docker volume inspect "$VOL" >/dev/null 2>&1 && LEFT="$LEFT $VOL"
  if [ -z "$LEFT" ]; then say "Teardown: the engine is up and nothing of this run is left on it"; else say "  LEFT BEHIND by this run:$LEFT"; fi
fi
ENGINE_LEFT_DOWN=0
if ! engine_is_up; then
  ENGINE_LEFT_DOWN=1
  say "  THE ENGINE IS DOWN. Start it: $DRIVER start"
fi

say ""
verdict="PASS"
rc=0
if [ "$SETUP_OK" != 1 ]; then verdict="FAIL (setup)"; rc=1; fi
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ -n "$LEFT" ]; then verdict="FAIL (objects left behind)"; rc=1; fi
if [ "$ENGINE_LEFT_DOWN" = 1 ]; then verdict="FAIL (the engine was left down)"; rc=1; fi
if [ "$ENGINE_LOST" = 1 ]; then verdict="FAIL (the driver could not start the engine)"; rc=1; fi
if [ "$N_FIXED" -gt 0 ]; then say "  $N_FIXED known gap(s) hold now. Drop their marks in the case table."; fi
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
if [ -n "$NOT_RUN" ]; then say "  not run for want of an engine:$NOT_RUN"; fi
say "  logs: $LOGS"
say "$verdict: $N_OK ok, $N_FAIL failed, $N_KNOWN known gaps still open. Cases run: $N_RUN, in $((SECONDS - T_START))s"
exit "$rc"
