#!/usr/bin/env bash
# shellcheck disable=SC2317
# (The layers are functions called by name, "l_$id", which shellcheck reads
# as code nobody reaches.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/check.sh: one command that says whether the egress cage still holds.
#
#   ./test/e2e/check.sh            the quick check, after a small change
#   ./test/e2e/check.sh --full     everything, before a release
#
# It runs the layers of proof one after another, then prints one table, the
# short list of what still needs a person and one verdict as its last line.
#
# It is safe to run while your own caged boxes are up. The only thing here
# that talks to your Docker daemon is test/e2e/bottle.sh. A bottle is a
# disposable Linux host with an engine of its own: a privileged container
# with no host mount. Every real-engine layer runs inside it. What that
# leaves on your daemon:
#   - one image, cleat-e2e-engine:<hash>, built the first time and kept
#   - one container and one volume named for the bottle, removed when the
#     check ends, also after a failure and after Ctrl-C
# A copy of this working tree goes into the bottle, untracked files too.
# A bottle that is already there is never touched: the check refuses it,
# unless --keep-bottle says it is yours to use again.
#
# --native is the one switch that runs the harness on this machine's own
# daemon. A release needs that run once, on the Mac: Docker Desktop on macOS
# is the engine the product validates and a bottle is not one.
#
# Written for bash 3.2 and BSD coreutils. See --help and --list.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
BOTTLE="$SELF_DIR/bottle.sh"
OWNED_MARK="/etc/cleat-e2e-owned-engine"

# ── The layers ───────────────────────────────────────────────────────────────
# id | in the quick check | where | what it is
#   where: here    on this machine, with no Docker at all
#          engine  in the bottle, or on this machine's daemon with --native
#          owned   in the bottle. On this machine's daemon only when the
#                  file /etc/cleat-e2e-owned-engine says the engine is a
#                  throwaway one (a CI runner)
#          bottle  in the bottle, always. egress-engine.sh takes the engine
#                  away with a driver. The one it has by default knows the
#                  bottle's engine only (lib/engine-bottle.sh)
# The order is the order they run in. prove-bites comes before the harness:
# it tests broken copies of the CLI at the place the harness keeps its good
# copy and removes the last of them, so the harness must be the later of the
# two for that good copy to be there afterwards. The steps a person still
# does on the Mac use it.
LAYERS='
lint|yes|here|the test scripts are portable and parse (portlint, shellcheck when it is installed)
unit|yes|here|unit tests against the docker stub (quick: the egress files, full: all of ./test.sh)
pty|yes|here|the egress editor in a real pseudo-terminal (egress_pty.bats)
bites|no|engine|the harness fails on broken copies of the CLI (prove-bites.sh)
real|yes|engine|the cage on a real engine (egress-real.sh, quick: all but the five cases that wait minutes)
engine|no|bottle|the engine going away under a caged session (egress-engine.sh)
owned|no|owned|what walks, kills or pulls on a whole daemon (egress-owned.sh)
claude|no|owned|a Claude Code session in the cage (egress-claude.sh)
login|no|owned|a sign-in through the cage (egress-login.sh)
facts|yes|here|the engine facts for the validation record (host-facts.sh)
'

# The cases of egress-real.sh that the quick check leaves out. Each waits on
# a clock (a heartbeat, a supervisor, a pid limit) and together they take 445
# of the 775 seconds of a whole run. The other 75 cases take the rest. They
# guard the relay's self-healing, so a change to the relay, the supervisor or
# the launch gate wants --full.
SLOW_CASES="E76 E78 E79 E80 E84"

# What each script of another track is handed besides the flags below. One
# place to change it.
layer_args() {                           # <layer id>
  case "$1" in
    engine|owned|claude|login) printf '%s' "" ;;
  esac
}

