#!/usr/bin/env bash
# shellcheck disable=SC2317,SC2016
# (The cases are functions called by name, "c_$id", which shellcheck reads as
# code nobody reaches. The seeds and the facts are shell text kept in single
# quotes on purpose.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/bsd-leg.sh: the tree run by bash 3.2.57 and FreeBSD's tools, without
# a Mac. It answers one question before anything is pushed: is there a GNU-ism
# in what a Mac will run?
#
#   ./test/e2e/bottle.sh run e2e test/e2e/bsd-leg.sh            the quick set
#   ./test/e2e/bottle.sh run e2e test/e2e/bsd-leg.sh --full --assume-validated
#
# It builds the image under lib/bsd-userland/ (Chimera Linux: FreeBSD's sed,
# stat, date, mktemp, wc, grep, find, tr and xargs, the one true awk, bsdtar,
# with bash 3.2.57 built from source and the tools a Mac lacks removed), copies
# the tree in and runs the unit files, the terminal tests and, with --full, the
# real-engine harness and its bite proofs there, by the commands a Mac runs.
#
# IT PULLS AN IMAGE UNDER A REAL NAME (chimeralinux/chimera) and its last two
# cases start cages on the engine. It refuses to run unless the file
# /etc/cleat-e2e-owned-engine exists, which says the engine was made for a
# test. A bottle (test/e2e/bottle.sh) has that file. A CI job on a throwaway
# runner creates it in a step.
#
# What a green run says: nothing the tests ran needed a flag a BSD tool
# refuses, an unpadded count from wc, a date or stat format FreeBSD does not
# take, a tool a Mac lacks (timeout, flock, md5sum) or a bash newer than 3.2.
#
# What it cannot say, because the leg is not a Mac:
#   - The kernel is Linux. uname says so, so every `_is_macos` branch of the
#     CLI stays dark. So do Docker Desktop, VirtioFS and the Keychain.
#   - The file system tells File from file. APFS does not.
#   - The regex library is musl's. `\+`, `\|` and `\?` in a basic pattern,
#     `\s` and a `\n` in a sed replacement all work there. Apple's sed takes
#     none of the first three.
#   - FreeBSD's tools are newer than Apple's and take more: `date +%N`,
#     `find -printf`, `realpath -m`, `sed -r` and awk's gensub all work there.
#     Whether a Mac takes one of them depends on its macOS.
#   - ps is procps, not the BSD one.
# A GNU-ism of those kinds can pass here and fail on a Mac. The first Mac run
# stays necessary. This leg makes it shorter.
#
# What fails here and would not on a Mac is listed, one line each with its
# reason, in lib/bsd-userland/known-noise.txt. Such a test is reported as
# known and never fails the run. A skip that file does not list fails the
# run, because a skipped test reads as green.
#
# Written for bash 3.2 like its neighbours. It has run under bash 5.2 and
# under bash 3.2.57, always on the Linux engine host of a bottle.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
USERLAND_DIR="$SELF_DIR/lib/bsd-userland"
NOISE_FILE="$USERLAND_DIR/known-noise.txt"
OWNED_MARK="/etc/cleat-e2e-owned-engine"
ROOT_MARK=".cleat-e2e-bsd-root"
LEG_LABEL="sh.cleat.e2e-bsd-leg"
LEG_PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
LEG_TMPDIR="/var/folders/bsd/leg/T/"
FILE_BOUND="${CLEAT_E2E_BSD_FILE_BOUND:-2400}"
REAL_BOUND="${CLEAT_E2E_BSD_REAL_BOUND:-3600}"
REAL_HOME="${HOME:-}"

# id | set | what it proves
#   set: quick  runs by default
#        full   runs with --full, or when --only names it
# The table sits in single quotes, so no title may hold an apostrophe.
CASES='
B01|quick|the userland is FreeBSD tools on bash 3.2.57 and holds nothing a Mac lacks
B02|quick|a planted GNU-ism fails its test there and the same test passes without it
B03|quick|egress-real.sh lists its cases there as it does on this host
B10|quick|unit: helpers.bats and config.bats
B11|quick|unit: the egress files but for the two of the editor
B12|quick|unit: smoke.bats, the real binary under strict mode
B13|quick|terminal: egress_pty.bats and pty_screens.bats, the real binary in a pseudo-terminal
B20|full|unit: every other file of the suite, egress_ui.bats among them
B30|full|real engine: egress-real.sh there, run by bash 3.2 and BSD tools against this engine
B31|full|real engine: prove-bites.sh there, the harness against broken copies of the CLI
'

# The GNU-isms case B02 plants, one at a time, in a copy of bin/cleat.
# name | bats file | words of the one test that guards the line
# The words go to bats -f, which reads a regex: letters, digits and spaces only.
SEEDS='
stat|helpers|sizes a regular file and reads a FIFO
date|accounts|the reset clock ignores a file named like the epoch
wc|provision|records a 4-col row and prints both approval lines
'

# The whole line a seed replaces and the line it leaves. Each new line is what
# somebody on Linux would write: it works with GNU tools and not with BSD ones.
seed_lines() {                           # <name>
  case "$1" in
    stat)
      SEED_OLD='  z="$(stat -L -c %s "$1" 2>/dev/null || stat -L -f %z "$1" 2>/dev/null || echo "")"'
      SEED_NEW='  z="$(stat -L -c %s "$1" 2>/dev/null || echo "")"' ;;
    date)
      SEED_OLD='  out="$( (cd / && date -r "$e" +%H:%M) 2>/dev/null || true)"'
      SEED_NEW='  out="$(date -d "@$e" +%H:%M 2>/dev/null || true)"' ;;
    wc)
      SEED_OLD='    setup_count="$(_read_setup_from_file "$caps_file" "$box" | wc -l | tr -d '"' '"')"'
      SEED_NEW='    setup_count="$(_read_setup_from_file "$caps_file" "$box" | wc -l)"' ;;
    *) return 1 ;;
  esac
}

# The cases of egress-real.sh that wait on a clock in the relay's self-healing.
# B30 leaves them out unless --real-only names them: they are 445 s of 775.
REAL_SLOW="E76 E78 E79 E80 E84"

