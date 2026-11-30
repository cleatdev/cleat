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
# While a layer runs it says where the layer is: the tests or cases done of
# how many, how many failed and the file or the case it is in. On a terminal
# that is one line rewritten in place, off a terminal a plain line every 30
# seconds. --no-progress turns it off (see Progress below and --help).
#
# It does not touch your own boxes, your images or your saved policy. The
# only thing here that talks to your Docker daemon is test/e2e/bottle.sh. A
# bottle is a disposable Linux host with an engine of its own and every
# real-engine layer runs inside it. What it takes from your machine, said
# plainly:
#   - It is a PRIVILEGED container in the same VM as your boxes, with no
#     host mount and no published port. An engine cannot run otherwise.
#     The bottle tool's header says to treat what runs inside as able to
#     reach that VM, so only this repository's tests run there
#   - It may use up to 3 GB of memory and 4 CPUs of the VM while it runs
#     (BOTTLE_MEM and BOTTLE_CPUS change the caps). A VM that is already
#     full will feel it
#   - one image stays, cleat-e2e-engine:<hash>, built the first time
#     (about 900 MB)
#   - one container and one volume named for the bottle, removed when the
#     check ends, also after a failure and after Ctrl-C
#   - when your daemon holds the harness's box image (cleat-mtval), it is
#     read once and copied into the bottle, so the bottle need not build it
# A copy of this tree goes into the bottle: the files git tracks and no
# other, as the bottle tool's header says under push. So a layer that runs
# in a bottle wants this tree to be a git checkout and fails with the tool's
# own words where it is none. A file not added yet stays behind and is named.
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
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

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
unit|yes|here|unit tests against the docker stub (quick: the egress files and the file of the screen kit, full: all of ./test.sh)
pty|yes|here|the egress editor in a real pseudo-terminal (egress_pty.bats, and pty_screens.bats where the tree has it)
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
# The sign-in cases skip what needs socat on a host that has none and skip
# the real sign-in on a host with no route to Anthropic. A run that skipped
# either proves nothing of the socat forward or of the real Claude Code, so
# the flag that makes such a run end FAIL is always handed. A bottle has
# socat. A CI runner installs it in a step.
layer_args() {                           # <layer id>
  case "$1" in
    login) printf '%s' "--need-socat" ;;
    engine|owned|claude) printf '%s' "" ;;
  esac
}

# Two flags are handed to a script only when its own text names them, so a
# script that does not know one is never stopped by it:
#   --assume-validated   wherever the engine is not Docker Desktop on macOS.
#                        A bottle's engine never is
#   --i-own-this-daemon  wherever the engine is a throwaway one: in a bottle,
#                        or on this machine beside the file that says so
takes_flag() { grep -q -e "$2" "$SELF_DIR/$1" 2>/dev/null; }

# The terminal files. The first must be in the tree. The second holds the
# golden frames of the screens and is run wherever the tree has it.
PTY_FILES="egress_pty pty_screens"

# A skip for a missing tool, as test.sh tells one from a skip for a fact of
# the host (root, no UTF-8 locale and their like). The list is read out of
# test.sh itself, from the line that counts such skips, so a tool another
# hand adds there counts here the same day. The copy is used only where
# that line is not found. A test of the suite fails when this tree's
# test.sh no longer has the line.
TOOL_SKIPS_COPY="needs jq|needs socat|socat is not installed|python3|perl|needs curl|needs tmux"
tool_skips() {
  local got
  got="$(sed -n 's/^.*file_tool_skip=.*grep -cE "\([^"]*\)".*$/\1/p' "$REPO/test.sh" 2>/dev/null | head -n 1)"
  printf '%s' "${got:-$TOOL_SKIPS_COPY}"
}
TOOL_SKIPS="$(tool_skips)"
# How many tests may skip for a missing tool before the unit layer fails.
# 0 everywhere, 1 on macOS where inotifywait cannot exist: the numbers of
# the CI legs. Taken from nowhere else, so a number left in the environment
# cannot make a skip read as a pass.
skip_budget() { if [ "$(uname -s 2>/dev/null)" = Darwin ]; then printf 1; else printf 0; fi; }

# What still needs a person, whatever passed here. One line each, with the
# number the item has in test/e2e/COVERAGE.md.
#   item | condition | text
#   always    printed every time. No layer here proves the item: a stand-in
#             is not the real service, a bottle's engine is not Docker
#             Desktop, a script that reads a settings file is not a person
#             who compared it with the Settings window
#   mac-run   dropped only when THIS run was --full --native on macOS and
#             both prove-bites and the harness passed in it. Three lines of
#             the harness's output are then printed for a reader, because
#             this script does not judge them
PERSON='
1|mac-run|The harness on the Mac itself, once for a release: ./test/e2e/check.sh --full --native
2|always|A real Claude Code session inside the cage. The stand-in model here cannot show what the real service does
3|always|A denial in that session and the report when the session ends
4|always|A real sign-in through the cage
5|always|A look at the screens under your own keys
6|always|Docker Desktop quit and reopened under a caged session. The engine layer here takes the engine of a bottle away, never Docker Desktop
7|always|A lid sleep under a caged session
8|always|The VM manager and the file sharing kind for the validation record: run ./test/e2e/host-facts.sh on the Mac and compare its rows once with Docker Desktop, Settings, General. The key names it reads are not verified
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
  --logs <dir>         where the logs go, default ~/.cleat-e2e-check/<time>,
                       a directory of the check's own. With it the check
                       makes nothing there either
  --no-progress        say nothing while a layer runs (see below)
  --help

The quick check leaves out prove-bites, the scripts that need an engine of
their own and the five harness cases that wait minutes on the relay healing
itself (E76 E78 E79 E80 E84). A change to the relay, its supervisor or the
launch gate wants --full.

A layer whose script is not in the tree fails. A terminal test that was
skipped fails its layer. A unit test skipped for a missing tool fails the
unit layer (one such skip is allowed on macOS, as on the CI legs). The
terminal layer wants python3 and tmux on this machine. A Mac has no tmux
until you install it: brew install tmux. The facts
layer is counted as ok only when it read a fact: on a machine with no
Docker Desktop settings file its row reads as not run.

A bottle is a privileged container on your daemon, capped at 3 GB and 4
CPUs, with no host mount. Only the files git tracks are copied into it, so
a layer that runs there fails in a tree that is no git checkout and a file
you have not added yet stays behind. Each new bottle builds the box image inside
itself (Debian's mirrors, the npm registry and GHCR), unless your daemon
holds the harness's image cleat-mtval, which is then copied in. --keep-bottle
keeps all of that for the next run.

While a layer runs the check says where it is: the layer, how long it has
run and how far it got. For unit and pty that is the tests done of how many,
how many failed and the file bats is in. For the harness and the other case
scripts it is the cases done of how many and the case that runs. For the
bottle it is what the bottle tool is doing. Where an earlier run of the layer
left its time, that is shown too (kept in a file last-times beside the logs).
On a terminal this is one line that is rewritten in place every second and
cut to the window. Off a terminal (a pipe, a log file, CI) it is one plain
line every 30 seconds, with no carriage return and no escape sequence. What
it quotes from a log is cut to 120 characters. Either way one line says how a
layer ended as soon as it has. The table, the list for a person and the
verdict are the same with and without all of this. --no-progress or
CLEAT_E2E_PROGRESS=0 turns it off.

When whatever read the output has gone away (| head, or | tee after a
Ctrl-C), the check says so once on stderr, writes no more of it and goes on:
what it made is removed and the exit status is the verdict.

The check makes nothing in ~/.cleat-e2e, which the harness keeps for itself
and refuses when it finds it not empty and without its own mark. Until
2026-11-23 the logs went to ~/.cleat-e2e/check. Where that directory is still
there and the harness never left its mark, a check with --native that would
start the harness stops before any layer with status 2. It names the command
that moves the logs out. The times of the layers kept there are not read.

Environment: BOTTLE_MEM is the memory cap of a new bottle (the bottle tool's
default when unset. A full run may need more: BOTTLE_MEM=6g).
CLEAT_E2E_PROGRESS=0 is --no-progress. CLEAT_E2E_PROGRESS_EVERY is the number
of seconds between two progress lines off a terminal, 30 when unset.

Exit 0 when every layer that ran passed, 1 when one failed or was stopped,
2 on a usage error. The last line starts with PASS: or FAIL:.

Not run here: test/mutation_regressions.sh (hours) and test/integration
(CI runs it on engines of its own).
EOF
}

# No line of this script is written into a status line that stands on a
# terminal (see the progress below). Most lines go through say, which takes
# such a line away first. Two kinds do not. One is what the bottle tool
# said, printed when its command has ended. The other is the rows of the
# table and the facts behind it. The watch of a command takes its own line
# away when it ends, so both find a clean row. bash itself has a word of its
# own for a command that a signal killed. The watch runs with stderr closed,
# so that word is written nowhere (see run_logged).
#
# say is also the one way this shell writes to a reader that may have left
# (see out_gone): a write that fails is silent there. The rows of the table
# are written by a loop in a shell of its own and the facts by awk. Both die
# of the broken pipe without a word, unless the check was started with that
# signal ignored: there a reader that leaves between the head and the rows
# gets a line of bash for each row on stderr.
P_DRAWN=0
progress_clear() {
  if [ "$P_DRAWN" = 1 ]; then
    printf '\r\033[K'
    P_DRAWN=0
  fi
}
say() { progress_clear; printf '%s\n' "$*" 2>/dev/null || out_gone; }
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
BNAME="check" LOGS="" PROGRESS=on
case "${CLEAT_E2E_PROGRESS:-1}" in 0|off|no) PROGRESS=off ;; esac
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
    --no-progress) PROGRESS=off ;;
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
case "$BNAME" in ""|*[!abcdefghijklmnopqrstuvwxyz0123456789]*) die "--bottle-name takes lowercase letters and digits" ;; esac
[ "${#BNAME}" -le 12 ] || die "--bottle-name takes at most 12 characters"

