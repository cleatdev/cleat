#!/usr/bin/env bash
# shellcheck disable=SC2317
# (The cases are functions called by name, "c_$id", which shellcheck reads as
# code nobody reaches.)
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/egress-login.sh: a sign-in through the cage with no account.
# `cleat account`, `cleat login`, the forward of the OAuth callback from the
# host's browser into the box, the harvest of the new login into the named
# account, the switch to a second account and a login that went stale are run
# on a real engine against a caged box. Nobody signs in. No real credential is
# read, made or sent.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/egress-login.sh --assume-validated
#
# THREE STAND-INS make that possible, all under test/e2e/lib:
#   fake-browser.sh  takes the place of `open` on the host. It never loads the
#                    page. It calls the loopback redirect_uri of the URL it was
#                    handed, with a made-up code, as a browser does last.
#   fake-claude.py   takes the place of Claude Code in the box for `claude auth
#                    login` alone: it listens, hands the URL to $BROWSER, takes
#                    the callback and writes a placeholder credential.
#   fake-curl.sh     takes the place of curl on the host for the two questions
#                    cleat asks Anthropic about a login (whose it is, how much
#                    it has used). It answers from a directory and sends nothing.
# Case L01 is the one that uses the real Claude Code: its own sign-in, started
# in the caged box and taken as far as it goes with a made-up code. That is one
# request to the real token endpoint for each forward the host has, which the
# endpoint refuses.
#
# The cage is made and removed by the neighbour egress-real.sh, under a sandbox
# root of this script's own, so the copy of the CLI, the image guard and the
# teardown by exact name are the same code. This script stops no daemon, walks
# no container list and pulls no image, so it needs no engine of its own.
#
# The forward has two backends: socat where the host has it, python3 where it
# has not. A case names the one it runs on. The python one is reached on a host
# with socat by a PATH that holds every program of the host's PATH but socat.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS="$SELF_DIR/egress-real.sh"
PTYHOLD="$SELF_DIR/lib/ptyhold.py"
FAKE_BROWSER="$SELF_DIR/lib/fake-browser.sh"
FAKE_CLAUDE="$SELF_DIR/lib/fake-claude.py"
FAKE_CURL="$SELF_DIR/lib/fake-curl.sh"
E2E_ROOT_MARK=".cleat-e2e-root"
E2E_CMD_BOUND="${CLEAT_E2E_CMD_BOUND:-120}"
REAL_HOME="${HOME:-}"
BOX_CLAUDE="/home/coder/.local/bin/claude"
BOX_CTL="/tmp/cleat-e2e-claude"
PAGE_MARK="BOX-AUTHORED-PAGE"

# id | known gap | what it proves
#   known gap: empty, or the finding that says the property does not hold yet.
#   Such a case is reported as "known" and never fails the run.
# The table sits in single quotes, so no title may hold an apostrophe.
CASES='
L01||the real Claude Code starts its sign-in in the cage, takes the callback and is refused by the real token endpoint
L02||a sign-in on the python forward ends in Auth saved to account lab-a, with the login in that account alone
L03||the same sign-in on the socat forward, the box listening on 127.0.0.1 alone as Claude Code 2.1.322 does
L04||a box that listens on ::1 alone is reached by both forwards
L05||a switch to a second account and back: each login stays in its store and the box holds the one it is pinned to
L06||a sign-in as another person in a pinned box is held and never written over the account
L07||a sign-in that wrote nowhere cleat can see is not reported as saved and one that failed saves nothing
L08||a login gone stale behind a stopped gateway: cleat rm keeps it, sends the dead token nowhere, loses no newer one
L09|R02|the python forward hands the host browser none of a page the box wrote
L10|R02|the socat forward hands the host browser none of a page the box wrote
L11||with the browser bridge off nothing is opened and the sign-in completes once the logged URL is opened by hand
'

