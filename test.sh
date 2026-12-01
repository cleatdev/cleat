#!/usr/bin/env bash
set -uo pipefail
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Mutual exclusion with the mutation harness. See test/lib/testlock.sh.
_CLEAT_TEST_LOCK_ROOT="$SCRIPT_DIR"
. "$SCRIPT_DIR/test/lib/testlock.sh"
_take_test_lock "the test suite"
trap _drop_test_lock EXIT INT TERM

BATS="$SCRIPT_DIR/test/bats/bin/bats"

# Ensure bats submodules are initialized
if [[ ! -f "$BATS" ]]; then
  echo "Bats not found. Initializing submodules..."
  git -C "$SCRIPT_DIR" submodule update --init --recursive
  if [[ ! -f "$BATS" ]]; then
    echo "Error: Failed to initialize test dependencies." >&2
    echo "Run: git submodule update --init --recursive" >&2
    exit 1
  fi
fi

# If specific files are passed, run them directly
if [[ $# -gt 0 ]]; then
  # NOT `exec`: exec replaces the process image and discards the EXIT trap,
  # which leaked the lock on every `./test.sh <file>` run.
  "$BATS" "$@"
  exit $?
fi

# ── Colors ──────────────────────────────────────────────────────────────────
BOLD='\033[1m'
DIM='\033[2m'
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
RESET='\033[0m'

# ── Run each file in isolation ──────────────────────────────────────────────
total_pass=0
total_fail=0
total_skip=0
total_tool_skip=0
total_files=0
failed_files=()
start_time=$(date +%s)

files=("$SCRIPT_DIR"/test/unit/*.bats)

# Optional sharding for slow CI runners: TEST_SHARD_TOTAL=N + TEST_SHARD_INDEX=K
# runs only the files that the deal of test/lib/shard.sh gives shard K of N, so
# CI can split the suite across N parallel runners. macOS runners are slow and
# highly variable, so one shard finishes under the job timeout where the whole
# suite would not. Unset (the default: local runs) runs every file. The deal is
# by weight, the tests of a file times a factor for the files known to run long.
# Until 2026-11-30 it was by position in the sorted list (pos % N == K), which
# gave shard 0 of 4 the eight heaviest files and cut the macOS job at its cap.
_shard_note=""
if [[ -n "${TEST_SHARD_TOTAL:-}" ]]; then
  # REFUSE a nonsense shard spec instead of running a subset (or nothing) and
  # reporting success: a typo'd matrix would otherwise show a green job that
  # tested less than it claimed, which is worse than a red one.
  if [[ ! "${TEST_SHARD_TOTAL}" =~ ^[1-9][0-9]*$ ]]; then
    echo "TEST_SHARD_TOTAL must be a positive integer, got '${TEST_SHARD_TOTAL}'." >&2
    exit 1
  fi
  if [[ ! "${TEST_SHARD_INDEX:-0}" =~ ^[0-9]+$ ]] || [[ "${TEST_SHARD_INDEX:-0}" -ge "$TEST_SHARD_TOTAL" ]]; then
    echo "TEST_SHARD_INDEX must be an integer in 0..$((TEST_SHARD_TOTAL - 1)), got '${TEST_SHARD_INDEX:-0}'." >&2
    exit 1
  fi
  . "$SCRIPT_DIR/test/lib/shard.sh"
  _shard_files=()
  while IFS= read -r _sf; do
    [[ -n "$_sf" ]] && _shard_files+=("$_sf")
  done <<SHARD_EOF
$(_shard_deal "$TEST_SHARD_TOTAL" "${TEST_SHARD_INDEX:-0}" "${files[@]}")
SHARD_EOF
  # ${#arr[@]} is safe under set -u even when empty; a bare "${arr[@]}" is not on
  # bash 3.2, so bail before the loop rather than expand an empty array. With a
  # validated spec this means more shards than files: still a misconfiguration,
  # so fail rather than report a green job that ran nothing.
  if [[ ${#_shard_files[@]} -eq 0 ]]; then
    echo "No test files for shard ${TEST_SHARD_INDEX:-0}/${TEST_SHARD_TOTAL}: more shards than test files." >&2
    exit 1
  fi
  files=("${_shard_files[@]}")
  _shard_note=" ${DIM}(shard ${TEST_SHARD_INDEX:-0}/${TEST_SHARD_TOTAL})${RESET}"
fi

echo ""
echo -e "${BOLD}${CYAN}  ┌─────────────────────────────────────────┐${RESET}"
echo -e "${BOLD}${CYAN}  │   Cleat CLI Test Suite                  │${RESET}"
echo -e "${BOLD}${CYAN}  └─────────────────────────────────────────┘${RESET}"
echo -e "  ${DIM}Running ${#files[@]} test files...${RESET}${_shard_note}"
echo ""

# TEST_SHOW_TIMES=1 ends the line of each file with the seconds it ran, for
# a CI leg whose shards are dealt by weight (test/lib/shard.sh). Without it
# the lines are as they always were: test/e2e/check.sh reads them.
_show_times=0
case "${TEST_SHOW_TIMES:-}" in 1) _show_times=1 ;; esac

for f in "${files[@]}"; do
  fname="$(basename "$f" .bats)"
  total_files=$((total_files + 1))
  if [[ "$_show_times" == 1 ]]; then _file_start=$(date +%s); fi

  # Redirect bats stdin from /dev/null so an interactive `./test.sh` matches CI:
  # any test that reads fd0 (e.g. a shim that falls through to `cat`) gets EOF
  # instead of blocking forever on the developer's terminal.
  if [[ -n "${TEST_PROGRESS_FILE:-}" ]]; then
    # Where the suite stands, as it goes: the name of the file it starts,
    # then every line bats prints as it prints it (an ok line as its test
    # ends). A leg cut at its step limit printed nothing of the file that
    # hung, because the lines below come only when a file ends. What this
    # prints and its status stay bats' own: tee's complaints go nowhere and
    # the substitution exits with the status of bats, not of the pipe.
    { printf '== %s\n' "$fname" >> "$TEST_PROGRESS_FILE"; } 2>/dev/null || true
    output=$("$BATS" "$f" </dev/null 2>&1 | tee -a "$TEST_PROGRESS_FILE" 2>/dev/null; exit "${PIPESTATUS[0]}")
  else
    output=$("$BATS" "$f" </dev/null 2>&1)
  fi
  bats_rc=$?
  # Every reader of a test's output runs in the C locale. A byte that is no
  # UTF-8 in that output (a test that prints one, a guard that cut a
  # character in two) ends the awk of macOS in a UTF-8 locale. The report of
  # every failure after it went with it.
  file_pass=$(echo "$output" | LC_ALL=C grep -c "^ok " || true)
  file_fail=$(echo "$output" | LC_ALL=C grep -c "^not ok " || true)
  file_skip=$(echo "$output" | LC_ALL=C grep -c "# skip" || true)
  # Skips split in two. A TOOL skip means the runner is missing something the
  # leg is supposed to install, which silently drops coverage: that is what the
  # budget is for. An ENVIRONMENT skip is a fact about the host the suite
  # cannot install its way out of (running as root, no UTF-8 locale, no IPv6
  # loopback, a BSD script(1), inotifywait on macOS) and the matrix covers the
  # other side of it elsewhere. Counting those made six honest legs red.
  file_tool_skip=$(echo "$output" | LC_ALL=C grep "# skip" | LC_ALL=C grep -cE "needs jq|needs socat|socat is not installed|python3|perl|needs curl|needs tmux" || true)

  # Trust bats' EXIT STATUS, not just the "not ok" lines. A file whose bats run
  # is killed (OOM, the job timeout, a crashed helper) can exit non-zero having
  # printed no "not ok" at all, which counted as a clean pass and let a shard go
  # green while testing nothing. Charge one synthetic failure so the file is
  # reported and the suite exits non-zero.
  if [[ "$bats_rc" -ne 0 && "$file_fail" -eq 0 ]]; then
    file_fail=1
    output="$output
not ok (harness) bats exited $bats_rc without reporting a failure: the run was killed or crashed"
  fi

  total_pass=$((total_pass + file_pass))
  total_fail=$((total_fail + file_fail))
  total_skip=$((total_skip + file_skip))
  total_tool_skip=$((total_tool_skip + file_tool_skip))

  _took=""
  if [[ "$_show_times" == 1 ]]; then _took="  ${DIM}$(( $(date +%s) - _file_start ))s${RESET}"; fi

  if [[ "$file_fail" -gt 0 ]]; then
    echo -e "  ${RED}✖${RESET} ${fname}  ${DIM}(${file_pass} passed, ${RED}${file_fail} failed${RESET}${DIM})${RESET}${_took}"
    failed_files+=("$fname")
    # Show each failing test's WHOLE diagnostic block, indented. It used to be
    # `grep -A5`, but bats-assert prints the expected and actual values AFTER
    # the assertion header, so five lines showed which assertion failed and cut
    # off what it saw. A CI-only failure on 2026-09-22 was undiagnosable because
    # of it. Every `#` line up to the next test is kept, capped at 80 per failure
    # so a runaway dump cannot bury the summary.
    echo "$output" | LC_ALL=C awk '
      /^not ok / { show = 1; n = 0; print; next }
      /^ok / { show = 0; next }
      show && /^#/ {
        n++
        if (n <= 80) print
        else if (n == 81) print "# ... (cut at 80 lines)"
      }' | LC_ALL=C sed 's/^/      /'
  else
    local_info=""
    if [[ "$file_skip" -gt 0 ]]; then
      local_info="  ${DIM}(${file_skip} skipped)${RESET}"
    fi
    echo -e "  ${GREEN}✔${RESET} ${fname}  ${DIM}(${file_pass} passed)${RESET}${local_info}${_took}"
  fi
done

# Gateway harness: opt-in, never on the default ./test.sh path. The default
# path stays bats-only and dependency-free. CI's ubuntu leg sets this.
if [[ -n "${CLEAT_GATEWAY_TESTS:-}" ]]; then
  echo ""
  if ! "$SCRIPT_DIR/test/gateway/run.sh"; then
    total_fail=$((total_fail + 1))
    failed_files+=("gateway")
  fi
fi

# ── Summary ─────────────────────────────────────────────────────────────────
end_time=$(date +%s)
elapsed=$((end_time - start_time))
total=$((total_pass + total_fail))

echo ""
echo -e "  ${DIM}─────────────────────────────────────────${RESET}"

if [[ "$total_fail" -eq 0 ]]; then
  echo -e "  ${GREEN}${BOLD}All tests passed${RESET}"
else
  echo -e "  ${RED}${BOLD}${total_fail} test(s) failed${RESET}"
fi

summary="  ${BOLD}${total}${RESET} total"
summary+="  ${GREEN}${total_pass} passed${RESET}"
if [[ "$total_fail" -gt 0 ]]; then
  summary+="  ${RED}${total_fail} failed${RESET}"
fi
if [[ "$total_skip" -gt 0 ]]; then
  summary+="  ${YELLOW}${total_skip} skipped${RESET}"
fi
summary+="  ${DIM}(${elapsed}s)${RESET}"
echo -e "$summary"

# A skipped test reads as green. Most skips here are tool-gated (`command -v jq
# || skip` and friends), so a runner missing one silently drops coverage: jq
# alone gates 52 tests. TEST_MAX_SKIPPED lets CI say how many skips a leg is
# allowed, so losing a tool fails the job instead of passing quietly.
if [[ -n "${TEST_MAX_SKIPPED:-}" ]]; then
  case "$TEST_MAX_SKIPPED" in
    ''|*[!0-9]*) echo "TEST_MAX_SKIPPED must be a number" >&2; exit 2 ;;
  esac
  if [[ "$total_tool_skip" -gt "$TEST_MAX_SKIPPED" ]]; then
    echo ""
    echo -e "  ${RED}${total_tool_skip} tests skipped for a missing tool, budget is ${TEST_MAX_SKIPPED}${RESET}"
    echo -e "  ${DIM}${total_skip} skipped in total. The rest are environment facts this host cannot install away.${RESET}"
    for _tool in jq socat python3 perl curl script mkfifo; do
      command -v "$_tool" >/dev/null 2>&1 || echo -e "    ${DIM}missing: ${_tool}${RESET}"
    done
    exit 1
  fi
fi

if [[ "${#failed_files[@]}" -gt 0 ]]; then
  echo ""
  echo -e "  ${RED}Failed suites:${RESET}"
  for ff in "${failed_files[@]}"; do
    echo -e "    ${DIM}•${RESET} $ff"
  done
fi

echo ""

[[ "$total_fail" -eq 0 ]]