if [ "$OPT_LIST" = 1 ]; then
  printf '%-7s %-6s %-7s %s\n' "layer" "quick" "where" "what"
  printf '%s\n' "$LAYERS" | while IFS='|' read -r id quick where what; do
    [ -n "$id" ] || continue
    printf '%-7s %-6s %-7s %s\n' "$id" "$quick" "$where" "$what"
  done
  exit 0
fi

# ── Which layers run ─────────────────────────────────────────────────────────
wanted() {                               # <id> <in quick>: prints why not, or nothing
  case " $OPT_SKIP " in *" $1 "*) printf 'left out with --skip'; return ;; esac
  if [ -n "${OPT_ONLY// /}" ]; then
    case " $OPT_ONLY " in *" $1 "*) ;; *) printf 'not asked for with --only' ;; esac
    return
  fi
  if [ "$MODE" = quick ] && [ "$2" != yes ]; then printf 'in the full check only'; fi
}

# ── Bookkeeping ──────────────────────────────────────────────────────────────
STAMP="$(date +%Y%m%d-%H%M%S)"
# Where the logs go when --logs names no place: a directory of the check's
# own in the home directory, with one directory a run in it. TIMES_DIR is
# where the times of the layers are kept (see the progress below): beside the
# directories of the runs, or in the directory --logs names.
#
# Until 2026-11-23 the default was a directory named check inside the root
# the harness keeps for itself (CLEAT_E2E_ROOT, ~/.cleat-e2e when that is
# unset). The harness refuses its root when it finds it not empty and without
# its own mark. So on a machine where the harness had never run, a check with
# --native could not pass as typed: the check itself had just made that root
# not empty and the full check found it out after the whole suite. No script
# of the harness takes the place below for its root and nothing of it
# follows CLEAT_E2E_ROOT.
CHECK_HOME="${HOME:-/tmp}/.cleat-e2e-check"
HARNESS_ROOT="${CLEAT_E2E_ROOT:-${HOME:-/tmp}/.cleat-e2e}"
HARNESS_MARK=".cleat-e2e-root"
TIMES_DIR=""
if [ -z "$LOGS" ]; then
  TIMES_DIR="$CHECK_HOME"
  LOGS="$TIMES_DIR/$STAMP"
fi
# The logs of checks before that day may still stand at the old place. They
# are left where they are: this script writes nothing into the harness's
# root and moves nothing out of it. The times kept there are not read, so
# the first run from here shows none. Where the harness never left its mark
# it refuses its root for as long as those logs are in it. A run that would
# start the harness on this machine stops here for that, before the suite
# and not behind it, with the one command that moves them out.
if [ "$NATIVE" = 1 ] && [ -d "$HARNESS_ROOT/check" ] && [ ! -f "$HARNESS_ROOT/$HARNESS_MARK" ]; then
  if [ -z "$(wanted real "$(layer_field real 2)")" ] || [ -z "$(wanted bites "$(layer_field bites 2)")" ]; then
    die "--native: $HARNESS_ROOT/check holds the logs of checks before 2026-11-23, inside the directory the harness keeps for itself. The harness refuses that directory while it is not empty and does not carry the harness's own mark, so its layers could not pass. Nothing was run. Move the logs out and start again: mkdir -p \"$CHECK_HOME\" && mv \"$HARNESS_ROOT/check\" \"$CHECK_HOME/earlier\""
  fi
