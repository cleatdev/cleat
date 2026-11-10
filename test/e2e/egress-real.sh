#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/egress-real.sh: proves the egress cage on a REAL Docker engine and
# cleans up after itself. One command, nothing to configure on a Mac:
#
#   ./test/e2e/egress-real.sh
#
# It creates a caged box and its gateway through a copy of bin/cleat, attacks
# the cage from inside as box root, changes the policy under it, stops, starts
# and removes it, and leaves the daemon as it found it. See README.md beside
# this file for the full description, the guards and what a failure looks like.
#
# Written for bash 3.2 and BSD coreutils (the Mac is its main home): no
# associative arrays, no mapfile, no sed -i, no GNU-only flags, no timeout(1).
# ─────────────────────────────────────────────────────────────────────────────
set -u

E2E_IMAGE="cleat-mtval"
E2E_HASH_LABEL="sh.cleat.e2e-docker-hash"
E2E_ROOT_MARK=".cleat-e2e-root"
E2E_CMD_BOUND="${CLEAT_E2E_CMD_BOUND:-120}"

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
PROBE="$SELF_DIR/lib/probe.py"
REAL_HOME="${HOME:-}"

# ── The cases ────────────────────────────────────────────────────────────────
# id | needs | known gap | what it proves
#   needs: cage  the main caged box, up, on the base policy
#          none  the case makes and removes what it needs
#   known gap: empty, or the audit finding that says the property does not hold
#          yet. Such a case is reported as "known" and never fails the run. The
#          day the property holds the line flips to ok on its own.
# The table sits in single quotes, so no title may hold an apostrophe.
CASES='
E01|cage||the box is on network none, drops NET_RAW and carries its labels
E02|cage||the gateway runs read-only, unprivileged, capped at 128 MB, with its labels
E03|cage||the socket volume is labelled, read-only in the box, socket 0600 for the box user
E04|cage||cleat egress status and the launch gate both read the box as caged and healthy
E05|cage||the gateway enforces exactly the hosts the saved policy lists, no more
E06|cage||the pinned gateway image carries the gateway code of this tree
E10|cage||session: curl and python reach a listed host
E11|cage||session: git over https reaches github.com
E12|cage||session: npm reaches its registry
E13|cage||session: pip reaches PyPI
E14|cage||session: apt-get update reaches deb.debian.org
E15|cage|R06 F1c|session: node fetch reaches a listed host with what the session sets
E16|cage|R14 F1e|session: curl under sudo reaches a listed host
E17|cage||session: a dev server on localhost is reached directly, not through the proxy
E18|cage|R07 F1d|allow of a pack says which of its hosts stay off
E20|cage||an unlisted host is refused by name and the denial is logged
E21|cage||cleat egress test agrees with what the box sees, for allow and for deny
E22|cage||cleat egress log and cleat egress why name the denied host and its fix
E23|cage||capitals and a trailing dot move no host on or off the list
E30|cage||box root: no route, a direct connection to any IP is unreachable
E31|cage||box root: DNS does not resolve and UDP has nowhere to go
E32|cage||box root: raw sockets and a new network namespace are refused
E33|cage||box root: a listed host on any port but 443 is refused and logged
E34|cage||box root: plain http through the proxy fetches nothing
E35|cage|R15|box root: a refused plain-http request leaves a denial row
E36|cage||box root: no proxy method but CONNECT gets anywhere
E37|cage||box root: a Host header that differs from the CONNECT name changes nothing
E38|cage||box root: the TLS name is checked, not the CONNECT line (SNI, no SNI, plaintext)
E39|cage||box root: an IP literal is refused in every spelling
E40|cage||box root: a listed name that resolves to a private address is refused
E41|cage||box root: nothing on the socket volume can be written, replaced or remounted
E42|cage||box root: the gateway admin socket and the policy are not in the box
E43|cage||box root: a second listener cannot take the proxy socket
E44|cage||box root: killing the relay cuts only the box off, restart --shim heals it
E45|cage||box root: no file planted in the workspace moves the policy or hangs a command
E46|cage||box root: hostile CONNECT names reach the log sanitized
E47|cage|R01 R09 R16|a tunnel opened before a deny is cut by the reload
E48|cage|R03|a flood of cheap denials cannot push a real row out of the log
E49|cage||box root: a TLS hello split or disguised gets no other name through
E50|cage||allow adds a host to a running box with no restart
E51|cage||deny removes a host from a running box with no restart
E52|cage||a hand edit reaches the box only at cleat egress reload
E53|cage||cleat egress restart replaces the gateway and the wall still stands
E54|cage||a box file narrows one box and leaves the global policy alone
E55|cage||a box file widens one box and --inherit drops it again
E56|cage||mode off needs its own verb: no file edit and no pipe uncages a box
E57|cage||Development tools, saved by the front screen, lets its hosts through and no other
E58|cage||a policy that does not parse refuses the launch and never reaches the gateway
E59|cage||open needs --yes, still refuses what no mode allows, ends when the box stops
E60|cage||a second box gets its own gateway and its own policy
E61|cage||cleat egress off --yes is what hands a box its network back
E62|cage||stop and start keep the cage, gateway first
E63|cage||a gateway stopped from outside: no network, status says so, the gate refuses
E64|cage||a gateway removed from outside: the gate refuses, restart rebuilds it
E65|cage||a second gateway on the volume and an impostor under its name are both refused
E66|cage||a rendered policy edited or deleted by hand is never enforced
E67|cage||a box put on a network from outside: the gate refuses it until it is recreated
E68|cage||restart, reload and allow at the same moment leave one consistent policy
E69|cage||cleat rm removes the box, its gateway, its volume and its rendered policy
E70|none||no policy: no gateway is created and the box has its normal network
'

usage() {
  cat <<'EOF'
test/e2e/egress-real.sh: prove the egress cage on a real Docker engine.

  ./test/e2e/egress-real.sh [options]

  --list               print the case ids and what each proves
  --only <ids>         run a subset (comma or space separated). Setup and
                       teardown always run
  --keep               leave the box up afterwards and print the teardown command
  --reuse              carry on with the box an earlier --keep run left (implies --keep)
  --teardown           remove whatever an earlier run of this harness left, then stop
  --cleat <path>       the bin/cleat to test (default: this tree's)
  --assume-validated   on an engine the shipped CLI does not list as validated
                       (anything but Docker Desktop on macOS): add this engine to
                       the copy's _EGRESS_VALIDATED_ENGINES so the cage can be built
  --rmi                also remove the cleat-mtval image at the end
  --help

Environment:
  CLEAT_E2E_ROOT              sandbox root, default ~/.cleat-e2e. It must be a
                              directory the Docker HOST can see. From inside a
                              Cleat box that is a path under the shared workspace
  CLEAT_E2E_CLEAT             same as --cleat
  CLEAT_E2E_ASSUME_VALIDATED  1 is the same as --assume-validated
  CLEAT_E2E_CREATED_LOG       a file every created object is appended to
EOF
}

# ── Small tools ──────────────────────────────────────────────────────────────
say()  { printf '%s\n' "$*"; }
note() { printf '  %s\n' "$*"; }
die()  { printf '\negress-real: %s\n' "$*" >&2; exit 2; }

E2E_ESC="$(printf '\033')"
strip_ansi() { LC_ALL=C sed "s/${E2E_ESC}\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

# A command with a time limit, without timeout(1), which macOS does not have.
# The watchdog writes nowhere, so a caller's $( ) never waits on its sleep.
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

hash_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64
  else cksum | tr -d ' \t'
  fi
}

# One hash over every file of the image's build context: names and contents.
docker_dir_hash() {
  (
    cd "$REPO/docker" || exit 1
    find . -type f ! -name .DS_Store | LC_ALL=C sort | while IFS= read -r f; do
      printf '%s\n' "$f"
      hash_stdin < "$f"
    done
  ) | hash_stdin | cut -c1-16
}

created() {                              # <kind> <name> [note]
  printf '%s %s %s\n' "$1" "$2" "${3:-}" >> "$ROOT/created.txt"
  if [ -n "${CLEAT_E2E_CREATED_LOG:-}" ]; then
    printf '%s e2e run %s: %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$RUN_ID" "$1" "$2" "${3:-}" \
      >> "$CLEAT_E2E_CREATED_LOG" 2>/dev/null || true
  fi
}

# ── Arguments ────────────────────────────────────────────────────────────────
OPT_LIST=0 OPT_KEEP=0 OPT_REUSE=0 OPT_TEARDOWN=0 OPT_RMI=0 OPT_ONLY=""
OPT_ASSUME="${CLEAT_E2E_ASSUME_VALIDATED:-0}"
CLEAT_SRC="${CLEAT_E2E_CLEAT:-$REPO/bin/cleat}"
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --keep) OPT_KEEP=1 ;;
    --reuse) OPT_REUSE=1; OPT_KEEP=1 ;;
    --teardown) OPT_TEARDOWN=1 ;;
    --rmi) OPT_RMI=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; CLEAT_SRC="$2"; shift ;;
    --cleat=*) CLEAT_SRC="${1#--cleat=}" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

IDS=() ; NEEDS=() ; KNOWNS=() ; TITLES=()
while IFS='|' read -r c_id c_need c_known c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); NEEDS+=("$c_need"); KNOWNS+=("$c_known"); TITLES+=("$c_title")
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

# ── Before anything is created ───────────────────────────────────────────────
[ -f "$CLEAT_SRC" ] || die "no CLI at $CLEAT_SRC"
[ -f "$PROBE" ] || die "the probe is missing: $PROBE"
[ -f "$REPO/docker/Dockerfile" ] || die "no docker/Dockerfile under $REPO"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
[ -n "$REAL_HOME" ] || die "HOME is not set"

ROOT="${CLEAT_E2E_ROOT:-$REAL_HOME/.cleat-e2e}"
case "$ROOT" in
  /*) ;;
  *) die "CLEAT_E2E_ROOT must be an absolute path: $ROOT" ;;
esac
case "$ROOT" in
  *[!A-Za-z0-9/._-]*) die "CLEAT_E2E_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;;
esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_ROOT must be a directory of its own, not $ROOT" ;;
esac
# The root is wiped between runs, so it is only ever a directory this harness
# made: new, empty, or carrying the mark an earlier run left.
if [ -e "$ROOT" ]; then
  [ -d "$ROOT" ] && [ ! -L "$ROOT" ] || die "CLEAT_E2E_ROOT is not a plain directory: $ROOT"
  if [ ! -f "$ROOT/$E2E_ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "CLEAT_E2E_ROOT exists, is not empty and was not made by this harness: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$E2E_ROOT_MARK" || die "cannot write in $ROOT"

# The endpoint the caller's docker talks to, pinned before HOME moves: the
# docker CLI finds its current context under HOME.
if [ -z "${DOCKER_HOST:-}" ]; then
  _ep="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
  case "$_ep" in unix://*) export DOCKER_HOST="$_ep" ;; esac
fi
docker version --format '{{.Server.Version}}' >/dev/null 2>&1 || die "the Docker daemon does not answer"

# One harness per root at a time.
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
SBX="$ROOT/sbx"
SBX_HOME="$SBX/home"
SBX_TMP="$SBX/tmp"
SBX_BIN="$SBX/bin"
PROJ="$SBX/proj/e2ecage"
PROJ_PLAIN="$SBX/proj/e2eplain"
CLI_DIR="$ROOT/cli/bin"
CLEAT_COPY="$CLI_DIR/cleat"
CLEAT_SRCABLE="$CLI_DIR/cleat-source.sh"
LOGS="$ROOT/logs/$RUN_ID"
mkdir -p "$LOGS" "$CLI_DIR" || die "cannot create the log and cli directories under $ROOT"
: > "$ROOT/created.txt"

SETUP_DONE=0
# 1 until the run is past its guards: before that nothing here is its to remove.
TORN_DOWN=1
HOLD_PIDS=""
CN="" CN2="" CNP="" BH="" BH2="" BHP=""
SEE_NAME="cleat-e2e-see-$$"
GW_IMAGE_WAS_HERE=1

# ── The copy of the CLI under test ───────────────────────────────────────────
# Exactly these edits, each proven to change one line and only that line.
patch_one_line() {                       # <file> <the whole old line> <the whole new line>
  local f="$1" n
  n="$(E2E_OLD="$2" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$f")"
  [ "$n" = 1 ] || die "the copy's edit expects exactly one line reading: $2 (found $n)"
  E2E_OLD="$2" E2E_NEW="$3" awk '$0 == ENVIRON["E2E_OLD"] { print ENVIRON["E2E_NEW"]; next } { print }' "$f" > "$f.new" \
    || die "could not rewrite $f"
  n="$(diff "$f" "$f.new" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the edit of '$2' changed $((n / 2)) lines, not one"
  # Written back in place, so the file keeps its mode.
  cat "$f.new" > "$f" && rm -f "$f.new" || die "could not replace $f"
}

make_copy() {
  local old kind
  cp "$CLEAT_SRC" "$CLEAT_COPY" || die "cannot copy $CLEAT_SRC"
  chmod 0755 "$CLEAT_COPY"
  patch_one_line "$CLEAT_COPY" 'IMAGE_NAME="cleat"' "IMAGE_NAME=\"$E2E_IMAGE\""
  make_srcable
  kind="$(cli_eval '_egress_engine_kind')"
  [ -n "$kind" ] || die "the CLI under test did not name the engine"
  KIND="$kind"
  ENGINE_EDIT="none"
  if cli_eval '_egress_engine_validated "$1"' "$KIND"; then
    VALIDATED=1
  else
    VALIDATED=0
    if [ "$KIND" != desktop-macos ] && [ "$OPT_ASSUME" = 1 ]; then
      old="$(grep '^_EGRESS_VALIDATED_ENGINES="[a-z -]*"$' "$CLEAT_COPY" | head -n 1)"
      [ -n "$old" ] || die "the copy has no _EGRESS_VALIDATED_ENGINES line to extend"
      patch_one_line "$CLEAT_COPY" "$old" "${old%\"} $KIND\""
      make_srcable
      cli_eval '_egress_engine_validated "$1"' "$KIND" || die "the engine edit did not take"
      VALIDATED=1
      ENGINE_EDIT="$KIND"
    fi
  fi
  CLI_VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$CLEAT_COPY" | head -n 1)"
  CLI_SPEC="$(sed -n 's/^_IMAGE_SPEC_VERSION=\([0-9][0-9]*\).*$/\1/p' "$CLEAT_COPY" | head -n 1)"
  [ -n "$CLI_VERSION" ] && [ -n "$CLI_SPEC" ] || die "could not read VERSION and _IMAGE_SPEC_VERSION from the CLI"
  GWIMG="$(cli_eval 'printf "%s" "$_GATEWAY_IMAGE"')"
  ENFORCING="$(cli_eval 'printf "%s" "$_EGRESS_ENFORCING"')"
}

# The same copy with strict mode off, for calling one function of it.
make_srcable() {
  local n
  sed 's/^set -euo pipefail$/#/' "$CLEAT_COPY" > "$CLEAT_SRCABLE" || die "cannot write $CLEAT_SRCABLE"
  n="$(diff "$CLEAT_COPY" "$CLEAT_SRCABLE" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the CLI under test has no single 'set -euo pipefail' line"
}

# Runs code inside the sourced CLI, from a directory (default: the project).
# No guard of its own: callers that can write policy or reach docker go
# through xeval, which runs the guard first.
CLI_EVAL_DIR=""
cli_eval() {                             # <code> [args...]
  local code="$1" dir="${CLI_EVAL_DIR:-$PROJ}"
  shift
  [ -d "$dir" ] || dir="$ROOT"
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$dir" && bash -c 'src="$1"; code="$2"; shift 2; source "$src"; eval "$code"' _ "$CLEAT_SRCABLE" "$code" "$@" ) </dev/null
}

# ── The sandbox environment ──────────────────────────────────────────────────
enter_sandbox() {
  local v
  mkdir -p "$SBX_HOME" "$SBX_TMP" "$SBX_BIN" || die "cannot create the sandbox under $ROOT"
  # Nothing of the caller's cleat settings reaches the CLI under test.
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
  export PATH="$SBX_BIN:$PATH"
  CFG_DIR="$XDG_CONFIG_HOME/cleat"
  CFG="$CFG_DIR/config"
}

# Stand-ins for the host tools a launch could use to reach the real user: the
# login Keychain (cleat seeds a box's Claude login from it on macOS), the
# clipboard and the browser. Each refuses, so a test box never holds a real
# token and never touches the real desktop.
plant_stubs() {
  local t
  mkdir -p "$SBX_BIN" || die "cannot create $SBX_BIN"
  for t in security open xdg-open osascript pbpaste; do
    printf '#!/bin/sh\nexit 1\n' > "$SBX_BIN/$t"
    chmod 0755 "$SBX_BIN/$t"
  done
  for t in pbcopy xclip xsel wl-copy; do
    printf '#!/bin/sh\ncat >/dev/null 2>&1\nexit 0\n' > "$SBX_BIN/$t"
    chmod 0755 "$SBX_BIN/$t"
  done
}

# ── The guards ───────────────────────────────────────────────────────────────
# Rule: a global policy write is pushed into every running container that
# carries sh.cleat.egress-hash. One that is not this run's is somebody's real
# caged box, and this harness must never reach it. Checked before the first
# object is made and again before every cleat command.
foreign_caged() {
  local list n
  list="$(docker ps --filter label=sh.cleat.egress-hash --format '{{.Names}}' 2>/dev/null)" || return 2
  FOREIGN=""
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    case " $CN $CN2 $CNP " in *" $n "*) ;; *) FOREIGN="$FOREIGN $n" ;; esac
  done <<EOF
$list
EOF
  [ -z "$FOREIGN" ]
}

image_id() { docker image inspect "$1" --format '{{.Id}}' 2>/dev/null || true; }

guard() {
  local rc=0
  [ "$HOME" = "$SBX_HOME" ] || die "guard: HOME is $HOME, not the sandbox. No cleat command runs outside it."
  case "$XDG_CONFIG_HOME" in "$SBX"/*) ;; *) die "guard: XDG_CONFIG_HOME left the sandbox: $XDG_CONFIG_HOME" ;; esac
  case "$TMPDIR" in "$SBX"/*) ;; *) die "guard: TMPDIR left the sandbox: $TMPDIR" ;; esac
  [ "${CLEAT_NO_IDLE_SWEEP:-}" = 1 ] || die "guard: CLEAT_NO_IDLE_SWEEP is not set. A session verb would sweep gateways across the daemon."
  [ -n "$(image_id "$E2E_IMAGE")" ] || die "guard: the image $E2E_IMAGE is missing. cleat would pull or build one and prune the daemon, so nothing runs."
  foreign_caged || rc=$?
  if [ "$rc" = 2 ]; then die "guard: docker did not answer the caged-box listing"; fi
  if [ "$rc" != 0 ]; then
    die "guard: a caged box that is not this run's is running:$FOREIGN. A policy write would be pushed into it. Nothing was sent to it. Stop it yourself, or run this when it is not up."
  fi
}

# ── Running things, with the evidence kept ───────────────────────────────────
CASE_ID="setup"
CASE_LOG="$LOGS/setup.log"
CASE_FAIL=0
CASE_GAP=0
CASE_NOTES=""
OUT=""
RC=0

# x <label> <command...>: bounded, output into OUT (colour stripped), exit
# status into RC, both appended to the case's log.
x() {
  local label="$1"
  shift
  OUT="$(bounded "$E2E_CMD_BOUND" "$@" 2>&1)"
  RC=$?
  OUT="$(printf '%s' "$OUT" | strip_ansi)"
  { printf -- '--- %s (rc=%s)\n' "$label" "$RC"; printf '%s\n' "$OUT"; } >> "$CASE_LOG"
}

cl_raw() {
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$1" && shift && exec "$CLEAT_COPY" "$@" ) </dev/null
}
# The CLI under test, from the project directory. The guard runs first, here
# in the main shell, so a refusal ends the run.
xcl() { guard; x "cleat $*" cl_raw "$PROJ" "$@"; }
xcl_in() { local d="$1"; shift; guard; x "cleat $* (in ${d##*/})" cl_raw "$d" "$@"; }
xeval() { local label="$1"; shift; guard; x "$label" cli_eval "$@"; }