# Two flags are handed to a script only when its own text names them, so a
# script that does not know one is never stopped by it:
#   --assume-validated   wherever the engine is not Docker Desktop on macOS.
#                        A bottle's engine never is
#   --i-own-this-daemon  wherever the engine is a throwaway one: in a bottle,
#                        or on this machine beside the file that says so
takes_flag() { grep -q -e "$2" "$SELF_DIR/$1" 2>/dev/null; }

# What still needs a person, whatever passed here. One line each.
#   condition | text
#   always           printed every time
#   until-mac-full   dropped when this run was --full --native on macOS and
#                    the harness passed
#   until-facts      dropped when host-facts.sh read both facts
PERSON='
until-mac-full|The harness on the Mac itself, once for a release: ./test/e2e/check.sh --full --native
always|One real Claude Code session in the cage and one real sign-in. The stand-ins here cannot show what the real service does
always|A look at the screens under your own keys and a lid sleep under a caged session
until-facts|The VM manager and the file sharing kind for the validation record: ./test/e2e/host-facts.sh on the Mac
'

usage() {
  cat <<'EOF'
test/e2e/check.sh: does the egress cage still hold? One table, one verdict.

  ./test/e2e/check.sh [options]

  --quick              the check after a small change (the default)
  --full               every layer, before a release
  --native             run the harness and prove-bites on THIS machine's Docker
                       daemon, not in a bottle. On a Mac this is the run on the
                       validated engine. The harness refuses to start beside a
                       caged box of yours that is running
  --only <layers>      run only these layers (comma or space separated)
  --skip <layers>      leave these layers out
  --list               print the layers, where each runs and in which check
  --keep-bottle        leave the bottle up afterwards and use one that is
                       already there (the next run is faster). Without it a
                       bottle of that name that already exists is refused: it
                       is another check's. A run stopped by a signal removes
                       its bottle even so, to end what runs inside
  --bottle-name <n>    the bottle to use, default: check
  --logs <dir>         where the logs go, default ~/.cleat-e2e/check/<time>
  --help

The quick check leaves out prove-bites, the scripts that need an engine of
their own and the five harness cases that wait minutes on the relay healing
itself (E76 E78 E79 E80 E84). A change to the relay, its supervisor or the
launch gate wants --full.

Environment: BOTTLE_MEM is the memory cap of a new bottle (the bottle tool's
default when unset. A full run may need more: BOTTLE_MEM=6g).

Exit 0 when every layer that ran passed, 1 when one failed or was stopped,
2 on a usage error. The last line starts with PASS: or FAIL:.

Not run here: test/mutation_regressions.sh (hours) and test/integration
(CI runs it on engines of its own).
EOF
}

say() { printf '%s\n' "$*"; }
die() { printf 'check: %s\n' "$*" >&2; exit 2; }

ESC="$(printf '\033')"
strip_ansi() { LC_ALL=C sed "s/${ESC}\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

layer_field() {                          # <id> <field number>
  printf '%s\n' "$LAYERS" | awk -F'|' -v id="$1" -v n="$2" '$1 == id { print $n; exit }'
}
layer_ids() { printf '%s\n' "$LAYERS" | awk -F'|' 'NF >= 4 { print $1 }'; }
is_layer() { [ -n "$(layer_field "$1" 1)" ]; }

# ── Arguments ────────────────────────────────────────────────────────────────
MODE=quick NATIVE=0 KEEP_BOTTLE=0 OPT_ONLY="" OPT_SKIP="" OPT_LIST=0
BNAME="check" LOGS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) MODE=quick ;;
    --full) MODE=full ;;
    --native) NATIVE=1 ;;
    --keep-bottle) KEEP_BOTTLE=1 ;;
    --list) OPT_LIST=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs layer names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --skip) [ $# -ge 2 ] || die "--skip needs layer names"; OPT_SKIP="$OPT_SKIP $2"; shift ;;
    --bottle-name) [ $# -ge 2 ] || die "--bottle-name needs a name"; BNAME="$2"; shift ;;
    --logs) [ $# -ge 2 ] || die "--logs needs a directory"; LOGS="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"
OPT_SKIP="$(printf '%s' "$OPT_SKIP" | tr ',' ' ')"
for l in $OPT_ONLY $OPT_SKIP; do
  is_layer "$l" || die "no such layer: $l (see --list)"
done
case "$BNAME" in ""|*[!a-z0-9]*) die "--bottle-name takes lowercase letters and digits" ;; esac
[ "${#BNAME}" -le 12 ] || die "--bottle-name takes at most 12 characters"

