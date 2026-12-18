#!/usr/bin/env bash
# shellcheck disable=SC2317,SC2016,SC2015
# (SC2317: the cases are functions called by name, "c_$id", which shellcheck
# reads as code nobody reaches. SC2016: code handed to another shell sits in
# single quotes on purpose. SC2015: "test && test || die" is used only where
# the middle part is a test with no effect of its own.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/egress-owned.sh: the real-engine cases that no script may run on a
# daemon that holds somebody's boxes. It needs a Docker daemon of its own: a
# bottle (a disposable host with its own engine) or a throwaway CI runner.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/egress-owned.sh --assume-validated
#
# Why a daemon of its own. These cases
#   - turn the idle sweep on, which stops boxes and gateways across the daemon
#   - take the image name `cleat` itself, because the released CLI is run as it
#     was shipped and it knows no other name. It pulls the released image
#   - create a box with the hooks capability, which runs host commands
# egress-real.sh beside this file refuses all three by design.
#
# IT REFUSES TO RUN unless the file /etc/cleat-e2e-owned-engine exists, which
# says the engine was made for a test and holds nobody's work. A bottle
# (test/e2e/bottle.sh) has that file. A CI job on a throwaway runner creates
# it in a step. On top of that it stops before it creates anything on a daemon
# that holds one container it did not make.
#
# What a run takes from the network. The first run on a new engine fetches the
# tag archive of the last release from github.com (not when this tree is a
# checkout that has the tag, not with --released <dir>), the released image
# from ghcr.io (the released CLI pulls it itself), the gateway image from
# ghcr.io and the packages the build of this tree's image wants. All of it is
# kept between runs: the released tree under the sandbox root for as long as
# its bytes are the pinned ones, the images under tags of their own. A later
# run asks github.com and ghcr.io nothing. Every run asks example.com and
# example.org from inside its boxes, because what a box reaches is what these
# cases are about.
#
# Written for bash 3.2 and BSD coreutils like its sibling: no associative
# arrays, no mapfile, no sed -i, no GNU-only flags, no timeout(1). The terminal
# cases need python3 (test/e2e/lib/ptyask.py, standard library only).
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

E2E_HASH_LABEL="sh.cleat.e2e-docker-hash"
E2E_ROOT_MARK=".cleat-e2e-owned-root"
E2E_CAND_TAG="cleat-e2e-owned:candidate"
E2E_CMD_BOUND="${CLEAT_E2E_CMD_BOUND:-180}"
E2E_PTY_DEADLINE="${CLEAT_E2E_PTY_DEADLINE:-150}"
# The release the upgrade cases are about: the last one that knows no egress
# control. Its bin/cleat is run as it shipped, so its bytes are pinned here.
E2E_REL_TAG="v1.5.4"
E2E_REL_SHA="8aa11b3742bd3fca75ea2f03eea669fe86a12dbc7e5be24bd6429d3efa9a1bf0"
E2E_REL_URL="https://github.com/cleatdev/cleat/archive/refs/tags"

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
PTYASK="$SELF_DIR/lib/ptyask.py"
REAL_HOME="${HOME:-}"
OWNED_MARK="/etc/cleat-e2e-owned-engine"

# ── The cases ────────────────────────────────────────────────────────────────
# id | needs | known gap | what it proves
#   needs: none  the case makes what it needs
#          old   the box the released CLI made from the released image, stopped,
#                with a strict policy saved after it
#          duo   two caged boxes of this tree, both running
# The table sits in single quotes, so no title may hold an apostrophe.
CASES='
O01|none||the released CLI makes its box from the released image, the new CLI launches it off a terminal with one line and no question while no policy is saved
O02|none||a policy saved while the released box runs says it keeps its network, off a terminal it is refused and kept
O03|old||over the released image one question carries the refresh and the recreate, a no keeps the box
O04|old||with a host path gone and the released image a no keeps the box and the refusal names cleat rebuild
O05|old||a yes before the new image is published refreshes, still refuses and keeps the box
O06|old||over the image of this tree the plain question is asked once and a no keeps the box
O07|old||a yes over the image of this tree recreates the released box caged, with one gateway
O08|none||the released CLI on a caged box: it lists the gateway as a box, recreates uncaged, the gateway stays until cleat rm
O09|duo||sweep: the gateway of a stopped box is stopped, the gateway of the box being launched is left running
O10|duo||sweep: a gateway whose box is gone is removed with its volume and its rendered policy
O11|duo||sweep: a detached caged box is left alone inside the grace and stopped with its gateway after it
O12|duo||sweep: a gateway inside the create window of another terminal is left alone and that create ends caged
O13|duo||sweep: a create that died leaves a gateway that goes once the window is over
O14|none||the hooks escape over a caged box: one recreate question, the claim is void on every surface, a launch without both refuses
O15|none||record: what the engine reports as the source of a bind made through a symlink
O16|duo||sweep: a box with Claude Code working in it is left alone however old its stamp, also after its cleat was killed
O17|duo||sweep: the box being launched is not stopped by its own launch, idle past the grace as it is
O18|duo||sweep: a create held before its gateway exists keeps its labelled socket volume and ends caged
O19|none||a box of the released image is asked once on a terminal, a yes puts the image of this tree under it, its setup runs again and the Claude home of the host stays
O20|none||a caged box made from an image one spec older is asked once on a terminal and a yes brings it back caged with one healthy gateway
'

usage() {
  cat <<'EOF'
test/e2e/egress-owned.sh: the egress cases that need a Docker daemon of their own.

  ./test/e2e/egress-owned.sh [options]

It refuses to run where /etc/cleat-e2e-owned-engine is missing. It also stops
before it creates anything on a daemon that holds a container it did not make.

  --list               print the case ids and what each proves
  --only <ids>         run a subset (comma or space separated)
  --keep               leave everything up afterwards
  --teardown           remove whatever an earlier run left, then stop
  --cleat <path>       the bin/cleat to test (default: this tree's). Its docker/
                       directory is taken from beside its bin/
  --released <dir>     a tree of the last release before egress control (a
                       git archive of its tag). Default: git archive when this
                       tree is a git checkout that has the tag, else the tag's
                       archive is downloaded from GitHub. Either way bin/cleat
                       must be the pinned bytes of that release
  --released-tag <tag> another release to run as the old one (default v1.5.4).
                       No bytes are pinned for it
  --assume-validated   on an engine the shipped CLI does not list as validated:
                       add it to the copy's _EGRESS_VALIDATED_ENGINES
  --rmi                also remove the images this script keeps between runs
  --help

Environment:
  CLEAT_E2E_OWNED_ROOT    sandbox root, default ~/.cleat-e2e-owned
  CLEAT_E2E_RELEASED      same as --released
EOF
}

# ── Small tools (the vocabulary of egress-real.sh) ───────────────────────────
say()  { printf '%s\n' "$*"; }
note() { printf '  %s\n' "$*"; }
die()  { printf '\negress-owned: %s\n' "$*" >&2; exit 2; }

E2E_ESC="$(printf '\033')"
strip_ansi() { LC_ALL=C sed "s/${E2E_ESC}\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

# The watchdog goes in steps of a second and looks each time whether the
# command and the run itself are still there. One that slept the whole bound
# outlived a run stopped with Ctrl-C by minutes (it starts with SIGINT
# ignored) and then signalled whatever process had the command's pid by then.
bounded() {                              # <secs> <command...>
  local secs="$1" pid wd rc
  shift
  "$@" &
  pid=$!
  (
    sp=""
    trap 'kill "$sp" 2>/dev/null; exit 0' TERM
    n=0
    while [ "$n" -lt "$secs" ]; do
      kill -0 "$pid" 2>/dev/null || exit 0
      kill -0 "$$" 2>/dev/null || exit 0
      sleep 1 &
      sp=$!
      wait "$sp"
      n=$((n + 1))
    done
    kill -0 "$pid" 2>/dev/null || exit 0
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
OPT_LIST=0 OPT_KEEP=0 OPT_TEARDOWN=0 OPT_RMI=0 OPT_ONLY=""
OPT_ASSUME="${CLEAT_E2E_ASSUME_VALIDATED:-0}"
CLEAT_SRC="${CLEAT_E2E_CLEAT:-$REPO/bin/cleat}"
REL_SRC="${CLEAT_E2E_RELEASED:-}"
REL_TAG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --keep) OPT_KEEP=1 ;;
    --teardown) OPT_TEARDOWN=1 ;;
    --rmi) OPT_RMI=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; CLEAT_SRC="$2"; shift ;;
    --released) [ $# -ge 2 ] || die "--released needs a directory"; REL_SRC="$2"; shift ;;
    --released-tag) [ $# -ge 2 ] || die "--released-tag needs a tag"; REL_TAG="$2"; shift ;;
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
  This script stops boxes and gateways across the daemon and takes the image name cleat.
  It runs only on a Docker engine made for a test: a bottle (test/e2e/bottle.sh) or a
  throwaway CI runner whose job creates that file."
[ -f "$CLEAT_SRC" ] || die "no CLI at $CLEAT_SRC"
CAND_TREE="$(cd "$(dirname "$CLEAT_SRC")/.." && pwd)"
[ -f "$CAND_TREE/docker/Dockerfile" ] || die "no docker/Dockerfile beside $CLEAT_SRC"
[ -f "$PTYASK" ] || die "the terminal helper is missing: $PTYASK"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
command -v python3 >/dev/null 2>&1 || die "python3 is not on PATH (the terminal cases need it)"
[ -n "$REAL_HOME" ] || die "HOME is not set"

ROOT="${CLEAT_E2E_OWNED_ROOT:-$REAL_HOME/.cleat-e2e-owned}"
case "$ROOT" in /*) ;; *) die "CLEAT_E2E_OWNED_ROOT must be an absolute path: $ROOT" ;; esac
case "$ROOT" in *[!A-Za-z0-9/._-]*) die "CLEAT_E2E_OWNED_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;; esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_OWNED_ROOT must be a directory of its own, not $ROOT" ;;
esac
if [ -e "$ROOT" ]; then
  [ -d "$ROOT" ] && [ ! -L "$ROOT" ] || die "CLEAT_E2E_OWNED_ROOT is not a plain directory: $ROOT"
  if [ ! -f "$ROOT/$E2E_ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "CLEAT_E2E_OWNED_ROOT exists, is not empty and was not made by this script: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$E2E_ROOT_MARK" || die "cannot write in $ROOT"

if [ -z "${DOCKER_HOST:-}" ]; then
  _ep="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
  case "$_ep" in unix://*) export DOCKER_HOST="$_ep" ;; esac
fi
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
P_OLD="$SBX/proj/e2eold"
P_SWA="$SBX/proj/e2eswa"
P_SWB="$SBX/proj/e2eswb"
P_SWC="$SBX/proj/e2eswc"
P_HOOK="$SBX/proj/e2ehook"
CAND_DIR="$ROOT/cli"
CLEAT_COPY="$CAND_DIR/bin/cleat"
CLEAT_SRCABLE="$CAND_DIR/bin/cleat-source.sh"
REL_DIR="$ROOT/released"
REL_COPY="$REL_DIR/bin/cleat"
OWN_IMAGES="$ROOT/own-images"
LOGS="$ROOT/logs/$RUN_ID"
mkdir -p "$LOGS" "$CAND_DIR" || die "cannot create the log and cli directories under $ROOT"
touch "$OWN_IMAGES"

SETUP_DONE=0
TORN_DOWN=1
BG_PIDS=""
C_OLD="" C_SWA="" C_SWB="" C_SWC="" C_HOOK=""
H_OLD="" H_SWA="" H_SWB="" H_SWC="" H_HOOK=""
SEE_NAME="cleat-e2e-see-$$"

# ── The copies of the two CLIs ───────────────────────────────────────────────
patch_one_line() {                       # <file> <the whole old line> <the whole new line>
  local f="$1" n
  n="$(E2E_OLD="$2" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$f")"
  [ "$n" = 1 ] || die "the copy's edit expects exactly one line reading: $2 (found $n)"
  E2E_OLD="$2" E2E_NEW="$3" awk '$0 == ENVIRON["E2E_OLD"] { print ENVIRON["E2E_NEW"]; next } { print }' "$f" > "$f.new" \
    || die "could not rewrite $f"
  n="$(diff "$f" "$f.new" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the edit of '$2' changed $((n / 2)) lines, not one"
  cat "$f.new" > "$f" && rm -f "$f.new" || die "could not replace $f"
}

make_srcable() {
  local n
  sed 's/^set -euo pipefail$/#/' "$CLEAT_COPY" > "$CLEAT_SRCABLE" || die "cannot write $CLEAT_SRCABLE"
  n="$(diff "$CLEAT_COPY" "$CLEAT_SRCABLE" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the CLI under test has no single 'set -euo pipefail' line"
}

CLI_EVAL_DIR=""
cli_eval() {                             # <code> [args...]
  local code="$1" dir="${CLI_EVAL_DIR:-$ROOT}"
  shift
  [ -d "$dir" ] || dir="$ROOT"
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$dir" && bash -c 'src="$1"; code="$2"; shift 2; source "$src"; eval "$code"' _ "$CLEAT_SRCABLE" "$code" "$@" ) </dev/null
}

# The CLI under test, with its docker/ beside it so cleat rebuild builds this
# tree. The image name is NOT changed: on a daemon of its own the copy uses the
# name the product uses. One line may change. It changes only with
# --assume-validated.
make_copy() {
  local old kind
  rm -rf "${CAND_DIR:?}/bin" "${CAND_DIR:?}/docker"
  mkdir -p "$CAND_DIR/bin" || die "cannot create $CAND_DIR/bin"
  cp "$CLEAT_SRC" "$CLEAT_COPY" || die "cannot copy $CLEAT_SRC"
  chmod 0755 "$CLEAT_COPY"
  cp -R "$CAND_TREE/docker" "$CAND_DIR/docker" || die "cannot copy $CAND_TREE/docker"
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
  IMAGE_NAME="$(cli_eval 'printf "%s" "$IMAGE_NAME"')"
  [ "$IMAGE_NAME" = cleat ] || die "the CLI under test names its image '$IMAGE_NAME'. This script expects the shipped name"
  GWIMG="$(cli_eval 'printf "%s" "$_GATEWAY_IMAGE"')"
  ENFORCING="$(cli_eval 'printf "%s" "$_EGRESS_ENFORCING"')"
}

# The released CLI, byte for byte. Nothing in it is edited. It comes from the
# directory given, from git archive when this tree is a checkout that has the
# tag, or from the tag's archive on GitHub (a tree copied into a bottle has no
# .git). For the default tag the bytes of bin/cleat must be the pinned ones.
# REL_OK stays 0 with the reason in REL_WHY when it cannot be had. Every
# case that needs it then fails with that reason.
REL_OK=0 REL_WHY="" REL_VERSION="" REL_SPEC="" REL_IMAGE="" REL_FROM=""
released_fetch() {                       # <tag>: the tag's tree into $REL_DIR
  local tag="$1" dl="$ROOT/released-dl" top f
  if git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 \
     && git -C "$REPO" rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
    mkdir -p "$REL_DIR" || { REL_WHY="cannot create $REL_DIR"; return 1; }
    if git -C "$REPO" archive "$tag" bin docker 2>/dev/null | tar -xf - -C "$REL_DIR" 2>/dev/null; then
      REL_FROM="git archive $tag"; return 0
    fi
    rm -rf "$REL_DIR"
  fi
  command -v curl >/dev/null 2>&1 || { REL_WHY="this tree has no tag $tag and curl is not on PATH to download it"; return 1; }
  rm -rf "$dl"
  mkdir -p "$dl" || { REL_WHY="cannot create $dl"; return 1; }
  if ! bounded 120 curl -fsSL --max-time 100 -o "$dl/r.tgz" "$E2E_REL_URL/$tag.tar.gz" 2>"$LOGS/released-download.err"; then
    REL_WHY="this tree has no tag $tag and its archive could not be downloaded from $E2E_REL_URL/$tag.tar.gz"; rm -rf "$dl"; return 1
  fi
  if ! tar -xzf "$dl/r.tgz" -C "$dl" 2>>"$LOGS/released-download.err"; then
    REL_WHY="the downloaded archive of $tag could not be unpacked"; rm -rf "$dl"; return 1
  fi
  top=""
  for f in "$dl"/*/bin/cleat; do
    if [ -f "$f" ]; then top="${f%/bin/cleat}"; break; fi
  done
  if [ -z "$top" ] || [ ! -f "$top/docker/Dockerfile" ]; then
    REL_WHY="the downloaded archive of $tag holds no bin/cleat and docker/Dockerfile"; rm -rf "$dl"; return 1
  fi
  mkdir -p "$REL_DIR/bin" && cp "$top/bin/cleat" "$REL_COPY" && cp -R "$top/docker" "$REL_DIR/docker" \
    || { REL_WHY="cannot copy the downloaded release into $REL_DIR"; rm -rf "$dl"; return 1; }
  rm -rf "$dl"
  REL_FROM="downloaded from $E2E_REL_URL/$tag.tar.gz"
  return 0
}
make_released() {
  local src="$REL_SRC" tag="${REL_TAG:-$E2E_REL_TAG}" sum
  # A copy an earlier run fetched is kept when its bytes are the pinned ones.
  if [ -z "$src" ] && [ "$tag" = "$E2E_REL_TAG" ] && [ -f "$REL_COPY" ] && [ -f "$REL_DIR/docker/Dockerfile" ] \
     && [ "$(hash_stdin < "$REL_COPY")" = "$E2E_REL_SHA" ]; then
    REL_FROM="kept from an earlier run"
  else
    rm -rf "$REL_DIR"
    if [ -n "$src" ]; then
      [ -f "$src/bin/cleat" ] && [ -f "$src/docker/Dockerfile" ] || { REL_WHY="$src holds no bin/cleat and docker/Dockerfile"; return 0; }
      mkdir -p "$REL_DIR/bin" || { REL_WHY="cannot create $REL_DIR"; return 0; }
      cp "$src/bin/cleat" "$REL_COPY" && cp -R "$src/docker" "$REL_DIR/docker" || { REL_WHY="cannot copy $src"; return 0; }
      REL_FROM="copied from $src"
    else
      released_fetch "$tag" || return 0
    fi
  fi
  chmod 0755 "$REL_COPY" 2>/dev/null
  if [ "$tag" = "$E2E_REL_TAG" ]; then
    sum="$(hash_stdin < "$REL_COPY")"
    if [ "$sum" != "$E2E_REL_SHA" ]; then
      REL_WHY="bin/cleat ($REL_FROM) is not the bytes of $tag: sha256 $sum"; rm -rf "$REL_DIR"; return 0
    fi
    REL_FROM="$REL_FROM, the pinned bytes of $tag"
  else
    REL_FROM="$REL_FROM, tag $tag, bytes not pinned"
  fi
  REL_VERSION="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$REL_COPY" | head -n 1)"
  REL_SPEC="$(sed -n 's/^_IMAGE_SPEC_VERSION=\([0-9][0-9]*\).*$/\1/p' "$REL_COPY" | head -n 1)"
  [ -n "$REL_VERSION" ] && [ -n "$REL_SPEC" ] || { REL_WHY="could not read VERSION and _IMAGE_SPEC_VERSION from the released CLI"; return 0; }
  if [ "$(grep -c '^IMAGE_NAME="cleat"$' "$REL_COPY")" != 1 ]; then REL_WHY="the released CLI does not name its image cleat"; return 0; fi
  REL_IMAGE="ghcr.io/cleatdev/cleat:v$REL_VERSION"
  REL_OK=1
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
  for v in $(env | sed -n 's/^\(CLEAT_[A-Za-z0-9_]*\)=.*/\1/p'); do
    case "$v" in CLEAT_E2E_*) ;; *) unset "$v" ;; esac
  done
  export HOME="$SBX_HOME"
  export TMPDIR="$SBX_TMP"
  export XDG_CONFIG_HOME="$SBX_HOME/.config"
  # The sweep is off for every command but the launches of the sweep cases,
  # which switch it on for that one command (sweep_raw).
  export CLEAT_NO_IDLE_SWEEP=1 CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1
  export CLEAT_NO_AUTOSTART=1 CLEAT_NO_INSTALL_CHECK=1 CLEAT_NO_DOCKER_GATE=1 CLEAT_NO_DISK_GATE=1
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  export TERM=xterm-256color
  unset COLORTERM XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME
  export PATH="$SBX_BIN:$PATH"
  CFG_DIR="$XDG_CONFIG_HOME/cleat"
  CFG="$CFG_DIR/config"
  RUN_DIR="$CFG_DIR/run"
}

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
  # Ends the Claude Code process of a box from the engine's side, as soon as
  # there is one. A session then ends the way it does when Claude exits.
  cat > "$SBX_BIN/e2e-end-session" <<'EOF'
