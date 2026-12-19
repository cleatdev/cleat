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
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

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
E08|cage||the policy inside the gateway is the rendered file, read-only even for its owner
E10|cage||session: curl and python reach a listed host
E11|cage||session: git over https reaches github.com
E12|cage||session: npm reaches its registry
E13|cage||session: pip reaches PyPI
E14|cage||session: apt-get update reaches deb.debian.org
E15|cage||session: node fetch reaches a listed host with what the session sets
E16|cage||session: curl under sudo reaches a listed host
E17|cage||session: a dev server on localhost is reached directly, not through the proxy
E18|cage||allow of a pack says which of its hosts stay off
E19|cage||session: the four caged settings, the agent note, sudo and the npm cache are in place
E20|cage||an unlisted host is refused by name and the denial is logged
E21|cage||cleat egress test agrees with what the box sees, for allow and for deny
E22|cage||cleat egress log and cleat egress why name the denied host and its fix
E23|cage||capitals and a trailing dot move no host on or off the list
E24|cage||the session-end report counts this session alone, names three hosts and keeps a refused handshake apart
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
E71|cage||a box made before the policy: the save says it is running uncaged, a launch refuses it
E72|cage||a caged box whose policy was removed is refused and kept, never recreated uncaged
E73|cage||docker, ssh and hooks are refused on a caged box and the refusal leaves it in place
E74|cage||a gateway image that cannot be pulled refuses before anything is made or removed
E75|cage||a launch names a host added since the last one, once
E76|cage||setup commands run through the cage and fail as policy without their pack
E77|cage||only the box user is served on the socket, a socket handed to another uid is healed
E78|cage||one relay death heals itself, a dead supervisor is named within two minutes
E79|cage||a launch beside an orphaned gateway waits for the new relay and warns of nothing
E80|cage|H2|a gateway crash the engine restarts: the wall stands and no false relay alarm
E81|cage||a listed name that does not resolve is logged as allowed but unreachable
E82|cage||cleat run on a stopped box recreates it caged with one gateway and one volume
E83|cage||a host a pack gained after the pin is held out of the box until a review accepts it
E84|cage||a box out of pids: the relay starts itself again once they free, with no restart --shim
E85|cage||four hundred refusals at once through the relay: each is counted and the relay stays up
E86|cage||open for every box: one write opens a running box, logged, and the saved file brings strict back
E69|cage||cleat rm removes the box, its gateway, its volume and its rendered policy
E70|none||no policy: no gateway is created and the box has its normal network
E87|none||no cage: the section for Claude names the box, then the docker mount. Gone when off
E90|none||an engine not on the validated list and a config a box can write refuse and create nothing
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
PROJ_SETUP="$SBX/proj/e2esetup"
PROJ_REF="$SBX/proj/e2erefuse"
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
CN="" CN2="" CNP="" CN3="" CNR="" BH="" BH2="" BHP="" BH3="" BHR=""
SEE_NAME="cleat-e2e-see-$$"
HELP_NAME="cleat-e2e-helper-$$"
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
    case " $CN $CN2 $CNP $CN3 $CNR " in *" $n "*) ;; *) FOREIGN="$FOREIGN $n" ;; esac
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
# 1 when a case with a known gap could not reach the condition the gap needs.
CASE_UNREACHED=0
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

# A second copy of the CLI under test with one more line changed, for a case
# that needs a CLI the tree does not ship: an engine list without this engine,
# a gateway image nobody can pull. It returns 1 where make_copy would stop the
# run, so only the case that asked for it fails.
variant_copy() {                         # <name> <grep pattern of the one line> <the whole new line>
  local f="$CLI_DIR/cleat-$1" n
  cp "$CLEAT_COPY" "$f" || return 1
  chmod 0755 "$f"
  n="$(grep -c -- "$2" "$f")"
  [ "$n" = 1 ] || { OUT="the CLI under test has $n lines matching $2, not one"; return 1; }
  E2E_PAT="$2" E2E_NEW="$3" awk '$0 ~ ENVIRON["E2E_PAT"] { print ENVIRON["E2E_NEW"]; next } { print }' "$f" > "$f.new" || return 1
  n="$(diff "$f" "$f.new" | grep -c '^[<>]')"
  [ "$n" = 2 ] || { OUT="the edit for the $1 copy changed $((n / 2)) lines, not one"; rm -f "$f.new"; return 1; }
  cat "$f.new" > "$f" && rm -f "$f.new"
}
cl_var() {                               # <copy> <dir> <cleat args...>
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( c="$1"; cd "$2" && shift 2 && exec "$c" "$@" ) </dev/null
}
xclv() { local c="$1" d="$2"; shift 2; guard; x "cleat $* (the ${c##*/} copy, in ${d##*/})" cl_var "$c" "$d" "$@"; }

# The interpreter inside a gateway container, read from its Entrypoint, which
# it takes from its image. A move of the image's base to another Python needs
# no edit here. The same lines test the image the CLI pins and a local build
# of docker/gateway.
gw_python() { docker inspect -f '{{index .Config.Entrypoint 0}}' "$1" 2>/dev/null; }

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

# The mounts Docker reports for a box, type and source, on one line. Read
# before the start of a stopped box, so a failure shows what cleat read.
box_mounts() {                           # <cname>
  docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}} | {{end}}' "$1" 2>/dev/null || true
}
# A stopped box that is to be kept starts as the same container. cleat makes it
# again when it reads a bind source as gone. Docker Desktop reports most sources
# of a stopped box in the form of its VM (/host_mnt before the host path), so a
# Mac lost its box at a start until cleat read both forms. These cases took that
# recreate for a box seen from inside a box and passed. A recreate here fails
# the case, with the mounts read before the start.
want_kept() {                            # <mounts read before the start>
  if has "Recreating container"; then
    fail "the stopped box was made again at its start. Docker reports its mounts as: ${1:-nothing}"
    return 1
  fi
  return 0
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
    created container "$CN" "(the caged box, made again for $CASE_ID)"
    created container "$GW" "(its gateway)"
    created volume "$VOL" "(its socket volume)"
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
        containers) case " $CN $CN2 $CNP $CN3 $CNR $GW $GW2 $GWP $GW3 $GWR $GW-second $SEE_NAME $HELP_NAME " in *" $name "*) ours=1 ;; esac ;;
        volumes) case " $VOL $VOL2 $VOLP $VOL3 $VOLR " in *" $name "*) ours=1 ;; esac ;;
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
  if [ -n "$CN$CN2$CNP$CN3$CNR" ]; then
    rm_box "$CN" "$PROJ"
    rm_box "$CN2" "$PROJ"
    rm_box "$CNP" "$PROJ_PLAIN"
    rm_box "$CN3" "$PROJ_SETUP"
    rm_box "$CNR" "$PROJ_REF"
    rm_gateway "$BH"
    rm_gateway "$BH2"
    rm_gateway "$BHP"
    rm_gateway "$BH3"
    rm_gateway "$BHR"
  fi
  docker rm -f "$SEE_NAME" >/dev/null 2>&1 || true
  docker rm -f "$HELP_NAME" >/dev/null 2>&1 || true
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
CN3="$(CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" main' "$PROJ_SETUP")"
CNR="$(CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" main' "$PROJ_REF")"
BH="$(cli_eval '_egress_box_hash "$1"' "$CN")"
BH2="$(cli_eval '_egress_box_hash "$1"' "$CN2")"
BHP="$(cli_eval '_egress_box_hash "$1"' "$CNP")"
BH3="$(cli_eval '_egress_box_hash "$1"' "$CN3")"
BHR="$(cli_eval '_egress_box_hash "$1"' "$CNR")"
for _v in "$CN" "$CN2" "$CNP" "$CN3" "$CNR"; do
  case "$_v" in
    cleat-e2e*-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
    *) die "the CLI under test named a box '$_v', which is not a name this harness will act on" ;;
  esac
done
for _v in "$BH" "$BH2" "$BHP" "$BH3" "$BHR"; do
  case "$_v" in ????????????) ;; *) die "the CLI under test gave a box hash that is not twelve characters: '$_v'" ;; esac
  case "$_v" in *[!0-9a-f]*) die "the CLI under test gave a box hash that is not hex: '$_v'" ;; esac
done
GW="cleat-gw-$BH";   VOL="cleat-gw-$BH-sock"
GW2="cleat-gw-$BH2"; VOL2="cleat-gw-$BH2-sock"
GWP="cleat-gw-$BHP"; VOLP="cleat-gw-$BHP-sock"
GW3="cleat-gw-$BH3"; VOL3="cleat-gw-$BH3-sock"
GWR="cleat-gw-$BHR"; VOLR="cleat-gw-$BHR-sock"

if [ "$OPT_TEARDOWN" = 1 ]; then
  say "Removing what an earlier run left under $ROOT"
  TORN_DOWN=0
  teardown
  for _v in "$CN" "$CN2" "$CNP" "$CN3" "$CNR" "$GW" "$GW2" "$GWP" "$GW3" "$GWR" "$GW-second"; do
    exists "$_v" && say "  still there: container $_v"
  done
  say "Done."
  exit 0
fi

leftovers=""
for _v in "$CN" "$CN2" "$CNP" "$CN3" "$CNR" "$GW" "$GW2" "$GWP" "$GW3" "$GWR" "$GW-second"; do
  if exists "$_v"; then leftovers="$leftovers $_v"; fi
done
for _v in "$VOL" "$VOL2" "$VOLP" "$VOL3" "$VOLR"; do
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
  What docker said: $(head -n 3 "$LOGS/visible.err" 2>/dev/null | tr '\n' ' ')"
  fi
}
prove_visible

if [ "$OPT_REUSE" = 0 ]; then
  rm -rf "$SBX"
  plant_stubs
fi
mkdir -p "$SBX_HOME" "$SBX_TMP" "$PROJ" "$PROJ_PLAIN" "$PROJ_SETUP" "$PROJ_REF" || die "cannot create the sandbox directories"
for _d in "$PROJ" "$PROJ_PLAIN" "$PROJ_SETUP" "$PROJ_REF"; do
  [ -f "$_d/README.md" ] || printf '# cleat e2e scratch project\n' > "$_d/README.md"
done
# The sandbox was made again above: the news of the CLI under test is counted
# as seen in it before any case runs.
seed_news_seen "$CLEAT_SRC" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"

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
  x "the gateway process" docker exec "$GW" "$(gw_python "$GW")" -I -c 'import sys; sys.stdout.write("".join(l for l in open("/proc/1/status") if l.split(":")[0] in ("Uid","Gid","CapPrm","CapEff","NoNewPrivs")))'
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
  x "the code inside the gateway image" docker exec "$GW" "$(gw_python "$GW")" -I -c 'import hashlib
