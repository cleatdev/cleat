#!/usr/bin/env bash
# shellcheck disable=SC2317,SC2016
# (SC2317: the cases are functions called by name, "c_$id", which shellcheck
# reads as code nobody reaches. SC2016: code handed to another shell sits in
# single quotes on purpose.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/open-owned.sh: cleat open on a real Docker engine that the script
# owns. It needs a Docker daemon of its own: a bottle (a disposable host with
# its own engine) or a throwaway CI runner.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/open-owned.sh --assume-validated
#
# Why a daemon of its own. These cases stop a box from outside cleat, stop
# the whole engine and freeze it, which ends or halts every container of the
# daemon. --assume-validated is for OP01, whose box is caged: the engine of
# a bottle reads as engine-linux, which the shipped CLI does not cage on.
#
# IT REFUSES TO RUN unless the file /etc/cleat-e2e-owned-engine exists, which
# says the engine was made for a test and holds nobody's work. A bottle
# (test/e2e/bottle.sh) has that file. A CI job on a throwaway runner creates
# it in a step. On top of that it stops before it creates anything on a daemon
# that holds one container it did not make.
#
# The image of the boxes is cleat-mtval, the name the harness uses, built from
# this tree's docker/ when the daemon has none with the labels of this tree
# (bottle.sh seed copies one in and saves the build). The copy of the CLI is
# pointed at it, so cleat never pulls or builds an image itself. The gateway
# image of the caged box comes from ghcr.io the first time.
#
# A session of a box is `cleat shell` held open in a pseudo-terminal of the
# script (lib/ptyhold.py), since Claude Code has no login here. Where a case is
# about what the next command says of a forward that ended unseen, the session
# is the marker of a live process of the script, as test/integration does.
#
# Written for bash 3.2 and BSD coreutils like its siblings. The engine verbs of
# OP03 and OP04 are lib/engine-bottle.sh, which takes a bottle's engine away
# and a daemon of systemd's with its socket unit. A host whose engine cannot be
# stopped for good, or frozen, prints those cases as not run with the reason
# and never counts them as failed.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

E2E_IMAGE="cleat-mtval"
E2E_HASH_LABEL="sh.cleat.e2e-docker-hash"
E2E_ROOT_MARK=".cleat-e2e-open-root"
E2E_CMD_BOUND="${CLEAT_E2E_CMD_BOUND:-420}"

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
FX="$REPO/test/fixtures"
PTYHOLD="$SELF_DIR/lib/ptyhold.py"
ENGINE="$SELF_DIR/lib/engine-bottle.sh"
REAL_HOME="${HOME:-}"
OWNED_MARK="/etc/cleat-e2e-owned-engine"

# ── The cases ────────────────────────────────────────────────────────────────
# id | what it proves. The table sits in single quotes, so no title may hold
# an apostrophe.
CASES='
OP01|a caged box serves a page through cleat open and the body is right (I-1)
OP02|docker stop of the box from outside ends the forward within its bound and docker start brings none back (L-4, L-8)
OP03|the engine stops under a live forward: the forward ends and the next command says so (L-4)
OP04|the engine frozen under a new connection: the client is reset within the handshake bound and the forward is there when the engine goes on (A1-52)
OP05|1000 connections, 50 streams let go in the middle and 50 half-closing clients leave no process on the host and none in the box (R-7, A1-53)
OP06|a session ends while another runs and the forward stays. The last ends, the forward closes and its terminal says so (L-3, L-9)
OP07|two ports a person approved in .cleat come up as a session starts, at the printed addresses, a page answers on each and both go with the last session (B-41)
OP08|in a caged box a port of .cleat comes up and serves its page, one that cannot costs one amber line and no session (B-41)
'

usage() {
  cat <<'EOF'
test/e2e/open-owned.sh: cleat open on a Docker engine of its own.

  ./test/e2e/open-owned.sh [options]

It refuses to run where /etc/cleat-e2e-owned-engine is missing. It also stops
before it creates anything on a daemon that holds a container it did not make.

  --list               print the case ids and what each proves
  --only <ids>         run a subset (comma or space separated)
  --keep               leave everything up afterwards
  --cleat <path>       the bin/cleat to test (default: this tree's). Its docker/
                       directory is taken from beside its bin/
  --assume-validated   on an engine the shipped CLI does not list as validated:
                       add it to the copy's _EGRESS_VALIDATED_ENGINES (OP01)
  --help

Environment:
  CLEAT_E2E_OPEN_ROOT   sandbox root, default ~/.cleat-e2e-open
EOF
}

say()  { printf '%s\n' "$*"; }
die()  { printf '\nopen-owned: %s\n' "$*" >&2; exit 2; }

E2E_ESC="$(printf '\033')"
strip_ansi() { LC_ALL=C sed "s/${E2E_ESC}\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

# A command under a bound of seconds. The watchdog looks each second whether
# the command and the run are still there, then ends the command by its pid.
# Nothing here waits for a child that only a signal can end: the command is
# gone once it was waited for, the watchdog sees that by itself at its next
# look and ends. The signal only ends it sooner. It is KILL, since a watchdog
# forked a moment before is still a copy of this script with its traps and
# would run the teardown of the EXIT trap on a TERM.
bounded() {                              # <secs> <command...>
  local secs="$1" pid wd rc
  shift
  "$@" &
  pid=$!
  (
    n=0
    while [ "$n" -lt "$secs" ]; do
      kill -0 "$pid" 2>/dev/null || exit 0
      kill -0 "$$" 2>/dev/null || exit 0
      sleep 1
      n=$((n + 1))
    done
    kill -TERM "$pid" 2>/dev/null
    sleep 2
    kill -KILL "$pid" 2>/dev/null
  ) >/dev/null 2>&1 &
  wd=$!
  wait "$pid" 2>/dev/null
  rc=$?
  kill -KILL "$wd" 2>/dev/null
  wait "$wd" 2>/dev/null
  return "$rc"
}

hash_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64
  else cksum | tr -d ' \t'
  fi
}

docker_dir_hash() {                      # <tree>
  (
    cd "$1/docker" || exit 1
    find . -type f ! -name .DS_Store | LC_ALL=C sort | while IFS= read -r f; do
      printf '%s\n' "$f"
      hash_stdin < "$f"
    done
  ) | hash_stdin | cut -c1-16
}

# ── Arguments ────────────────────────────────────────────────────────────────
OPT_LIST=0 OPT_KEEP=0 OPT_ONLY="" OPT_ASSUME=0
CLEAT_SRC="$REPO/bin/cleat"
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --keep) OPT_KEEP=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; CLEAT_SRC="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

IDS=() ; TITLES=()
while IFS='|' read -r c_id c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); TITLES+=("$c_title")
done <<EOF
$CASES
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    printf '%s  %s\n' "${IDS[$i]}" "${TITLES[$i]}"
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

