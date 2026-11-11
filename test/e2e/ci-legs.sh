#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/ci-legs.sh: the Linux legs of CI, run on the engine host of a
# bottle before anything is pushed.
#
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh                 lint, suite, harness
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --only lint,suite
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --all           every leg
#
# A bottle (test/e2e/bottle.sh) is a Linux host with a real Docker engine,
# bash 5, GNU coreutils and a user whose uid is not 1000. The ubuntu jobs of
# .github/workflows/test.yml run on the same kind of host, so this is a local
# stand-in for them. It is no stand-in for the macOS legs. Give the bottle
# room first: BOTTLE_MEM=12g. The suite and the harness fit in 3 GB each. The
# lint job's line for bin/cleat does not: shellcheck 0.9.0 held 9.8 GB for it
# (measured on arm64, 42 s). Under a cap below 11 GB the lint leg does not
# start and says so, because a kill at the cap once took dockerd with it.
#
# Each leg is the command its CI job runs, with the same environment:
#   lint         the shellcheck lines of the lint job, read from the workflow
#   suite        TEST_MAX_SKIPPED=0 CLEAT_GATEWAY_TESTS=1 ./test.sh
#   harness      ./test/e2e/egress-real.sh --assume-validated
#   integration  CLEAT_INT_EXPECT_ENGINE=engine-linux ./test/integration/run.sh
#   bites        ./test/e2e/prove-bites.sh --assume-validated
#   engine       ./test/e2e/egress-engine.sh --assume-validated
#   owned        ./test/e2e/egress-owned.sh --assume-validated
# The first three run by default. integration, engine and owned need an engine
# made for a test and refuse without /etc/cleat-e2e-owned-engine.
#
# Two things a CI runner gives for free and this script has to arrange:
#   - A leg starts with SIGINT at its default. A command a script starts in
#     the background begins with SIGINT ignored. A shell cannot trap a
#     signal that was ignored when it started. Four tests of the suite and the
#     Ctrl-C teardown of every case script depend on that trap.
#   - The suite runs with /etc/cleat-e2e-owned-engine out of sight, as on the
#     runner of the suite job. With the file in place the tests of the refusal
#     skip. TEST_MAX_SKIPPED=0 fails a run that skips. The file is moved
#     aside for that leg alone (sudo) and put back on every way out.
#
# Linux only: GNU env (--default-signal), setsid and sudo. It never runs on a
# Mac. One line per leg (ok, FAIL, skip), a last line that starts PASS: or
# FAIL:, exit 0 or 1, each leg's output under the logs directory it names.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
WORKFLOW="$REPO/.github/workflows/test.yml"
MARK="/etc/cleat-e2e-owned-engine"
MARK_AWAY="$MARK.moved-aside-by-ci-legs"
# What the linter needs for bin/cleat, in megabytes, with room to spare: the
# measured 9844 and a tenth more. See leg_lint.
LINT_NEED_MB="${CLEAT_E2E_LINT_NEED_MB:-11000}"

# id | default | needs the owned-engine file | what it is
LEGS='
lint|1|0|the shellcheck lines of the lint job
suite|1|0|the whole unit suite, no test skipped
harness|1|0|the 80 real-engine egress cases
integration|0|1|the integration suite on the real engine
bites|0|0|the harness against broken copies of the CLI
engine|0|1|the engine going away under a caged session
owned|0|1|the cases that need a daemon of their own
'

say() { printf '%s\n' "$*"; }
die() { printf '\nci-legs: %s\n' "$*" >&2; exit 2; }
strip_ansi() { LC_ALL=C sed "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

usage() {
  cat <<'EOF'
test/e2e/ci-legs.sh: the Linux legs of CI, on the engine host of a bottle.

  ./test/e2e/ci-legs.sh [options]

  --list          print the legs
  --only <legs>   run these (comma or space separated)
  --all           run every leg
  --help

With no option: lint, suite and harness.

Environment:
  CLEAT_E2E_CI_ROOT   where the logs go, default ~/.cleat-e2e-ci
EOF
}

OPT_LIST=0 OPT_ALL=0 OPT_ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --all) OPT_ALL=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs leg names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