usage() {
  cat <<'EOF'
test/e2e/bsd-leg.sh: the tree under bash 3.2.57 and FreeBSD's tools.

  --list               print the case ids and what each proves
  --check              touch nothing: see that every line of the noise list
                       names a test the tree has and that every planted line
                       of case B02 still finds its one line of bin/cleat
  --only <ids>         run a subset (comma or space separated)
  --full               add the cases marked full: the rest of the unit suite,
                       the real-engine harness and its own bite proofs
  --jobs <n>           unit files run at once, each in a container of its own
                       (default 3, at most 8)
  --tree <dir>         the tree to copy in and test (default: the one this
                       script sits in)
  --assume-validated   handed to egress-real.sh and prove-bites.sh in cases B30
                       and B31, for an engine the shipped CLI does not list as
                       validated
  --real-only <ids>    the cases of egress-real.sh that B30 runs (default:
                       every case but the five that wait on a clock)
  --keep               leave the containers and the copy for a look around
  --rmi                remove the userland image afterwards
  --help

Environment:
  CLEAT_E2E_BSD_ROOT          where the copy, HOME and the logs live
                              (default ~/.cleat-e2e-bsd)
  CLEAT_E2E_BSD_IMAGE         run in this image as it is and build nothing
  CLEAT_E2E_BSD_FILE_BOUND    seconds one bats file may take (default 2400)
  CLEAT_E2E_BSD_REAL_BOUND    seconds case B30 or B31 may take (default 3600)
  CLEAT_E2E_ASSUME_VALIDATED  1 is the same as --assume-validated

It refuses to run where /etc/cleat-e2e-owned-engine is missing.
Exit status: 0 when every case run is ok or known, 1 when one failed, 2 on a
usage error or a refusal. The last line starts with PASS: or FAIL:.
EOF
}

say()  { printf '%s\n' "$*"; }
die()  { printf '\nbsd-leg: %s\n' "$*" >&2; exit 2; }

# A command with a time limit, without timeout(1), which macOS does not have.
# When the limit is met the file <mark> is written first. The watchdog looks
# at the command once a second and ends with it, so a run that is stopped
# leaves no sleeper behind to signal a stranger's process an hour later.
bounded() {                              # <secs> <mark> <command...>
  local secs="$1" mark="$2" pid wd rc
  shift 2
  "$@" &
  pid=$!
  (
    i=0
    while [ "$i" -lt "$secs" ]; do
      kill -0 "$pid" 2>/dev/null || exit 0
      sleep 1
      i=$((i + 1))
    done
    : > "$mark"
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
OPT_LIST=0 OPT_CHECK=0 OPT_FULL=0 OPT_KEEP=0 OPT_RMI=0 OPT_ONLY="" OPT_JOBS=3 OPT_REAL_ONLY=""
OPT_ASSUME="${CLEAT_E2E_ASSUME_VALIDATED:-0}"
TREE_SRC="$REPO"
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --full) OPT_FULL=1 ;;
    --keep) OPT_KEEP=1 ;;
    --rmi) OPT_RMI=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --real-only) [ $# -ge 2 ] || die "--real-only needs case ids"; OPT_REAL_ONLY="$OPT_REAL_ONLY $2"; shift ;;
    --real-only=*) OPT_REAL_ONLY="$OPT_REAL_ONLY ${1#--real-only=}" ;;
    --jobs) [ $# -ge 2 ] || die "--jobs needs a number"; OPT_JOBS="$2"; shift ;;
    --jobs=*) OPT_JOBS="${1#--jobs=}" ;;
    --tree) [ $# -ge 2 ] || die "--tree needs a directory"; TREE_SRC="$2"; shift ;;
    --tree=*) TREE_SRC="${1#--tree=}" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done
case "$OPT_JOBS" in
  [1-8]) ;;
  *) die "--jobs takes a number from 1 to 8, not: $OPT_JOBS" ;;
esac

IDS=() ; SETS=() ; TITLES=()
while IFS='|' read -r c_id c_set c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); SETS+=("$c_set"); TITLES+=("$c_title")
done <<EOF
$CASES
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if [ "${SETS[$i]}" = full ]; then
      printf '%s  %s  (with --full)\n' "${IDS[$i]}" "${TITLES[$i]}"
    else
      printf '%s  %s\n' "${IDS[$i]}" "${TITLES[$i]}"
    fi
    i=$((i + 1))
  done
  exit 0
fi

OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"
OPT_REAL_ONLY="$(printf '%s' "$OPT_REAL_ONLY" | tr ',' ' ')"
for want in $OPT_ONLY; do
  found=0
  for c_id in "${IDS[@]}"; do [ "$c_id" = "$want" ] && found=1; done
  [ "$found" = 1 ] || die "no such case: $want (see --list)"
done
case "$OPT_REAL_ONLY" in *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789\ ]*) die "--real-only takes case ids of egress-real.sh" ;; esac
selected() {                             # <id> <set>
  if [ -n "${OPT_ONLY// /}" ]; then
    case " $OPT_ONLY " in *" $1 "*) return 0 ;; esac
    return 1
  fi
  [ "$2" = quick ] && return 0
  [ "$OPT_FULL" = 1 ] && return 0
  return 1
}

[ -d "$TREE_SRC" ] || die "no such tree: $TREE_SRC"
TREE_SRC="$(cd "$TREE_SRC" && pwd)"
[ -f "$NOISE_FILE" ] || die "the noise list is missing: $NOISE_FILE"

# ── What is noise ────────────────────────────────────────────────────────────
# kind | file | text | why
#   fail | <bats file> | <the test's whole name>   | why it fails here and not on a Mac
#   skip | <bats file or *> | <words of the skip reason> | why a Mac skips it too
NK=() ; NF=() ; NT=() ; NW=()
while IFS='|' read -r n_kind n_file n_text n_why; do
  case "$n_kind" in ""|"#"*) continue ;; esac
  case "$n_kind" in
    fail|skip) ;;
    *) die "known-noise.txt: a line starts with '$n_kind', not fail or skip" ;;
  esac
  if [ -z "$n_file" ] || [ -z "$n_text" ] || [ -z "$n_why" ]; then
    die "known-noise.txt: the line for '$n_text' needs four fields"
  fi
  NK+=("$n_kind"); NF+=("$n_file"); NT+=("$n_text"); NW+=("$n_why")
done < "$NOISE_FILE"

noise_fail() {                           # <file> <test name>: is this failure listed
  local k=0
  while [ "$k" -lt "${#NK[@]}" ]; do
    if [ "${NK[$k]}" = fail ] && [ "${NF[$k]}" = "$1" ] && [ "${NT[$k]}" = "$2" ]; then return 0; fi
    k=$((k + 1))
  done
  return 1
}
noise_skip() {                           # <file> <skip reason>: is this skip listed
  local k=0
  while [ "$k" -lt "${#NK[@]}" ]; do
    if [ "${NK[$k]}" = skip ]; then
      if [ "${NF[$k]}" = "*" ] || [ "${NF[$k]}" = "$1" ]; then
        case "$2" in *"${NT[$k]}"*) return 0 ;; esac
      fi
    fi
    k=$((k + 1))
  done
  return 1
}