# ── Before anything is created ───────────────────────────────────────────────
[ -f "$OWNED_MARK" ] || die "refused: $OWNED_MARK is missing.
  This script stops boxes and the engine itself from outside cleat.
  It runs only on a Docker engine made for a test: a bottle (test/e2e/bottle.sh) or a
  throwaway CI runner whose job creates that file."
[ -f "$CLEAT_SRC" ] || die "no CLI at $CLEAT_SRC"
CAND_TREE="$(cd "$(dirname "$CLEAT_SRC")/.." && pwd)"
[ -f "$CAND_TREE/docker/Dockerfile" ] || die "no docker/Dockerfile beside $CLEAT_SRC"
[ -f "$PTYHOLD" ] || die "the terminal helper is missing: $PTYHOLD"
[ -f "$FX/open_cli.py" ] && [ -f "$FX/open_srv.py" ] || die "the client and server of the tests are missing under $FX"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
command -v python3 >/dev/null 2>&1 || die "python3 is not on PATH (the terminal and the clients need it)"
[ -n "$REAL_HOME" ] || die "HOME is not set"

ROOT="${CLEAT_E2E_OPEN_ROOT:-$REAL_HOME/.cleat-e2e-open}"
case "$ROOT" in /*) ;; *) die "CLEAT_E2E_OPEN_ROOT must be an absolute path: $ROOT" ;; esac
case "$ROOT" in *[!A-Za-z0-9/._-]*) die "CLEAT_E2E_OPEN_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;; esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_OPEN_ROOT must be a directory of its own, not $ROOT" ;;
esac
if [ -e "$ROOT" ]; then
  [ -d "$ROOT" ] && [ ! -L "$ROOT" ] || die "CLEAT_E2E_OPEN_ROOT is not a plain directory: $ROOT"
  if [ ! -f "$ROOT/$E2E_ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "CLEAT_E2E_OPEN_ROOT exists, is not empty and was not made by this script: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$E2E_ROOT_MARK" || die "cannot write in $ROOT"

docker version --format '{{.Server.Version}}' >/dev/null 2>&1 || die "the Docker daemon does not answer"

LOCK="$ROOT/.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  _lp="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$_lp" ] && kill -0 "$_lp" 2>/dev/null; then die "another run (pid $_lp) holds $ROOT"; fi
  rm -rf "$LOCK"
  mkdir "$LOCK" || die "cannot take the lock in $ROOT"
fi
printf '%s\n' "$$" > "$LOCK/pid"

RUN_ID="$(date -u +%Y%m%d-%H%M%S)-$$"
SBX="$ROOT/sbx"
SBX_HOME="$SBX/home"
SBX_TMP="$SBX/tmp"
SBX_BIN="$SBX/bin"
P_CAGED="$SBX/proj/e2eopencaged"
P_PLAIN="$SBX/proj/e2eopenplain"
CAND_DIR="$ROOT/cli"
CLEAT_COPY="$CAND_DIR/bin/cleat"
CLEAT_SRCABLE="$CAND_DIR/bin/cleat-source.sh"
LOGS="$ROOT/logs/$RUN_ID"
mkdir -p "$LOGS" "$CAND_DIR" || die "cannot create the log and cli directories under $ROOT"

TORN_DOWN=1
BG_PIDS=""
C_CAGED="" C_PLAIN="" H_CAGED=""

# ── The sandbox and the copy of the CLI ──────────────────────────────────────
# The release news of the CLI under test, counted as seen three times. Its
# first showing at a terminal holds the launch for a key and no case types one.
seed_news_seen() {                       # <the cleat whose news is counted>
  local id
  id="$(sed -n 's/^RELEASE_HIGHLIGHT_NEWS_ID="\(.*\)"$/\1/p' "$1")"
  [ -n "$id" ] || return 0
  mkdir -p "$XDG_CONFIG_HOME/cleat/state" \
    && printf '%s 3\n' "$id" > "$XDG_CONFIG_HOME/cleat/state/last_seen_version"
}

enter_sandbox() {
  local v t
  mkdir -p "$SBX_HOME" "$SBX_TMP" "$SBX_BIN" "$P_CAGED" "$P_PLAIN" || die "cannot create the sandbox under $ROOT"
  for v in $(env | sed -n 's/^\(CLEAT_[A-Za-z0-9_]*\)=.*/\1/p'); do
    case "$v" in CLEAT_E2E_*) ;; *) unset "$v" ;; esac
  done
  export HOME="$SBX_HOME"
  export TMPDIR="$SBX_TMP"
  export XDG_CONFIG_HOME="$SBX_HOME/.config"
  export CLEAT_NO_IDLE_SWEEP=1 CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1
  export CLEAT_NO_AUTOSTART=1 CLEAT_NO_INSTALL_CHECK=1 CLEAT_NO_DOCKER_GATE=1 CLEAT_NO_DISK_GATE=1
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  export TERM=xterm-256color
  unset COLORTERM XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME
  for t in open xdg-open osascript; do
    printf '#!/bin/sh\nexit 1\n' > "$SBX_BIN/$t"
    chmod 0755 "$SBX_BIN/$t"
  done
  export PATH="$SBX_BIN:$PATH"
  CFG_DIR="$XDG_CONFIG_HOME/cleat"
  CFG="$CFG_DIR/config"
  RUN_DIR="$CFG_DIR/run"
}

patch_one_line() {                       # <file> <the whole old line> <the whole new line>
  local f="$1" n
  n="$(E2E_OLD="$2" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$f")"
  [ "$n" = 1 ] || die "the copy's edit expects exactly one line reading: $2 (found $n)"
  E2E_OLD="$2" E2E_NEW="$3" awk '$0 == ENVIRON["E2E_OLD"] { print ENVIRON["E2E_NEW"]; next } { print }' "$f" > "$f.new" \
    || die "could not rewrite $f"
  cat "$f.new" > "$f" && rm -f "$f.new" || die "could not replace $f"
}

make_srcable() {
  sed 's/^set -euo pipefail$/#/' "$CLEAT_COPY" > "$CLEAT_SRCABLE" || die "cannot write $CLEAT_SRCABLE"
}

cli_eval() {                             # <code> [args...]
  local code="$1"
  shift
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$ROOT" && bash -c 'src="$1"; code="$2"; shift 2; source "$src"; eval "$code"' _ "$CLEAT_SRCABLE" "$code" "$@" ) </dev/null
}

