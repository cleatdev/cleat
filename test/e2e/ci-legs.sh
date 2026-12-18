#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/ci-legs.sh: the Linux legs of CI, run on the engine host of a
# bottle before anything is pushed.
# portlint: linux-only, it runs inside the bottle
#
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh                 suite, harness
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --all           every leg but lint
#   ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --only lint     the lint leg, by name
#
# A bottle (test/e2e/bottle.sh) is a Linux host with a real Docker engine,
# bash 5, GNU coreutils and a user whose uid is not 1000. The ubuntu jobs of
# .github/workflows/test.yml run on the same kind of host, so this is a local
# stand-in for them. It is no stand-in for the macOS legs. The suite and the
# harness fit in 3 GB each.
#
# Each leg is the command its CI job runs, with the same environment:
#   suite        TEST_MAX_SKIPPED=0 CLEAT_GATEWAY_TESTS=1 ./test.sh
#   harness      ./test/e2e/egress-real.sh --assume-validated
#   integration  CLEAT_INT_EXPECT_ENGINE=engine-linux ./test/integration/run.sh
#   bites        ./test/e2e/prove-bites.sh --assume-validated
#   engine       ./test/e2e/egress-engine.sh --assume-validated
#   owned        ./test/e2e/egress-owned.sh --assume-validated
#   open         ./test/e2e/open-owned.sh --assume-validated
#   openbites    ./test/e2e/prove-open-bites.sh --assume-validated
#   lint         the shellcheck lines of the lint job, read from the workflow
# The first two run by default. --all adds the next six. integration, engine,
# owned, open and openbites need an engine made for a test and refuse without
# /etc/cleat-e2e-owned-engine. A leg that was asked for and did not run fails
# the run: a skip is never a pass.
#
# THE LINT LEG RUNS ONLY WHEN IT IS NAMED (--only lint). Neither the default
# run nor --all starts it. The lint job's line for bin/cleat makes shellcheck
# 0.9.0 hold 9.8 GB for 42 s (measured on arm64). A bottle is a container of
# the Docker VM. On a developer's machine that VM is shared with the boxes he
# works in. A memory cap on the bottle does not protect them: when the VM
# itself runs short its kernel picks a victim anywhere. So the leg reads the
# machine's MemAvailable first and does not start unless the linter's 11 GB
# fit with 2 GB left for everything else. It also does not start under a cap
# of its own below 11 GB, because a kill at the cap once took dockerd with it.
# The environment can make both numbers larger and never smaller.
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
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
WORKFLOW="$REPO/.github/workflows/test.yml"
MARK="/etc/cleat-e2e-owned-engine"
MARK_AWAY="$MARK.moved-aside-by-ci-legs"
# What the linter needs for bin/cleat, in megabytes, with room to spare: the
# measured 9844 and a tenth more. And what must stay available to everything
# else on the machine while the linter holds that. See leg_lint. A number
# from the environment counts only when it is larger.
LINT_NEED_MB=11000
LINT_LEAVE_MB=2000
at_least() {                             # <floor> <a value from the environment>: the larger, the floor when the value is no number
  case "$2" in ''|*[!0123456789]*) printf '%s' "$1"; return 0 ;; esac
  if [ "${#2}" -le 9 ] && [ "$2" -gt "$1" ]; then printf '%s' "$2"; else printf '%s' "$1"; fi
}
LINT_NEED_MB="$(at_least "$LINT_NEED_MB" "${CLEAT_E2E_LINT_NEED_MB:-}")"
LINT_LEAVE_MB="$(at_least "$LINT_LEAVE_MB" "${CLEAT_E2E_LINT_LEAVE_MB:-}")"

# id | when it runs | needs the owned-engine file | what it is
#   when: default  with no option, with --all and by name
#         all      with --all and by name
#         named    by name alone (--only)
LEGS='
lint|named|0|the shellcheck lines of the lint job, about 10 GB of memory
suite|default|0|the whole unit suite, no test skipped
harness|default|0|the 80 real-engine egress cases
integration|all|1|the integration suite on the real engine
bites|all|0|the harness against broken copies of the CLI
engine|all|1|the engine going away under a caged session
owned|all|1|the cases that need a daemon of their own
open|all|1|the cases of cleat open on a daemon of their own
openbites|all|1|the open cases against broken copies of the CLI
'

say() { printf '%s\n' "$*"; }
die() { printf '\nci-legs: %s\n' "$*" >&2; exit 2; }
strip_ansi() { LC_ALL=C sed "s/$(printf '\033')\[[0-9;?]*[A-Za-z]//g" | LC_ALL=C tr -d '\033\r'; }

usage() {
  cat <<'EOF'
test/e2e/ci-legs.sh: the Linux legs of CI, on the engine host of a bottle.

  ./test/e2e/ci-legs.sh [options]

  --list          print the legs
  --which         print the legs the other options select, one a line. Runs none
  --only <legs>   run these (comma or space separated)
  --all           run every leg but lint
  --help

With no option: suite and harness. The lint leg runs only by name (--only lint):
shellcheck holds about 10 GB for bin/cleat, so it reads the machine's free
memory first and does not start where that would not leave room for the rest.
A leg that was asked for and skipped fails the run.

Environment:
  CLEAT_E2E_CI_ROOT          where the logs go, default ~/.cleat-e2e-ci
  CLEAT_E2E_LINT_NEED_MB     megabytes the linter is given room for, when
                             larger than 11000
  CLEAT_E2E_LINT_LEAVE_MB    megabytes that must stay available beside it,
                             when larger than 2000
EOF
}

OPT_LIST=0 OPT_WHICH=0 OPT_ALL=0 OPT_ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --which) OPT_WHICH=1 ;;
    --all) OPT_ALL=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs leg names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