usage() {
  cat <<'EOF'
test/e2e/egress-login.sh: a sign-in through the cage with no account.

  ./test/e2e/egress-login.sh [options]

  --list               print the case ids and what each proves
  --only <ids>         run a subset (comma or space separated)
  --keep               leave the box up afterwards and print the teardown command
  --assume-validated   handed to egress-real.sh: needed on every engine but
                       Docker Desktop on macOS
  --cleat <path>       the bin/cleat to test (default: this tree's)
  --help

Environment:
  CLEAT_E2E_LOGIN_ROOT   sandbox root, default ~/.cleat-e2e-login
EOF
}

say()  { printf '%s\n' "$*"; }
die()  { printf '\negress-login: %s\n' "$*" >&2; exit 2; }

E2E_ESC="$(printf '\033')"
E2E_BEL="$(printf '\007')"
strip_ansi() {
  LC_ALL=C sed -e "s/${E2E_ESC}\[[0-9;?<=>]*[A-Za-z]//g" -e "s/${E2E_ESC}\][^${E2E_BEL}]*${E2E_BEL}//g" \
    | LC_ALL=C tr -d '\033\r\007'
}

# A command with a time limit, without timeout(1), which macOS does not have.
bounded() {                              # <secs> <command...>
  local secs="$1" pid wd rc
  shift
  "$@" &
  pid=$!
  (
    trap 'kill "$sp" 2>/dev/null; exit 0' TERM
    sleep "$secs" &
    sp=$!
    wait "$sp"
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

# ── Arguments ────────────────────────────────────────────────────────────────
OPT_LIST=0 OPT_KEEP=0 OPT_ONLY="" OPT_ASSUME=0 OPT_CLEAT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --keep) OPT_KEEP=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; OPT_CLEAT="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

IDS=() ; KNOWNS=() ; TITLES=()
while IFS='|' read -r c_id c_known c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); KNOWNS+=("$c_known"); TITLES+=("$c_title")
done <<EOF
$CASES
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if [ -n "${KNOWNS[$i]}" ]; then
      printf '%s  %s  (known gap: %s)\n' "${IDS[$i]}" "${TITLES[$i]}" "${KNOWNS[$i]}"
    else
      printf '%s  %s\n' "${IDS[$i]}" "${TITLES[$i]}"
    fi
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

# ── Before anything is touched ───────────────────────────────────────────────
[ -f "$HARNESS" ] || die "its neighbour is missing: $HARNESS"
for _f in "$PTYHOLD" "$FAKE_BROWSER" "$FAKE_CLAUDE" "$FAKE_CURL"; do
  [ -f "$_f" ] || die "a helper is missing: $_f"
done
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"
command -v python3 >/dev/null 2>&1 || die "python3 is not on PATH (the terminal helper needs it)"
[ -n "$REAL_HOME" ] || die "HOME is not set"

ROOT="${CLEAT_E2E_LOGIN_ROOT:-$REAL_HOME/.cleat-e2e-login}"
case "$ROOT" in /*) ;; *) die "CLEAT_E2E_LOGIN_ROOT must be an absolute path: $ROOT" ;; esac
case "$ROOT" in *[!A-Za-z0-9/._-]*) die "CLEAT_E2E_LOGIN_ROOT may hold only letters, digits, / . _ and -: $ROOT" ;; esac
ROOT="${ROOT%/}"
case "$ROOT" in
  ""|/|"$REAL_HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_LOGIN_ROOT must be a directory of its own, not $ROOT" ;;
esac
# The same rule as the neighbour: the root is a directory one of the two made.
if [ -e "$ROOT" ]; then
  if [ ! -d "$ROOT" ] || [ -L "$ROOT" ]; then die "the sandbox root is not a plain directory: $ROOT"; fi
  if [ ! -f "$ROOT/$E2E_ROOT_MARK" ] && [ -n "$(ls -A "$ROOT" 2>/dev/null)" ]; then
    die "the sandbox root exists, is not empty and was not made by this harness: $ROOT"
  fi
fi
mkdir -p "$ROOT" || die "cannot create $ROOT"
: > "$ROOT/$E2E_ROOT_MARK" || die "cannot write in $ROOT"

RUN_ID="$(date -u +%Y%m%d-%H%M%S)-$$"
LOGS="$ROOT/logs/login-$RUN_ID"
mkdir -p "$LOGS" || die "cannot create $LOGS"
SBX="$ROOT/sbx"
SBX_HOME="$SBX/home"
PROJ="$SBX/proj/e2ecage"
CLEAT_COPY="$ROOT/cli/bin/cleat"
CFG_DIR="$SBX_HOME/.config/cleat"
ACCOUNTS="$CFG_DIR/accounts"
STAND="$SBX/standins"
BR_DIR="$STAND/browser"
ANTH="$STAND/anthropic"
MIRROR="$STAND/path-without-socat"
CN="" GW="" VOL=""
SETUP_DONE=0
SIGNIN_PID=""
HAVE_SOCAT=0
PROXY_LOG=""

# ── Teardown: the neighbour removes by exact name ────────────────────────────
harness() {                              # <egress-real.sh args...>
  local a=()
  [ "$OPT_ASSUME" = 1 ] && a+=(--assume-validated)
  [ -n "$OPT_CLEAT" ] && a+=(--cleat "$OPT_CLEAT")
  CLEAT_E2E_ROOT="$ROOT" HOME="$REAL_HOME" bash "$HARNESS" ${a[@]+"${a[@]}"} "$@"
}
is_up() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null || true)" = true ]; }
gw_health() { docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null || true; }

# Every Claude Code in the box, the stand-in included, is ended. The box image
# has no pkill, so the shell's own kill walks /proc. The stand-in runs as
# "python3 <path>/claude", so the first two words of a command line are read.
box_signal_claude() {                    # <TERM|KILL> : prints how many it signalled
  docker exec -u 0 "$CN" sh -c 'n=0; for d in /proc/[0-9]*; do
    a="$(tr "\0" "\n" < "$d/cmdline" 2>/dev/null | head -n 2 | tr "\n" " ")"
    case "$a" in claude\ *|*/claude\ *) kill -'"$1"' "${d#/proc/}" 2>/dev/null && n=$((n + 1)) ;; esac
  done; echo "$n"' 2>/dev/null
}
box_end_claude() {
  local i=0
  [ -n "$CN" ] && is_up "$CN" || return 0
  [ "$(box_signal_claude TERM)" = 0 ] && return 0
  while [ "$i" -lt 10 ]; do
    sleep 0.3
    [ "$(box_signal_claude 0)" = 0 ] && return 0
    i=$((i + 1))
  done
  box_signal_claude KILL >/dev/null
  sleep 0.3
  return 0
}
signin_kill() {
  if [ -n "$SIGNIN_PID" ] && kill -0 "$SIGNIN_PID" 2>/dev/null; then
    kill -TERM "$SIGNIN_PID" 2>/dev/null
    wait "$SIGNIN_PID" 2>/dev/null
  fi
  SIGNIN_PID=""
}
TORN_DOWN=0
teardown() {
  [ "$TORN_DOWN" = 1 ] && return 0
  TORN_DOWN=1
  signin_kill
  if [ "$SETUP_DONE" = 1 ]; then
    harness --teardown > "$LOGS/teardown.out" 2>&1 || true
  fi
}
on_exit() {
  local rc=$?
  trap - EXIT INT TERM HUP
  if [ "$OPT_KEEP" = 1 ] && [ "$SETUP_DONE" = 1 ] && [ "$TORN_DOWN" = 0 ]; then
    signin_kill
    say ""
    say "Kept for debugging: $CN $GW"
    say "Remove it all:  CLEAT_E2E_ROOT=$ROOT $HARNESS --teardown"
  elif [ "$TORN_DOWN" = 0 ]; then
    say ""
    say "Stopped early: removing what this run made."
    teardown
  fi
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# ── Running things, with the evidence kept ───────────────────────────────────
CASE_ID="setup"
CASE_LOG="$LOGS/setup.log"
CASE_FAIL=0
CASE_GAP=0
CASE_NOTES=""
OUT=""
RC=0

x() {                                    # <label> <command...>
  local label="$1"
  shift
  OUT="$(bounded "$E2E_CMD_BOUND" "$@" 2>&1)"
  RC=$?
  OUT="$(printf '%s' "$OUT" | strip_ansi)"
  { printf -- '--- %s (rc=%s)\n' "$label" "$RC"; printf '%s\n' "$OUT"; } >> "$CASE_LOG"
}
cl_raw() {
  [ "$HOME" = "$SBX_HOME" ] || { echo "refused: HOME is not the sandbox" >&2; return 97; }
  ( cd "$PROJ" && exec "$CLEAT_COPY" "$@" ) </dev/null
}
xcl() { x "cleat $*" cl_raw "$@"; }
note() { printf -- '--- %s\n' "$*" >> "$CASE_LOG"; }

fail() {                                 # <what did not hold>
  CASE_FAIL=$((CASE_FAIL + 1))
  {
    printf '      - %s\n' "$1"
    printf '%s\n' "$OUT" | grep -v '^[[:space:]]*$' | head -n 14 | cut -c1-200 | sed 's/^/          | /'
  } >> "$LOGS/$CASE_ID.fail"
}
gap() {
  CASE_GAP=$((CASE_GAP + 1))
  printf '      - %s\n' "$1" >> "$LOGS/$CASE_ID.gap"
}
remark() { CASE_NOTES="$CASE_NOTES${CASE_NOTES:+, }$1"; }
has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }
want_has() { has "$1" || fail "${2:-expected to read: $1}"; }
want_not() { if has "$1"; then fail "${2:-did not expect to read: $1}"; fi; }
want_rc() { [ "$RC" = "$1" ] || fail "${2:-expected exit status $1}, got $RC"; }
want_eq() { [ "$1" = "$2" ] || fail "$3: expected '$2', got '$1'"; }