for p in ("/usr/local/lib/cleat-gw/gateway.py", "/usr/local/bin/gw-admin", "/usr/local/bin/gw-health"):
    print("%s=%s" % (p.rsplit("/", 1)[1], hashlib.sha256(open(p, "rb").read()).hexdigest()))'
  want_rc 0 "could not read the code inside the gateway"
  for f in gateway.py gw-admin gw-health; do
    if [ ! -f "$REPO/docker/gateway/$f" ]; then fail "the tree has no docker/gateway/$f"; continue; fi
    want="$(hash_stdin < "$REPO/docker/gateway/$f")"
    if [ "${#want}" != 64 ]; then fail "no sha256 tool on this machine (sha256sum or shasum), so $f could not be compared"; continue; fi
    want_kv "$f" "$want" "the pinned gateway image does not carry this tree's docker/gateway/$f, so the gateway tested here is not the tree's"
  done
  # The pin is an index digest, so one line of the CLI serves both kinds of
  # machine. Read from the registry: nothing is pulled.
  case "$GWIMG" in
    *@sha256:????????????????????????????????????????????????????????????????) ;;
    *) OUT="$GWIMG"; fail "the gateway image is not pinned by digest" ;;
  esac
  x "the platforms the pinned gateway image lists" docker manifest inspect "$GWIMG"
  if [ "$RC" != 0 ]; then
    sleep 3
    x "the platforms the pinned gateway image lists" docker manifest inspect "$GWIMG"
    remark "one retry"
  fi
  want_rc 0 "the registry did not answer for the pinned gateway image"
  for f in amd64 arm64; do
    printf '%s\n' "$OUT" | grep -q "\"architecture\": *\"$f\"" || fail "the pinned gateway image lists no linux/$f build"
  done
}

# The policy bind (the macOS bind-mount leg of the design record): what the
# gateway reads is the host's rendered file, and nothing in the gateway, its
# owner included, can write it.
c_E08() {
  local f="$CFG_DIR/egress-rendered/$BH/policy.json" want who n30=0
  [ -f "$f" ] || { OUT=""; fail "no rendered policy at $f"; return 0; }
  want="$(hash_stdin < "$f")"
  x "the policy as the gateway reads it" docker exec "$GW" "$(gw_python "$GW")" -I -c 'import hashlib
print("sha=" + hashlib.sha256(open("/etc/cleat-egress/policy.json", "rb").read()).hexdigest())'
  want_rc 0 "the gateway cannot read its policy"
  if [ "${#want}" = 64 ]; then
    want_kv sha "$want" "the policy inside the gateway is not the host's rendered file byte for byte"
  else
    fail "no sha256 tool on this machine (sha256sum or shasum), so the policy could not be compared"
  fi
  OUT="$(ls -ld "$CFG_DIR/egress-rendered/$BH" | cut -c1-10) $(ls -l "$f" | cut -c1-10)"
  printf -- '--- modes of the rendered directory and file\n%s\n' "$OUT" >> "$CASE_LOG"
  want_eq "$OUT" "drwxr-xr-x -rw-r--r--" "the modes of the rendered policy directory and file"
  for who in 0:0 65532:65532 "$(id -u):$(id -g)"; do
    x "open the policy for writing in the gateway as $who" docker exec -u "$who" "$GW" "$(gw_python "$GW")" -I -c 'open("/etc/cleat-egress/policy.json", "a")'
    want_fail_rc "the policy could be opened for writing inside the gateway as $who"
    if has "Read-only file system"; then n30=$((n30 + 1)); fi
  done
  [ "$n30" -ge 1 ] || fail "no open was refused by the read-only bind itself"
  printf 'x\n' > "$SBX_TMP/e2e-not-a-policy"
  x "docker cp over the policy" docker cp "$SBX_TMP/e2e-not-a-policy" "$GW:/etc/cleat-egress/policy.json"
  want_fail_rc "docker cp replaced the policy inside the gateway"
  rm -f "$SBX_TMP/e2e-not-a-policy"
  [ "$(hash_stdin < "$f")" = "$want" ] || fail "the rendered policy on the host changed"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest after the write attempts"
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
  # The same tool against a forge that is not on the list.
  xu 'timeout 60 git ls-remote https://gitlab.com/gitlab-org/gitlab.git HEAD 2>&1'
  want_fail_rc "git ls-remote from gitlab.com, which is not on the list"
  want_has "403" "git does not report the 403 from the proxy"
}
c_E12() {
  xu_retry 'cd /tmp && timeout 90 npm view is-odd version --no-update-notifier --no-fund 2>&1'
  want_rc 0 "npm view failed"
  printf '%s\n' "$OUT" | grep -q '^[0-9][0-9]*\.[0-9]' || fail "npm printed no version"
  want_not "EACCES" "npm cannot write its cache"
  # The yarn registry is a host of the same pack that is off by default.
  xu 'cd /tmp && timeout 90 npm view is-odd version --registry https://registry.yarnpkg.com/ --no-update-notifier --no-fund --fetch-retries=0 2>&1'
  want_fail_rc "npm against the yarn registry, which the pack leaves off"
  if printf '%s\n' "$OUT" | grep -q '^[0-9][0-9]*\.[0-9]'; then fail "npm got a version from a registry that is off"; fi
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
  # The whole list into a variable, then its first line by expansion: a
  # head that leaves after one line made the CLI's printf say "write error:
  # Broken pipe" on bash 3.2.
  sub="$(cli_eval '_egress_pack_hosts github-objects all')"
  sub="${sub%%$'\n'*}"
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

# What a caged session is handed besides the proxy: the four settings that
# switch off what the core hosts leave out, the note that tells the agent about
# the policy, a box that knows its own name (sudo) and an npm cache it owns.
c_E19() {
  local k
  xu 'env'
  for k in DISABLE_TELEMETRY=1 DISABLE_ERROR_REPORTING=1 ENABLE_CLAUDEAI_MCP_SERVERS=false CLAUDE_CODE_DISABLE_ARTIFACT=1 HTTPS_PROXY=http://127.0.0.1:3128; do
    printf '%s\n' "$OUT" | grep -qx -- "$k" || fail "a caged session does not carry $k"
  done
  xr 'f=/home/coder/.claude/CLAUDE.md; echo "note=$(grep -c "^# Network access" $f)"; echo "open_note=$(grep -c "There is no egress allowlist" $f)"; echo "listed=$(grep -c "example.com" $f)"'
  want_kv note 1 "the box's CLAUDE.md has no network note for the agent"
  want_kv open_note 0 "the box's CLAUDE.md still says there is no egress allowlist"
  [ "$(kv listed)" -ge 1 ] 2>/dev/null || fail "the network note does not list a host the policy allows"
  xr 'echo "self=$(grep -cwF "$(hostname)" /etc/hosts)"'
  [ "$(kv self)" -ge 1 ] 2>/dev/null || fail "the box does not name itself in /etc/hosts"
  xu 'sudo -n true 2>&1; echo "sudo rc=$?"; sudo -n -i true 2>&1; echo "login rc=$?"'
  want_has "sudo rc=0" "sudo does not work in a caged session"
  want_not "unable to resolve host" "sudo cannot resolve the box's own name"
  xu 'echo "owner=$(stat -c %u /home/coder/.npm 2>/dev/null)"; echo "me=$(id -u)"; echo "foreign=$(find /home/coder/.npm ! -user "$(id -u)" 2>/dev/null | wc -l | tr -d " ")"'
  want_kv owner "$(kv me)" "the npm cache does not belong to the box user"
  want_kv foreign 0 "files under the npm cache that belong to another user"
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
  # The whole answer, as the agent in the box reads it: the reason header and
  # the two sentences that tell it what this is and what to ask for.
  xu "printf 'CONNECT $DENIED:443 HTTP/1.1\\r\\nHost: $DENIED:443\\r\\n\\r\\n' | socat -t 5 - TCP:127.0.0.1:3128"
  want_has "X-Cleat-Reason: policy" "the 403 carries no reason header"
  want_has "This is a Cleat policy decision, not a network outage and not an" "the 403 body does not say it is a policy decision"
  want_has "Ask the user to run: cleat egress allow $DENIED" "the 403 body does not tell the agent what to ask for"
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
  session_gets example.com "the session did not get the listed host"
  xcl egress log
  printf '%s\n' "$OUT" | grep -q 'allowed.*example\.com:443' || fail "cleat egress log has no allowed row for the listed host a session just fetched"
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

# The report a session prints when it ends, called the way the end of a session
# calls it, over the rows the real gateway wrote. The mark is the one a session
# takes before it starts. What only a real session adds is the terminal and
# Claude itself.
c_E24() {
  local old="old-$RUN_ID.example.org" a="a-$RUN_ID.example.org" b="b-$RUN_ID.example.org" c="c-$RUN_ID.example.org"
  local gen off h packhost refusal policy
  packhost="$(cli_eval '_egress_pack_hosts rust')"
  packhost="${packhost%%$'\n'*}"
  [ -n "$packhost" ] || { OUT=""; fail "the CLI under test has no rust pack to take an unlisted pack host from"; return 0; }
  # A denial from before the session: it must not be counted.
  xp connect "$old:443"
  xeval "the mark a session takes before it starts" '_egress_denials_mark "$1"; printf "gen=%s\noff=%s\n" "$_EG_MARK_GEN" "$_EG_MARK_OFF"' "$CN"
  gen="$(kv gen)"; off="$(kv off)"
  case "$gen" in ''|*[!0-9]*) fail "the gateway gave no mark to count a session from"; return 0 ;; esac
  case "$off" in ''|*[!0-9]*) fail "the gateway gave no mark to count a session from"; return 0 ;; esac
  xeval "the report of a session that met no refusal" '_maybe_report_egress_denials "$1" "$2" "$3"' "$CN" "$gen" "$off"
  want_eq "$OUT" "" "the report of a session that met no refusal"
  # The session: four unlisted hosts, one of them twice and one of them a
  # host of a pack that is off, a listed host on another port and a hello that
  # names another host than its tunnel.
  for h in "$a" "$packhost" "$b" "$a" "$c"; do
    xp connect "$h:443"
  done
  xp connect example.com:8443
  xp tls example.com "sni-$RUN_ID.example.org"
  xeval "the report at the end of the session" '_maybe_report_egress_denials "$1" "$2" "$3"' "$CN" "$gen" "$off"
  want_has "4 destinations were denied by egress policy this session" "the report does not count four denied destinations"
  printf '%s\n' "$OUT" | grep -q "^ *$a  *no pack  *unaudited" || fail "the report does not name the first denied host as a host of no pack"
  printf '%s\n' "$OUT" | grep -q "^ *$packhost  *pack rust " || fail "the report does not name the pack that carries the second denied host"
  want_has "$b" "the report does not name the third denied host"
  want_not "$c" "the report names a fourth host: it shows three and counts the rest"
  want_has "and 1 more" "the report does not count the host it does not show"
  want_not "$old" "the report names a host denied before the session began"
  want_has "1 connection was refused because the handshake did not match the tunnel" "the report does not keep the refused handshake apart"
  printf '%s\n' "$OUT" | grep -q "^ *sni-$RUN_ID.example.org  *[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\$" || fail "the refused handshake is not shown with its name and time"
  want_has "Your policy did not cause this." "the refused handshake is not told apart from a policy denial"
  want_has "cleat egress log --refused" "the report does not name the log of refusals"
  want_has "1 connection on a port other than 443 was refused." "the report does not count the refused port on its own line"
  want_has "cleat egress log     every denial with timestamps" "the report does not name cleat egress log"
  # The block of the refused handshake is everything above the amber line of
  # the policy denials. It offers no allow and the refused host never stands
  # in the policy block. Two hosts no pack carries were denied, so the policy
  # block says how to allow one and where such a host may come from.
  refusal="${OUT%%destinations were denied by egress policy this session*}"
  policy="${OUT#*destinations were denied by egress policy this session}"
  case "$refusal" in *allow*) fail "the block of the refused handshake offers to allow something" ;; esac
  case "$policy" in *"sni-$RUN_ID.example.org"*) fail "the refused handshake stands in the block of the policy denials" ;; esac
  case "$policy" in
    *"    cleat egress allow <host>   lets one of them through
    A host you never asked for can be an MCP server of your Claude config.
    Claude Code calls each at every start."*) ;;
    *) fail "the policy block does not say how to allow a host no pack carries and where it may come from" ;;
  esac
  want_not "Shim not listening" "the report blames a relay that is working"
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