# ── --check: the lists against the tree, with no engine ──────────────────────
# A test renamed or a line of bin/cleat reshaped leaves a list stale. That
# shows here, in a unit test on every machine, before it shows in a bottle.
if [ "$OPT_CHECK" = 1 ]; then
  [ -f "$TREE_SRC/bin/cleat" ] || die "no CLI at $TREE_SRC/bin/cleat"
  bad=0 n_noise=0 n_seeds=0
  k=0
  while [ "$k" -lt "${#NK[@]}" ]; do
    n_noise=$((n_noise + 1))
    if [ "${NK[$k]}" = fail ]; then
      if ! grep -q -F -x -- "@test \"${NT[$k]}\" {" "$TREE_SRC/test/unit/${NF[$k]}.bats" 2>/dev/null; then
        say "known-noise.txt names a test the tree does not have: ${NF[$k]}.bats: ${NT[$k]}"
        bad=$((bad + 1))
      fi
    elif [ "${NF[$k]}" != "*" ] && [ ! -f "$TREE_SRC/test/unit/${NF[$k]}.bats" ]; then
      say "known-noise.txt names a file the tree does not have: ${NF[$k]}.bats"
      bad=$((bad + 1))
    fi
    k=$((k + 1))
  done
  while IFS='|' read -r s_name s_file s_words; do
    [ -n "$s_name" ] || continue
    n_seeds=$((n_seeds + 1))
    if ! seed_lines "$s_name"; then say "seed $s_name has no lines"; bad=$((bad + 1)); continue; fi
    n="$(E2E_OLD="$SEED_OLD" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$TREE_SRC/bin/cleat")"
    if [ "$n" != 1 ]; then
      say "seed $s_name: the line it replaces is in bin/cleat $n times, not once. Rewrite it in seed_lines"
      bad=$((bad + 1))
    fi
    n="$(grep -c -- "^@test \".*$s_words" "$TREE_SRC/test/unit/$s_file.bats" 2>/dev/null || true)"
    if [ "$n" != 1 ]; then
      say "seed $s_name: its words name ${n:-0} tests of $s_file.bats, not one: $s_words"
      bad=$((bad + 1))
    fi
  done <<EOF
$SEEDS
EOF
  if [ "$bad" != 0 ]; then
    say "FAIL: $bad of the $n_noise noise lines and $n_seeds seeds no longer fit $TREE_SRC"
    exit 1
  fi
  say "PASS: $n_noise noise lines and $n_seeds seeds fit $TREE_SRC"
  exit 0
fi

# ── Before anything is created ───────────────────────────────────────────────
[ -f "$OWNED_MARK" ] || die "refused: $OWNED_MARK is missing.
  This script pulls the image chimeralinux/chimera under its real name, builds
  one from it and, in its last two cases, starts cages on the engine. It runs only
  on an engine made for a test. Run it in a bottle:
    ./test/e2e/bottle.sh run e2e test/e2e/bsd-leg.sh"
[ -f "$TREE_SRC/bin/cleat" ] || die "no CLI at $TREE_SRC/bin/cleat"
[ -d "$TREE_SRC/test/unit" ] || die "no test/unit under $TREE_SRC"
[ -x "$TREE_SRC/test/bats/bin/bats" ] || die "bats is missing under $TREE_SRC/test/bats.
  Run: git submodule update --init --recursive"
[ -f "$TREE_SRC/test/test_helper/bats-assert/load.bash" ] || die "bats-assert is missing under $TREE_SRC/test/test_helper.
  Run: git submodule update --init --recursive"
for f in Dockerfile build-bash32.sh locale known-noise.txt; do
  [ -f "$USERLAND_DIR/$f" ] || die "the userland recipe is incomplete: $USERLAND_DIR/$f"
done
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
[ -n "$REAL_HOME" ] || die "HOME is not set"
LEG_UID="$(id -u)"
LEG_GID="$(id -g)"
[ "$LEG_UID" != 0 ] || die "run it as a user, not as root: the tests behave differently for root
  and the leg runs them as the user who started it"