if [ "$OPT_LIST" = 1 ]; then
  printf '%-7s %-6s %-7s %s\n' "layer" "quick" "where" "what"
  printf '%s\n' "$LAYERS" | while IFS='|' read -r id quick where what; do
    [ -n "$id" ] || continue
    printf '%-7s %-6s %-7s %s\n' "$id" "$quick" "$where" "$what"
  done
  exit 0
fi

# ── Bookkeeping ──────────────────────────────────────────────────────────────
STAMP="$(date +%Y%m%d-%H%M%S)"
[ -n "$LOGS" ] || LOGS="${CLEAT_E2E_ROOT:-${HOME:-/tmp}/.cleat-e2e}/check/$STAMP"
mkdir -p "$LOGS" || die "cannot make the log directory $LOGS"
LOGS="$(cd "$LOGS" && pwd)"

RECORDS=""                               # id|result|secs|where|detail, one a line
N_OK=0 N_FAIL=0 N_OFF=0
FAILED=""
record() {                               # <id> <result> <secs> <where> <detail>
  RECORDS="$RECORDS$1|$2|$3|$4|$5
"
  case "$2" in
    ok) N_OK=$((N_OK + 1)) ;;
    FAIL|stop) N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $1" ;;
    *) N_OFF=$((N_OFF + 1)) ;;
  esac
}
result_of() { printf '%s' "$RECORDS" | awk -F'|' -v id="$1" '$1 == id { print $2; exit }'; }

# How a layer's command is started. Two things bash cannot do for it:
#
# 1. A script's background command starts with the interrupt and quit signals
#    ignored (bash does that when job control is off) and every program under
#    it inherits that. Two tests of the egress editor send an interrupt to a
#    program and read how it ended, so under this script they failed while
#    they passed under ./test.sh by hand. bash 3.2 cannot give a signal back
#    that was ignored when the shell started.
# 2. A Ctrl-C at a terminal goes to every program of the foreground group at
#    once. The harness removes what it made when it is told to end. While it
#    does that a second signal is no longer caught. So a Ctrl-C that reached
#    it from the terminal and again from this script would cut the removal
#    short and leave containers on the engine.
#
# as_own_group gives both signals their default back, starts a session of
# its own for the command and then becomes it, with the same process id. A
# session of its own means a process group of its own and no controlling
# terminal, which is how every CI leg runs the same commands. The terminal's
# Ctrl-C then reaches this script alone, which passes one signal on to the
# whole group. perl ships with macOS and with every Linux image used here.
# With neither perl nor python3 the command runs as it is and stays in this
# script's group.
SIG_RESET=""
if command -v perl >/dev/null 2>&1; then SIG_RESET=perl
elif command -v python3 >/dev/null 2>&1; then SIG_RESET=python3
fi
as_own_group() {                         # <command...>
  case "$SIG_RESET" in
    perl)
      # shellcheck disable=SC2016
      exec perl -MPOSIX -e 'POSIX::setsid(); $SIG{INT} = "DEFAULT"; $SIG{QUIT} = "DEFAULT"; exec { $ARGV[0] } @ARGV; exit 127' -- "$@" ;;
    python3)
      exec python3 -c 'import os, signal, sys
os.setsid()
signal.signal(signal.SIGINT, signal.SIG_DFL)
signal.signal(signal.SIGQUIT, signal.SIG_DFL)
try:
    os.execvp(sys.argv[1], sys.argv[1:])