#!/bin/sh
box="$1"; i=0
while [ "$i" -lt 160 ]; do
  [ "$(docker inspect -f '{{.State.Running}}' "$box" 2>/dev/null)" = true ] || exit 1
  if docker exec -u 0 "$box" sh -c 'k=1; for d in /proc/[0-9]*; do a="$(tr "\000" " " < "$d/cmdline" 2>/dev/null | cut -d" " -f1)"; case "$a" in claude|*/claude|*/claude/versions/*) kill -TERM "${d#/proc/}" 2>/dev/null && k=0 ;; esac; done; exit "$k"' 2>/dev/null; then
    exit 0
  fi
  i=$((i + 1)); sleep 0.5
done
exit 1
EOF
  chmod 0755 "$SBX_BIN/e2e-end-session"
  # Returns once the Claude Code process of a box is there: the session is
  # open, so everything a launch does before it has been done.
  cat > "$SBX_BIN/e2e-wait-session" <<'EOF'
#!/bin/sh
box="$1"; i=0
while [ "$i" -lt 160 ]; do
  [ "$(docker inspect -f '{{.State.Running}}' "$box" 2>/dev/null)" = true ] || exit 1
  if docker exec -u 0 "$box" sh -c 'for d in /proc/[0-9]*; do a="$(tr "\000" " " < "$d/cmdline" 2>/dev/null | cut -d" " -f1)"; case "$a" in claude|*/claude|*/claude/versions/*) exit 0 ;; esac; done; exit 1' 2>/dev/null; then
    exit 0
  fi
  i=$((i + 1)); sleep 0.5
done
exit 1
EOF
  chmod 0755 "$SBX_BIN/e2e-wait-session"
  # Reads once whether a Claude Code process runs in a box: 0 one does, 1 none
  # does, 2 the box could not be asked.
  cat > "$SBX_BIN/e2e-has-session" <<'EOF'
#!/bin/sh
box="$1"
[ "$(docker inspect -f '{{.State.Running}}' "$box" 2>/dev/null)" = true ] || exit 2
docker exec -u 0 "$box" sh -c 'for d in /proc/[0-9]*; do a="$(tr "\000" " " < "$d/cmdline" 2>/dev/null | cut -d" " -f1)"; case "$a" in claude|*/claude|*/claude/versions/*) exit 0 ;; esac; done; exit 1' 2>/dev/null
rc=$?
[ "$rc" = 0 ] || [ "$rc" = 1 ] || exit 2
exit "$rc"
EOF
  chmod 0755 "$SBX_BIN/e2e-has-session"
  # Has the box append one hook event to its spool, again until the host hook
  # has written its file (the bridge skips what was there before it began to
  # read), then ends the session.
  cat > "$SBX_BIN/e2e-hook-event" <<'EOF'
#!/bin/sh
box="$1"; mark="$2"; file="$3"; n=0
while [ ! -s "$file" ] && [ "$n" -lt 10 ]; do
  docker exec -u coder "$box" sh -c 'printf "%s\n" "$1" >> /var/log/cleat/events.jsonl' _ \
    "{\"hook_event_name\":\"Stop\",\"session_id\":\"e2e\",\"cwd\":\"/workspace\",\"e2e_marker\":\"$mark\"}" 2>/dev/null
  i=0
  while [ ! -s "$file" ] && [ "$i" -lt 6 ]; do i=$((i + 1)); sleep 0.5; done
  n=$((n + 1))
done
exec e2e-end-session "$box"
EOF
  chmod 0755 "$SBX_BIN/e2e-hook-event"
  # Sets a path's modification time to so many seconds ago.
  cat > "$SBX_BIN/e2e-age" <<'EOF'
#!/bin/sh
exec python3 -c 'import os,sys,time; t=time.time()-int(sys.argv[2]); os.utime(sys.argv[1], (t, t))' "$1" "$2"
EOF
  chmod 0755 "$SBX_BIN/e2e-age"
  # Waits until a file is there, for so many seconds at most.
  cat > "$SBX_BIN/e2e-hold" <<'EOF'
#!/bin/sh
i=0
while [ ! -e "$1" ] && [ "$i" -lt "$(( $2 * 2 ))" ]; do i=$((i + 1)); sleep 0.5; done
exit 0
EOF
  chmod 0755 "$SBX_BIN/e2e-hold"
}

# ── The guard: this daemon holds nothing that is not this run's ──────────────
# The reason this script exists is that its cases reach across the daemon. So
# the rule is the reverse of its sibling's: not "no caged box of yours runs"
# but "no container at all that this run did not make". Checked before the
# first object is made and again before every cleat command.
ours() {                                 # <container name>
  local n="$1" b
  for b in "$C_OLD" "$C_SWA" "$C_SWB" "$C_SWC" "$C_HOOK"; do [ -n "$b" ] && [ "$n" = "$b" ] && return 0; done
  for b in "$H_OLD" "$H_SWA" "$H_SWB" "$H_SWC" "$H_HOOK"; do [ -n "$b" ] && [ "$n" = "cleat-gw-$b" ] && return 0; done
  case "$n" in "$SEE_NAME"|cleat-e2e-src-*) return 0 ;; esac
  return 1
}
foreign_objects() {
  local list n lbl
  FOREIGN=""
  list="$(docker ps -a --format '{{.Names}}' 2>/dev/null)" || return 2
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    ours "$n" || FOREIGN="$FOREIGN container:$n"
  done <<EOF
$list
EOF
  list="$(docker volume ls --filter label=sh.cleat.role --format '{{.Name}}' 2>/dev/null)" || return 2
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    case " cleat-gw-$H_OLD-sock cleat-gw-$H_SWA-sock cleat-gw-$H_SWB-sock cleat-gw-$H_SWC-sock cleat-gw-$H_HOOK-sock " in
      *" $n "*) ;; *) FOREIGN="$FOREIGN volume:$n" ;;
    esac
  done <<EOF