ROOT="${CLEAT_E2E_BSD_ROOT:-$REAL_HOME/.cleat-e2e-bsd}"
case "$ROOT" in
  /*) ;;
  *) die "CLEAT_E2E_BSD_ROOT must be an absolute path: $ROOT" ;;
esac
case "$ROOT" in
  *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-]*) die "CLEAT_E2E_BSD_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;;
esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_BSD_ROOT must be a directory of its own, not $ROOT" ;;
esac
# The root is wiped between runs, so it is only ever a directory this script
# made: new, empty, or carrying the mark an earlier run left.
if [ -e "$ROOT" ]; then
  if [ ! -d "$ROOT" ] || [ -L "$ROOT" ]; then die "CLEAT_E2E_BSD_ROOT is not a plain directory: $ROOT"; fi
  if [ ! -f "$ROOT/$ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "CLEAT_E2E_BSD_ROOT exists, is not empty and was not made by this script: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$ROOT_MARK" || die "cannot write in $ROOT"

if [ -z "${DOCKER_HOST:-}" ]; then
  _ep="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
  case "$_ep" in unix://*) export DOCKER_HOST="$_ep" ;; esac
fi
docker version --format '{{.Server.Version}}' >/dev/null 2>&1 || die "the Docker daemon does not answer"

# One run per root at a time.
LOCK="$ROOT/.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  _lp="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$_lp" ] && kill -0 "$_lp" 2>/dev/null; then
    die "another run (pid $_lp) holds $ROOT"
  fi
  rm -rf "$LOCK"
  mkdir "$LOCK" || die "cannot take the lock in $ROOT"
fi
printf '%s\n' "$$" > "$LOCK/pid"

RUN_ID="$(date -u +%Y%m%d-%H%M%S)-$$"
TREE="$ROOT/tree"
SEEDED="$ROOT/seeded"
LEG_HOME="$ROOT/home"
LOGS="$ROOT/logs/$RUN_ID"
UNIT="$LOGS/unit"
CN="cleat-e2e-bsd-$$"
CN_ENGINE="$CN-engine"
LANES=""
LANE_PIDS=""
REAL_STARTED=0 REAL_DONE=0
# 1 until the run is past its guards: before that nothing here is its to remove.
TORN_DOWN=1
mkdir -p "$UNIT" || die "cannot create the logs directory under $ROOT"

# ── The leg ──────────────────────────────────────────────────────────────────
# One command line, run by the leg's bash 3.2 in <dir> of container <name>, as
# the user who started this script, with the environment a Mac hands a shell:
# a TMPDIR that ends in a slash and sits behind a link, no LANG (which musl
# reads as UTF-8, the locale of a Mac's Terminal).
leg_in() {                               # <container> <dir> <command line>
  docker exec -i -u "$LEG_UID:$LEG_GID" \
    -e "HOME=$LEG_HOME" -e USER=mac -e LOGNAME=mac -e TERM=xterm-256color \
    -e "PATH=$LEG_PATH" -e "TMPDIR=$LEG_TMPDIR" \
    -e "CLEAT_E2E_ASSUME_VALIDATED=$OPT_ASSUME" \
    -w "$2" "$1" /bin/bash -c "$3"
}

copy_tree() {                            # <from> <to>
  rm -rf "$2"
  mkdir -p "$2" || return 1
  tar -C "$1" --exclude=.git --exclude=.test-suite.lock -cf - . | tar -xf - -C "$2"
}

# A leg container. It gets the root at the same path as here and nothing else
# of this machine. With <socket> it also gets the engine's socket and the
# engine's own host name, which is how the CLI tells a local engine.
start_leg() {                            # <name> [socket]
  local name="$1" sock="${2:-}" gid
  local args=()
  if [ -n "$sock" ]; then
    gid="$(stat -c %g "$sock" 2>/dev/null || stat -f %g "$sock" 2>/dev/null || true)"
    case "$gid" in ""|*[!0123456789]*) say "      cannot read the group of $sock"; return 1 ;; esac
    args=(-v "$sock:$sock" --group-add "$gid" --hostname "$(docker info --format '{{.Name}}' 2>/dev/null)")
  else
    args=(--hostname bsdleg)
  fi
  docker run -d --init --name "$name" --label "$LEG_LABEL=$RUN_ID" \
    -u "$LEG_UID:$LEG_GID" -v "$ROOT:$ROOT" ${args[@]+"${args[@]}"} \
    "$IMAGE" tail -f /dev/null >> "$LOGS/containers.log" 2>&1 || return 1
  # A name for the uid, so whoami and git have one.
  docker exec -u 0 "$name" /bin/sh -c 'printf "%s\n" "$1" >> /etc/passwd' sh \
    "mac:x:$LEG_UID:$LEG_GID:mac:$LEG_HOME:/bin/bash" >> "$LOGS/containers.log" 2>&1 || return 1
}

gone() { ! docker inspect -f '{{.Id}}' "$1" >/dev/null 2>&1; }

teardown() {
  local c i
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  # A harness cut short inside the engine leg gets the chance to remove its
  # cage, then its own teardown runs once more for what it missed.
  if [ "$REAL_STARTED" = 1 ] && [ "$REAL_DONE" = 0 ] && ! gone "$CN_ENGINE"; then
    docker exec "$CN_ENGINE" pkill -TERM -f 'test/e2e/prove-bites.sh' >/dev/null 2>&1 || true
    docker exec "$CN_ENGINE" pkill -TERM -f 'test/e2e/egress-real.sh' >/dev/null 2>&1 || true
    i=0
    while [ "$i" -lt 90 ] && docker exec "$CN_ENGINE" pgrep -f 'test/e2e/(egress-real|prove-bites).sh' >/dev/null 2>&1; do
      sleep 1; i=$((i + 1))
    done
    bounded 300 "$LOGS/real.teardown-cut" leg_in "$CN_ENGINE" "$TREE" "./test/e2e/egress-real.sh --teardown" \
      >> "$LOGS/real.teardown.log" 2>&1 </dev/null || true
  fi
  for c in $LANES "$CN_ENGINE"; do
    docker rm -f "$c" >/dev/null 2>&1 || true
  done
  # The bind sources go only after the containers that mounted them.
  rm -rf "$TREE" "$SEEDED" "$LEG_HOME"
}

kept_note() {
  say "Kept for a look around:$LANES $CN_ENGINE (those that were started) and $ROOT"
  say "Remove it all:  docker rm -f$LANES $CN_ENGINE; rm -rf $TREE $SEEDED $LEG_HOME"
}

on_exit() {
  local rc=$? p
  trap - EXIT INT TERM HUP
  # A signal can arrive while a case has this shell's output in a file.
  exec 1>&5 2>&6
  for p in $LANE_PIDS; do kill "$p" 2>/dev/null || true; done
  if [ "$OPT_KEEP" = 1 ] && [ "$TORN_DOWN" = 0 ]; then
    say ""
    kept_note
  elif [ "$TORN_DOWN" = 0 ]; then
    say ""
    say "Stopped early: removing what this run made."
    teardown
  fi
  rm -rf "$LOCK"
  exit "$rc"
}
exec 5>&1 6>&2
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ── Setup: the image, the copy, the containers ───────────────────────────────
userland_hash() {
  ( cd "$USERLAND_DIR" && cat Dockerfile build-bash32.sh locale ) | cksum | tr -d ' \t'
}
if [ -n "${CLEAT_E2E_BSD_IMAGE:-}" ]; then
  IMAGE="$CLEAT_E2E_BSD_IMAGE"
  docker image inspect "$IMAGE" >/dev/null 2>&1 || die "no such image: $IMAGE (CLEAT_E2E_BSD_IMAGE)"
  IMAGE_NOTE="given by CLEAT_E2E_BSD_IMAGE, not built from this tree"
else
  IMAGE="cleat-e2e-bsd:u$(userland_hash)"
  if docker image inspect "$IMAGE" >/dev/null 2>&1; then
    IMAGE_NOTE="cached, built from this lib/bsd-userland"
  else
    say "Building $IMAGE from $USERLAND_DIR (about two minutes, log: $LOGS/image-build.log)"
    t0=$SECONDS
    if ! bounded 1800 "$LOGS/image-build.cut" docker build -t "$IMAGE" --label "$LEG_LABEL=image" \
        "$USERLAND_DIR" > "$LOGS/image-build.log" 2>&1 </dev/null; then
      tail -n 20 "$LOGS/image-build.log"
      die "the userland image did not build. See $LOGS/image-build.log"
    fi
    IMAGE_NOTE="built now in $((SECONDS - t0))s from this lib/bsd-userland"
  fi
fi

TORN_DOWN=0
copy_tree "$TREE_SRC" "$TREE" || die "cannot copy $TREE_SRC to $TREE"
mkdir -p "$LEG_HOME" || die "cannot create $LEG_HOME"
i=0
while [ "$i" -lt "$OPT_JOBS" ]; do
  start_leg "$CN-$i" || die "cannot start the leg container $CN-$i. See $LOGS/containers.log"
  LANES="$LANES $CN-$i"
  i=$((i + 1))
done
LANE0="$CN-0"

USERLAND="$(leg_in "$LANE0" "$TREE" 'printf "bash %s, " "$BASH_VERSION"; apk info -v 2>/dev/null | grep -E "^(chimerautils|musl)-[0-9]" | tr "\n" " "' 2>/dev/null </dev/null)"
USERLAND="${USERLAND% }"

say "cleat, BSD userland leg"
say "  tree under test  $TREE_SRC"
say "  userland         ${USERLAND:-unknown}"
say "  image            $IMAGE, $IMAGE_NOTE"
say "  engine           $(docker version --format '{{.Server.Platform.Name}} {{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null)"
say "  root             $ROOT (the copy, HOME and the logs live under it)"
say "  unit files       $OPT_JOBS at a time, each in a container of its own"
say "  logs             $LOGS"
say ""

# ── Case plumbing ────────────────────────────────────────────────────────────
CASE_ID="" CASE_LOG="" CASE_FAIL=0 CASE_KNOWN=0 CASE_NOTES=""
log() { printf '%s\n' "$*" >> "$CASE_LOG"; }
fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  printf '      - %s\n' "$1" >> "$LOGS/$CASE_ID.fail"
  log "FAIL: $1"
}
remark() { CASE_NOTES="$CASE_NOTES${CASE_NOTES:+, }$1"; }

# ── Unit files ───────────────────────────────────────────────────────────────
run_one_file() {                         # <container> <name>
  local c="$1" f="$2" t0=$SECONDS rc=0
  rm -f "$UNIT/$f.cut"
  bounded "$FILE_BOUND" "$UNIT/$f.cut" leg_in "$c" "$TREE" "exec ./test/bats/bin/bats test/unit/$f.bats" \
    > "$UNIT/$f.tap" 2>&1 </dev/null || rc=$?
  if [ -f "$UNIT/$f.cut" ]; then
    docker exec "$c" pkill -KILL -f "test/unit/${f}[.]bats" >/dev/null 2>&1 || true
  fi
  printf '%s %s\n' "$rc" "$((SECONDS - t0))" > "$UNIT/$f.done"
}

# The files, largest first, each taken by the first free lane. A lane is one
# container, so two files never share a process table, a port or a TMPDIR.
run_files() {                            # <name>...
  local f c p sorted
  sorted="$(for f in "$@"; do
      printf '%s %s\n' "$(wc -c < "$TREE/test/unit/$f.bats" | tr -d ' ')" "$f"
    done | sort -rn | awk '{ print $2 }')"
  for f in "$@"; do rm -rf "$UNIT/$f.claim" "$UNIT/$f.done"; done
  for c in $LANES; do
    (
      for f in $sorted; do
        if mkdir "$UNIT/$f.claim" 2>/dev/null; then run_one_file "$c" "$f"; fi
      done
    ) &
    LANE_PIDS="$LANE_PIDS $!"
  done
  for p in $LANE_PIDS; do wait "$p" 2>/dev/null; done
  LANE_PIDS=""
}

U_FILES=0 U_OK=0 U_KNOWN=0 U_SKIP=0 U_HEALED=0
judge_file() {                           # <name>
  local f="$1" tap="$UNIT/$1.tap" rc="" secs="" plan n_ok n_bad name reason k
  U_FILES=$((U_FILES + 1))
  if [ ! -f "$UNIT/$f.done" ]; then fail "$f.bats did not run"; return; fi
  read -r rc secs < "$UNIT/$f.done"
  if [ -f "$UNIT/$f.cut" ]; then fail "$f.bats was cut after $FILE_BOUND s (CLEAT_E2E_BSD_FILE_BOUND)"; fi
  plan="$(sed -n 's/^1\.\.\([0-9][0-9]*\)$/\1/p' "$tap" | head -n 1)"
  n_ok="$(grep -c '^ok ' "$tap" || true)"
  n_bad="$(grep -c '^not ok ' "$tap" || true)"
  log "$f.bats: status $rc, $n_ok ok, $n_bad not ok, planned ${plan:-none}, ${secs}s"
  if [ -z "$plan" ] || [ "$plan" = 0 ]; then
    fail "$f.bats ran no test (status $rc). See $tap"
    return
  fi
  if [ "$((n_ok + n_bad))" != "$plan" ]; then
    fail "$f.bats planned $plan tests and reported $((n_ok + n_bad)): the run was cut or crashed. See $tap"
  fi
  if [ "$rc" != 0 ] && [ "$n_bad" = 0 ]; then
    fail "$f.bats: bats ended with status $rc without reporting a failure. See $tap"
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if noise_fail "$f" "$name"; then
      U_KNOWN=$((U_KNOWN + 1))
      log "known noise: $f.bats: $name"
    else
      fail "$f.bats: $name"
    fi
  done <<EOF
$(sed -n 's/^not ok [0-9][0-9]* //p' "$tap")
EOF
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    reason="${name##*# skip}"
    reason="${reason# }"
    name="${name% # skip*}"
    if noise_skip "$f" "$reason"; then
      U_SKIP=$((U_SKIP + 1))
      log "skip a Mac takes too: $f.bats: $name ($reason)"
    else
      fail "$f.bats skipped a test, which reads as green: $name (${reason:-no reason given})"
    fi
  done <<EOF
$(sed -n 's/^ok [0-9][0-9]* \(.* # skip.*\)$/\1/p' "$tap")
EOF
  U_OK=$((U_OK + n_ok))
  # A listed failure that passes now: the line can go.
  k=0
  while [ "$k" -lt "${#NK[@]}" ]; do
    if [ "${NK[$k]}" = fail ] && [ "${NF[$k]}" = "$f" ]; then
      if E2E_NAME="${NT[$k]}" awk '{ l = $0; if (sub(/^ok [0-9]+ /, "", l) && l == ENVIRON["E2E_NAME"]) hit = 1 } END { exit hit ? 0 : 1 }' "$tap"; then
        U_HEALED=$((U_HEALED + 1))
        log "listed as noise and passes now: $f.bats: ${NT[$k]}"
        printf '      - listed as noise and passes now, drop its line: %s.bats: %s\n' "$f" "${NT[$k]}" >> "$LOGS/$CASE_ID.healed"
      fi
    fi
    k=$((k + 1))
  done
}

unit_case() {                            # <name>...
  local f
  U_FILES=0 U_OK=0 U_KNOWN=0 U_SKIP=0 U_HEALED=0
  if [ $# = 0 ]; then fail "no unit file of this set is in the tree"; return; fi
  for f in "$@"; do
    if [ ! -f "$TREE/test/unit/$f.bats" ]; then fail "no such file in the tree: test/unit/$f.bats"; return; fi
  done
  run_files "$@"
  for f in "$@"; do judge_file "$f"; done
  CASE_KNOWN=$U_KNOWN
  remark "$U_FILES files, $U_OK tests ok"
  [ "$U_KNOWN" = 0 ] || remark "$U_KNOWN known noise"
  [ "$U_SKIP" = 0 ] || remark "$U_SKIP skipped as on a Mac"
  [ "$U_HEALED" = 0 ] || remark "$U_HEALED listed as noise pass now"
}

# The names of the unit files, without their ending.
unit_names() {                           # <glob under test/unit, without .bats>
  local p
  for p in "$TREE"/test/unit/$1.bats; do
    [ -f "$p" ] || continue
    p="${p##*/}"
    printf '%s\n' "${p%.bats}"
  done
}