fi
mkdir -p "$LOGS" || die "cannot make the log directory $LOGS"
LOGS="$(cd "$LOGS" && pwd)"
[ -n "$TIMES_DIR" ] || TIMES_DIR="$LOGS"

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

# ── Progress ─────────────────────────────────────────────────────────────────
# A layer runs for minutes, the unit layer for half an hour on a Mac. Until
# 2026-11 this script printed one line when a layer started and nothing more
# until it ended. Now it says where the layer is while it runs.
#
# No second process does that. A layer's command writes into a log file and
# this shell waits for it. While it waits it looks at the log between two
# short sleeps and says what the log shows. So there is no reader that could
# outlive the check: when the command has ended, or a signal has stopped the
# run, the loop is over and nothing of it is left. No sleep is longer than a
# second, so the check goes on within a second of a layer's end. The first
# sleeps are much shorter, so a layer that ends at once costs a few
# hundredths of a second.
#
# On a terminal it is one status line, rewritten in place once a second (a
# carriage return, the line cut to the window, an erase to the end of the
# line). Off a terminal it is a plain line every P_EVERY seconds: a line for
# every file or case that ends would be hundreds in a log and a line every
# half minute says as much to someone who looks at a CI job now and then.
# Either way a line says how each layer ended as soon as it has.
#
# PROGRESS=off (--no-progress, CLEAT_E2E_PROGRESS=0) takes all of it away: no
# line, no look at a log, no file of earlier times and the wait as it was.
#
# What is shown comes from text other programs wrote, so every line of a
# log and every row of a list is reduced to printable ASCII before anything
# is made of it: no byte of a log can move the cursor. What a line quotes
# from a log is cut to P_QUOTE characters: a build step inside a harness
# writes lines of thousands, which a window cuts on a terminal and nothing
# cuts in the log of a CI job.
P_QUOTE=120
P_TTY=0
if [ "$PROGRESS" = on ] && [ -t 1 ]; then
  case "${TERM:-dumb}" in dumb) ;; *) P_TTY=1 ;; esac