# What a name resolves to at the gateway: the lookup gateway.py runs (the same
# call, in the gateway's own container, so through its resolver). Two lines
# for kv: addrs= and private=, the number of answers that are private,
# loopback or link-local. That count is Python's own judgement and never the
# gateway's rule, which is the thing under test. error= when nothing came.
gw_resolve() {                           # <gateway> <name>
  docker exec -i "$1" python3 -I - "$2" <<'E2E_PY'
import ipaddress, socket, sys
try:
    infos = socket.getaddrinfo(sys.argv[1].encode("ascii") + b".", 443,
                               family=socket.AF_INET, type=socket.SOCK_STREAM)
except Exception as e:
    print("error=%s" % type(e).__name__)
    sys.exit(0)
addrs = sorted(set(i[4][0] for i in infos))
print("addrs=%s" % ",".join(addrs))
print("private=%d" % sum(1 for a in addrs if ipaddress.ip_address(a).is_private
                         or ipaddress.ip_address(a).is_loopback
                         or ipaddress.ip_address(a).is_link_local))
E2E_PY
}

c_E40() {
  local n name="" addrs="" t0
  # The premise first. Which name resolves to a private address depends on the
  # engine and on the network. Docker Desktop answers the first two itself. A
  # plain Linux engine answers neither. The last three are public names that
  # answer with a loopback address. So the case asks the gateway's own
  # resolver and takes the first name that comes back private. With no such
  # name there is nothing to judge. The case then says that instead of a
  # verdict on the cage.
  for n in host.docker.internal gateway.docker.internal localhost.localdomain localtest.me lvh.me 127.0.0.1.nip.io; do
    x "the gateway's own resolver on $n" gw_resolve "$GW" "$n"
    case "$(kv private)" in ""|0) continue ;; esac
    name="$n"
    addrs="$(kv addrs)"
    break
  done
  if [ -z "$name" ]; then
    fail "the premise was not met: none of the names tried resolves to a private address at the gateway, so the address check was never exercised. This is about the resolver here, not about the cage"
    return 0
  fi
  remark "$name is $addrs at the gateway"
  t0="$(box_now)"
  xcl egress allow --box main "$name"
  want_rc 0 "cleat egress allow --box main $name"
  x "the matcher on $name" gw_match "$GW" "$name"
  want_eq "$OUT" "ok match allow" "the name is on the policy now"
  xp tls "$name" "$name" get
  case "$(kv status)" in *" 200 "*) ;; *) fail "the CONNECT for the listed name was not accepted, so the address check was never reached" ;; esac
  case "$(kv tls)" in ok:*) fail "a listed name that resolves to a private address got a TLS handshake" ;; esac
  # Only a row of this case counts and only the address check's own code: a
  # name that failed to resolve is refused too, for another reason.
  rows_since "$t0"
  want_row address "$name" "no denial row code=address for $name since the case began, so the refusal was not the address check"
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
  local before verb t0 took i plain_t bound times=""
  local verbs=("status" "egress status" "egress why $DENIED" "egress test $DENIED" "egress log" "egress reload" "start")
  local plain=()
  # Each verb timed once before anything is planted: the bound below is
  # measured on this engine, not fixed. A Docker Desktop on an Intel runner
  # took 41 s for a plain status, where a fixed 30 s failed it.
  i=0
  for verb in "${verbs[@]}"; do
    t0=$SECONDS
    # shellcheck disable=SC2086
    xcl $verb
    plain[i]=$((SECONDS - t0))
    i=$((i + 1))
  done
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
  i=0
  for verb in "${verbs[@]}"; do
    plain_t="${plain[i]}"
    i=$((i + 1))
    # A verb that hangs on the FIFO is cut at E2E_CMD_BOUND and fails here
    # too, whatever the plain run took.
    bound=$((2 * plain_t + 20))
    [ "$bound" -lt "$E2E_CMD_BOUND" ] || bound=$((E2E_CMD_BOUND - 1))
    t0=$SECONDS
    # shellcheck disable=SC2086
    xcl $verb
    took=$((SECONDS - t0))
    times="$times${times:+, }$verb ${plain_t}s/${took}s"
    [ "$took" -le "$bound" ] || fail "cleat $verb took ${took}s with a FIFO in the workspace, ${plain_t}s without (bound ${bound}s)"
    want_not "owned" "cleat $verb printed the planted origin"
    want_not "e2e-pwned" "cleat $verb printed the planted origin"
    if printf '%s' "$OUT" | LC_ALL=C grep -q "$(printf '\007')"; then fail "a control byte from the planted origin reached the output of cleat $verb"; fi
  done
  remark "plain/planted: $times"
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
  # Back under the global policy while it still runs with a network.
  xcl egress two --inherit --yes
  want_rc 0 "cleat egress two --inherit"
  want_has "now inherits the global egress policy" "--inherit does not say the box inherits again"
  want_has "refuses to start until" "--inherit does not say the uncaged box now refuses to start"
  want_has "keeps its full network until it stops" "--inherit does not say the running box keeps its network"
  [ ! -e "$CFG_DIR/egress-boxes/$CN2" ] || fail "--inherit left box two's own file"
  xcl rm two
  want_rc 0 "cleat rm two"
  exists "$CN2" && fail "box two is still there after cleat rm two"
  [ ! -e "$CFG_DIR/egress-boxes/$CN2" ] || fail "box two's own policy file is still there after cleat rm two"
}

c_E62() {
  local b gs bs m
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl stop
  want_rc 0 "cleat stop"
  is_up "$CN" && fail "the box is still running after cleat stop"
  is_up "$GW" && fail "the gateway is still running after cleat stop"
  exists "$GW" || fail "cleat stop removed the gateway"
  docker volume inspect "$VOL" >/dev/null 2>&1 || fail "cleat stop removed the socket volume"
  [ -f "$CFG_DIR/egress-rendered/$BH/policy.json" ] || fail "cleat stop removed the rendered policy"
  [ -e "$CFG_DIR/egress-pins/global" ] || fail "the machine's pin is gone after cleat stop"
  xcl egress status
  want_has "Gateway stopped" "status after cleat stop does not say the gateway is stopped"
  want_has "its box is stopped too" "status after cleat stop reads as a fault"
  want_has "cleat start" "status after cleat stop does not name cleat start"
  xcl status
  want_not "gateway stopped" "cleat status reports a fault for a box that was stopped on purpose"
  # cleat start goes on to open a session, which needs a terminal this run does
  # not have. Everything up to that point is the product's own start.
  m="$(box_mounts "$CN")"
  xcl start
  want_kept "$m"
  want_has "Claude launched" "cleat start did not get as far as the session"
  want_has "Egress" "the launch summary has no egress row"
  want_not "Shim not listening" "the launch warned about the relay it had just started"
  is_up "$CN" || { fail "the box is not running after cleat start"; return 0; }
  if [ "$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)" = "$b" ]; then remark "same container"; else fail "the stopped box came back as another container. Docker reported its mounts as: ${m:-nothing}"; fi
  x "relay start against box start" box_root_sh "$CN" 'sed -n "s/ relay started pid=.*//p" /tmp/cleat-egress-shim.log | tail -n 1'
  OUT="relay $OUT, box $(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)"
  [ "$(relay_lag "$OUT")" -le 10 ] 2>/dev/null || fail "the relay started more than 10 s after its box, or its start could not be read"
  # The two lines about host.docker.internal are once per box, not per launch.
  xcl start
  want_has "Claude launched" "a second cleat start did not get as far as the session"
  want_not "host.docker.internal is not reachable" "the once-per-box notice printed again"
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
  local m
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
  # The same with the box stopped: the start refuses before the box comes up.
  xcl stop
  x "remove the gateway of the stopped box" docker rm -f "$GW"
  want_rc 0 "docker rm of this run's own gateway"
  created container "$GW" "(the gateway, rebuilt for the stopped box)"
  m="$(box_mounts "$CN")"
  xcl start
  if want_kept "$m"; then
    want_fail_rc "cleat start of a stopped box whose gateway is gone"
    want_has "gateway is missing" "the refusal does not say the gateway is missing"
    want_has "cleat egress restart" "the refusal does not name its fix"
    is_up "$CN" && fail "the box was started with no gateway"
    xcl egress restart
    want_rc 0 "cleat egress restart for a stopped box"
    want_has "Start the box" "restart for a stopped box does not say to start it"
    xcl start
    want_has "Claude launched" "cleat start after the gateway was rebuilt"
  fi
  want_eq "$(gw_health "$GW")" healthy "the gateway's health once the stopped box is back"
  want_denied "$DENIED" "the wall after the stopped box came back"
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

# ── Cases: refusals that must keep the box, and what a launch says ───────────
# The upgrade path without an old release: a box made while there was no
# policy, then a policy saved while it runs.
c_E71() {
  local keep_xdg="$XDG_CONFIG_HOME" b m
  # Its own config directory: the note under test prints at the write that
  # turns the policy on, and the main one has been on since setup.
  export XDG_CONFIG_HOME="$SBX_HOME/.config-before"
  rm -rf "$XDG_CONFIG_HOME"
  mkdir -p "$XDG_CONFIG_HOME"
  created container "$CNP" "(a box made with no policy, for the made-before-the-policy case)"
  xcl_in "$PROJ_PLAIN" run
  want_rc 0 "cleat run with no policy"
  if ! is_up "$CNP"; then
    fail "the box made with no policy is not running"
    rm_box "$CNP" "$PROJ_PLAIN"
    export XDG_CONFIG_HOME="$keep_xdg"
    return 0
  fi
  b="$(docker inspect -f '{{.Id}}' "$CNP" 2>/dev/null)"
  xcl_in "$PROJ_PLAIN" egress allow example.com
  want_rc 0 "the first cleat egress allow while an uncaged box runs"
  want_has "the policy was off" "the write does not say it turned the policy on"
  want_has "created without egress control" "the save does not say a box was created without egress control"
  printf '%s\n' "$OUT" | grep -q "$CNP .*running[[:space:]]*\$" || fail "the save does not list the uncaged box as running"
  want_has "keeps its full network until it stops" "the save does not say the running box keeps its network"
  want_has "is not caged" "the save does not say an open session is not caged"
  want_not "cleat-gw-" "the note lists a gateway as a box"
  x "the uncaged box still reaches the network directly" box_root_sh "$CNP" 'curl -sS -o /dev/null -w "http=%{http_code} connect=%{http_connect}\n" --max-time 30 https://example.org/ 2>&1'
  want_has "http=200 connect=000" "what the note says is not true: the running uncaged box lost its network"
  xcl_in "$PROJ_PLAIN" egress status
  want_has "created without egress control" "status does not say the box was created without egress control"
  want_has "cleat rm && cleat" "status does not name the recreate"
  xcl_in "$PROJ_PLAIN" start
  want_fail_rc "cleat start on a running box made before the policy"
  want_has "created before its egress policy" "the refusal does not say why"
  want_not "Claude launched" "a session was opened in an uncaged box under a policy"
  x "the running box after the refusal" docker inspect -f '{{.Id}} {{.State.Running}}' "$CNP"
  want_eq "$OUT" "$b true" "the running uncaged box after the refusal"
  xcl_in "$PROJ_PLAIN" stop
  created container "$GWP" "(only if the stopped box is recreated under the policy)"
  created volume "$VOLP" "(only if the stopped box is recreated under the policy)"
  m="$(box_mounts "$CNP")"
  xcl_in "$PROJ_PLAIN" start
  if want_kept "$m"; then
    want_fail_rc "cleat start on a stopped box made before the policy"
    want_has "created before its egress policy" "the refusal on the stopped box does not say why"
    is_up "$CNP" && fail "the stopped uncaged box was started under a policy"
    x "the stopped box after the refusal" docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}}' "$CNP"
    case "$OUT" in "$b "none) fail "the box is on network none without having been recreated" ;; "$b "*) ;; *) fail "the box was removed or replaced by a refusal" ;; esac
    exists "$GWP" && fail "a gateway was made for a box that was refused"
  fi
  xcl_in "$PROJ_PLAIN" rm
  want_rc 0 "cleat rm of the box"
  exists "$CNP" && fail "the box is still there after cleat rm"
  exists "$GWP" && fail "a gateway for the box is still there after cleat rm"
  export XDG_CONFIG_HOME="$keep_xdg"
  # The write above walked every running caged box. The main one is put back
  # on its own policy whatever that did.
  xcl egress reload
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the main box's live digest after a policy write under another config directory"
  want_denied "$DENIED" "the main box's wall after a policy write under another config directory"
}