# ── The cases ────────────────────────────────────────────────────────────────

# The facts the leg stands on, read from inside it. One line each:
# fact|ok or BAD|name|what was seen.
facts_script() {
  cat <<'FACTS'
t="${TMPDIR:-/tmp}"
d="$(mktemp -d "${t%/}/facts.XXXXXX")" || exit 1
cd "$d" || exit 1
printf 'a\n' > f
n=0
ck() {
  local want="$2" got=ok out
  n=$((n + 1))
  out="$(eval "$3" 2>&1 </dev/null)" || got=fail
  out="$(printf '%s' "$out" | head -n 1 | cut -c1-90)"
  if [ "$got" = "$want" ]; then printf 'fact|ok|%s|%s\n' "$1" "$out"
  elif [ "$want" = ok ]; then printf 'fact|BAD|%s|its check failed here. %s\n' "$1" "$out"
  else printf 'fact|BAD|%s|what should be refused here was taken. %s\n' "$1" "$out"
  fi
}
is32='case "$BASH_VERSION" in 3.2.57*) echo "$BASH_VERSION" ;; *) echo "$BASH_VERSION"; exit 1 ;; esac'
ck "this shell is bash 3.2.57"              ok   'case "$BASH_VERSION" in 3.2.57*) echo "$BASH_VERSION" ;; *) echo "$BASH_VERSION"; false ;; esac'
ck "/bin/bash is bash 3.2.57"               ok   "/bin/bash -c '$is32'"
ck "env bash is bash 3.2.57"                ok   "env bash -c '$is32'"
ck "sed has no --version"                   fail 'sed --version'
ck "sed -i needs its argument"              fail 'cp f g && sed -i s/a/b/ g'
ck "sed -i with an empty argument edits"    ok   'cp f g && sed -i "" s/a/b/ g && [ "$(cat g)" = b ]'
ck "sed wants a backslash after a"          fail 'sed "1a x" f'
ck "stat has no -c"                         fail 'stat -c %s f'
ck "stat -f %z answers"                     ok   '[ "$(stat -f %z f)" = 2 ]'
ck "date has no -d"                         fail 'date -d @0 +%Y'
ck "date -r takes an epoch"                 ok   '[ "$(date -u -r 0 +%Y)" = 1970 ]'
ck "wc pads its count"                      ok   'case "$(printf "a\n" | wc -l)" in " "*) ;; *) false ;; esac'
ck "grep has no -P"                         fail 'echo a1 | grep -P "[0-9]"'
ck "grep is BSD grep"                       ok   'grep --version 2>&1 | grep "BSD grep"'
ck "awk is the one true awk"                ok   'awk --version 2>&1 | grep "^awk version"'
ck "awk has no asort"                       fail 'awk "BEGIN { a[1] = 1; n = asort(a) }"'
ck "tar is bsdtar"                          ok   'tar --version | grep "^bsdtar"'
ck "du has no -b"                           fail 'du -sb f'
ck "xargs has no -d"                        fail 'printf "a\n" | xargs -d "\n" echo'
ck "head takes no negative count"           fail 'printf "a\nb\n" | head -n -1'
ck "mktemp has no --suffix"                 fail 'mktemp --suffix=.x'
ck "cp has no long options"                 fail 'cp --preserve=mode f h'
ck "touch -d takes no words"                fail 'touch -d "1 hour ago" f'
ck "find wants a path"                      fail 'find -name f'
for x in timeout flock setsid nproc truncate stdbuf md5sum sha256sum inotifywait gsed gstat gdate gawk ggrep; do
  ck "no $x on PATH"                        fail "command -v $x"
done
for x in md5 shasum perl python3 git jq curl socat ps pgrep script openssl tput; do
  ck "$x is on PATH"                        ok   "command -v $x"
done
ck "/tmp is a link, as on a Mac"            ok   '[ -L /tmp ] && [ -d /tmp/. ]'
ck "TMPDIR ends in a slash"                 ok   'case "$TMPDIR" in */) echo "$TMPDIR" ;; *) false ;; esac'
ck "TMPDIR sits behind a link"              ok   'p="$(cd "$TMPDIR" && pwd -P)" && [ "$p" != "${TMPDIR%/}" ] && echo "$p"'
ck "locale -a lists C.UTF-8"                ok   'locale -a | grep -x C.UTF-8'
ck "the user is not root"                   ok   '[ "$(id -u)" != 0 ] && id -un'
ck "an init process reaps"                  ok   'ps -o comm= -p 1 | grep -x docker-init'
ck "no docker socket in a unit container"   fail 'test -e /var/run/docker.sock'
cd / && rm -rf "$d"
printf 'facts done %s\n' "$n"
FACTS
}