fi
# The interval is read as the decimal number it looks like. bash takes a
# number that begins with a zero for an octal one and 08 for a broken one,
# which once dropped the whole loop of the layers. No interval at all, be it
# one zero or several, is the default.
P_EVERY="${CLEAT_E2E_PROGRESS_EVERY:-30}"
case "$P_EVERY" in ''|*[!0123456789]*) P_EVERY=30 ;; esac
P_EVERY=$((10#$P_EVERY))
[ "$P_EVERY" -gt 0 ] || P_EVERY=30
# What the running command is, set by a layer before it starts one:
#   P_KIND  tap     bats itself, handed files: P_LIST is "<file> <tests>" a line
#           suite   ./test.sh whole: P_LIST is its files, one a line
#           cases   a case script: P_LIST is "<id> <title>" a line, in run order
#           plain   anything else: P_NOTE says what it does
P_ID="" P_T0=0 P_KIND=plain P_NOTE="" P_LIST="" P_LAST=""

fmt_secs() {                             # <seconds>: 42s or 35m02s
  if [ "$1" -lt 60 ]; then printf '%ss' "$1"; else printf '%sm%02ds' "$(($1 / 60))" "$(($1 % 60))"; fi
}

# The tests of each file bats is handed, counted as bats counts them, so the
# number of a test tells which file it is in.
progress_tap() {                         # <test file>...
  local f n
  P_KIND=tap P_NOTE="" P_LIST=""
  [ "$PROGRESS" = on ] || return 0
  for f in "$@"; do
    n="$(grep -c -E '^[[:blank:]]*@test[[:blank:]]' "$f" 2>/dev/null || true)"
    P_LIST="$P_LIST$(basename "$f") ${n:-0}
"
  done
}
progress_suite() {
  local f
  P_KIND=suite P_NOTE="" P_LIST=""
  [ "$PROGRESS" = on ] || return 0
  for f in "$REPO"/test/unit/*.bats; do
    if [ -f "$f" ]; then P_LIST="$P_LIST$(basename "$f")
"; fi
  done
}
# The cases a script will run, from its own --list, which needs no engine.
# With a list of ids only those, in the order of the script. The list is
# asked on this machine, outside the bottle and before the layer, so only of
# a script whose own text names the flag (see takes_flag): one that took the
# word for nothing would run its cases here. Of such a script the progress
# says the last line it wrote.
progress_cases() {                       # <script> [<ids, comma separated>]
  P_KIND=cases P_NOTE="" P_LIST=""
  [ "$PROGRESS" = on ] || return 0
  if ! takes_flag "$1" "--list"; then P_KIND=plain; return 0; fi
  P_LIST="$(bash "$SELF_DIR/$1" --list 2>/dev/null < /dev/null \
    | awk -v only="${2:-}" 'BEGIN { n = split(only, a, ","); for (i = 1; i <= n; i++) pick[a[i]] = 1 }
        /^[^[:space:]]/ && (only == "" || ($1 in pick)) { print }')"
}
progress_plain() {                       # <what the command does>
  P_KIND=plain P_NOTE="$1" P_LIST=""
}

# One phrase for what the log shows, as it stands this moment.
progress_text() {                        # <log>
  [ -f "$1" ] || return 0
  P_ROWS="$P_LIST" LC_ALL=C awk -v kind="$P_KIND" -v note="$P_NOTE" -v quote="$P_QUOTE" '
    function quoted(text) { return length(text) > quote ? substr(text, 1, quote - 3) "..." : text }
    BEGIN {
      n = split(ENVIRON["P_ROWS"], row, "\n")
      for (i = 1; i <= n; i++) {
        gsub(/[^ -~]/, "", row[i])
        if (row[i] == "") continue
        total++
        id[total] = row[i]
        sub(/[ \t].*$/, "", id[total])
        rest[total] = row[i]
        sub(/^[^ \t]*[ \t]*/, "", rest[total])
        want[id[total]] = 1
        if (kind == "tap") sum += rest[total]
      }
    }
    {
      gsub(/\033\[[0-9;?]*[A-Za-z]/, "")
      gsub(/[^ -~]/, "")
      if ($0 ~ /[^ ]/) last = $0
      if ($0 ~ /^bottle: /) tool = substr($0, 9)
    }
    kind == "tap" {
      if (!plan && $0 ~ /^1\.\.[0-9]+$/) plan = substr($0, 4) + 0
      else if ($0 ~ /^ok /) done++
      else if ($0 ~ /^not ok /) { done++; bad++ }
    }
    kind == "suite" {
      if (!plan && match($0, /Running [0-9]+ test files/)) plan = substr($0, RSTART + 8) + 0
      else if ($0 ~ /^ +[A-Za-z0-9_]+ +\([0-9]+ passed/) {
        done++
        tests += substr($2, 2)
        if ($0 ~ / failed/) bad++
      }
    }
    kind == "cases" {
      if ($1 ~ /^(ok|FAIL|known|skip|blind|caught|MISSED)$/ && ($2 in want) && !seen[$2]++) {
        done++
        if ($1 == "FAIL" || $1 == "MISSED") bad++
      }
    }
    END {
      last = quoted(last)
      tool = quoted(tool)
      if (kind == "tap") {
        if (!plan && !done) s = "bats is counting the tests"
        else {
          s = (done + 0) (plan ? " of " plan : "") " tests done, " (bad + 0) " failed"
          if (plan && done >= plan) s = s ", bats is ending"
          else if (plan && sum == plan) {
            for (i = 1; i <= total; i++) {
              upto += rest[i]
              if (done < upto) { s = s ", in " id[i]; break }
            }
          }
        }
      } else if (kind == "suite") {
        if (!plan) s = "the suite is starting"
        else {
          s = (done + 0) " of " plan " files done, " (bad + 0) " with a failed test, " (tests + 0) " tests passed"
          if (done < plan && total == plan) s = s ", in " id[done + 1]
        }
      } else if (kind == "cases") {
        s = (done + 0) " of " total " cases done, " (bad + 0) " failed"
        if (!done) s = s ", getting ready" (last != "" ? ": " last : "")
        else if (done < total) {
          for (i = 1; i <= total; i++) if (!(id[i] in seen)) { s = s ", now " id[i] ": " rest[i]; break }
        }
      } else {
        s = note
        if (tool != "") s = s (s != "" ? ". " : "") "The bottle tool says: " tool
        else if (s == "" && last != "") s = "its last line: " last
      }
      print s
    }' "$1" 2>/dev/null
}

# The line shown for the running command: the layer, how long it has run,
# where it is and what an earlier run of the layer took.
progress_say() {                         # <log>
  local text
  text="$(progress_text "$1")"
  printf '    %s %s: %s%s' "$P_ID" "$(fmt_secs "$((SECONDS - P_T0))")" "${text:-running}" "$P_LAST"
}
# On a terminal: the line again in place, cut one column short of the window
# so that it never wraps, however narrow the window is. A window that does
# not say its width, or says 0 as one that was never given a size does, is
# taken for 80 columns.
#
# The line is marked as drawn twice. A signal is acted on between two
# commands and what it says goes through say, which takes a marked line away
# and the mark with it. The first mark stands before anything of the line is
# made, so a signal that comes right after the draw finds it. With the one
# mark behind the draw a signal could come between the two: the words of a
# stop were then written behind the status line, half the time on a busy
# machine. The second mark stands behind the draw for a signal that came
# after the first one: that one took the mark away with nothing drawn yet
# and the line drawn after it would stand unmarked, with the next line of
# the check written behind it.
progress_draw() {                        # <log>
  local line cols
  P_DRAWN=1
  line="$(progress_say "$1")"
  cols="$({ stty size < /dev/tty; } 2>/dev/null | awk '{ print $2 }')"
  case "$cols" in ''|*[!0123456789]*) cols=80 ;; esac
  cols=$((10#$cols))
  [ "$cols" -gt 0 ] || cols=80
  printf '\r%s\033[K' "${line:0:$((cols - 1))}"
  P_DRAWN=1
}

# Waits while the command of run_logged runs and says where it is. Ends when
# the command has ended or a signal has stopped the run. A signal that comes
# during a sleep is acted on when the sleep is over, a second at the most. A
# Ctrl-C at a terminal ends the sleep too, so there it is acted on at once.
progress_watch() {                       # <log>
  local log="$1" naps=0 next
  next=$((SECONDS + P_EVERY))
  while [ "$STOPPED" = 0 ] && kill -0 "$CHILD" 2>/dev/null; do
    case "$naps" in
      0) sleep 0.02 ;; 1) sleep 0.03 ;; 2) sleep 0.05 ;; 3|4) sleep 0.1 ;; 5) sleep 0.2 ;; 6) sleep 0.5 ;;
      *) sleep 1 ;;
    esac
    naps=$((naps + 1))
    if [ "$STOPPED" != 0 ] || ! kill -0 "$CHILD" 2>/dev/null; then break; fi
    # Nothing is said of a command in its first second: most end before it.
    [ "$naps" -ge 7 ] || continue
    if [ "$P_TTY" = 1 ]; then
      progress_draw "$log"
    elif [ "$SECONDS" -ge "$next" ]; then
      # What bash says of a write that failed goes nowhere: the watch runs
      # with stderr closed (see run_logged).
      printf '%s\n' "$(progress_say "$log")" || out_gone
      next=$((SECONDS + P_EVERY))
    fi
  done
  progress_clear
}

# What a layer took the last time it ran to its end, kept in one small file
# beside the logs (see TIMES_DIR above). Nothing fancier than that is made
# of it: it is shown as it is, with how that run ended. A file that cannot
# be written or read changes nothing but that.
DUR_FILE="$TIMES_DIR/last-times"
duration_last() {                        # <layer id>: sets P_LAST
  local row res secs
  P_LAST=""
  [ "$PROGRESS" = on ] || return 0
  row="$(grep -F -e "$MODE|$NATIVE|$1|" "$DUR_FILE" 2>/dev/null | tail -n 1)"
  res="$(printf '%s' "$row" | cut -d'|' -f4)"
  secs="$(printf '%s' "$row" | cut -d'|' -f5)"
  case "$secs" in ''|*[!0123456789]*) return 0 ;; esac
  case "$res" in ok|FAIL) ;; *) return 0 ;; esac
  # A decimal number whatever zeros a hand put before it (see P_EVERY).
  secs=$((10#$secs))
  P_LAST=" (last run: $res after $(fmt_secs "$secs"))"
}
duration_keep() {                        # <layer id> <result> <seconds>
  local key="$MODE|$NATIVE|$1" tmp="$DUR_FILE.$$"
  [ "$PROGRESS" = on ] || return 0
  case "$2" in ok|FAIL) ;; *) return 0 ;; esac
  mkdir -p "$(dirname "$DUR_FILE")" 2>/dev/null || return 0
  {
    grep -v -F -e "$key|" "$DUR_FILE" 2>/dev/null
    printf '%s|%s|%s\n' "$key" "$2" "$3"
  } > "$tmp" 2>/dev/null && mv -f "$tmp" "$DUR_FILE" 2>/dev/null
  rm -f "$tmp" 2>/dev/null
  return 0
}

