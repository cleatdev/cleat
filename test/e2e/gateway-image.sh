#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/gateway-image.sh: the gateway corpus on the interpreter of the
# gateway image itself, not on the Python of the machine.
#
#   ./test/e2e/gateway-image.sh [--image <ref>] [-k <row filter>]...
#
# test/gateway/run.sh runs the corpus on whatever python3 a machine has. The
# gateway runs on the interpreter of its image, which moves when the base of
# docker/gateway moves. This script:
#   1. builds docker/gateway under a name of its own. --image takes a
#      gateway image that exists or can be pulled instead, such as the one
#      the CLI pins. A given image is never removed
#   2. reads the interpreter from the image's Entrypoint, never a version
#      number written here
#   3. builds test/gateway/image/Dockerfile FROM it: the gateway image with
#      bash, openssl and curl laid under it
#   4. checks that every file and link of the gateway image reads the same in
#      that test image, so the interpreter and its libraries are the image's
#   5. runs test/gateway/run.sh there as uid 65532 with no network but the
#      loopback, the 10,000 mutated ClientHellos included
#   6. removes the images it built
#
# The last line is the verdict, as in the other scripts here: PASS:, FAIL:
# or FAIL (setup): when it could not run. Exit 0, 1 or 2 in that order.
#
# It needs a Docker engine and makes two images and short-lived containers of
# its own names on it, nothing else. It runs in a bottle (test/e2e/bottle.sh
# run <name> test/e2e/gateway-image.sh) and on the Linux CI runner.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
ROOT="${CLEAT_E2E_GW_ROOT:-$HOME/.cleat-e2e-gw}"
RUN_ID="$(date -u +%Y%m%d-%H%M%S)-$$"
LOGS="$ROOT/logs/$RUN_ID"
GW_OWN="cleat-e2e-gw-image-$$"
TEST_IMG="cleat-e2e-gw-corpus-$$"

say() { printf '%s\n' "$*"; }
die() { say "FAIL (setup): $*"; exit 2; }

usage() {
  cat <<'EOF'
test/e2e/gateway-image.sh: the gateway corpus on the gateway image's interpreter.

  ./test/e2e/gateway-image.sh [--image <ref>] [-k <row filter>]...

  --image <ref>   test this gateway image instead of a build of docker/gateway
  -k <text>       run only the corpus rows whose name holds the text
  --help

Environment:
  CLEAT_E2E_GW_ROOT   where the logs go, default ~/.cleat-e2e-gw
EOF
}