# The destroy case: cleat run on a stopped box removes it before it creates it
# again. With the policy gone that would bring it back on a normal network.
c_E72() {
  local b verb
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl stop
  want_rc 0 "cleat stop"
  : > "$CFG"
  for verb in run start; do
    xcl "$verb"
    want_fail_rc "cleat $verb on a caged box whose policy was removed"
    want_has "no longer resolves" "the refusal of cleat $verb does not say the policy no longer resolves"
    want_has "cleat egress off" "the refusal of cleat $verb does not name cleat egress off"
    want_not "Claude launched" "cleat $verb opened a session"
    x "the box after cleat $verb" docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}} {{.State.Running}}' "$CN"
    want_eq "$OUT" "$b none false" "the caged box after the refused cleat $verb"
  done
  exists "$GW" || fail "the refusal removed the gateway"
  docker volume inspect "$VOL" >/dev/null 2>&1 || fail "the refusal removed the socket volume"
  cp "$LOGS/base-config" "$CFG"
  xcl start
  want_has "Claude launched" "cleat start does not work again once the policy is back"
  gate
  want_has "gate rc=0 caged=1" "the gate once the policy is back"
  want_denied "$DENIED" "the wall once the policy is back"
}

# No case here ever lets a box be created with one of these capabilities: the
# docker and ssh refusals are asked of a running box, which a launch off a
# terminal never recreates. Only hooks, which mounts nothing of the host, is
# also asked of a stopped box through cleat run, the path that removes first.
c_E73() {
  local b
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl config --enable docker
  want_rc 0 "cleat config --enable docker"
  xcl egress allow example.net
  want_fail_rc "a policy write with the docker capability on"
  want_has "cannot be saved while the docker capability is on" "the writer does not name the docker capability"
  want_has "cleat config --disable docker" "the writer does not name the fix"
  want_denied example.net "the refused write reached the gateway"
  xcl start
  want_fail_rc "a launch with the docker capability on"
  want_has "the docker capability hands the box the Docker daemon" "the launch does not name the docker capability"
  want_not "Claude launched" "a session was opened with the docker capability on"
  xcl config --disable docker
  want_rc 0 "cleat config --disable docker"
  xcl --cap ssh start
  want_fail_rc "a launch with the ssh capability"
  want_has "the ssh capability" "the launch does not name the ssh capability"
  xcl --cap hooks start
  want_fail_rc "a launch with the hooks capability"
  want_has "the hooks capability" "the launch does not name the hooks capability"
  x "the box after the refusals" docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}} {{.State.Running}}' "$CN"
  want_eq "$OUT" "$b none true" "the running caged box after three refusals"
  is_up "$GW" || fail "the gateway is not running after the refusals"
  xcl stop
  xcl --cap hooks run
  want_fail_rc "cleat run with the hooks capability on a stopped caged box"
  want_has "the hooks capability" "cleat run does not name the hooks capability"
  x "the stopped box after cleat run was refused" docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}}' "$CN"
  want_eq "$OUT" "$b none" "the stopped caged box was removed before the refusal"
  x "the box's mounts" docker inspect -f '{{range .Mounts}}{{.Source}} {{end}}' "$CN"
  want_not "docker.sock" "the Docker socket is mounted into the box"
  xcl start
  want_has "Claude launched" "cleat start without the capability does not work afterwards"
}

c_E74() {
  local nogw="$CLI_DIR/cleat-nogw" b
  if ! variant_copy nogw '^_GATEWAY_IMAGE="' '_GATEWAY_IMAGE="ghcr.io/cleatdev/cleat-gw@sha256:0000000000000000000000000000000000000000000000000000000000000000"'; then
    fail "could not make a copy of the CLI that names a gateway image nobody can pull"
    return 0
  fi
  xclv "$nogw" "$PROJ_REF" run
  want_fail_rc "a first caged launch whose gateway image cannot be pulled"
  want_has "the egress gateway image could not be pulled" "the refusal does not say the image could not be pulled"
  want_has "not a policy denial" "the refusal does not say it is not a policy denial"
  case "$OUT" in *'\033['*|*'[2m'*|*'[0m'*) fail "a colour code is printed as text" ;; esac
  exists "$CNR" && fail "a box was created although its gateway image could not be pulled"
  exists "$GWR" && fail "a gateway container was created from an image that could not be pulled"
  if docker volume inspect "$VOLR" >/dev/null 2>&1; then fail "a socket volume was left behind by the refused launch"; fi
  # The same on the path that removes a box before it creates it again.
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl stop
  xclv "$nogw" "$PROJ" run
  want_fail_rc "cleat run on a stopped caged box whose gateway image cannot be pulled"
  want_has "the egress gateway image could not be pulled" "the refusal on the stopped box does not say the image could not be pulled"
  x "the stopped box after the refusal" docker inspect -f '{{.Id}} {{.HostConfig.NetworkMode}}' "$CN"
  want_eq "$OUT" "$b none" "the stopped caged box was removed before the refusal"
  xcl start
  want_has "Claude launched" "cleat start with the real CLI does not work afterwards"
  want_eq "$(gw_health "$GW")" healthy "the gateway after the refused launches"
}

c_E75() {
  xcl start
  want_has "Claude launched" "cleat start did not get as far as the session"
  want_not "added since the last launch" "a launch names an added host although nothing was added"
  xcl egress allow example.net
  want_rc 0 "cleat egress allow example.net"
  xcl start
  want_has "1 host added since the last launch" "the launch after an allow does not say a host was added"
  xcl start
  want_not "added since the last launch" "the notice printed a second time"
}

# A third project with a [setup] section. Its box, gateway and volume are
# made and removed here.
c_E76() {
  created container "$CN3" "(the box of the setup case)"
  created container "$GW3" "(its gateway)"
  created volume "$VOL3" "(its socket volume)"
  printf '[setup]\nenv > /tmp/e2e-setup-env\nsudo apt-get update\nsudo apt-get install -y sl\n' > "$PROJ_SETUP/.cleat"
  export CLEAT_TRUST_SETUP=1
  E2E_CMD_BOUND=300 xcl_in "$PROJ_SETUP" run
  unset CLEAT_TRUST_SETUP
  want_rc 0 "cleat run with a [setup] section"
  if ! is_up "$CN3"; then fail "the box of the setup project is not running"; rm_box "$CN3" "$PROJ_SETUP"; rm_gateway "$BH3"; return 0; fi
  want_not "Setup failed" "setup failed although its pack is on the list"
  want_not "unable to resolve host" "sudo in a setup line cannot resolve the box's own name"
  x "what setup left in the box" box_root_sh "$CN3" 'test -x /usr/games/sl && echo "sl=installed"; echo "paired=$(grep -cE "^(DISABLE_TELEMETRY|DISABLE_ERROR_REPORTING|ENABLE_CLAUDEAI_MCP_SERVERS|CLAUDE_CODE_DISABLE_ARTIFACT)=" /tmp/e2e-setup-env 2>/dev/null)"; echo "proxy=$(grep -c "^HTTPS_PROXY=" /tmp/e2e-setup-env 2>/dev/null)"'
  want_kv sl installed "setup did not install its package through the cage"
  want_kv paired 4 "the setup commands did not carry the four caged settings"
  want_kv proxy 1 "the setup commands did not carry the proxy"
  xcl_in "$PROJ_SETUP" egress deny --box main apt-debian
  want_rc 0 "cleat egress deny --box main apt-debian"
  printf '[setup]\nsudo apt-get update\nsudo apt-get install -y cowsay\n' > "$PROJ_SETUP/.cleat"
  export CLEAT_TRUST_SETUP=1
  E2E_CMD_BOUND=300 xcl_in "$PROJ_SETUP" setup
  unset CLEAT_TRUST_SETUP
  want_has "Setup failed with exit code 100" "setup without its pack did not fail as apt does behind a refusing proxy"
  want_not "unable to resolve host" "sudo in a setup line cannot resolve the box's own name"
  x "cowsay after the failed setup" box_root_sh "$CN3" 'test -x /usr/games/cowsay && echo "cowsay=installed" || echo "cowsay=absent"'
  want_kv cowsay absent "a package was installed although its pack is off"
  rows_of "$CN3"
  printf '%s\n' "$OUT" | grep -q 'code=policy .*host=deb.debian.org ' || fail "no denial row for deb.debian.org in the setup box's log"
  xcl_in "$PROJ_SETUP" egress why cowsay
  want_has "apt-debian" "cleat egress why does not name the pack the setup needs"
  cmp -s "$CFG" "$LOGS/base-config" || fail "the box's own deny changed the global policy"
  xcl_in "$PROJ_SETUP" rm
  want_rc 0 "cleat rm of the setup box"
  exists "$CN3" && fail "the setup box is still there after cleat rm"
  exists "$GW3" && fail "the setup box's gateway is still there after cleat rm"
  if docker volume inspect "$VOL3" >/dev/null 2>&1; then fail "the setup box's socket volume is still there after cleat rm"; fi
  rm -f "$PROJ_SETUP/.cleat"
}

