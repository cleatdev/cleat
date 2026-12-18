#!/usr/bin/env bash
# golden.sh: the golden frames of the screens, by one command each.
#
#   test/pty/golden.sh check     walk every scene and compare with test/pty/golden
#   test/pty/golden.sh update    walk every scene and rewrite test/pty/golden:
#                                the frames, the list of characters, the list
#                                of key hints and the gallery
#   test/pty/golden.sh review    one page with only the frames that differ from
#                                the last commit, the old beside the new
#   test/pty/golden.sh gallery   build the gallery again from the files as they are
#
# The walks run through bats with the docker stub and a scratch HOME, as the
# suite runs them. Nothing here reaches a Docker daemon. bash 3.2 safe.
# update takes the suite's lock: it must not run beside ./test.sh.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
GOLDEN="$HERE/golden"
BATS="$ROOT/test/bats/bin/bats"
SCREENS="$ROOT/test/unit/pty_screens.bats"

usage() {
  sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

gallery() {
  python3 "$HERE/ptygold.py" gallery "$GOLDEN" > "$GOLDEN/gallery.html.new"
  mv "$GOLDEN/gallery.html.new" "$GOLDEN/gallery.html"
}

case "${1:-}" in
  check)
    exec "$BATS" "$SCREENS"
    ;;
  update)
    # The suite's lock: a suite run beside this would read files half written,
    # and the mutation harness would have these walks read a broken bin/cleat.
    _CLEAT_TEST_LOCK_ROOT="$ROOT"
    # shellcheck source=/dev/null
    . "$ROOT/test/lib/testlock.sh"
    _take_test_lock "the golden frame update"
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/cleat-golden.XXXXXXXX")"
    trap 'rm -rf "$tmp"; _drop_test_lock' EXIT
    # Only the tests that hold a golden file write one. A walk that fails or
    # breaks a rule fails its test here too. Then nothing is replaced. Not
    # the tests that read the golden files of the last update (the walk
    # with a drain before every key read, the manual test's expressions):
    # they would hold every change of a frame against the old frames.
    if ! PTY_GOLDEN_WRITE="$tmp" "$BATS" --filter 'draws its golden frames( in every window)?$|characters outside ASCII|key hints of every screen' "$SCREENS"; then
      echo "golden.sh: a walk failed, so test/pty/golden is as it was" >&2
      exit 1
    fi
    if ! ls "$tmp"/*.txt >/dev/null 2>&1; then
      echo "golden.sh: the walks wrote no frame, so test/pty/golden is as it was" >&2
      exit 1
    fi
    mkdir -p "$GOLDEN"
    rm -f "$GOLDEN"/*.txt "$GOLDEN"/glyphs.list "$GOLDEN"/keys.list
    cp "$tmp"/*.txt "$GOLDEN"/
    if [ -f "$tmp/glyphs.list" ]; then cp "$tmp/glyphs.list" "$GOLDEN/glyphs.list"; fi
    if [ -f "$tmp/keys.list" ]; then cp "$tmp/keys.list" "$GOLDEN/keys.list"; fi
    gallery
    echo "golden.sh: wrote $(find "$GOLDEN" -name '*.txt' | wc -l | tr -d ' ') files and the gallery. Read: test/pty/golden.sh review"
    ;;
  gallery)
    gallery
    echo "golden.sh: wrote test/pty/golden/gallery.html"
    ;;
  review)
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/cleat-golden.XXXXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    mkdir -p "$tmp/old"
    out="${2:-${TMPDIR:-/tmp}/cleat-screens-review.html}"
    # The files of the last commit. A file that is new has no old side.
    git -C "$ROOT" ls-tree -r --name-only HEAD -- test/pty/golden 2>/dev/null | while IFS= read -r f; do
      case "$f" in
        *.txt) git -C "$ROOT" show "HEAD:$f" > "$tmp/old/${f##*/}" ;;
      esac
    done
    if python3 "$HERE/ptygold.py" review "$tmp/old" "$GOLDEN" > "$out.new"; then
      mv "$out.new" "$out"
      echo "golden.sh: frames differ from the last commit. Open $out"
    else
      rm -f "$out.new"
      echo "golden.sh: every frame is as the last commit has it"
    fi
    ;;
  *)
    usage
    exit 2
    ;;
esac