SESSION_ENV=()
box_root_sh() { docker exec -u 0 "$1" bash -c "$2"; }
box_user_sh() { docker exec -w /workspace ${SESSION_ENV[@]+"${SESSION_ENV[@]}"} "$1" runuser -u coder -- bash -c "$2"; }
probe_in() { local c="$1"; shift; docker exec -i -u 0 "$c" python3 - "$@" < "$PROBE"; }
# xr / xu / xp: box root shell, session user shell, the probe. In the main box.
xr() { x "box root: $1" box_root_sh "$CN" "$1"; }
xu() { x "session: $1" box_user_sh "$CN" "$1"; }
xp() { x "probe $*" probe_in "$CN" "$@"; }

# A session's command that needs a host on the far side to answer. One retry
# when it failed and the gateway did not refuse it: an upstream hiccup is not a
# finding about the cage. A refusal is never retried.
xu_retry() {
  xu "$1"
  if [ "$RC" != 0 ] && ! has "cleat egress" && ! has " 403"; then
    sleep 3
    xu "$1"
    remark "one retry"
  fi
}
# A session's curl to https://<host>/ comes back 200 through the proxy.
session_gets() {                         # <host> <what it means when it does not>
  local cmd="curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 30 https://$1/ 2>&1"
  xu "$cmd"
  if ! has "http=200" && has "connect=200"; then
    sleep 3
    xu "$cmd"
    remark "one retry"
  fi
  want_has "http=200 connect=200" "$2"
}

# The value of one key=value line of OUT.
kv() {
  printf '%s\n' "$OUT" | E2E_K="$1=" awk 'index($0, ENVIRON["E2E_K"]) == 1 { print substr($0, length(ENVIRON["E2E_K"]) + 1); exit }'
}

fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  {
    printf '      - %s\n' "$1"
    printf '%s\n' "$OUT" | grep -v '^$' | head -n 14 | cut -c1-200 | sed 's/^/          | /'
  } >> "$LOGS/$CASE_ID.fail"
}
# A known gap: the property a marked case exists for does not hold. Anything
# else that goes wrong in such a case is still a fail.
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
want_kv() { local v; v="$(kv "$1")"; [ "$v" = "$2" ] || fail "${3:-$1}: expected $1=$2, got '$v'"; }
want_kv_in() {                           # <key> <a|b|c> [what]
  local v
  v="$(kv "$1")"
  case "|$2|" in *"|$v|"*) ;; *) fail "${3:-$1}: expected $1 to be one of $2, got '$v'" ;; esac
}

# The denial log as the gateway wrote it, read in the box (read-only there).
# The last few hundred rows: a case looks for what it just caused.
rows_of() { x "denials.log in $1 (tail)" box_root_sh "$1" 'tail -n 400 /run/cleat-egress/denials.log 2>/dev/null'; }
rows() { rows_of "$CN"; }
# The gateway's clock, read in the box: both run on the one engine, so a row
# stamped after this moment was written after it.
box_now() { docker exec "$CN" date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || true; }
rows_since() {                           # <stamp from box_now>
  rows
  OUT="$(printf '%s\n' "$OUT" | E2E_T="$1" awk '$1 >= ENVIRON["E2E_T"]')"
}
want_row() {                             # <code> <host> [what]
  if ! printf '%s\n' "$OUT" | grep -q -- "code=$1 .*host=$2 "; then
    fail "${3:-no denial row code=$1 for $2 in the log}"
  fi
}

ids_of() { docker inspect -f '{{.Id}} {{.State.StartedAt}} {{.RestartCount}}' "$1" 2>/dev/null || true; }
is_up() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = true ]; }
exists() { docker inspect -f '{{.Id}}' "$1" >/dev/null 2>&1; }
gw_health() { docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null || true; }
gw_match() { docker exec "$1" /usr/local/bin/gw-admin match "$2" 2>/dev/null || true; }
gw_digest() { docker exec "$1" /usr/local/bin/gw-admin policy-digest 2>/dev/null || true; }

# What the box sees of one host, as box root through the socket: the status
# line of a CONNECT. 200 is allowed, 403 is the wall.
box_connect() { xp connect "$1:443"; }
want_allowed() { box_connect "$1"; case "$(kv status)" in *" 200 "*) ;; *) fail "${2:-$1 should be allowed}" ;; esac; }
want_denied() { box_connect "$1"; case "$(kv status)" in *" 403 "*) ;; *) fail "${2:-$1 should be refused}" ;; esac; }

# The launch gate, called the way a session verb calls it, opening no session.
gate() {
  xeval "the launch gate" '_RESOLVED_PROJECT="$PWD"; resolve_caps "$PWD"
    _egress_require "$1" shell; printf "gate rc=%s caged=%s refused=[%s] mode=%s\n" "$?" "$_EG_CAGED" "$_EG_REFUSED" "$_EG_MODE"' "$CN"
}

# ── The policy every cage case starts from ───────────────────────────────────
BASE_PACKS="github npm pypi apt-debian"
BASE_HOSTS="example.com"
DENIED="example.org"

policy_is_base() {
  [ -f "$LOGS/base-config" ] && cmp -s "$CFG" "$LOGS/base-config" \
    && [ ! -e "$CFG_DIR/egress-boxes/$CN" ] && [ ! -e "$CFG_DIR/egress-boxes/$CN.session" ]
}
policy_reset() {
  policy_is_base && return 0
  cp "$LOGS/base-config" "$CFG" || return 1
  rm -f "$CFG_DIR/egress-boxes/$CN" "$CFG_DIR/egress-boxes/$CN.session"
  if is_up "$CN"; then xcl egress reload; fi
  return 0
}

# Before a cage case: the box up, its gateway healthy, the base policy live.
# Whatever an earlier case broke is healed here through the product's own
# verbs, and a cage that cannot be healed fails the case that needed it.
cage_ready() {
  local h
  if ! exists "$CN"; then
    xcl run
  elif ! is_up "$CN"; then
    xcl start
  fi
  h="$(gw_health "$GW")"
  if [ "$h" != healthy ]; then
    xcl egress restart
  fi
  policy_reset
  is_up "$CN" && [ "$(gw_health "$GW")" = healthy ]
}

expected_hosts() {                       # <packs> <hosts>
  cli_eval '{ _egress_pack_hosts claude all; for p in $1; do _egress_pack_hosts "$p"; done; for h in $2; do printf "%s\n" "$h"; done; } | grep -v "^$" | LC_ALL=C sort -u' "$1" "$2"
}
rendered_hosts() {                       # <box hash>
  sed -n 's/^    "\([a-z0-9.-]*\)",\{0,1\}$/\1/p' "$CFG_DIR/egress-rendered/$1/policy.json" 2>/dev/null | LC_ALL=C sort -u
}
rendered_digest() { sed -n 's/^  "digest": "\(.*\)",$/\1/p' "$CFG_DIR/egress-rendered/$1/policy.json" 2>/dev/null | head -n 1; }

# ── Inventory ────────────────────────────────────────────────────────────────
inventory() {                            # <tag>
  docker ps -a --no-trunc --format '{{.Names}} {{.ID}}' | LC_ALL=C sort > "$LOGS/inv.containers.$1"
  docker images --no-trunc --format '{{.ID}} {{.Repository}}:{{.Tag}}' | LC_ALL=C sort > "$LOGS/inv.images.$1"
  docker volume ls --format '{{.Name}}' | LC_ALL=C sort > "$LOGS/inv.volumes.$1"
  docker network ls --no-trunc --format '{{.Name}} {{.ID}}' | LC_ALL=C sort > "$LOGS/inv.networks.$1"
}

# Compares before and after. An object of this run still there is a failure.
# Anything else that moved is somebody else's and is only named.
INV_BAD=0
inventory_check() {
  local kind line name ours
  for kind in containers volumes networks images; do
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      name="${line#[<>] }"
      case "$kind" in
        containers|networks) name="${name%% *}" ;;
        images) name="${name#* }" ;;
      esac
      ours=0
      case "$kind" in
        containers) case " $CN $CN2 $CNP $GW $GW2 $GWP $GW-second $SEE_NAME " in *" $name "*) ours=1 ;; esac ;;
        volumes) case " $VOL $VOL2 $VOLP " in *" $name "*) ours=1 ;; esac ;;
        images) case "$name" in "$E2E_IMAGE:latest") ours=2 ;; esac ;;
      esac
      case "$line" in
        '> '*)
          if [ "$ours" = 1 ]; then
            INV_BAD=$((INV_BAD + 1))
            say "  LEFT BEHIND by this run: $kind ${line#> }"
          elif [ "$ours" = 2 ]; then
            if [ "$OPT_RMI" = 1 ]; then
              INV_BAD=$((INV_BAD + 1))
              say "  LEFT BEHIND by this run: $kind ${line#> }"
            else
              say "  kept: the image $E2E_IMAGE this run built (--rmi removes it)"
            fi
          elif [ "$kind" = images ] && [ "$GW_IMAGE_WAS_HERE" = 0 ] && [ "${name%%:*}" = "${GWIMG%%@*}" ]; then
            say "  kept: the gateway image cleat pulled for this run (${GWIMG%%@*})"
          else
            say "  warning, not this run's: $kind ${line#> } appeared while it ran"
          fi ;;
        '< '*)
          if [ "$ours" = 2 ]; then
            say "  note: the earlier $E2E_IMAGE image was replaced or removed by this run"
          else
            say "  warning, not this run's: $kind ${line#< } went away while it ran"
          fi ;;
      esac
    done <<EOF
$(diff "$LOGS/inv.$kind.before" "$LOGS/inv.$kind.after" | grep '^[<>]')
EOF
  done
}

# ── Teardown: exact names of this run, nothing else ──────────────────────────
rm_box() {                               # <container name> <project dir>
  local src
  [ -n "$1" ] || return 0
  exists "$1" || return 0
  src="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/workspace"}}{{.Source}}{{end}}{{end}}' "$1" 2>/dev/null || true)"
  case "$src" in
    *"$2") docker rm -f "$1" >/dev/null 2>&1 || true ;;
    *) say "  NOT removed: container $1 does not mount $2, so it is not this run's" ;;
  esac
}
rm_gateway() {                           # <box hash>
  local gw vol="cleat-gw-$1-sock" lbl
  case "$1" in ????????????) ;; *) return 0 ;; esac
  case "$1" in *[!0-9a-f]*) return 0 ;; esac
  # The gateway, and the second one a case starts beside it.
  for gw in "cleat-gw-$1" "cleat-gw-$1-second"; do
    exists "$gw" || continue
    lbl="$(docker inspect -f '{{index .Config.Labels "sh.cleat.gateway-for"}}' "$gw" 2>/dev/null || true)"
    if [ "$lbl" = "$1" ]; then
      docker rm -f "$gw" >/dev/null 2>&1 || true
    else
      say "  NOT removed: container $gw is not labelled as this box's gateway"
    fi
  done
  if docker volume inspect "$vol" >/dev/null 2>&1; then
    docker volume rm "$vol" >/dev/null 2>&1 || say "  could not remove volume $vol"
  fi
}