# ── The stand-ins ────────────────────────────────────────────────────────────
# A made-up person, as the profile endpoint would describe the login.
profile() {                              # <access token> <uuid> <email> <organisation uuid> <organisation name>
  printf '{"account":{"uuid":"%s","email":"%s","full_name":"Test Person"},"organization":{"uuid":"%s","name":"%s","cc_onboarding_flags":{}}}' \
    "$2" "$3" "$4" "$5" > "$ANTH/profiles/$1"
}
UUID_A="11111111-1111-4111-8111-111111111111"
UUID_B="22222222-2222-4222-8222-222222222222"
plant_host() {
  local t g d
  mkdir -p "$BR_DIR" "$ANTH/profiles" "$ANTH/usage" "$MIRROR" || return 1
  cp "$FAKE_BROWSER" "$BR_DIR/fake-browser.sh" && chmod 0755 "$BR_DIR/fake-browser.sh" || return 1
  cp "$FAKE_CURL" "$ANTH/curl" && chmod 0755 "$ANTH/curl" || return 1
  for t in open xdg-open; do
    printf '#!/bin/sh\nexec %s "$@"\n' "$BR_DIR/fake-browser.sh" > "$SBX/bin/$t" && chmod 0755 "$SBX/bin/$t" || return 1
  done
  printf '#!/bin/sh\nexec %s "$@"\n' "$ANTH/curl" > "$SBX/bin/curl" && chmod 0755 "$SBX/bin/curl" || return 1
  for g in 1 2 3; do
    profile "e2e-at-lab-a-$g" "$UUID_A" "a@example.com" "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa" "Example Lab A"
    profile "e2e-at-lab-b-$g" "$UUID_B" "b@example.com" "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" "Example Lab B"
  done
  : > "$ANTH/requests.log"
  # Every program of the host's PATH but socat, for the python forward.
  if command -v socat >/dev/null 2>&1; then
    HAVE_SOCAT=1
    local IFS=:
    for d in $PATH; do
      [ -d "$d" ] || continue
      [ "$d" = "$SBX/bin" ] && continue
      ln -s "$d"/* "$MIRROR"/ 2>/dev/null
    done
    rm -f "$MIRROR/socat"
    [ -e "$MIRROR/docker" ] || return 1
  fi
  return 0
}
plant_box() {
  docker exec "$CN" test -e "$BOX_CLAUDE.e2e-real" 2>/dev/null && docker exec "$CN" test -d "$BOX_CTL" 2>/dev/null && return 0
  docker exec -u 0 "$CN" sh -c "cd '${BOX_CLAUDE%/*}' && { [ -e claude.e2e-real ] || [ -L claude.e2e-real ] || mv claude claude.e2e-real; } && mkdir -p '$BOX_CTL' && chown coder '$BOX_CTL'" || return 1
  docker exec -i -u 0 "$CN" sh -c "cat > '$BOX_CLAUDE' && chmod 0755 '$BOX_CLAUDE' && chown coder '$BOX_CLAUDE'" < "$FAKE_CLAUDE" || return 1
  docker exec "$CN" test -e "$BOX_CLAUDE.e2e-real"
}
browser_reset() {
  rm -f "$BR_DIR/opened.log" "$BR_DIR/callback.url" "$BR_DIR/reply.status" "$BR_DIR/reply.headers" \
    "$BR_DIR/reply.body" "$BR_DIR/reply.err" "$BR_DIR/done" "$BR_DIR/play"
}
requests_count() { awk 'END { print NR + 0 }' "$ANTH/requests.log" 2>/dev/null; }
requests_since() { awk -v n="$1" 'NR > n' "$ANTH/requests.log" 2>/dev/null; }

# ── The state every case starts from ─────────────────────────────────────────
# The box up, its gateway healthy, the stand-in Claude Code in it, no Claude
# Code running, the box on the shared login and no named account on the host.
to_base() {
  local i=0
  signin_kill
  if ! docker inspect "$CN" >/dev/null 2>&1; then
    xcl run
  elif ! is_up "$CN"; then
    xcl start
  fi
  while [ "$(gw_health "$GW")" != healthy ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
  [ "$(gw_health "$GW")" = healthy ] || xcl egress restart
  if ! is_up "$CN" || [ "$(gw_health "$GW")" != healthy ]; then return 1; fi
  plant_box || return 1
  box_end_claude
  xcl account default
  case "$ACCOUNTS" in "$SBX"/*) rm -rf "$ACCOUNTS" ;; esac
  rm -f "$CFG_DIR/run/$CN/auth/.credentials.json"
  # The host opens at most six URLs a minute for one box. The cases sign in
  # more often than a person does, so each starts with that count at zero.
  rm -f "$CFG_DIR/run/$CN/clipclaim/.opens"
  : > "$ANTH/requests.log"
  browser_reset
  return 0
}

# ── One sign-in ──────────────────────────────────────────────────────────────
# signin <backend> <max secs> [plan lines for the stand-in Claude Code...] [-- play lines for the browser...]
#   backend  python | socat | host (whatever this host's forward picks)
# Returns 2 and runs nothing when the host has no socat and socat was asked for.
# Leaves: RC and OUT (cleat login's exit status and what its terminal showed),
# B_CODE B_BYTES B_LOC B_HEAD (what the browser got back), TRACE (what the
# stand-in in the box recorded), PLOG (what the host's forward logged), S_PORT.
S_N=0
S_RAW=""
B_CODE="" B_BYTES="" B_LOC="" B_HEAD="" TRACE="" PLOG="" S_PORT="" PLOG_OFF=0
signin_start() {                         # <backend> <max secs> <bridge mode or ""> [plan...] [-- play...]
  local backend="$1" maxs="$2" bridge="$3" side=c a cplan="" bplan="" p
  shift 3
  for a in "$@"; do
    if [ "$a" = "--" ]; then side=b
    elif [ "$side" = c ]; then cplan="$cplan$a
"
    else bplan="$bplan$a
"
    fi
  done
  case "$backend" in
    python) if [ "$HAVE_SOCAT" = 1 ]; then p="$SBX/bin:$MIRROR"; else p="$PATH"; fi ;;
    socat) [ "$HAVE_SOCAT" = 1 ] || return 2; p="$PATH" ;;
    *) p="$PATH" ;;
  esac
  S_N=$((S_N + 1))
  S_RAW="$LOGS/$CASE_ID.signin$S_N.raw"
  rm -f "$S_RAW" "$S_RAW.status"
  box_end_claude
  printf '%s' "$cplan" | docker exec -i -u 0 "$CN" sh -c "cat > '$BOX_CTL/plan' && rm -f '$BOX_CTL/trace' && chown coder '$BOX_CTL/plan'"
  browser_reset
  [ -n "$bplan" ] || bplan="code=e2e-made-up-code
"
  printf '%s' "$bplan" > "$BR_DIR/play"
  PLOG_OFF=0
  [ -f "$PROXY_LOG" ] && PLOG_OFF="$(wc -c < "$PROXY_LOG" | tr -d '[:space:]')"
  {
    printf -- '--- sign-in %s on the %s forward, bridge %s\n' "$S_N" "$backend" "${bridge:-as shipped}"
    printf '    plan: %s\n' "$(printf '%s' "$cplan" | tr '\n' ' ')"
    printf '    play: %s\n' "$(printf '%s' "$bplan" | tr '\n' ' ')"
  } >> "$CASE_LOG"
  (
    cd "$PROJ" || exit 9
    [ -n "$bridge" ] && export CLEAT_BROWSER_BRIDGE="$bridge"
    PATH="$p" exec python3 "$PTYHOLD" --out "$S_RAW" --size 40x200 --max "$maxs" -- "$CLEAT_COPY" login
  ) </dev/null >/dev/null 2>&1 &
  SIGNIN_PID=$!
  return 0
}
plog_now() { [ -f "$PROXY_LOG" ] && tail -c "+$((PLOG_OFF + 1))" "$PROXY_LOG" 2>/dev/null; }
signin_finish() {
  local i=0 bmax
  wait "$SIGNIN_PID" 2>/dev/null
  RC=$?
  SIGNIN_PID=""
  # The browser stand-in answers in the background. It is done within its own
  # time limit, whatever became of the sign-in.
  if [ -f "$BR_DIR/opened.log" ]; then
    bmax="$(sed -n 's/^max_time=//p' "$BR_DIR/play" | head -n 1)"
    [ -n "$bmax" ] || bmax=30
    while [ ! -f "$BR_DIR/done" ] && [ "$i" -lt $((bmax * 5 + 15)) ]; do sleep 0.2; i=$((i + 1)); done
  fi
  OUT="$(strip_ansi < "$S_RAW" 2>/dev/null | grep -v '^[[:space:]]*$')"
  B_CODE="" B_BYTES="" B_LOC="" B_HEAD=""
  if [ -f "$BR_DIR/reply.status" ]; then
    # shellcheck disable=SC2046
    set -- $(head -n 1 "$BR_DIR/reply.status")
    B_CODE="${1:-}"; B_BYTES="${2:-}"
    [ "$B_CODE" = "curl-failed" ] && B_CODE="curl-failed-${2:-}" && B_BYTES="${4:-0}"
  fi
  B_LOC="$(grep -i '^location:' "$BR_DIR/reply.headers" 2>/dev/null | head -n 1 | tr -d '\r')"
  [ -f "$BR_DIR/reply.body" ] && B_HEAD="$(head -c "${#PAGE_MARK}" "$BR_DIR/reply.body" 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9-')"
  TRACE="$(docker exec "$CN" cat "$BOX_CTL/trace" 2>/dev/null)"
  PLOG="$(plog_now)"
  S_PORT="$(printf '%s\n' "$TRACE" | sed -n 's/^port=//p' | head -n 1)"
  [ -n "$S_PORT" ] || S_PORT="$(sed -n 's/^http:\/\/[a-z0-9.]*:\([0-9]*\)\/.*/\1/p' "$BR_DIR/callback.url" 2>/dev/null | head -n 1)"
  {
    printf -- '--- sign-in %s ended: cleat login rc=%s (%s)\n' "$S_N" "$RC" "$(cat "$S_RAW.status" 2>/dev/null)"
    printf '%s\n' "$OUT" | cut -c1-240 | sed 's/^/    term | /'
    printf '    browser: opened %s, called %s, got code=%s bytes=%s %s body starts "%s"\n' \
      "$(awk 'END { print NR + 0 }' "$BR_DIR/opened.log" 2>/dev/null) URL" "$(cut -c1-80 "$BR_DIR/callback.url" 2>/dev/null)" \
      "${B_CODE:-none}" "${B_BYTES:-0}" "$B_LOC" "$B_HEAD"
    printf '%s\n' "$TRACE" | cut -c1-200 | sed 's/^/    box  | /'
    printf '%s\n' "$PLOG" | cut -c1-200 | sed 's/^/    host | /'
  } >> "$CASE_LOG"
  box_end_claude
}
signin() {                               # <backend> <max secs> [plan...] [-- play...]
  local backend="$1" maxs="$2"
  shift 2
  signin_start "$backend" "$maxs" "" "$@" || return $?
  signin_finish
}
trace_has() { case "$TRACE" in *"$1"*) return 0 ;; esac; return 1; }
plog_has() { case "$PLOG" in *"$1"*) return 0 ;; esac; return 1; }
want_trace() { trace_has "$1" || fail "${2:-the stand-in in the box did not record: $1}"; }
want_plog() { plog_has "$1" || fail "${2:-the host forward did not log: $1}"; }
# The lines every completed sign-in into a named account shows.
want_saved() {                           # <account>
  want_rc 0 "cleat login into $1 should exit 0"
  want_has "Login successful." "the stand-in never reported a completed sign-in"
  want_has "Auth saved to account $1." "cleat login did not say the login was saved to $1"
  want_answered
}
# The browser got an answer to its callback. Today that is the 302 the box
# itself sends, relayed by the forward. Once finding R02 is fixed it is a short
# fixed page of the host. This check holds for both.
want_answered() {
  case "$B_CODE" in
    302) case "$B_LOC" in *"/oauth/code/success"*) ;; *) fail "the browser was sent somewhere else than the success page: '$B_LOC'" ;; esac ;;
    200) if [ "$B_HEAD" = "$PAGE_MARK" ] || [ "${B_BYTES:-0}" -gt 16384 ] 2>/dev/null; then fail "the browser got ${B_BYTES} bytes that are no fixed page of the host"; fi ;;
    *) fail "the browser got no answer to its callback through the forward: '${B_CODE:-nothing}'" ;;
  esac
}
store_file() { printf '%s' "$ACCOUNTS/$1/.credentials.json"; }
store_has() { grep -q -- "$2" "$(store_file "$1")" 2>/dev/null; }
store_sum() { cksum < "$(store_file "$1")" 2>/dev/null | tr -d ' '; }
box_staged_has() { docker exec "$CN" grep -q -- "$1" /home/coder/.cleat-auth/.credentials.json 2>/dev/null; }
# The state word cleat account list prints for an account: ok, re-login or signed (out).
acct_state() {                           # <account> : reads OUT
  printf '%s\n' "$OUT" | awk -v a="$1" '{ for (i = 1; i < NF; i++) if ($i == a) { print $(i + 1); exit } }'
}
port_answers() { ( exec 9<>"/dev/tcp/127.0.0.1/$1" ) 2>/dev/null; }
pin() {                                  # <account>
  xcl account "$1"
  want_rc 0 "cleat account $1 should exit 0"
  want_has "is now on account $1" "cleat account $1 did not say the box is on $1"
}
gw_counts() { docker exec "$GW" /usr/local/bin/gw-admin counts 2>/dev/null | awk '{ print $3 " " $4 }'; }
gw_allow_rows() { docker logs "$GW" 2>&1 | grep -c ' allow host=' || true; }
gw_allow_hosts_since() {                 # <rows before>
  docker logs "$GW" 2>&1 | grep ' allow host=' | awk -v n="$1" 'NR > n' | sed -n 's/.* allow host=\([^ ]*\) .*/\1/p' | sort -u | tr '\n' ' '
}

