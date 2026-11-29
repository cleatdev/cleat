#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/bottle.sh: a bottle is a disposable Linux host with its own Docker
# engine, run as one container on the daemon you already have. Everything a
# test does to Docker happens inside it: it may stop the daemon, kill it, walk
# every container and pull any image. Your own boxes never notice.
#
#   bottle.sh run <name> [--keep] <script> [args...]   the whole thing in one
#                                    go: make the bottle, copy this tree in, run
#                                    a script of the tree there, copy its logs
#                                    out, print its verdict, stop the bottle.
#                                    The exit status is the script's. --keep
#                                    leaves the bottle running afterwards
#   bottle.sh build                  build the bottle image from test/e2e/engine
#   bottle.sh up <name>              create and start bottle <name>
#   bottle.sh push <name> <dir> [as] copy the files git tracks under <dir> in as
#                                    /work/<as> (default cli)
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
#   - Only the files git tracks are copied in. A work tree also holds what git
#     ignores (an env file, an editor's settings, a scratch folder) and none of
#     that belongs in a privileged container. A directory that is no git
#     checkout is refused. A file you have not yet added stays behind, which
#     push says. So does a submodule that is not initialized in this checkout,
#     whatever its directory holds.
#   - run stops the bottle when the script has ended, so its memory cap does
#     not sit on your daemon. Its volume keeps the images for the next run.
#   - A Ctrl-C at run is handed to the script inside, which then removes what
#     it made. run waits for that before it ends. When the output of the
#     script ends while it still runs (the docker client was ended some other
#     way), the script is told to end as well.
#
# Environment:
#   BOTTLE_MEM     memory cap of a new bottle (default 3g. The 80 cases of
#                  egress-real.sh want 6g)
#   BOTTLE_CPUS    CPU cap of a new bottle (default 4)
#   BOTTLE_IMAGE   use this image and never build one
#   BOTTLE_KEEP    1: run leaves the bottle running, like --keep
#   BOTTLE_LOGS    where run puts what it copies out (default: a directory
#                  under TMPDIR, printed at the end)
#
# Written for bash 3.2 and BSD tar (a Mac shell) as well as bash 5 and GNU tar
# (a Linux shell or a Cleat box). The inside of the bottle is always Linux.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
ENGINE_DIR="$SELF_DIR/engine"
ENGINE_DRIVER="$SELF_DIR/lib/engine-bottle.sh"
MEM="${BOTTLE_MEM:-3g}"
CPUS="${BOTTLE_CPUS:-4}"
LABEL="mt.bottle"

die() { printf 'bottle: %s\n' "$*" >&2; exit 2; }

usage() { awk 'NR < 3 { next } /^# WHAT KEEPS/ { exit } { print }' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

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
  case "${1:-}" in ""|*[!abcdefghijklmnopqrstuvwxyz0123456789]*) die "a bottle name is lowercase letters and digits" ;; esac
  [ "${#1}" -le 12 ] || die "a bottle name has at most 12 characters"
  printf 'mtbottle-%s' "$1"
}