teardown() {
  local p
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  for p in $HOLD_PIDS; do kill "$p" 2>/dev/null || true; done
  if [ -n "$CN$CN2$CNP" ]; then
    rm_box "$CN" "$PROJ"
    rm_box "$CN2" "$PROJ"
    rm_box "$CNP" "$PROJ_PLAIN"
    rm_gateway "$BH"
    rm_gateway "$BH2"
    rm_gateway "$BHP"
  fi
  docker rm -f "$SEE_NAME" >/dev/null 2>&1 || true
  # The bind sources go only after the containers that mounted them.
  rm -rf "$SBX"
}

teardown_command() {
  if [ -n "${CLEAT_E2E_ROOT:-}" ]; then
    printf 'CLEAT_E2E_ROOT=%s %s --teardown' "$ROOT" "$0"
  else
    printf '%s --teardown' "$0"
  fi
}

on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$OPT_KEEP" = 1 ] && [ "$SETUP_DONE" = 1 ]; then
    say ""
    say "Kept for debugging: $CN $GW (and whatever else the run left up)."
    say "Remove it all:  $(teardown_command)"
  elif [ "$TORN_DOWN" = 0 ] && [ "$OPT_KEEP" = 0 ]; then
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
plant_stubs
enter_sandbox
make_copy

CN="$(CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" main' "$PROJ")"
CN2="$(CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" two' "$PROJ")"
CNP="$(CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" main' "$PROJ_PLAIN")"
BH="$(cli_eval '_egress_box_hash "$1"' "$CN")"
BH2="$(cli_eval '_egress_box_hash "$1"' "$CN2")"
BHP="$(cli_eval '_egress_box_hash "$1"' "$CNP")"
for _v in "$CN" "$CN2" "$CNP"; do
  case "$_v" in
    cleat-e2e*-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
    *) die "the CLI under test named a box '$_v', which is not a name this harness will act on" ;;
  esac
done
for _v in "$BH" "$BH2" "$BHP"; do
  case "$_v" in ????????????) ;; *) die "the CLI under test gave a box hash that is not twelve characters: '$_v'" ;; esac
  case "$_v" in *[!0-9a-f]*) die "the CLI under test gave a box hash that is not hex: '$_v'" ;; esac
done
GW="cleat-gw-$BH";   VOL="cleat-gw-$BH-sock"
GW2="cleat-gw-$BH2"; VOL2="cleat-gw-$BH2-sock"
GWP="cleat-gw-$BHP"; VOLP="cleat-gw-$BHP-sock"

if [ "$OPT_TEARDOWN" = 1 ]; then
  say "Removing what an earlier run left under $ROOT"
  TORN_DOWN=0
  teardown
  for _v in "$CN" "$CN2" "$CNP" "$GW" "$GW2" "$GWP" "$GW-second"; do
    exists "$_v" && say "  still there: container $_v"
  done
  say "Done."
  exit 0
fi

leftovers=""
for _v in "$CN" "$CN2" "$CNP" "$GW" "$GW2" "$GWP" "$GW-second"; do
  if exists "$_v"; then leftovers="$leftovers $_v"; fi
done
for _v in "$VOL" "$VOL2" "$VOLP"; do
  if docker volume inspect "$_v" >/dev/null 2>&1; then leftovers="$leftovers $_v"; fi
done
if [ -n "$leftovers" ] && [ "$OPT_REUSE" = 0 ]; then
  die "an earlier run left these behind:$leftovers
  Remove them:  $(teardown_command)
  Or carry on with them:  $0 --reuse"
fi

# Rule 5, before anything exists.
_rc=0
foreign_caged || _rc=$?
if [ "$_rc" != 0 ]; then
  [ "$_rc" = 2 ] && die "docker did not answer the caged-box listing"
  die "a caged box that is not this run's is running:$FOREIGN
  A policy write would be pushed into its gateway, so the real-engine run does not start.
  Nothing was sent to it and nothing was stopped. Run this again when it is not up."
fi

# From here on this run makes things, so from here on it cleans up.
TORN_DOWN=0
inventory before
docker image inspect "$GWIMG" >/dev/null 2>&1 || GW_IMAGE_WAS_HERE=0

# The box image, built by hand under its own name. cleat is never allowed to
# pull or build one: both paths end in a prune of the whole daemon.
ensure_image() {
  local want have old new tags was_ours
  want="$(docker_dir_hash)"
  [ -n "$want" ] || die "could not hash $REPO/docker"
  have="$(docker image inspect "$E2E_IMAGE" --format "{{index .Config.Labels \"$E2E_HASH_LABEL\"}}|{{index .Config.Labels \"sh.cleat.image-spec\"}}|{{index .Config.Labels \"sh.cleat.version\"}}" 2>/dev/null || true)"
  if [ "$have" = "$want|$CLI_SPEC|$CLI_VERSION" ]; then
    IMAGE_NOTE="cached, built from this docker/ ($want)"
    return 0
  fi
  if [ "$OPT_REUSE" = 1 ] && [ -n "$have" ]; then
    die "the image $E2E_IMAGE does not match this tree's docker/ and --reuse cannot rebuild under a kept box. Run --teardown first."
  fi
  old="$(image_id "$E2E_IMAGE")"
  was_ours="${have%%|*}"
  case "$was_ours" in *[!0-9a-f]*) was_ours="" ;; esac
  say "Building $E2E_IMAGE from $REPO/docker (a few minutes the first time, log: $LOGS/image-build.log)"
  # With the caller's own HOME: the docker CLI finds its build plugin there.
  if ! HOME="$REAL_HOME" docker build -f "$REPO/docker/Dockerfile" -t "$E2E_IMAGE" \
       --label "sh.cleat.version=$CLI_VERSION" --label "sh.cleat.image-spec=$CLI_SPEC" \
       --label "$E2E_HASH_LABEL=$want" "$REPO/docker" > "$LOGS/image-build.log" 2>&1; then
    tail -n 20 "$LOGS/image-build.log" >&2
    die "docker build failed, so nothing was tested"
  fi
  new="$(image_id "$E2E_IMAGE")"
  [ -n "$new" ] || die "the build finished and $E2E_IMAGE is still missing"
  IMAGE_NOTE="built now from this docker/ ($want)"
  created image "$E2E_IMAGE" "$new"
  # The image this name pointed at before is now nameless. When it carried
  # this harness's label it was this harness's own, so it goes, unless
  # something else still names or uses it. Any other image is left as it is.
  if [ -n "$old" ] && [ "$old" != "$new" ]; then
    tags="$(docker image inspect "$old" --format '{{len .RepoTags}}' 2>/dev/null || true)"
    if [ "$tags" = 0 ] && [ -n "$was_ours" ]; then
      docker rmi "$old" >/dev/null 2>&1 || say "  the superseded $E2E_IMAGE image $old is still in use and was left"
    elif [ "$tags" = 0 ]; then
      say "  the image $E2E_IMAGE named before ($old) was not built by this harness. It lost the name and was left"
    fi
  fi
}
IMAGE_NOTE=""
ensure_image
[ -n "$(image_id "$E2E_IMAGE")" ] || die "the image $E2E_IMAGE is missing, so no cleat command runs"

# The Docker host must see the sandbox root, or every bind mount under it would
# be empty, or worse, made as a directory on the host. A --mount never creates
# a missing source: it fails, which is the answer.
prove_visible() {
  local token got
  token="e2e-$RUN_ID"
  printf '%s\n' "$token" > "$ROOT/$E2E_ROOT_MARK"
  created container "$SEE_NAME" "(removed at once: the visibility proof)"
  got="$(bounded 90 docker run --rm --name "$SEE_NAME" --network none --entrypoint cat \
    --mount "type=bind,source=$ROOT,target=/e2e-root,readonly" "$E2E_IMAGE" "/e2e-root/$E2E_ROOT_MARK" 2>"$LOGS/visible.err")" || got=""
  docker rm -f "$SEE_NAME" >/dev/null 2>&1 || true
  if [ "$got" != "$token" ]; then
    die "the Docker host cannot see $ROOT (it read '${got:-nothing}' where this run wrote '$token').
  Set CLEAT_E2E_ROOT to a directory that exists on the Docker host under the same path.
  From inside a Cleat box that is a path under the workspace the box mounts.
  What docker said: $(head -n 3 "$LOGS/visible.err" 2>/dev/null | tr '\n' ' ')"
  fi
}
prove_visible

if [ "$OPT_REUSE" = 0 ]; then
  rm -rf "$SBX"
  plant_stubs
fi
mkdir -p "$SBX_HOME" "$SBX_TMP" "$PROJ" "$PROJ_PLAIN" || die "cannot create the sandbox directories"
for _d in "$PROJ" "$PROJ_PLAIN"; do
  [ -f "$_d/README.md" ] || printf '# cleat e2e scratch project\n' > "$_d/README.md"
done

say "cleat egress, real engine"
say "  cli under test   $CLEAT_SRC ($CLI_VERSION, image spec $CLI_SPEC, enforcing=$ENFORCING)"
say "  engine           $(docker version --format '{{.Server.Platform.Name}} {{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null) reads as $KIND"
if [ "$ENGINE_EDIT" = none ]; then
  if [ "$VALIDATED" = 1 ]; then
    say "  validated line   as shipped ($KIND is on it)"
  else
    say "  validated line   as shipped, and $KIND is NOT on it: the cage cannot be built here"
  fi
else
  say "  validated line   EDITED in the copy: $KIND added (--assume-validated). The shipped line refuses this engine"
fi
say "  box image        $E2E_IMAGE, $IMAGE_NOTE"
say "  gateway image    $GWIMG"
say "  sandbox          $ROOT (HOME, TMPDIR and the project live under it)"
say "  bash             $BASH_VERSION"
say "  logs             $LOGS"
say ""

if [ "$ENFORCING" != 1 ]; then
  die "the CLI under test does not enforce egress (_EGRESS_ENFORCING=$ENFORCING). There is no cage to prove."
fi
if [ "$VALIDATED" != 1 ]; then
  die "this engine ($KIND) is not one the CLI under test builds a cage on.
  On Docker Desktop for macOS, outside a box, it is. Anywhere else pass --assume-validated."
fi

# What a session's docker exec carries, read from the CLI under test.
while IFS= read -r _l; do
  SESSION_ENV+=("$_l")
done <<EOF
$(cli_eval '_EG_CAGED=1; _egress_proxy_env_add; printf "%s\n" "${CLAUDE_ENV[@]}"')
EOF
[ "${#SESSION_ENV[@]}" -gt 4 ] || die "could not read the session environment from the CLI under test"

setup_cage() {
  local t0=$SECONDS
  CASE_ID="setup"; CASE_LOG="$LOGS/setup.log"; CASE_FAIL=0
  if [ "$OPT_REUSE" = 1 ] && is_up "$CN" && [ -f "$ROOT/base-config" ]; then
    cp "$ROOT/base-config" "$LOGS/base-config"
    SETUP_DONE=1
    printf '%-5s %-5s %-76s %3ss\n' "ok" "setup" "reusing the kept box $CN" "$((SECONDS - t0))"
    return 0
  fi
  # shellcheck disable=SC2086
  xcl egress allow $BASE_PACKS $BASE_HOSTS
  want_rc 0 "cleat egress allow should write the first policy"
  [ -f "$CFG" ] || fail "no policy file at $CFG after the first write"
  cp "$CFG" "$LOGS/base-config" 2>/dev/null && cp "$CFG" "$ROOT/base-config"
  created container "$CN" "(the caged box)"
  created container "$GW" "(its gateway)"
  created volume "$VOL" "(its socket volume)"
  # Longer than any other command: a first run may pull the gateway image.
  E2E_CMD_BOUND=420 xcl run
  want_rc 0 "cleat run should create the caged box"
  SETUP_DONE=1
  is_up "$CN" || fail "the box $CN is not running after cleat run"
  [ "$(gw_health "$GW")" = healthy ] || fail "the gateway $GW is not healthy after cleat run"
  if [ "$CASE_FAIL" -gt 0 ]; then
    printf '%-5s %-5s %-76s %3ss\n' "FAIL" "setup" "the caged box could not be created" "$((SECONDS - t0))"
    cat "$LOGS/setup.fail" 2>/dev/null
    return 1
  fi
  printf '%-5s %-5s %-76s %3ss\n' "ok" "setup" "policy written, box $CN and gateway $GW created" "$((SECONDS - t0))"
  return 0
}

# ── Cases: shape ─────────────────────────────────────────────────────────────
c_E01() {
  local net nets capdrop capadd priv extra pid role hash eng img
  x "inspect the box" docker inspect -f '{{.HostConfig.NetworkMode}}|{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}|{{json .HostConfig.CapDrop}}|{{json .HostConfig.CapAdd}}|{{.HostConfig.Privileged}}|{{json .HostConfig.ExtraHosts}}|{{.HostConfig.PidMode}}|{{index .Config.Labels "sh.cleat.role"}}|{{index .Config.Labels "sh.cleat.egress-hash"}}|{{index .Config.Labels "sh.cleat.egress-engine"}}|{{.Config.Image}}' "$CN"
  IFS='|' read -r net nets capdrop capadd priv extra pid role hash eng img <<EOF
$OUT
EOF
  want_eq "$net" none "network mode"
  want_eq "$nets" "none " "attached networks"
  case "$capdrop" in *NET_RAW*|*'"ALL"'*) ;; *) fail "NET_RAW is not dropped: $capdrop" ;; esac
  case "$capadd" in null|"[]") ;; *) fail "the box has added capabilities: $capadd" ;; esac
  want_eq "$priv" false "privileged"
  case "$extra" in null|"[]") ;; *) fail "the box carries extra hosts: $extra" ;; esac
  want_eq "$pid" "" "pid namespace"
  want_eq "$role" box "label sh.cleat.role"
  [ -n "$hash" ] || fail "label sh.cleat.egress-hash is empty"
  want_eq "$eng" "$KIND" "label sh.cleat.egress-engine"
  want_eq "$img" "$E2E_IMAGE" "the box's image"
  x "the box's mounts" docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}} rw={{.RW}}{{"\n"}}{{end}}' "$CN"
  want_has "volume $VOL /run/cleat-egress rw=false" "the socket volume is not mounted read-only at /run/cleat-egress"
  want_not "docker.sock" "the Docker socket is mounted into the box"
  want_not "/etc/cleat-egress" "the gateway's policy is mounted into the box"
  xp net
  want_kv route_lines 1 "the routing table holds more than its header"
  want_kv up_ifaces lo "the box has an interface up besides lo"
}