# How a layer's command is started. Three things bash cannot do for it:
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
# 3. A shell that was itself started with the signal of a broken pipe
#    ignored (some CI runners and service managers start their jobs so)
#    hands that on. Tests of the suite count on a pipe that breaks.
#
# as_own_group gives those signals their default back, starts a session of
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
      exec perl -MPOSIX -e 'POSIX::setsid(); $SIG{INT} = "DEFAULT"; $SIG{QUIT} = "DEFAULT"; $SIG{PIPE} = "DEFAULT"; exec { $ARGV[0] } @ARGV; exit 127' -- "$@" ;;
    python3)
      exec python3 -c 'import os, signal, sys
os.setsid()
signal.signal(signal.SIGINT, signal.SIG_DFL)
signal.signal(signal.SIGQUIT, signal.SIG_DFL)
signal.signal(signal.SIGPIPE, signal.SIG_DFL)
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
CHILD="" STOPPED=0 REMOVING=0
run_logged() {                           # <log file> <command...>
  local log="$1" rc
  shift
  # Once the check was told to stop it starts no layer and no command of
  # one. A signal that comes while a command of a layer runs ends that
  # command (on_signal). One that comes between two commands, while this
  # script reads a list or counts the tests of a file, finds no command to
  # tell. The next one was started all the same and nobody was left to stop
  # it, be it the suite of half an hour or the harness. Two things are still
  # done after a stop: the evidence of a harness that was stopped in the
  # bottle is copied out (run_script) and the bottle is removed.
  if [ "$STOPPED" = 1 ]; then
    printf 'check: not started, the check had been told to stop\n' 2>/dev/null > "$log"
    return 143
  fi
  as_own_group "$@" > "$log" 2>&1 < /dev/null &
  CHILD=$!
  # A signal that bash acted on behind the guard above and before the line
  # that notes the command found none to tell and only marked the stop. The
  # command that was started in that moment is told here. It ran to its own
  # end otherwise.
  if [ "$STOPPED" = 1 ]; then tell_child; fi
  if [ "$PROGRESS" = on ]; then
    # Back when the command has ended or a signal has stopped the run. It
    # takes the place of the first wait below and reaps nothing.
    #
    # It runs with stderr closed, as that wait does. A command that a signal
    # killed (a kill -9, a kill for want of memory, a crash) makes bash write
    # a notice of the job, "line 544: 2531888 Killed ...", when it next
    # looks: between two sleeps of the watch, behind the status line that
    # stood on the terminal. The row of the layer says how it ended. Descriptor
    # 9 keeps the real stderr for the one line of this script that goes there
    # while the watch runs (see out_gone). Nothing a layer starts holds it:
    # the layer's command was started above.
    #
    # A check that was started with stderr closed has no stderr to keep. bash
    # 3.2 takes a copy of a closed descriptor for a redirection that failed
    # and does not call the function at all: the check said nothing while a
    # layer ran. So the copy is made only where there is something to copy.
    if true >&2; then
      progress_watch "$log" 9>&2 2>/dev/null
    else
      progress_watch "$log" 2>/dev/null
    fi
    if [ "$STOPPED" = 1 ]; then
      # What a wait that a signal ended would have said: the run was
      # stopped, whatever the command goes on to end with. Taken for a
      # success, a stop while the bottle starts would let the tree be copied
      # in and the harness run before the check says that it was stopped.
      rc=143
    else
      wait "$CHILD" 2>/dev/null
      rc=$?
    fi
  else
    wait "$CHILD" 2>/dev/null
    rc=$?
  fi
  if [ "$STOPPED" = 1 ]; then
    # A signal ended the wait and on_signal passed it on. The command is
    # waited for once more, so a harness on this machine's own daemon gets
    # to remove what it made before the verdict is printed. A second Ctrl-C
    # ends this wait too.
    wait "$CHILD" 2>/dev/null
  fi
  CHILD=""
  progress_plain ""
  return "$rc"
}
# One signal to the running command and everything under it. The group is
# there once the launcher has run. Before that the command alone is told, as
# it is when there is no launcher.
tell_child() {
  kill -TERM -- "-$CHILD" 2>/dev/null || kill -TERM "$CHILD" 2>/dev/null
}
on_signal() {
  if [ "$REMOVING" = 1 ]; then
    # Every layer has ended and has its row. The removal runs in a session
    # of its own and is told nothing, so no volume is left half removed.
    say "  the bottle is being removed. That is not cut short, so wait for it"
    return
  fi
  if [ -n "$CHILD" ]; then
    if [ "$STOPPED" = 0 ]; then
      say "  stopping: the running layer was told to end and gets time to remove what it made. A second Ctrl-C cuts that short"
    fi
    tell_child
  fi
  STOPPED=1
}
trap on_signal INT TERM HUP

# Whatever reads the output of this script can go away while the check runs:
# a "| head" that has its lines, a "| tee" that the Ctrl-C meant for the
# check ended first. A line written into such a pipe is the signal of a
# broken pipe, which ended this shell on the spot: the layer ran on with
# nobody left to stop it and the bottle stayed on the daemon. Since the
# check says where a layer is it writes such lines all the time.
#
# So the signal is caught, by a trap that does nothing: the write fails and
# that is all. It is caught and not ignored: what a shell ignores every
# program it starts ignores too, where a signal it catches is back at its
# default in each of them. say and the line of the progress see the write
# fail. After the first one nothing more is written to the output and one
# line on stderr says so. The check goes on as it would have: a layer runs
# to its end or is stopped by a signal, the bottle is removed and the exit
# status is the verdict.
OUT_GONE=0
out_gone() {
  [ "$OUT_GONE" = 0 ] || return 0
  OUT_GONE=1
  exec > /dev/null
  # The line whose write failed can still stand in the buffer bash writes
  # its own output through: the C library of a Mac keeps what it could not
  # write and writes it with the next line bash prints, wherever that goes.
  # The first run on a Mac had the line of the progress or the head of the
  # table on stderr before the line below. An empty write sends it into
  # /dev/null first. Its format must not be empty: bash 3.2 returns from
  # printf '' before it reaches the flush. A format with an empty argument
  # flushes on bash 3.2 and on bash 5.
  printf '%s' '' 2>/dev/null || :
  GONE_LINE="check: nothing reads the output of this check any more, so no more of it is written. Nothing else changes: its exit status is its verdict and its logs are in $LOGS"
  # The line goes to stderr as it stood. Should that be the same pipe, what
  # bash says of the failed write goes nowhere. While a command is watched
  # stderr is closed and descriptor 9 is the real one (see run_logged). It
  # is open at no other time: the script closes one it was started with.
  { printf '%s\n' "$GONE_LINE" >&9; } 2>/dev/null || printf '%s\n' "$GONE_LINE" >&2 2>/dev/null
  return 0
}
exec 9>&-
trap : PIPE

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