there() { docker inspect "$1" >/dev/null 2>&1; }
mine() {
  [ "$(docker inspect -f "{{index .Config.Labels \"$LABEL\"}}" "$1" 2>/dev/null)" = 1 ] \
    || die "$1 does not exist or is not a bottle (no label $LABEL=1). Nothing was done to it."
}

# The inner docker info runs under a bound of its own: an engine that was left
# stopped in the middle of a freeze takes the question and never answers.
wait_engine() {
  local i=0
  while [ "$i" -lt 90 ]; do
    docker exec "$1" timeout 10 docker info >/dev/null 2>&1 && return 0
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

do_up() {                                # <container> [again]
  local c="$1" again="${2:-}" img was have=0
  if there "$c"; then
    have=1
    mine "$c"
    # A bottle made from another image than the one this tree asks for: an
    # edit of test/e2e/engine must reach the next run. run makes the bottle
    # again, because nothing in a bottle outlives a run but its volume, which
    # is kept with the images inside. up only says so: somebody may be at work
    # in there.
    img="$(image_name)"
    was="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)"
    if [ "$was" != "$img" ]; then
      if [ "$again" = again ]; then
        printf 'bottle: %s was made from %s. Making it again from %s (its volume is kept)\n' "$c" "${was:-an unknown image}" "$img" >&2
        docker rm -f "$c" >/dev/null || die "could not remove $c"
        have=0
      else
        printf 'bottle: %s was made from %s, not from %s which this tree asks for. It is used as it is. A run makes it again, so does down then up\n' "$c" "${was:-an unknown image}" "$img" >&2
      fi
    fi
  fi
  if [ "$have" = 1 ]; then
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

# The files git tracks under <dir> that are there now, NUL separated. The
# submodules come along (the unit suite needs its bats). A file that is tracked
# and deleted in the work tree is left out, so tar never trips on it.
#
# A directory in that list is a submodule git did not walk into, because it is
# not initialized in this checkout. Its directory may still hold files (a copy
# of a tree, a restore from a backup) and git cannot say which of them are
# tracked. tar would take all of them, so the directory is left out and named.
tracked_files() {                        # <dir>
  git -C "$1" ls-files -z --recurse-submodules 2>/dev/null | (
    cd "$1" || exit 1
    while IFS= read -r -d '' f; do
      if [ -d "$f" ] && [ ! -L "$f" ]; then
        printf 'bottle: %s is a submodule that is not initialized here, so git cannot say which of its files are tracked. Nothing of it was copied (git submodule update --init sends it)\n' "$f" >&2
        continue
      fi
      if [ -e "$f" ] || [ -L "$f" ]; then printf '%s\0' "$f"; fi
    done
  )
}

# Refuses a directory that is no git checkout: with nothing to say which files
# are the project's, everything would go, an env file with a token included.
want_checkout() {                        # <dir>
  local why
  command -v git >/dev/null 2>&1 || die "refused: git is not on PATH. Only the files git tracks are copied into a bottle, so git has to say which they are."
  if ! why="$(git -C "$1" rev-parse --is-inside-work-tree 2>&1)" || [ "$why" != true ]; then
    die "refused: $1 is not a git checkout, so nothing says which of its files are the project's.
  Only the files git tracks are copied into a bottle. Nothing was copied.
  git said: $(printf '%s' "$why" | head -n 1)"
  fi
  # git must also be able to say which they are. A listing that failed would
  # send nothing, or half a tree, with no word.
  git -C "$1" ls-files -z --recurse-submodules >/dev/null 2>&1 \
    || die "refused: git could not list the files it tracks under $1 (git ls-files --recurse-submodules failed). Nothing was copied."
}

do_push() {
  local c="$1" src="$2" as="$3" left n
  case "$as" in ""|.|..|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*) die "bad destination name: $as" ;; esac
  [ -d "$src" ] || die "no such directory: $src"
  want_checkout "$src"
  docker exec "$c" sh -c "rm -rf '/work/$as' && mkdir -p '/work/$as' && chown dev:dev '/work/$as'" \
    || die "could not prepare /work/$as in $c"
  # COPYFILE_DISABLE keeps a Mac's tar from adding ._ files. The reading side
  # is GNU tar, told not to complain about the header keys a Mac's tar writes.
  # --no-recursion: tar takes the names it is given and never what lies under
  # one of them, so nothing reaches the bottle that the list does not name.
  tracked_files "$src" \
    | COPYFILE_DISABLE=1 tar -C "$src" --no-recursion --null -T - -cf - \
    | docker exec -i -u dev "$c" tar --warning=no-unknown-keyword -xf - -C "/work/$as" \
    || die "the copy into $c failed"
  # What git does not track and does not ignore either is most likely a new
  # file somebody forgot to add. It stayed behind, so say so.
  left="$(git -C "$src" ls-files --others --exclude-standard 2>/dev/null | head -n 200)"
  if [ -n "$left" ]; then
    n="$(printf '%s\n' "$left" | grep -c .)"
    printf 'bottle: %s file(s) git does not track stayed behind (git add them to send them): %s\n' \
      "$n" "$(printf '%s\n' "$left" | head -n 5 | tr '\n' ' ')" >&2
  fi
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
    case "$s" in ""|*[!0123456789]*) die "pause needs a number of seconds" ;; esac
    # Whatever ends this script, the bottle goes on. The traps are set before
    # the pause, so no signal can land between the two and leave it paused. The
    # sleep runs beside the shell, because bash holds a trap back until a
    # command in front ends.
    sp=""
    trap '[ -z "$sp" ] || kill "$sp" 2>/dev/null; docker unpause "$c" >/dev/null 2>&1' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    docker pause "$c" >/dev/null || { trap - EXIT; die "could not pause $c"; }
    sleep "$s" &
    sp=$!
    wait "$sp"
    trap - EXIT INT TERM HUP
    docker unpause "$c" >/dev/null || die "could not unpause $c" ;;

  run)
    keep="${BOTTLE_KEEP:-0}"
    if [ "${1:-}" = --keep ]; then keep=1; shift; fi
    [ $# -ge 1 ] || die "run needs a script of this tree, such as test/e2e/egress-real.sh"
    script="$1"
    shift
    case "$script" in /*|*..*) die "run takes a path inside this tree, relative to its root: $script" ;; esac
    [ -f "$REPO/$script" ] || die "no such script in this tree: $script"
    want_checkout "$REPO"
    git -C "$REPO" ls-files --error-unmatch -- "$script" >/dev/null 2>&1 \
      || die "refused: git does not track $script, so it would not arrive in the bottle. git add it first."
    stamp="$(date -u +%Y%m%d-%H%M%S)"
    out_dir="${BOTTLE_LOGS:-${TMPDIR:-/tmp}/cleat-bottle}/${c#mtbottle-}/$stamp"
    # One run at a time in a bottle. Asked before anything is done to it: the
    # steps below may make the bottle again and they empty /work/cli, both
    # under the script that runs there. A bottle that is stopped, or not there
    # yet, holds no run.
    in_pid="/tmp/cleat-bottle-run.pid"
    if there "$c"; then
      mine "$c"
      if docker exec "$c" sh -c 'p="$(cat "$1" 2>/dev/null)"; case "$p" in ""|*[!0-9]*) exit 1 ;; esac; kill -0 "$p" 2>/dev/null' _ "$in_pid" 2>/dev/null; then
        die "refused: an earlier run is still going in $c. Wait for it, or end it: $0 root ${c#mtbottle-} 'kill -TERM -- -\$(cat $in_pid)'"
      fi
    fi
    mkdir -p "$out_dir" || die "cannot create $out_dir"
    do_up "$c" again
    mine "$c"
    do_push "$c" "$REPO" cli
    printf 'bottle: running %s in %s\n' "$script" "$c"
    # The script runs beside this shell, so a signal is acted on at once (bash
    # holds a trap back until a command in front ends). It leaves its process
    # id in the bottle. A Ctrl-C or a TERM here is sent on to its whole process
    # group, as root, because a script that stops an engine runs part of itself
    # under sudo. Then this waits for the script to remove what it made.
    sig=""
    lost=0
    hand_over() {                        # <signal name>
      docker exec "$c" /bin/bash -c 'p="$(cat "$1" 2>/dev/null)"; case "$p" in ""|*[!0-9]*) exit 0 ;; esac
        if [ "$(ps -o pgid= -p "$p" 2>/dev/null | tr -d " ")" = "$p" ]; then kill -"$2" -- "-$p"; else kill -"$2" "$p"; fi' \
        _ "$in_pid" "$1" >/dev/null 2>&1
    }
    going() {
      docker exec "$c" sh -c 'p="$(cat "$1" 2>/dev/null)"; case "$p" in ""|*[!0-9]*) exit 1 ;; esac; kill -0 "$p" 2>/dev/null' _ "$in_pid" 2>/dev/null
    }
    # shellcheck disable=SC2317
    # (The traps below call it, which shellcheck reads as code nobody reaches.)
    forward() {                          # <signal name>
      sig="$1"
      printf '\nbottle: %s received. Handing it to the script in %s and waiting for it to clean up\n' "$1" "$c" >&2
      hand_over "$1"
    }
    trap 'forward INT' INT
    trap 'forward TERM' TERM HUP
    (
      docker exec -i -u dev -e HOME=/home/dev -w /work/cli "$c" /bin/bash -c \
        'echo $$ > "$1"; shift; exec /bin/bash "$@"' _ "$in_pid" "./$script" "$@" </dev/null 2>&1 \
        | tee "$out_dir/run.out"
      exit "${PIPESTATUS[0]}"
    ) &
    runner=$!
    wait "$runner"
    rc=$?
    # The output ended and no signal was seen here, yet the script still runs
    # in the bottle: something ended the docker client that this shell could
    # not trap. A Ctrl-C does that when the shell was started with that signal
    # ignored, as the background job of another script is. A connection to the
    # daemon that dropped does the same. The script must not go on alone with
    # an engine it stops and freezes, so it is told to end.
    if [ -z "$sig" ] && going; then
      lost=1
      printf '\nbottle: the output of the script in %s ended while it still runs there. Telling it to end and waiting for it to clean up\n' "$c" >&2
      hand_over TERM
    fi
    if [ -n "$sig" ] || [ "$lost" = 1 ]; then
      # The wait above was cut short. The script is given five minutes to
      # end: its teardown starts the engine again and removes a box.
      wait "$runner" 2>/dev/null
      i=0
      while [ "$i" -lt 300 ] && going; do
        sleep 1
        i=$((i + 1))
      done
      [ "$i" -lt 300 ] || printf 'bottle: the script in %s is still going after five minutes. End it: %s down %s\n' "$c" "$0" "${c#mtbottle-}" >&2
      case "$sig" in INT) rc=130 ;; "") rc=2 ;; *) rc=143 ;; esac
    fi
    trap - INT TERM HUP
    docker exec "$c" rm -f "$in_pid" >/dev/null 2>&1
    # The script names its evidence on a line "  logs: <dir>". The last one counts.
    in_logs="$(sed -n 's/^ *logs: *\(\/[A-Za-z0-9/._-]*\) *$/\1/p' "$out_dir/run.out" | tail -n 1)"
    if [ -n "$in_logs" ] && docker exec "$c" test -d "$in_logs"; then
      do_pull "$c" "$in_logs" "$out_dir"
    else
      printf 'bottle: the script named no logs directory, so only its output was kept\n'
    fi
    # The last line of a case script starts PASS: or FAIL:. Some name what
    # went wrong around the cases in brackets first: FAIL (setup): and
    # FAIL (objects left behind): are endings of egress-real.sh.
    verdict="$(grep -E '^(PASS|FAIL)( \([a-z ]*\))?:' "$out_dir/run.out" | tail -n 1)"
    printf '\n'
    if [ -n "$sig" ]; then
      printf 'bottle %s, %s: STOPPED by %s before its verdict\n' "${c#mtbottle-}" "$script" "$sig"
    elif [ "$lost" = 1 ]; then
      printf 'bottle %s, %s: STOPPED before its verdict. Its output ended while it still ran, so it was told to end\n' "${c#mtbottle-}" "$script"
    elif [ -n "$verdict" ]; then
      printf 'bottle %s, %s: %s\n' "${c#mtbottle-}" "$script" "$verdict"
    else
      printf 'bottle %s, %s: NO VERDICT. The script printed no PASS: or FAIL: line and ended with status %s\n' \
        "${c#mtbottle-}" "$script" "$rc"
      [ "$rc" != 0 ] || rc=2
    fi
    printf '  kept on this machine: %s\n' "$out_dir"
    if [ "$keep" = 1 ]; then
      printf '  the bottle stays up (--keep). Remove it: %s down %s\n' "$0" "${c#mtbottle-}"
    else
      # A bottle left running keeps its memory cap on this daemon for nothing.
      docker stop -t 20 "$c" >/dev/null 2>&1 || printf 'bottle: could not stop %s\n' "$c" >&2
      printf '  the bottle is stopped and its volume keeps the images for the next run. Remove both: %s down %s\n' "$0" "${c#mtbottle-}"
    fi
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