# ── Setup ────────────────────────────────────────────────────────────────────
setup() {
  local t0=$SECONDS line v
  say "cleat egress, a sign-in with no account"
  say "  sandbox          $ROOT"
  say "  logs             $LOGS"
  # The cage, made by the neighbour and kept. Whatever an earlier run of this
  # script left under the root is removed first, by the same exact names.
  harness --teardown > "$LOGS/setup-teardown.out" 2>&1 || true
  SETUP_DONE=1
  if ! harness --keep --only E01 > "$LOGS/setup-harness.out" 2>&1; then
    printf '%-5s %-5s %-76s %3ss\n' "FAIL" "setup" "egress-real.sh could not make the caged box" "$((SECONDS - t0))"
    tail -n 25 "$LOGS/setup-harness.out" | sed 's/^/          | /'
    return 1
  fi
  line="$(grep '^Kept for debugging: ' "$LOGS/setup-harness.out" | tail -n 1)"
  # shellcheck disable=SC2086
  set -- ${line#Kept for debugging: }
  CN="${1:-}"; GW="${2:-}"
  case "$CN" in cleat-e2ecage-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) die "the neighbour named a box this script will not act on: '$CN'" ;; esac
  case "$GW" in cleat-gw-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) die "the neighbour named a gateway this script will not act on: '$GW'" ;; esac
  VOL="$GW-sock"
  if [ ! -x "$CLEAT_COPY" ] || [ ! -d "$PROJ" ] || [ ! -d "$SBX/bin" ]; then
    die "the neighbour's sandbox is not where this script expects it under $ROOT"
  fi
  PROXY_LOG="$CFG_DIR/run/$CN/bridge/proxy-log"
  # The sandbox the neighbour made, entered the way it enters it.
  for v in $(env | sed -n 's/^\(CLEAT_[A-Za-z0-9_]*\)=.*/\1/p'); do
    case "$v" in CLEAT_E2E_*) ;; *) unset "$v" ;; esac
  done
  export HOME="$SBX_HOME" TMPDIR="$SBX/tmp" XDG_CONFIG_HOME="$SBX_HOME/.config"
  export CLEAT_NO_IDLE_SWEEP=1 CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1
  export CLEAT_NO_AUTOSTART=1 CLEAT_NO_INSTALL_CHECK=1 CLEAT_NO_DOCKER_GATE=1 CLEAT_NO_DISK_GATE=1
  export CLEAT_NO_CLIPBOARD_IMAGE=1
  export TERM=xterm-256color
  unset COLORTERM XDG_STATE_HOME XDG_DATA_HOME XDG_CACHE_HOME BROWSER
  export PATH="$SBX/bin:$PATH"
  plant_host || die "could not plant the host stand-ins under $STAND"
  plant_box || die "could not put the stand-in Claude Code in $CN"
  v="$(docker exec "$CN" "$BOX_CLAUDE.e2e-real" --version 2>/dev/null | head -n 1)"
  say "  claude in box    ${v:-unknown} (kept beside the stand-in as claude.e2e-real)"
  if [ "$HAVE_SOCAT" = 1 ]; then
    say "  host forward     socat is on this host. The python forward runs with socat taken off PATH"
  else
    say "  host forward     no socat on this host: the socat cases prove nothing here"
  fi
  say ""
  printf '%-5s %-5s %-76s %3ss\n' "ok" "setup" "box $CN made by egress-real.sh, stand-ins planted" "$((SECONDS - t0))"
}