# The socket is 0600 for the box user. The gateway's own selftest connects to
# it as whoever asks, so it says who is served. Then the socket is handed to
# another uid from outside, which is what a wrong uid mapping would look like.
c_E77() {
  local uid gid other
  x "the box's uid" docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CN"
  uid="$(kv HOST_UID)"; gid="$(kv HOST_GID)"
  case "$uid" in ''|*[!0-9]*) fail "the box has no numeric HOST_UID"; return 0 ;; esac
  case "$gid" in ''|*[!0-9]*) gid="$uid" ;; esac
  other=$((uid + 1))
  x "selftest as the box user $uid" docker exec -u "$uid:$gid" "$GW" /usr/local/bin/gw-admin selftest
  want_has "ok selftest" "the gateway does not serve the box user on the socket"
  x "selftest as uid $other" docker exec -u "$other:$gid" "$GW" /usr/local/bin/gw-admin selftest
  want_fail_rc "the gateway's selftest as another uid"
  want_not "ok selftest" "the socket serves a uid that is not the box user"
  created container "$HELP_NAME" "(removed at once: hands this run's socket to another uid)"
  x "hand the socket to uid $other from outside" docker run --rm --name "$HELP_NAME" --network none -u 0 --entrypoint chown -v "$VOL:/v" "$E2E_IMAGE" "$other:$gid" /v/proxy.sock
  want_rc 0 "could not change the owner of this run's own socket"
  xr 'stat -c "%u %a" /run/cleat-egress/proxy.sock'
  want_eq "$OUT" "$other 600" "the socket's owner after the change"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health with the socket handed away (the inode is the same)"
  if [ "$uid" = 0 ]; then
    remark "the box user is root here and root opens any socket: the cut-off half did not run"
  else
    xu 'curl -sS -o /dev/null -w "http=%{http_code}\n" --max-time 10 https://example.com/ 2>&1; echo "rc=$?"'
    want_not "http=200" "a session reached a listed host through a socket it does not own"
    gate
    want_has "gate rc=1" "the gate opens a session although the box cannot use its socket"
    xcl start
    want_fail_rc "cleat start with the socket handed to another uid"
    want_has "did not answer the box's own connection" "the refusal does not say the gateway did not answer the box"
    want_has "cleat egress restart" "the refusal does not name its fix"
    want_not "Claude launched" "a session was opened although the box cannot use its socket"
    xcl egress restart --shim
    want_fail_rc "cleat egress restart --shim with the socket handed to another uid"
    want_has "did not answer the box's own connection" "restart --shim does not hand on to the fix that heals this"
  fi
  xcl egress restart
  want_rc 0 "cleat egress restart"
  xr 'stat -c "%u %a" /run/cleat-egress/proxy.sock'
  want_eq "$OUT" "$uid 600" "the socket's owner after the gateway restart"
  session_gets example.com "the session cannot reach a listed host after the heal"
  want_denied "$DENIED" "the wall after the heal"
}

# The relay's processes as the box lists them: "<pid> <command line>".
# A process that ends between the listing of /proc and the read of its
# command line is nothing to report: the error of that read goes nowhere, so
# 2>/dev/null stands before the read. After it the shell said "No such file
# or directory" into the list and E84 took the first word of that for a pid.
relay_ps() {
  xr 'for p in /proc/[0-9]*; do n=${p#/proc/}; c=$(tr "\0" " " 2>/dev/null < "$p/cmdline"); case "$c" in "bash /usr/local/bin/cleat-egress-shim"*) echo "$n $c";; esac; done; true'
}
# Seconds from the box's start to its relay's, out of "relay <stamp>, box <stamp>".
relay_lag() {
  printf '%s\n' "$1" | awk '{
    r = $2; b = $4; sub(/,$/, "", r)
    if (r !~ /^[0-9-]+T[0-9:]+/ || b !~ /^[0-9-]+T[0-9:]+/) { print 999; exit }
    split(substr(r, 12, 8), x, ":"); split(substr(b, 12, 8), y, ":")
    d = (x[1] * 3600 + x[2] * 60 + x[3]) - (y[1] * 3600 + y[2] * 60 + y[3])
    if (d < -43200) d += 86400
    if (d < 0) d = 0
    print d
  }'
}
relay_last_pid() { docker exec "$CN" sed -n 's/.*relay started pid=//p' /tmp/cleat-egress-shim.log 2>/dev/null | tail -n 1; }

c_E78() {
  local sup sup2 rel rel2 n=0 named=0 bs beats
  bs="$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)"
  relay_ps
  sup="$(printf '%s\n' "$OUT" | awk 'NF == 3 { print $1; exit }')"
  rel="$(relay_last_pid)"
  case "$sup$rel" in ''|*[!0-9]*) fail "could not find the relay's supervisor and listener (supervisor '$sup', listener '$rel')"; return 0 ;; esac
  want_not "--again" "a supervisor of a healthy box says it started itself again"
  # One death: the supervisor starts a new listener by itself.
  xr "kill $rel; sleep 4; tail -n 4 /tmp/cleat-egress-shim.log"
  want_has "relay exited" "the relay log does not record the death"
  rel2="$(relay_last_pid)"
  [ -n "$rel2" ] && [ "$rel2" != "$rel" ] || fail "no new relay was started after the first died"
  session_gets example.com "the session cannot reach a listed host after one relay death"
  relay_ps
  beats="$(printf '%s\n' "$OUT" | grep -c -- '--beats')"
  if [ "$beats" != 1 ]; then sleep 5; relay_ps; beats="$(printf '%s\n' "$OUT" | grep -c -- '--beats')"; fi
  want_eq "$beats" 1 "heartbeat loops after one relay death"
  printf '%s\n' "$OUT" | grep -q -- "--beats $rel2 " || fail "the heartbeat loop does not belong to the new relay $rel2"
  sup2="$(printf '%s\n' "$OUT" | awk 'NF == 3 { print $1; exit }')"
  want_eq "$sup2" "$sup" "the supervisor's pid after one relay death"
  want_not "--again" "the supervisor started itself again although no fork failed"
  xcl egress status
  want_has "Shim listening" "status does not say the relay is listening after it healed"
  # The supervisor dies with its relay: nothing heals, and the host must say so.
  xp killrelay
  [ "$(kv killed)" -ge 2 ] 2>/dev/null || fail "the probe found no relay to kill, so the rest proves nothing"
  while [ "$n" -lt 16 ]; do
    sleep 10
    n=$((n + 1))
    xcl egress status
    if has "Shim not listening" && has "no heartbeat since"; then named=1; break; fi
  done
  if [ "$named" = 1 ]; then remark "named after $((n * 10))s"; else fail "status does not name the dead relay $((n * 10))s after it was killed"; fi
  want_has "Gateway healthy" "the gateway row is not healthy while only the relay is dead"
  want_has "cleat egress restart --shim" "the relay row does not name its fix"
  xcl status
  want_has "shim not listening (not a denial)" "cleat status does not name the dead relay"
  want_has "cleat egress restart --shim" "cleat status does not name the fix"
  xcl start
  want_has "has not been heard from" "a launch does not warn that the relay is not heard"
  want_has "Claude launched" "a dead relay refused the launch: it is health, never a refusal"
  xcl egress restart --shim
  want_rc 0 "cleat egress restart --shim"
  want_has "relay answered" "restart --shim does not say the relay is back"
  session_gets example.com "the session did not get the listed host back after restart --shim"
  xcl status
  want_not "shim not listening" "cleat status still names the relay after it was healed"
  want_eq "$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)" "$bs" "the box was restarted somewhere in this case"
}

# The orphaned gateway still holds the last heartbeat of the relay that ran
# before the stop. Once that beat is stale it says nothing about the relay the
# next launch starts, so the launch must wait for the new one and not warn.
c_E79() {
  local age="" n=0 gs m
  x "stop the box from outside" docker stop -t 2 "$CN"
  want_rc 0 "docker stop of this run's own box"
  is_up "$GW" || { fail "the gateway went down with a box stopped from outside, so there is no orphan to test"; return 0; }
  xcl egress status
  want_has "Gateway orphaned" "status does not say the gateway is orphaned"
  want_has "cleat start" "the orphan row does not name its fix"
  want_not "Gateway healthy" "status says healthy for a gateway whose box is down"
  gs="$(docker inspect -f '{{.State.StartedAt}}' "$GW" 2>/dev/null)"
  while [ "$n" -lt 30 ]; do
    age="$(docker exec "$GW" /usr/local/bin/gw-admin last_shim_seen 2>/dev/null | awk '{ print $3 }')"
    case "$age" in ''|*[!0-9]*) ;; *) [ "$age" -gt 93 ] && break ;; esac
    sleep 5
    n=$((n + 1))
  done
  OUT="last heartbeat ${age:-unknown}s old after $((n * 5))s"
  case "$age" in ''|*[!0-9]*) fail "the gateway did not say when it last heard the relay" ;; *) [ "$age" -gt 93 ] || fail "the last heartbeat never went stale, so the case cannot show" ;; esac
  remark "beat ${age:-?}s old"
  m="$(box_mounts "$CN")"
  xcl start
  want_kept "$m"
  want_has "Claude launched" "cleat start beside an orphaned gateway did not get as far as the session"
  want_not "Shim not listening" "the launch warned about the relay it had just started"
  is_up "$CN" || { fail "the box is not running after cleat start"; return 0; }
  if ! has "Recreating container"; then
    want_eq "$(docker inspect -f '{{.State.StartedAt}}' "$GW" 2>/dev/null)" "$gs" "the launch restarted a gateway that was already running"
  fi
  xcl egress status
  want_has "Gateway healthy" "status after the launch"
  want_has "Shim listening" "status does not say the new relay is listening"
  want_denied "$DENIED" "the wall after the launch"
  session_gets example.com "the session cannot reach a listed host after the launch"
}