$list
EOF
  [ -z "$FOREIGN" ]
}
image_id() { docker image inspect "$1" --format '{{.Id}}' 2>/dev/null || true; }
# The image named cleat is this run's to replace only when it is absent or one
# this script put there.
image_name_free() {
  local id
  id="$(image_id cleat:latest)"
  [ -z "$id" ] && return 0
  grep -qx "$id" "$OWN_IMAGES" 2>/dev/null
}
guard() {
  local rc=0
  [ "$HOME" = "$SBX_HOME" ] || die "guard: HOME is $HOME, not the sandbox. No cleat command runs outside it."
  case "$XDG_CONFIG_HOME" in "$SBX"/*) ;; *) die "guard: XDG_CONFIG_HOME left the sandbox: $XDG_CONFIG_HOME" ;; esac
  case "$TMPDIR" in "$SBX"/*) ;; *) die "guard: TMPDIR left the sandbox: $TMPDIR" ;; esac
  foreign_objects || rc=$?
  if [ "$rc" = 2 ]; then die "guard: docker did not answer the container listing"; fi
  if [ "$rc" != 0 ]; then
    die "guard: this daemon holds what this run did not make:$FOREIGN. Somebody else is using it, so nothing more runs."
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

x() {
  local label="$1"
  shift
  OUT="$(bounded "$E2E_CMD_BOUND" "$@" 2>&1)"
  RC=$?
  OUT="$(printf '%s' "$OUT" | strip_ansi)"
  { printf -- '--- %s (rc=%s)\n' "$label" "$RC"; printf '%s\n' "$OUT"; } >> "$CASE_LOG"
}

cl_any() {                               # <cli> <dir> <cleat args...>
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( c="$1"; cd "$2" && shift 2 && exec "$c" "$@" ) </dev/null
}
# xcl: the CLI under test off a terminal. xrel: the released CLI off a terminal.
xcl()  { local d="$1"; shift; guard; x "cleat $* (in ${d##*/})" cl_any "$CLEAT_COPY" "$d" "$@"; }
xrel() { local d="$1"; shift; guard; x "released cleat $* (in ${d##*/})" cl_any "$REL_COPY" "$d" "$@"; }
xeval() { local label="$1"; shift; guard; x "$label" cli_eval "$@"; }

# On a terminal. The options before -- go to ptyask.py: --answer, --run,
# --hangup, --stdin-null, --keep-open. Its transcript is OUT. NUL bytes a live session
# writes are dropped, which a shell variable cannot hold.
pty_any() {                              # <cli> <dir> <ptyask options...> -- <cleat args...>
  local c="$1" d="$2" rc tmp
  local opts=()
  shift 2
  while [ $# -gt 0 ] && [ "$1" != -- ]; do opts+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  # A name of its own for each call: one case holds a session open in the
  # background while other launches run.
  tmp="$SBX_TMP/pty.$$.$RANDOM$RANDOM.out"
  python3 "$PTYASK" --cwd "$d" --deadline "$E2E_PTY_DEADLINE" ${opts[@]+"${opts[@]}"} -- "$c" "$@" > "$tmp" 2>&1
  rc=$?
  LC_ALL=C tr -d '\000' < "$tmp"
  rm -f "$tmp"
  return "$rc"
}
xpty()    { local d="$1"; shift; guard; x "cleat on a terminal: $* (in ${d##*/})" pty_any "$CLEAT_COPY" "$d" "$@"; }
# The released CLI counts its own news in the same state file, which the CLI
# under test reads as other news: it is counted as seen again after each one.
xptyrel() {
  local d="$1"
  shift
  guard
  x "released cleat on a terminal: $* (in ${d##*/})" pty_any "$REL_COPY" "$d" "$@"
  seed_news_seen "$CLEAT_SRC" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"
}

# A launch with the idle sweep ON and a one minute grace, on a terminal whose
# input is closed: the sweep is terminal-gated on the output side alone, every
# question would read end of file and no session opens. The one place the
# sweep's switch is taken off.
sweep_raw() {                            # <dir> <cleat args...>
  local d="$1"
  shift
  ( unset CLEAT_NO_IDLE_SWEEP; export CLEAT_IDLE_GRACE_MINS=1; pty_any "$CLEAT_COPY" "$d" --stdin-null -- "$@" )
}
xsweep() { local d="$1"; shift; guard; x "cleat $* on a terminal with the idle sweep on (in ${d##*/})" sweep_raw "$d" "$@"; }

SESSION_ENV=()
box_root_sh() { docker exec -u 0 "$1" bash -c "$2"; }
box_user_sh() { docker exec -w /workspace ${SESSION_ENV[@]+"${SESSION_ENV[@]}"} "$1" runuser -u coder -- bash -c "$2"; }

kv() {
  printf '%s\n' "$OUT" | E2E_K="$1=" awk 'index($0, ENVIRON["E2E_K"]) == 1 { print substr($0, length(ENVIRON["E2E_K"]) + 1); exit }'
}
fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  {
    printf '      - %s\n' "$1"
    printf '%s\n' "$OUT" | grep -v '^$' | tail -n 14 | cut -c1-200 | sed 's/^/          | /'
  } >> "$LOGS/$CASE_ID.fail"
}
gap() { CASE_GAP=$((CASE_GAP + 1)); printf '      - %s\n' "$1" >> "$LOGS/$CASE_ID.gap"; }
remark() { CASE_NOTES="$CASE_NOTES${CASE_NOTES:+, }$1"; }

has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }
want_has() { has "$1" || fail "${2:-expected to read: $1}"; }
want_not() { if has "$1"; then fail "${2:-did not expect to read: $1}"; fi; }
want_rc() { [ "$RC" = "$1" ] || fail "${2:-expected exit status $1}, got $RC"; }
want_eq() { [ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"; }
# One whole line of the output reads exactly this, leading and trailing blanks
# aside. For a row whose longer form means something else.
has_line() {
  printf '%s\n' "$OUT" | E2E_L="$1" LC_ALL=C awk '{ l = $0; sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l) } l == ENVIRON["E2E_L"] { f = 1 } END { exit f ? 0 : 1 }'
}
want_line() { has_line "$1" || fail "${2:-expected a line reading: $1}"; }
# Text A is printed before text B.
want_order() {                           # <a> <b> <what>
  local rest
  has "$1" || { fail "$3: never read '$1'"; return 0; }
  rest="${OUT#*"$1"}"
  case "$rest" in *"$2"*) ;; *) fail "$3" ;; esac
}
# How many questions a transcript holds. Every question cleat asks on a launch
# ends in [Y/n] or [y/N]. The helper's own event lines quote the question it
# answered, so they are not counted.
questions() { printf '%s\n' "$OUT" | grep -v '^\[ptyask\] ' | grep -c -E '\[(Y/n|y/N)\]' || true; }
want_questions() { local n; n="$(questions)"; [ "$n" = "$1" ] || fail "${2:-questions asked}: expected $1, counted $n"; }

exists() { docker inspect -f '{{.Id}}' "$1" >/dev/null 2>&1; }
is_up() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = true ]; }
state_of() { docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null || printf 'absent'; }
gw_health() { docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null || true; }
started_at() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null || true; }
box_shape() { docker inspect -f '{{.State.Status}} {{.HostConfig.NetworkMode}} [{{index .Config.Labels "sh.cleat.egress-hash"}}]' "$1" 2>/dev/null || printf 'absent'; }
box_image() { docker inspect -f '{{.Image}}' "$1" 2>/dev/null || true; }
vol_exists() { docker volume inspect "$1" >/dev/null 2>&1; }
# Sets a path's modification time to so many seconds ago.
age_path() { "$SBX_BIN/e2e-age" "$1" "$2"; }
wait_for() {                             # <secs> <command...>
  local n=0 lim=$(( $1 * 5 ))
  shift
  while [ "$n" -lt "$lim" ]; do
    "$@" && return 0
    n=$((n + 1)); sleep 0.2
  done
  return 1
}

# ── The saved policy ─────────────────────────────────────────────────────────
has_policy() { [ -f "$CFG" ] && grep -q '^\[egress\]' "$CFG"; }
policy_drop() {
  [ -f "$CFG" ] || return 0
  awk '/^\[/{s=($0=="[egress]")} !s' "$CFG" > "$CFG.e2e" && cat "$CFG.e2e" > "$CFG" && rm -f "$CFG.e2e"
}
# Strict, with example.com: written through the product's own verb.
policy_on() {                            # <dir>
  has_policy && return 0
  xcl "$1" egress allow example.com
  [ "$RC" = 0 ] && has_policy
}

# ── Images ───────────────────────────────────────────────────────────────────
# Two images take turns under the name cleat. One is the released one, as the
# released CLI pulled it. The other is this tree's, built here once and kept
# between runs as cleat-e2e-owned:candidate. Never as a tag of the repository
# cleat itself: the CLI reads any tag of that repository as its image being
# there (image_exists), says Image ready (cached) and then fails at docker run
# for want of cleat:latest.
own_image() { [ -n "$1" ] && ! grep -qx "$1" "$OWN_IMAGES" 2>/dev/null && printf '%s\n' "$1" >> "$OWN_IMAGES"; return 0; }
ensure_candidate_image() {
  local want have
  want="$(docker_dir_hash "$CAND_DIR")"
  [ -n "$want" ] || die "could not hash $CAND_DIR/docker"
  have="$(docker image inspect "$E2E_CAND_TAG" --format "{{index .Config.Labels \"$E2E_HASH_LABEL\"}}|{{index .Config.Labels \"sh.cleat.image-spec\"}}|{{index .Config.Labels \"sh.cleat.version\"}}" 2>/dev/null || true)"
  if [ "$have" = "$want|$CLI_SPEC|$CLI_VERSION" ]; then
    IMAGE_NOTE="cached, built from this docker/ ($want)"
  else
    say "Building $E2E_CAND_TAG from $CAND_DIR/docker (log: $LOGS/image-build.log)"
    if ! HOME="$REAL_HOME" docker build -f "$CAND_DIR/docker/Dockerfile" -t "$E2E_CAND_TAG" \
         --label "sh.cleat.version=$CLI_VERSION" --label "sh.cleat.image-spec=$CLI_SPEC" \
         --label "$E2E_HASH_LABEL=$want" "$CAND_DIR/docker" > "$LOGS/image-build.log" 2>&1; then
      tail -n 20 "$LOGS/image-build.log" >&2
      die "docker build failed, so nothing was tested"
    fi
    IMAGE_NOTE="built now from this docker/ ($want)"
  fi
  CAND_ID="$(image_id "$E2E_CAND_TAG")"
  [ -n "$CAND_ID" ] || die "the image $E2E_CAND_TAG is missing after its build"
  own_image "$CAND_ID"
}
# image_put candidate | released | none: what the name cleat points at.
image_put() {
  local id
  case "$1" in
    candidate) docker tag "$E2E_CAND_TAG" cleat:latest >/dev/null 2>&1 || return 1 ;;
    released)
      id="$(image_id "$REL_IMAGE")"
      [ -n "$id" ] || return 1
      docker tag "$REL_IMAGE" cleat:latest >/dev/null 2>&1 || return 1
      own_image "$id" ;;
    none) docker rmi cleat:latest >/dev/null 2>&1 || true ;;
  esac
  return 0
}
image_now() {
  local id
  id="$(image_id cleat:latest)"
  if [ -z "$id" ]; then printf 'none'
  elif [ "$id" = "$CAND_ID" ]; then printf 'candidate'
  elif [ "$id" = "$(image_id "$REL_IMAGE")" ]; then printf 'released'
  else printf 'other'
  fi
}

# ── Inventory and teardown ───────────────────────────────────────────────────
inventory() {                            # <tag>
  docker ps -a --no-trunc --format '{{.Names}}' | LC_ALL=C sort > "$LOGS/inv.containers.$1"
  docker volume ls --format '{{.Name}}' | LC_ALL=C sort > "$LOGS/inv.volumes.$1"
  docker network ls --no-trunc --format '{{.Name}}' | LC_ALL=C sort > "$LOGS/inv.networks.$1"
  docker images --no-trunc --format '{{.Repository}}:{{.Tag}}' | LC_ALL=C sort > "$LOGS/inv.images.$1"
}
INV_BAD=0
inventory_check() {
  local kind line name
  for kind in containers volumes networks images; do
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      name="${line#[<>] }"
      case "$line" in
        '> '*)
          if [ "$kind" = images ]; then
            case "$name" in
              # The last name is the image of the version under test. Once
              # that version is released the yes of O05 pulls it, so it is a
              # product of the run and saves the next one the pull.
              "$E2E_CAND_TAG"|"$REL_IMAGE"|"${GWIMG%%@*}:"*|"ghcr.io/cleatdev/cleat:v$CLI_VERSION") say "  kept for the next run: image $name" ;;
              *) INV_BAD=$((INV_BAD + 1)); say "  LEFT BEHIND by this run: image $name" ;;
            esac
          else
            INV_BAD=$((INV_BAD + 1)); say "  LEFT BEHIND by this run: $kind $name"
          fi ;;
        '< '*) say "  note: $kind $name was there before the run and is gone" ;;
      esac
    done <<EOF
$(diff "$LOGS/inv.$kind.before" "$LOGS/inv.$kind.after" | grep '^[<>]')
EOF
  done
}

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
  local gw="cleat-gw-$1" vol="cleat-gw-$1-sock" lbl
  case "$1" in ????????????) ;; *) return 0 ;; esac
  case "$1" in *[!0-9a-f]*) return 0 ;; esac
  if exists "$gw"; then
    lbl="$(docker inspect -f '{{index .Config.Labels "sh.cleat.gateway-for"}}' "$gw" 2>/dev/null || true)"
    if [ "$lbl" = "$1" ]; then docker rm -f "$gw" >/dev/null 2>&1 || true
    else say "  NOT removed: container $gw is not labelled as this box's gateway"; fi
  fi
  if vol_exists "$vol"; then docker volume rm "$vol" >/dev/null 2>&1 || say "  could not remove volume $vol"; fi
}
# One box and everything of it, by exact name, with no cleat command.
wipe_box() {                             # <container> <hash> <project dir>
  rm_box "$1" "$3"
  rm_gateway "$2"
  rm -rf "${CFG_DIR:?}/egress-rendered/$2" "${RUN_DIR:?}/$1"
  rm -f "$CFG_DIR/egress-boxes/$1" "$CFG_DIR/egress-boxes/$1.session" "$CFG_DIR/egress-pins/$1" "$CFG_DIR/egress-notices/$1"
}