# ── Cases ────────────────────────────────────────────────────────────────────
# Item 4 of the short list, the half no stand-in can play: the real binary.
c_L01() {
  local b counts0 counts1 rows0 url new seen=""
  for b in python socat; do
    to_base || { fail "the cage could not be brought to its base state"; return 0; }
    pin lab-a
    counts0="$(gw_counts)"; rows0="$(gw_allow_rows)"
    signin "$b" 100 mode=real -- code=e2e-made-up-code max_time=45
    if [ $? = 2 ]; then remark "no socat on this host, the socat half proves nothing"; continue; fi
    [ "$RC" != 124 ] || fail "the real sign-in never ended by itself: nothing reached it, or it waits for a code to be pasted"
    want_has "Authenticating with your Anthropic team account" "cleat login did not start"
    want_has "Opening browser" "the real Claude Code did not start its sign-in under the cage"
    url="$(head -n 1 "$BR_DIR/opened.log" 2>/dev/null)"
    case "$url" in
      https://claude.com/*redirect_uri=http%3A%2F%2Flocalhost%3A*|https://claude.ai/*redirect_uri=http%3A%2F%2Flocalhost%3A*) ;;
      "") fail "the host was never asked to open the sign-in URL the real Claude Code makes" ;;
      *) fail "the URL the host opened is not an authorize URL at claude.com with a loopback redirect: $(printf '%s' "$url" | cut -c1-120)" ;;
    esac
    want_answered
    want_has "Login failed" "the real Claude Code did not report a failed sign-in for a made-up code"
    want_has "status code 400" "the token endpoint did not answer the made-up code with a 400"
    counts1="$(gw_counts)"
    new="$(gw_allow_hosts_since "$rows0")"
    note "gateway counts before '$counts0' after '$counts1', new allow rows for: $new"
    [ "${counts1%% *}" -gt "${counts0%% *}" ] 2>/dev/null || fail "the gateway allowed no new tunnel during the sign-in (allowed and denied before: $counts0, after: $counts1)"
    want_eq "${counts1##* }" "${counts0##* }" "denials at the gateway during the sign-in (it must need nothing outside the policy)"
    case " $new " in *" platform.claude.com "*) ;; *) fail "no allow row for platform.claude.com, the host of the token endpoint (new rows: ${new:-none})" ;; esac
    [ "$RC" != 0 ] || fail "cleat login exited 0 for a sign-in the token endpoint refused"
    want_not "Auth saved" "cleat login said a refused sign-in was saved"
    [ ! -s "$(store_file lab-a)" ] || fail "account lab-a holds a credential after a refused sign-in"
    [ "$CASE_FAIL" = 0 ] || { fail "(the lines above are from the $b forward)"; return 0; }
    seen="$seen${seen:+ and }$b"
  done
  remark "$(docker exec "$CN" "$BOX_CLAUDE.e2e-real" --version 2>/dev/null | head -n 1 | cut -d' ' -f1) on the $seen forward, allow rows: ${new% }"
}