except OSError:
    sys.exit(127)' "$@" ;;
    *) exec "$@" ;;
  esac
}

# One command with its output in a file. It runs in the background and is
# waited for, so a signal reaches this script at once and not when the
# command ends.
CHILD="" STOPPED=0
run_logged() {                           # <log file> <command...>
  local log="$1" rc
  shift
  as_own_group "$@" > "$log" 2>&1 < /dev/null &
  CHILD=$!
  wait "$CHILD" 2>/dev/null
  rc=$?
  if [ "$STOPPED" = 1 ]; then
    # A signal ended the wait and on_signal passed it on. The command is
    # waited for once more, so a harness on this machine's own daemon gets
    # to remove what it made before the verdict is printed. A second Ctrl-C
    # ends this wait too.
    wait "$CHILD" 2>/dev/null
  fi
  CHILD=""
  return "$rc"
}
on_signal() {
  if [ -n "$CHILD" ]; then
    if [ "$STOPPED" = 0 ]; then
      say "  stopping: the running layer was told to end and gets time to remove what it made. A second Ctrl-C cuts that short"
    fi
    # One signal to the command and everything under it. The group is there
    # once the launcher has run. Before that the command alone is told, as it
    # is when there is no launcher.
    kill -TERM -- "-$CHILD" 2>/dev/null || kill -TERM "$CHILD" 2>/dev/null
  fi
  STOPPED=1
}
trap on_signal INT TERM HUP

# The last line of a log that starts with PASS or FAIL, as every case script
# prints one. Empty when the script was cut short.
verdict_line() { strip_ansi < "$1" | grep -E '^(PASS|FAIL)' | tail -n 1; }

# ── The bottle ───────────────────────────────────────────────────────────────
BOTTLE_STATE=none BOTTLE_WHY="" BOTTLE_OURS=0

# True when a bottle of this name is already on the daemon. Asked through the
# bottle tool, which lists its own. A name holds no hyphen, so what follows
# the last one in the container's name is the whole of it.
bottle_exists() {
  bash "$BOTTLE" ls 2>/dev/null < /dev/null \
    | awk -v n="$BNAME" '{ sub(/^.*-/, "", $1); if ($1 == n) found = 1 } END { exit found ? 0 : 1 }'
}

bottle_prepare() {
  local cap
  case "$BOTTLE_STATE" in up) return 0 ;; failed) return 1 ;; esac
  if [ ! -f "$BOTTLE" ]; then
    BOTTLE_STATE=failed BOTTLE_WHY="test/e2e/bottle.sh is not in this tree"
    return 1
  fi
  if bottle_exists && [ "$KEEP_BOTTLE" != 1 ]; then
    # Not ours: another check is using it, or one was kept. It is left as it
    # is. BOTTLE_OURS stays 0 so the end of this run does not remove it.
    BOTTLE_STATE=failed
    BOTTLE_WHY="a bottle named $BNAME is already there and was left alone. Use it again with --keep-bottle, pick another with --bottle-name, or remove it: test/e2e/bottle.sh down $BNAME"
    return 1
  fi
  # The default is spelled outside the expansion: an apostrophe inside
  # "${VAR:-...}" opens a quote for bash and the script no longer parses.
  cap="${BOTTLE_MEM:-}"
  [ -n "$cap" ] || cap="the bottle tool's default"
  say "  starting the bottle $BNAME (a disposable Linux host with its own Docker engine, memory cap: $cap)"
  # Ours from here on, so a bottle that was half made is removed too.
  BOTTLE_OURS=1
  BOTTLE_STATE=up
  if ! run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; then
    BOTTLE_STATE=failed BOTTLE_WHY="the bottle did not start, see $LOGS/bottle-up.out"
    return 1
  fi
  if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli; then
    BOTTLE_STATE=failed BOTTLE_WHY="this tree could not be copied into the bottle, see $LOGS/bottle-push.out"
    return 1
  fi
  return 0
}
bottle_remove() {
  [ "$BOTTLE_OURS" = 1 ] || return 0
  if [ "$KEEP_BOTTLE" = 1 ] && [ "$STOPPED" = 0 ]; then
    say "  the bottle $BNAME is left up (--keep-bottle). Remove it with: test/e2e/bottle.sh down $BNAME"
    return 0
  fi
  bash "$BOTTLE" down "$BNAME" > "$LOGS/bottle-down.out" 2>&1 < /dev/null \
    || say "  ! the bottle $BNAME could not be removed, see $LOGS/bottle-down.out"
}