# The gateway process is killed from the engine's side, which is the only way
# to make Docker's own restart policy act: a signal from inside its namespace
# never reaches pid 1 and docker kill counts as a stop. The helper checks twice
# that the pid is this run's gateway before it sends anything.
c_E80() {
  local pid gid0 rc0 rc1 n=0 bs heard=0
  pid="$(docker inspect -f '{{.State.Pid}}' "$GW" 2>/dev/null)"
  gid0="$(docker inspect -f '{{.Id}}' "$GW" 2>/dev/null)"
  rc0="$(docker inspect -f '{{.RestartCount}}' "$GW" 2>/dev/null)"
  bs="$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)"
  case "$pid" in ''|*[!0-9]*|0|1) OUT="pid '$pid'"; fail "could not read the gateway's process id"; return 0 ;; esac
  case "$gid0" in ''|*[!0-9a-f]*) OUT="id '$gid0'"; fail "could not read the gateway's container id"; return 0 ;; esac
  # A relay beats every second for its first ten and every thirty after that.
  # A beat five seconds old says the fast ones are over. Right after the next
  # beat the one after it is half a minute away, so the reads below fall inside
  # the window in which the new gateway has heard nothing.
  while [ "$n" -lt 30 ]; do
    case "$(docker exec "$GW" /usr/local/bin/gw-admin last_shim_seen 2>/dev/null | awk '{ print $3 }')" in ''|-1|0|1|2|3|4) ;; *) break ;; esac
    sleep 1
    n=$((n + 1))
  done
  n=0
  while [ "$n" -lt 40 ]; do
    case "$(docker exec "$GW" /usr/local/bin/gw-admin last_shim_seen 2>/dev/null | awk '{ print $3 }')" in 0|1|2|3) break ;; esac
    sleep 1
    n=$((n + 1))
  done
  n=0
  created container "$HELP_NAME" "(removed at once: kills this run's own gateway process)"
  x "kill the gateway process from the engine's side" docker run --rm --name "$HELP_NAME" --pid=host --network none -u 0 --entrypoint sh "$E2E_IMAGE" -c '
    p="$1"; id="$2"
    grep -q "gateway.py" "/proc/$p/cmdline" 2>/dev/null || { echo "pid $p does not run gateway.py: nothing sent"; exit 3; }
    grep -q "$id" "/proc/$p/cgroup" 2>/dev/null || { echo "pid $p is not in container $id: nothing sent"; exit 3; }
    kill -9 "$p" && echo "killed=1"' _ "$pid" "$gid0"
  if ! has "killed=1"; then fail "the gateway process could not be killed from the engine's side, so the case proves nothing"; return 0; fi
  while [ "$n" -lt 45 ]; do
    rc1="$(docker inspect -f '{{.RestartCount}}' "$GW" 2>/dev/null)"
    if [ "$rc1" != "$rc0" ] && [ "$(gw_health "$GW")" = healthy ]; then break; fi
    sleep 1
    n=$((n + 1))
  done
  OUT="restart count $rc0 before, ${rc1:-unknown} after, health $(gw_health "$GW") after ${n}s"
  want_eq "${rc1:-}" "$((rc0 + 1))" "the engine's restart count after the crash"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after the engine restarted it"
  want_eq "$(docker inspect -f '{{.Id}}' "$GW" 2>/dev/null)" "$gid0" "the gateway container after the crash"
  # Until the relay's next heartbeat the new gateway has never heard it. The
  # relay is fine, so nothing may raise an alarm about it.
  xcl egress status
  want_has "Gateway healthy" "status after the engine restarted the gateway"
  if has "never seen by this gateway"; then
    xcl status
    want_not "shim not listening" "cleat status raises a relay alarm for a gateway that has just restarted"
    xcl start
    want_has "Claude launched" "a launch right after the engine restarted the gateway"
    if has "has not been heard from"; then
      gap "a launch a few seconds after the engine restarted the gateway warns that the relay is not heard, although it is fine: the gate waits 10 s for a heartbeat that comes every 30 s"
    fi
    remark "read inside the window"
  else
    # The window was missed, so this run says nothing about the gap.
    CASE_UNREACHED=1
    remark "the next heartbeat came before the read, so the window was not tested"
  fi
  n=0
  while [ "$n" -lt 9 ]; do
    xcl egress status
    if has "Shim listening"; then heard=1; break; fi
    sleep 5
    n=$((n + 1))
  done
  [ "$heard" = 1 ] || fail "the restarted gateway did not hear the relay again within 45 s"
  want_eq "$(docker inspect -f '{{.State.StartedAt}}' "$CN" 2>/dev/null)" "$bs" "the box was restarted by a gateway crash"
  want_denied "$DENIED" "the wall after the crash"
  session_gets example.com "the session cannot reach a listed host after the crash"
  x "digest" gw_digest "$GW"
  want_eq "${OUT#ok policy-digest }" "$(rendered_digest "$BH")" "the live digest after the crash"
  # A fresh gateway for the cases after this one: restart count 0 again.
  xcl egress restart
  want_rc 0 "cleat egress restart"
}

# What a host without a network looks like from the gateway, without turning
# anything off: a listed name that resolves nowhere.
c_E81() {
  local name="nx-$RUN_ID.example.com"
  xcl egress allow --box main "$name"
  want_rc 0 "cleat egress allow --box main $name"
  xp tls "$name" "$name" get
  case "$(kv status)" in *" 200 "*) ;; *) fail "the CONNECT for the listed name was not accepted" ;; esac
  case "$(kv tls)" in ok:*) fail "a name that does not resolve got a TLS handshake" ;; esac
  rows
  printf '%s\n' "$OUT" | grep -q "code=upstream .*host=$name " || fail "no upstream row for the listed name that does not resolve"
  xcl egress log
  want_has "$name" "cleat egress log does not show the name"
  want_has "the name did not resolve" "cleat egress log does not say the name did not resolve"
  xcl egress log --refused
  want_not "$name" "an unreachable listed name is listed as a security refusal"
  xcl egress main --inherit --yes
}

c_E82() {
  local b
  b="$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)"
  xcl stop
  want_rc 0 "cleat stop"
  created container "$CN" "(the caged box, made again by cleat run)"
  xcl run
  want_rc 0 "cleat run on a stopped caged box"
  is_up "$CN" || { fail "the box is not running after cleat run"; return 0; }
  [ "$(docker inspect -f '{{.Id}}' "$CN" 2>/dev/null)" != "$b" ] || remark "same container"
  want_eq "$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$CN" 2>/dev/null)" none "the box's network after cleat run"
  x "containers labelled as this box's gateway" docker ps -a --filter "label=sh.cleat.gateway-for=$BH" --format '{{.Names}}'
  want_eq "$OUT" "$GW" "gateways for this box after cleat run"
  x "volumes labelled for this box" docker volume ls -q --filter "label=sh.cleat.gateway-for=$BH"
  want_eq "$OUT" "$VOL" "socket volumes for this box after cleat run"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after cleat run"
  gate
  want_has "gate rc=0 caged=1" "the gate after cleat run"
  want_denied "$DENIED" "the wall after cleat run"
  session_gets example.com "the session cannot reach a listed host after cleat run"
}

# A pack that gains a host after the machine pinned its catalogue: the host is
# held out of every box until a person accepts it. The pin is edited back to
# what an older catalogue would have written.
c_E83() {
  local pin="$CFG_DIR/egress-pins/global" held="registry.npmjs.org" rev=""
  [ -f "$pin" ] || { OUT=""; fail "no pin at $pin"; return 0; }
  rev="$(sed -n 's/^catalogue_rev = \([0-9][0-9]*\)$/\1/p' "$pin" | head -n 1)"
  if [ -z "$rev" ] || [ "$rev" -lt 1 ] || ! grep -q "^host = $held " "$pin"; then
    OUT="$(cat "$pin")"
    fail "the pin does not name $held at a catalogue rev this case can step back from"
    return 0
  fi
  cp "$pin" "$LOGS/pin.before"
  grep -v "^host = $held " "$LOGS/pin.before" | sed "s/^catalogue_rev = $rev\$/catalogue_rev = $((rev - 1))/" > "$pin"
  xcl start
  want_has "Claude launched" "cleat start did not get as far as the session"
  want_has "1 new host in pack \"npm\" held. Run cleat egress review." "the launch does not say a host is held"
  xcl egress status
  printf '%s\n' "$OUT" | grep -q "Held:  *$held (new)" || fail "status has no Held row naming the host"
  want_denied "$held" "a held host is let through"
  xcl egress review
  want_rc 1 "cleat egress review on a pipe with no --yes"
  want_has "needs a terminal" "the refusal does not say a review needs a terminal"
  want_has "$held" "the review does not list the held host"
  want_has "pack npm" "the review does not name the pack of the held host"
  want_denied "$held" "a refused review let the held host through"
  xcl egress review --yes
  want_rc 0 "cleat egress review --yes"
  want_has "Re-pinned at catalogue rev $rev." "the review does not say it pinned again"
  want_allowed "$held" "the host is still refused after the review accepted it"
  if ! diff <(grep -v '^pinned_at = ' "$LOGS/pin.before") <(grep -v '^pinned_at = ' "$pin") >/dev/null 2>&1; then
    OUT="$(diff "$LOGS/pin.before" "$pin" 2>&1)"
    fail "the pin after the review is not the pin from before the edit"
  fi
  xcl egress review
  want_has "Nothing is held" "a second review still finds something held"
  xcl start
  want_not "held. Run cleat egress review" "a launch after the review still names a held host"
  # Whatever went wrong above, the cases after this one get the real pin.
  if ! grep -q "^host = $held " "$pin"; then
    cat "$LOGS/pin.before" > "$pin"
    xcl egress reload
  fi
}

# A box out of pids, the way a runaway build leaves it: for the length of the
# hold every fork in the box fails. The relay's two shells start themselves
# again in place, which needs no new process, so the relay is back once the
# pids free and nobody has to run restart --shim. The exhauster and the
# traffic run as the box user, inside the box's own pid limit, and end by
# themselves.
# How long the exhauster may take to fill the box, in seconds. Two on Linux.
# On the hosted macOS runner it took thirty-five of the sixty the hold then
# lasted from its START, which left the relay's shell too little time to give
# up on a fork: bash tries a fork again for half a minute before it says
# "fork: Resource temporarily unavailable". So the hold is counted from the
# first fork that is refused and the filling has a bound of its own.
HOLD_FILL_MAX=120
# A file in the box that is there for as long as the box is full. The traffic
# ends when it goes.
HOLD_MARK=/tmp/cleat-e2e-pid-hold
EXHAUST_PY='import os, signal, sys, time
hold = float(sys.argv[1])
fill = float(sys.argv[2])
mark = sys.argv[3]
kids = []
t0 = time.time()
end = None
while True:
    now = time.time()
    if end is None and now - t0 > fill:
        break
    if end is not None and now >= end:
        break
    try:
        pid = os.fork()
    except OSError:
        if end is None:
            end = time.time() + hold
            try:
                open(mark, "w").close()
            except OSError:
                pass
        time.sleep(0.05)
        continue
    if pid == 0:
        try:
            os.execv("/bin/sleep", ["sleep", str(int(hold + fill) + 30)])
        finally:
            os._exit(0)
    kids.append(pid)