IDS=() ; DEFS=() ; OWNS=() ; TITLES=()
while IFS='|' read -r l_id l_def l_own l_title; do
  [ -n "$l_id" ] || continue
  IDS+=("$l_id"); DEFS+=("$l_def"); OWNS+=("$l_own"); TITLES+=("$l_title")
done <<EOF
$LEGS
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    printf '%-12s %s%s\n' "${IDS[$i]}" "${TITLES[$i]}" "$([ "${DEFS[$i]}" = 1 ] && printf ' (default)')"
    i=$((i + 1))
  done
  exit 0
fi

OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"
for want in $OPT_ONLY; do
  found=0
  for l_id in "${IDS[@]}"; do [ "$l_id" = "$want" ] && found=1; done
  [ "$found" = 1 ] || die "no such leg: $want (see --list)"
done
selected() {                             # <index>
  if [ -n "${OPT_ONLY// /}" ]; then
    case " $OPT_ONLY " in *" ${IDS[$1]} "*) return 0 ;; esac
    return 1
  fi
  [ "$OPT_ALL" = 1 ] || [ "${DEFS[$1]}" = 1 ]
}

[ "$(uname -s)" = Linux ] || die "this script is for a Linux engine host (a bottle or a runner), not $(uname -s)"
env --default-signal=INT true 2>/dev/null || die "env has no --default-signal here (GNU coreutils 8.32 or later is needed)"
command -v setsid >/dev/null 2>&1 || die "setsid is not on PATH"
[ -n "${HOME:-}" ] || die "HOME is not set"