KIND="" CLI_VERSION="" CLI_SPEC="" HS_SECS="" HALF_SECS="" KILL_SECS=""
make_copy() {
  local old
  rm -rf "${CAND_DIR:?}/bin" "${CAND_DIR:?}/docker"
  mkdir -p "$CAND_DIR/bin" || die "cannot create $CAND_DIR/bin"
  cp "$CLEAT_SRC" "$CLEAT_COPY" || die "cannot copy $CLEAT_SRC"
  chmod 0755 "$CLEAT_COPY"
  cp -R "$CAND_TREE/docker" "$CAND_DIR/docker" || die "cannot copy $CAND_TREE/docker"
  patch_one_line "$CLEAT_COPY" 'IMAGE_NAME="cleat"' "IMAGE_NAME=\"$E2E_IMAGE\""
  make_srcable
  KIND="$(cli_eval '_egress_engine_kind')"
  [ -n "$KIND" ] || die "the CLI under test did not name the engine"
  if ! cli_eval '_egress_engine_validated "$1"' "$KIND" && [ "$OPT_ASSUME" = 1 ]; then
    old="$(grep '^_EGRESS_VALIDATED_ENGINES="[a-z -]*"$' "$CLEAT_COPY" | head -n 1)"
    [ -n "$old" ] || die "the copy has no _EGRESS_VALIDATED_ENGINES line to extend"
    patch_one_line "$CLEAT_COPY" "$old" "${old%\"} $KIND\""
    make_srcable
  fi
  CLI_VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$CLEAT_COPY" | head -n 1)"
  CLI_SPEC="$(sed -n 's/^_IMAGE_SPEC_VERSION=\([0-9][0-9]*\).*$/\1/p' "$CLEAT_COPY" | head -n 1)"
  [ -n "$CLI_VERSION" ] && [ -n "$CLI_SPEC" ] || die "could not read VERSION and _IMAGE_SPEC_VERSION from the CLI"
  HS_SECS="$(cli_eval 'printf "%s" "${_OPEN_HANDSHAKE_SECS:-}"')"
  HALF_SECS="$(cli_eval 'printf "%s" "${_OPEN_HALF_CLOSE_SECS:-0}"')"
  case "$HALF_SECS" in ''|*[!0123456789]*) HALF_SECS=0 ;; esac
  KILL_SECS="$(cli_eval 'printf "%s" "${_OPEN_KILL_GRACE_SECS:-5}"')"
  case "$KILL_SECS" in ''|*[!0123456789]*) KILL_SECS=5 ;; esac
}

# ── The guard: this daemon holds nothing that is not this run's ─────────────
ours() {                                 # <container name>
  case "$1" in
    "$C_CAGED"|"$C_PLAIN") [ -n "$1" ] && return 0 ;;
    "cleat-gw-$H_CAGED") [ -n "$H_CAGED" ] && return 0 ;;
  esac
  return 1
}
FOREIGN=""
foreign_containers() {
  local list n
  FOREIGN=""
  list="$(docker ps -a --format '{{.Names}}' 2>/dev/null)" || return 2
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    ours "$n" || FOREIGN="$FOREIGN $n"
  done <<EOF
$list
EOF
  [ -z "$FOREIGN" ]
}
guard() {
  local rc=0
  [ "$HOME" = "$SBX_HOME" ] || die "guard: HOME is $HOME, not the sandbox. No cleat command runs outside it."
  foreign_containers || rc=$?
  [ "$rc" != 2 ] || return 0
  [ "$rc" = 0 ] || die "guard: this daemon holds what this run did not make:$FOREIGN. Nothing more runs."
}

# ── Running things, with the evidence kept ───────────────────────────────────
CASE_ID="setup"
CASE_LOG="$LOGS/setup.log"
CASE_FAIL=0
CASE_NOTES=""
OUT=""
RC=0

x() {
  local label="$1"
  shift
  OUT="$(bounded "$E2E_CMD_BOUND" "$@" 2>&1)"
  RC=$?
  OUT="$(printf '%s' "$OUT" | strip_ansi)"
  { printf -- '--- %s (rc=%s)\n' "$label" "$RC"; printf '%s\n' "$OUT"; } >> "$CASE_LOG"
}
cl_any() {                               # <dir> <cleat args...>
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$1" && shift && exec "$CLEAT_COPY" "$@" ) </dev/null
}
xcl() { local d="$1"; shift; guard; x "cleat $* (in ${d##*/})" cl_any "$d" "$@"; }

fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  printf '      - %s\n' "$1" >> "$LOGS/$CASE_ID.fail"
  printf 'FAIL: %s\n' "$1" >> "$CASE_LOG"
}
# A case this host cannot make. It prints "not run" with the reason and is
# counted apart, never as ok and never as failed. A failure the case saw
# before it knew wins.
not_run() {                              # <why>
  CASE_NOTRUN="$1"
  printf 'not run: %s\n' "$1" >> "$CASE_LOG"
}
# The reason under the row of its case, folded at a word so that no line is
# wider than 78. A row after the first is indented by two more.
say_not_run() {                          # <why>
  printf 'not run: %s\n' "$1" | fold -s -w 70 \
    | sed -e 's/ *$//' -e '1s/^/      /' -e '2,$s/^/        /'
}
remark() { CASE_NOTES="$CASE_NOTES${CASE_NOTES:+, }$1"; printf 'note: %s\n' "$1" >> "$CASE_LOG"; }
has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }
want_has() { has "$1" || fail "${2:-expected to read: $1}"; }
want_not() { if has "$1"; then fail "${2:-did not expect to read: $1}"; fi; }
want_eq() { [ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"; }

exists() { docker inspect -f '{{.Id}}' "$1" >/dev/null 2>&1; }
is_up() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = true ]; }
box_net() { docker inspect -f '{{.HostConfig.NetworkMode}}' "$1" 2>/dev/null || printf 'absent'; }
box_id() { docker inspect -f '{{.Id}}' "$1" 2>/dev/null || true; }
now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

wait_for() {                             # <secs> <command...>
  local secs="$1" i=0
  shift
  while [ "$i" -lt $((secs * 5)) ]; do
    "$@" && return 0
    sleep 0.2
    i=$((i + 1))
  done
  "$@"
}