# ── The layers, one function each ────────────────────────────────────────────
# Each sets L_RESULT (ok, FAIL or -), L_DETAIL and L_WHERE.
L_RESULT="" L_DETAIL="" L_WHERE=""

l_lint() {
  local rc last f
  local files=()
  L_WHERE=here
  if ! command -v python3 >/dev/null 2>&1; then
    L_RESULT=FAIL L_DETAIL="python3 is not on this machine"
    return
  fi
  rc=0
  run_logged "$LOGS/lint.out" python3 "$SELF_DIR/lib/portlint.py" || rc=$?
  last="$(tail -n 1 "$LOGS/lint.out" 2>/dev/null | sed 's/^portlint: //')"
  if [ "$rc" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="${last:-portlint printed nothing}"
    return
  fi
  L_RESULT=ok L_DETAIL="$last"
  if command -v shellcheck >/dev/null 2>&1; then
    for f in "$SELF_DIR"/*.sh "$REPO"/test/pty/*.sh "$REPO"/test/pty/*.bash; do
      if [ -f "$f" ]; then files+=("$f"); fi
    done
    rc=0
    # check.sh is one of them, so the list is never empty.
    run_logged "$LOGS/lint-shellcheck.out" shellcheck --shell=bash --severity=error "${files[@]}" || rc=$?
    if [ "$rc" != 0 ]; then
      L_RESULT=FAIL L_DETAIL="shellcheck found errors, see lint-shellcheck.out"
    fi
  else
    L_DETAIL="$L_DETAIL. shellcheck is not installed here"
  fi
}

# The counts of a bats run that printed TAP lines.
tap_counts() {                           # <log>
  local ok bad
  ok="$(grep -c '^ok ' "$1" 2>/dev/null || true)"
  bad="$(grep -c '^not ok ' "$1" 2>/dev/null || true)"
  printf '%s %s' "${ok:-0}" "${bad:-0}"
}

l_unit() {
  local rc=0 f counts ok bad line
  local files=()
  L_WHERE=here
  if [ "$MODE" = full ]; then
    run_logged "$LOGS/unit.out" "$REPO/test.sh" || rc=$?
    line="$(strip_ansi < "$LOGS/unit.out" | grep -E '^ *[0-9]+ total ' | tail -n 1 | sed 's/^ *//')"
    if [ -z "$line" ]; then
      L_RESULT=FAIL L_DETAIL="./test.sh ended with $rc and printed no summary, see unit.out"
    elif [ "$rc" != 0 ]; then
      L_RESULT=FAIL L_DETAIL="$line"
    else
      L_RESULT=ok L_DETAIL="$line"
    fi
    return
  fi
  for f in "$REPO"/test/unit/egress_*.bats "$REPO"/test/unit/e2e_*.bats; do
    [ -f "$f" ] || continue
    case "$f" in */egress_pty.bats) continue ;; esac
    files+=("$f")
  done
  # Checked before the array is read: bash 3.2 takes an empty one for unset.
  if [ "${#files[@]}" -eq 0 ]; then
    L_RESULT=FAIL L_DETAIL="no egress unit files under test/unit"
    return
  fi
  run_logged "$LOGS/unit.out" "$REPO/test.sh" "${files[@]}" || rc=$?
  counts="$(tap_counts "$LOGS/unit.out")"
  ok="${counts% *}" bad="${counts#* }"
  if [ "$rc" != 0 ] || [ "$bad" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$ok passed, $bad failed in ${#files[@]} egress files (ended with $rc)"
  elif [ "$ok" = 0 ]; then
    L_RESULT=FAIL L_DETAIL="no test ran, see unit.out"
  else
    L_RESULT=ok L_DETAIL="$ok passed in ${#files[@]} egress files"
  fi
}

l_pty() {
  local rc=0 counts ok bad line
  L_WHERE=here
  if [ "$MODE" = full ] && [ -n "$(result_of unit)" ] && [ "$(result_of unit)" != - ]; then
    # The whole suite ran it. Read its row and do not run it twice.
    line="$(strip_ansi < "$LOGS/unit.out" | grep -E '[[:space:]]egress_pty[[:space:]]+\(' | tail -n 1 | sed 's/^[^(]*(\(.*\))[[:space:]]*$/\1/')"
    case "$line" in
      "") L_RESULT=FAIL L_DETAIL="the suite printed no row for egress_pty" ;;
      *failed*) L_RESULT=FAIL L_DETAIL="$line (inside the unit run)" ;;
      *) L_RESULT=ok L_DETAIL="$line (inside the unit run)" ;;
    esac
    return
  fi
  if [ ! -f "$REPO/test/unit/egress_pty.bats" ]; then
    L_RESULT=FAIL L_DETAIL="test/unit/egress_pty.bats is not in this tree"
    return
  fi
  run_logged "$LOGS/pty.out" "$REPO/test.sh" "$REPO/test/unit/egress_pty.bats" || rc=$?
  counts="$(tap_counts "$LOGS/pty.out")"
  ok="${counts% *}" bad="${counts#* }"
  if [ "$rc" != 0 ] || [ "$bad" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$ok passed, $bad failed (ended with $rc)"
  elif [ "$ok" = 0 ]; then
    L_RESULT=FAIL L_DETAIL="no test ran, see pty.out"
  else
    L_RESULT=ok L_DETAIL="$ok passed"
    if grep -q '# skip' "$LOGS/pty.out" 2>/dev/null; then
      L_RESULT=FAIL L_DETAIL="$ok lines, but tests were skipped: no terminal was driven, see pty.out"
    fi
  fi
}