IDS=() ; WHENS=() ; OWNS=() ; TITLES=()
while IFS='|' read -r l_id l_when l_own l_title; do
  [ -n "$l_id" ] || continue
  case "$l_when" in default|all|named) ;; *) die "the leg table gives $l_id a word this script does not know: $l_when" ;; esac
  IDS+=("$l_id"); WHENS+=("$l_when"); OWNS+=("$l_own"); TITLES+=("$l_title")
done <<EOF
$LEGS
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    case "${WHENS[$i]}" in
      default) l_when=" (default)" ;;
      named) l_when=" (only by name: --only ${IDS[$i]})" ;;
      *) l_when="" ;;
    esac
    printf '%-12s %s%s\n' "${IDS[$i]}" "${TITLES[$i]}" "$l_when"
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
  # A leg that runs by name alone is in neither the default run nor --all.
  [ "${WHENS[$1]}" != named ] || return 1
  [ "$OPT_ALL" = 1 ] || [ "${WHENS[$1]}" = default ]
}

if [ "$OPT_WHICH" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if selected "$i"; then printf '%s\n' "${IDS[$i]}"; fi
    i=$((i + 1))
  done
  exit 0
fi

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
  case "$t" in ''|*[!0123456789]*) t=0 ;; esac
  case "$c" in
    ''|max|*[!0123456789]*) printf '%s' "$t" ;;
    *) c=$((c / 1048576)); if [ "$t" -gt 0 ] && [ "$t" -lt "$c" ]; then printf '%s' "$t"; else printf '%s' "$c"; fi ;;
  esac
}

# The memory the machine can give without taking it from anybody, in
# megabytes: MemAvailable of /proc/meminfo. Inside a container that file is
# the machine's own (the Docker VM's), which is the reading wanted here: the
# memory every bottle and every box of that VM share. 0 when it cannot be
# read. CLEAT_E2E_LINT_MEM_AVAILABLE_MB is for the unit test of the refusal.
# It counts only when it is smaller than the real reading, so no environment
# can talk the leg into starting.
mem_available_mb() {
  local a claim="${CLEAT_E2E_LINT_MEM_AVAILABLE_MB:-}"
  a="$(awk '/^MemAvailable:/ { print int($2 / 1024); exit }' /proc/meminfo 2>/dev/null)"
  case "$a" in ''|*[!0123456789]*) a=0 ;; esac
  case "$claim" in
    ''|*[!0123456789]*) ;;
    *) if [ "${#claim}" -le 9 ] && [ "$claim" -lt "$a" ]; then a="$claim"; fi ;;
  esac
  printf '%s' "$a"
}

REMARK=""
leg_lint() {                             # <output file>
  local out="$1" n=0 bad=0 line cap avail
  [ -f "$WORKFLOW" ] || { REMARK="no $WORKFLOW to read the lint lines from"; return 1; }
  command -v shellcheck >/dev/null 2>&1 || { REMARK="shellcheck is not on PATH"; return 1; }
  # The linter holds gigabytes for a file the size of bin/cleat. First the
  # machine: what it can give right now. A bottle shares the Docker VM with
  # whatever else runs there, a developer's own boxes included. A VM that
  # runs short kills where it likes. The leg starts only when the
  # linter's need fits into what is available and leaves room beside it. A
  # reading that fails is no room.
  avail="$(mem_available_mb)"
  if [ "$avail" -lt "$((LINT_NEED_MB + LINT_LEAVE_MB))" ]; then
    REMARK="not run: $avail MB of memory are available on this machine (MemAvailable). shellcheck on bin/cleat wants $LINT_NEED_MB and $LINT_LEAVE_MB must stay for everything else that runs here. Free memory first, or lint on a machine that has it"
    return 1
  fi
  # Then this host's own cap. Under a cap that is too small the kernel kills
  # the linter at the cap. Such a kill has taken the bottle's dockerd with it.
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
SKIPPED=""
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
      N_SKIP=$((N_SKIP + 1)); SKIPPED="$SKIPPED $id"
    else
      case "$id" in
        lint) leg_lint "$out" || rc=$? ;;
        suite) leg_suite "$out" || rc=$? ;;
        harness) leg_script "$id" "$out" ./test/e2e/egress-real.sh --assume-validated || rc=$? ;;
        integration) leg_integration "$out" || rc=$? ;;
        bites) leg_script "$id" "$out" ./test/e2e/prove-bites.sh --assume-validated || rc=$? ;;
        engine) leg_script "$id" "$out" ./test/e2e/egress-engine.sh --assume-validated || rc=$? ;;
        owned) leg_script "$id" "$out" ./test/e2e/egress-owned.sh --assume-validated || rc=$? ;;
        open) leg_script "$id" "$out" ./test/e2e/open-owned.sh --assume-validated || rc=$? ;;
        openbites) leg_script "$id" "$out" ./test/e2e/prove-open-bites.sh --assume-validated || rc=$? ;;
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
# A leg that was asked for and did not run fails the run. A skip that reads
# as a pass is how a whole part of the legs goes untested unseen.
if [ "$N_SKIP" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ "$N_RUN" = 0 ] && [ "$N_SKIP" = 0 ]; then verdict="FAIL (no leg ran)"; rc=1; fi
say "$verdict: $N_OK ok, $N_FAIL failed, $N_SKIP skipped. Legs run: $N_RUN, in $((SECONDS - T_START))s"
if [ -n "$FAILED" ]; then say "  failed:$FAILED"; fi
if [ -n "$SKIPPED" ]; then say "  skipped:$SKIPPED (a leg that was asked for and did not run fails the run)"; fi
say "  logs: $LOGS"
exit "$rc"
