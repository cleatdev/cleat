#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/bottle.sh: a bottle is a disposable Linux host with its own Docker
# engine, run as one container on the daemon you already have. Everything a
# test does to Docker happens inside it: it may stop the daemon, kill it, walk
# every container and pull any image. Your own boxes never notice.
#
#   bottle.sh run <name> <script> [args...]   the whole thing in one go: make
#                                    the bottle, copy this tree in, run a script
#                                    of the tree there, copy its logs out, print
#                                    its verdict. The exit status is the script's
#   bottle.sh build                  build the bottle image from test/e2e/engine
#   bottle.sh up <name>              create and start bottle <name>
#   bottle.sh push <name> <dir> [as] copy a tree in as /work/<as> (default cli)
#   bottle.sh seed <name> [image]    copy an image this daemon holds into the
#                                    bottle (default cleat-mtval), which saves
#                                    the harness its build there
#   bottle.sh exec <name> <cmd>      run a bash command line as user dev in /work
#   bottle.sh root <name> <cmd>      the same as root
#   bottle.sh pull <name> <path> <destdir>    copy a path out
#   bottle.sh engine <name> <verb>   stop, crash, start, state, freeze <secs> or
#                                    describe: what lib/engine-bottle.sh does to
#                                    the engine inside. The bottle itself stays up
#   bottle.sh pause <name> <secs>    pause the whole bottle for a while, the
#                                    test script in it included
#   bottle.sh down <name>            remove the bottle and its volume
#   bottle.sh ls                     list bottles
#
# Example, the real-engine harness and the engine cases, from a Mac or a box:
#   ./test/e2e/bottle.sh run e2e test/e2e/egress-real.sh --assume-validated
#   ./test/e2e/bottle.sh run e2e test/e2e/egress-engine.sh --assume-validated
# (--assume-validated because the engine inside a bottle reads as engine-linux,
# which cleat has not validated. The harness says so in its header.)
#
# WHAT KEEPS YOUR DAEMON SAFE
#   - A bottle gets no host mount and no published port. Its only storage is a
#     named volume of its own for the inner /var/lib/docker.
#   - It is capped: memory (BOTTLE_MEM, default 3g), CPUs and process count.
#   - Every verb that touches a container first checks the label mt.bottle=1
#     on it and refuses anything else. down removes that one container and
#     that one volume by exact name. Nothing here prunes.
#   - It is privileged, because an engine cannot run otherwise. That is why it
#     holds nothing of yours: treat what runs inside as able to reach the VM
#     your daemon runs in. Run only this repository's tests there.
#
# Environment:
#   BOTTLE_MEM     memory cap of a new bottle (default 3g. The 80 cases of
#                  egress-real.sh want 6g)
#   BOTTLE_CPUS    CPU cap of a new bottle (default 4)
#   BOTTLE_IMAGE   use this image and never build one
#   BOTTLE_LOGS    where run puts what it copies out (default: a directory
#                  under TMPDIR, printed at the end)
#
# Written for bash 3.2 and BSD tar (a Mac shell) as well as bash 5 and GNU tar
# (a Linux shell or a Cleat box). The inside of the bottle is always Linux.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
ENGINE_DIR="$SELF_DIR/engine"
ENGINE_DRIVER="$SELF_DIR/lib/engine-bottle.sh"
MEM="${BOTTLE_MEM:-3g}"
CPUS="${BOTTLE_CPUS:-4}"
LABEL="mt.bottle"

die() { printf 'bottle: %s\n' "$*" >&2; exit 2; }

usage() { sed -n '3,33p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

hash_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-64
  else cksum | tr -d ' \t'
  fi
}

# The image is named for what it was built from, so an edit of test/e2e/engine
# is a new image and never a stale one.
image_name() {
  if [ -n "${BOTTLE_IMAGE:-}" ]; then printf '%s' "$BOTTLE_IMAGE"; return 0; fi
  [ -f "$ENGINE_DIR/Dockerfile" ] || die "no $ENGINE_DIR/Dockerfile"
  printf 'cleat-e2e-engine:%s' "$(cat "$ENGINE_DIR/Dockerfile" "$ENGINE_DIR/engine-init" | hash_stdin | cut -c1-12)"
}

cname() {
  case "${1:-}" in ""|*[!a-z0-9]*) die "a bottle name is lowercase letters and digits" ;; esac
  [ "${#1}" -le 12 ] || die "a bottle name has at most 12 characters"
  printf 'mtbottle-%s' "$1"
}