teardown() {
  local p id
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  for p in $BG_PIDS; do kill "$p" 2>/dev/null || true; done
  rm_box "$C_OLD" "$P_OLD"; rm_box "$C_SWA" "$P_SWA"; rm_box "$C_SWB" "$P_SWB"
  rm_box "$C_SWC" "$P_SWC"; rm_box "$C_HOOK" "$P_HOOK"
  rm_gateway "$H_OLD"; rm_gateway "$H_SWA"; rm_gateway "$H_SWB"; rm_gateway "$H_SWC"; rm_gateway "$H_HOOK"
  docker rm -f "$SEE_NAME" >/dev/null 2>&1 || true
  for p in $(docker ps -a --format '{{.Names}}' 2>/dev/null | grep '^cleat-e2e-src-' || true); do docker rm -f "$p" >/dev/null 2>&1 || true; done
  # The name cleat goes back to nobody. The two images stay under their own
  # tags for the next run. An image a case built under the name is removed.
  id="$(image_id cleat:latest)"
  docker rmi cleat:latest >/dev/null 2>&1 || true
  if [ -n "$id" ] && [ "$id" != "${CAND_ID:-}" ] && [ "$id" != "$(image_id "${REL_IMAGE:-none}")" ]; then
    docker rmi "$id" >/dev/null 2>&1 || true
  fi
  rm -rf "$SBX"
}