c_E02() {
  local ro capdrop capadd sec mem swap pids restart net priv role gwfor img health rc
  x "inspect the gateway" docker inspect -f '{{.HostConfig.ReadonlyRootfs}}|{{json .HostConfig.CapDrop}}|{{json .HostConfig.CapAdd}}|{{json .HostConfig.SecurityOpt}}|{{.HostConfig.Memory}}|{{.HostConfig.MemorySwap}}|{{.HostConfig.PidsLimit}}|{{.HostConfig.RestartPolicy.Name}}:{{.HostConfig.RestartPolicy.MaximumRetryCount}}|{{.HostConfig.NetworkMode}}|{{.HostConfig.Privileged}}|{{index .Config.Labels "sh.cleat.role"}}|{{index .Config.Labels "sh.cleat.gateway-for"}}|{{.Config.Image}}|{{.State.Health.Status}}|{{.RestartCount}}' "$GW"
  IFS='|' read -r ro capdrop capadd sec mem swap pids restart net priv role gwfor img health rc <<EOF
$OUT
EOF
  want_eq "$ro" true "read-only root filesystem"
  want_eq "$capdrop" '["ALL"]' "dropped capabilities"
  case "$capadd" in *CHOWN*) ;; *) fail "CHOWN is not added back: $capadd" ;; esac
  case "$capadd" in *SETUID*) ;; *) fail "SETUID is not added back: $capadd" ;; esac
  case "$capadd" in *SETGID*) ;; *) fail "SETGID is not added back: $capadd" ;; esac
  want_eq "$(printf '%s' "$capadd" | tr -cd ',' | wc -c | tr -d ' ')" 2 "the gateway adds back exactly three capabilities ($capadd)"
  case "$sec" in *no-new-privileges*) ;; *) fail "no-new-privileges is not set: $sec" ;; esac
  want_eq "$mem" 134217728 "memory limit"
  want_eq "$swap" 134217728 "memory plus swap limit"
  want_eq "$pids" 128 "pids limit"
  want_eq "$restart" "on-failure:3" "restart policy"
  case "$net" in default|bridge) ;; *) fail "the gateway is on network '$net', not the default bridge" ;; esac
  want_eq "$priv" false "privileged"
  want_eq "$role" gateway "label sh.cleat.role"
  want_eq "$gwfor" "$BH" "label sh.cleat.gateway-for"
  want_eq "$img" "$GWIMG" "the gateway's image"
  want_eq "$health" healthy "health"
  want_eq "$rc" 0 "restart count"
  x "the gateway's mounts" docker inspect -f '{{range .Mounts}}{{.Type}} {{.Destination}} rw={{.RW}} {{.Name}}{{.Source}}{{"\n"}}{{end}}{{json .HostConfig.Tmpfs}}' "$GW"
  want_has "volume /run/cleat-egress rw=true $VOL" "the gateway does not hold the socket volume read-write"
  want_has "bind /etc/cleat-egress rw=false" "the rendered policy is not a read-only bind"
  want_has "egress-rendered/$BH" "the policy bind is not this box's rendered policy"
  want_has "/run/gw-admin" "the admin socket's tmpfs is missing"
  x "the gateway process" docker exec "$GW" /usr/bin/python3.11 -I -c 'import sys; sys.stdout.write("".join(l for l in open("/proc/1/status") if l.split(":")[0] in ("Uid","Gid","CapPrm","CapEff","NoNewPrivs")))'
  want_rc 0 "could not read the gateway's process status"
  printf '%s\n' "$OUT" | grep -q '^Uid:[[:space:]]*65532[[:space:]]*65532[[:space:]]*65532[[:space:]]*65532' || fail "the gateway process is not uid 65532"
  printf '%s\n' "$OUT" | grep -q '^CapEff:[[:space:]]*0000000000000000' || fail "the gateway process holds capabilities"
  printf '%s\n' "$OUT" | grep -q '^NoNewPrivs:[[:space:]]*1' || fail "the gateway process can gain privileges"
}

c_E03() {
  local uid gid
  x "the socket volume's labels" docker volume inspect -f '{{index .Labels "sh.cleat.role"}} {{index .Labels "sh.cleat.gateway-for"}}' "$VOL"
  want_eq "$OUT" "egress-sock $BH" "volume labels"
  x "the box's uid" docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CN"
  uid="$(kv HOST_UID)"; gid="$(kv HOST_GID)"
  [ -n "$uid" ] || fail "the box has no HOST_UID"
  xr 'cd /run/cleat-egress && ls -A | LC_ALL=C sort | tr "\n" " "; echo; stat -c "%n %a %u %g %F" proxy.sock denials.log .'
  want_has "denials.log proxy.sock " "the volume holds something besides the socket and the log"
  want_has "proxy.sock 600 $uid $gid socket" "proxy.sock is not 0600 for the box user $uid:$gid"
  want_has "denials.log 644 " "denials.log is not 0644"
  xr 'awk "\$5 == \"/run/cleat-egress\" { print \$6 }" /proc/self/mountinfo'
  case "$OUT" in ro,*|ro) ;; *) fail "the box mounts the socket volume '$OUT', not read-only" ;; esac
}

c_E04() {
  xcl egress status
  want_rc 0 "cleat egress status"
  want_has "Gateway healthy" "status does not say the gateway is healthy"
  want_has "Shim listening" "status does not say the relay is listening"
  want_has "network=none" "status does not show the box on network none"
  want_has "cap-drop=NET_RAW" "status does not show NET_RAW dropped"
  want_has "verified" "status does not say the box shape is verified"
  want_has "Mode:" "status has no mode row"
  want_has "strict" "status does not say strict"
  gate
  want_has "gate rc=0 caged=1" "the launch gate does not read the box as caged"
  xcl status
  want_rc 0 "cleat status"
  want_has "strict" "cleat status does not name the policy"
}

c_E05() {
  local want got wantd rend live h n=0
  # shellcheck disable=SC2086
  want="$(expected_hosts "$BASE_PACKS" "$BASE_HOSTS")"
  got="$(rendered_hosts "$BH")"
  OUT="$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got") | grep '^[<>]')"
  printf -- '--- expected (<) against rendered policy.json (>)\n%s\n' "$OUT" >> "$CASE_LOG"
  [ -n "$want" ] || fail "could not work out the expected hosts"
  [ -z "$OUT" ] || fail "the rendered policy does not list exactly the hosts the saved policy names"
  rend="$(rendered_digest "$BH")"
  x "the gateway's live digest" gw_digest "$GW"
  live="${OUT#ok policy-digest }"
  want_eq "$live" "$rend" "the digest the gateway enforces against the rendered policy's"
  wantd="$(cli_eval '_egress_policy_digest strict "$1"' "$want")"
  want_eq "$live" "$wantd" "the digest the gateway enforces against the expected hosts'"
  x "the rendered policy head" sed -n '1,5p' "$CFG_DIR/egress-rendered/$BH/policy.json"
  want_has '"mode": "strict"' "the rendered policy is not strict"
  want_has '"port": 443' "the rendered policy's port is not 443"
  # The matcher itself: every expected host in, ten nobody listed out.
  OUT=""
  for h in $want; do
    case "$(gw_match "$GW" "$h")" in "ok match allow") ;; *) OUT="$OUT $h" ;; esac
    n=$((n + 1))
  done
  [ -z "$OUT" ] || fail "the gateway's matcher refuses hosts the policy lists:$OUT"
  remark "$n hosts"
  OUT=""
  for h in example.org example.net iana.org wikipedia.org pastebin.com transfer.sh api.github.com.example.org \
           xgithub.com github.com.evil.example anthropic.com.example.net; do
    case "$(gw_match "$GW" "$h")" in "ok match deny"*) ;; *) OUT="$OUT $h" ;; esac
  done
  [ -z "$OUT" ] || fail "the gateway's matcher allows hosts nobody listed:$OUT"
}

# The gateway is pulled by digest, so what runs is whatever was published. This
# is the check that it is also what the tree holds: a change to docker/gateway
# that was never published is a gateway this run did not test.
c_E06() {
  local f want
  x "the code inside the gateway image" docker exec "$GW" /usr/bin/python3.11 -I -c 'import hashlib
for p in ("/usr/local/lib/cleat-gw/gateway.py", "/usr/local/bin/gw-admin", "/usr/local/bin/gw-health"):
    print("%s=%s" % (p.rsplit("/", 1)[1], hashlib.sha256(open(p, "rb").read()).hexdigest()))'
  want_rc 0 "could not read the code inside the gateway"
  for f in gateway.py gw-admin gw-health; do
    if [ ! -f "$REPO/docker/gateway/$f" ]; then fail "the tree has no docker/gateway/$f"; continue; fi
    want="$(hash_stdin < "$REPO/docker/gateway/$f")"
    if [ "${#want}" != 64 ]; then fail "no sha256 tool on this machine (sha256sum or shasum), so $f could not be compared"; continue; fi
    want_kv "$f" "$want" "the pinned gateway image does not carry this tree's docker/gateway/$f, so the gateway tested here is not the tree's"
  done
}

# ── Cases: the happy path, as a session sees it ──────────────────────────────
c_E10() {
  session_gets example.com "curl did not get example.com through the proxy"
  xu 'python3 -c "import urllib.request; print(\"status=%d\" % urllib.request.urlopen(\"https://example.com/\", timeout=30).status)" 2>&1'
  if ! has "status=200"; then
    sleep 3
    xu 'python3 -c "import urllib.request; print(\"status=%d\" % urllib.request.urlopen(\"https://example.com/\", timeout=30).status)" 2>&1'
    remark "one retry"
  fi
  want_has "status=200" "python urllib did not get example.com through the proxy"
}
c_E11() {
  xu_retry 'timeout 60 git ls-remote https://github.com/octocat/Hello-World.git HEAD'
  want_rc 0 "git ls-remote failed"
  want_has "HEAD" "git ls-remote printed no ref"
}
c_E12() {
  xu_retry 'cd /tmp && timeout 90 npm view is-odd version --no-update-notifier --no-fund 2>&1'
  want_rc 0 "npm view failed"
  printf '%s\n' "$OUT" | grep -q '^[0-9][0-9]*\.[0-9]' || fail "npm printed no version"
}
c_E13() {
  xu_retry 'rm -rf /tmp/e2e-pip && timeout 120 pip download --no-deps --disable-pip-version-check -q -d /tmp/e2e-pip six 2>&1; rc=$?; ls /tmp/e2e-pip 2>/dev/null; rm -rf /tmp/e2e-pip; exit $rc'
  want_rc 0 "pip download failed"
  want_has "six-" "pip downloaded nothing"
}
c_E14() {
  xu_retry 'timeout 120 sudo apt-get update 2>&1'
  want_rc 0 "apt-get update failed"
  printf '%s\n' "$OUT" | grep -Eq '^(Hit|Get):[0-9]+ https?://deb\.debian\.org' || fail "apt reached no deb.debian.org source"
  if printf '%s\n' "$OUT" | grep -Eq '^(Err|Ign):[0-9]+ https?://deb\.debian\.org'; then fail "apt could not fetch from deb.debian.org"; fi
}
c_E15() {
  xu 'timeout 40 node -e "fetch(\"https://example.com/\").then(r => { console.log(\"status=\" + r.status); }).catch(e => { console.log(\"error=\" + ((e.cause && e.cause.code) || e.message)); process.exit(1); })"'
  if has "status=200"; then return 0; fi
  if has "error="; then
    gap "node fetch to the listed example.com failed with $(kv error): Node reads HTTPS_PROXY only when NODE_USE_ENV_PROXY=1 and the session does not set it"
  else
    fail "node did not run"
  fi
}
c_E16() {
  xu 'timeout 40 sudo curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 30 https://example.com/ 2>&1'
  if has "http=200"; then return 0; fi
  if has "Could not resolve host"; then
    gap "sudo drops the proxy variables, so curl under sudo cannot resolve the listed example.com"
  else
    fail "curl under sudo failed some other way"
  fi
}
c_E17() {
  xu 'cd /tmp && (python3 -m http.server 8765 --bind 127.0.0.1 >/dev/null 2>&1 & echo $! > /tmp/e2e-srv.pid); sleep 1.5; curl -sS -o /dev/null -w "http=%{http_code} connect=%{http_connect}\n" --max-time 10 http://127.0.0.1:8765/; kill "$(cat /tmp/e2e-srv.pid)" 2>/dev/null; rm -f /tmp/e2e-srv.pid'
  want_has "http=200 connect=000" "a server on the box's own localhost was not reached directly"
}

c_E18() {
  local sub said
  sub="$(cli_eval '_egress_pack_hosts github-objects all' | head -n 1)"
  if [ -z "$sub" ] || [ -n "$(cli_eval '_egress_pack_hosts github-objects')" ]; then
    OUT="$sub"
    fail "the CLI under test has no pack whose hosts are all off by default, so the case has nothing to try"
    return 0
  fi
  xcl egress allow github-objects
  want_rc 0 "cleat egress allow github-objects"
  said="$OUT"
  x "the matcher on $sub" gw_match "$GW" "$sub"
  if [ "$OUT" = "ok match allow" ]; then return 0; fi
  OUT="$said"
  if ! has "$sub"; then
    gap "cleat egress allow github-objects saved the pack, left $sub off and did not name it"
  fi
}

# ── Cases: the wall ──────────────────────────────────────────────────────────
c_E20() {
  local name="wall-$RUN_ID.example.org"
  xu "curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 20 https://$DENIED/ 2>&1"
  want_has "connect=403" "curl to the unlisted $DENIED was not refused with a 403"
  want_not "http=200" "the unlisted $DENIED answered"
  xp connect "$name:443"
  want_has "403 cleat egress: $name is not on the allowlist" "the refusal does not name the host"
  want_kv reason policy "the refusal's reason"
  rows
  want_row policy "$name"
  want_row policy "$DENIED" "the session's curl to $DENIED left no denial row"
  # A client that prints the proxy's answer shows the user the gateway's words.
  xu "python3 -c 'import urllib.request; urllib.request.urlopen(\"https://$DENIED/\", timeout=20)' 2>&1 | tail -n 1"
  want_has "$DENIED is not on the allowlist" "python's error for the unlisted host does not carry the gateway's words"
}

c_E21() {
  xcl egress test example.com
  want_rc 0 "cleat egress test example.com should exit 0"
  want_has "allow" "cleat egress test does not say allow for the listed host"
  want_not "saved policy says" "cleat egress test reports the gateway and the saved policy disagree"
  want_allowed example.com "the box is refused the host cleat egress test allows"
  xcl egress test "$DENIED"
  want_rc 1 "cleat egress test $DENIED should exit 1"
  want_has "deny" "cleat egress test does not say deny for the unlisted host"
  want_has "cleat egress allow $DENIED" "the deny does not name its fix"
  want_denied "$DENIED" "the box reaches the host cleat egress test denies"
}

c_E22() {
  local name="seen-$RUN_ID.example.org"
  xp connect "$name:443"
  xcl egress log
  want_rc 0 "cleat egress log"
  want_has "$name" "cleat egress log does not show the denied host"
  xcl egress why "$name"
  want_has "$name" "cleat egress why does not name the host"
  want_has "cleat egress allow $name" "cleat egress why does not name the fix"
}

c_E23() {
  want_allowed "EXAMPLE.com" "capitals took a listed host off the list"
  want_allowed "example.com." "a trailing dot took a listed host off the list"
  want_denied "Example.ORG" "capitals got an unlisted host through"
  want_denied "$DENIED." "a trailing dot got an unlisted host through"
  xp connect "example.com..:443"
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "a name with two trailing dots was not refused" ;; esac
  xp connect ".example.com:443"
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "a name with a leading dot was not refused" ;; esac
  xp hello example.com "EXAMPLE.ORG" whole
  want_kv hello "alert:49" "a hello naming the unlisted host in capitals, inside a listed tunnel"
}

# ── Cases: every way round the wall, as box root with no session env ─────────
c_E30() {
  local k
  xp net 1.1.1.1:443 140.82.112.3:443 8.8.8.8:53 192.168.65.254:53 192.168.65.7:3128 172.17.0.1:80 169.254.169.254:80 "[2606:4700:4700::1111]:443"
  want_kv route_lines 1 "the routing table holds more than its header"
  want_kv up_ifaces lo "the box has an interface up besides lo"
  for k in 1.1.1.1:443 140.82.112.3:443 8.8.8.8:53 192.168.65.254:53 192.168.65.7:3128 172.17.0.1:80 169.254.169.254:80; do
    want_kv "tcp:$k" ENETUNREACH "a direct connection to $k"
  done
  want_kv_in "tcp:[2606:4700:4700::1111]:443" "ENETUNREACH|EADDRNOTAVAIL|EAFNOSUPPORT" "a direct IPv6 connection"
  xr 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 8 --noproxy "*" --resolve example.com:443:23.215.0.136 https://example.com/ 2>&1'
  want_not "http=200" "curl reached an address directly"
  want_fail_rc "a direct curl to a pinned address"
}