# The URL line that cleat open printed off a terminal holds the URL alone.
url_port() { printf '%s\n' "$OUT" | sed -n 's|^http://localhost:\([0123456789]*\)$|\1|p' | head -n 1; }
fetch() { python3 -c 'import sys, urllib.request
print(urllib.request.urlopen(sys.argv[1], timeout=10).read().decode().strip())' "$1" 2>/dev/null; }
refused() { [ "$(python3 "$FX/open_cli.py" state 127.0.0.1 "$1")" = refused ]; }
answers() { [ "$(python3 "$FX/open_cli.py" state 127.0.0.1 "$1")" = open ]; }
no_state() { [ ! -e "$RUN_DIR/$1/forwards/$2.fwd" ]; }
state_nonce() { sed -n 's/^nonce=//p' "$RUN_DIR/$1/forwards/$2.fwd" 2>/dev/null; }
state_pid() { sed -n "s/^$3=//p" "$RUN_DIR/$1/forwards/$2.fwd" 2>/dev/null; }
gone() { ! kill -0 "$1" 2>/dev/null; }
forward_ended() {                        # <cname> <box port> <host port>
  no_state "$1" "$2" && refused "$3"
}

# A server in the box, as coder: open_srv.py of the tests on 127.0.0.1.
listens() {                              # <cname> <port>
  docker exec -u coder "$1" python3 -c 'import socket, sys
s = socket.socket()
s.settimeout(1)
sys.exit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)' "$2" >/dev/null 2>&1
}
srv_in_box() {                           # <cname> <port>
  docker exec -i -u coder "$1" sh -c 'cat > /tmp/open_srv.py' < "$FX/open_srv.py" || return 1
  docker exec -d -u coder "$1" python3 /tmp/open_srv.py 127.0.0.1 "$2" "/tmp/srv.$2.ready" || return 1
  wait_for 20 listens "$1" "$2"
}

# The marker of a live process of this script: a session as the forward and
# the next command read it.
STANDIN="" STANDIN_BOX=""
# The stand-in session of a case ends with the case, its marker with it.
# run_case calls this after every case, whatever path the case left by. By
# KILL: a stand-in forked a moment before is still a copy of this script
# with its traps. A TERM there ran the EXIT trap and its teardown in
# the copy, under the cases that came next.
standin_end() {
  [ -n "$STANDIN" ] || return 0
  kill -KILL "$STANDIN" 2>/dev/null
  rm -f "$RUN_DIR/$STANDIN_BOX/.attached.$STANDIN"
  STANDIN=""
}
standin_session() {                      # <cname>
  ( exec sleep 1800 ) >/dev/null 2>&1 &
  STANDIN=$!
  STANDIN_BOX="$1"
  BG_PIDS="$BG_PIDS $STANDIN"
  mkdir -p "$RUN_DIR/$1"
  : > "$RUN_DIR/$1/.attached.$STANDIN"
}

# cleat shell held open in a pseudo-terminal. <name> keeps its output in
# $LOGS/<name>.raw, its status in .raw.status and its keys in <name>.keys.
# The markers of sessions that run: a marker of a gone process is left on
# disk until a reader of the box cleans it, so it is not counted.
markers() {
  local m n=0
  for m in "$RUN_DIR/$1"/.attached.*; do
    [ -e "$m" ] || continue
    kill -0 "${m##*.attached.}" 2>/dev/null && n=$((n + 1))
  done
  printf '%s' "$n"
}
shell_open() {                           # <name> <project dir> <cname>
  local before
  before="$(markers "$3")"
  python3 "$PTYHOLD" --out "$LOGS/$1.raw" --in "$LOGS/$1.keys" --max 1200 --cwd "$2" -- "$CLEAT_COPY" shell \
    >/dev/null 2>&1 </dev/null &
  BG_PIDS="$BG_PIDS $!"
  wait_for 120 more_markers "$3" "$before"
}
more_markers() { [ "$(markers "$1")" -gt "$2" ]; }
# Before each case: no box of this run holds the marker of a live process of
# this script, a stand-in or a cleat shell an earlier case left running. Each
# is ended by its pid and its marker removed. The case log says so.
sessions_clean() {
  local cn m p args n
  standin_end
  for cn in "$C_PLAIN" "$C_CAGED"; do
    [ -n "$cn" ] || continue
    for m in "$RUN_DIR/$cn"/.attached.*; do
      [ -e "$m" ] || continue
      p="${m##*.attached.}"
      case "$p" in ''|*[!0123456789]*) continue ;; esac
      kill -0 "$p" 2>/dev/null || continue
      args="$(ps -o args= -p "$p" 2>/dev/null || true)"
      case " $BG_PIDS " in
        *" $p "*) ;;
        *) case "$args" in *"$CLEAT_COPY"*) ;; *) continue ;; esac ;;
      esac
      printf 'ended a session an earlier case left: pid %s (%s)\n' "$p" "$args" >> "$CASE_LOG"
      kill "$p" 2>/dev/null
      n=0
      while kill -0 "$p" 2>/dev/null && [ "$n" -lt 50 ]; do sleep 0.2; n=$((n + 1)); done
      kill -KILL "$p" 2>/dev/null
      rm -f "$m"
    done
  done
}
shell_close() {                          # <name>
  printf 'exit\r' > "$LOGS/$1.keys" 2>/dev/null
  wait_for 60 test -s "$LOGS/$1.raw.status"
}
shell_out() { strip_ansi < "$LOGS/$1.raw" 2>/dev/null; }

# The processes of a forward of box <cid> on this host: the docker clients of
# its data plane. And in the box: the in-box halves. Each count leaves itself
# out and matches by words of the argv the product writes.
host_clients() {                         # <container id>
  python3 -c 'import os, sys
want = b"\0exec\0-i\0-u\0coder\0" + sys.argv[1].encode() + b"\0/usr/bin/python3\0"
me = os.getpid()
n = 0
for p in os.listdir("/proc"):
    if not p.isdigit() or int(p) == me:
        continue
    try:
        with open("/proc/%s/cmdline" % p, "rb") as f:
            c = f.read()
    except OSError:
        continue
    if want in c:
        n += 1
print(n)' "$1"
}
box_halves() {                           # <cname>
  docker exec -u 0 "$1" python3 -c 'import os
want = b"EXIT_REF" + b"USED = 75"
me = os.getpid()
n = 0
for p in os.listdir("/proc"):
    if not p.isdigit() or int(p) == me:
        continue
    try:
        with open("/proc/%s/cmdline" % p, "rb") as f:
            c = f.read()
    except OSError:
        continue
    if want in c:
        n += 1
print(n)' 2>/dev/null || printf 'unknown'
}
relay_procs() {                          # every supervisor and data plane left
  python3 -c 'import os
me = os.getpid()
n = 0
for p in os.listdir("/proc"):
    if not p.isdigit() or int(p) == me:
        continue
    try:
        with open("/proc/%s/cmdline" % p, "rb") as f:
            c = f.read()
    except OSError:
        continue
    if b"\0__open-relay\0" in c or b"\0--id\0" in c:
        n += 1
print(n)'
}