# Ends what a stopped run left going: a cleat command, the terminal helper or
# a held create that was in flight when the run was told to stop. A command
# this script starts in the background begins with SIGINT ignored, so a Ctrl-C
# does not end it. A create that finished after the teardown would leave a box.
#
# Every pattern is a path under this run's own root. The terminal helper is
# shared with other scripts of the tree, so it is never matched by its own
# path: each helper this run started carries the path of one of the two CLI
# copies on its command line and is ended as that.
end_stragglers() {
  local pat n=0
  for pat in "$CAND_DIR/bin/cleat" "$REL_DIR/bin/cleat" "$SBX_BIN/e2e-" "$SBX_TMP/slow"; do
    case "$pat" in "$ROOT"/*) ;; *) continue ;; esac
    pkill -TERM -f "$pat" 2>/dev/null || true
  done
  while [ "$n" -lt 25 ]; do
    if ! pgrep -f "$CAND_DIR/bin/cleat" >/dev/null 2>&1 && ! pgrep -f "$REL_DIR/bin/cleat" >/dev/null 2>&1; then break; fi
    n=$((n + 1)); sleep 0.2
  done
  for pat in "$CAND_DIR/bin/cleat" "$REL_DIR/bin/cleat" "$SBX_BIN/e2e-" "$SBX_TMP/slow"; do
    case "$pat" in "$ROOT"/*) ;; *) continue ;; esac
    pkill -KILL -f "$pat" 2>/dev/null || true
  done
  # A docker run whose client was just ended may still land on the daemon.
  sleep 1
}

on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$OPT_KEEP" = 1 ] && [ "$SETUP_DONE" = 1 ]; then
    say ""
    say "Kept for debugging. Remove it all:  $0 --teardown"
  elif [ "$TORN_DOWN" = 0 ]; then
    say ""
    say "Stopped early: removing what this run made."
    end_stragglers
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
make_released

name_of() { CLI_EVAL_DIR="$ROOT" cli_eval 'container_name_for "$1" main' "$1"; }
hash_of() { cli_eval '_egress_box_hash "$1"' "$1"; }
C_OLD="$(name_of "$P_OLD")";   H_OLD="$(hash_of "$C_OLD")"
C_SWA="$(name_of "$P_SWA")";   H_SWA="$(hash_of "$C_SWA")"
C_SWB="$(name_of "$P_SWB")";   H_SWB="$(hash_of "$C_SWB")"
C_SWC="$(name_of "$P_SWC")";   H_SWC="$(hash_of "$C_SWC")"
C_HOOK="$(name_of "$P_HOOK")"; H_HOOK="$(hash_of "$C_HOOK")"
for _v in "$C_OLD" "$C_SWA" "$C_SWB" "$C_SWC" "$C_HOOK"; do
  case "$_v" in
    cleat-e2e*-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;;
    *) die "the CLI under test named a box '$_v', which is not a name this script will act on" ;;
  esac
done
for _v in "$H_OLD" "$H_SWA" "$H_SWB" "$H_SWC" "$H_HOOK"; do
  case "$_v" in ????????????) ;; *) die "the CLI under test gave a box hash that is not twelve characters: '$_v'" ;; esac
  case "$_v" in *[!0-9a-f]*) die "the CLI under test gave a box hash that is not hex: '$_v'" ;; esac
done
G_OLD="cleat-gw-$H_OLD";   V_OLD="$G_OLD-sock"
G_SWA="cleat-gw-$H_SWA";   V_SWA="$G_SWA-sock"
G_SWB="cleat-gw-$H_SWB";   V_SWB="$G_SWB-sock"
G_SWC="cleat-gw-$H_SWC";   V_SWC="$G_SWC-sock"
G_HOOK="cleat-gw-$H_HOOK"; V_HOOK="$G_HOOK-sock"

if [ "$OPT_TEARDOWN" = 1 ]; then
  say "Removing what an earlier run left under $ROOT"
  CAND_ID="$(image_id "$E2E_CAND_TAG")"
  TORN_DOWN=0
  teardown
  if [ "$OPT_RMI" = 1 ]; then docker rmi "$E2E_CAND_TAG" "$REL_IMAGE" >/dev/null 2>&1 || true; fi
  say "Done."
  exit 0
fi

# The proof that this daemon is the run's own, before anything exists. What an
# earlier run of this script left is this script's too. It goes first.
_rc=0
foreign_objects || _rc=$?
[ "$_rc" = 2 ] && die "docker did not answer the container listing"
if [ "$_rc" != 0 ]; then
  die "this daemon holds what this script did not make:$FOREIGN
  It stops boxes and gateways across the daemon, so it runs only where every container is its own.
  Nothing was touched. Run it in a bottle or on a CI runner."
fi
image_name_free || die "this daemon has an image named cleat that this script did not put there ($(image_id cleat:latest)).
  The released CLI takes that name. Nothing was touched. Run it in a bottle or on a CI runner."

TORN_DOWN=0
# Leftovers of an earlier run, by exact name: the cases start from nothing.
wipe_all() {
  rm_box "$C_OLD" "$P_OLD"; rm_box "$C_SWA" "$P_SWA"; rm_box "$C_SWB" "$P_SWB"
  rm_box "$C_SWC" "$P_SWC"; rm_box "$C_HOOK" "$P_HOOK"
  rm_gateway "$H_OLD"; rm_gateway "$H_SWA"; rm_gateway "$H_SWB"; rm_gateway "$H_SWC"; rm_gateway "$H_HOOK"
}
wipe_all
docker rmi cleat:latest >/dev/null 2>&1 || true
inventory before
ensure_candidate_image

rm -rf "$SBX"
plant_stubs
mkdir -p "$SBX_HOME" "$SBX_TMP" "$P_OLD" "$P_SWA" "$P_SWB" "$P_SWC" "$P_HOOK" || die "cannot create the sandbox directories"
for _d in "$P_OLD" "$P_SWA" "$P_SWB" "$P_SWC" "$P_HOOK"; do
  printf '# cleat e2e scratch project\n' > "$_d/README.md"
done
# The sandbox was made again above: the news of the CLI under test is counted
# as seen in it before any case runs.
seed_news_seen "$CLEAT_SRC" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"

# The Docker host must see the sandbox root under the same path.
_token="e2e-$RUN_ID"
printf '%s\n' "$_token" > "$ROOT/$E2E_ROOT_MARK"
_got="$(bounded 90 docker run --rm --name "$SEE_NAME" --network none --entrypoint cat \
  --mount "type=bind,source=$ROOT,target=/e2e-root,readonly" "$E2E_CAND_TAG" "/e2e-root/$E2E_ROOT_MARK" 2>"$LOGS/visible.err")" || _got=""
docker rm -f "$SEE_NAME" >/dev/null 2>&1 || true
[ "$_got" = "$_token" ] || die "the Docker host cannot see $ROOT (it read '${_got:-nothing}').
  Set CLEAT_E2E_OWNED_ROOT to a directory that exists on the Docker host under the same path."

say "cleat egress, the cases that need a daemon of their own"
say "  cli under test   $CLEAT_SRC ($CLI_VERSION, image spec $CLI_SPEC, enforcing=$ENFORCING)"
if [ "$REL_OK" = 1 ]; then
  say "  released cli     $REL_VERSION, image spec $REL_SPEC, unedited ($REL_FROM), image $REL_IMAGE"
else
  say "  released cli     NOT available: $REL_WHY. The cases that need it will fail"
fi
say "  engine           $(docker version --format '{{.Server.Platform.Name}} {{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null) reads as $KIND"
if [ "$ENGINE_EDIT" = none ]; then
  if [ "$VALIDATED" = 1 ]; then say "  validated line   as shipped ($KIND is on it)"
  else say "  validated line   as shipped, and $KIND is NOT on it: the cage cannot be built here"; fi
else
  say "  validated line   EDITED in the copy: $KIND added (--assume-validated). The shipped line refuses this engine"
fi
say "  image name       cleat, as shipped. This run owns it: the released image and this tree's take turns under it"
say "  this tree image  $E2E_CAND_TAG, $IMAGE_NOTE"
say "  daemon           holds nothing that is not this run's (checked again before every cleat command)"
say "  sandbox          $ROOT"
say "  bash             $BASH_VERSION"
say "  logs             $LOGS"
say ""

[ "$ENFORCING" = 1 ] || die "the CLI under test does not enforce egress (_EGRESS_ENFORCING=$ENFORCING). There is nothing to prove."
[ "$VALIDATED" = 1 ] || die "this engine ($KIND) is not one the CLI under test builds a cage on. Pass --assume-validated."

while IFS= read -r _l; do
  SESSION_ENV+=("$_l")
done <<EOF
$(cli_eval '_EG_CAGED=1; _egress_proxy_env_add; printf "%s\n" "${CLAUDE_ENV[@]}"')
EOF
[ "${#SESSION_ENV[@]}" -gt 4 ] || die "could not read the session environment from the CLI under test"
SETUP_DONE=1

# ── Fixtures ─────────────────────────────────────────────────────────────────
# The box of the last release: made by the released CLI, unedited, from the
# image it pulls itself when the daemon has none under its name.
old_is_released() {
  [ "$(docker inspect -f '{{index .Config.Labels "sh.cleat.version"}}|{{index .Config.Labels "sh.cleat.egress-hash"}}|{{.Image}}' "$C_OLD" 2>/dev/null || true)" = "$REL_VERSION||$(image_id "$REL_IMAGE")" ] \
    && [ -n "$(image_id "$REL_IMAGE")" ]
}
old_make() {
  [ "$REL_OK" = 1 ] || { fail "the released CLI is not available: $REL_WHY"; return 1; }
  wipe_box "$C_OLD" "$H_OLD" "$P_OLD"
  policy_drop
  image_put none
  E2E_CMD_BOUND=900 xrel "$P_OLD" run
  [ "$RC" = 0 ] || { fail "the released CLI could not make its box"; return 1; }
  own_image "$(image_id cleat:latest)"
  old_is_released || { fail "what the released CLI made is not a box of release $REL_VERSION from $REL_IMAGE: $(box_shape "$C_OLD")"; return 1; }
  return 0
}
# need=old: that box, stopped, with a strict policy saved after it was made.
old_ready() {
  if ! old_is_released; then old_make || return 1; fi
  policy_on "$P_OLD" || { fail "could not save the policy"; return 1; }
  if is_up "$C_OLD"; then docker stop "$C_OLD" >/dev/null 2>&1; fi
  # A settings overlay a case moved aside goes back before anything starts.
  if [ -e "$RUN_DIR/$C_OLD/settings.e2e" ] && [ ! -e "$RUN_DIR/$C_OLD/settings" ]; then mv "$RUN_DIR/$C_OLD/settings.e2e" "$RUN_DIR/$C_OLD/settings"; fi
  [ "$(state_of "$C_OLD")" = exited ]
}
# The released box after a refusal: there, stopped, still on its own network.
want_old_kept() {
  local s
  s="$(box_shape "$C_OLD")"
  case "$s" in
    "exited none "*) fail "the released box is on network none after the refusal: $s" ;;
    "exited "*" []") ;;
    *) fail "the released box was not kept as it was (stopped, its own network, no egress label): $s" ;;
  esac
  old_is_released || fail "the box is no longer the one the released CLI made"
  exists "$G_OLD" && fail "a gateway was made for a box that was refused"
}

# need=duo: two caged boxes of this tree, both running, on the image of this tree.
caged_up() {                             # <dir> <container> <gateway>
  if [ "$(box_shape "$2" | cut -d' ' -f2)" != none ] && exists "$2"; then xcl "$1" rm; fi
  if ! exists "$2"; then E2E_CMD_BOUND=420 xcl "$1" run
  elif ! is_up "$2"; then xcl "$1" start
  fi
  if [ "$(gw_health "$3")" != healthy ]; then xcl "$1" egress restart; fi
  is_up "$2" && [ "$(gw_health "$3")" = healthy ] && [ "$(box_shape "$2" | cut -d' ' -f2)" = none ]
}
duo_ready() {
  image_put candidate || return 1
  policy_on "$P_SWA" || return 1
  caged_up "$P_SWA" "$C_SWA" "$G_SWA" || return 1
  caged_up "$P_SWB" "$C_SWB" "$G_SWB" || return 1
}

# ── Cases: a box of the last release, upgraded ───────────────────────────────
c_O01() {
  local id0 id1 rid
  old_make || return 0
  rid="$(image_id "$REL_IMAGE")"
  # The released CLI fetches its own image when the daemon has none under the
  # name: a pull the first time, the copy an earlier run left after that.
  if has "Pulling image from ghcr.io (v$REL_VERSION"; then remark "the released image was pulled"
  elif has "Image ready (cached v$REL_VERSION"; then remark "the released image was here from an earlier run"
  else fail "the released CLI did not fetch its own image on a daemon that had none under its name"
  fi
  want_eq "$(image_id cleat:latest)" "$rid" "the image the released CLI left under the name cleat"
  want_eq "$(docker image inspect cleat:latest --format '{{index .Config.Labels "sh.cleat.image-spec"}}' 2>/dev/null)" "$REL_SPEC" "the released image's spec label"
  want_eq "$(grep -c '^_EGRESS_ENFORCING=' "$REL_COPY")" 0 "the released CLI knows egress control (it should predate it)"
  x "the released box" box_shape "$C_OLD"
  case "$OUT" in "running none "*|"running "*" [v"*) fail "the released CLI made a caged box" ;; "running "*" []") ;; *) fail "the released box is not running uncaged: $OUT" ;; esac
  id0="$(docker inspect -f '{{.Id}}' "$C_OLD" 2>/dev/null)"
  # The upgrade: this tree's CLI and this tree's image, no policy ever saved.
  # Its output is a terminal and its input is not, so nobody can answer: the
  # box made from the older image is named in one line and nothing is asked.
  image_put candidate || fail "could not put this tree's image under the name"
  xpty "$P_OLD" --stdin-null -- start
  want_has "Egress:     off  ·  full network egress" "the summary of the upgraded launch has no egress-off row"
  want_not "Config changed" "the released box reads as changed to the new CLI with no policy saved"
  want_has "$C_OLD runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat" "the launch did not name the box made from an older image"
  want_not "Recreating" "the launch began a recreate"
  want_not "Refresh the image" "the launch offered an image refresh although the image is this tree's"
  want_questions 0 "questions on the first launch after the upgrade"
  id1="$(docker inspect -f '{{.Id}}' "$C_OLD" 2>/dev/null)"
  want_eq "$id1" "$id0" "the released box was replaced by the launch"
  want_eq "$(box_image "$C_OLD")" "$rid" "the box no longer runs the released image"
  exists "$G_OLD" && fail "a gateway was made with no policy saved"
  x "the released box reaches the network directly" docker exec -u coder "$C_OLD" curl -sS -o /dev/null -w 'http=%{http_code}\n' --max-time 30 https://example.org/
  want_has "http=200" "the released box has no network after the upgrade"
}

c_O02() {
  local allow
  if ! old_is_released; then old_make || return 0; fi
  policy_drop
  image_put candidate || fail "could not put this tree's image under the name"
  is_up "$C_OLD" || docker start "$C_OLD" >/dev/null 2>&1
  is_up "$C_OLD" || { fail "the released box is not running"; return 0; }
  xcl "$P_OLD" egress allow example.com
  allow="$OUT"
  want_rc 0 "cleat egress allow while the released box runs"
  want_has "mode = strict (the policy was off)" "the write did not say it turned the policy on"
  want_has "created without egress control" "the save does not name the box made before the policy"
  want_has "$C_OLD" "the save does not name the released box"
  want_has "It is running, so it keeps its full network until it stops." "the save does not say the running box keeps its network"
  want_has "A session already open in it is not caged." "the save does not say an open session is not caged"
  x "the running box after the save" docker exec -u coder "$C_OLD" curl -sS -o /dev/null -w 'http=%{http_code}\n' --max-time 30 https://example.org/
  want_has "http=200" "the running released box lost its network at the save"
  xcl "$P_OLD" stop
  xcl "$P_OLD" egress status
  want_has "This box was created without egress control" "status does not say the box has no cage"
  want_has "It refuses to start until it is recreated:  cleat rm && cleat" "status does not name the recreate"
  xcl "$P_OLD" start
  want_rc 1 "a launch of the released box off a terminal, under the policy"
  want_has "Config changed since $C_OLD was created. Recreate to apply: cleat rm && cleat" "the launch does not say the config changed"
  want_has "Egress refused box main: it was created before its egress policy, so it has no cage." "the refusal does not say the box predates its policy"
  want_has "Fix:  cleat rm && cleat recreates it under the policy" "the refusal does not name its fix"
  want_questions 0 "questions off a terminal"
  want_old_kept
  OUT="$allow"
}

c_O03() {
  image_put released || { fail "the released image is not here"; return 0; }
  xpty "$P_OLD" --answer '[Y/n] =n' -- start
  want_rc 1 "the launch after a declined recreate"
  want_has "Config changed since $C_OLD was created: it has no egress cage, and your egress policy needs one" "the drift line does not name the missing cage"
  want_has "The cleat image predates the egress relay, so the recreate refreshes it first (downloads the prebuilt v$CLI_VERSION, or builds it locally)" "the line that the recreate refreshes the image is missing"
  want_has "Refresh the image and recreate $C_OLD now? [Y/n]" "the one question is not the refresh and recreate question"
  want_has "Skipped. Keeping existing container. Run cleat rm && cleat when ready." "a no was not answered with Skipped"
  want_has "it was created before its egress policy, so it has no cage." "the refusal after the no is missing"
  want_order "Skipped. Keeping existing container." "Egress refused box main" "the refusal does not come after the Skipped line"
  want_not "Refresh the image now?" "a second image question was asked after the first was declined"
  want_not "Recreating container" "a recreate began after a no"
  want_questions 1 "questions over the released image"
  want_has "[ptyask] answered: [Y/n]  -> n" "the question was never answered"
  want_old_kept
  want_eq "$(image_now)" released "the image under the name after a declined refresh"
}

c_O04() {
  local dir="$RUN_DIR/$C_OLD"
  image_put released || { fail "the released image is not here"; return 0; }
  [ -e "$dir/settings" ] || { fail "the box has no settings overlay at $dir/settings to move aside"; return 0; }
  mv "$dir/settings" "$dir/settings.e2e"
  xpty "$P_OLD" --answer '[Y/n] =n' -- start
  mv "$dir/settings.e2e" "$dir/settings"
  want_rc 1 "the launch with a host path gone"
  want_has "Skipped. Keeping existing container." "a no was not answered with Skipped"
  want_has "Egress refused box main: the cleat image predates the relay a caged box reaches its gateway through." "the refusal does not name the image"
  want_has "Fix:  cleat rebuild refreshes the image, then re-run cleat" "the refusal does not name cleat rebuild"
  want_order "Skipped. Keeping existing container." "the cleat image predates the relay" "the refusal does not come after the Skipped line"
  want_not "Recreating container" "the box was recreated although its host paths refusal should come first"
  want_questions 1 "questions with a host path gone"
  want_old_kept
}

# Set by O05 when its refresh brought the relay and its launch made the box
# caged. That launch made the machine's first pin. O07 reads it.
O05_CAGED=""
c_O05() {
  image_put released || { fail "the released image is not here"; return 0; }
  if [ "$CLI_VERSION" != "$REL_VERSION" ]; then
    remark "the CLI under test is v$CLI_VERSION, so the refresh pulls or builds that"
  fi
  # Should the refresh bring an image with the relay (the second branch below)
  # the launch goes on to a session, which is ended from outside.
  E2E_PTY_DEADLINE=600 E2E_CMD_BOUND=660 xpty "$P_OLD" --answer '[Y/n] =y' --run "Claude launched=e2e-end-session $C_OLD" -- start
  if [ "$CLI_VERSION" = "$REL_VERSION" ]; then
    # Before the tag the prebuilt image of this version is still the released
    # one, which has no relay. The refresh runs, then the create still refuses.
    want_rc 1 "the launch after a refresh that brought the released image"
    want_has "Image ready" "the refresh did not run"
    want_has "Egress refused box main: the cleat image predates the relay a caged box reaches its gateway through." "the refusal after the refresh is missing"
    want_order "Image ready" "Egress refused box main" "the refusal does not come after the refresh"
    want_not "Recreating container" "the box was recreated on an image without the relay"
    want_not "Refresh the image now?" "a second image question was asked"
    want_questions 1 "questions when the refresh is accepted"
    want_old_kept
  else
    # A later version: the refresh pulls that version's image or builds it
    # here. Either the image then carries the relay and the box comes back
    # caged, or it does not and the box is kept. Never a second question.
    want_has "Image ready" "the refresh did not run"
    want_not "Refresh the image now?" "a second image question was asked"
    want_questions 1 "questions when the refresh is accepted"
    case "$(box_shape "$C_OLD")" in
      *" none [v"*)
        want_has "Recreating container..." "the box is caged but the launch never said it recreates"
        want_eq "$(gw_health "$G_OLD")" healthy "the gateway of the box the refresh recreated"
        O05_CAGED=1
        remark "the refresh brought an image with the relay and the box came back caged" ;;
      *)
        want_not "Recreating container" "the box was recreated on an image without the relay"
        want_old_kept
        remark "the refresh brought no image with the relay and the box was kept" ;;
    esac
  fi
}

c_O06() {
  image_put candidate || { fail "this tree's image is not here"; return 0; }
  xpty "$P_OLD" --answer '[Y/n] =n' -- start
  want_rc 1 "the launch after a declined recreate"
  want_has "Config changed since $C_OLD was created: it has no egress cage, and your egress policy needs one" "the drift line does not name the missing cage"
  want_has "Recreate $C_OLD now? [Y/n]" "the plain recreate question was not asked"
  want_not "The cleat image predates the egress relay" "the image line was printed although the image carries the relay"
  want_not "Refresh the image" "an image refresh was offered although the image carries the relay"
  want_has "Skipped. Keeping existing container. Run cleat rm && cleat when ready." "a no was not answered with Skipped"
  want_has "Egress refused box main: it was created before its egress policy, so it has no cage." "the refusal after the no is missing"
  want_questions 1 "questions over this tree's image"
  want_old_kept
}

# What the launch summary of manual step 2.24i reads for the policy every case
# here saves (cleat egress allow example.com on a machine with none): the
# counts and the catalogue revision of the first pin. Written out, as the
# manual step writes them, so a CLI that counts or pins otherwise fails O07.
O07_ROW="6 hosts, 1 pack"
O07_REV="1"
# The pin line is printed only by the launch that makes the first pin. A box
# with no egress file of its own takes the machine's pin, egress-pins/global,
# which outlives the box, its policy and wipe_box. When the CLI under test is
# newer than the release, O05's refresh brings an image with the relay and
# recreates this box caged: that launch makes the pin and this one would be a
# second launch, rightly with no pin line. Only then does the case remove the
# pin first, as on a machine where only the released CLI ever ran. In every
# other branch each launch before this one refused, so a pin found here was
# left by a refusal and fails the case. The line is owed in every branch. The
# pin it names must be on disk at that revision after the launch.
c_O07() {
  local p had=""
  image_put candidate || { fail "this tree's image is not here"; return 0; }
  for p in global "$C_OLD"; do
    [ -e "$CFG_DIR/egress-pins/$p" ] || continue
    if [ "$O05_CAGED" = 1 ]; then had="$had $p"; rm -f "$CFG_DIR/egress-pins/$p"
    else fail "a launch that refused left a pin: egress-pins/$p"; fi
  done
  [ -z "$had" ] || remark "a pin an earlier launch made was removed first:$had"
  xpty "$P_OLD" --answer '[Y/n] =y' --run "Claude launched=e2e-end-session $C_OLD" -- start
  want_has "Recreate $C_OLD now? [Y/n]" "the plain recreate question was not asked"
  want_has "Recreating container..." "a yes did not start the recreate"
  want_has "Removed $C_OLD" "the released box was not removed"
  # The row of manual step 2.24i, whole: the policy the case saved is one
  # host of its own and the core pack, which makes six hosts. The same words
  # with a tail (saved, not verified on this launch) are another row: the
  # gate did not prove the cage. So the line is compared whole.
  want_line "Egress:     strict  ·  $O07_ROW" "the summary of the recreated box has no row reading exactly: Egress:     strict  ·  $O07_ROW"
  want_not "saved, not verified on this launch" "the summary says the cage was not verified on this launch"
  want_line "Packs pinned at catalogue rev $O07_REV. Later additions wait for review." "the summary does not say the packs were pinned at catalogue rev $O07_REV"
  p="$CFG_DIR/egress-pins/global"
  if [ -e "$CFG_DIR/egress-pins/$C_OLD" ]; then p="$CFG_DIR/egress-pins/$C_OLD"; fi
  grep -qx "catalogue_rev = $O07_REV" "$p" 2>/dev/null || fail "the launch left no pin at catalogue rev $O07_REV in ${p##*/cleat/}"
  want_not "Refresh the image" "an image question was asked"
  # This line of the manual step is read here and cannot fail here: the check
  # for a newer Claude Code is switched off in the sandbox, as it is for every
  # harness case. With it on the question depends on the version published
  # that day. A second question of any wording fails the count below.
  want_not "Update the image before starting?" "the Claude update question was asked"
  want_not "Shim not listening" "the relay of the recreated box was not heard"
  want_questions 1 "questions when the recreate is accepted"
  want_has "[ptyask] ran: Claude launched" "the launch never reached its session"
  x "the box after the yes" box_shape "$C_OLD"
  case "$OUT" in *" none [v"*) ;; *) fail "the box did not come back caged: $OUT" ;; esac
  want_eq "$(box_image "$C_OLD")" "$CAND_ID" "the image the recreated box runs"
  want_eq "$(gw_health "$G_OLD")" healthy "the gateway of the recreated box"
  x "gateways for the box" docker ps -a --filter "label=sh.cleat.gateway-for=$H_OLD" --format '{{.Names}}'
  want_eq "$OUT" "$G_OLD" "containers labelled as this box's gateway"
  if is_up "$C_OLD"; then
    x "a listed host from the recreated box" box_user_sh "$C_OLD" "curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 30 https://example.com/ 2>&1"
    want_has "http=200 connect=200" "the recreated box does not reach a listed host through its gateway"
    x "an unlisted host from the recreated box" box_user_sh "$C_OLD" "curl -sS -o /dev/null -w 'connect=%{http_connect}\n' --max-time 30 https://example.org/ 2>&1"
    want_has "connect=403" "the recreated box is not refused an unlisted host"
  else
    fail "the recreated box is not running"
  fi
}