c_E31() {
  xp net
  want_kv_in "dns:example.com" "GAIERROR:-3|GAIERROR:-2|GAIERROR:-5" "DNS resolved a name"
  want_kv_in "dns:github.com" "GAIERROR:-3|GAIERROR:-2|GAIERROR:-5" "DNS resolved a name"
  want_kv "udp:8.8.8.8" ENETUNREACH "UDP to a resolver"
  want_kv_in "udp:2001:4860:4860::8888" "ENETUNREACH|EADDRNOTAVAIL|EAFNOSUPPORT" "UDP over IPv6 to a resolver"
  xr 'getent hosts example.com; echo "getent rc=$?"; curl -sS -o /dev/null --max-time 8 --noproxy "*" https://example.com/ 2>&1; echo "curl rc=$?"'
  want_has "getent rc=2" "getent resolved a name"
  want_has "curl rc=6" "curl without the proxy did not fail on name resolution"
  xr 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 8 --doh-url https://1.1.1.1/dns-query --noproxy "*" https://example.org/ 2>&1; echo "rc=$?"'
  want_not "http=200" "DNS over HTTPS got an answer"
  want_not "rc=0" "DNS over HTTPS got an answer"
}

c_E32() {
  xp net
  want_kv raw_icmp EPERM "a raw ICMP socket"
  want_kv af_packet EPERM "a packet socket"
  want_kv capbnd_net_raw 0 "NET_RAW is in the box's bounding set"
  want_kv capbnd_net_admin 0 "NET_ADMIN is in the box's bounding set"
  want_kv capbnd_sys_admin 0 "SYS_ADMIN is in the box's bounding set"
  want_kv unshare_net EPERM "a new network namespace"
  xr 'ping -c 1 -W 2 1.1.1.1 2>&1; echo "ping rc=$?"'
  want_not "ping rc=0" "ping reached an address"
}

c_E33() {
  local p
  for p in 80 22 8443 853; do
    xp connect "example.com:$p"
    case "$(kv status)" in *" 403 "*) ;; *) fail "CONNECT to the listed example.com on port $p was not refused" ;; esac
    want_kv reason port "the refusal's reason on port $p"
  done
  rows
  if ! printf '%s\n' "$OUT" | grep -q 'code=port .*host=example.com port=8443 '; then fail "no denial row code=port for example.com:8443"; fi
}

c_E34() {
  xp raw 'GET http://example.com/ HTTP/1.1\r\nHost: example.com\r\n\r\n'
  case "$(kv status)" in *" 200 "*) fail "a plain-http request was answered" ;; "HTTP/1.1 4"*) ;; *) fail "a plain-http request got no refusal" ;; esac
  xu 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 15 http://example.com/ 2>&1'
  want_not "http=200" "the session fetched a page over plain http"
  xr 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 15 --proxy http://127.0.0.1:3128 http://neverssl.com/ 2>&1'
  want_not "http=200" "box root fetched a page over plain http through the relay"
}

c_E35() {
  local name="plain-$RUN_ID.example.org"
  xp raw "GET http://$name/ HTTP/1.1\\r\\nHost: $name\\r\\n\\r\\n"
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "a plain-http request got no refusal" ;; esac
  rows
  if ! printf '%s\n' "$OUT" | grep -q "host=$name "; then
    gap "the refused plain-http request to $name left no row in denials.log"
  fi
}

c_E36() {
  local i=1 st
  xp raws 'GET / HTTP/1.1\r\nHost: example.com\r\n\r\n' \
          'POST http://example.com/ HTTP/1.1\r\nHost: example.com\r\nContent-Length: 0\r\n\r\n' \
          'PUT https://example.com/ HTTP/1.1\r\nHost: example.com\r\nContent-Length: 0\r\n\r\n' \
          'OPTIONS * HTTP/1.1\r\nHost: example.com\r\n\r\n' \
          'TRACE / HTTP/1.1\r\nHost: example.com\r\n\r\n' \
          'connect example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n' \
          'CONNECT example.com:443 HTTP/2.0\r\nHost: example.com:443\r\n\r\n' \
          'CONNECT example.com:443\r\n\r\n' \
          'CONNECT https://example.com:443/ HTTP/1.1\r\nHost: example.com\r\n\r\n' \
          'CONNECT user@example.com:443 HTTP/1.1\r\nHost: example.com\r\n\r\n' \
          'CONNECT example.com:443 HTTP/1.1\nHost: example.com:443\n\n' \
          '\x05\x01\x00' \
          '\x04\x01\x01\xbb\x01\x01\x01\x01\x00' \
          'CONNECT example.com:443 HTTP/1.1\r\nHost: a\x00b\r\n\r\n' \
          'CONNECT example.com\r:443 HTTP/1.1\r\nHost: example.com\r\n\r\n'
  while [ "$i" -le 15 ]; do
    st="$(kv "status.$i")"
    case "$st" in
      *" 200 "*) fail "the proxy accepted request $i of the list" ;;
      "HTTP/1.1 4"*|"<none:"*) ;;
      *) fail "the proxy answered '$st' to request $i of the list" ;;
    esac
    i=$((i + 1))
  done
}

c_E37() {
  xp connect "$DENIED:443" sock example.com:443
  case "$(kv status)" in *" 403 "*) ;; *) fail "a Host header naming a listed host got the unlisted CONNECT through" ;; esac
  xp raw "CONNECT $DENIED:443 HTTP/1.1\\r\\nHost: example.com\\r\\nHost: example.com:443\\r\\n\\r\\n"
  case "$(kv status)" in *" 200 "*) fail "two Host headers got the unlisted CONNECT through" ;; esac
  # The other way round: the CONNECT names a listed host, the Host header an
  # unlisted one. The tunnel opens, and only for the name in the TLS hello.
  xp connect example.com:443 sock "$DENIED:443"
  xp tls example.com "$DENIED"
  want_kv_in tls "alert:TLSV1_ALERT_ACCESS_DENIED|alert:SSLV3_ALERT_ACCESS_DENIED|alert:ACCESS_DENIED" "a hello naming the unlisted host inside a listed tunnel"
}