# Every case id of the harness but the slow ones, comma separated.
quick_cases() {
  local id out=""
  for id in $(bash "$SELF_DIR/egress-real.sh" --list 2>/dev/null | awk '{ print $1 }'); do
    case " $SLOW_CASES " in *" $id "*) continue ;; esac
    out="$out,$id"
  done
  printf '%s' "${out#,}"
}

# Runs one script of test/e2e where its layer belongs and reads its verdict.
run_script() {                           # <layer id> <script name> <place: engine|owned|bottle> <arguments>
  local id="$1" script="$2" place="$3" args="$4" rc=0 line native=0 assume=1 inlogs
  if [ ! -f "$SELF_DIR/$script" ]; then
    L_RESULT=- L_DETAIL="no test/e2e/$script in this tree" L_WHERE=-
    return
  fi
  if [ "$NATIVE" = 1 ]; then
    case "$place" in
      engine) native=1 ;;
      owned) if [ -e "$OWNED_MARK" ]; then native=1; fi ;;
    esac
  fi
  # Anything but Docker Desktop on macOS is an engine the shipped CLI
  # refuses, so the copy under test has to be told to accept it.
  if [ "$native" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then assume=0; fi
  if [ "$assume" = 1 ] && takes_flag "$script" "--assume-validated"; then
    args="--assume-validated $args"
  fi
  if takes_flag "$script" "--i-own-this-daemon"; then
    if [ "$native" = 0 ] || [ -e "$OWNED_MARK" ]; then args="--i-own-this-daemon $args"; fi
  fi
  if [ "$native" = 1 ]; then
    L_WHERE=native
    # shellcheck disable=SC2086
    run_logged "$LOGS/$id.out" bash "$SELF_DIR/$script" $args || rc=$?
  else
    L_WHERE="bottle"
    if ! bottle_prepare; then
      L_RESULT=FAIL L_DETAIL="$BOTTLE_WHY"
      return
    fi
    run_logged "$LOGS/$id.out" bash "$BOTTLE" exec "$BNAME" "cd cli && ./test/e2e/$script $args" || rc=$?
    if [ "$rc" != 0 ]; then
      # The evidence of a failed run, out of the bottle before it is removed.
      # A script names its evidence on a line "  logs: <dir>". The last one
      # counts. A script cut short before that line used the harness's place.
      inlogs="$(strip_ansi < "$LOGS/$id.out" | sed -n 's/^ *logs: *\(\/[A-Za-z0-9/._-]*\) *$/\1/p' | tail -n 1)"
      [ -n "$inlogs" ] || inlogs=/home/dev/.cleat-e2e/logs
      bash "$BOTTLE" pull "$BNAME" "$inlogs" "$LOGS/$id-evidence" > /dev/null 2>&1 < /dev/null || true
    fi
  fi
  line="$(verdict_line "$LOGS/$id.out")"
  if [ -z "$line" ]; then
    L_RESULT=FAIL L_DETAIL="$script ended with $rc and printed no verdict, see $id.out"
    if [ "$native" = 0 ]; then
      L_DETAIL="$L_DETAIL. One possible cause is a bottle out of memory (BOTTLE_MEM=6g raises its cap)"
    fi
  elif [ "$rc" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$line"
  else
    case "$line" in
      PASS*) L_RESULT=ok L_DETAIL="${line#PASS: }" ;;
      *) L_RESULT=FAIL L_DETAIL="$line" ;;
    esac
  fi
}