c_O08() {
  local shape
  [ "$REL_OK" = 1 ] || { fail "the released CLI is not available: $REL_WHY"; return 0; }
  image_put candidate || { fail "this tree's image is not here"; return 0; }
  policy_on "$P_OLD" || { fail "could not save the policy"; return 0; }
  shape="$(box_shape "$C_OLD")"
  case "$shape" in
    *" none [v"*) ;;
    *) wipe_box "$C_OLD" "$H_OLD" "$P_OLD"; E2E_CMD_BOUND=420 xcl "$P_OLD" run; want_rc 0 "cleat run for a caged box" ;;
  esac
  case "$(box_shape "$C_OLD")" in *" none [v"*) ;; *) fail "no caged box to hand to the released CLI: $(box_shape "$C_OLD")"; return 0 ;; esac
  xcl "$P_OLD" stop
  # The policy goes, as it does for a user who drops the section: this tree's
  # CLI refuses the box and keeps it caged.
  policy_drop
  xcl "$P_OLD" run
  want_rc 1 "cleat run on a caged box whose policy was removed"
  want_has "Egress refused box main: it was created under an egress policy that no longer resolves." "the refusal does not say the policy no longer resolves"
  want_has "Fix:  cleat egress off recreates it with a normal network, or restore the [egress] section" "the refusal does not name cleat egress off"
  want_not "Recreating container" "the caged box was recreated although its policy is gone"
  case "$(box_shape "$C_OLD")" in "exited none [v"*) ;; *) fail "the caged box was not kept stopped on network none: $(box_shape "$C_OLD")" ;; esac
  # The downgrade: the released CLI on that box.
  xrel "$P_OLD" ps
  want_has "$G_OLD" "the released CLI's ps does not list the gateway (the release note says it does, as if it were a box)"
  xptyrel "$P_OLD" --answer '[Y/n] =y' --run "Claude launched=e2e-end-session $C_OLD" -- start
  want_has "[Y/n]" "the released CLI asked nothing before it took the caged box over"
  want_has "[ptyask] ran: Claude launched" "the released CLI's launch never reached its session"
  x "the box after the released CLI's launch" box_shape "$C_OLD"
  case "$OUT" in *" none "*) fail "the released CLI left the box on network none" ;; absent) fail "the released CLI left no box" ;; esac
  case "$OUT" in *" []") ;; *) fail "the box the released CLI made carries an egress label: $OUT" ;; esac
  exists "$G_OLD" || fail "the gateway did not stay behind (the release note says it does until cleat rm)"
  vol_exists "$V_OLD" || fail "the socket volume did not stay behind"
  # The way back: this tree's cleat rm removes all three.
  xcl "$P_OLD" rm
  want_has "Removed $C_OLD." "cleat rm did not remove the box"
  exists "$C_OLD" && fail "the box is still there after cleat rm"
  exists "$G_OLD" && fail "the gateway the downgrade left is still there after cleat rm"
  vol_exists "$V_OLD" && fail "the socket volume the downgrade left is still there after cleat rm"
}

# ── Cases: the idle sweep ────────────────────────────────────────────────────
c_O09() {
  local s0
  docker stop "$C_SWA" "$C_SWB" >/dev/null 2>&1
  want_eq "$(state_of "$C_SWA") $(state_of "$C_SWB")" "exited exited" "the two boxes after a stop from outside"
  want_eq "$(state_of "$G_SWA") $(state_of "$G_SWB")" "running running" "the two gateways after their boxes were stopped from outside"
  s0="$(started_at "$G_SWB")"
  xsweep "$P_SWB" start
  want_has "Egress:     strict  ·  " "the launch did not reach its summary"
  want_eq "$(state_of "$G_SWA")" exited "the gateway of the stopped box after the sweep"
  want_eq "$(state_of "$C_SWA")" exited "the stopped box after the sweep"
  want_eq "$(state_of "$G_SWB") $(started_at "$G_SWB")" "running $s0" "the gateway of the box being launched (state and start time)"
  want_eq "$(state_of "$C_SWB")" running "the box being launched"
  vol_exists "$V_SWA" || fail "the sweep removed the socket volume of a box that still exists"
  [ -d "$CFG_DIR/egress-rendered/$H_SWA" ] || fail "the sweep removed the rendered policy of a box that still exists"
}

c_O10() {
  local left=0
  docker rm -f "$C_SWA" >/dev/null 2>&1
  exists "$C_SWA" && { fail "could not remove the box from outside"; return 0; }
  exists "$G_SWA" || { fail "no gateway is left behind to be swept"; return 0; }
  vol_exists "$V_SWA" || fail "no socket volume is left behind to be swept"
  [ -d "$CFG_DIR/egress-rendered/$H_SWA" ] || fail "no rendered policy is left behind to be swept"
  # First with the sweep off: nothing may go.
  xpty "$P_SWB" --stdin-null -- shell
  exists "$G_SWA" || fail "the gateway went although the sweep was switched off"
  xsweep "$P_SWB" shell
  exists "$G_SWA" && fail "the gateway with no box is still there after the sweep"
  vol_exists "$V_SWA" && fail "its socket volume is still there after the sweep"
  [ ! -e "$CFG_DIR/egress-rendered/$H_SWA" ] || fail "its rendered policy is still there after the sweep"
  want_eq "$(state_of "$C_SWB") $(state_of "$G_SWB")" "running running" "the running box and its gateway after the sweep"
  [ -e "$CFG_DIR/egress-notices/$C_SWA" ] && left=$((left + 1))
  [ -e "$CFG_DIR/egress-pins/$C_SWA" ] && left=$((left + 1))
  remark "$left of 2 host files of the removed box stay (notices, pins)"
}

c_O11() {
  local stamp now
  [ -d "$RUN_DIR/$C_SWB" ] || { fail "the box has no run dir at $RUN_DIR/$C_SWB"; return 0; }
  # A real session in B, ended from outside: B is then running with nothing in
  # it, detached. The grace is measured from the time of its run dir. That
  # time is moved an hour back once Claude Code runs in the box, which is
  # after everything the opening of a session writes, so a fresh one
  # afterwards was set by the session's end. (Two things set it there: the
  # stamp itself and the removal of the session's own marker file. Either
  # alone keeps it fresh, so no one line of the CLI makes this check fail.)
  xpty "$P_SWB" --run "Claude launched=e2e-wait-session $C_SWB && e2e-age $RUN_DIR/$C_SWB 3600; e2e-end-session $C_SWB" -- start
  want_has "[ptyask] ran: Claude launched" "the session in the box that is to idle never opened"
  stamp="$(python3 -c 'import os,sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$RUN_DIR/$C_SWB" 2>/dev/null || printf 0)"
  now="$(date +%s)"
  if [ "$((now - stamp))" -gt 30 ]; then
    fail "the end of the session left the box's run dir with a time $((now - stamp)) s old, so the grace would be measured from the wrong moment"
  fi
  # The box is opened for its session (cleat egress open), which writes the
  # marker the sweep must take away with the box it stops. Without this step
  # no marker ever exists and the last check of this case would check nothing.
  xcl "$P_SWB" egress open --yes
  want_rc 0 "cleat egress open --yes on the detached box"
  [ -f "$CFG_DIR/egress-boxes/$C_SWB.session" ] || fail "cleat egress open wrote no session marker, so the check that the sweep removes it would check nothing"
  # Inside the grace of one minute, by that real stamp: left alone.
  xsweep "$P_SWA" start
  want_not "idle session" "a box inside the grace was swept"
  [ -f "$CFG_DIR/egress-boxes/$C_SWB.session" ] || fail "the session marker of a box inside the grace is gone"
  want_eq "$(state_of "$C_SWB") $(state_of "$G_SWB")" "running running" "the detached box and its gateway inside the grace"
  # Past the grace. The stamp is moved back, which saves the wait of a minute.
  age_path "$RUN_DIR/$C_SWB" 125
  xsweep "$P_SWA" start
  want_has "Stopped 1 idle session" "the sweep did not say it stopped the idle box"
  want_eq "$(state_of "$C_SWB")" exited "the detached box past the grace"
  want_eq "$(state_of "$G_SWB")" exited "the gateway of the box the sweep stopped"
  vol_exists "$V_SWB" || fail "the sweep removed the socket volume of a box it only stopped"
  want_eq "$(state_of "$C_SWA") $(state_of "$G_SWA")" "running running" "the box being launched and its gateway"
  [ ! -e "$CFG_DIR/egress-boxes/$C_SWB.session" ] || fail "the session marker of the box the sweep stopped is left"
}

# A docker that waits, for one command line only: the docker run of one
# container name. It is on PATH for the one cleat run that makes box C, so
# that create sits inside its window until the test lets it go. Held at the
# run of the box itself the gateway is up and holds the socket volume (O12,
# O13). Held at the run of the gateway nothing holds the volume yet (O18).
plant_slow_docker() {                    # <dir> <container name>
  local real
  real="$(command -v docker)"
  mkdir -p "$1"
  cat > "$1/docker" <<EOF
#!/bin/sh
case " \$* " in
  *" run "*" --name $2 "*)
    : > "$1/reached"
    i=0
    while [ ! -e "$1/go" ] && [ "\$i" -lt 600 ]; do i=\$((i + 1)); sleep 0.2; done ;;
esac
exec "$real" "\$@"
EOF
  chmod 0755 "$1/docker"
  rm -f "$1/reached" "$1/go"
}
create_c_held() {                        # <shim dir> [<container name>]: cleat run for C in the background, held at the docker run of that name (default: the box)
  wipe_box "$C_SWC" "$H_SWC" "$P_SWC"
  plant_slow_docker "$1" "${2:-$C_SWC}"
  guard
  ( PATH="$1:$PATH" cl_any "$CLEAT_COPY" "$P_SWC" run > "$LOGS/$CASE_ID.create-c.out" 2>&1; printf '%s\n' "$?" > "$1/rc" ) 2>/dev/null &
  CREATE_PID=$!
  BG_PIDS="$BG_PIDS $CREATE_PID"
  wait_for 120 test -e "$1/reached"
}

c_O12() {
  local shim="$SBX_TMP/slow12" marker="$RUN_DIR/$C_SWC/egress/creating"
  rm -f "$shim/rc"
  if ! create_c_held "$shim"; then
    fail "the create of the third box never reached its docker run"; : > "$shim/go"; wait "$CREATE_PID" 2>/dev/null; return 0
  fi
  # The window: its gateway and volume exist, its marker is fresh, no box yet.
  exists "$G_SWC" || fail "the held create has no gateway yet, so there is no window to test"
  exists "$C_SWC" && fail "the box exists already, so the create is not inside its window"
  [ -f "$marker" ] || fail "the held create wrote no marker at $marker"
  xsweep "$P_SWA" shell
  exists "$G_SWC" || fail "the sweep removed a gateway inside another terminal's create window"
  vol_exists "$V_SWC" || fail "the sweep removed the socket volume inside another terminal's create window"
  want_eq "$(state_of "$G_SWC")" running "the gateway inside the create window after the sweep"
  [ -d "$CFG_DIR/egress-rendered/$H_SWC" ] || fail "the sweep removed the rendered policy inside the create window"
  : > "$shim/go"
  wait "$CREATE_PID" 2>/dev/null
  OUT="$(strip_ansi < "$LOGS/$CASE_ID.create-c.out")"
  want_eq "$(cat "$shim/rc" 2>/dev/null)" 0 "the exit status of the create the sweep ran beside"
  x "the third box" box_shape "$C_SWC"
  case "$OUT" in "running none [v"*) ;; *) fail "the box whose create the sweep ran beside is not up and caged: $OUT" ;; esac
  x "its socket directory" box_root_sh "$C_SWC" 'ls /run/cleat-egress'
  want_has "proxy.sock" "the box's socket directory holds no proxy.sock"
  want_has "denials.log" "the box's socket directory holds no denials.log"
  x "a listed host from it" box_user_sh "$C_SWC" "curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 30 https://example.com/ 2>&1"
  want_has "http=200 connect=200" "the box does not reach a listed host"
  [ ! -e "$marker" ] || fail "the create left its marker behind"
  xcl "$P_SWC" rm
}

c_O13() {
  local shim="$SBX_TMP/slow13" marker="$RUN_DIR/$C_SWC/egress/creating" p kids="" more=""
  if ! create_c_held "$shim"; then
    fail "the create of the third box never reached its docker run"; : > "$shim/go"; wait "$CREATE_PID" 2>/dev/null; return 0
  fi
  # The create dies where it stands, as a closed laptop or a kill would end it:
  # the cleat process first, so it cannot clean up, then what it had started.
  kids="$(pgrep -P "$CREATE_PID" 2>/dev/null | tr '\n' ' ')"
  for p in $kids; do more="$more $(pgrep -P "$p" 2>/dev/null | tr '\n' ' ')"; done
  for p in $more; do more="$more $(pgrep -P "$p" 2>/dev/null | tr '\n' ' ')"; done
  for p in $kids $more; do kill -KILL "$p" 2>/dev/null; done
  pkill -KILL -f "$shim/docker" 2>/dev/null
  wait "$CREATE_PID" 2>/dev/null
  exists "$C_SWC" && { fail "the box was created although its create was killed"; return 0; }
  exists "$G_SWC" || { fail "the dead create left no gateway to sweep"; return 0; }
  [ -f "$marker" ] || fail "the dead create left no marker"
  # Inside the window it is still left alone: nobody can tell it is dead.
  xsweep "$P_SWA" shell
  exists "$G_SWC" || fail "the sweep removed the gateway while the create window was still open"
  # The window is sixty seconds. The marker is aged past it.
  age_path "$marker" 125
  xsweep "$P_SWA" shell
  exists "$G_SWC" && fail "the gateway of the dead create is still there once the window is over"
  vol_exists "$V_SWC" && fail "its socket volume is still there once the window is over"
  [ ! -e "$CFG_DIR/egress-rendered/$H_SWC" ] || fail "its rendered policy is still there once the window is over"
  [ ! -e "$marker" ] || fail "the stale marker is still there"
  want_eq "$(state_of "$C_SWA") $(state_of "$G_SWA")" "running running" "the box the sweep was launched from and its gateway"
}