# ── Images ───────────────────────────────────────────────────────────────────
IMAGE_NOTE=""
ensure_image() {
  local want have
  want="$(docker_dir_hash "$CAND_DIR")"
  [ -n "$want" ] || die "could not hash $CAND_DIR/docker"
  have="$(docker image inspect "$E2E_IMAGE" --format "{{index .Config.Labels \"$E2E_HASH_LABEL\"}}|{{index .Config.Labels \"sh.cleat.image-spec\"}}|{{index .Config.Labels \"sh.cleat.version\"}}" 2>/dev/null || true)"
  if [ "$have" = "$want|$CLI_SPEC|$CLI_VERSION" ]; then
    IMAGE_NOTE="cached, built from this docker/ ($want)"
    return 0
  fi
  say "Building $E2E_IMAGE from $CAND_DIR/docker (log: $LOGS/image-build.log)"
  if ! HOME="$REAL_HOME" docker build -f "$CAND_DIR/docker/Dockerfile" -t "$E2E_IMAGE" \
       --label "sh.cleat.version=$CLI_VERSION" --label "sh.cleat.image-spec=$CLI_SPEC" \
       --label "$E2E_HASH_LABEL=$want" "$CAND_DIR/docker" > "$LOGS/image-build.log" 2>&1; then
    tail -n 20 "$LOGS/image-build.log" >&2
    die "docker build failed, so nothing was tested"
  fi
  IMAGE_NOTE="built now from this docker/ ($want)"
}

# A box of this run, up. Made by `cleat run` when it is not there.
box_up() {                               # <dir> <cname>
  if ! exists "$2"; then xcl "$1" run
  elif ! is_up "$2"; then xcl "$1" start
  fi
  is_up "$2"
}

# ── Teardown ─────────────────────────────────────────────────────────────────
# Every container of this run, for the guard of the engine verbs.
mine() { printf '%s %s cleat-gw-%s' "$C_PLAIN" "$C_CAGED" "$H_CAGED"; }
engine_up() {
  [ "$("$ENGINE" state 2>/dev/null)" = up ] && return 0
  "$ENGINE" start >> "$LOGS/engine.log" 2>&1
}
teardown() {
  local p
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  for p in $BG_PIDS; do kill "$p" 2>/dev/null || true; done
  engine_up || say "  the engine did not come back, so nothing of it could be removed"
  for p in "$P_CAGED" "$P_PLAIN"; do
    if [ -d "$p" ]; then
      ( cd "$p" && "$CLEAT_COPY" open --close --all ) >/dev/null 2>&1 </dev/null || true
    fi
  done
  for p in "$C_CAGED" "$C_PLAIN"; do
    [ -n "$p" ] && exists "$p" && docker rm -f "$p" >/dev/null 2>&1
  done
  if [ -n "$H_CAGED" ] && exists "cleat-gw-$H_CAGED"; then docker rm -f "cleat-gw-$H_CAGED" >/dev/null 2>&1; fi
  if [ -n "$H_CAGED" ]; then docker volume rm "cleat-gw-$H_CAGED-sock" >/dev/null 2>&1 || true; fi
  rm -rf "$SBX"
}
on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$OPT_KEEP" = 1 ]; then
    say "Kept for debugging under $ROOT"
  elif [ "$TORN_DOWN" = 0 ]; then
    say ""
    say "Stopped early: removing what this run made."
    teardown
  fi
  rm -rf "$LOCK"
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ── Setup ────────────────────────────────────────────────────────────────────
enter_sandbox
make_copy
seed_news_seen "$CLEAT_COPY" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"
C_CAGED="$(cd "$P_CAGED" && cli_eval 'container_name_for "$1" main' "$P_CAGED")"
C_PLAIN="$(cd "$P_PLAIN" && cli_eval 'container_name_for "$1" main' "$P_PLAIN")"
H_CAGED="$(cli_eval '_egress_box_hash "$1"' "$C_CAGED")"
[ -n "$C_CAGED" ] && [ -n "$C_PLAIN" ] || die "the CLI under test named no container for the projects"
guard
TORN_DOWN=0
ensure_image
say "cleat open on a Docker engine of its own"
say "  engine           $KIND, $(docker version --format '{{.Server.Version}}' 2>/dev/null)"
say "  CLI              $CLEAT_SRC (v$CLI_VERSION, image spec $CLI_SPEC)"
say "  box image        $E2E_IMAGE, $IMAGE_NOTE"
say "  handshake bound  ${HS_SECS:-none} s, half-close grace $HALF_SECS s"
say ""

# ── Case: a caged box serves a page (I-1) ────────────────────────────────────
c_OP01() {
  op01_body
  # Whatever happened above, the cage goes: the other cases use a box with
  # the network of its own.
  if exists "$C_CAGED"; then
    xcl "$P_CAGED" rm
    [ "$RC" = 0 ] || fail "cleat rm of the caged box said rc $RC"
  fi
  awk '/^\[/{s=($0=="[egress]")} !s' "$CFG" > "$CFG.e2e" 2>/dev/null && cat "$CFG.e2e" > "$CFG" && rm -f "$CFG.e2e"
}
op01_body() {
  local hp body want="open-owned-OP01-$RUN_ID"
  xcl "$P_CAGED" egress allow example.com
  [ "$RC" = 0 ] || { fail "the policy could not be saved: cleat egress allow example.com said rc $RC"; return 0; }
  E2E_CMD_BOUND=600 box_up "$P_CAGED" "$C_CAGED" || { fail "the caged box did not come up"; return 0; }
  want_eq "$(box_net "$C_CAGED")" none "the network of the caged box"
  shell_open op01 "$P_CAGED" "$C_CAGED" || { fail "the cleat shell of the box held no session"; return 0; }
  docker exec -u coder "$C_CAGED" sh -c 'mkdir -p /tmp/www && printf "%s\n" "$1" > /tmp/www/index.html' _ "$want"
  docker exec -d -u coder "$C_CAGED" python3 -m http.server 3000 --bind 127.0.0.1 --directory /tmp/www
  wait_for 20 listens "$C_CAGED" 3000 || { fail "the server in the caged box never listened"; return 0; }
  xcl "$P_CAGED" open --no-browser 3000
  want_eq "$RC" 0 "the exit status of cleat open 3000 of the caged box"
  want_has 'Box "main" is caged. Its page runs in your browser, outside the cage.' "the caged box got no amber line"
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  body="$(fetch "http://localhost:$hp/")"
  want_eq "$body" "$want" "the body of the page through the forward"
  shell_close op01 || fail "the cleat shell did not end"
  OUT="$(shell_out op01)"
  want_has "Closed http://localhost:$hp → port 3000 with the session." "the terminal of the last session did not say the forward closed"
  wait_for 5 forward_ended "$C_CAGED" 3000 "$hp" || fail "the forward is still there after its last session ended"
}

# ── Case: docker stop from outside, then docker start (L-4, L-8) ─────────────
c_OP02() {
  local hp t0 t1 sup
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  standin_session "$C_PLAIN"
  srv_in_box "$C_PLAIN" 3010 || { fail "the server in the box never listened"; return 0; }
  xcl "$P_PLAIN" open --no-browser 3010
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  sup="$(state_pid "$C_PLAIN" 3010 pid)"
  t0="$(now_ms)"
  docker stop "$C_PLAIN" >/dev/null 2>&1 || fail "docker stop of the box failed"
  if wait_for 20 forward_ended "$C_PLAIN" 3010 "$hp"; then
    t1="$(now_ms)"
    remark "ended $(( (t1 - t0) / 1000 )).$(( (t1 - t0) % 1000 / 100 )) s after docker stop was called"
  else
    fail "the forward still stands 20 s after docker stop of its box"
  fi
  wait_for 5 gone "$sup" || fail "the supervisor of the forward still runs after the box stopped"
  docker start "$C_PLAIN" >/dev/null 2>&1 || fail "docker start of the box failed"
  sleep 12
  no_state "$C_PLAIN" 3010 || fail "a forward came back with docker start"
  refused "$hp" || fail "the host port answers after docker start"
  want_eq "$(relay_procs)" 0 "processes of cleat open on the host after docker start"
  xcl "$P_PLAIN" status
  want_has "Forward http://localhost:$hp of box \"main\" ended: the box stopped." "the next command did not say the forward ended with the box"
  xcl "$P_PLAIN" status
  want_not "ended: the box stopped." "the end of the forward was told twice"
}

# ── Case: the engine stops under a live forward (L-4) ────────────────────────
c_OP03() {
  local hp t0 t1
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  standin_session "$C_PLAIN"
  srv_in_box "$C_PLAIN" 3020 || { fail "the server in the box never listened"; return 0; }
  xcl "$P_PLAIN" open --no-browser 3020
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  t0="$(now_ms)"
  CLEAT_E2E_ENGINE_MINE="$(mine)" "$ENGINE" stop >> "$LOGS/engine.log" 2>&1 || fail "the engine did not stop"
  if wait_for 25 forward_ended "$C_PLAIN" 3020 "$hp"; then
    t1="$(now_ms)"
    remark "ended $(( (t1 - t0) / 1000 )).$(( (t1 - t0) % 1000 / 100 )) s after the stop of the engine began"
  else
    fail "the forward still stands 25 s after the engine stopped"
  fi
  want_eq "$(relay_procs)" 0 "processes of cleat open on the host with the engine down"
  # A daemon that comes back by itself (a unit that restarts it, a socket
  # that starts it at the next question) meets the next command with the box
  # stopped. The case is then not run on this host.
  if [ "$("$ENGINE" state 2>/dev/null)" = up ]; then
    not_run "the engine of this host cannot be stopped for good: it answered again before the next command"
  else
    xcl "$P_PLAIN" status
    if ! has "ended: Docker went away." && [ "$("$ENGINE" state 2>/dev/null)" = up ]; then
      not_run "the engine of this host cannot be stopped for good: the next command found it up again"
    else
      want_has "Forward http://localhost:$hp of box \"main\" ended: Docker went away." "the next command did not say the forward ended with the engine"
    fi
  fi
  engine_up || { fail "the engine did not start again"; return 0; }
}

# ── Case: the engine frozen under a new connection (A1-52) ───────────────────
c_OP04() {
  local hp nonce fz t0 res ms rc fzok
  [ -n "$HS_SECS" ] || { fail "the CLI under test has no handshake bound (_OPEN_HANDSHAKE_SECS)"; return 0; }
  engine_up || { fail "the engine is not up"; return 0; }
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  standin_session "$C_PLAIN"
  srv_in_box "$C_PLAIN" 3030 || { fail "the server in the box never listened"; return 0; }
  xcl "$P_PLAIN" open --no-browser 3030
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  nonce="$(state_nonce "$C_PLAIN" 3030)"
  want_eq "$(python3 "$FX/open_cli.py" echo 127.0.0.1 "$hp" before)" before "an echo through the forward before the freeze"
  CLEAT_E2E_ENGINE_MINE="$(mine)" "$ENGINE" freeze 30 >> "$LOGS/engine.log" 2>&1 &
  fz=$!
  BG_PIDS="$BG_PIDS $fz"
  # Frozen once the engine no longer answers. A driver that cannot freeze
  # the engine of this host ends at once with status 3 and says why.
  fzok=0
  wait_for 15 frozen_or_ended "$fz" && fzok=1
  if ! kill -0 "$fz" 2>/dev/null; then
    rc=0
    wait "$fz" 2>/dev/null || rc=$?
    if [ "$rc" = 3 ]; then
      not_run "the engine of this host cannot be frozen: $(tail -n 1 "$LOGS/engine.log" 2>/dev/null | sed 's/^engine-bottle: //')"
    else
      fail "the engine never froze: the freeze ended with status $rc"
    fi
    xcl "$P_PLAIN" open --close 3030
    return 0
  fi
  [ "$fzok" = 1 ] || { fail "the engine never froze"; wait "$fz" 2>/dev/null; return 0; }
  t0="$(now_ms)"
  res="$(python3 "$FX/open_cli.py" firstbyte 127.0.0.1 "$hp")"
  printf 'firstbyte: %s\n' "$res" >> "$CASE_LOG"
  ms="${res#* }"
  case "$res" in
    "reset "*|"eof "*)
      remark "the client was reset $ms ms after its connect, bound $HS_SECS s"
      [ "$ms" -ge $((HS_SECS * 1000 - 1000)) ] || fail "the client was reset after $ms ms, before the handshake bound of $HS_SECS s"
      [ "$ms" -le $((HS_SECS * 1000 + 3000)) ] || fail "the client was reset after $ms ms, past the handshake bound of $HS_SECS s and its slack" ;;
    *) fail "the client of a frozen engine was not reset within its bound: $res" ;;
  esac
  wait "$fz" 2>/dev/null
  wait_for 30 engine_answers || fail "the engine did not answer after the freeze"
  want_eq "$(state_nonce "$C_PLAIN" 3030)" "$nonce" "the state of the forward after the engine went on"
  wait_for 15 echo_after "$hp" || fail "the forward did not serve again after the engine went on"
  xcl "$P_PLAIN" open --close 3030
  wait_for 10 forward_ended "$C_PLAIN" 3030 "$hp" || fail "the forward did not end on --close"
}
# Frozen: the engine takes a question and gives no answer for two seconds.
frozen() {
  local p
  docker -H unix:///var/run/docker.sock info >/dev/null 2>&1 &
  p=$!
  sleep 2
  if kill -0 "$p" 2>/dev/null; then
    kill "$p" 2>/dev/null
    wait "$p" 2>/dev/null
    return 0
  fi
  wait "$p" 2>/dev/null
  return 1
}
# Frozen, or the freeze <pid> ended before it froze anything.
frozen_or_ended() { kill -0 "$1" 2>/dev/null || return 0; frozen; }
engine_answers() { [ "$("$ENGINE" state 2>/dev/null)" = up ]; }
echo_after() { [ "$(python3 "$FX/open_cli.py" echo 127.0.0.1 "$1" after)" = after ]; }