c_B01() {
  local out n_ok n_bad n_asked line
  out="$(facts_script | leg_in "$LANE0" "$LEG_HOME" '/bin/bash -s' 2>&1)"
  log "$out"
  n_ok="$(printf '%s\n' "$out" | grep -c '^fact|ok|' || true)"
  n_bad="$(printf '%s\n' "$out" | grep -c '^fact|BAD|' || true)"
  n_asked="$(printf '%s\n' "$out" | sed -n 's/^facts done \([0-9][0-9]*\)$/\1/p' | tail -n 1)"
  if [ -z "$n_asked" ]; then fail "the facts script did not reach its end. See $CASE_LOG"; n_asked=0; fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    line="${line#fact|BAD|}"
    fail "not as on a Mac: ${line%%|*}: ${line#*|}"
  done <<EOF
$(printf '%s\n' "$out" | grep '^fact|BAD|' || true)
EOF
  if [ "$((n_ok + n_bad))" != "$n_asked" ] || [ "$n_asked" -lt 40 ]; then
    fail "$((n_ok + n_bad)) facts were read of $n_asked asked (at least 40 are written). See $CASE_LOG"
  fi
  remark "$n_ok facts hold"
}

# Exactly one line of <file> replaced, or a word why not on stdout and rc 1.
patch_one_line() {                       # <file> <the whole old line> <the whole new line>
  local f="$1" n
  n="$(E2E_OLD="$2" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$f")"
  if [ "$n" != 1 ]; then printf 'the line it replaces is there %s times, not once' "$n"; return 1; fi
  E2E_OLD="$2" E2E_NEW="$3" awk '$0 == ENVIRON["E2E_OLD"] { print ENVIRON["E2E_NEW"]; next } { print }' "$f" > "$f.new" \
    || { printf 'the file could not be rewritten'; return 1; }
  n="$(diff "$f" "$f.new" | grep -c '^[<>]' || true)"
  if [ "$n" != 2 ]; then printf 'the edit changed %s lines, not one' "$((n / 2))"; rm -f "$f.new"; return 1; fi
  # Written back in place, so the file keeps its mode.
  cat "$f.new" > "$f" && rm -f "$f.new"
}