l_real() {
  local args=""
  if [ "$MODE" = quick ]; then
    args="$(quick_cases)"
    if [ -z "$args" ]; then
      L_RESULT=FAIL L_DETAIL="egress-real.sh --list printed no case" L_WHERE=-
      return
    fi
    args="--only $args"
  fi
  run_script real egress-real.sh engine "$args"
}
l_bites() { run_script bites prove-bites.sh engine ""; }
l_engine() { run_script engine egress-engine.sh bottle "$(layer_args engine)"; }
l_owned() { run_script owned egress-owned.sh owned "$(layer_args owned)"; }
l_claude() { run_script claude egress-claude.sh owned "$(layer_args claude)"; }
l_login() { run_script login egress-login.sh owned "$(layer_args login)"; }

FACTS_READ=0
l_facts() {
  local rc=0 vmm share
  L_WHERE=here
  if [ ! -f "$SELF_DIR/host-facts.sh" ]; then
    L_RESULT=- L_DETAIL="no test/e2e/host-facts.sh in this tree"
    return
  fi
  # Without --native not even a question goes to this machine's daemon.
  if [ "$NATIVE" = 1 ]; then
    run_logged "$LOGS/facts.out" bash "$SELF_DIR/host-facts.sh" --tsv "$LOGS/host-facts.tsv" || rc=$?
  else
    run_logged "$LOGS/facts.out" bash "$SELF_DIR/host-facts.sh" --no-docker --tsv "$LOGS/host-facts.tsv" || rc=$?
  fi
  if [ "$rc" != 0 ] || [ ! -f "$LOGS/host-facts.tsv" ]; then
    L_RESULT=FAIL L_DETAIL="host-facts.sh ended with $rc, see facts.out"
    return
  fi
  vmm="$(awk -F'\t' '$1 == "vm manager" { print $2 }' "$LOGS/host-facts.tsv")"
  share="$(awk -F'\t' '$1 == "file sharing" { print $2 }' "$LOGS/host-facts.tsv")"
  L_RESULT=ok L_DETAIL="vm manager: ${vmm:-unknown}, file sharing: ${share:-unknown}"
  case "$vmm$share" in *unknown*|"") ;; *) FACTS_READ=1 ;; esac
}