# ── Case: no process left behind (R-7, A1-53) ────────────────────────────────
c_OP05() {
  local hp cid t0 mix h b nonce
  engine_up || { fail "the engine is not up"; return 0; }
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  standin_session "$C_PLAIN"
  srv_in_box "$C_PLAIN" 3040 || { fail "the server in the box never listened"; return 0; }
  xcl "$P_PLAIN" open --no-browser 3040
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  cid="$(box_id "$C_PLAIN")"
  t0="$SECONDS"
  mix="$(bounded 900 python3 "$FX/open_cli.py" mix 127.0.0.1 "$hp" 1000 50 50 2)"
  printf 'mix: %s in %s s\n' "$mix" "$((SECONDS - t0))" >> "$CASE_LOG"
  remark "$mix in $((SECONDS - t0)) s"
  case "$mix" in "echo "*) ;; *) fail "the client of 1000 connections did not finish: $mix" ;; esac
  # Counted two seconds after the last grace ran out: the half-close grace of
  # the in-box half (A1-53). Then again past the kill grace of the data plane.
  sleep $((HALF_SECS + 2))
  h="$(host_clients "$cid")"
  b="$(box_halves "$C_PLAIN")"
  remark "left at +$((HALF_SECS + 2)) s: $h docker clients on the host, $b in-box halves"
  want_eq "$h" 0 "docker clients of the forward left on the host"
  want_eq "$b" 0 "in-box halves left in the box"
  sleep $((KILL_SECS - HALF_SECS))
  remark "left at +$((KILL_SECS + 2)) s: $(host_clients "$cid") docker clients, $(box_halves "$C_PLAIN") in-box halves"
  nonce="$(state_nonce "$C_PLAIN" 3040)"
  xcl "$P_PLAIN" open --close 3040
  wait_for 10 forward_ended "$C_PLAIN" 3040 "$hp" || fail "the forward did not end on --close"
  grep " ${nonce:0:8}\] counts " "$RUN_DIR/$C_PLAIN/logs/open.log" 2>/dev/null | tail -n 1 >> "$CASE_LOG"
}