ROOT="${CLEAT_E2E_CI_ROOT:-$HOME/.cleat-e2e-ci}"
case "$ROOT" in /*) ;; *) die "CLEAT_E2E_CI_ROOT must be an absolute path: $ROOT" ;; esac
LOGS="$ROOT/logs/$(date -u +%Y%m%d-%H%M%S)-$$"
mkdir -p "$LOGS" || die "cannot create $LOGS"

# ── The owned-engine file, out of sight for the suite leg ────────────────────
mark_back() {
  if [ -e "$MARK_AWAY" ] && [ ! -e "$MARK" ]; then sudo -n mv "$MARK_AWAY" "$MARK" 2>/dev/null || true; fi
}
mark_aside() {
  [ -e "$MARK" ] || return 0
  sudo -n mv "$MARK" "$MARK_AWAY" 2>/dev/null || return 1
}
# An earlier run that was killed inside its suite leg left the file aside.
mark_back

# ── One leg: its own session, SIGINT at its default, its output in a file ────
LEG_PID=""
STOPPED=""
# shellcheck disable=SC2317
# (Called by the traps below, which shellcheck does not follow.)
on_signal() {                            # <signal name>
  STOPPED="$1"
  # One signal to the whole leg, which then does its own teardown.
  if [ -n "$LEG_PID" ]; then kill -s "$1" -- "-$LEG_PID" 2>/dev/null || kill -s "$1" "$LEG_PID" 2>/dev/null || true; fi
}
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM HUP
trap 'mark_back' EXIT

run_leg_cmd() {                          # <output file> <command...>
  local out="$1" rc
  shift
  ( cd "$REPO" && exec setsid env --default-signal=INT,QUIT "$@" ) > "$out" 2>&1 < /dev/null &
  LEG_PID=$!
  # A trapped signal ends wait early. The leg is waited for again until it is gone.
  while :; do
    wait "$LEG_PID" 2>/dev/null
    rc=$?
    kill -0 "$LEG_PID" 2>/dev/null || break
  done
  LEG_PID=""
  return "$rc"
}

# The logs directory a case script names on its "  logs: <dir>" line, copied
# beside this run's own, so one directory holds all the evidence.
keep_named_logs() {                      # <leg> <output file>
  local d
  d="$(strip_ansi < "$2" | sed -n 's/^  logs: *//p' | tail -n 1)"
  case "$d" in /*) ;; *) return 0 ;; esac
  [ -d "$d" ] || return 0
  cp -R "$d" "$LOGS/$1-logs" 2>/dev/null || true
}
last_verdict() { strip_ansi < "$1" | grep -E '^(PASS|FAIL)' | tail -n 1; }

# The memory this host may use, in megabytes: the smaller of its cgroup's cap
# and the machine's own.
mem_cap_mb() {
  local c="" t f
  for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
    if [ -r "$f" ]; then c="$(cat "$f" 2>/dev/null)"; break; fi
  done
  t="$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo 2>/dev/null)"
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  case "$c" in
    ''|max|*[!0-9]*) printf '%s' "$t" ;;
    *) c=$((c / 1048576)); if [ "$t" -gt 0 ] && [ "$t" -lt "$c" ]; then printf '%s' "$t"; else printf '%s' "$c"; fi ;;
  esac
}

REMARK=""
leg_lint() {                             # <output file>
  local out="$1" n=0 bad=0 line cap
  [ -f "$WORKFLOW" ] || { REMARK="no $WORKFLOW to read the lint lines from"; return 1; }
  command -v shellcheck >/dev/null 2>&1 || { REMARK="shellcheck is not on PATH"; return 1; }
  # The linter holds gigabytes for a file the size of bin/cleat. Under a cap
  # that is too small the kernel kills it. Such a kill has taken the bottle's
  # dockerd with it. So the leg does not start there and says what to set.
  cap="$(mem_cap_mb)"
  if [ "$cap" -gt 0 ] && [ "$cap" -lt "$LINT_NEED_MB" ]; then
    REMARK="not run: this host may use $cap MB and shellcheck on bin/cleat wants $LINT_NEED_MB. Make the bottle again with more: BOTTLE_MEM=12g"
    return 1
  fi
  : > "$out"
  # The lint job's own lines. Only the plain shape is run: shellcheck, long
  # options and one file of this tree. Any other shape fails the leg unread.
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$((n + 1))
    if ! printf '%s\n' "$line" | grep -Eq '^shellcheck( --[a-z-]+=[a-z0-9]+)* [A-Za-z0-9._/-]+$'; then
      printf 'NOT RUN, a shape this script does not read: %s\n' "$line" >> "$out"
      bad=$((bad + 1))
      continue
    fi
    printf -- '--- %s\n' "$line" >> "$out"
    # If memory runs out all the same, shellcheck is the one to go. (SC2016:
    # the single quotes are for the inner shell. SC2086: the line is words.)
    # shellcheck disable=SC2086,SC2016
    if ! run_leg_cmd "$out.one" sh -c 'echo 1000 > /proc/self/oom_score_adj 2>/dev/null; exec "$@"' sh $line; then
      bad=$((bad + 1)); printf 'FAILED: %s\n' "$line" >> "$out"
    fi
    cat "$out.one" >> "$out"; rm -f "$out.one"
    [ -z "$STOPPED" ] || return 1
  done <<EOF
$(sed -n 's/^ *run: \(shellcheck .*\)$/\1/p' "$WORKFLOW")
EOF
  REMARK="$n lines of the lint job, shellcheck $(shellcheck --version | sed -n 's/^version: //p')"
  [ "$n" -gt 0 ] || { REMARK="the workflow holds no shellcheck line"; return 1; }
  [ "$bad" = 0 ]
}
leg_suite() {
  local out="$1" rc=0
  if ! mark_aside; then
    REMARK="$MARK is here and could not be moved aside (sudo -n), so the refusal tests would skip"
    return 1
  fi
  run_leg_cmd "$out" env TEST_MAX_SKIPPED=0 CLEAT_GATEWAY_TESTS=1 ./test.sh || rc=$?
  mark_back
  REMARK="$(strip_ansi < "$out" | grep -E '^ +[0-9]+ total ' | tail -n 1 | sed 's/^ *//')"
  [ -n "$REMARK" ] || REMARK="the suite printed no total"
  return "$rc"
}
leg_script() {                           # <leg> <output file> <command...>
  local leg="$1" out="$2" rc=0
  shift 2
  run_leg_cmd "$out" "$@" || rc=$?
  REMARK="$(last_verdict "$out")"
  [ -n "$REMARK" ] || { REMARK="no verdict line"; [ "$rc" != 0 ] || rc=1; }
  keep_named_logs "$leg" "$out"
  return "$rc"
}
leg_integration() {
  local out="$1" rc=0
  run_leg_cmd "$out" env CLEAT_INT_EXPECT_ENGINE=engine-linux ./test/integration/run.sh || rc=$?
  REMARK="$(strip_ansi < "$out" | grep -cE '^ok ' || true) ok, $(strip_ansi < "$out" | grep -cE '^not ok ' || true) not ok"
  if strip_ansi < "$out" | grep -q 'skipping integration tests'; then REMARK="the runner skipped: no daemon"; rc=1; fi
  # The integration files build the image under the product's own name and
  # leave it. On an engine made for a test the name is given back, so the
  # owned leg, which takes that name itself, starts from a free one.
  if docker rmi cleat:latest >/dev/null 2>&1; then REMARK="$REMARK, the name cleat:latest it built is free again"; fi
  return "$rc"
}