OPT_IMAGE=""
FILTERS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --image) [ $# -ge 2 ] || die "--image needs an image"; OPT_IMAGE="$2"; shift ;;
    -k) [ $# -ge 2 ] || die "-k needs a text"; FILTERS+=("-k" "$2"); shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
docker info >/dev/null 2>&1 || die "the Docker engine does not answer"
mkdir -p "$LOGS" || die "cannot create $LOGS"

BUILT_GW=0
BUILT_TEST=0
cleanup() {
  if [ "$BUILT_TEST" = 1 ]; then docker rmi -f "$TEST_IMG" >/dev/null 2>&1 || say "  could not remove the image $TEST_IMG"; fi
  if [ "$BUILT_GW" = 1 ]; then docker rmi -f "$GW_OWN" >/dev/null 2>&1 || say "  could not remove the image $GW_OWN"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

say "gateway-image: the gateway corpus on the gateway image's interpreter"
say "  logs: $LOGS"

# 1. The gateway image.
if [ -n "$OPT_IMAGE" ]; then
  GW="$OPT_IMAGE"
  if ! docker image inspect "$GW" >/dev/null 2>&1; then
    docker pull "$GW" > "$LOGS/pull.log" 2>&1 || die "could not pull $GW (see $LOGS/pull.log)"
  fi
  say "  gateway image    $GW (given, left in place)"
else
  GW="$GW_OWN"
  BUILT_GW=1
  docker build -t "$GW" "$REPO/docker/gateway" > "$LOGS/build-gateway.log" 2>&1 \
    || die "docker/gateway did not build (see $LOGS/build-gateway.log)"
  say "  gateway image    built from docker/gateway as $GW"
fi

# 2. Its interpreter, from its own Entrypoint.
ep="$(docker image inspect "$GW" --format '{{json .Config.Entrypoint}}' 2>/dev/null)"
INTERP="$(printf '%s\n' "$ep" | sed -n 's/^\["\(\/[^"]*\)".*$/\1/p')"
[ -n "$INTERP" ] || die "the gateway image names no interpreter in its Entrypoint: $ep"
ver="$(docker run --rm --network none --entrypoint "$INTERP" "$GW" -I -c 'import platform; print(platform.python_version())' 2>&1)" \
  || die "the interpreter $INTERP of the gateway image did not run: $ver"
say "  interpreter      $INTERP (Python $ver)"
# The tools of the test image come from one Debian release and run only on a
# base of the same release.
want="$(sed -n 's/^FROM debian:\([0-9]*\)-slim@.*$/\1/p' "$REPO/test/gateway/image/Dockerfile")"
got="$(docker run --rm --network none --entrypoint "$INTERP" "$GW" -I -c 'import sys
for line in open("/etc/os-release"):
    if line.startswith("VERSION_ID="):
        sys.stdout.write(line.split("=", 1)[1].strip().strip(chr(34)))' 2>&1)"
if [ -z "$want" ] || [ "$got" != "$want" ]; then
  say "  the tools stage of test/gateway/image/Dockerfile moves with the base"
  die "the gateway is Debian ${got:-unknown}, its test tools Debian ${want:-unknown}"
fi

# 3. The test image: the gateway image with the corpus's tools under it.
BUILT_TEST=1
docker build -t "$TEST_IMG" --build-arg "GW_IMAGE=$GW" -f "$REPO/test/gateway/image/Dockerfile" \
  "$REPO/test/gateway/image" > "$LOGS/build-test.log" 2>&1 \
  || die "the test image did not build (see $LOGS/build-test.log)"

# 4. Nothing of the gateway image was replaced in it.
docker run --rm --network none --user 0 -v "$REPO:/src:ro" --entrypoint "$INTERP" "$GW" \
  -I /src/test/gateway/image/files.py walk > "$LOGS/gateway-files.tsv" 2> "$LOGS/gateway-files.err" \
  || die "could not list the files of the gateway image (see $LOGS/gateway-files.err)"
same="$(docker run --rm -i --network none --user 0 -v "$REPO:/src:ro" --entrypoint "$INTERP" "$TEST_IMG" \
  -I /src/test/gateway/image/files.py same < "$LOGS/gateway-files.tsv" 2>&1)"
rc=$?
printf '%s\n' "$same" > "$LOGS/same.log"
say "  $(printf '%s\n' "$same" | tail -n 1)"
if [ "$rc" != 0 ]; then
  printf '%s\n' "$same" | sed 's/^/    /'
  say "FAIL: the test image does not hold the gateway image's files as they are"
  exit 1
fi

# 5. The corpus, through run.sh, on the python3 that resolves to the
# interpreter of the Entrypoint.
rc=0
docker run --rm --network none --user 65532:65532 -e PYTHONDONTWRITEBYTECODE=1 \
  -v "$REPO:/src:ro" -w /src --entrypoint /bin/bash "$TEST_IMG" -c '
    want="$(readlink -f "$1")"; got="$(readlink -f "$(command -v python3)")"; shift
    if [ "$want" != "$got" ]; then echo "python3 is $got, not the interpreter of the gateway, $want"; exit 2; fi
    exec bash test/gateway/run.sh "$@"' _ "$INTERP" ${FILTERS[@]+"${FILTERS[@]}"} > "$LOGS/corpus.log" 2>&1 || rc=$?
grep -E '^(gateway corpus|  FAIL )' "$LOGS/corpus.log" | sed 's/^/  /'
summary="$(grep '^gateway corpus: [0-9]* rows' "$LOGS/corpus.log" | tail -n 1)"
if [ "$rc" = 0 ] && [ -n "$summary" ]; then
  say "PASS: ${summary#gateway corpus: } on $INTERP, Python $ver"
  exit 0
fi
tail -n 40 "$LOGS/corpus.log" | sed 's/^/    /'
say "FAIL: the corpus ended with status $rc on $INTERP, Python $ver"
exit 1