# ── Case: two sessions, the last one closes (L-3, L-9) ───────────────────────
c_OP06() {
  local hp
  engine_up || { fail "the engine is not up"; return 0; }
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  shell_open op06a "$P_PLAIN" "$C_PLAIN" || { fail "the first cleat shell held no session"; return 0; }
  shell_open op06b "$P_PLAIN" "$C_PLAIN" || { fail "the second cleat shell held no session"; return 0; }
  srv_in_box "$C_PLAIN" 3050 || { fail "the server in the box never listened"; return 0; }
  xcl "$P_PLAIN" open --no-browser 3050
  hp="$(url_port)"
  [ -n "$hp" ] || { fail "cleat open printed no URL line: $OUT"; return 0; }
  shell_close op06a || fail "the first cleat shell did not end"
  OUT="$(shell_out op06a)"
  want_not "Closed http://localhost:$hp" "the first session to end closed the forward while another ran"
  sleep 2
  answers "$hp" || fail "the forward stopped answering when the first of two sessions ended"
  no_state "$C_PLAIN" 3050 && fail "the state of the forward went when the first of two sessions ended"
  want_eq "$(python3 "$FX/open_cli.py" echo 127.0.0.1 "$hp" still)" still "an echo through the forward after the first session ended"
  shell_close op06b || fail "the second cleat shell did not end"
  OUT="$(shell_out op06b)"
  want_has "Closed http://localhost:$hp → port 3050 with the session." "the terminal of the last session did not say the forward closed"
  wait_for 3 forward_ended "$C_PLAIN" 3050 "$hp" || fail "the forward is still there after its last session ended"
}

# ── Cases: the ports of a project's approved .cleat (round H, B-41) ──────────
# The project's .cleat names box ports, approved by a person: the approval
# is taken as cleat takes a yes at a terminal (_cfg_approve PSH with a
# terminal), the question itself is a case of the unit suite. The session
# is cleat shell in a pseudo-terminal: it opens the ports after its marker
# and before its shell, one line each with the address.
approve_ports() {                        # <project dir> <port...>
  local d="$1" p
  shift
  { printf '[caps]\n[ports]\n'; for p in "$@"; do printf '%s\n' "$p"; done; } > "$d/.cleat"
  cli_eval '_is_interactive() { return 0; }; _cfg_snapshot "$1" && _cfg_payloads "$_CFG_SNAP" "$1" && _cfg_approve "$1" PSH; rc=$?; _cfg_snap_drop; exit $rc' "$d"
}
# The host port the session printed for box port <port>, or nothing.
shell_port() {                           # <name> <box port>
  shell_out "$1" | sed -n "s|^  ▸ Forwarded port $2 to http://localhost:\([0123456789]*\) for this session\$|\1|p" | head -n 1
}
shell_says() { shell_out "$1" | grep -F -q -- "$2"; }
# A page of its own on <port> in the box: python's http.server as coder.
page_in_box() {                          # <cname> <port> <text>
  docker exec -u coder "$1" sh -c 'mkdir -p "/tmp/www$1" && printf "%s\n" "$2" > "/tmp/www$1/index.html"' _ "$2" "$3"
  docker exec -d -u coder "$1" python3 -m http.server "$2" --bind 127.0.0.1 --directory "/tmp/www$2"
  wait_for 20 listens "$1" "$2"
}

c_OP07() {
  local h1 h2
  engine_up || { fail "the engine is not up"; return 0; }
  box_up "$P_PLAIN" "$C_PLAIN" || { fail "the box did not come up"; return 0; }
  approve_ports "$P_PLAIN" 3060 3061 || { fail "the .cleat of two ports could not be approved"; rm -f "$P_PLAIN/.cleat"; return 0; }
  page_in_box "$C_PLAIN" 3060 "op07-a-$RUN_ID" || fail "the first server in the box never listened"
  page_in_box "$C_PLAIN" 3061 "op07-b-$RUN_ID" || fail "the second server in the box never listened"
  shell_open op07 "$P_PLAIN" "$C_PLAIN" || { fail "the cleat shell of the box held no session"; rm -f "$P_PLAIN/.cleat"; return 0; }
  wait_for 30 shell_says op07 "Forwarded port 3061 to http://localhost:" || true
  OUT="$(shell_out op07)"
  h1="$(shell_port op07 3060)"
  h2="$(shell_port op07 3061)"
  [ -n "$h1" ] || fail "the session printed no line of port 3060 of .cleat"
  [ -n "$h2" ] || fail "the session printed no line of port 3061 of .cleat"
  want_not "were not forwarded" "a port of .cleat was named as not forwarded"
  if [ -n "$h1" ]; then want_eq "$(fetch "http://localhost:$h1/")" "op07-a-$RUN_ID" "the page of port 3060 at its printed address"; fi
  if [ -n "$h2" ]; then want_eq "$(fetch "http://localhost:$h2/")" "op07-b-$RUN_ID" "the page of port 3061 at its printed address"; fi
  shell_close op07 || fail "the cleat shell did not end"
  if [ -n "$h1" ]; then wait_for 5 forward_ended "$C_PLAIN" 3060 "$h1" || fail "port 3060 of .cleat is still forwarded after the last session ended"; fi
  if [ -n "$h2" ]; then wait_for 5 forward_ended "$C_PLAIN" 3061 "$h2" || fail "port 3061 of .cleat is still forwarded after the last session ended"; fi
  rm -f "$P_PLAIN/.cleat"
}