there() { docker inspect "$1" >/dev/null 2>&1; }
mine() {
  [ "$(docker inspect -f "{{index .Config.Labels \"$LABEL\"}}" "$1" 2>/dev/null)" = 1 ] \
    || die "$1 does not exist or is not a bottle (no label $LABEL=1). Nothing was done to it."
}

wait_engine() {
  local i=0
  while [ "$i" -lt 90 ]; do
    docker exec "$1" docker info >/dev/null 2>&1 && return 0
    sleep 1
    i=$((i + 1))
  done
  die "the engine inside $1 did not come up in 90 s"
}

do_build() {
  local img
  img="$(image_name)"
  if [ -n "${BOTTLE_IMAGE:-}" ]; then
    docker image inspect "$img" >/dev/null 2>&1 || die "BOTTLE_IMAGE=$img is not on this daemon"
    return 0
  fi
  docker image inspect "$img" >/dev/null 2>&1 && return 0
  printf 'bottle: building %s from %s (about a minute)\n' "$img" "$ENGINE_DIR" >&2
  docker build -q -t "$img" --label "$LABEL-image=1" "$ENGINE_DIR" >/dev/null \
    || die "the image build failed. Run it by hand to see why: docker build $ENGINE_DIR"
}

do_up() {
  local c="$1" img
  if there "$c"; then
    mine "$c"
    docker start "$c" >/dev/null || die "could not start $c"
  else
    do_build
    img="$(image_name)"
    # No -v of a host path and no -p, on purpose. The named volume is the
    # inner engine's own storage, which cannot sit on the container's layer.
    docker volume inspect "$c-data" >/dev/null 2>&1 \
      || docker volume create --label "$LABEL=1" "$c-data" >/dev/null || die "could not create the volume $c-data"
    docker run -d --init --name "$c" --hostname "$c" --privileged --label "$LABEL=1" \
      --memory "$MEM" --cpus "$CPUS" --pids-limit 8192 \
      -v "$c-data:/var/lib/docker" "$img" >/dev/null || die "could not create $c"
  fi
  wait_engine "$c"
  docker exec "$c" sh -c 'mkdir -p /work && chown dev:dev /work' || die "could not prepare /work in $c"
}

do_push() {
  local c="$1" src="$2" as="$3"
  case "$as" in ""|.|..|*[!A-Za-z0-9._-]*) die "bad destination name: $as" ;; esac
  [ -d "$src" ] || die "no such directory: $src"
  docker exec "$c" sh -c "rm -rf '/work/$as' && mkdir -p '/work/$as' && chown dev:dev '/work/$as'" \
    || die "could not prepare /work/$as in $c"
  # COPYFILE_DISABLE keeps a Mac's tar from adding ._ files. The reading side
  # is GNU tar, told not to complain about the header keys a Mac's tar writes.
  COPYFILE_DISABLE=1 tar -C "$src" --exclude=.git --exclude=.test-suite.lock -cf - . \
    | docker exec -i -u dev "$c" tar --warning=no-unknown-keyword -xf - -C "/work/$as" \
    || die "the copy into $c failed"
}

do_pull() {
  local c="$1" p="$2" d="$3"
  case "$p" in /*) ;; *) die "pull needs an absolute path inside the bottle: $p" ;; esac
  mkdir -p "$d" || die "cannot create $d"
  docker exec "$c" tar -C "$(dirname "$p")" -cf - "$(basename "$p")" | tar -xf - -C "$d" \
    || die "the copy out of $c failed"
}

verb="${1:-}"
[ -n "$verb" ] || { usage >&2; exit 2; }
shift
case "$verb" in
  -h|--help|help) usage; exit 0 ;;
esac
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"

case "$verb" in
  ls)
    docker ps -a --filter "label=$LABEL=1" --format '{{.Names}}  {{.Status}}'
    exit 0 ;;
  build)
    do_build
    printf '%s\n' "$(image_name)"
    exit 0 ;;
esac

c="$(cname "${1:-}")" || exit 2
shift

case "$verb" in
  up)
    [ $# -eq 0 ] || die "up takes a name and nothing else"
    do_up "$c"
    printf '%s up\n' "$c" ;;

  push)
    mine "$c"
    [ $# -ge 1 ] || die "push needs a directory"
    do_push "$c" "$1" "${2:-cli}" ;;

  seed)
    mine "$c"
    img="${1:-cleat-mtval}"
    docker image inspect "$img" >/dev/null 2>&1 || die "this daemon holds no image $img"
    docker save "$img" | docker exec -i "$c" docker load || die "the image copy into $c failed" ;;

  exec)
    mine "$c"
    docker exec -i -u dev -e HOME=/home/dev -w /work "$c" bash -c "$*" ;;

  root)
    mine "$c"
    docker exec -i -w /work "$c" bash -c "$*" ;;

  pull)
    mine "$c"
    [ $# -ge 2 ] || die "pull needs a path and a destination directory"
    do_pull "$c" "$1" "$2" ;;

  engine)
    mine "$c"
    [ $# -ge 1 ] || die "engine needs a verb: stop, crash, start, state, freeze <secs> or describe"
    [ -f "$ENGINE_DRIVER" ] || die "the driver is missing: $ENGINE_DRIVER"
    docker exec -i "$c" /bin/bash -s -- "$@" < "$ENGINE_DRIVER" ;;

  pause)
    mine "$c"
    s="${1:-}"
    case "$s" in ""|*[!0-9]*) die "pause needs a number of seconds" ;; esac
    docker pause "$c" >/dev/null || die "could not pause $c"
    # Whatever ends this script, the bottle goes on. The sleep runs beside
    # the shell, because bash holds a trap back until a command in front ends.
    sp=""
    trap 'kill "$sp" 2>/dev/null; docker unpause "$c" >/dev/null 2>&1' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    sleep "$s" &
    sp=$!
    wait "$sp"
    trap - EXIT INT TERM HUP
    docker unpause "$c" >/dev/null || die "could not unpause $c" ;;

  run)
    [ $# -ge 1 ] || die "run needs a script of this tree, such as test/e2e/egress-real.sh"
    script="$1"
    shift
    case "$script" in /*|*..*) die "run takes a path inside this tree, relative to its root: $script" ;; esac
    [ -f "$REPO/$script" ] || die "no such script in this tree: $script"
    stamp="$(date -u +%Y%m%d-%H%M%S)"
    out_dir="${BOTTLE_LOGS:-${TMPDIR:-/tmp}/cleat-bottle}/${c#mtbottle-}/$stamp"
    mkdir -p "$out_dir" || die "cannot create $out_dir"
    do_up "$c"
    mine "$c"
    do_push "$c" "$REPO" cli
    printf 'bottle: running %s in %s\n' "$script" "$c"
    docker exec -i -u dev -e HOME=/home/dev -w /work/cli "$c" /bin/bash "./$script" "$@" </dev/null 2>&1 \
      | tee "$out_dir/run.out"
    rc="${PIPESTATUS[0]}"
    # The script names its evidence on a line "  logs: <dir>". The last one counts.
    in_logs="$(sed -n 's/^ *logs: *\(\/[A-Za-z0-9/._-]*\) *$/\1/p' "$out_dir/run.out" | tail -n 1)"
    if [ -n "$in_logs" ] && docker exec "$c" test -d "$in_logs"; then
      do_pull "$c" "$in_logs" "$out_dir"
    else
      printf 'bottle: the script named no logs directory, so only its output was kept\n'
    fi
    verdict="$(grep -E '^(PASS|FAIL):' "$out_dir/run.out" | tail -n 1)"
    printf '\n'
    if [ -n "$verdict" ]; then
      printf 'bottle %s, %s: %s\n' "${c#mtbottle-}" "$script" "$verdict"
    else
      printf 'bottle %s, %s: NO VERDICT. The script printed no PASS: or FAIL: line and ended with status %s\n' \
        "${c#mtbottle-}" "$script" "$rc"
      [ "$rc" != 0 ] || rc=2
    fi
    printf '  kept on this machine: %s\n' "$out_dir"
    printf '  the bottle stays up for the next run. Remove it: %s down %s\n' "$0" "${c#mtbottle-}"
    exit "$rc" ;;

  down)
    was=0
    if there "$c"; then
      mine "$c"
      docker rm -f "$c" >/dev/null || die "could not remove $c"
      was=1
    fi
    # The volume goes only when it is a bottle's: the one the container just
    # removed was using, or one that carries the label.
    if [ "$was" = 1 ] || [ "$(docker volume inspect -f "{{index .Labels \"$LABEL\"}}" "$c-data" 2>/dev/null)" = 1 ]; then
      docker volume rm "$c-data" >/dev/null 2>&1 || true
    fi
    printf '%s removed\n' "$c" ;;

  *) die "unknown verb: $verb (see --help)" ;;
esac