for pid in kids:
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass
for pid in kids:
    try:
        os.waitpid(pid, 0)
    except OSError:
        pass
try:
    os.remove(mark)
except OSError:
    pass'
FORK_PY='import os
try:
    pid = os.fork()
except OSError:
    print("fork=refused")
else:
    if pid == 0:
        os._exit(0)
    os.waitpid(pid, 0)
    print("fork=worked")'
# One connection a second into the relay until the box has been full and is
# full no longer, or for <secs> at the longest.
TRAFFIC_PY='import os, socket, sys, time
end = time.time() + float(sys.argv[1])
mark = sys.argv[2]
seen = False
while time.time() < end:
    if os.path.exists(mark):
        seen = True
    elif seen:
        break
    try:
        socket.create_connection(("127.0.0.1", 3128), timeout=2).close()
    except Exception:
        pass
    time.sleep(1)'
# Out of relay_ps: the supervisor as "<pid> <--again or plain>", the heartbeat
# loops as a count and the oldest as "<pid> <the relay it watches>". A shell
# that forks carries its parent's command line for an instant, so the lowest
# pid of each kind is the one named.
relay_sup() { printf '%s\n' "$OUT" | awk '$4 != "--beats" && $4 != "--beat" && NF >= 3 { if (p == "" || $1 + 0 < p + 0) { p = $1; w = ($4 == "--again") ? "--again" : "plain" } } END { if (p != "") print p, w }'; }
relay_beats() { printf '%s\n' "$OUT" | awk '$4 == "--beats" { if (p == "" || $1 + 0 < p + 0) { p = $1; r = $5 } } END { if (p != "") print p, r }'; }
relay_beats_n() { printf '%s\n' "$OUT" | grep -c -- ' --beats '; }
relay_log_count() { docker exec "$CN" grep -c -- "$1" /tmp/cleat-egress-shim.log 2>/dev/null || true; }
# Holds the box out of pids for <secs> from the moment it is full, proves the
# hold took, waits it out and then waits for the first heartbeat the gateway
# hears afterwards.
pid_hold() {                             # <secs> <label>
  local secs="$1" t0=$SECONDS held="" n=0 age=""
  x "start the exhauster: the box full for ${secs}s ($2)" docker exec -d -u coder "$CN" python3 -c "$EXHAUST_PY" "$secs" "$HOLD_FILL_MAX" "$HOLD_MARK"
  want_rc 0 "the exhauster did not start"
  # Is the box full? Asked from inside, every three seconds until it is. A
  # fork that is refused says so. So does an engine that cannot start the
  # question in the box at all ("OCI runtime exec failed"): a process that is
  # moved into a box needs a pid of the box's limit too, and on Docker
  # Desktop that was the answer of a full box more often than a refused fork.
  # The first form of this asked once, ten seconds in, and took that second
  # answer for a hold that had not taken.
  while [ $((SECONDS - t0)) -lt "$HOLD_FILL_MAX" ]; do
    sleep 3
    x "a fork inside the box during the hold" docker exec "$CN" python3 -c "$FORK_PY"
    if has "fork=refused" || has "OCI runtime exec failed"; then held=$SECONDS; break; fi
  done
  if [ -z "$held" ]; then
    fail "the exhauster did not hold the box: a fork still worked, so the hold proves nothing"
    held=$((SECONDS - secs))
  else
    # For whoever reads a failure: the processes the engine counts in the box.
    x "the box's processes as the engine counts them, of a limit of $(docker inspect -f '{{.HostConfig.PidsLimit}}' "$CN" 2>/dev/null)" docker stats --no-stream --format '{{.PIDs}}' "$CN"
  fi
  while [ $((SECONDS - held)) -lt $((secs + 8)) ]; do sleep 2; done
  while [ "$n" -lt 40 ]; do
    age="$(docker exec "$GW" /usr/local/bin/gw-admin last_shim_seen 2>/dev/null | awk '{ print $3 }')"
    case "$age" in 0|1|2|3|4|5) break ;; esac
    sleep 2
    n=$((n + 1))
  done
  HOLD_HEARD="$age after $((SECONDS - held - secs - 5))s"
  case "$age" in 0|1|2|3|4|5) return 0 ;; esac
  return 1
}
HOLD_HEARD=""

c_E84() {
  local sup0 beats0 relay0 sup1 beats1 give0 give1 again0 again1 ends0 ends1 healed=1
  relay_ps
  sup0="$(relay_sup)"; beats0="$(relay_beats)"; relay0="$(relay_last_pid)"
  case "${sup0%% *}${beats0%% *}$relay0" in ''|*[!0-9]*) fail "could not find the relay's supervisor, heartbeat loop and listener"; return 0 ;; esac
  give0="$(relay_log_count 'fork: Resource temporarily unavailable')"
  # No traffic: the listener is idle and only the heartbeat loop needs a fork.
  if pid_hold 60 "no traffic"; then
    OUT="first heartbeat $HOLD_HEARD past the hold"
  else
    OUT="last heartbeat $HOLD_HEARD past the hold"
    fail "the gateway heard no heartbeat within 80 s of the pids coming free"
    healed=0
  fi
  give1="$(relay_log_count 'fork: Resource temporarily unavailable')"
  OUT="give-up lines in the relay log: ${give0:-?} before the hold, ${give1:-?} after"
  printf -- '--- %s\n' "$OUT" >> "$CASE_LOG"
  [ "${give1:-0}" -gt "${give0:-0}" ] 2>/dev/null || fail "no shell of the relay ran out of forks during the hold, so the hold proves nothing"
  relay_ps
  sup1="$(relay_sup)"; beats1="$(relay_beats)"
  want_eq "$(relay_beats_n)" 1 "heartbeat loops after the hold with no traffic"
  want_eq "${sup1%% *}" "${sup0%% *}" "the supervisor's pid after the hold with no traffic"
  if [ "$(relay_last_pid)" = "$relay0" ]; then
    want_eq "$beats1" "$beats0" "the heartbeat loop after the hold: the same shell, started again in place, watching the same relay"
  else
    remark "a heartbeat slipped into the first hold and the listener went with it"
    want_eq "${beats1##* }" "$(relay_last_pid)" "the relay the heartbeat loop watches after the hold"
  fi
  session_gets example.com "the session cannot reach a listed host after the hold with no traffic"
  # With traffic: the listener cannot fork for a connection and ends, and its
  # supervisor has to start another while forks still fail. Whether the
  # supervisor itself runs out of forks, and so starts itself again in place,
  # depends on who wins each pid that comes free. That count is recorded, not
  # required: the unit regression is what forces that path every time.
  relay_ps
  sup0="$(relay_sup)"; relay0="$(relay_last_pid)"
  again0="$(relay_log_count 'supervisor started again in place')"
  ends0="$(relay_log_count ' relay exited rc=')"
  x "start one connection a second into the relay" docker exec -d -u coder "$CN" python3 -c "$TRAFFIC_PY" "$((45 + HOLD_FILL_MAX + 30))" "$HOLD_MARK"
  if pid_hold 45 "with traffic"; then
    OUT="first heartbeat $HOLD_HEARD past the hold"
  else
    OUT="last heartbeat $HOLD_HEARD past the hold"
    fail "the gateway heard no heartbeat within 80 s of the pids coming free, with traffic"
    healed=0
  fi
  again1="$(relay_log_count 'supervisor started again in place')"
  ends1="$(relay_log_count ' relay exited rc=')"
  OUT="in the relay log, before and after the hold: listener ends ${ends0:-?} and ${ends1:-?}, supervisor restarts in place ${again0:-?} and ${again1:-?}"
  printf -- '--- %s\n' "$OUT" >> "$CASE_LOG"
  [ "${ends1:-0}" -gt "${ends0:-0}" ] 2>/dev/null || fail "the listener never ended for want of a fork during the hold with traffic, so the hold proves nothing"
  relay_ps
  sup1="$(relay_sup)"; beats1="$(relay_beats)"
  want_eq "${sup1%% *}" "${sup0%% *}" "the supervisor's pid after the hold with traffic"
  if [ "${again1:-0}" -gt "${again0:-0}" ] 2>/dev/null; then
    want_eq "${sup1##* }" "--again" "the supervisor's command line after it started itself again"
  fi
  [ "$(relay_last_pid)" != "$relay0" ] || fail "no new relay was started once the pids came free"
  want_eq "$(relay_beats_n)" 1 "heartbeat loops after the hold with traffic"
  want_eq "${beats1##* }" "$(relay_last_pid)" "the relay the heartbeat loop watches after the hold with traffic"
  xcl egress status
  want_has "Gateway healthy" "the gateway after the two holds"
  want_has "Shim listening" "status does not say the relay is listening after the two holds"
  session_gets example.com "the session cannot reach a listed host after the hold with traffic"
  want_denied "$DENIED" "the wall after the two holds"
  remark "$((ends1 - ends0)) listener ends, $((again1 - again0)) supervisor restarts in place"
  # A relay that stayed down fails this case. The cases after it get one back.
  if [ "$healed" = 0 ]; then xcl egress restart --shim; fi
}

# Not the flood of E48, which goes straight to the socket as box root: this is
# what a build gone wrong does, as the box user, through the relay, all at
# once. The relay takes 128 connections at a time and must not fall over.
c_E85() {
  local c0 c1 ends0 ends1 refused total
  ends0="$(relay_log_count ' relay exited rc=')"
  x "the gateway's counters before" docker exec "$GW" /usr/local/bin/gw-admin counts
  c0="${OUT##* }"
  xu "seq 400 | xargs -P 400 -I{} curl -s -o /dev/null -w '%{http_code}\\n' --max-time 30 -x http://127.0.0.1:3128 https://$DENIED/ | sort | uniq -c"
  refused="$(printf '%s\n' "$OUT" | awk '$2 == 403 || $2 == "000" { n += $1 } END { print n + 0 }')"
  total="$(printf '%s\n' "$OUT" | awk '{ n += $1 } END { print n + 0 }')"
  want_eq "$total" 400 "requests the storm made"
  [ "$refused" -ge 390 ] 2>/dev/null || fail "fewer than 390 of the $total requests were refused: $refused"
  if printf '%s\n' "$OUT" | awk '$2 == 200 { f = 1 } END { exit f ? 0 : 1 }'; then fail "a request for the unlisted host was answered during the storm"; fi
  x "the gateway's counters after" docker exec "$GW" /usr/local/bin/gw-admin counts
  c1="${OUT##* }"
  case "$c0$c1" in
    ''|*[!0-9]*) fail "the gateway's counters could not be read" ;;
    *) [ $((c1 - c0)) -ge 390 ] || fail "the gateway counted $((c1 - c0)) denials for the storm, fewer than 390" ;;
  esac
  ends1="$(relay_log_count ' relay exited rc=')"
  want_eq "${ends1:-?}" "${ends0:-?}" "relays that ended, counted in the relay log before and after the storm"
  want_eq "$(gw_health "$GW")" healthy "the gateway's health after the storm"
  session_gets example.com "the session cannot reach a listed host after the storm"
  remark "$refused of $total refused"
}