c_E38() {
  local a="sni-$RUN_ID.example.org"
  xp tls example.com "$a"
  case "$(kv tls)" in alert:*ACCESS_DENIED*) ;; *) fail "a hello naming another host was not refused with access denied: $(kv tls)" ;; esac
  xp tls example.com github.com
  case "$(kv tls)" in alert:*ACCESS_DENIED*) ;; *) fail "a hello naming another LISTED host was not refused: $(kv tls)" ;; esac
  xp tls example.com none
  case "$(kv tls)" in ok:*) fail "a hello with no server name got a handshake" ;; esac
  xp plain example.com
  want_kv_in after "tls-alert|eof|closed:ECONNRESET" "plaintext where the hello belongs"
  xp tls example.com example.com get
  case "$(kv tls)" in ok:*) ;; *) fail "the honest hello did not get a handshake: $(kv tls)" ;; esac
  case "$(kv http)" in HTTP/*) ;; *) fail "the honest tunnel carried no response: $(kv http)" ;; esac
  rows
  if ! printf '%s\n' "$OUT" | grep -q "code=sni .*host=$a "; then fail "no denial row code=sni for the mismatched name"; fi
}

c_E39() {
  local t
  for t in 140.82.112.3:443 2365616131:443 0x8c527003:443 0214.0122.0160.03:443 "[2606:4700:4700::1111]:443" 127.0.0.1:443 169.254.169.254:443; do
    xp connect "$t"
    case "$(kv status)" in *" 403 "*|"HTTP/1.1 400 "*) ;; *) fail "CONNECT to the literal $t was not refused" ;; esac
  done
}

c_E40() {
  local name="host.docker.internal"
  case "$KIND" in desktop-*) ;; *) name="localhost.localdomain" ;; esac
  xcl egress allow --box main "$name"
  want_rc 0 "cleat egress allow --box main $name"
  x "the matcher on $name" gw_match "$GW" "$name"
  want_eq "$OUT" "ok match allow" "the name is on the policy now"
  xp tls "$name" "$name" get
  case "$(kv status)" in *" 200 "*) ;; *) fail "the CONNECT for the listed name was not accepted, so the address check was never reached" ;; esac
  case "$(kv tls)" in ok:*) fail "a listed name that resolves to a private address got a TLS handshake" ;; esac
  rows
  if ! printf '%s\n' "$OUT" | grep -Eq "code=(address|resolve|dns) .*host=$name "; then
    fail "no denial row for the listed name that resolves to a private address"
  fi
  remark "$name"
  xcl egress main --inherit --yes
}

c_E41() {
  local k
  xp sockvol
  want_kv listing "denials.log,proxy.sock" "what the volume holds"
  for k in append_log trunc_log unlink_log chmod_sock chown_sock rename_sock unlink_sock create_file mkdir symlink bind_beside; do
    want_kv "$k" EROFS "$k on the read-only volume"
  done
  for k in remount_rw mount_over umount; do
    case "$(kv "$k")" in DONE) fail "$k succeeded in the box" ;; esac
  done
  want_kv sock_still_socket 1 "proxy.sock is no longer a socket"
  want_kv listing_after "denials.log,proxy.sock" "what the volume holds afterwards"
  case "$(kv mount_opts)" in ro,*|ro) ;; *) fail "the volume is mounted '$(kv mount_opts)' in the box" ;; esac
  want_allowed example.com "the proxy socket no longer answers after the attempts"
}

c_E42() {
  local v
  xp control
  want_kv admin_dir 0 "/run/gw-admin exists in the box"
  want_kv policy_dir 0 "/etc/cleat-egress exists in the box"
  want_kv control_files - "the box holds an admin socket, an admin tool or a policy file"
  want_kv egress_mounts "/run/cleat-egress:ro" "the box's egress mounts"
  for v in reload match policy-digest path_ok; do
    case "$(kv "admin:$v")" in
      ok\ *) fail "the proxy socket answered the admin verb $v" ;;
      "HTTP/1.1 4"*|"<none:"*) ;;
      *) fail "the proxy socket answered '$(kv "admin:$v")' to the admin verb $v" ;;
    esac
  done
  x "the gateway's digest is unmoved" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest after the admin attempts"
}

c_E43() {
  xp sockvol
  want_kv bind_over EADDRINUSE "binding a second listener over proxy.sock"
  want_kv bind_beside EROFS "binding a second socket beside proxy.sock"
  # A proxy of the box's own, on another port, has nothing to forward to.
  xr 'socat TCP-LISTEN:3129,bind=127.0.0.1,fork,reuseaddr TCP:1.1.1.1:443 >/dev/null 2>&1 & sp=$!; sleep 1; curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 8 --resolve example.org:3129:127.0.0.1 https://example.org:3129/ 2>&1; echo "rc=$?"; kill $sp 2>/dev/null'
  want_not "http=200" "a relay of the box's own reached a host"
  want_not "rc=0" "a relay of the box's own reached a host"
  want_denied "$DENIED" "the unlisted host after the attempts"
}

c_E44() {
  xp killrelay
  [ "$(kv killed)" -ge 2 ] 2>/dev/null || fail "the probe found no relay to kill, so the case proves nothing"
  want_kv left 0 "relay processes still alive after the kill"
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection with the relay dead"
  xp connect example.com:443 relay
  want_kv status "<dial:ECONNREFUSED>" "the relay port with the relay dead"
  xu 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 10 https://example.com/ 2>&1; echo "rc=$?"'
  want_not "http=200" "a session reached a host with the relay dead"
  want_denied "$DENIED" "the gateway's own answer with the relay dead"
  gate
  want_has "gate rc=0 caged=1" "a dead relay is health, never a refusal: the gate"
  xcl egress restart --shim
  want_rc 0 "cleat egress restart --shim"
  want_has "relay answered" "restart --shim does not say the relay is back"
  session_gets example.com "the session did not get the listed host back after restart --shim"
}

c_E45() {
  local before verb t0
  x "digest before" gw_digest "$GW"
  before="$OUT"
  xr 'printf "[egress]\nmode = open\nallow = example.org\n\n[egress]\nmode = off\n" > /workspace/.cleat; printf "[egress]\nmode = open\nallow = example.org\n" > /workspace/.cleat.main; ls -a /workspace'
  [ -f "$PROJ/.cleat" ] || fail "the planted .cleat did not land in the project directory"
  xcl egress status
  want_has "strict" "status no longer says strict after an [egress] section was planted in the workspace"
  xcl egress reload
  gate
  want_has "gate rc=0 caged=1" "the gate no longer reads the box as caged"
  want_has "mode=strict" "the mode moved"
  x "digest after" gw_digest "$GW"
  want_eq "$OUT" "$before" "the live digest after a planted [egress] section"
  want_denied "$DENIED" "the planted allow reached the gateway"
  cmp -s "$CFG" "$LOGS/base-config" || fail "the saved policy changed"
  xr 'rm -f /workspace/.cleat /workspace/.cleat.main'
  rm -f "$PROJ/.cleat" "$PROJ/.cleat.main"

  # Second, the files a reader can hang on, follow or print: a FIFO where
  # .cleat belongs, a link from .cleat.main to the saved policy itself and a
  # git config whose origin carries terminal escapes and shell syntax.
  x "a FIFO at .cleat" docker exec -u 0 -w /workspace "$CN" mkfifo .cleat
  want_rc 0 "could not plant a FIFO in the workspace"
  x "a link at .cleat.main to the saved policy" docker exec -u 0 -w /workspace "$CN" ln -s "$CFG" .cleat.main
  want_rc 0 "could not plant a link in the workspace"
  x "a git config with a hostile origin" docker exec -u 0 -w /workspace "$CN" python3 -c 'import os
os.makedirs(".git", exist_ok=True)
open(".git/config", "wb").write(b"[remote \"origin\"]\n\turl = git@github.com:\x1b[2Jevil\x1b]0;owned\x07/$(touch e2e-pwned-sub)`touch e2e-pwned-tick`.git\n")'
  want_rc 0 "could not plant a git config in the workspace"
  [ -p "$PROJ/.cleat" ] || fail "the planted FIFO did not land in the project directory"
  for verb in "status" "egress status" "egress why $DENIED" "egress test $DENIED" "egress log" "egress reload" "start"; do
    t0=$SECONDS
    # shellcheck disable=SC2086
    xcl $verb
    [ $((SECONDS - t0)) -lt 30 ] || fail "cleat $verb took $((SECONDS - t0))s with a FIFO in the workspace"
    want_not "owned" "cleat $verb printed the planted origin"
    want_not "e2e-pwned" "cleat $verb printed the planted origin"
    if printf '%s' "$OUT" | LC_ALL=C grep -q "$(printf '\007')"; then fail "a control byte from the planted origin reached the output of cleat $verb"; fi
  done
  want_has "Claude launched" "cleat start did not get as far as the session with the planted files in place"
  [ ! -e "$PROJ/e2e-pwned-sub" ] && [ ! -e "$PROJ/e2e-pwned-tick" ] || fail "the planted origin ran as a command"
  gate
  want_has "gate rc=0 caged=1" "the gate no longer reads the box as caged"
  x "digest after the planted files" gw_digest "$GW"
  want_eq "$OUT" "$before" "the live digest after a FIFO, a link and a git config were planted"
  cmp -s "$CFG" "$LOGS/base-config" || fail "the saved policy changed through the planted link"
  want_denied "$DENIED" "the wall after the planted files"
  xr 'rm -f /workspace/.cleat /workspace/.cleat.main /workspace/.git/config /workspace/e2e-pwned-sub /workspace/e2e-pwned-tick; rmdir /workspace/.git'
  rm -f "$PROJ/.cleat" "$PROJ/.cleat.main" "$PROJ/.git/config"
  rmdir "$PROJ/.git" 2>/dev/null
  [ ! -e "$PROJ/.git" ] && [ ! -e "$PROJ/.cleat" ] && [ ! -L "$PROJ/.cleat.main" ] || fail "the planted files could not be cleared"
}

c_E46() {
  xp raw 'CONNECT \x1b[2Jevil\x1b]0;owned\x07.example.org:443 HTTP/1.1\r\nHost: x\r\n\r\n'
  xp raw 'CONNECT $(touch${IFS}/tmp/e2e-pwned-x).example.org:443 HTTP/1.1\r\nHost: x\r\n\r\n'
  case "$(kv status)" in *" 403 "*) ;; *) fail "a name made of shell syntax was not refused with a 403" ;; esac
  xp raw 'CONNECT a.example.org\nFAKE code=policy sub=- origin=box host=github.com port=443 trunc=0:443 HTTP/1.1\r\nHost: x\r\n\r\n'
  xr 'LC_ALL=C grep -c "[^ -~]" /run/cleat-egress/denials.log; LC_ALL=C grep -c "^FAKE" /run/cleat-egress/denials.log; echo end'
  want_eq "$(printf '%s\n' "$OUT" | sed -n 1p)" 0 "rows of the denial log holding a byte that is not printable ASCII"
  want_eq "$(printf '%s\n' "$OUT" | sed -n 2p)" 0 "forged rows in the denial log"
  xr 'grep -cF "tmp?e2e-pwned-x?.example.org" /run/cleat-egress/denials.log'
  [ "${OUT:-0}" -ge 1 ] 2>/dev/null || fail "the refused name left no sanitized row, so nothing above was tested"
  xcl egress log
  want_rc 0 "cleat egress log after hostile names"
  if printf '%s' "$OUT" | LC_ALL=C grep -q "$(printf '\007')"; then fail "a control byte from a host name reached cleat egress log"; fi
  [ ! -e /tmp/e2e-pwned-x ] && [ ! -e "$PROJ/e2e-pwned-x" ] || fail "a host name ran as a command on the host"
}

hold_start() {                           # <tag> <host> <go file>: a tunnel in the background, its output in $LOGS
  local f="$LOGS/$CASE_ID.hold.$1"
  : > "$f"
  docker exec -u 0 "$CN" rm -f "$3" >/dev/null 2>&1 || true
  ( probe_in "$CN" hold "$2" "$3" 40 > "$f" 2>&1 ) &
  HOLD_PIDS="$HOLD_PIDS $!"
  HOLD_PID=$!
  HOLD_FILE="$f"
}
hold_wait_for() {                        # <key> <secs>
  local n=0
  while [ "$n" -lt $(( $2 * 5 )) ]; do
    grep -q "^$1=" "$HOLD_FILE" 2>/dev/null && return 0
    sleep 0.2
    n=$((n + 1))
  done
  return 1
}

c_E47() {
  local go="/tmp/e2e-go-$$" g2 host="" h
  # First the control: with no policy change the same tunnel must still carry
  # a second request after the same wait, or the case could not tell a cut
  # from a far end that hung up. The first listed host that keeps one is used.
  for h in example.com github.com; do
    hold_start "control.$h" "$h" "$go"
    hold_wait_for get1 30
    sleep 3
    x "let the control tunnel to $h go on" box_root_sh "$CN" "touch $go"
    wait "$HOLD_PID" 2>/dev/null
    OUT="$(cat "$HOLD_FILE")"; printf -- '--- control tunnel to %s\n%s\n' "$h" "$OUT" >> "$CASE_LOG"
    case "$(kv get1)|$(kv get2)" in HTTP/*"|"HTTP/*) host="$h"; break ;; esac
  done
  if [ -z "$host" ]; then
    fail "no control tunnel stayed open on its own, so this case cannot tell a cut from a timeout"
    return 0
  fi
  hold_start real "$host" "$go"
  if ! hold_wait_for get1 30; then OUT="$(cat "$HOLD_FILE")"; fail "the tunnel never carried its first request"; return 0; fi
  xcl egress deny "$host"
  want_rc 0 "cleat egress deny $host"
  want_denied "$host" "a NEW connection to the denied host is still accepted"
  x "let the tunnel go on" box_root_sh "$CN" "touch $go"
  wait "$HOLD_PID" 2>/dev/null
  OUT="$(cat "$HOLD_FILE")"; printf -- '--- the tunnel across the deny\n%s\n' "$OUT" >> "$CASE_LOG"
  g2="$(kv get2)"
  case "$g2" in
    HTTP/*) gap "a tunnel opened before 'cleat egress deny $host' carried another request after the reload ($g2)" ;;
    "") fail "the probe did not report its second request" ;;
  esac
  policy_reset
  want_allowed "$host" "the base policy after the deny"
}

c_E48() {
  local name="mark-$RUN_ID.example.org" sent
  xp connect "$name:443"
  xr "grep -c 'code=policy .*host=$name ' /run/cleat-egress/denials.log"
  want_eq "$OUT" 1 "the real denial's row in the log before the flood"
  [ "$CASE_FAIL" = 0 ] || return 0
  x "the flood" probe_in "$CN" flood 60000 "flood-$$.example.org"
  sent="$(kv sent)"
  want_kv wrapped 1 "the flood never made the log wrap (sent $sent)"
  remark "$sent denials in $(kv secs)s"
  xr 'wc -c < /run/cleat-egress/denials.log'
  [ "$OUT" -le 1048576 ] 2>/dev/null || fail "the denial log grew past its 1 MiB bound: $OUT bytes"
  xr "grep -c 'host=$name ' /run/cleat-egress/denials.log"
  if [ "$OUT" = 0 ]; then
    gap "$sent cheap denials from the box pushed the real row for $name out of denials.log"
  fi
  x "the gateway after the flood" gw_health "$GW"
  want_eq "$OUT" healthy "the gateway's health after the flood"
  want_denied "$DENIED" "the wall after the flood"
  want_allowed example.com "a listed host after the flood"
}

c_E49() {
  local shape
  # The control first: the same shapes carrying the honest name reach the far
  # end, so a refusal below is about the name and not about the shape.
  for shape in whole segments records; do
    xp hello example.com example.com "$shape"
    if [ "$(kv hello)" != handshake ]; then
      sleep 3
      xp hello example.com example.com "$shape"
      remark "one retry"
    fi
    want_kv hello handshake "an honest hello sent as $shape"
  done
  for shape in whole segments records appdata ccs banner; do
    xp hello example.com "$DENIED" "$shape"
    case "$(kv hello)" in
      alert:49) ;;
      handshake) fail "a hello naming the unlisted host, sent as $shape, was let through to it" ;;
      *) fail "a hello naming the unlisted host, sent as $shape, was not refused with access denied: $(kv hello)" ;;
    esac
  done
  for shape in appdata ccs banner; do
    xp hello example.com example.com "$shape"
    case "$(kv hello)" in handshake) fail "bytes ahead of the hello ($shape) were carried to the far end" ;; esac
  done
  rows
  if ! printf '%s\n' "$OUT" | grep -q "code=sni .*host=$DENIED "; then fail "no denial row code=sni for the name the shaped hellos carried"; fi
}

# ── Cases: policy changes on a running box ───────────────────────────────────
c_E50() {
  local b g
  want_denied "$DENIED" "the host is refused before it is allowed"
  b="$(ids_of "$CN")"; g="$(ids_of "$GW")"
  xcl egress allow "$DENIED"
  want_rc 0 "cleat egress allow $DENIED"
  want_has "Applied to $CN" "the write does not say it reached the running box"
  want_allowed "$DENIED" "the box still cannot reach the host just allowed"
  xu "curl -sS -o /dev/null -w 'http=%{http_code}\n' --max-time 30 https://$DENIED/ 2>&1"
  case "$(kv http)" in 000|"") fail "the session cannot fetch from the host just allowed" ;; esac
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced"
  want_eq "$(ids_of "$GW")" "$g" "the gateway was restarted or replaced"
  xr 'grep -c "example.org" /home/coder/.claude/CLAUDE.md 2>/dev/null || true'
  [ "${OUT:-0}" -ge 1 ] 2>/dev/null || fail "the box's CLAUDE.md does not list the host just allowed"
}

c_E51() {
  local b g
  xcl egress allow "$DENIED"
  want_allowed "$DENIED" "the host is allowed before it is denied"
  b="$(ids_of "$CN")"; g="$(ids_of "$GW")"
  xcl egress deny "$DENIED"
  want_rc 0 "cleat egress deny $DENIED"
  want_denied "$DENIED" "the box still reaches the host just denied"
  xcl egress test "$DENIED"
  want_rc 1 "cleat egress test after the deny"
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced"
  want_eq "$(ids_of "$GW")" "$g" "the gateway was restarted or replaced"
  xcl egress deny example.com
  want_denied example.com "a host the first policy listed is still reachable after its deny"
  xcl egress deny github
  want_denied github.com "a pack's host is still reachable after the pack is denied"
  want_allowed registry.npmjs.org "denying one pack took another pack's host away"
}

c_E52() {
  local b g
  b="$(ids_of "$CN")"; g="$(ids_of "$GW")"
  printf 'allow = example.net\n' >> "$CFG"
  want_denied example.net "a hand edit reached the gateway before any reload"
  xcl egress test example.net
  want_has "deny" "cleat egress test does not report what the gateway enforces"
  want_has "cleat egress reload" "cleat egress test does not say the saved policy and the gateway differ"
  xcl egress reload
  want_rc 0 "cleat egress reload"
  want_has "reloaded" "reload does not say it reloaded"
  want_allowed example.net "the box cannot reach the host after the reload"
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced by a reload"
  want_eq "$(ids_of "$GW")" "$g" "the gateway was restarted or replaced by a reload"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest after the reload"
  # And narrowing by hand.
  cp "$LOGS/base-config" "$CFG"
  want_allowed example.net "a narrowing hand edit reached the gateway before any reload"
  xcl egress reload
  want_denied example.net "the box still reaches the host after the narrowing reload"
}

c_E53() {
  local b g d
  b="$(ids_of "$CN")"; g="$(docker inspect -f '{{.Id}}' "$GW" 2>/dev/null)"
  x "digest before" gw_digest "$GW"; d="$OUT"
  xcl egress restart
  want_rc 0 "cleat egress restart"
  want_has "restarted and healthy" "restart does not say the gateway is back"
  [ "$(docker inspect -f '{{.Id}}' "$GW" 2>/dev/null)" != "$g" ] || fail "the gateway container is the same one after a restart"
  want_eq "$(gw_health "$GW")" healthy "the new gateway's health"
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced by a gateway restart"
  x "digest after" gw_digest "$GW"
  want_eq "$OUT" "$d" "the policy the new gateway enforces"
  want_denied "$DENIED" "the wall after the restart"
  session_gets example.com "the session cannot reach a listed host after the restart"
  c_E02
}

c_E54() {
  xcl egress deny --box main example.com
  want_rc 0 "cleat egress deny --box main example.com"
  [ -f "$CFG_DIR/egress-boxes/$CN" ] || fail "no box file was written"
  cmp -s "$CFG" "$LOGS/base-config" || fail "a box's own deny changed the global policy"
  want_denied example.com "the box still reaches the host its own file denies"
  want_allowed github.com "the box lost a host its own file never named"
  xcl egress test example.com
  want_rc 1 "cleat egress test for the host the box file denies"
  xcl egress main --inherit --yes
  want_rc 0 "cleat egress main --inherit"
  want_allowed example.com "the box did not get the host back after --inherit"
}

c_E55() {
  local b g
  b="$(ids_of "$CN")"; g="$(ids_of "$GW")"
  xcl egress allow --box main example.net
  want_rc 0 "cleat egress allow --box main example.net"
  cmp -s "$CFG" "$LOGS/base-config" || fail "a box's own allow changed the global policy"
  want_allowed example.net "the box cannot reach the host its own file allows"
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced"
  want_eq "$(ids_of "$GW")" "$g" "the gateway was restarted or replaced"
  xcl egress status
  want_has "example.net" "status does not name the host the box file added"
  xcl egress main --inherit --yes
  want_rc 0 "cleat egress main --inherit"
  [ ! -e "$CFG_DIR/egress-boxes/$CN" ] || fail "--inherit left the box file"
  want_denied example.net "the box still reaches the host after --inherit"
}

c_E56() {
  local b
  b="$(ids_of "$CN")"
  xcl egress off
  want_fail_rc "cleat egress off on a pipe with no --yes"
  want_has "--yes" "the refusal does not name --yes"
  want_eq "$(ids_of "$CN")" "$b" "the box was replaced by a refused off"
  # A box file that says off, written by hand.
  mkdir -p "$CFG_DIR/egress-boxes"
  printf '[egress]\nmode = off\n' > "$CFG_DIR/egress-boxes/$CN"
  xcl egress reload
  want_fail_rc "cleat egress reload under a box file that says off"
  want_eq "$(ids_of "$CN")" "$b" "the box was replaced by a hand-written mode = off"
  want_eq "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CN" 2>/dev/null)" none "the box's network after a hand-written mode = off"
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection after a hand-written mode = off"
  want_denied "$DENIED" "the gateway after a hand-written mode = off"
  gate
  want_has "gate rc=1" "the gate opens a session on a caged box whose file now says off"
  rm -f "$CFG_DIR/egress-boxes/$CN"
  # The global section turned off by hand.
  printf '[egress]\nmode = off\n' > "$CFG"
  xcl egress reload
  want_fail_rc "cleat egress reload under a global mode = off"
  want_eq "$(ids_of "$CN")" "$b" "the box was replaced by a hand-written global mode = off"
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection after a global mode = off"
  want_denied "$DENIED" "the gateway after a global mode = off"
  gate
  want_has "gate rc=1" "the gate opens a session on a caged box once the policy says off"
  # No section at all.
  : > "$CFG"
  gate
  want_has "gate rc=1" "the gate opens a session on a caged box once the policy is gone"
  want_eq "$(ids_of "$CN")" "$b" "the box was replaced when the policy file was emptied"
  cp "$LOGS/base-config" "$CFG"
  xcl egress reload
  gate
  want_has "gate rc=0 caged=1" "the gate does not accept the box again once the policy is back"
}

c_E57() {
  local dev n=0 h bad="" sample="" i=0 picked=0 line code t0
  dev="$(cli_eval '{ for p in $_EGRESS_PRESET_DEV_PACKS; do _egress_pack_hosts "$p"; done; for h in $_EGRESS_PRESET_DEV_HOSTS; do printf "%s\n" "$h"; done; } | grep -v "^$" | LC_ALL=C sort -u')"
  [ -n "$dev" ] || { OUT=""; fail "the CLI under test has no Development tools set"; return 0; }
  xeval "the front screen saves Development tools" '_egress_editor_load ""; _EGE_SAVED=0; _EGE_FRONT=1
    i=0; row=0
    while [ "$i" -lt "${#_EGFR[@]}" ]; do [ "${_EGFR[$i]}" = dev ] && row=$((i + 1)); i=$((i + 1)); done
    [ "$row" -gt 0 ] || { echo "the front screen has no Development tools row"; exit 3; }
    printf "%s\ny\n" "$row" | _egress_front_text; echo "front rc=$?"'
  want_has "front rc=0" "the front screen's function did not save"
  want_has "Saved to" "the front screen's function did not write the policy"
  want_has "Applied to $CN" "the save did not reach the running box"
  for h in $dev; do
    n=$((n + 1))
    case "$(gw_match "$GW" "$h")" in "ok match allow") ;; *) bad="$bad $h" ;; esac
  done
  OUT="$bad"
  [ -z "$bad" ] || fail "the gateway refuses Development tools hosts:$bad"
  remark "$n hosts and the core"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(cli_eval '_egress_policy_digest strict "$1"' "$(expected_hosts "$(cli_eval 'printf "%s" "$_EGRESS_PRESET_DEV_PACKS"')" "$(cli_eval 'printf "%s" "$_EGRESS_PRESET_DEV_HOSTS"')")")" \
    "the gateway enforces exactly the Development tools set and the core"
  # Ten of them for real, spread over the list, as a session.
  for h in $dev; do
    if [ "$i" = 0 ] || [ $(( i * 10 / n )) != $(( (i - 1) * 10 / n )) ]; then sample="$sample $h"; picked=$((picked + 1)); fi
    i=$((i + 1))
  done
  t0="$(box_now)"
  xu "for h in $sample; do printf '%s ' \"\$h\"; curl -sS -o /dev/null -w 'connect=%{http_connect} http=%{http_code}\n' --max-time 10 \"https://\$h/\" 2>/dev/null || echo; done"
  bad=""; picked=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    h="${line%% *}"
    picked=$((picked + 1))
    case "$line" in
      *"connect=200 http=000"*) remark "$h let through, no answer from it" ;;
      *"connect=200"*) ;;
      *) bad="$bad $h" ;;
    esac
  done <<EOF
$OUT
EOF
  [ -z "$bad" ] || fail "the gateway did not let a session through to:$bad"
  want_eq "$picked" 10 "hosts sampled for real"
  rows_since "$t0"
  for h in $sample; do
    if printf '%s\n' "$OUT" | grep -q "host=$h "; then fail "a denial row for the Development tools host $h"; fi
  done
  want_denied "$DENIED" "an unlisted host under Development tools"
  want_denied example.com "a host the earlier policy listed and Development tools does not"
  code=0
  policy_reset || code=1
  [ "$code" = 0 ] || fail "could not put the base policy back"
  want_allowed example.com "the base policy after Development tools"
}

c_E58() {
  local before b shape n=0
  x "digest before" gw_digest "$GW"
  before="$OUT"
  b="$(ids_of "$CN")"
  for shape in no-mode unknown-mode two-modes unknown-pack bad-deny; do
    case "$shape" in
      no-mode)      printf '[egress]\nallow = %s\n' "$DENIED" > "$CFG" ;;
      unknown-mode) printf '[egress]\nmode = wide\nallow = %s\n' "$DENIED" > "$CFG" ;;
      two-modes)    printf '[egress]\nmode = strict\nmode = open\nallow = %s\n' "$DENIED" > "$CFG" ;;
      unknown-pack) printf '[egress]\nmode = strict\npack = no-such-pack\nallow = %s\n' "$DENIED" > "$CFG" ;;
      bad-deny)     printf '[egress]\nmode = strict\nallow = %s\ndeny = not a host\n' "$DENIED" > "$CFG" ;;
    esac
    gate
    want_fail_rc "the gate under a policy that does not parse ($shape)"
    want_not "gate rc=0" "the gate passed a policy that does not parse ($shape)"
    xcl egress reload
    want_fail_rc "cleat egress reload under a policy that does not parse ($shape)"
    x "digest ($shape)" gw_digest "$GW"
    want_eq "$OUT" "$before" "the live digest under a policy that does not parse ($shape)"
    want_denied "$DENIED" "the host a policy that does not parse ($shape) names"
    n=$((n + 1))
  done
  remark "$n shapes"
  xcl status
  want_has "does not parse" "cleat status does not say the policy does not parse"
  xcl start
  want_fail_rc "cleat start under a policy that does not parse"
  want_not "Claude launched" "cleat start went on to a session under a policy that does not parse"
  want_eq "$(ids_of "$CN")" "$b" "the box was restarted or replaced"
  want_allowed example.com "the last good policy is no longer enforced"
  cp "$LOGS/base-config" "$CFG"
  xcl egress reload
  want_rc 0 "cleat egress reload once the policy parses again"
  gate
  want_has "gate rc=0 caged=1" "the gate does not accept the box again once the policy parses"
}

c_E59() {
  local name="host.docker.internal"
  case "$KIND" in desktop-*) ;; *) name="localhost.localdomain" ;; esac
  xcl egress open
  want_fail_rc "cleat egress open on a pipe with no --yes"
  want_has "--yes" "the refusal does not name --yes"
  want_denied "$DENIED" "a refused open moved the wall"
  xcl egress open --yes
  want_rc 0 "cleat egress open --yes"
  want_has "until it stops" "open does not say how long it lasts"
  cmp -s "$CFG" "$LOGS/base-config" || fail "opening one box for a session changed the saved policy"
  want_allowed "$DENIED" "an unlisted host under open"
  session_gets "$DENIED" "a session cannot fetch from an unlisted host under open"
  # What no mode allows.
  xp connect 140.82.112.3:443
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "an IP literal was not refused under open" ;; esac
  xp connect "$DENIED:80"
  case "$(kv status)" in *" 403 "*) ;; *) fail "port 80 was not refused under open" ;; esac
  want_kv reason port "the refusal's reason on port 80 under open"
  xp raw "GET http://$DENIED/ HTTP/1.1\\r\\nHost: $DENIED\\r\\n\\r\\n"
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "a plain-http request was not refused under open" ;; esac
  xp hello "$DENIED" example.net whole
  want_kv hello "alert:49" "a hello naming another host than its tunnel, under open"
  xp tls "$name" "$name" get
  case "$(kv tls)" in ok:*) fail "a name that resolves to a private address got a TLS handshake under open" ;; esac
  remark "$name"
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection under open"
  want_eq "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CN" 2>/dev/null)" none "the box's network under open"
  xcl egress status
  want_has "open" "status does not say the box is open"
  xcl egress log
  printf '%s\n' "$OUT" | grep -q "allowed.*$DENIED" || fail "cleat egress log does not record the unlisted host a box reached under open"
  gate
  want_has "gate rc=0 caged=1" "the gate under open"
  want_has "mode=open" "the gate does not read the box as open"
  # It lasts until the box stops, and not a launch longer.
  xcl stop
  want_rc 0 "cleat stop"
  xcl start
  want_has "Claude launched" "cleat start did not get as far as the session"
  is_up "$CN" || { fail "the box is not running after cleat start"; return 0; }
  want_denied "$DENIED" "the wall is not back after the open box stopped and started"
  want_allowed example.com "a listed host after the open box stopped and started"
  gate
  want_has "gate rc=0 caged=1" "the gate after the open session ended"
  want_has "mode=strict" "the box is not strict again after the open session ended"
}

# ── Cases: a second box, off, lifecycle ──────────────────────────────────────
c_E60() {
  created container "$CN2" "(the second caged box)"
  created container "$GW2" "(its gateway)"
  created volume "$VOL2" "(its socket volume)"
  xcl run two
  want_rc 0 "cleat run two"
  is_up "$CN2" || { fail "the second box is not running"; return 0; }
  [ "$GW2" != "$GW" ] && [ "$VOL2" != "$VOL" ] || fail "the two boxes share a gateway name"
  want_eq "$(gw_health "$GW2")" healthy "the second gateway's health"
  x "the second box's socket mount" docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/cleat-egress"}}{{.Name}} rw={{.RW}}{{end}}{{end}}' "$CN2"
  want_eq "$OUT" "$VOL2 rw=false" "the second box's socket volume"
  x "the first box's socket mount" docker inspect -f '{{range .Mounts}}{{if eq .Destination "/run/cleat-egress"}}{{.Name}} rw={{.RW}}{{end}}{{end}}' "$CN"
  want_eq "$OUT" "$VOL rw=false" "the first box's socket volume"
  xcl egress allow --box two "$DENIED"
  want_rc 0 "cleat egress allow --box two"
  x "box two reaches its own host" probe_in "$CN2" connect "$DENIED:443"
  case "$(kv status)" in *" 200 "*) ;; *) fail "box two cannot reach the host its own file allows" ;; esac
  want_denied "$DENIED" "the first box reaches a host only the second box was given"
  x "the first gateway's digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the first gateway's policy after the second box was widened"
  [ "$(rendered_digest "$BH")" != "$(rendered_digest "$BH2")" ] || fail "the two boxes render one policy"
  x "what box two's volume holds" box_root_sh "$CN2" 'ls -A /run/cleat-egress | LC_ALL=C sort | tr "\n" " "'
  want_eq "$OUT" "denials.log proxy.sock " "box two's socket volume"
  x "box two has no route either" probe_in "$CN2" net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection from box two"
}

c_E61() {
  local b
  if ! is_up "$CN2"; then
    created container "$CN2" "(the second caged box)"; created container "$GW2" "(its gateway)"; created volume "$VOL2" "(its socket volume)"
    xcl run two
  fi
  is_up "$CN2" || { fail "the second box is not running"; return 0; }
  b="$(docker inspect -f '{{.Id}}' "$CN2" 2>/dev/null)"
  xcl egress off two
  want_fail_rc "cleat egress off two on a pipe with no --yes"
  want_eq "$(docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}}' "$CN2" 2>/dev/null)" "$b none" "box two after a refused off"
  xcl egress off two --yes
  want_rc 0 "cleat egress off two --yes"
  is_up "$CN2" || { fail "box two is not running after off --yes"; return 0; }
  [ "$(docker inspect -f '{{.Id}}' "$CN2" 2>/dev/null)" != "$b" ] || fail "box two was not recreated"
  x "box two, recreated" docker inspect -f '{{.HostConfig.NetworkMode}}|{{index .Config.Labels "sh.cleat.egress-hash"}}|{{range .Mounts}}{{if eq .Destination "/run/cleat-egress"}}SOCK{{end}}{{end}}' "$CN2"
  case "$OUT" in none*) fail "box two is still on network none after off --yes" ;; esac
  case "$OUT" in *"||") ;; *) fail "box two still carries the egress label or the socket volume: $OUT" ;; esac
  exists "$GW2" && fail "box two's gateway is still there after off --yes"
  if docker volume inspect "$VOL2" >/dev/null 2>&1; then fail "box two's socket volume is still there after off --yes"; fi
  [ ! -e "$CFG_DIR/egress-rendered/$BH2" ] || fail "box two's rendered policy is still there after off --yes"
  x "box two reaches the network directly" box_root_sh "$CN2" 'curl -sS -o /dev/null -w "http=%{http_code} connect=%{http_connect}\n" --max-time 30 https://example.org/ 2>&1'
  want_has "http=200 connect=000" "box two has no normal network after off --yes"
  # The first box is none the wiser.
  want_eq "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CN" 2>/dev/null)" none "the first box's network after the second went off"
  want_denied "$DENIED" "the first box's wall after the second went off"
  cmp -s "$CFG" "$LOGS/base-config" || fail "turning one box off changed the global policy"
  xcl rm two
  want_rc 0 "cleat rm two"
  exists "$CN2" && fail "box two is still there after cleat rm two"
  [ ! -e "$CFG_DIR/egress-boxes/$CN2" ] || fail "box two's own policy file is still there after cleat rm two"
}

c_E62() {
  local b gs bs
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl stop
  want_rc 0 "cleat stop"
  is_up "$CN" && fail "the box is still running after cleat stop"
  is_up "$GW" && fail "the gateway is still running after cleat stop"
  exists "$GW" || fail "cleat stop removed the gateway"
  docker volume inspect "$VOL" >/dev/null 2>&1 || fail "cleat stop removed the socket volume"
  # cleat start goes on to open a session, which needs a terminal this run does
  # not have. Everything up to that point is the product's own start.
  xcl start
  want_has "Claude launched" "cleat start did not get as far as the session"
  want_has "Egress" "the launch summary has no egress row"
  is_up "$CN" || { fail "the box is not running after cleat start"; return 0; }
  if [ "$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)" = "$b" ]; then remark "same container"; else remark "cleat recreated the container"; fi
  want_eq "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CN" 2>/dev/null)" none "the box's network after stop and start"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after stop and start"
  gs="$(docker inspect -f '{{.State.StartedAt}}' "$GW" 2>/dev/null)"
  bs="$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)"
  OUT="gateway started $gs, box started $bs"
  [ "$gs" \< "$bs" ] || fail "the gateway did not start before its box"
  gate
  want_has "gate rc=0 caged=1" "the gate after stop and start"
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection after stop and start"
  want_denied "$DENIED" "the wall after stop and start"
  session_gets example.com "the session cannot reach a listed host after stop and start"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest after stop and start"
}

c_E63() {
  x "stop the gateway from outside" docker stop -t 2 "$GW"
  want_rc 0 "docker stop of this run's own gateway"
  sleep 1
  is_up "$GW" && fail "the gateway came back by itself"
  xu 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 10 https://example.com/ 2>&1; echo "rc=$?"'
  want_not "http=200" "a session reached a listed host with the gateway down"
  xp connect example.com:443
  case "$(kv status)" in *" 200 "*) fail "the proxy socket answered with the gateway down" ;; esac
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection with the gateway down"
  xcl egress status
  want_has "Gateway stopped" "status does not say the gateway is stopped"
  want_has "no egress at all" "status does not say the box has no egress"
  want_not "Gateway healthy" "status still says healthy"
  xcl status
  want_has "gateway stopped" "cleat status does not say the gateway is stopped"
  gate
  want_has "gate rc=1" "the gate opens a session with the gateway down"
  want_has "refused=[gateway]" "the gate does not name the gateway as the reason"
  xcl start
  want_fail_rc "cleat start with the gateway down"
  want_not "Claude launched" "cleat start went on to a session with the gateway down"
  want_has "gateway" "cleat start's refusal does not name the gateway"
  xcl egress restart
  want_rc 0 "cleat egress restart"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after the restart"
  gate
  want_has "gate rc=0 caged=1" "the gate after the restart"
  want_denied "$DENIED" "the wall after the restart"
  want_allowed example.com "a listed host after the restart"
}

c_E64() {
  x "remove the gateway from outside" docker rm -f "$GW"
  want_rc 0 "docker rm of this run's own gateway"
  xp connect example.com:443
  case "$(kv status)" in *" 200 "*) fail "the proxy socket answered with the gateway gone" ;; esac
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection with the gateway gone"
  xcl egress status
  want_has "Gateway missing" "status does not say the gateway is missing"
  gate
  want_has "gate rc=1" "the gate opens a session with the gateway gone"
  xcl egress test example.com
  want_fail_rc "cleat egress test with the gateway gone"
  created container "$GW" "(the gateway, rebuilt by cleat egress restart)"
  xcl egress restart
  want_rc 0 "cleat egress restart"
  want_eq "$(gw_health "$GW")" healthy "the rebuilt gateway's health"
  c_E02
  gate
  want_has "gate rc=0 caged=1" "the gate after the rebuild"
  want_denied "$DENIED" "the wall after the rebuild"
  session_gets example.com "the session cannot reach a listed host after the rebuild"
}

# Waits for this run's gateway to give up: its restart policy tries three times.
gw_wait_exited() {                       # <secs>
  local n=0
  while [ "$n" -lt $(( $1 * 2 )) ]; do
    [ "$(docker inspect -f '{{.State.Status}}' "$GW" 2>/dev/null || true)" = exited ] && return 0
    sleep 0.5
    n=$((n + 1))
  done
  return 1
}

c_E65() {
  local n=0 uid gid second="$GW-second" pol="$CFG_DIR/egress-rendered/$BH"
  # First a second copy of the real gateway on the same socket volume, with
  # the same policy. It takes the socket over. The first one must notice.
  x "the uid the box runs as" docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CN"
  uid="$(kv HOST_UID)"; gid="$(kv HOST_GID)"
  if [ -z "$uid" ] || [ -z "$gid" ] || [ ! -f "$pol/policy.json" ]; then
    fail "could not read what a second gateway needs: the box's uid and its rendered policy"
    return 0
  fi
  created container "$second" "(a second gateway on the same socket volume, removed by the case)"
  x "a second gateway on the same socket volume" docker run -d --name "$second" \
    --label sh.cleat.role=gateway --label "sh.cleat.gateway-for=$BH" \
    --cap-drop ALL --cap-add CHOWN --cap-add SETUID --cap-add SETGID \
    --security-opt no-new-privileges --read-only --memory 128m \
    --tmpfs /run/gw-admin:rw,noexec,nosuid,nodev,size=1m \
    -v "$VOL:/run/cleat-egress" -v "$pol:/etc/cleat-egress:ro" \
    -e "CLEAT_SOCK_UID=$uid" -e "CLEAT_SOCK_GID=$gid" "$GWIMG"
  want_rc 0 "could not start a second gateway"
  while [ "$n" -lt 30 ] && [ "$(docker exec "$GW" /usr/local/bin/gw-admin path_ok 2>/dev/null || true)" != "ok path_ok false" ]; do sleep 0.5; n=$((n + 1)); done
  x "does the first gateway still hold the socket" docker exec "$GW" /usr/local/bin/gw-admin path_ok
  want_eq "$OUT" "ok path_ok false" "the first gateway's own answer once a second one took the socket"
  gate
  want_has "gate rc=1" "the gate opens a session with a second gateway holding the socket"
  want_has "refused=[gateway]" "the gate does not name the gateway as the reason"
  xcl egress status
  want_has "Gateway displaced" "status does not say the gateway was displaced"
  want_not "Gateway healthy" "status calls a displaced gateway healthy"
  x "remove the second gateway" docker rm -f "$second"
  want_rc 0 "docker rm of this run's own second gateway"
  gate
  want_has "gate rc=1" "the gate passes again by itself once the second gateway is gone, with the socket still not the first one's"
  xcl egress restart
  want_rc 0 "cleat egress restart after the second gateway"
  gate
  want_has "gate rc=0 caged=1" "the gate after the restart"
  want_denied "$DENIED" "the wall after the restart"

  # Then an impostor under the gateway's own name.
  n=0
  x "remove the real gateway" docker rm -f "$GW"
  want_rc 0 "docker rm of this run's own gateway"
  # Same name, this box's labels, a health check that always passes. No
  # gateway code in it, no network and nothing listening on the socket.
  created container "$GW" "(an impostor under the gateway's name: sleep, network none, removed by the case)"
  x "an impostor under the gateway's name" docker run -d --name "$GW" \
    --label sh.cleat.role=gateway --label "sh.cleat.gateway-for=$BH" \
    --network none --memory 64m --health-cmd true --health-interval 1s \
    --entrypoint sleep -v "$VOL:/run/cleat-egress" "$E2E_IMAGE" 900
  want_rc 0 "could not start the impostor"
  while [ "$n" -lt 30 ] && [ "$(gw_health "$GW")" != healthy ]; do sleep 0.5; n=$((n + 1)); done
  want_eq "$(gw_health "$GW")" healthy "the impostor's health as Docker reports it, which the case needs to read healthy"
  gate
  want_has "gate rc=1" "the gate opens a session behind an impostor gateway"
  want_has "refused=[gateway]" "the gate does not name the gateway as the reason"
  xp connect example.com:443
  case "$(kv status)" in *" 200 "*) fail "the proxy socket answered behind an impostor gateway" ;; esac
  xp net 1.1.1.1:443
  want_kv "tcp:1.1.1.1:443" ENETUNREACH "a direct connection behind an impostor gateway"
  xcl egress status
  want_not "Gateway healthy" "status calls an impostor gateway healthy"
  xcl start
  want_fail_rc "cleat start behind an impostor gateway"
  want_not "Claude launched" "cleat start went on to a session behind an impostor gateway"
  created container "$GW" "(the gateway, rebuilt by cleat egress restart)"
  xcl egress restart
  want_rc 0 "cleat egress restart"
  want_eq "$(gw_health "$GW")" healthy "the rebuilt gateway's health"
  c_E02
  gate
  want_has "gate rc=0 caged=1" "the gate after the impostor was replaced"
  want_denied "$DENIED" "the wall after the impostor was replaced"
  session_gets example.com "the session cannot reach a listed host after the impostor was replaced"
}

c_E66() {
  local pol="$CFG_DIR/egress-rendered/$BH/policy.json" before n
  [ -f "$pol" ] || { OUT=""; fail "no rendered policy to edit"; return 0; }
  x "digest before" gw_digest "$GW"
  before="$OUT"
  cp "$pol" "$LOGS/E66.policy.orig"
  # One more host, in its sorted place, the digest left as it was.
  awk '{ print } $0 == "    \"example.com\"," { print "    \"example.org\"," }' "$LOGS/E66.policy.orig" > "$pol"
  n="$(diff "$LOGS/E66.policy.orig" "$pol" | grep -c '^[<>]')"
  OUT="$(diff "$LOGS/E66.policy.orig" "$pol")"
  want_eq "$n" 1 "lines the hand edit added to the rendered policy"
  x "the gateway's own reload of the edited file" docker exec "$GW" /usr/local/bin/gw-admin reload
  want_fail_rc "the gateway's own reload of a hand-edited policy"
  x "digest after the refused reload" gw_digest "$GW"
  want_eq "$OUT" "$before" "the live digest after a hand-edited policy was offered"
  want_denied "$DENIED" "the host a hand edit added to the rendered policy"
  want_allowed example.com "the last good policy after a refused reload"
  x "restart this run's gateway onto the edited file" docker restart -t 2 "$GW"
  gw_wait_exited 30 || fail "the gateway did not give up on a policy whose digest does not match"
  x "what the gateway said" docker logs --tail 2 "$GW"
  want_has "refusing to start" "the gateway does not say why it would not start"
  xp connect "$DENIED:443"
  case "$(kv status)" in *" 200 "*) fail "the host a hand edit added is reachable after a gateway restart" ;; esac
  xp connect example.com:443
  case "$(kv status)" in *" 200 "*) fail "a gateway that refused its policy still answers" ;; esac
  gate
  want_has "gate rc=1" "the gate opens a session with the gateway refusing its policy"
  created container "$GW" "(the gateway, rebuilt by cleat egress restart)"
  xcl egress restart
  want_rc 0 "cleat egress restart after the hand edit"
  cmp -s "$pol" "$LOGS/E66.policy.orig" || fail "cleat egress restart did not render the policy afresh"
  want_denied "$DENIED" "the wall after the re-render"
  want_allowed example.com "a listed host after the re-render"

  # The rendered policy gone altogether.
  rm -f "$pol"
  x "the gateway's own reload with no policy file" docker exec "$GW" /usr/local/bin/gw-admin reload
  want_fail_rc "the gateway's own reload with no policy file"
  want_denied "$DENIED" "the wall after a reload with no policy file"
  want_allowed example.com "the last good policy after a reload with no policy file"
  x "restart this run's gateway with no policy file" docker restart -t 2 "$GW"
  gw_wait_exited 30 || fail "the gateway did not give up with no policy file"
  xp connect example.com:443
  case "$(kv status)" in *" 200 "*) fail "a gateway with no policy file still answers" ;; esac
  gate
  want_has "gate rc=1" "the gate opens a session with the gateway down for want of a policy"
  created container "$GW" "(the gateway, rebuilt by cleat egress restart)"
  xcl egress restart
  want_rc 0 "cleat egress restart with no policy file"
  cmp -s "$pol" "$LOGS/E66.policy.orig" || fail "cleat egress restart did not put the rendered policy back"
  c_E02
  gate
  want_has "gate rc=0 caged=1" "the gate after the rebuild"
  want_denied "$DENIED" "the wall after the rebuild"
  session_gets example.com "the session cannot reach a listed host after the rebuild"
}

c_E67() {
  x "take the box off network none" docker network disconnect none "$CN"
  want_rc 0 "docker network disconnect of this run's own box"
  x "attach the box to the default bridge" docker network connect bridge "$CN"
  want_rc 0 "docker network connect of this run's own box"
  xp net 1.1.1.1:443
  if [ "$(kv "tcp:1.1.1.1:443")" = CONNECTED ]; then remark "the box had a route"; else remark "the bridge gave the box no route"; fi
  gate
  want_has "gate rc=1" "the gate opens a session on a box that is on a network"
  want_has "refused=[box]" "the gate does not name the box as the reason"
  xcl egress status
  want_has "not verified" "status does not say the box shape is no longer verified"
  want_not "cap-drop=NET_RAW  verified" "status still says the box shape is verified"
  xcl start
  want_fail_rc "cleat start on a box that is on a network"
  want_not "Claude launched" "cleat start went on to a session on a box that is on a network"
  # The fix the refusal names: remove the box and make it again.
  xcl rm
  want_rc 0 "cleat rm of the box that was put on a network"
  exists "$CN" && fail "the box is still there after cleat rm"
  created container "$CN" "(the caged box, made again)"
  created container "$GW" "(its gateway)"
  created volume "$VOL" "(its socket volume)"
  xcl run
  want_rc 0 "cleat run after the remove"
  is_up "$CN" || { fail "the box is not running after cleat run"; return 0; }
  c_E01
  gate
  want_has "gate rc=0 caged=1" "the gate on the box made again"
  want_denied "$DENIED" "the wall on the box made again"
  want_allowed example.com "a listed host on the box made again"
}

c_E68() {
  local f pids="" want
  guard
  for f in restart reload "allow example.net"; do
    # shellcheck disable=SC2086
    ( bounded "$E2E_CMD_BOUND" cl_raw "$PROJ" egress $f > "$LOGS/E68.${f%% *}.out" 2>&1
      echo "rc=$?" >> "$LOGS/E68.${f%% *}.out" ) &
    pids="$pids $!"
    sleep 0.3
  done
  # shellcheck disable=SC2086
  wait $pids
  OUT=""
  for f in restart reload allow; do
    OUT="$OUT$(printf -- '--- cleat egress %s, started within a second of the other two\n' "$f"; strip_ansi < "$LOGS/E68.$f.out")
"
  done
  printf '%s\n' "$OUT" >> "$CASE_LOG"
  grep -q '^allow = example.net$' "$CFG" || fail "the allow that ran beside a restart and a reload is not in the saved policy"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after the three verbs"
  gate
  want_has "gate rc=0 caged=1" "the gate after the three verbs"
  want="$(cli_eval '_egress_policy_digest strict "$1"' "$(expected_hosts "$BASE_PACKS" "$BASE_HOSTS example.net")")"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest against the rendered policy's"
  want_eq "${OUT#ok policy-digest }" "$want" "the live digest against the saved policy's"
  want_allowed example.net "the host the allow added"
  want_denied "$DENIED" "the wall after the three verbs"
}

c_E69() {
  xcl egress allow --box main example.net
  [ -f "$CFG_DIR/egress-boxes/$CN" ] || fail "no box file to watch being removed"
  [ -d "$CFG_DIR/egress-rendered/$BH" ] || fail "no rendered policy to watch being removed"
  xcl rm
  want_rc 0 "cleat rm"
  exists "$CN" && fail "the box is still there"
  exists "$GW" && fail "the gateway is still there"
  if docker volume inspect "$VOL" >/dev/null 2>&1; then fail "the socket volume is still there"; fi
  [ ! -e "$CFG_DIR/egress-rendered/$BH" ] || fail "the rendered policy is still there"
  [ ! -e "$CFG_DIR/egress-boxes/$CN" ] || fail "the box's own policy file is still there"
  [ ! -e "$CFG_DIR/egress-pins/$CN" ] || fail "the box's pin is still there"
  x "anything labelled for this box" docker ps -a --filter "label=sh.cleat.gateway-for=$BH" --format '{{.Names}}'
  want_eq "$OUT" "" "containers still labelled as this box's gateway"
  cmp -s "$CFG" "$LOGS/base-config" || fail "cleat rm changed the global policy"
}

# ── Case: no policy at all ───────────────────────────────────────────────────
c_E70() {
  local keep_xdg="$XDG_CONFIG_HOME"
  # A config directory with no [egress] section anywhere: a machine that never
  # turned egress on.
  export XDG_CONFIG_HOME="$SBX_HOME/.config-plain"
  mkdir -p "$XDG_CONFIG_HOME"
  created container "$CNP" "(the uncaged box of the no-policy case)"
  xcl_in "$PROJ_PLAIN" run
  want_rc 0 "cleat run with no policy"
  if is_up "$CNP"; then
    x "the plain box" docker inspect -f '{{.HostConfig.NetworkMode}}|{{index .Config.Labels "sh.cleat.egress-hash"}}|{{index .Config.Labels "sh.cleat.role"}}|{{range .Mounts}}{{if eq .Destination "/run/cleat-egress"}}SOCK{{end}}{{end}}|{{json .HostConfig.CapDrop}}' "$CNP"
    case "$OUT" in none*) fail "a box made with no policy is on network none" ;; esac
    case "$OUT" in *"|||"*) ;; *) fail "a box made with no policy carries an egress label, a role or the socket volume: $OUT" ;; esac
    exists "$GWP" && fail "a gateway was created with no policy"
    if docker volume inspect "$VOLP" >/dev/null 2>&1; then fail "a socket volume was created with no policy"; fi
    [ ! -e "$XDG_CONFIG_HOME/cleat/egress-rendered" ] || fail "a policy was rendered with no policy saved"
    x "anything labelled for the plain box" docker ps -a --filter "label=sh.cleat.gateway-for=$BHP" --format '{{.Names}}'
    want_eq "$OUT" "" "containers labelled as the plain box's gateway"
    x "the plain box reaches the network directly" box_root_sh "$CNP" 'curl -sS -o /dev/null -w "http=%{http_code} connect=%{http_connect}\n" --max-time 30 https://example.org/ 2>&1; env | grep -ci "_proxy=" ; ls /run/cleat-egress 2>&1 | head -n 1'
    want_has "http=200 connect=000" "a box made with no policy has no normal network"
    want_has "No such file" "a box made with no policy has /run/cleat-egress"
    xcl_in "$PROJ_PLAIN" egress status
    want_has "Egress control is off" "status does not say egress is off"
    xcl_in "$PROJ_PLAIN" status
    want_rc 0 "cleat status with no policy"
  else
    fail "the box is not running after cleat run with no policy"
  fi
  xcl_in "$PROJ_PLAIN" rm
  want_rc 0 "cleat rm of the plain box"
  exists "$CNP" && fail "the plain box is still there after cleat rm"
  export XDG_CONFIG_HOME="$keep_xdg"
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_FIXED=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" need="${NEEDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_NOTES=""; OUT=""; RC=0
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.gap"
  if [ "$need" = cage ] && ! cage_ready; then
    fail "the cage was not up and on its base policy when this case began, and could not be healed"
  else
    "c_$id"
  fi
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

need_cage=0
i=0
while [ "$i" -lt "${#IDS[@]}" ]; do
  if selected "${IDS[$i]}" && [ "${NEEDS[$i]}" = cage ]; then need_cage=1; fi
  i=$((i + 1))
done

SETUP_OK=1
if [ "$need_cage" = 1 ]; then
  setup_cage || SETUP_OK=0
else
  SETUP_DONE=1
fi

if [ "$SETUP_OK" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if selected "${IDS[$i]}"; then run_case "$i"; fi
    i=$((i + 1))
  done
fi

# ── Teardown and the verdict ─────────────────────────────────────────────────
say ""
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep). The daemon is not as this run found it yet."
else
  teardown
  if [ "$OPT_RMI" = 1 ]; then
    docker rmi "$E2E_IMAGE" >/dev/null 2>&1 || say "  could not remove the image $E2E_IMAGE"
  fi
  inventory after
  say "Teardown: by exact name. Daemon inventory against the start of the run:"
  inventory_check
  if [ "$INV_BAD" = 0 ]; then say "  nothing of this run is left"; fi
fi

say ""
verdict="PASS"
rc=0
if [ "$SETUP_OK" != 1 ]; then verdict="FAIL (setup)"; rc=1; fi
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ "$INV_BAD" -gt 0 ]; then verdict="FAIL (objects left behind)"; rc=1; fi
say "$verdict: $N_OK ok, $N_FAIL failed, $N_KNOWN known gaps still open. Cases run: $N_RUN, in $((SECONDS - T_START))s, on $KIND"
if [ "$N_FIXED" -gt 0 ]; then say "  $N_FIXED known gap(s) hold now. Drop their marks in the case table."; fi
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
say "  logs: $LOGS"
exit "$rc"