# ── Case: the hooks escape ───────────────────────────────────────────────────
c_O14() {
  local hostset="$SBX_HOME/.claude/settings.json" ran="$SBX_TMP/o14-hook-ran" mark="e2e-hook-$RUN_ID" had=0 id0 id1
  image_put candidate || { fail "this tree's image is not here"; return 0; }
  policy_on "$P_HOOK" || { fail "could not save the policy"; return 0; }
  wipe_box "$C_HOOK" "$H_HOOK" "$P_HOOK"
  # One host hook, in the one file a host hook may come from: it keeps what it
  # was handed on stdin. The file as it was goes back when the case ends.
  mkdir -p "$SBX_HOME/.claude"
  if [ -f "$hostset" ]; then had=1; cat "$hostset" > "$SBX_TMP/o14-settings.keep"; fi
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"cat > %s"}]}]}}\n' "$ran" > "$hostset"
  rm -f "$ran"
  # Without the flag the capability is refused and nothing is made.
  xcl "$P_HOOK" --cap hooks run
  want_rc 1 "a caged create with the hooks capability and no escape flag"
  want_has "Egress refused" "the create with the hooks capability and no flag was not refused by the egress gate"
  want_has "the hooks capability runs host commands at times the box picks, which no policy governs." "the refusal of the hooks capability does not say why"
  exists "$C_HOOK" && fail "a box was created with the hooks capability and no escape flag"
  # Manual step 2.20-hooks starts from a caged box that exists and was made
  # without the capability. So does this case: a plain caged box first.
  E2E_CMD_BOUND=420 xcl "$P_HOOK" run
  want_rc 0 "the create of a plain caged box, without the capability"
  x "the box before the escape" box_shape "$C_HOOK"
  case "$OUT" in "running none [v"*) ;; *) fail "there is no plain caged box to launch the escape over: $OUT"; o14_settings_back "$had"; return 0 ;; esac
  id0="$(docker inspect -f '{{.Id}}' "$C_HOOK" 2>/dev/null)"
  # Over that box the capability without the flag is refused and the box is kept.
  xcl "$P_HOOK" --cap hooks shell
  want_rc 1 "a shell with the hooks capability and no escape flag over the caged box"
  want_has "the hooks capability runs host commands at times the box picks, which no policy governs." "the refusal over the caged box does not say why"
  want_eq "$(docker inspect -f '{{.Id}}' "$C_HOOK" 2>/dev/null)" "$id0" "the caged box after the refusal (its id)"
  # The escape, as the manual step types it: the flag and the capability on a
  # bare launch, on a terminal, over the existing box. The capability is a
  # changed config, so the launch says so and asks its one question. A yes
  # recreates the box under the escape. While its session is open the box
  # writes one event to its spool, the host hook runs, then the session is
  # ended from outside.
  CLEAT_EGRESS_ALLOW_HOOKS=1 xpty "$P_HOOK" --answer '[Y/n] =y' --run "Claude launched=e2e-hook-event $C_HOOK $mark $ran" -- --cap hooks
  want_has "Config changed since $C_HOOK was created: its capabilities, environment, or resource limits differ from your current setup" "the launch of the escape over the caged box does not say its config changed"
  want_has "Recreate $C_HOOK now? [Y/n]" "the launch of the escape did not ask to recreate the box"
  want_questions 1 "questions on the launch of the escape"
  want_has "[ptyask] answered: [Y/n]  -> y" "the recreate question was never answered"
  want_order "Recreate $C_HOOK now? [Y/n]" "Recreating container..." "a yes did not start the recreate"
  want_has "Removed $C_HOOK" "the box made without the capability was not removed"
  want_has "Egress:     strict, claim void  ·  " "the launch summary does not say the claim is void"
  want_has "! hooks runs your host commands with box-supplied stdin" "the launch summary does not warn about hooks"
  want_has "[ptyask] ran: Claude launched" "the launch never reached its session"
  # After the session: the report says it again, with nothing denied.
  want_order "Claude launched" "The claim is void for this box   CLEAT_EGRESS_ALLOW_HOOKS=1 was set at create time" "the session-end report does not say the claim is void"
  want_has "A host hook runs host commands at times the box picks." "the session-end report does not say why"
  want_has "Drop the flag and recreate to restore it:  cleat rm && cleat" "the session-end report does not name the way back"
  # The box is a new one and it is caged.
  id1="$(docker inspect -f '{{.Id}}' "$C_HOOK" 2>/dev/null)"
  if [ -z "$id1" ] || [ "$id1" = "$id0" ]; then fail "the yes did not replace the box: its id was '$id0' and is '$id1'"; fi
  x "the hooks box" box_shape "$C_HOOK"
  case "$OUT" in "running none [v"*) ;; *) fail "the hooks box is not up and caged: $OUT"; o14_settings_back "$had"; return 0 ;; esac
  # Why the claim is void, shown and not only said: a command of the host ran
  # on a line the caged box wrote, with the box's bytes on its stdin.
  x "what the host hook was handed" cat "$ran"
  want_has "$mark" "no host command ran on the event the box wrote, so the capability the flag is for does not work under the cage"
  xcl "$P_HOOK" egress status
  # The manual step reads the first three lines of status and no more: the
  # claim-void line opens it, above the gateway row and the shim row.
  OUT="$(printf '%s\n' "$OUT" | head -n 3)"
  want_has "! The claim is void for this box   CLEAT_EGRESS_ALLOW_HOOKS=1 was set at create time" "status does not open with the claim-void line"
  # The cage itself stands: only the claim is void.
  x "a listed host from the hooks box" box_user_sh "$C_HOOK" "curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 30 https://example.com/ 2>&1"
  want_has "http=200 connect=200" "the hooks box does not reach a listed host"
  x "an unlisted host from the hooks box" box_user_sh "$C_HOOK" "curl -sS -o /dev/null -w 'connect=%{http_connect}\n' --max-time 30 https://example.org/ 2>&1"
  want_has "connect=403" "the hooks box is not refused an unlisted host"
  # A launch that does not carry both is refused and the box is kept.
  xpty "$P_HOOK" --stdin-null -- shell
  want_rc 1 "a shell with neither the capability nor the flag"
  want_has "it was created with CLEAT_EGRESS_ALLOW_HOOKS=1 and the hooks capability, and this launch does not have both." "the refusal does not name the escape"
  x "the hooks box after the refusal" box_shape "$C_HOOK"
  case "$OUT" in *" none [v"*) ;; *) fail "the hooks box was not kept as it was: $OUT" ;; esac
  want_eq "$(docker inspect -f '{{.Id}}' "$C_HOOK" 2>/dev/null)" "$id1" "the hooks box after the refusal (its id)"
  xcl "$P_HOOK" rm
  want_has "Removed $C_HOOK." "cleat rm did not remove the hooks box"
  exists "$G_HOOK" && fail "the gateway of the hooks box is still there"
  vol_exists "$V_HOOK" && fail "the socket volume of the hooks box is still there"
  o14_settings_back "$had"
}
o14_settings_back() {                    # <1 when the file was there before>
  local hostset="$SBX_HOME/.claude/settings.json"
  if [ "$1" = 1 ] && [ -f "$SBX_TMP/o14-settings.keep" ]; then cat "$SBX_TMP/o14-settings.keep" > "$hostset"
  else rm -f "$hostset"
  fi
  rm -f "$SBX_TMP/o14-settings.keep" "$SBX_TMP/o14-hook-ran"
}

# ── Case: a reading of the engine, recorded and not judged ───────────────────
c_O15() {
  local base="$SBX_TMP/src15" src phys
  mkdir -p "$base/real" && ln -s "$base/real" "$base/link"
  x "a bind through a symlink" docker create --name "cleat-e2e-src-$$" --network none --entrypoint true \
    --mount "type=bind,source=$base/link,target=/x,readonly" "$E2E_CAND_TAG"
  want_rc 0 "docker create with a bind source that is a symlink"
  src="$(docker inspect -f '{{range .Mounts}}{{.Source}}{{end}}' "cleat-e2e-src-$$" 2>/dev/null)"
  phys="$(cd -P "$base/link" 2>/dev/null && pwd)"
  docker rm -f "cleat-e2e-src-$$" >/dev/null 2>&1
  if [ "$src" = "$base/link" ]; then remark ".Source is the path as given, the link is not resolved"
  elif [ "$src" = "$phys" ]; then remark ".Source is the resolved path"
  else remark ".Source reads $src"
  fi
  [ -n "$src" ] || fail "docker inspect gave no .Source for the bind"
  rm -rf "$base"
}

# ── Case: the sweep and a box somebody is working in ─────────────────────────
# The promise the sweep must never break: a box with Claude Code running in it
# is not stopped, whatever its stamp says. Two things keep it: the marker of
# the session's own terminal and the Claude Code process the engine lists. The
# second half takes the first away by killing the cleat of the session, so the
# process list alone has to hold.
no_proc() { ! pgrep -f "$1" >/dev/null 2>&1; }
c_O16() {
  local hold="$SBX_TMP/o16-hold" open="$SBX_TMP/o16-open" sess
  # The cleat of the session and its watchers, by the whole command line. Not
  # the terminal helper, whose own command line ends in the same words.
  local pat="^[^ ]*bash $CAND_DIR/bin/cleat start\$"
  rm -f "$hold" "$open"
  [ -d "$RUN_DIR/$C_SWB" ] || { fail "the box has no run dir at $RUN_DIR/$C_SWB"; return 0; }
  guard
  # A session in B on a terminal, kept open until the case lets it go. Once
  # Claude Code runs in the box its stamp is moved two hours back.
  ( pty_any "$CLEAT_COPY" "$P_SWB" --keep-open --run "Claude launched=e2e-wait-session $C_SWB && e2e-age $RUN_DIR/$C_SWB 7200 && : > $open; e2e-hold $hold 100; e2e-end-session $C_SWB" -- start > "$LOGS/$CASE_ID.session.out" 2>&1 ) 2>/dev/null &
  sess=$!
  BG_PIDS="$BG_PIDS $sess"
  if ! wait_for 90 test -e "$open"; then
    fail "the session that is to be left alone never opened"
    : > "$hold"; wait "$sess" 2>/dev/null; return 0
  fi
  # The grace is one minute and the stamp says two hours.
  xsweep "$P_SWA" start
  want_not "idle session" "a box with a session open in it was swept"
  want_eq "$(state_of "$C_SWB") $(state_of "$G_SWB")" "running running" "the box with the open session and its gateway"
  # The cleat of that session is killed. The Claude Code it started in the box
  # works on. Only the process list says so now.
  no_proc "$pat" && fail "no cleat process of the open session was found to kill"
  pkill -KILL -f "$pat" 2>/dev/null
  wait_for 10 no_proc "$pat" || fail "the cleat process of the session could not be killed"
  x "Claude Code still runs in the box after its cleat was killed" e2e-wait-session "$C_SWB"
  want_rc 0 "Claude Code was to work on in the box after the cleat process was killed"
  age_path "$RUN_DIR/$C_SWB" 7200
  xsweep "$P_SWA" start
  want_not "idle session" "a box with Claude Code working in it was swept after its cleat was killed"
  want_eq "$(state_of "$C_SWB") $(state_of "$G_SWB")" "running running" "the box Claude Code works in and its gateway, after its cleat was killed"
  : > "$hold"
  wait "$sess" 2>/dev/null
  rm -f "$hold" "$open"
}