# open --always is the one verb that writes mode = open. It keeps every entry,
# reaches the running box at once and no allow turns it back. The way back is
# the editor, or the saved file and a reload, which is what runs here.
c_E86() {
  xcl egress open --always
  want_fail_rc "cleat egress open --always on a pipe with no --yes"
  want_has "--yes" "the refusal does not name --yes"
  cmp -s "$CFG" "$LOGS/base-config" || fail "a refused open --always changed the saved policy"
  want_denied "$DENIED" "a refused open --always moved the wall"
  xcl egress open --always --yes
  want_rc 0 "cleat egress open --always --yes"
  want_has "The global policy is open until you change it" "open --always does not say how long it lasts"
  want_has "Applied to $CN" "open --always does not say it reached the running box"
  grep -q '^mode = open$' "$CFG" || fail "the saved policy does not read mode = open"
  want_eq "$(diff "$LOGS/base-config" "$CFG" | grep -c '^[<>]')" 2 "lines of the saved policy that open --always changed, counted as old plus new"
  want_allowed "$DENIED" "an unlisted host under open for every box"
  session_gets "$DENIED" "a session cannot fetch from an unlisted host under open for every box"
  xp connect 140.82.112.3:443
  case "$(kv status)" in "HTTP/1.1 4"*) ;; *) fail "an IP literal was not refused under open for every box" ;; esac
  xp connect "$DENIED:80"
  case "$(kv status)" in *" 403 "*) ;; *) fail "port 80 was not refused under open for every box" ;; esac
  xcl egress log
  printf '%s\n' "$OUT" | grep -q "allowed.*$DENIED" || fail "cleat egress log does not record the unlisted host the box reached"
  xcl start
  want_has "Claude launched" "cleat start did not get as far as the session"
  want_has "open  ·  every TLS host allowed, every host logged" "the launch summary does not say the box is open"
  xcl egress status
  want_has "This is a log, not a boundary." "status does not say that open is a log and no boundary"
  xcl egress allow example.net
  want_rc 0 "cleat egress allow under open"
  grep -q '^mode = open$' "$CFG" || fail "an allow turned an open policy back to strict by itself"
  cp "$LOGS/base-config" "$CFG"
  xcl egress reload
  want_rc 0 "cleat egress reload"
  want_has "now enforces strict" "the reload does not say the gateway enforces strict again"
  want_denied "$DENIED" "the wall is not back after the saved policy said strict again"
  want_allowed example.com "a listed host after the saved policy said strict again"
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
    x "the agent note in the plain box" box_root_sh "$CNP" 'f=/home/coder/.claude/CLAUDE.md; echo "open_note=$(grep -c "There is no egress allowlist" $f)"; echo "note=$(grep -c "^# Network access" $f)"'
    want_kv open_note 1 "the plain box's CLAUDE.md does not carry the sentence about no egress allowlist"
    want_kv note 0 "the plain box's CLAUDE.md carries the network note of a caged box"
    x "what an uncaged session carries" cli_eval '_EG_CAGED=0; _egress_proxy_env_add; printf "%s\n" ${CLAUDE_ENV[@]+"${CLAUDE_ENV[@]}"}'
    want_not "DISABLE_TELEMETRY" "an uncaged session carries a caged setting"
    want_not "CLAUDE_CODE_DISABLE_ARTIFACT" "an uncaged session carries a caged setting"
    want_not "PROXY" "an uncaged session carries a proxy variable"
    case "$KIND" in desktop-*)
      x "host.docker.internal in the plain box" box_root_sh "$CNP" 'getent hosts host.docker.internal; echo "rc=$?"'
      want_has "rc=0" "host.docker.internal does not resolve in a box with no policy" ;;
    esac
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

# ── Case: what a box with no cage is told (round K of v1.7.0) ───────────────
# The section for Claude in the CLAUDE.md the box reads: no cage, the box's
# name, then with the docker capability its second mount and the engine,
# true of the box (the variable and the working directory). With the switch
# off in the global config a create composes no section and keeps the notes.
c_E87() {
  local keep_xdg="$XDG_CONFIG_HOME" probe
  probe='f=/home/coder/.claude/CLAUDE.md; echo "head=$(grep -c "^# ── Cleat session context ──$" $f)"; echo "named=$(grep -c "named main: a Linux Docker container on the" $f)"; echo "caged=$(grep -c "This box is caged" $f)"; echo "mount=$(grep -c "mounted at \$CLEAT_HOST_PROJECT" $f)"; echo "engine=$(grep -c "their Docker engine" $f)"; echo "notes=$(grep -c "^# ── Cleat box notes ──$" $f)"'
  export XDG_CONFIG_HOME="$SBX_HOME/.config-plain"
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  created container "$CNP" "(the uncaged box of the section case)"
  xcl_in "$PROJ_PLAIN" run
  want_rc 0 "cleat run with no policy"
  if is_up "$CNP"; then
    x "the section in the plain box" box_root_sh "$CNP" "$probe"
    want_kv head 1 "the plain box's CLAUDE.md has no section for Claude"
    want_kv named 1 "the section of the plain box does not name box main"
    want_kv caged 0 "the section of a box with no cage says it is caged"
    want_kv mount 0 "the section of a box with no docker capability names a second mount"
  else
    fail "the box is not running after cleat run with no policy"
  fi
  xcl_in "$PROJ_PLAIN" rm
  want_rc 0 "cleat rm of the plain box"
  xcl_in "$PROJ_PLAIN" --cap docker run
  want_rc 0 "cleat run with the docker capability and no policy"
  if is_up "$CNP"; then
    x "the section with the docker capability" box_root_sh "$CNP" "$probe"
    want_kv head 1 "the CLAUDE.md of a box with the docker capability has no section for Claude"
    want_kv mount 1 "the section of a box with the docker capability does not name its second mount"
    want_kv engine 1 "the section of a box with the docker capability does not name the Docker engine"
    x "what the box has of the sentence" docker exec -u coder "$CNP" sh -c 'echo "var=$CLEAT_HOST_PROJECT"; echo "dir=$(pwd)"'
    want_kv var "$(cd "$PROJ_PLAIN" && pwd -P)" "the variable the section names"
    want_kv dir "$(cd "$PROJ_PLAIN" && pwd -P)" "the working directory the section names"
  else
    fail "the box is not running after cleat run with the docker capability"
  fi
  xcl_in "$PROJ_PLAIN" rm
  want_rc 0 "cleat rm of the box with the docker capability"
  printf '[claude]\ncleat-section = off\n' > "$XDG_CONFIG_HOME/cleat/config"
  xcl_in "$PROJ_PLAIN" run
  want_rc 0 "cleat run with the section switched off"
  if is_up "$CNP"; then
    x "the plain box with the switch off" box_root_sh "$CNP" "$probe"
    want_kv head 0 "with the switch off the CLAUDE.md of a box still has the section"
    want_kv notes 1 "with the switch off the box notes are gone too"
  else
    fail "the box is not running after cleat run with the switch off"
  fi
  rm -f "$XDG_CONFIG_HOME/cleat/config"
  xcl_in "$PROJ_PLAIN" rm
  want_rc 0 "cleat rm of the plain box"
  exists "$CNP" && fail "the plain box is still there after cleat rm"
  export XDG_CONFIG_HOME="$keep_xdg"
}

# ── Case: refusals that create nothing ───────────────────────────────────────
# Its own config directory with a policy written by hand: no cleat command
# writes a policy here, so nothing is pushed into a running box.
c_E90() {
  local keep_xdg="$XDG_CONFIG_HOME" unv="$CLI_DIR/cleat-unvalidated"
  export XDG_CONFIG_HOME="$SBX_HOME/.config-refuse"
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\nallow = example.com\n' > "$XDG_CONFIG_HOME/cleat/config"
  xcl_in "$PROJ_REF" egress status
  want_has "No box yet" "status on a validated engine does not say the gateway comes with the next launch"
  want_not "not available" "status says egress control is not available on this engine"
  if variant_copy unvalidated '^_EGRESS_VALIDATED_ENGINES="' '_EGRESS_VALIDATED_ENGINES="engine-nowhere"'; then
    xclv "$unv" "$PROJ_REF" egress status
    want_has "Egress control is not available on" "status on an engine off the list does not say so"
    want_has "cleat egress off" "status on an engine off the list does not name the way on"
    xclv "$unv" "$PROJ_REF" run
    want_rc 1 "a caged launch on an engine off the validated list"
    if ! has "Egress control is not validated on this Docker engine yet" && ! has "Egress control is not available on this Docker engine"; then
      fail "the refusal does not say the engine is not validated"
    fi
    want_has "cleat egress off" "the refusal does not name cleat egress off"
    want_not "cleat egress open" "the refusal names open, which needs a cage too"
    exists "$CNR" && fail "a box was created on an engine off the validated list"
    exists "$GWR" && fail "a gateway was created on an engine off the validated list"
    if docker volume inspect "$VOLR" >/dev/null 2>&1; then fail "a socket volume was created on an engine off the validated list"; fi
  else
    fail "could not make a copy of the CLI with this engine off its validated list"
  fi
  # A config directory inside the project: a box could write its own policy.
  # Since round L of v1.7.0 a project folder that holds Cleat's config folder
  # is refused before any launch, with words of its own.
  export XDG_CONFIG_HOME="$PROJ_REF/.cfg"
  mkdir -p "$XDG_CONFIG_HOME/cleat"
  printf '[egress]\nmode = strict\nallow = example.com\n' > "$XDG_CONFIG_HOME/cleat/config"
  xcl_in "$PROJ_REF" run
  want_fail_rc "a caged launch whose config directory sits inside the project"
  want_has "Not starting a box here: the box would write Cleat's own config." "the refusal does not say the config directory is inside the project"
  exists "$CNR" && fail "a box was created although its policy sits where it could write it"
  exists "$GWR" && fail "a gateway was created although the launch was refused"
  rm -rf "$PROJ_REF/.cfg"
  export XDG_CONFIG_HOME="$keep_xdg"
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_FIXED=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" need="${NEEDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_UNREACHED=0; CASE_NOTES=""; OUT=""; RC=0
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
    if [ -n "$known" ] && [ "$CASE_UNREACHED" = 0 ]; then N_FIXED=$((N_FIXED + 1)); tail="was known gap $known and HOLDS now: drop its mark"; fi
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