# One test by its words, in <tree>. Prints the TAP. rc 0 always: the caller
# reads the lines.
one_test() {                             # <tree> <bats file> <words>
  leg_in "$LANE0" "$1" "./test/bats/bin/bats -f '$3' test/unit/$2.bats" 2>&1 </dev/null || true
}

c_B02() {
  local s_name s_file s_words out why n=0 caught=0
  copy_tree "$TREE" "$SEEDED" || { fail "cannot copy the tree for the seeds"; return; }
  while IFS='|' read -r s_name s_file s_words; do
    [ -n "$s_name" ] || continue
    n=$((n + 1))
    seed_lines "$s_name" || { fail "seed $s_name has no lines"; continue; }
    cat "$TREE/bin/cleat" > "$SEEDED/bin/cleat"
    out="$(one_test "$TREE" "$s_file" "$s_words")"
    log "── seed $s_name, the tree as it is: $s_file.bats -f '$s_words'"
    log "$out"
    if ! printf '%s\n' "$out" | grep -q '^ok 1 ' || printf '%s\n' "$out" | grep -q '^not ok '; then
      fail "seed $s_name: its test does not pass on the tree as it is, so a failure with the seed would prove nothing ($s_file.bats: $s_words)"
      continue
    fi
    if ! why="$(patch_one_line "$SEEDED/bin/cleat" "$SEED_OLD" "$SEED_NEW")"; then
      fail "seed $s_name: bin/cleat changed under it ($why). Rewrite the seed in seed_lines"
      continue
    fi
    out="$(one_test "$SEEDED" "$s_file" "$s_words")"
    log "── seed $s_name, planted: $SEED_NEW"
    log "$out"
    if printf '%s\n' "$out" | grep -q '^not ok 1 '; then
      caught=$((caught + 1))
      log "seed $s_name is caught"
    else
      fail "seed $s_name: the GNU-only line passed its test here, so this userland no longer tells BSD from GNU for it ($SEED_NEW)"
    fi
  done <<EOF
$SEEDS
EOF
  rm -rf "$SEEDED"
  remark "$n planted, $caught caught"
}

c_B03() {
  local here="$LOGS/B03.host" there="$LOGS/B03.leg" what n
  for what in --list --help; do
    ( cd "$TREE" && bash ./test/e2e/egress-real.sh "$what" ) > "$here$what.txt" 2>&1 </dev/null \
      || fail "egress-real.sh $what fails on this host"
    leg_in "$LANE0" "$TREE" "./test/e2e/egress-real.sh $what" > "$there$what.txt" 2>&1 </dev/null \
      || fail "egress-real.sh $what fails in the leg. See $there$what.txt"
    if ! cmp -s "$here$what.txt" "$there$what.txt"; then
      fail "egress-real.sh $what reads differently in the leg: diff $here$what.txt $there$what.txt"
      diff "$here$what.txt" "$there$what.txt" 2>&1 | head -n 20 >> "$CASE_LOG"
    fi
  done
  n="$(grep -c '^E[0-9]' "$there--list.txt" || true)"
  [ "$n" -ge 1 ] || fail "egress-real.sh --list printed no case in the leg"
  if [ "$CASE_FAIL" = 0 ]; then remark "$n cases listed, the same on both sides"
  else remark "$n cases listed there, $(grep -c '^E[0-9]' "$here--list.txt" || true) here"
  fi
}

c_B10() { unit_case helpers config; }

# egress_ui.bats is a quarter of an hour under any bash 3.2 and calls few
# tools, so it waits for --full. The editor is still in the quick set: the
# terminal tests of B13 walk the real one.
c_B11() {
  local names
  names="$(unit_names 'egress_*' | grep -v -x -E 'egress_pty|egress_ui')"
  # shellcheck disable=SC2086
  unit_case $names
}

c_B12() { unit_case smoke; }

# The terminal tests wait on a screen, so they run alone: one lane, no neighbour.
# The golden frames of the screens (pty_screens.bats) are terminal tests too
# and run here wherever the tree has the file.
c_B13() {
  local keep="$LANES" names
  LANES="$LANE0"
  names="egress_pty $(unit_names pty_screens)"
  # shellcheck disable=SC2086
  unit_case $names
  LANES="$keep"
}

c_B20() {
  local names
  names="$(unit_names '*' | grep -v -x -E 'helpers|config|smoke|egress_.*|pty_screens'; unit_names egress_ui)"
  # shellcheck disable=SC2086
  unit_case $names
}

# The leg container that is handed the engine, started once.
engine_leg() {
  local sock
  gone "$CN_ENGINE" || return 0
  sock="${DOCKER_HOST:-unix:///var/run/docker.sock}"
  case "$sock" in
    unix://*) sock="${sock#unix://}" ;;
    *) fail "the engine is not behind a unix socket ($sock), so the leg cannot be handed it"; return 1 ;;
  esac
  [ -S "$sock" ] || { fail "no socket at $sock"; return 1; }
  if ! start_leg "$CN_ENGINE" "$sock"; then
    fail "cannot start the engine leg container. See $LOGS/containers.log"
    return 1
  fi
}