# Item 4, cleat's own side: the forward, the harvest, the message.
c_L02() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  want_has "It has no login yet" "a new account did not say it has no login yet"
  signin python 60 label=lab-a gen=1
  want_has "Authenticating with your Anthropic team account"
  want_has "Your browser will open automatically for sign-in."
  want_saved lab-a
  [ "$HAVE_SOCAT" = 0 ] || want_plog "using python3 fallback" "the python forward was asked for and another one ran"
  want_trace "store-env=/home/coder/.cleat-auth" "the sign-in in the box was not pointed at the account's own store"
  want_trace "env HTTPS_PROXY=http://127.0.0.1:3128" "the sign-in in the box did not carry the cage's proxy setting"
  want_trace "env BROWSER=/usr/local/bin/open-bridge" "the sign-in in the box was not given the bridge as its browser"
  want_trace "tty=1" "the sign-in in the box had no terminal"
  want_trace "state-ok=1" "the callback did not carry the state of the URL the box opened"
  want_eq "$(awk 'END { print NR + 0 }' "$BR_DIR/opened.log" 2>/dev/null)" "1" "URLs the host was asked to open"
  store_has lab-a "e2e-rt-lab-a-1" || fail "account lab-a does not hold the login the sign-in made"
  [ -n "$(find "$(store_file lab-a)" -perm 600 2>/dev/null)" ] || fail "the stored credential is not readable by its owner alone"
  grep -q "$UUID_A" "$ACCOUNTS/lab-a/meta" 2>/dev/null || fail "the account does not record whose login it is"
  grep -q "/api/oauth/profile e2e-at-lab-a-1" "$ANTH/requests.log" 2>/dev/null || fail "cleat never asked whose login it was before it saved it"
  [ ! -e "$SBX_HOME/.claude/.credentials.json" ] || fail "the sign-in also wrote the shared login at ~/.claude"
  if [ -n "$S_PORT" ] && port_answers "$S_PORT"; then fail "port $S_PORT, which the box named, still answers on the host after the sign-in"; fi
  xcl account list
  want_eq "$(acct_state lab-a)" "ok" "how account lab-a reads in cleat account list"
  want_has "a@example.com" "cleat account list does not show whose login lab-a is"
}

# The forward a host with socat uses, against a listener like the real one.
c_L03() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin socat 45 label=lab-a gen=1 listen=v4 wait=30 -- code=e2e-made-up-code max_time=20
  if [ $? = 2 ]; then remark "no socat on this host, nothing proven"; return 0; fi
  want_plog "using socat on host" "the socat forward was asked for and another one ran"
  if ! trace_has "state-ok=1" || ! has "Auth saved to account lab-a."; then
    gap "the socat forward did not carry the callback to a box that listens on 127.0.0.1 alone: the browser got '${B_CODE:-nothing}', the box read '$(printf '%s\n' "$TRACE" | sed -n 's/^request-bytes=//p' | tail -n 1)' bytes, cleat login ended $RC"
    return 0
  fi
  want_saved lab-a
  store_has lab-a "e2e-rt-lab-a-1" || fail "account lab-a does not hold the login the sign-in made"
  if [ -n "$S_PORT" ] && port_answers "$S_PORT"; then fail "port $S_PORT, which the box named, still answers on the host after the sign-in"; fi
}

c_L04() {
  local b
  for b in python socat; do
    to_base || { fail "the cage could not be brought to its base state"; return 0; }
    pin lab-a
    signin "$b" 45 label=lab-a gen=1 listen=v6 wait=30 -- code=e2e-made-up-code max_time=20
    if [ $? = 2 ]; then remark "no socat on this host, the socat half proves nothing"; continue; fi
    want_saved lab-a
    store_has lab-a "e2e-rt-lab-a-1" || fail "on the $b forward account lab-a does not hold the login"
    [ "$CASE_FAIL" = 0 ] || { fail "(the lines above are from the $b forward)"; return 0; }
  done
}