# What the bottle tool said on the way is for the person and not for a log
# nobody opens: that it builds its image first, that a kept bottle was made
# from another image, that a file git does not track stayed behind.
bottle_said() {                          # <log>
  sed -n 's/^bottle: /  the bottle tool: /p' "$1" 2>/dev/null
}
# Why the bottle tool refused, in its own words: the first line it wrote of
# its own. The row of a failed layer carries it, so "not a git checkout" or
# "docker is not on PATH" is read in the table and not looked for in a log.
bottle_refusal() {                       # <log>
  sed -n 's/^bottle: //p' "$1" 2>/dev/null | head -n 1
}

bottle_prepare() {
  local cap was_there=0 why
  case "$BOTTLE_STATE" in up) return 0 ;; failed) return 1 ;; esac
  if [ ! -f "$BOTTLE" ]; then
    BOTTLE_STATE=failed BOTTLE_WHY="test/e2e/bottle.sh is not in this tree"
    return 1
  fi
  if bottle_exists; then was_there=1; fi
  # Told to stop before anything was started, be it while the bottles were
  # listed: no bottle is made and none is this run's to remove.
  if [ "$STOPPED" = 1 ]; then
    BOTTLE_STATE=failed BOTTLE_WHY="stopped by a signal before the bottle was started"
    return 1
  fi
  if [ "$was_there" = 1 ] && [ "$KEEP_BOTTLE" != 1 ]; then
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
  progress_plain "starting the bottle"
  if ! run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; then
    why="$(bottle_refusal "$LOGS/bottle-up.out")"
    BOTTLE_STATE=failed BOTTLE_WHY="the bottle did not start${why:+: $why}. See $LOGS/bottle-up.out"
    return 1
  fi
  bottle_said "$LOGS/bottle-up.out"
  # The bottle tool copies the files git tracks and refuses a tree that is
  # no git checkout. A file that was not added yet stays behind, which the
  # tool says and bottle_said passes on.
  progress_plain "copying this tree into the bottle"
  if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli; then
    why="$(bottle_refusal "$LOGS/bottle-push.out")"
    BOTTLE_STATE=failed BOTTLE_WHY="this tree could not be copied into the bottle${why:+: $why}. See $LOGS/bottle-push.out"
    return 1
  fi
  bottle_said "$LOGS/bottle-push.out"
  # A new bottle holds no box image, so the harness would build one inside
  # it at every check: Debian's mirrors, the npm registry and GHCR each
  # time. When this machine's daemon holds the harness's own image it is
  # copied in. The harness reads the labels of the image it finds and
  # builds anyway when that image was not built from this tree's docker/,
  # so a stale copy costs time and never a wrong result. A daemon with no
  # such image is the common case and no failure: the bottle tool says so
  # and the harness builds.
  if [ "$was_there" = 0 ] && [ "$STOPPED" = 0 ]; then
    progress_plain "copying the box image of this machine into the bottle"
    if run_logged "$LOGS/bottle-seed.out" bash "$BOTTLE" seed "$BNAME"; then
      say "  the box image this machine's daemon holds was copied into the bottle"
    fi
  fi
  # A signal while the box image was copied ended the copy. A copy that
  # failed is no failure, so the harness was started all the same with nobody
  # left to stop it: the cases ran to their end, six minutes on a Mac, behind
  # the line that says the layer was told to end.
  if [ "$STOPPED" = 1 ]; then
    BOTTLE_WHY="stopped by a signal while the bottle was made ready"
    return 1
  fi
  return 0
}
bottle_remove() {
  local pid
  [ "$BOTTLE_OURS" = 1 ] || return 0
  if [ "$KEEP_BOTTLE" = 1 ] && [ "$STOPPED" = 0 ]; then
    say "  the bottle $BNAME is left up (--keep-bottle). Remove it with: test/e2e/bottle.sh down $BNAME"
    return 0
  fi
  # In a session of its own, as a layer is: a Ctrl-C typed while the bottle
  # is removed goes to this script alone and never to the removal, which it
  # would stop between the container and the volume. A signal ends a wait
  # and not the removal, so the wait is taken up again until it has ended.
  REMOVING=1
  as_own_group bash "$BOTTLE" down "$BNAME" > "$LOGS/bottle-down.out" 2>&1 < /dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do wait "$pid" 2>/dev/null; done
  REMOVING=0
  # Judged by the tool's own last word, which it prints after the volume
  # went. The status of a wait that a signal may have ended says nothing.
  if ! grep -q ' removed$' "$LOGS/bottle-down.out" 2>/dev/null; then
    say "  ! the bottle $BNAME could not be removed, see $LOGS/bottle-down.out. Its container or its volume may still be on your daemon. Remove them with: test/e2e/bottle.sh down $BNAME"
  fi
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
  progress_plain "portlint reads the test scripts"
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
    progress_plain "shellcheck reads ${#files[@]} scripts"
    run_logged "$LOGS/lint-shellcheck.out" shellcheck --shell=bash --severity=error "${files[@]}" || rc=$?
    if [ "$rc" != 0 ]; then
      L_RESULT=FAIL L_DETAIL="shellcheck found errors, see lint-shellcheck.out"
    fi
  else
    L_DETAIL="$L_DETAIL. shellcheck is not installed here"
  fi
}