# ── Which layers run ─────────────────────────────────────────────────────────
wanted() {                               # <id> <in quick>: prints why not, or nothing
  case " $OPT_SKIP " in *" $1 "*) printf 'left out with --skip'; return ;; esac
  if [ -n "${OPT_ONLY// /}" ]; then
    case " $OPT_ONLY " in *" $1 "*) ;; *) printf 'not asked for with --only' ;; esac
    return
  fi
  if [ "$MODE" = quick ] && [ "$2" != yes ]; then printf 'in the full check only'; fi
}

T_START=$SECONDS
say "cleat egress check ($MODE$([ "$NATIVE" = 1 ] && printf ', native'))"
say "  tree   $REPO"
say "  logs   $LOGS"

for id in $(layer_ids); do
  quick="$(layer_field "$id" 2)"
  why="$(wanted "$id" "$quick")"
  if [ -n "$why" ]; then
    record "$id" - 0 - "$why"
    continue
  fi
  if [ "$STOPPED" = 1 ]; then
    record "$id" - 0 - "not reached"
    continue
  fi
  say "  running $id: $(layer_field "$id" 4)"
  L_RESULT="" L_DETAIL="" L_WHERE=""
  t0=$SECONDS
  "l_$id"
  if [ "$STOPPED" = 1 ]; then
    L_RESULT=stop L_DETAIL="stopped by a signal"
  fi
  record "$id" "${L_RESULT:-FAIL}" "$((SECONDS - t0))" "${L_WHERE:--}" "${L_DETAIL:-the layer set no result}"
done

bottle_remove

# ── The table ────────────────────────────────────────────────────────────────
say ""
printf '  %-7s %-6s %6s  %-7s %s\n' "layer" "result" "time" "where" "what it said"
printf '%s' "$RECORDS" | while IFS='|' read -r id res secs where detail; do
  [ -n "$id" ] || continue
  if [ "$res" = - ]; then t="-"; else t="${secs}s"; fi
  printf '  %-7s %-6s %6s  %-7s %s\n' "$id" "$res" "$t" "$where" "$detail"
done

if [ -f "$LOGS/host-facts.tsv" ] && [ "$(result_of facts)" = ok ]; then
  say ""
  say "  For the validation record (unverified on macOS until a Mac run has checked them against Settings):"
  awk -F'\t' '{ printf "    %-16s %s\n", $1, $2 }' "$LOGS/host-facts.tsv"
fi

MAC_FULL=0
if [ "$MODE" = full ] && [ "$NATIVE" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ] && [ "$(result_of real)" = ok ]; then
  MAC_FULL=1
fi
say ""
say "  Still for a person:"
printf '%s\n' "$PERSON" | while IFS='|' read -r cond text; do
  [ -n "$cond" ] || continue
  case "$cond" in
    until-mac-full) [ "$MAC_FULL" = 1 ] && continue ;;
    until-facts) [ "$FACTS_READ" = 1 ] && continue ;;
  esac
  say "    - $text"
done

# ── The verdict ──────────────────────────────────────────────────────────────
elapsed=$((SECONDS - T_START))
took="$((elapsed / 60))m$((elapsed % 60))s"
say ""
if [ "$STOPPED" = 1 ]; then
  say "FAIL: stopped by a signal after $took. $N_OK layers ok before it. Logs: $LOGS"
  exit 1
fi
if [ "$N_FAIL" -gt 0 ]; then
  say "FAIL: $N_FAIL of $((N_OK + N_FAIL)) layers failed:$FAILED. The $MODE check took $took. Logs: $LOGS"
  exit 1
fi
if [ "$N_OK" = 0 ]; then
  say "FAIL: no layer ran. Logs: $LOGS"
  exit 1
fi
say "PASS: $N_OK layers ok, $N_OFF not run. The $MODE check took $took. Logs: $LOGS"
exit 0