# Item 4, second half, as far as it goes with no session: the switch.
c_L05() {
  local sum_a
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin python 60 label=lab-a gen=1
  want_saved lab-a
  sum_a="$(store_sum lab-a)"
  pin lab-b
  want_has "It has no login yet" "the second account did not say it has no login yet"
  if docker exec "$CN" test -e /home/coder/.cleat-auth/.credentials.json 2>/dev/null; then
    fail "after the switch to an empty account the box still holds a staged login"
  fi
  signin python 60 label=lab-b gen=1
  want_saved lab-b
  store_has lab-b "e2e-rt-lab-b-1" || fail "account lab-b does not hold its own login"
  if store_has lab-b "e2e-rt-lab-a"; then fail "account lab-b holds the login of lab-a"; fi
  want_eq "$(store_sum lab-a)" "$sum_a" "the stored login of lab-a after a sign-in into lab-b"
  box_staged_has "e2e-rt-lab-b-1" || fail "the box pinned to lab-b does not hold the login of lab-b"
  pin lab-a
  box_staged_has "e2e-rt-lab-a-1" || fail "back on lab-a the box does not hold the login of lab-a"
  if box_staged_has "e2e-rt-lab-b"; then fail "back on lab-a the box still holds the login of lab-b"; fi
  want_eq "$(store_sum lab-a)" "$sum_a" "the stored login of lab-a after the switch back"
  store_has lab-b "e2e-rt-lab-b-1" || fail "the switch back took the login out of account lab-b"
  xcl account list
  want_eq "$(acct_state lab-a)" "ok" "how account lab-a reads in cleat account list"
  want_eq "$(acct_state lab-b)" "ok" "how account lab-b reads in cleat account list"
  want_has "a@example.com"
  want_has "b@example.com"
  xcl account default
  want_rc 0 "cleat account default should exit 0"
  if docker exec "$CN" test -e /home/coder/.cleat-auth/.credentials.json 2>/dev/null; then
    fail "back on the shared login the box still holds a staged login"
  fi
}

c_L06() {
  local sum_a
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin python 60 label=lab-a gen=1
  want_saved lab-a
  sum_a="$(store_sum lab-a)"
  signin python 60 label=lab-b gen=2
  want_rc 0 "cleat login should exit 0 when the sign-in itself completed"
  want_has "You signed in as another account, so it was not saved to lab-a" "cleat login did not say the login was another person's"
  want_has "b@example.com" "the notice does not name who the login belongs to"
  want_has "cleat account adopt" "the notice does not say how to keep the held login"
  want_not "Auth saved to account" "cleat login said another person's login was saved"
  want_eq "$(store_sum lab-a)" "$sum_a" "the stored login of lab-a after a sign-in as another person"
  xcl account held
  want_has "for account lab-a" "cleat account held does not list the login that was held"
  xcl account list
  want_has "a@example.com" "account lab-a no longer shows its own person"
}

c_L07() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  # A Claude Code that stopped honouring the variable cleat points it with.
  signin python 60 label=lab-a gen=1 store=home
  want_rc 0
  want_trace "wrote=/home/coder/.claude/.credentials.json" "the stand-in did not write past the store it was pointed at"
  want_has "Signed in, but the login did not reach account lab-a" "cleat login did not say the login never reached the account"
  want_not "Auth saved" "cleat login said a login was saved that never reached the account"
  [ ! -s "$(store_file lab-a)" ] || fail "account lab-a holds a credential nobody wrote to it"
  xcl account list
  want_eq "$(acct_state lab-a)" "signed" "how account lab-a reads in cleat account list"
  rm -f "$SBX_HOME/.claude/.credentials.json"
  # A sign-in the box side reports as failed.
  signin python 60 label=lab-a gen=1 rc=1 write=no
  [ "$RC" != 0 ] || fail "cleat login exited 0 for a sign-in that failed in the box"
  want_not "Auth saved" "cleat login said a failed sign-in was saved"
  want_not "Signed in" "cleat login said a failed sign-in signed somebody in"
  [ ! -s "$(store_file lab-a)" ] || fail "account lab-a holds a credential after a failed sign-in"
}

# Steps 3.4b-ev and 3.4b-am with the eight hours cut to seconds: the access
# token of the stand-in's login expires while the gateway is stopped.
c_L08() {
  local n0 ev am late held
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-b
  signin python 60 label=lab-b gen=1 expires_in=10
  want_saved lab-b
  docker stop -t 2 "$GW" >/dev/null 2>&1
  note "gateway stopped: $(docker inspect -f '{{.State.Status}}' "$GW" 2>/dev/null)"
  is_up "$CN" || fail "the box did not stay up with its gateway stopped"
  sleep 11
  xcl account list
  ev="$(acct_state lab-b)"
  n0="$(requests_count)"
  xcl rm
  want_rc 0 "cleat rm should exit 0"
  want_has "Removed $CN." "cleat rm did not say it removed the box"
  late="$(requests_since "$n0" | grep '/api/oauth/profile' || true)"
  [ -z "$late" ] || fail "cleat rm sent an expired access token out to ask whose it is: $late"
  store_has lab-b "e2e-rt-lab-b-1" || fail "account lab-b lost its login at cleat rm"
  xcl account list
  am="$(acct_state lab-b)"
  want_eq "$am" "ok" "how account lab-b reads after the rm (its refresh token is the one it had)"
  remark "untouched login: $ev in the evening, $am after the rm"

  # The same night, but Claude Code refreshed the login inside the box before
  # the gateway went. The box holds a newer login than the account: another
  # refresh token and an access token that expires later. Both access tokens
  # die in the outage and nothing can say whose the newer login is any more.
  to_base || { fail "the cage could not be made again after the rm"; return 0; }
  pin lab-b
  signin python 60 label=lab-b gen=1 expires_in=12
  want_saved lab-b
  printf 'label=lab-b\ngen=2\nexpires_in=13\n' | docker exec -i -u 0 "$CN" sh -c "cat > '$BOX_CTL/plan'"
  docker exec -u coder -e CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-auth "$CN" "$BOX_CLAUDE" e2e-refresh >> "$CASE_LOG" 2>&1 \
    || fail "the stand-in could not play a refresh inside the box"
  box_staged_has "e2e-rt-lab-b-2" || fail "the box does not hold the refreshed login"
  docker stop -t 2 "$GW" >/dev/null 2>&1
  sleep 14
  n0="$(requests_count)"
  xcl rm
  want_rc 0 "cleat rm should exit 0 with a newer login in the box"
  want_has "Removed $CN." "cleat rm did not say it removed the box"
  late="$(requests_since "$n0" | grep 'e2e-at-lab-b-2' || true)"
  [ -z "$late" ] || fail "cleat rm sent the expired access token of the newer login out: $late"
  held="$(grep -rl "e2e-rt-lab-b-2" "$ACCOUNTS" 2>/dev/null | head -n 1)"
  [ -n "$held" ] || fail "the newer login is nowhere on the host after cleat rm: it was lost with the box"
  if store_has lab-b "e2e-rt-lab-b-2"; then
    fail "cleat rm wrote a login into account lab-b that nothing could vouch for"
  else
    want_has "Kept a login from $CN that account lab-b does not have." "cleat rm did not say it kept the newer login"
    want_has "cleat account adopt" "cleat rm did not say how to save the kept login"
  fi
  xcl account held
  want_has "for account lab-b" "cleat account held does not list the kept login"
  xcl account list
  remark "refreshed login: kept as held, account reads $(acct_state lab-b)"
}

