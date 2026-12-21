#!/usr/bin/env bash
# walk.sh: run one walk of the real bin/cleat by hand and print every frame.
#
#   test/pty/walk.sh [-k] [-g <line>]... [-b <line>]... [-s <seed>]... [-t <tape>] <ROWSxCOLS> [<cleat argument>...] -- <step>...
#
#   test/pty/walk.sh 24x80 egress -- frame 'press:<DOWN><RIGHT>' 'press:<SPACE>' key:q exit
#   test/pty/walk.sh -g 'mode = strict' -g 'pack = npm' 24x80 egress main -- frame key:q exit
#   test/pty/walk.sh -s sessions 24x80 session -- 'wait:rename or delete' asks 'key:<DOWN>' asks key:q exit
#
# It never reaches a real Docker daemon: the docker stub of this checkout is
# first in PATH, DOCKER_HOST names a socket that does not exist (so a missed
# stub fails), HOME is a fresh scratch directory and the command runs in an
# empty project inside it. -g writes one line of a global [egress] section
# before the run and -b one line of the main box's own file. -s plants the
# files of a seed of test/pty/pty.bash first (sessions, accounts). -k keeps
# the scratch directory and prints where it is, so the saved policy can be
# read. -t records the walk as a tape for ptydrive.py replay, ptycheck.py and
# pyte_compare.py. The steps are those of ptydrive.py.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
keep=0
policy=()
box_policy=()
tape=()
seeds=()
while [ $# -gt 0 ]; do
  case "$1" in
    -k) keep=1; shift ;;
    -g) policy+=("$2"); shift 2 ;;
    -b) box_policy+=("$2"); shift 2 ;;
    -s) seeds+=("$2"); shift 2 ;;
    -t) tape=(--tape "$2"); shift 2 ;;
    *) break ;;
  esac
done
if [ $# -lt 1 ]; then
  sed -n '2,17p' "$0"
  exit 2
fi
size="$1"
shift
args=()
while [ $# -gt 0 ] && [ "$1" != "--" ]; do args+=("$1"); shift; done
[ $# -gt 0 ] && shift

scratch="$(mktemp -d "${TMPDIR:-/tmp}/cleat-walk.XXXXXXXX")"
scratch="$(cd "$scratch" && pwd -P)"
if [ "$keep" = 0 ]; then trap 'rm -rf "$scratch"' EXIT; fi
mkdir -p "$scratch/home/.claude" "$scratch/home/.config/cleat" "$scratch/proj" "$scratch/docker_mock"
: > "$scratch/docker_calls"
if [ "${#policy[@]}" -gt 0 ]; then
  printf '%s\n' "[egress]" "${policy[@]}" > "$scratch/home/.config/cleat/config"
fi
if [ "${#box_policy[@]}" -gt 0 ]; then
  # The file of the main box is named after the project's path, the way
  # container_name_for names its container.
  if command -v md5sum >/dev/null 2>&1; then
    hash="$(printf '%s' "$scratch/proj" | md5sum | cut -c1-8)"
  else
    hash="$(printf '%s' "$scratch/proj" | md5 -q | cut -c1-8)"
  fi
  mkdir -p "$scratch/home/.config/cleat/egress-boxes"
  printf '%s\n' "[egress]" "${box_policy[@]}" > "$scratch/home/.config/cleat/egress-boxes/cleat-proj-$hash"
fi
if [ "${#seeds[@]}" -gt 0 ]; then
  # The seeds of the golden scenes, planted in this scratch HOME. A subshell,
  # so nothing of pty.bash stays behind. It wants PROJECT_ROOT and the _md5 of
  # test/setup.bash.
  (
    _md5() { if command -v md5sum >/dev/null 2>&1; then md5sum; else md5 -q; fi; }
    PROJECT_ROOT="$ROOT"
    # shellcheck source=/dev/null
    . "$HERE/pty.bash"
    unset XDG_CONFIG_HOME
    HOME="$scratch/home"
    PROJECT="$scratch/proj"
    DOCKER_MOCK_DIR="$scratch/docker_mock"
    for seed in "${seeds[@]}"; do
      if ! declare -F "pty_seed_$seed" >/dev/null; then
        echo "walk.sh: no seed named $seed in test/pty/pty.bash" >&2
        exit 2
      fi
      "pty_seed_$seed"
    done
  )
fi
# A plain UTF-8 locale first, as test/pty/pty.bash picks it.
all_locales="$(locale -a 2>/dev/null || true)"
utf8=""
for pick in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
  if printf '%s\n' "$all_locales" | grep -x "$pick" >/dev/null; then utf8="$pick"; break; fi
done
if [ -z "$utf8" ]; then
  utf8="$(printf '%s\n' "$all_locales" | grep -iE '\.(utf-?8)$' | head -1 || true)"
fi

rc=0
env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_STATE_HOME -u DOCKER_CONTEXT \
  DOCKER_HOST=unix:///nonexistent-cleat-test.sock \
  PATH="$ROOT/test/fixtures/mock_bin:$PATH" HOME="$scratch/home" \
  LC_ALL="${utf8:-C}" LANG="${utf8:-C}" CLEAT_TRUST_PROJECT=1 CLEAT_NO_INSTALL_CHECK=1 \
  DOCKER_CALLS="$scratch/docker_calls" DOCKER_MOCK_DIR="$scratch/docker_mock" DOCKER_EXIT_CODE=0 \
  python3 "$HERE/ptydrive.py" run --size "$size" --cwd "$scratch/proj" ${tape[@]+"${tape[@]}"} \
  -- "${CLEAT_BIN:-$ROOT/bin/cleat}" ${args[@]+"${args[@]}"} -- "$@" || rc=$?
if [ "$keep" = 1 ]; then
  echo "kept: $scratch (the policy is under home/.config/cleat)"
fi
exit "$rc"