say "The Linux legs of CI, on $(hostname)"
say "  tree     $REPO"
say "  host     $(uname -sm), bash $BASH_VERSION, uid $(id -u)"
say "  engine   $(docker version --format '{{.Server.Version}}' 2>/dev/null || printf 'no answer')"
say "  owned    $([ -e "$MARK" ] && printf 'yes, %s is here' "$MARK" || printf 'no, %s is missing' "$MARK")"
say "  logs     $LOGS"
say ""

N_OK=0 N_FAIL=0 N_SKIP=0 N_RUN=0
FAILED=""
T_START=$SECONDS
i=0
while [ "$i" -lt "${#IDS[@]}" ]; do
  id="${IDS[$i]}"
  if selected "$i" && [ -z "$STOPPED" ]; then
    t0=$SECONDS
    out="$LOGS/$id.out"
    REMARK=""
    rc=0
    if [ "${OWNS[$i]}" = 1 ] && [ ! -e "$MARK" ]; then
      word="skip"; REMARK="$MARK is missing, so this is not an engine made for a test"
      N_SKIP=$((N_SKIP + 1))
    else
      case "$id" in
        lint) leg_lint "$out" || rc=$? ;;
        suite) leg_suite "$out" || rc=$? ;;
        harness) leg_script "$id" "$out" ./test/e2e/egress-real.sh --assume-validated || rc=$? ;;
        integration) leg_integration "$out" || rc=$? ;;
        bites) leg_script "$id" "$out" ./test/e2e/prove-bites.sh --assume-validated || rc=$? ;;
        engine) leg_script "$id" "$out" ./test/e2e/egress-engine.sh --assume-validated || rc=$? ;;
        owned) leg_script "$id" "$out" ./test/e2e/egress-owned.sh --assume-validated || rc=$? ;;
      esac
      N_RUN=$((N_RUN + 1))
      if [ -n "$STOPPED" ]; then word="FAIL"; REMARK="stopped by SIG$STOPPED${REMARK:+, $REMARK}"; N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $id"
      elif [ "$rc" = 0 ]; then word="ok"; N_OK=$((N_OK + 1))
      else word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $id"
      fi
    fi
    printf '%-5s %-12s %-46s %5ss%s\n' "$word" "$id" "${TITLES[$i]}" "$((SECONDS - t0))" "${REMARK:+  ($REMARK)}"
    if [ "$word" = FAIL ] && [ -f "$out" ]; then
      strip_ansi < "$out" | grep -v '^$' | grep -vE '^ +✔ ' | tail -n 25 | cut -c1-220 | sed 's/^/      | /'
      say "      full output: $out"
    fi
  fi
  i=$((i + 1))
done

say ""
verdict="PASS"
rc=0
if [ "$N_FAIL" -gt 0 ] || [ -n "$STOPPED" ]; then verdict="FAIL"; rc=1; fi
if [ "$N_RUN" = 0 ]; then verdict="FAIL (no leg ran)"; rc=1; fi
say "$verdict: $N_OK ok, $N_FAIL failed, $N_SKIP skipped. Legs run: $N_RUN, in $((SECONDS - T_START))s"
if [ -n "$FAILED" ]; then say "  failed:$FAILED"; fi
say "  logs: $LOGS"
exit "$rc"