# One script of test/e2e in the engine leg. Its output is kept, its verdict
# line is REAL_VERDICT and its status REAL_RC. rc 1 when it was cut.
real_script() {                          # <output file> <command line>
  REAL_RC=0 REAL_VERDICT=""
  log "$2"
  rm -f "$1.cut"
  REAL_STARTED=1 REAL_DONE=0
  bounded "$REAL_BOUND" "$1.cut" leg_in "$CN_ENGINE" "$TREE" "$2" > "$1" 2>&1 </dev/null || REAL_RC=$?
  if [ -f "$1.cut" ]; then
    fail "it was cut after $REAL_BOUND s (CLEAT_E2E_BSD_REAL_BOUND): $2"
    return 1
  fi
  REAL_DONE=1
  REAL_VERDICT="$(grep -E '^(PASS|FAIL)( \([a-z ]*\))?:' "$1" | tail -n 1)"
  log "status $REAL_RC, verdict: ${REAL_VERDICT:-none}"
}

c_B30() {
  local ids slow out="$LOGS/B30.real.out" inlogs flag=""
  engine_leg || return
  if [ -n "${OPT_REAL_ONLY// /}" ]; then
    ids="$OPT_REAL_ONLY"
  else
    ids="$(leg_in "$CN_ENGINE" "$TREE" './test/e2e/egress-real.sh --list' 2>/dev/null </dev/null | awk '{ print $1 }' | tr '\n' ' ')"
    for slow in $REAL_SLOW; do ids="$(printf ' %s ' "$ids" | sed "s/ $slow / /")"; done
  fi
  ids="$(printf '%s' "$ids" | tr -s ' ' | sed 's/^ //; s/ $//' | tr ' ' ',')"
  [ -n "$ids" ] || { fail "egress-real.sh --list named no case in the leg"; return; }
  [ "$OPT_ASSUME" = 1 ] && flag="--assume-validated "
  real_script "$out" "./test/e2e/egress-real.sh $flag--only $ids" || return
  # Its evidence sits under the leg's HOME, which the teardown removes.
  inlogs="$(sed -n 's/^ *logs: *\(\/[A-Za-z0-9/._-]*\) *$/\1/p' "$out" | tail -n 1)"
  if [ -n "$inlogs" ] && [ -d "$inlogs" ]; then
    mkdir -p "$LOGS/B30.evidence" && cp -R "$inlogs/." "$LOGS/B30.evidence/" 2>/dev/null
  fi
  if [ -z "$REAL_VERDICT" ]; then
    fail "egress-real.sh ended with status $REAL_RC and no verdict. Its last lines:"
    tail -n 6 "$out" | sed 's/^/        /' >> "$LOGS/$CASE_ID.fail"
  elif [ "$REAL_RC" != 0 ]; then
    fail "egress-real.sh under BSD tools: $REAL_VERDICT"
    grep -E '^FAIL +[A-Za-z0-9]+ ' "$out" | cut -c1-150 | sed 's/^/        /' >> "$LOGS/$CASE_ID.fail"
    printf '        its output: %s\n' "$out" >> "$LOGS/$CASE_ID.fail"
  fi
  remark "${REAL_VERDICT:-no verdict}"
}

c_B31() {
  local out="$LOGS/B31.bites.out" work flag=""
  engine_leg || return
  [ "$OPT_ASSUME" = 1 ] && flag=" --assume-validated"
  real_script "$out" "./test/e2e/prove-bites.sh$flag" || return
  work="$(printf '%s\n' "$REAL_VERDICT" | sed -n 's/.* Outputs: \(\/[A-Za-z0-9/._-]*\)$/\1/p')"
  # Its outputs sit in the leg's own TMPDIR, which is not a path of this machine.
  if [ -n "$work" ]; then
    docker cp "$CN_ENGINE:$work" "$LOGS/B31.evidence" >/dev/null 2>&1 || true
  fi
  if [ -z "$REAL_VERDICT" ]; then
    fail "prove-bites.sh ended with status $REAL_RC and no verdict. Its last lines:"
    tail -n 6 "$out" | sed 's/^/        /' >> "$LOGS/$CASE_ID.fail"
  elif [ "$REAL_RC" != 0 ]; then
    fail "prove-bites.sh under BSD tools: ${REAL_VERDICT%% Outputs:*}"
    grep -E '^(MISSED|NOT RUN) ' "$out" | cut -c1-150 | sed 's/^/        /' >> "$LOGS/$CASE_ID.fail"
    printf '        its output: %s\n' "$out" >> "$LOGS/$CASE_ID.fail"
  fi
  remark "${REAL_VERDICT%% Outputs:*}"
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_KNOWN=0; CASE_NOTES=""
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.healed"
  "c_$id"
  N_RUN=$((N_RUN + 1))
  N_KNOWN=$((N_KNOWN + CASE_KNOWN))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  else
    word="ok"; N_OK=$((N_OK + 1))
  fi
  printf '%-5s %-5s %-76s %4ss%s\n' "$word" "$id" "$title" "$((SECONDS - t0))" "${CASE_NOTES:+  ($CASE_NOTES)}"
  if [ "$word" = FAIL ]; then
    cat "$LOGS/$id.fail" 2>/dev/null
    say "      full evidence: $CASE_LOG"
  fi
  cat "$LOGS/$id.healed" 2>/dev/null
}

i=0
while [ "$i" -lt "${#IDS[@]}" ]; do
  if selected "${IDS[$i]}" "${SETS[$i]}"; then run_case "$i"; fi
  i=$((i + 1))
done

# ── Teardown and the verdict ─────────────────────────────────────────────────
say ""
LEFT=0
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep)."
  kept_note
  TORN_DOWN=1
else
  teardown
  for c in $LANES "$CN_ENGINE"; do
    if ! gone "$c"; then LEFT=$((LEFT + 1)); say "  STILL THERE: container $c"; fi
  done
  if [ "$OPT_RMI" = 1 ] && [ -z "${CLEAT_E2E_BSD_IMAGE:-}" ]; then
    docker rmi "$IMAGE" >/dev/null 2>&1 || say "  could not remove the image $IMAGE"
  fi
  if [ "$LEFT" = 0 ]; then
    if [ "$OPT_RMI" = 1 ]; then say "Teardown: by exact name. Nothing of this run is left."
    else say "Teardown: by exact name. Kept: the image $IMAGE (--rmi removes it)."
    fi
  fi
fi

say ""
verdict="PASS"
rc=0
if [ "$N_RUN" = 0 ]; then verdict="FAIL (no case ran)"; rc=1; fi
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ "$LEFT" -gt 0 ]; then verdict="FAIL (objects left behind)"; rc=1; fi
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
say "  logs: $LOGS"
say "$verdict: $N_OK ok, $N_FAIL failed, $N_KNOWN tests known as noise. Cases run: $N_RUN, in $((SECONDS - T_START))s, on ${USERLAND:-an unknown userland}"
exit "$rc"