# The counts of a bats run that printed TAP lines: passed, failed, skipped
# and, of the skipped, those skipped for a missing tool. bats writes a
# skipped test as an "ok" line. It is never counted as passed here.
tap_counts() {                           # <log>
  local ok bad skip tool
  ok="$(grep -c '^ok ' "$1" 2>/dev/null || true)"
  bad="$(grep -c '^not ok ' "$1" 2>/dev/null || true)"
  skip="$(grep -c '^ok .*# skip' "$1" 2>/dev/null || true)"
  tool="$(grep '^ok .*# skip' "$1" 2>/dev/null | grep -cE "$TOOL_SKIPS" || true)"
  printf '%s %s %s %s' "$((${ok:-0} - ${skip:-0}))" "${bad:-0}" "${skip:-0}" "${tool:-0}"
}
# Why tests said they skipped, each reason once.
skip_reasons() {                         # <log>
  sed -n 's/^ok .*# skip *//p' "$1" 2>/dev/null | LC_ALL=C sort -u | tr '\n' ';' | sed -e 's/;$//' -e 's/;/. /g'
}

l_unit() {
  local rc=0 f counts ok bad skip tool line over budget
  local files=()
  L_WHERE=here
  budget="$(skip_budget)"
  if [ "$MODE" = full ]; then
    # The suite fails by itself when more tests skipped for a missing tool
    # than the number it is handed. Without that number it would not.
    progress_suite
    # The rows of each file are read below and by the terminal layer: with
    # TEST_SHOW_TIMES=1 from the caller each would end in its seconds.
    run_logged "$LOGS/unit.out" env -u TEST_SHOW_TIMES "TEST_MAX_SKIPPED=$budget" "$REPO/test.sh" || rc=$?
    line="$(strip_ansi < "$LOGS/unit.out" | grep -E '^ *[0-9]+ total ' | tail -n 1 | sed 's/^ *//')"
    over="$(strip_ansi < "$LOGS/unit.out" | grep -E 'skipped for a missing tool, budget is' | tail -n 1 | sed 's/^ *//')"
    if [ -z "$line" ]; then
      L_RESULT=FAIL L_DETAIL="./test.sh ended with $rc and printed no summary, see unit.out"
    elif [ "$rc" != 0 ]; then
      L_RESULT=FAIL L_DETAIL="$line${over:+. $over}"
    else
      L_RESULT=ok L_DETAIL="$line"
    fi
    return
  fi
  # ui_kit.bats holds the screen kit, the engine the egress editor is drawn
  # by. Its tests of the region stood in egress_ui.bats until the kit got a
  # file of its own, so the quick check keeps running them where the tree
  # has that file.
  for f in "$REPO"/test/unit/egress_*.bats "$REPO"/test/unit/ui_kit.bats "$REPO"/test/unit/e2e_*.bats; do
    [ -f "$f" ] || continue
    # The terminal files belong to the next layer.
    case " $PTY_FILES " in *" $(basename "$f" .bats) "*) continue ;; esac
    files+=("$f")
  done
  # Checked before the array is read: bash 3.2 takes an empty one for unset.
  if [ "${#files[@]}" -eq 0 ]; then
    L_RESULT=FAIL L_DETAIL="no egress unit files under test/unit"
    return
  fi
  progress_tap "${files[@]}"
  run_logged "$LOGS/unit.out" env -u TEST_SHOW_TIMES "$REPO/test.sh" "${files[@]}" || rc=$?
  counts="$(tap_counts "$LOGS/unit.out")"
  # shellcheck disable=SC2086
  set -- $counts
  ok="$1" bad="$2" skip="$3" tool="$4"
  if [ "$rc" != 0 ] || [ "$bad" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$ok passed, $bad failed in ${#files[@]} egress files (ended with $rc)"
  elif [ "$ok" = 0 ]; then
    L_RESULT=FAIL L_DETAIL="no test ran, $skip skipped, see unit.out"
  elif [ "$tool" -gt "$budget" ]; then
    # The files were handed to bats itself, where nobody counts skips. So
    # the suite's own rule is applied here: a test skipped for a missing
    # tool is coverage lost on this machine and not a pass.
    L_RESULT=FAIL L_DETAIL="$ok passed, but $tool skipped for a missing tool (allowed: $budget): $(skip_reasons "$LOGS/unit.out")"
  else
    L_RESULT=ok L_DETAIL="$ok passed in ${#files[@]} egress files"
    if [ "$skip" != 0 ]; then
      L_DETAIL="$L_DETAIL, $skip skipped and not counted ($(skip_reasons "$LOGS/unit.out"))"
    fi
  fi
}

l_pty() {
  local rc=0 f n counts ok bad skip line why="" detail="" names=""
  local files=()
  L_WHERE=here
  if [ ! -f "$REPO/test/unit/egress_pty.bats" ]; then
    L_RESULT=FAIL L_DETAIL="test/unit/egress_pty.bats is not in this tree"
    return
  fi
  for n in $PTY_FILES; do
    if [ -f "$REPO/test/unit/$n.bats" ]; then
      files+=("$REPO/test/unit/$n.bats")
      names="$names${names:+ and }$n"
    fi
  done
  if [ "$MODE" = full ] && [ -n "$(result_of unit)" ] && [ "$(result_of unit)" != - ]; then
    # The whole suite ran them. Read the row of each and do not run it
    # twice. A row is "name (N passed)", with "(N skipped)" after it when
    # tests skipped, or "name (N passed, N failed)". A skipped terminal test
    # drove no terminal, so its row fails the layer as a failed one does.
    for f in "${files[@]}"; do
      n="$(basename "$f" .bats)"
      line="$(strip_ansi < "$LOGS/unit.out" | grep -E "[[:space:]]${n}[[:space:]]+\\(" | tail -n 1 \
        | sed -e 's/^[^(]*(\(.*\))[[:space:]]*$/\1/' -e 's/)[[:space:]]*(/, /')"
      case "$line" in
        "") why="the suite printed no row for $n" ;;
        *failed*) why="$n: $line" ;;
        *skipped*) why="$n: $line. A skipped terminal test drove no terminal" ;;
        "0 passed"*) why="$n: no test ran" ;;
      esac
      if [ -n "$why" ]; then break; fi
      detail="$detail${detail:+, }$line in $n"
    done
    if [ -n "$why" ]; then
      L_RESULT=FAIL L_DETAIL="$why (inside the unit run)"
    else
      L_RESULT=ok L_DETAIL="$detail (inside the unit run)"
    fi
    return
  fi
  progress_tap "${files[@]}"
  run_logged "$LOGS/pty.out" env -u TEST_SHOW_TIMES "$REPO/test.sh" "${files[@]}" || rc=$?
  counts="$(tap_counts "$LOGS/pty.out")"
  # shellcheck disable=SC2086
  set -- $counts
  ok="$1" bad="$2" skip="$3"
  if [ "$rc" != 0 ] || [ "$bad" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$ok passed, $bad failed in $names (ended with $rc)"
  elif [ "$skip" != 0 ]; then
    L_RESULT=FAIL L_DETAIL="$ok passed, but $skip tests were skipped and drove no terminal ($(skip_reasons "$LOGS/pty.out")), see pty.out"
  elif [ "$ok" = 0 ]; then
    L_RESULT=FAIL L_DETAIL="no test ran, see pty.out"
  else
    L_RESULT=ok L_DETAIL="$ok passed in $names"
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
  local id="$1" script="$2" place="$3" args="$4" rc=0 line native=0 assume=1 inlogs only=""
  if [ ! -f "$SELF_DIR/$script" ]; then
    # A layer that was asked for and has no script proved nothing. That is
    # a failure and never a row that reads as left out: a script that was
    # renamed or lost would otherwise be a green check for good.
    L_RESULT=FAIL L_DETAIL="test/e2e/$script is not in this tree, so nothing of this layer was proven" L_WHERE=-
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
  # The cases the script is asked for, for the progress: the ids after
  # --only, or every case of its list.
  case "$args" in *"--only "*) only="${args##*--only }"; only="${only%% *}" ;; esac
  if [ "$native" = 1 ]; then
    L_WHERE=native
    progress_cases "$script" "$only"
    # shellcheck disable=SC2086
    run_logged "$LOGS/$id.out" bash "$SELF_DIR/$script" $args || rc=$?
  else
    L_WHERE="bottle"
    if ! bottle_prepare; then
      L_RESULT=FAIL L_DETAIL="$BOTTLE_WHY"
      return
    fi
    progress_cases "$script" "$only"
    # Told to stop while the script was asked for its list: it is not
    # started and no evidence of a run is looked for in the bottle. The loop
    # of the layers gives the row its words.
    if [ "$STOPPED" = 1 ]; then return; fi
    run_logged "$LOGS/$id.out" bash "$BOTTLE" exec "$BNAME" "cd cli && ./test/e2e/$script $args" || rc=$?
    if [ "$rc" != 0 ]; then
      # The evidence of a failed run, out of the bottle before it is removed.
      # A script names its evidence on a line "  logs: <dir>". The last one
      # counts. A script cut short before that line used the harness's place.
      # A run that a signal stopped is a failed run here: what it had done is
      # copied out too, the one thing the check still starts after a stop
      # besides the removal of the bottle.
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

