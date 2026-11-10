#!/usr/bin/env bash
# walk.sh: run one walk of the real bin/cleat by hand and print every frame.
#
#   test/pty/walk.sh [-k] [-g <policy line>]... <ROWSxCOLS> [<cleat argument>...] -- <step>...
#
#   test/pty/walk.sh 24x80 egress -- frame 'press:<DOWN><RIGHT>' 'press:<SPACE>' key:q exit
#   test/pty/walk.sh -g 'mode = strict' -g 'pack = npm' 24x80 egress main -- frame key:q exit
#
# It never reaches a real Docker daemon: the docker stub of this checkout is
# first in PATH, HOME is a fresh scratch directory and the command runs in an
# empty project inside it. -g writes one line of a global [egress] section
# before the run. -k keeps the scratch directory and prints where it is, so
# the saved policy can be read. The steps are those of ptydrive.py.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
keep=0
policy=()
while [ $# -gt 0 ]; do
  case "$1" in
    -k) keep=1; shift ;;
    -g) policy+=("$2"); shift 2 ;;
    *) break ;;
  esac
done
if [ $# -lt 1 ]; then
  sed -n '2,13p' "$0"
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
utf8="$(locale -a 2>/dev/null | grep -iE '\.(utf-?8)$' | head -1 || true)"

rc=0
env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_STATE_HOME \
  PATH="$ROOT/test/fixtures/mock_bin:$PATH" HOME="$scratch/home" \
  LC_ALL="${utf8:-C}" LANG="${utf8:-C}" CLEAT_TRUST_PROJECT=1 \
  DOCKER_CALLS="$scratch/docker_calls" DOCKER_MOCK_DIR="$scratch/docker_mock" DOCKER_EXIT_CODE=0 \
  python3 "$HERE/ptydrive.py" run --size "$size" --cwd "$scratch/proj" \
  -- "${CLEAT_BIN:-$ROOT/bin/cleat}" ${args[@]+"${args[@]}"} -- "$@" || rc=$?
if [ "$keep" = 1 ]; then
  echo "kept: $scratch (the policy is under home/.config/cleat)"
fi
exit "$rc"