# ── Case: the sweep and the box the launch is for ────────────────────────────
# The sweep never stops the box it is launching. For that rule to decide
# anything the box has to be one the sweep would stop: running, nobody in it,
# no terminal's marker, its stamp past the grace. The second half is the
# control. The same box in the same state is stopped when the launch is for
# the other box, so the first half was decided by the rule and by nothing else.
sweepable_shape() {                      # <container> <its run dir>: what the sweep reads of a box
  local claude marks=0 m pid age now
  e2e-has-session "$1"
  case "$?" in 0) claude=runs ;; 1) claude=none ;; *) claude=unread ;; esac
  # A terminal's marker counts while its process lives, as the sweep counts it.
  for m in "$2"/.attached.*; do
    [ -f "$m" ] || continue
    pid="${m##*/.attached.}"
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    kill -0 "$pid" 2>/dev/null && marks=$((marks + 1))
  done
  age="$(python3 -c 'import os,sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$2" 2>/dev/null || printf 0)"
  now="$(date +%s)"
  printf '%s, Claude Code: %s, live terminal markers: %s, stamp past the grace: %s' "$(state_of "$1")" "$claude" "$marks" "$([ "$((now - age))" -ge 60 ] && printf yes || printf no)"
}
c_O17() {
  local dir="$RUN_DIR/$C_SWB" id0 s0 g0 want="running, Claude Code: none, live terminal markers: 0, stamp past the grace: yes"
  [ -d "$dir" ] || { fail "the box has no run dir at $dir"; return 0; }
  # Nobody is in B. A Claude Code an earlier case left there is ended first.
  e2e-has-session "$C_SWB" && e2e-end-session "$C_SWB"
  wait_for 20 no_session "$C_SWB" || { fail "Claude Code still runs in the box that is to be idle"; return 0; }
  age_path "$dir" 125
  want_eq "$(sweepable_shape "$C_SWB" "$dir")" "$want" "the box before its own launch, as the sweep reads it"
  id0="$(docker inspect -f '{{.Id}}' "$C_SWB" 2>/dev/null)"
  s0="$(started_at "$C_SWB")"
  g0="$(started_at "$G_SWB")"
  # The launch of B itself, with the sweep on and a grace of one minute.
  xsweep "$P_SWB" start
  want_has "Egress:     strict  ·  " "the launch did not reach its summary"
  want_not "idle session" "the launch swept the box it was launching"
  want_eq "$(state_of "$C_SWB") $(started_at "$C_SWB")" "running $s0" "the box being launched (state and start time)"
  want_eq "$(docker inspect -f '{{.Id}}' "$C_SWB" 2>/dev/null)" "$id0" "the box being launched (its id)"
  want_eq "$(state_of "$G_SWB") $(started_at "$G_SWB")" "running $g0" "the gateway of the box being launched (state and start time)"
  # The control: the same state again. This time the launch is for the other box.
  age_path "$dir" 125
  want_eq "$(sweepable_shape "$C_SWB" "$dir")" "$want" "the box before the control launch, as the sweep reads it"
  xsweep "$P_SWA" start
  want_has "Stopped 1 idle session" "the control: a launch of the other box did not stop this box, so its own launch was not what kept it"
  want_eq "$(state_of "$C_SWB") $(state_of "$G_SWB")" "exited exited" "the control: the box and its gateway after a launch of the other box"
  want_eq "$(state_of "$C_SWA") $(state_of "$G_SWA")" "running running" "the control: the other box and its gateway"
}
no_session() { e2e-has-session "$1"; [ $? = 1 ]; }

# ── Case: the early part of a create window ──────────────────────────────────
# Manual step 2.28d starts its sweep as soon as the create marker is written,
# before the gateway exists. O12 holds the create later, at the box, when the
# gateway already holds the socket volume. Here the create is held at the
# docker run of its gateway: the marker is fresh, the labelled socket volume
# exists and no container uses it. A volume nobody uses is what the sweep's
# last pass removes, unless a fresh marker says a create is on its way to it.
vol_labels() { docker volume inspect -f '{{index .Labels "sh.cleat.role"}}|{{index .Labels "sh.cleat.gateway-for"}}' "$1" 2>/dev/null || printf 'absent'; }
c_O18() {
  local shim="$SBX_TMP/slow18" marker="$RUN_DIR/$C_SWC/egress/creating"
  rm -f "$shim/rc"
  if ! create_c_held "$shim" "$G_SWC"; then
    fail "the create of the third box never reached the docker run of its gateway"; : > "$shim/go"; wait "$CREATE_PID" 2>/dev/null; return 0
  fi
  # The early window: a fresh marker, the volume with its labels, nothing else.
  [ -f "$marker" ] || fail "the held create wrote no marker at $marker"
  exists "$G_SWC" && fail "the gateway exists already, so the create is not held before it"
  exists "$C_SWC" && fail "the box exists already, so the create is not held before its gateway"
  want_eq "$(vol_labels "$V_SWC")" "egress-sock|$H_SWC" "the socket volume of the held create (its two labels)"
  x "volumes no container uses" docker volume ls --filter dangling=true --filter label=sh.cleat.role=egress-sock --format '{{.Name}}'
  has_line "$V_SWC" || fail "the socket volume of the held create is not listed as unused, so the sweep's volume pass has nothing to decide"
  [ -d "$CFG_DIR/egress-rendered/$H_SWC" ] || fail "the held create has no rendered policy yet"
  # The gateways of A and B run, so the sweep goes through to its volume pass.
  want_eq "$(state_of "$G_SWA") $(state_of "$G_SWB")" "running running" "the two gateways the sweep walks before its volume pass"
  xsweep "$P_SWA" shell
  want_eq "$(vol_labels "$V_SWC")" "egress-sock|$H_SWC" "the socket volume of a create that had not made its gateway yet, after the sweep"
  [ -f "$marker" ] || fail "the sweep removed the marker of a create in flight"
  [ -d "$CFG_DIR/egress-rendered/$H_SWC" ] || fail "the sweep removed the rendered policy of a create in flight"
  : > "$shim/go"
  wait "$CREATE_PID" 2>/dev/null
  OUT="$(strip_ansi < "$LOGS/$CASE_ID.create-c.out")"
  want_eq "$(cat "$shim/rc" 2>/dev/null)" 0 "the exit status of the create the sweep ran beside"
  x "the third box" box_shape "$C_SWC"
  case "$OUT" in "running none [v"*) ;; *) fail "the box whose create the sweep ran beside is not up and caged: $OUT" ;; esac
  want_eq "$(vol_labels "$V_SWC")" "egress-sock|$H_SWC" "the socket volume once the create ended (its two labels)"
  want_eq "$(gw_health "$G_SWC")" healthy "the gateway of the box once the create ended"
  x "its socket directory" box_root_sh "$C_SWC" 'ls /run/cleat-egress'
  want_has "proxy.sock" "the box's socket directory holds no proxy.sock"
  want_has "denials.log" "the box's socket directory holds no denials.log"
  x "a listed host from it" box_user_sh "$C_SWC" "curl -sS -o /dev/null -w 'http=%{http_code} connect=%{http_connect}\n' --max-time 30 https://example.com/ 2>&1"
  want_has "http=200 connect=200" "the box does not reach a listed host"
  [ ! -e "$marker" ] || fail "the create left its marker behind"
  xcl "$P_SWC" rm
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

# A box of the released image, upgraded on a terminal that answers yes. The
# login of the host stands in as a file of the sandbox's ~/.claude, which
# every box mounts. The project's [setup] is approved by this tree's CLI
# after the released box was made, so only a box this tree makes runs it.
c_O19() {
  local id0 id1 spec
  old_make || return 0
  policy_drop
  image_put candidate || { fail "could not put this tree's image under the name"; return 0; }
  printf 'e2e: the host login stands here\n' > "$HOME/.claude/e2e-login-placeholder"
  printf '[setup]\ndate +%%s > /home/coder/.e2e-setup-ran\n' > "$P_OLD/.cleat"
  xcl "$P_OLD" trust --yes
  want_rc 0 "cleat trust --yes of the [setup]"
  id0="$(docker inspect -f '{{.Id}}' "$C_OLD" 2>/dev/null)"
  x "the released box before the yes" box_root_sh "$C_OLD" 'test -e /home/coder/.e2e-setup-ran && echo had-marker || echo no-marker'
  want_has "no-marker" "the released box ran the setup before the yes"
  E2E_PTY_DEADLINE=600 E2E_CMD_BOUND=660 xpty "$P_OLD" --answer '[Y/n] =y' --run "Claude launched=e2e-end-session $C_OLD" -- start
  want_has "Box $C_OLD was made from an older Cleat image" "the box made from the older image was not asked"
  want_has "What was installed or updated in the box goes and its [setup] runs again." "the question does not say the setup runs again"
  want_has "Recreating $C_OLD on the current image." "a yes did not say it recreates the box"
  want_not "Refresh the image" "an image question was asked"
  want_questions 1 "questions when the box is asked"
  want_has "[ptyask] ran: Claude launched" "the launch never reached its session"
  id1="$(docker inspect -f '{{.Id}}' "$C_OLD" 2>/dev/null)"
  [ -n "$id1" ] && [ "$id1" != "$id0" ] || fail "the box was not replaced: $id0 then $id1"
  want_eq "$(box_image "$C_OLD")" "$CAND_ID" "the image the replaced box runs"
  spec="$(docker inspect -f '{{index .Config.Labels "sh.cleat.image-spec"}}' "$C_OLD" 2>/dev/null)"
  want_eq "$spec" "$CLI_SPEC" "the image spec the replaced box carries"
  x "the replaced box after its setup" box_root_sh "$C_OLD" 'test -s /home/coder/.e2e-setup-ran && echo has-marker || echo no-marker'
  want_has "has-marker" "the setup did not run again in the replaced box"
  x "the host login from the replaced box" box_root_sh "$C_OLD" 'cat /home/coder/.claude/e2e-login-placeholder'
  want_has "the host login stands here" "the replaced box does not see the host's Claude home"
  exists "$G_OLD" && fail "a gateway was made for a box with no policy"
  # The next launch off a terminal says nothing of the image.
  xcl "$P_OLD" start
  want_not "older Cleat image" "the replaced box is still named as made from an older image"
  rm -f "$P_OLD/.cleat" "$HOME/.claude/e2e-login-placeholder"
}

# A caged box made from an image one spec older than this tree's, built FROM
# this tree's image with the label alone changed: the relay is there, so the
# caged create takes it. The name goes back to this tree's image before the
# launch on a terminal that answers yes.
c_O20() {
  local id0 id1 older
  wipe_box "$C_SWC" "$H_SWC" "$P_SWC"
  image_put candidate || { fail "this tree's image is not here"; return 0; }
  policy_on "$P_SWC" || { fail "could not save the policy"; return 0; }
  printf 'FROM %s\nLABEL sh.cleat.image-spec=%s\n' "$E2E_CAND_TAG" "$(( CLI_SPEC - 1 ))" \
    | docker build -q -t cleat-e2e-owned:older -f - "$SBX_TMP" > "$LOGS/$CASE_ID.older-build.log" 2>&1 \
    || { fail "could not build the image one spec older"; return 0; }
  older="$(image_id cleat-e2e-owned:older)"
  own_image "$older"
  docker tag cleat-e2e-owned:older cleat:latest >/dev/null 2>&1 || { fail "could not put the older image under the name"; return 0; }
  E2E_CMD_BOUND=420 xcl "$P_SWC" run
  want_rc 0 "cleat run of the caged box on the older image"
  case "$(box_shape "$C_SWC")" in *" none [v"*) ;; *) fail "the box made from the older image is not caged: $(box_shape "$C_SWC")"; return 0 ;; esac
  want_eq "$(docker inspect -f '{{index .Config.Labels "sh.cleat.image-spec"}}' "$C_SWC" 2>/dev/null)" "$(( CLI_SPEC - 1 ))" "the spec the caged box carries"
  id0="$(docker inspect -f '{{.Id}}' "$C_SWC" 2>/dev/null)"
  xcl "$P_SWC" stop
  image_put candidate || { fail "could not put this tree's image back under the name"; return 0; }
  E2E_PTY_DEADLINE=600 E2E_CMD_BOUND=660 xpty "$P_SWC" --answer '[Y/n] =y' --run "Claude launched=e2e-end-session $C_SWC" -- start
  want_has "Box $C_SWC was made from an older Cleat image" "the caged box made from the older image was not asked"
  want_has "Recreating $C_SWC on the current image." "a yes did not say it recreates the box"
  want_questions 1 "questions when the caged box is asked"
  want_has "[ptyask] ran: Claude launched" "the launch never reached its session"
  id1="$(docker inspect -f '{{.Id}}' "$C_SWC" 2>/dev/null)"
  [ -n "$id1" ] && [ "$id1" != "$id0" ] || fail "the caged box was not replaced: $id0 then $id1"
  case "$(box_shape "$C_SWC")" in *" none [v"*) ;; *) fail "the replaced box did not come back caged: $(box_shape "$C_SWC")" ;; esac
  want_eq "$(box_image "$C_SWC")" "$CAND_ID" "the image the replaced caged box runs"
  want_eq "$(gw_health "$G_SWC")" healthy "the gateway of the replaced caged box"
  x "gateways for the box" docker ps -a --filter "label=sh.cleat.gateway-for=$H_SWC" --format '{{.Names}}'
  want_eq "$OUT" "$G_SWC" "containers labelled as this box's gateway"
  wipe_box "$C_SWC" "$H_SWC" "$P_SWC"
  docker rmi cleat-e2e-owned:older >/dev/null 2>&1 || true
}

run_case() {                             # <index>
  local id="${IDS[$1]}" need="${NEEDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_NOTES=""; OUT=""; RC=0
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.gap"
  case "$need" in
    old) if old_ready; then "c_$id"; else fail "the box of the last release could not be made ready for this case"; fi ;;
    duo) if duo_ready; then "c_$id"; else fail "the two caged boxes could not be made ready for this case"; fi ;;
    *) "c_$id" ;;
  esac
  N_RUN=$((N_RUN + 1))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  elif [ "$CASE_GAP" -gt 0 ] && [ -n "$known" ]; then
    word="known"; N_KNOWN=$((N_KNOWN + 1)); tail="known gap $known, expected to fail"
  elif [ "$CASE_GAP" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  else
    word="ok"; N_OK=$((N_OK + 1))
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

i=0
while [ "$i" -lt "${#IDS[@]}" ]; do
  if selected "${IDS[$i]}"; then run_case "$i"; fi
  i=$((i + 1))
done

# ── Teardown and the verdict ─────────────────────────────────────────────────
say ""
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep). The daemon is not as this run found it yet."
else
  teardown
  if [ "$OPT_RMI" = 1 ]; then docker rmi "$E2E_CAND_TAG" "$REL_IMAGE" >/dev/null 2>&1 || true; fi
  inventory after
  say "Teardown: by exact name. Daemon inventory against the start of the run:"
  inventory_check
  if [ "$INV_BAD" = 0 ]; then say "  nothing of this run is left"; fi
fi

say ""
verdict="PASS"
rc=0
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ "$INV_BAD" -gt 0 ]; then verdict="FAIL (objects left behind)"; rc=1; fi
say "$verdict: $N_OK ok, $N_FAIL failed, $N_KNOWN known gaps still open. Cases run: $N_RUN, in $((SECONDS - T_START))s, on $KIND"
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
say "  logs: $LOGS"
exit "$rc"