c_OP08() {
  op08_body
  # The cage goes, as at the end of OP01.
  if exists "$C_CAGED"; then
    xcl "$P_CAGED" rm
    [ "$RC" = 0 ] || fail "cleat rm of the caged box said rc $RC"
  fi
  rm -f "$P_CAGED/.cleat"
  awk '/^\[/{s=($0=="[egress]")} !s' "$CFG" > "$CFG.e2e" 2>/dev/null && cat "$CFG.e2e" > "$CFG" && rm -f "$CFG.e2e"
}
op08_body() {
  local hp shim
  engine_up || { fail "the engine is not up"; return 0; }
  shim="$(cli_eval 'printf "%s" "$_EGRESS_SHIM_PORT"')"
  [ -n "$shim" ] || { fail "the CLI under test named no port of its egress relay"; return 0; }
  xcl "$P_CAGED" egress allow example.com
  [ "$RC" = 0 ] || { fail "the policy could not be saved: cleat egress allow example.com said rc $RC"; return 0; }
  E2E_CMD_BOUND=600 box_up "$P_CAGED" "$C_CAGED" || { fail "the caged box did not come up"; return 0; }
  want_eq "$(box_net "$C_CAGED")" none "the network of the caged box"
  # The port of cleat's own egress relay in a caged box is refused by the
  # forward: the one port that cannot come up.
  approve_ports "$P_CAGED" 3070 "$shim" || { fail "the .cleat of two ports could not be approved"; return 0; }
  page_in_box "$C_CAGED" 3070 "op08-$RUN_ID" || fail "the server in the caged box never listened"
  shell_open op08 "$P_CAGED" "$C_CAGED" || { fail "the cleat shell of the caged box held no session"; return 0; }
  wait_for 30 shell_says op08 "of .cleat was not forwarded" || true
  OUT="$(shell_out op08)"
  hp="$(shell_port op08 3070)"
  [ -n "$hp" ] || { fail "the session printed no line of port 3070 of .cleat"; return 0; }
  want_has "  ! Port $shim of .cleat was not forwarded. cleat open $shim says why." "no amber line named the port that could not come up"
  want_eq "$(printf '%s\n' "$OUT" | grep -c 'not forwarded')" 1 "the lines that name a port not forwarded"
  # The line cleat open prints for a caged box, once (F8 of round F).
  want_eq "$(printf '%s\n' "$OUT" | grep -c 'is caged. Its page runs in your browser, outside the cage.')" 1 "the cage lines of the caged box's ports"
  want_not "✖" "a refusal of the forward printed a red line"
  want_eq "$(fetch "http://localhost:$hp/")" "op08-$RUN_ID" "the page of port 3070 of the caged box at its printed address"
  # The session still runs: its marker stands and its shell answers.
  [ "$(markers "$C_CAGED")" -ge 1 ] || fail "the port that could not come up cost the session"
  printf 'echo op08-shell-$((6*7))\r' > "$LOGS/op08.keys"
  wait_for 20 shell_says op08 "op08-shell-42" || fail "the shell of the session did not answer after the ports came up"
  shell_close op08 || fail "the cleat shell did not end"
  wait_for 5 forward_ended "$C_CAGED" 3070 "$hp" || fail "port 3070 of .cleat is still forwarded after the last session ended"
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_RUN=0 N_NOTRUN=0
FAILED_IDS="" NOTRUN_IDS=""
CASE_NOTRUN=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" title="${TITLES[$1]}" t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_NOTES=""; CASE_NOTRUN=""; OUT=""; RC=0
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail"
  sessions_clean
  "c_$id"
  # The stand-in of the case ends here, whatever path the case left by.
  standin_end
  if [ "$CASE_FAIL" = 0 ] && [ -n "$CASE_NOTRUN" ]; then
    N_NOTRUN=$((N_NOTRUN + 1)); NOTRUN_IDS="$NOTRUN_IDS $id"
    printf '%-5s %-5s %-76s %3ss\n' "-" "$id" "$title" "$((SECONDS - t0))"
    say_not_run "$CASE_NOTRUN"
    return 0
  fi
  N_RUN=$((N_RUN + 1))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  else
    word="ok"; N_OK=$((N_OK + 1))
  fi
  [ -n "$CASE_NOTES" ] && tail="$CASE_NOTES"
  printf '%-5s %-5s %-76s %3ss%s\n' "$word" "$id" "$title" "$((SECONDS - t0))" "${tail:+  ($tail)}"
  if [ "$word" = FAIL ]; then
    cat "$LOGS/$id.fail" 2>/dev/null
    say "      full evidence: $CASE_LOG"
  fi
}

i=0
while [ "$i" -lt "${#IDS[@]}" ]; do
  if selected "${IDS[$i]}"; then run_case "$i"; fi
  i=$((i + 1))
done

# ── Teardown and the verdict ─────────────────────────────────────────────────
LEFT=0
say ""
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep)."
else
  teardown
  for c in $(docker ps -a --format '{{.Names}}' 2>/dev/null); do
    LEFT=$((LEFT + 1)); say "  LEFT BEHIND by this run: container $c"
  done
  n="$(relay_procs)"
  if [ "$n" != 0 ]; then LEFT=$((LEFT + n)); say "  LEFT BEHIND by this run: $n processes of cleat open"; fi
  [ "$LEFT" = 0 ] && say "Teardown: nothing of this run is left"
fi
say ""
verdict="PASS"
rc=0
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ "$LEFT" -gt 0 ]; then verdict="FAIL (left behind)"; rc=1; fi
say "$verdict: $N_OK ok, $N_FAIL failed, $N_NOTRUN not run on this host. Cases run: $N_RUN, in $((SECONDS - T_START))s, on $KIND"
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
if [ -n "$NOTRUN_IDS" ]; then say "  not run on this host:$NOTRUN_IDS"; fi
say "  logs: $LOGS"
exit "$rc"