l_facts() {
  local rc=0 vmm share why
  L_WHERE=here
  if [ ! -f "$SELF_DIR/host-facts.sh" ]; then
    L_RESULT=FAIL L_DETAIL="test/e2e/host-facts.sh is not in this tree"
    return
  fi
  progress_plain "host-facts.sh reads the engine facts"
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
  if [ "${vmm:-unknown}" = unknown ] && [ "${share:-unknown}" = unknown ]; then
    # The script ran and read neither fact: no Docker Desktop settings file
    # on this machine (every Linux host), or one whose keys it does not
    # know. A layer that read nothing proved nothing. Its row reads as one
    # that did not run and is never counted as ok.
    why="$(awk -F'\t' '$1 == "vm manager" { print $3 }' "$LOGS/host-facts.tsv")"
    L_RESULT=- L_DETAIL="neither the VM manager nor the file sharing kind could be read here (${why:-host-facts.sh gave no reason}), so this layer proved nothing"
    return
  fi
  L_RESULT=ok L_DETAIL="vm manager: ${vmm:-unknown}, file sharing: ${share:-unknown}"
}

# ── The run ──────────────────────────────────────────────────────────────────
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
  P_ID="$id" P_T0=$t0
  duration_last "$id"
  "l_$id"
  if [ "$STOPPED" = 1 ]; then
    L_RESULT=stop L_DETAIL="stopped by a signal"
  fi
  record "$id" "${L_RESULT:-FAIL}" "$((SECONDS - t0))" "${L_WHERE:--}" "${L_DETAIL:-the layer set no result}"
  if [ "$PROGRESS" = on ]; then
    # How the layer ended, at once. The table below says it again in its
    # own form, which this line does not have: nothing that reads a row of
    # the table reads this.
    how="${L_RESULT:-FAIL}"
    if [ "$how" = - ]; then how="not counted"; fi
    say "  ended   $id: $how after $(fmt_secs "$((SECONDS - t0))"). ${L_DETAIL:-the layer set no result}"
  fi
  duration_keep "$id" "${L_RESULT:-FAIL}" "$((SECONDS - t0))"
done

bottle_remove

# ── The table ────────────────────────────────────────────────────────────────
say ""
# The head goes through say. Written by a printf of this shell, it met a
# reader that left at the empty line above it with a word of bash on stderr:
# "printf: write error: Broken pipe".
say "$(printf '  %-7s %-6s %6s  %-7s %s' "layer" "result" "time" "where" "what it said")"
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

# One line of the harness's output for a person to read, with what it has
# to say. This script prints it and does not judge it.
mac_line() {                             # <a case id, or a text of the line> <what it has to say>
  local line
  case "$1" in
    E[0-9]*) line="$(strip_ansi < "$LOGS/real.out" 2>/dev/null | grep -E "^[A-Za-z]+ +$1 " | tail -n 1)" ;;
    *) line="$(strip_ansi < "$LOGS/real.out" 2>/dev/null | grep -F -e "$1" | tail -n 1)" ;;
  esac
  line="$(printf '%s' "$line" | sed 's/^ *//')"
  say "         ${line:-(real.out has no such line: $1)}"
  say "           $2"
}

# The Mac run is off the list only when this very run was it and both of its
# halves passed: prove-bites and the harness, on this machine's own daemon,
# on macOS, in the full check. A harness that passed beside a prove-bites
# that failed or was left out is not that run.
MAC_RUN=0
if [ "$MODE" = full ] && [ "$NATIVE" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ] \
  && [ "$(result_of bites)" = ok ] && [ "$(result_of real)" = ok ]; then
  MAC_RUN=1
fi
say ""
say "  Still for a person (the numbers are the items of test/e2e/COVERAGE.md):"
printf '%s\n' "$PERSON" | while IFS='|' read -r item cond text; do
  [ -n "$item" ] || continue
  if [ "$cond" = mac-run ] && [ "$MAC_RUN" = 1 ]; then
    say "    $item. prove-bites and the harness passed on this Mac in this run. Three lines of $LOGS/real.out are still yours to read:"
    mac_line "validated line" "it has to say: as shipped (desktop-macos is on it)"
    mac_line E77 "it has to carry no remark about the box user being root"
    mac_line E62 "it should say: same container"
    continue
  fi
  say "    $item. $text"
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