# Batch M, finding R02: what the box answers the callback with is relayed to
# the host's browser. The property asked for is that none of it arrives.
r02_case() {                             # <backend> <where the box listens>
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin "$1" 60 label=lab-a gen=1 "listen=$2" reply=page:2000000 wait=30 -- code=e2e-made-up-code max_time=20
  if [ $? = 2 ]; then remark "no socat on this host, nothing proven"; return 0; fi
  [ "$1" != python ] || [ "$HAVE_SOCAT" = 0 ] || want_plog "using python3 fallback" "the python forward was asked for and another one ran"
  [ "$1" != socat ] || want_plog "using socat on host" "the socat forward was asked for and another one ran"
  trace_has "state-ok=1" || { fail "the callback never reached the box, so nothing was learned about its answer"; return 0; }
  want_has "Auth saved to account lab-a." "the sign-in itself did not complete"
  if [ "$B_HEAD" = "$PAGE_MARK" ]; then
    gap "the host browser received ${B_BYTES:-?} bytes of a page the box wrote, through the $1 forward"
  else
    want_answered
  fi
}
c_L09() { r02_case python v4; }
# On ::1, where the socat forward delivers whether or not finding F1 is fixed.
c_L10() { r02_case socat v6; }

c_L11() {
  local i=0 url=""
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin_start python 60 off label=lab-a gen=1 wait=40
  while [ "$i" -lt 100 ]; do
    url="$(plog_now | sed -n 's/.* url=\(https:\/\/.*\)$/\1/p' | head -n 1)"
    [ -n "$url" ] && break
    kill -0 "$SIGNIN_PID" 2>/dev/null || break
    sleep 0.3
    i=$((i + 1))
  done
  if [ -e "$BR_DIR/opened.log" ]; then
    fail "with the bridge off the host was still asked to open a URL: $(head -n 1 "$BR_DIR/opened.log" | cut -c1-100)"
  fi
  if [ -z "$url" ]; then
    signin_kill
    OUT="$(plog_now)"
    fail "the sign-in URL never reached the host log, which is its only copy with the bridge off"
    return 0
  fi
  # The person opens the logged URL by hand: the stand-in is handed it directly.
  "$BR_DIR/fake-browser.sh" "$url" >/dev/null 2>&1
  signin_finish
  want_has "A URL will appear. Open it in your browser to sign in" "cleat login did not say the URL must be opened by hand"
  want_has "CLEAT_BROWSER_BRIDGE=off" "cleat login did not name the setting that keeps the browser shut"
  want_saved lab-a
  want_eq "$(awk 'END { print NR + 0 }' "$BR_DIR/opened.log" 2>/dev/null)" "1" "URLs opened in all (the one opened by hand)"
  store_has lab-a "e2e-rt-lab-a-1" || fail "account lab-a does not hold the login"
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_FIXED=0 N_RUN=0
FAILED_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_NOTES=""; OUT=""; RC=0; S_N=0
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.gap"
  "c_$id"
  signin_kill
  N_RUN=$((N_RUN + 1))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  elif [ "$CASE_GAP" -gt 0 ]; then
    if [ -n "$known" ]; then
      word="known"; N_KNOWN=$((N_KNOWN + 1)); tail="known gap $known, expected to fail"
    else
      word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
    fi
  else
    word="ok"; N_OK=$((N_OK + 1))
    case "$CASE_NOTES" in
      *"nothing proven"*) ;;
      *) if [ -n "$known" ]; then N_FIXED=$((N_FIXED + 1)); tail="was known gap $known and HOLDS now: drop its mark"; fi ;;
    esac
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

SETUP_OK=1
setup || SETUP_OK=0
if [ "$SETUP_OK" = 1 ]; then
  i=0
  while [ "$i" -lt "${#IDS[@]}" ]; do
    if selected "${IDS[$i]}"; then run_case "$i"; fi
    i=$((i + 1))
  done
fi

say ""
LEFT=""
if [ "$OPT_KEEP" = 1 ]; then
  say "Teardown skipped (--keep)."
else
  teardown
  for _v in "$CN" "$GW"; do
    [ -n "$_v" ] && docker inspect "$_v" >/dev/null 2>&1 && LEFT="$LEFT $_v"
  done
  [ -n "$VOL" ] && docker volume inspect "$VOL" >/dev/null 2>&1 && LEFT="$LEFT $VOL"
  if [ -z "$LEFT" ]; then say "Teardown: nothing of this run is left on the engine"; else say "  LEFT BEHIND by this run:$LEFT"; fi
fi

say ""
verdict="PASS"
rc=0
if [ "$SETUP_OK" != 1 ]; then verdict="FAIL (setup)"; rc=1; fi
if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; rc=1; fi
if [ -n "$LEFT" ]; then verdict="FAIL (objects left behind)"; rc=1; fi
if [ "$N_FIXED" -gt 0 ]; then say "  $N_FIXED known gap(s) hold now. Drop their marks in the case table."; fi
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
say "  logs: $LOGS"
say "$verdict: $N_OK ok, $N_FAIL failed, $N_KNOWN known gaps still open. Cases run: $N_RUN, in $((SECONDS - T_START))s"
exit "$rc"
