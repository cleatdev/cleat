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
# endpoint refuses. When its refusal does not come back, one plain request with
# no token goes from this host to the same name, to tell a host with no route
# to Anthropic (the case is then skipped and counted apart) from a broken cage.
#
# The cage is made and removed by the neighbour egress-real.sh, under a sandbox
# root of this script's own, so the copy of the CLI, the image guard and the
# teardown by exact name are the same code. This script stops no daemon, acts
# on no container but its own two and pulls no image, so it needs no engine of
# its own. Its guard reads the names of the caged boxes that run and touches
# none of them.
#
# The forward has two backends: python3 where the host has it, socat where it
# has not (the ruling of 2026-11-27). A case names the one it runs on. The
# python one runs on the host's own PATH, which has socat too where the host
# has it, so the cases show that cleat takes python3 first. The socat one is
# reached by a PATH that holds every program of the host's PATH but python3.
# The terminal helper is started by its absolute path there. A case that asks
# for one backend FAILS when the proxy log names the other.
#
# A HOST WITH NO SOCAT (a stock Mac) cannot run the socat forward. A case that
# needs it prints "skip" and never "ok". A case with one socat half prints a
# second line that starts "skip" for that half. Both are counted apart in the
# last line. With --need-socat such a run ends FAIL, which is what CI and a
# release run pass: the fix of the socat forward is proven only where socat is.
# The same flag fails a run whose real sign-in (L01) was skipped for want of a
# route to Anthropic. The last line starts PASS: or FAIL: and nothing else.
#
# Every cleat command and every sign-in runs behind the same checks as the
# neighbour's guard: the sandbox HOME, config and temp directories, the idle
# sweep switched off, the test image present, no caged box of somebody else
# running and the stand-ins first on PATH for open, xdg-open and curl.
#
# What a run leaves under the home directory: the sandbox root (default
# ~/.cleat-e2e-login). It keeps the logs of every run under logs/ and the copy
# of the CLI the neighbour made. No teardown removes it. Nothing is left
# outside it.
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
L01||the real Claude Code starts its sign-in in the cage, takes the callback, is refused by the real token endpoint and needs no host but its own five
L02||a sign-in on the python forward ends in Auth saved to account lab-a, with the login in that account alone
L03||the same sign-in on the socat forward, the box listening on 127.0.0.1 alone as Claude Code 2.1.322 does
L04||a box that listens on ::1 alone is reached by both forwards
L05||a switch to a second account and back: each login stays in its store, a login refreshed in the box is kept at every switch, vouched for or not
L06||a sign-in as another person in a pinned box is held and never written over the account
L07||a sign-in that wrote nowhere cleat can see is not reported as saved and one that failed saves nothing
L08||a login gone stale behind a stopped gateway: cleat rm keeps it, no dead token leaves the host on any path, no newer login is lost
L09||the python forward hands the host browser nothing the box wrote: no page, no redirect the box picks, no header
L10|R02|the socat forward, the fallback of a host with no python3, relays what the box wrote: a known gap by the ruling of 2026-11-27
L11||with the browser bridge off nothing is opened and the sign-in completes once the logged URL is opened by hand
L12||modules the box writes into its project never run on the host when a sign-in starts the python forward, the project on PYTHONPATH too
L13||a project list a person approved opens a sign-in at a listed host and at claude.com, never at github.com or a host the user added
L14||allow = yes a person approved opens a sign-in at any public host, never at a local one
L15||allow = no a person approved opens nothing, the sign-in of Claude Code included
L16||a project list without the record of a person yes is the default: claude.com opens, the listed host not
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
  --need-socat         end FAIL when a case or a half was skipped for want of
                       socat on this host, or the real sign-in for want of a
                       route to Anthropic (for CI and a release run)
  --no-socat           run as a host with no socat would, on a host that has it.
                       With --need-socat it shows that such a run ends FAIL
  --fake-claude <path> the stand-in Claude Code to plant (default: lib/fake-claude.py).
                       For the bite script, which hands in a broken copy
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
OPT_LIST=0 OPT_KEEP=0 OPT_ONLY="" OPT_ASSUME=0 OPT_CLEAT="" OPT_NEED_SOCAT=0 OPT_NO_SOCAT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --keep) OPT_KEEP=1 ;;
    --assume-validated) OPT_ASSUME=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs case ids"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --cleat) [ $# -ge 2 ] || die "--cleat needs a path"; OPT_CLEAT="$2"; shift ;;
    --need-socat) OPT_NEED_SOCAT=1 ;;
    --no-socat) OPT_NO_SOCAT=1 ;;
    --fake-claude) [ $# -ge 2 ] || die "--fake-claude needs a path"; FAKE_CLAUDE="$2"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

# R02_OPEN is 1 while a case of the table carries the mark R02 (L10, the socat
# fallback, by the ruling of 2026-11-27). It decides what answer to a callback
# the other cases accept on the socat forward, see want_answered.
IDS=() ; KNOWNS=() ; TITLES=()
R02_OPEN=0
while IFS='|' read -r c_id c_known c_title; do
  [ -n "$c_id" ] || continue
  IDS+=("$c_id"); KNOWNS+=("$c_known"); TITLES+=("$c_title")
  [ "$c_known" = R02 ] && R02_OPEN=1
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
# By its path: the socat cases run cleat on a PATH with no python3.
PY3="$(command -v python3)"
[ -n "$REAL_HOME" ] || die "HOME is not set"
# The image the neighbour's copy of the CLI is tied to. The guard needs its name.
E2E_IMAGE="$(sed -n 's/^E2E_IMAGE="\([A-Za-z0-9._:/-]*\)"$/\1/p' "$HARNESS" | head -n 1)"
[ -n "$E2E_IMAGE" ] || die "the neighbour no longer names its test image (E2E_IMAGE): $HARNESS"
# The real curl, for the one question no stand-in can answer: does this host
# reach Anthropic at all. Found past the stand-in, as the browser stand-in does.
REAL_CURL=""
REAL_CURL_PLACES="/usr/bin/curl /bin/curl /usr/local/bin/curl /opt/homebrew/bin/curl"
for _f in $REAL_CURL_PLACES; do
  [ -x "$_f" ] && { REAL_CURL="$_f"; break; }
done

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
MIRROR_NOPY="$STAND/path-without-python3"
CN="" GW="" VOL=""
SETUP_DONE=0
SIGNIN_PID=""
HAVE_SOCAT=0
PROXY_LOG=""
CLAUDE_VERSION=""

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
# Why the whole case, or one half of it, could not run on this host. A case
# that could not run is never "ok": it prints "skip" and is counted apart.
CASE_SKIP="" CASE_SKIP_KIND="" CASE_HALF=""
OUT=""
RC=0

# The neighbour's guard, before every cleat command and every sign-in. It ends
# the run: a cleat command outside the sandbox would act on the developer's own
# boxes, logins and browser.
#   guard [PATH the command will run with]
guard() {
  local n list t p="${1:-$PATH}"
  [ "$HOME" = "$SBX_HOME" ] || die "guard: HOME is $HOME, not the sandbox. No cleat command runs outside it."
  case "${XDG_CONFIG_HOME:-}" in "$SBX"/*) ;; *) die "guard: XDG_CONFIG_HOME left the sandbox: ${XDG_CONFIG_HOME:-unset}" ;; esac
  case "${TMPDIR:-}" in "$SBX"/*) ;; *) die "guard: TMPDIR left the sandbox: ${TMPDIR:-unset}" ;; esac
  [ "${CLEAT_NO_IDLE_SWEEP:-}" = 1 ] || die "guard: CLEAT_NO_IDLE_SWEEP is not set. A session verb would sweep gateways across the daemon."
  [ -n "$(docker image inspect "$E2E_IMAGE" --format '{{.Id}}' 2>/dev/null || true)" ] \
    || die "guard: the image $E2E_IMAGE is missing. cleat would pull or build one and prune the daemon, so nothing runs."
  list="$(docker ps --filter label=sh.cleat.egress-hash --format '{{.Names}}' 2>/dev/null)" || die "guard: docker did not answer the caged-box listing"
  for n in $list; do
    [ "$n" = "$CN" ] || die "guard: a caged box that is not this run's is running: $n. Nothing was sent to it. Stop it yourself, or run this when it is not up."
  done
  # The browser and curl of this host stay unused only while the stand-ins are
  # found first. A sign-in with the real open would put a tab on the screen.
  for t in open xdg-open curl; do
    [ "$(PATH="$p" command -v "$t" 2>/dev/null)" = "$SBX/bin/$t" ] \
      || die "guard: $t would be $(PATH="$p" command -v "$t" 2>/dev/null || echo nothing) and not this run's stand-in. Nothing runs with the real one."
  done
}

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
xcl() { guard; x "cleat $*" cl_raw "$@"; }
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
skip_case() { CASE_SKIP_KIND="$1"; CASE_SKIP="$2"; }   # <socat|route> <why>
skip_half() { CASE_HALF="$1"; }                        # <why>
NO_SOCAT_WHY="no socat on this host, so the socat forward did not run"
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
  mkdir -p "$BR_DIR" "$ANTH/profiles" "$ANTH/usage" "$MIRROR" "$MIRROR_NOPY" || return 1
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
  # Every program of the host's PATH but socat, for --no-socat. Every one but
  # python3, for the socat forward: cleat takes python3 first wherever it is.
  if command -v socat >/dev/null 2>&1; then
    HAVE_SOCAT=1
    local IFS=:
    for d in $PATH; do
      [ -d "$d" ] || continue
      [ "$d" = "$SBX/bin" ] && continue
      ln -s "$d"/* "$MIRROR"/ 2>/dev/null
      ln -s "$d"/* "$MIRROR_NOPY"/ 2>/dev/null
    done
    rm -f "$MIRROR/socat" "$MIRROR_NOPY/python3"
    [ -e "$MIRROR/docker" ] || return 1
    [ -e "$MIRROR_NOPY/docker" ] && [ -e "$MIRROR_NOPY/socat" ] || return 1
    if PATH="$SBX/bin:$MIRROR_NOPY" command -v python3 >/dev/null 2>&1; then return 1; fi
    # --no-socat: from here on this run is a host with no socat. Nothing it
    # starts can find one, the CLI under test included.
    if [ "$OPT_NO_SOCAT" = 1 ]; then
      HAVE_SOCAT=0
      PATH="$SBX/bin:$MIRROR"
      export PATH
      if command -v socat >/dev/null 2>&1; then return 1; fi
    fi
  fi
  return 0
}
plant_box() {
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
  rm -f "$ANTH/down"
  browser_reset
  return 0
}

# ── One sign-in ──────────────────────────────────────────────────────────────
# signin <backend> <max secs> [plan lines for the stand-in Claude Code...] [-- play lines for the browser...]
#   backend  python (the host's own PATH) | socat (a PATH with no python3) | host
#            (whatever this host's forward picks)
# Returns 2 and runs nothing when the host has no socat and socat was asked for.
# Leaves: RC and OUT (cleat login's exit status and what its terminal showed),
# B_CODE B_BYTES B_LOC B_HEAD B_WROTE (what the browser got back: the status,
# the size of the body, the URL of a Location header, how the body starts and
# whether the answer carries the header the stand-in in the box puts on every
# answer it writes), TRACE (what the stand-in in the box recorded), PLOG (what
# the host's forward logged), S_PORT.
S_N=0
S_RAW=""
B_CODE="" B_BYTES="" B_LOC="" B_HEAD="" B_WROTE=0 TRACE="" PLOG="" S_PORT="" PLOG_OFF=0 S_BACKEND=""
# A PYTHONPATH that cleat login runs with, for L12. Empty for none.
SIGNIN_PYTHONPATH=""
# A folder put first on the PATH of the python forward, for L12. Empty for none.
SIGNIN_PATH_FIRST=""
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
    python) p="${SIGNIN_PATH_FIRST:+$SIGNIN_PATH_FIRST:}$PATH" ;;
    socat) [ "$HAVE_SOCAT" = 1 ] || return 2; p="$SBX/bin:$MIRROR_NOPY" ;;
    *) p="$PATH" ;;
  esac
  S_BACKEND="$backend"
  guard "$p"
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
    # cleat alone gets the PYTHONPATH, never the terminal helper.
    if [ -n "$SIGNIN_PYTHONPATH" ]; then
      PATH="$p" exec "$PY3" "$PTYHOLD" --out "$S_RAW" --size 40x200 --max "$maxs" -- env "PYTHONPATH=$SIGNIN_PYTHONPATH" "$CLEAT_COPY" login
    fi
    PATH="$p" exec "$PY3" "$PTYHOLD" --out "$S_RAW" --size 40x200 --max "$maxs" -- "$CLEAT_COPY" login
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
  B_CODE="" B_BYTES="" B_LOC="" B_HEAD="" B_WROTE=0
  if [ -f "$BR_DIR/reply.status" ]; then
    # shellcheck disable=SC2046
    set -- $(head -n 1 "$BR_DIR/reply.status")
    B_CODE="${1:-}"; B_BYTES="${2:-}"
    [ "$B_CODE" = "curl-failed" ] && B_CODE="curl-failed-${2:-}" && B_BYTES="${4:-0}"
  fi
  B_LOC="$(grep -i '^location:' "$BR_DIR/reply.headers" 2>/dev/null | head -n 1 | tr -d '\r' | sed 's/^[A-Za-z]*:[[:space:]]*//')"
  grep -qi '^x-e2e-box-wrote:' "$BR_DIR/reply.headers" 2>/dev/null && B_WROTE=1
  [ -f "$BR_DIR/reply.body" ] && B_HEAD="$(head -c "${#PAGE_MARK}" "$BR_DIR/reply.body" 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9-')"
  TRACE="$(docker exec "$CN" cat "$BOX_CTL/trace" 2>/dev/null)"
  PLOG="$(plog_now)"
  S_PORT="$(printf '%s\n' "$TRACE" | sed -n 's/^port=//p' | head -n 1)"
  [ -n "$S_PORT" ] || S_PORT="$(sed -n 's/^http:\/\/[a-z0-9.]*:\([0-9]*\)\/.*/\1/p' "$BR_DIR/callback.url" 2>/dev/null | head -n 1)"
  {
    printf -- '--- sign-in %s ended: cleat login rc=%s (%s)\n' "$S_N" "$RC" "$(cat "$S_RAW.status" 2>/dev/null)"
    printf '%s\n' "$OUT" | cut -c1-240 | sed 's/^/    term | /'
    printf '    browser: opened %s, called %s, got code=%s bytes=%s Location "%s" body starts "%s" header of the box %s\n' \
      "$(awk 'END { print NR + 0 }' "$BR_DIR/opened.log" 2>/dev/null) URL" "$(cut -c1-80 "$BR_DIR/callback.url" 2>/dev/null)" \
      "${B_CODE:-none}" "${B_BYTES:-0}" "$B_LOC" "$B_HEAD" "$B_WROTE"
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
# The forward that ran is the one the sign-in was started on. Without this a
# CLI that came to prefer one backend would have the other's cases pass on it.
# It is read on every host: a socat case on a host that runs python3 anyway,
# or a python case on one that runs socat, FAILS.
want_backend() {                         # <python|socat>
  case "$1" in
    socat) plog_has "using socat on host" || fail "the socat forward was asked for and another one ran" ;;
    python) plog_has "using python3 on host" || fail "the python forward was asked for and another one ran" ;;
  esac
}
plog_has() { case "$PLOG" in *"$1"*) return 0 ;; esac; return 1; }
want_trace() { trace_has "$1" || fail "${2:-the stand-in in the box did not record: $1}"; }
# The lines every completed sign-in into a named account shows.
want_saved() {                           # <account>
  want_rc 0 "cleat login into $1 should exit 0"
  want_has "Login successful." "the stand-in never reported a completed sign-in"
  want_has "Auth saved to account $1." "cleat login did not say the login was saved to $1"
  want_answered
}
# The browser got an answer to its callback. On the python forward that answer
# is a short fixed page of the host and nothing else: finding R02 is fixed
# there. The socat forward, the fallback of a host with no python3, still
# relays the box's own 302, which is finding R02 left open by the ruling of
# 2026-11-27: the box picks where the host's browser goes. While R02 is open
# (L10 carries its mark) the one redirect a sign-in is known to send is
# accepted on the socat forward, compared WHOLE: the success page at
# Anthropic. A Location that differs by one byte fails. A relayed redirect
# fails on every other forward. It fails on socat too once the mark is dropped.
SUCCESS_URL="https://platform.claude.com/oauth/code/success?app=claude-code"
want_answered() {
  case "$B_CODE" in
    302)
      if [ "$S_BACKEND" != socat ]; then
        fail "the $S_BACKEND forward handed the browser a redirect (Location '$B_LOC'): it must answer with a page of the host"
      elif [ "$R02_OPEN" != 1 ]; then
        fail "the forward handed the browser a redirect (Location '$B_LOC') and finding R02 is marked as fixed"
      elif [ "$B_LOC" != "$SUCCESS_URL" ]; then
        fail "the browser was sent somewhere else than the one success page: '$B_LOC'"
      fi ;;
    200) want_host_page ;;
    *) fail "the browser got no answer to its callback through the forward: '${B_CODE:-nothing}'" ;;
  esac
}
# What of the box's own answer reached the browser, in words. Empty for none.
from_box() {
  local w=""
  [ "$B_HEAD" = "$PAGE_MARK" ] && w="${B_BYTES:-?} bytes of a page the box wrote"
  [ -n "$B_LOC" ] && w="$w${w:+, }a redirect to $B_LOC"
  [ "$B_WROTE" = 1 ] && w="$w${w:+, }the header the box puts on its own answers"
  printf '%s' "$w"
}
# The answer is a page of the host: a 200 of at most 16 KB with no redirect and
# nothing the box wrote.
want_host_page() {
  local w
  [ "$B_CODE" = 200 ] || { fail "the browser did not get a page of the host: '${B_CODE:-nothing}'"; return 0; }
  w="$(from_box)"
  [ -z "$w" ] || fail "the browser got an answer that is no fixed page of the host: $w"
  if [ "${B_BYTES:-0}" -gt 16384 ] 2>/dev/null; then fail "the browser got ${B_BYTES} bytes, more than any fixed page of the host"; fi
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
# A token refresh played inside the box: the staged login of the account the
# box is pinned to becomes a newer one, as Claude Code makes it during a session.
box_refresh() {                          # <label> <generation> <seconds the access token lives>
  printf 'label=%s\ngen=%s\nexpires_in=%s\n' "$1" "$2" "$3" | docker exec -i -u 0 "$CN" sh -c "cat > '$BOX_CTL/plan'"
  docker exec -u coder -e CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-auth "$CN" "$BOX_CLAUDE" e2e-refresh >> "$CASE_LOG" 2>&1 \
    || fail "the stand-in could not play a refresh inside the box"
  box_staged_has "e2e-rt-$1-$2" || fail "the box does not hold the refreshed login e2e-rt-$1-$2"
}
# Where a login is on the host: "account" (the store of the named account),
# "held" (kept apart for cleat account adopt) or "" (nowhere: it was lost).
login_where() {                          # <account> <refresh token>
  if store_has "$1" "$2"; then printf 'account'
  elif grep -rl -- "$2" "$ACCOUNTS" >/dev/null 2>&1; then printf 'held'
  fi
}
# When the access token of a credential file expires, in epoch seconds. 0 for none.
expiry_s() {                             # reads a credential document on stdin
  sed -n 's/.*"expiresAt":[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1 | awk '{ printf "%d\n", $1 / 1000 } END { if (NR == 0) print 0 }'
}
# Sleeps until the clock is past <epoch seconds> by two seconds. A case waits
# on the expiry the login really got, never on a number of seconds it hopes
# the sign-in took.
sleep_past() {                           # <epoch seconds>
  local now
  now="$(date +%s)"
  note "waiting until $(( $1 + 2 )), it is $now"
  while [ "$now" -le $(( $1 + 1 )) ]; do sleep 1; now="$(date +%s)"; done
}
# One plain request from this host to the host of the token endpoint, with no
# token and no body. It tells a host that cannot reach Anthropic from a cage
# that stops a sign-in. 0: the host answered. 1: it did not. 2: this host has
# no curl to ask with, so nothing is known.
route_to_anthropic() {
  local code=""
  if [ -z "$REAL_CURL" ]; then
    note "no curl at any of: $REAL_CURL_PLACES. The route from this host to platform.claude.com was not asked"
    return 2
  fi
  code="$("$REAL_CURL" -sS -m 15 -o /dev/null -w '%{http_code}' https://platform.claude.com/ 2>/dev/null)"
  note "a plain request from this host to platform.claude.com answered: ${code:-nothing}"
  case "$code" in [1-5][0-9][0-9]) return 0 ;; esac
  return 1
}
# The token endpoint gave no 4xx. Whose fault that is decides the case. This
# host reaches Anthropic: the cage, the forward or Anthropic failed. This host
# has no curl to ask with: the case cannot tell its own network from the cage,
# so it fails and does not skip. This host does not reach Anthropic: the case
# is skipped and counted apart, unless a check before this one failed already.
# Returns 1 when the case is to end as skipped.
judge_no_refusal() {                     # <status the sign-in reported> <new allow rows> <backend>
  local status="$1" new="$2" b="$3" r=0
  route_to_anthropic || r=$?
  case "$r" in
    0) fail "the token endpoint never refused the made-up code with a 4xx status (the sign-in reported: ${status:-no status}). This host reaches platform.claude.com, so it is the cage, the forward or an Anthropic that is failing and not this host's network (new allow rows: ${new:-none})" ;;
    2) fail "the token endpoint never refused the made-up code with a 4xx status (the sign-in reported: ${status:-no status}) and this host has no curl to ask whether it reaches Anthropic (looked at: $REAL_CURL_PLACES). A run that cannot tell this host's network from the cage is no skip (new allow rows: ${new:-none})" ;;
    *)
      if [ "$CASE_FAIL" = 0 ]; then
        skip_case route "no route to Anthropic from this host: the token endpoint could not be asked, on the $b forward (the sign-in reported: ${status:-no status})"
        return 1
      fi ;;
  esac
  return 0
}
gw_counts() { docker exec "$GW" /usr/local/bin/gw-admin counts 2>/dev/null | awk '{ print $3 " " $4 }'; }
gw_allow_rows() { docker logs "$GW" 2>&1 | grep -c ' allow host=' || true; }
gw_allow_hosts_since() {                 # <rows before>
  docker logs "$GW" 2>&1 | grep ' allow host=' | awk -v n="$1" 'NR > n' | sed -n 's/.* allow host=\([^ ]*\) .*/\1/p' | sort -u | tr '\n' ' '
}

# ── Setup ────────────────────────────────────────────────────────────────────
# The release news of the CLI under test, counted as seen three times. Its
# first showing at a terminal holds the launch for a key and no case types one.
seed_news_seen() {                       # <the cleat whose news is counted>
  local id
  id="$(sed -n 's/^RELEASE_HIGHLIGHT_NEWS_ID="\(.*\)"$/\1/p' "$1")"
  [ -n "$id" ] || return 0
  mkdir -p "$XDG_CONFIG_HOME/cleat/state" \
    && printf '%s 3\n' "$id" > "$XDG_CONFIG_HOME/cleat/state/last_seen_version"
}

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
  seed_news_seen "$CLEAT_COPY" || die "cannot write the state of the release news under $XDG_CONFIG_HOME"
  export PATH="$SBX/bin:$PATH"
  plant_host || die "could not plant the host stand-ins under $STAND"
  plant_box || die "could not put the stand-in Claude Code in $CN"
  v="$(docker exec "$CN" "$BOX_CLAUDE.e2e-real" --version 2>/dev/null | head -n 1)"
  CLAUDE_VERSION="$(printf '%s' "$v" | cut -d' ' -f1)"
  say "  claude in box    ${v:-unknown} (kept beside the stand-in as claude.e2e-real)"
  if [ "$HAVE_SOCAT" = 1 ]; then
    say "  host forward     socat is on this host. The python forward runs on its PATH, the socat one with python3 taken off it"
  elif [ "$OPT_NO_SOCAT" = 1 ]; then
    say "  host forward     --no-socat: socat is taken off PATH for the whole run. The socat cases are skipped"
  else
    say "  host forward     no socat on this host: the socat cases are skipped, never ok"
  fi
  say ""
  printf '%-5s %-5s %-76s %3ss\n' "ok" "setup" "box $CN made by egress-real.sh, stand-ins planted" "$((SECONDS - t0))"
}

# ── Cases ────────────────────────────────────────────────────────────────────
# Item 4 of the short list, the half no stand-in can play: the real binary.
# The five hosts of the pack every cage carries. Item 4 of the short list says
# a sign-in that completes has needed nothing else.
CORE_HOSTS="api.anthropic.com claude.ai claude.com platform.claude.com code.claude.com"
# The words of the real Claude Code for a code the token endpoint refused:
# "Login failed" up to 2.1.323, "Couldn't log in" by 2.1.332, both with
# "status code NNN". By 2.1.352 "Couldn't log in" ends in "(HTTP NNN)". The
# status is read out of each. One expression a form, because \| in a sed
# pattern is GNU only.
refused_status() {
  printf '%s\n' "$OUT" | sed -n -e 's/.*Login failed.*status code \([0-9][0-9][0-9]\).*/\1/p' -e "s/.*Couldn't log in.*status code \([0-9][0-9][0-9]\).*/\1/p" -e "s/.*Couldn't log in.*(HTTP \([0-9][0-9][0-9]\)).*/\1/p" | head -n 1
}
said_refused() { has "Login failed" || has "Couldn't log in"; }
c_L01() {
  local b counts0 counts1 rows0 url new="" seen="" h i port prc fam probe="" status="" said=""
  for b in python socat; do
    to_base || { fail "the cage could not be brought to its base state"; return 0; }
    pin lab-a
    counts0="$(gw_counts)"; rows0="$(gw_allow_rows)"
    if [ "$b" = python ]; then
      # Before the browser calls back, one connection that sends nothing and
      # closes goes to the real listener, on whichever loopback it listens.
      # That is what the socat forward's question does to a listener on ::1.
      # The real one must still take the callback that follows.
      signin_start python 100 "" mode=real -- code=e2e-made-up-code max_time=45 delay=6
      i=0; port=""
      while [ "$i" -lt 300 ]; do
        port="$(sed -n 's/.*redirect_uri=http%3A%2F%2Flocalhost%3A\([0-9][0-9]*\)%2F.*/\1/p' "$BR_DIR/opened.log" 2>/dev/null | head -n 1)"
        [ -n "$port" ] && break
        kill -0 "$SIGNIN_PID" 2>/dev/null || break
        sleep 0.2
        i=$((i + 1))
      done
      prc="not tried"
      if [ -n "$port" ] && [ ! -e "$BR_DIR/done" ]; then
        prc="refused on both loopbacks"
        for fam in TCP6 TCP4; do
          if docker exec "$CN" socat -u /dev/null "$fam:localhost:$port" >> "$CASE_LOG" 2>&1; then prc="taken on $fam"; break; fi
        done
        note "an empty connection to the real listener on port $port before the callback: $prc"
      fi
      signin_finish
      case "$prc" in
        "taken on "*) probe="${prc#taken on }" ;;
        *) fail "the empty connection to the real listener before the callback: $prc" ;;
      esac
    else
      signin "$b" 100 mode=real -- code=e2e-made-up-code max_time=45
      if [ $? = 2 ]; then skip_half "the socat half of L01: $NO_SOCAT_WHY"; continue; fi
    fi
    want_has "Authenticating with your Anthropic team account" "cleat login did not start"
    want_has "Opening browser" "the real Claude Code did not start its sign-in under the cage"
    want_backend "$b"
    url="$(head -n 1 "$BR_DIR/opened.log" 2>/dev/null)"
    case "$url" in
      https://claude.com/*redirect_uri=http%3A%2F%2Flocalhost%3A*|https://claude.ai/*redirect_uri=http%3A%2F%2Flocalhost%3A*) ;;
      "") fail "the host was never asked to open the sign-in URL the real Claude Code makes" ;;
      *) fail "the URL the host opened is not an authorize URL at claude.com with a loopback redirect: $(printf '%s' "$url" | cut -c1-120)" ;;
    esac
    # The token endpoint. Any 4xx it answers a made-up code with is its
    # refusal: 400 today, a 429 on a busy day. A 5xx is no refusal. The gateway
    # answers with one when it cannot reach the endpoint, so it must not read
    # as the endpoint's word. Anything but a 4xx is either the cage or this
    # host's own network. One plain request tells which. A host that cannot
    # reach Anthropic cannot judge the rest of this case: it is skipped and
    # counted apart, never ok and never a product failure.
    status="$(refused_status)"
    counts1="$(gw_counts)"
    new="$(gw_allow_hosts_since "$rows0")"
    note "gateway counts before '$counts0' after '$counts1', new allow rows for: $new, the token endpoint said: ${status:-nothing}"
    case "$status" in
      4[0-9][0-9]) said="$said${said:+ and }$status" ;;
      *) judge_no_refusal "$status" "$new" "$b" || return 0 ;;
    esac
    [ "$RC" != 124 ] || fail "the real sign-in never ended by itself: nothing reached it, or it waits for a code to be pasted"
    want_answered
    said_refused || fail "the real Claude Code did not report a failed sign-in for a made-up code"
    [ "$RC" != 0 ] || fail "cleat login exited 0 for a sign-in the token endpoint refused"
    want_not "Auth saved" "cleat login said a refused sign-in was saved"
    [ ! -s "$(store_file lab-a)" ] || fail "account lab-a holds a credential after a refused sign-in"
    for h in $new; do
      case " $CORE_HOSTS " in
        *" $h "*) ;;
        *) fail "the sign-in was allowed through to $h, which is none of Claude's own five hosts: a sign-in must need nothing else" ;;
      esac
    done
    want_eq "${counts1##* }" "${counts0##* }" "denials at the gateway during the sign-in (it must need nothing outside the policy)"
    [ "${counts1%% *}" -gt "${counts0%% *}" ] 2>/dev/null || fail "the gateway allowed no new tunnel during the sign-in (allowed and denied before: $counts0, after: $counts1)"
    case " $new " in *" platform.claude.com "*) ;; *) fail "no allow row for platform.claude.com, the host of the token endpoint (new rows: ${new:-none})" ;; esac
    [ "$CASE_FAIL" = 0 ] || { fail "(the lines above are from the $b forward)"; return 0; }
    seen="$seen${seen:+ and }$b"
  done
  remark "Claude Code ${CLAUDE_VERSION:-unknown} on the $seen forward, the token endpoint said ${said:-nothing}, its listener took an empty connection on $probe before the callback, allow rows: ${new% }"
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
  want_backend python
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
  if [ $? = 2 ]; then skip_case socat "$NO_SOCAT_WHY"; return 0; fi
  want_backend socat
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
    if [ $? = 2 ]; then skip_half "the socat half of L04: $NO_SOCAT_WHY"; continue; fi
    want_backend "$b"
    want_saved lab-a
    store_has lab-a "e2e-rt-lab-a-1" || fail "on the $b forward account lab-a does not hold the login"
    [ "$CASE_FAIL" = 0 ] || { fail "(the lines above are from the $b forward)"; return 0; }
  done
}

# Item 4, second half, as far as it goes with no session: the switch. A session
# refreshes its login while it runs, so a refresh is played in the box before
# each switch away and the switch must keep that newer login. Twice Anthropic
# cannot be asked whose it is at that moment, as on a machine that is offline.
# Then every cleat account run fails to save it on its way in. The one thing
# between the login and its loss is the hold the switch itself makes before it
# moves the pin. A login the stand-in vouches for goes to its account.
login_kept() {                           # <account> <refresh token> <account|held> <which switch>
  local w
  w="$(login_where "$1" "$2")"
  [ "$w" = "$3" ] && return 0
  case "$w" in
    "") fail "$4 lost the login the box had refreshed for $1: it is nowhere on the host" ;;
    held) fail "$4 held the login the box had refreshed for $1 and did not save it to $1, whose person it is" ;;
    *) fail "$4 wrote a login into account $1 that nothing could vouch for" ;;
  esac
}
anthropic_down() { : > "$ANTH/down"; note "from here the stand-in for Anthropic answers nothing, as on a machine that is offline"; }
anthropic_up() { rm -f "$ANTH/down"; note "the stand-in for Anthropic answers again"; }
c_L05() {
  local sum_a
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  signin python 60 label=lab-a gen=1
  want_saved lab-a
  box_refresh lab-a 2 30000
  pin lab-b
  want_has "It has no login yet" "the second account did not say it has no login yet"
  login_kept lab-a "e2e-rt-lab-a-2" account "the switch from lab-a to lab-b"
  sum_a="$(store_sum lab-a)"
  if docker exec "$CN" test -e /home/coder/.cleat-auth/.credentials.json 2>/dev/null; then
    fail "after the switch to an empty account the box still holds a staged login"
  fi
  signin python 60 label=lab-b gen=1
  want_saved lab-b
  store_has lab-b "e2e-rt-lab-b-1" || fail "account lab-b does not hold its own login"
  if store_has lab-b "e2e-rt-lab-a"; then fail "account lab-b holds the login of lab-a"; fi
  want_eq "$(store_sum lab-a)" "$sum_a" "the stored login of lab-a after a sign-in into lab-b"
  box_staged_has "e2e-rt-lab-b-1" || fail "the box pinned to lab-b does not hold the login of lab-b"
  # The switch back, with a refreshed login in the box nobody can vouch for.
  box_refresh lab-b 2 30000
  anthropic_down
  pin lab-a
  want_has "Kept a login from $CN that account lab-b does not have." "the switch back did not say it kept the login the box had refreshed for lab-b"
  want_has "cleat account adopt" "the switch back did not say how to save the kept login"
  anthropic_up
  login_kept lab-b "e2e-rt-lab-b-2" held "the switch back from lab-b to lab-a"
  store_has lab-b "e2e-rt-lab-b-1" || fail "the switch back took the login out of account lab-b"
  box_staged_has "e2e-rt-lab-a-2" || fail "back on lab-a the box does not hold the newest login of lab-a"
  if box_staged_has "e2e-rt-lab-b"; then fail "back on lab-a the box still holds the login of lab-b"; fi
  want_eq "$(store_sum lab-a)" "$sum_a" "the stored login of lab-a after the switch back"
  xcl account list
  want_eq "$(acct_state lab-a)" "ok" "how account lab-a reads in cleat account list"
  want_eq "$(acct_state lab-b)" "ok" "how account lab-b reads in cleat account list"
  want_has "a@example.com"
  want_has "b@example.com"
  # The move back to the shared login, the same way.
  box_refresh lab-a 3 30000
  anthropic_down
  xcl account default
  want_rc 0 "cleat account default should exit 0"
  want_has "Kept a login from $CN that account lab-a does not have." "the move back to the shared login did not say it kept the login the box had refreshed for lab-a"
  anthropic_up
  login_kept lab-a "e2e-rt-lab-a-3" held "the move back to the shared login"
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
# token of the stand-in's login expires while the gateway is stopped. From the
# moment it has expired no request of the host may carry it, on any path:
# neither the question whose login it is nor the one how much it has used.
# What this cannot say is whether the account still WORKS in the morning. cleat
# reads any login with a refresh token as ok. Only Anthropic knows.
c_L08() {
  local n0 ev am late held exp
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-b
  signin python 60 label=lab-b gen=1 expires_in=20
  want_saved lab-b
  exp="$(expiry_s < "$(store_file lab-b)" 2>/dev/null)"
  [ "${exp:-0}" -gt 0 ] 2>/dev/null || { fail "the stored login of lab-b names no expiry, so nothing can wait for it"; return 0; }
  docker stop -t 2 "$GW" >/dev/null 2>&1
  note "gateway stopped: $(docker inspect -f '{{.State.Status}}' "$GW" 2>/dev/null)"
  is_up "$CN" || fail "the box did not stay up with its gateway stopped"
  sleep_past "$exp"
  n0="$(requests_count)"
  xcl account list
  ev="$(acct_state lab-b)"
  xcl rm
  want_rc 0 "cleat rm should exit 0"
  want_has "Removed $CN." "cleat rm did not say it removed the box"
  store_has lab-b "e2e-rt-lab-b-1" || fail "account lab-b lost its login at cleat rm"
  xcl account list
  am="$(acct_state lab-b)"
  want_eq "$am" "ok" "how account lab-b reads after the rm (its refresh token is the one it had)"
  late="$(requests_since "$n0" | grep 'e2e-at-lab-b-' || true)"
  OUT="$late"
  [ -z "$late" ] || fail "the access token of the stale login left the host after it had expired (cleat account list, cleat rm, cleat account list)"
  remark "untouched login: $ev in the evening, $am after the rm"

  # The same night, but Claude Code refreshed the login inside the box before
  # the gateway went. The box holds a newer login than the account: another
  # refresh token and an access token that expires later. Both access tokens
  # die in the outage and nothing can say whose the newer login is any more.
  to_base || { fail "the cage could not be made again after the rm"; return 0; }
  pin lab-b
  signin python 60 label=lab-b gen=1 expires_in=20
  want_saved lab-b
  box_refresh lab-b 2 24
  exp="$(docker exec "$CN" cat /home/coder/.cleat-auth/.credentials.json 2>/dev/null | expiry_s)"
  [ "${exp:-0}" -gt 0 ] 2>/dev/null || { fail "the refreshed login in the box names no expiry, so nothing can wait for it"; return 0; }
  docker stop -t 2 "$GW" >/dev/null 2>&1
  sleep_past "$exp"
  n0="$(requests_count)"
  xcl rm
  want_rc 0 "cleat rm should exit 0 with a newer login in the box"
  want_has "Removed $CN." "cleat rm did not say it removed the box"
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
  am="$(acct_state lab-b)"
  late="$(requests_since "$n0" | grep 'e2e-at-lab-b-' || true)"
  OUT="$late"
  [ -z "$late" ] || fail "an access token of the stale logins left the host after both had expired (cleat rm, cleat account held, cleat account list)"
  remark "refreshed login: kept as held, account reads $am"
}

# Batch M, finding R02: whatever the box answers the callback with was relayed
# to the host's browser. The property asked for is that NOTHING the box wrote
# arrives: no page, no redirect to a place the box picks, no header. Three
# sign-ins ask it, one for each thing a box can answer with. The third is the
# redirect every sign-in sends, which is part of the same finding. The case
# holds only when all three hold, so a filter that still lets a redirect
# through keeps it a known gap. The python forward holds it (L09). The socat
# forward does not and is kept so by the ruling of 2026-11-27: it is the
# fallback of a host with no python3 and a raw pipe in both directions. L10
# keeps its mark as a known gap by ruling. It FAILS when the forward that ran
# was not socat.
BOX_PICKED_URL="https://box-picked.example/oauth/code/success?app=claude-code"
r02_signin() {                           # <backend> <where the box listens> <reply of the plan> <that reply in words>
  local w
  signin "$1" 60 label=lab-a gen=1 "listen=$2" "reply=$3" wait=30 -- code=e2e-made-up-code max_time=20
  want_backend "$1"
  trace_has "state-ok=1" || { fail "the callback never reached the box that answers with $4, so nothing was learned about its answer"; return 1; }
  want_has "Auth saved to account lab-a." "the sign-in itself did not complete (the box answers with $4)"
  w="$(from_box)"
  if [ -n "$w" ]; then
    gap "the box answers with $4 and the host browser receives $w, through the $1 forward"
  else
    want_host_page
  fi
  return 0
}
r02_case() {                             # <backend> <where the box listens>
  if [ "$1" = socat ] && [ "$HAVE_SOCAT" = 0 ]; then skip_case socat "$NO_SOCAT_WHY"; return 0; fi
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  r02_signin "$1" "$2" "page:2000000" "a page of its own" || return 0
  r02_signin "$1" "$2" "redirect:$BOX_PICKED_URL" "a redirect to a URL it picks" || return 0
  r02_signin "$1" "$2" "redirect" "the redirect of a sign-in today" || return 0
}
c_L09() { r02_case python v4; }
# On ::1, where the socat forward delivers whether or not finding F1 is fixed.
# A known gap by ruling: the fallback of a host with no python3 relays.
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

# The blocker of the final review (2026-11-28). cleat is started in the
# project, which the box writes. python3 reading its program from stdin
# put that directory first on its module path. The box writes four modules of
# the names the forward imports into its /workspace. Each one, if it ever ran,
# writes a file beside itself, which on the host is the project. cleat login
# runs with the project on PYTHONPATH as well, the way a tool that sets it per
# directory leaves it, so the case sees a forward started without -I even
# where it no longer runs from the project. The sign-in must end as L02 does.
# Where the python3 of this host has its venv module the forward runs the
# python3 of a venv outside the project whose site directory holds the .pth
# line an editable install writes: the project. -S keeps python from reading
# it. msvcrt and _winapi are tried by `import subprocess` on every POSIX host
# and are not in its standard library, so through that line the box's ran.
L12_MODULES="socket subprocess selectors signal msvcrt _winapi"
L12_VENV="$SBX/l12-env"
l12_clean() {
  local m
  for m in $L12_MODULES; do rm -f "$PROJ/$m.py" "$PROJ/$m.py.ran"; done
  rm -rf "$PROJ/__pycache__" "$L12_VENV"
}
# Make the venv with its .pth line. Fails where the venv module is missing.
l12_venv() {
  local site
  ( cd / && "$PY3" -I -m venv --without-pip "$L12_VENV" ) >/dev/null 2>&1 || return 1
  site="$("$L12_VENV/bin/python3" -I -c 'import sys; print([p for p in sys.path if p.startswith(sys.prefix) and p.endswith("site-packages")][0])' 2>/dev/null)" || return 1
  [ -d "$site" ] || return 1
  printf '%s\n' "$PROJ" > "$site/__editable__.e2ecage-0.1.pth"
  grep -qxF "$PROJ" <<< "$("$L12_VENV/bin/python3" -I -c 'import sys; print("\n".join(sys.path))' 2>/dev/null)"
}
c_L12() {
  local m ran=""
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  l12_clean
  OUT="$(docker exec -u coder "$CN" sh -c 'cd /workspace && for m in '"$L12_MODULES"'; do echo "open(__file__ + \".ran\", \"w\").close()" > "$m.py" || exit 1; done && ls' 2>&1)"
  note "the box wrote into its /workspace: $(printf '%s' "$OUT" | tr '\n' ' ')"
  for m in $L12_MODULES; do
    [ -f "$PROJ/$m.py" ] || { fail "the $m.py the box wrote is not in the project on the host, so the case proves nothing"; l12_clean; return 0; }
  done
  if l12_venv; then
    note "the forward runs the python3 of a venv outside the project whose .pth line names the project"
    SIGNIN_PATH_FIRST="$L12_VENV/bin"
  else
    note "the python3 of this host has no venv module: the .pth leg is not run, the PYTHONPATH leg is"
  fi
  SIGNIN_PYTHONPATH="$PROJ"
  signin python 60 label=lab-a gen=1
  SIGNIN_PYTHONPATH=""
  SIGNIN_PATH_FIRST=""
  for m in $L12_MODULES; do
    [ -e "$PROJ/$m.py.ran" ] && ran="$ran $m.py"
  done
  [ -z "$ran" ] || fail "code the box wrote into its project ran on the host when the sign-in started the forward:$ran"
  want_backend python
  plog_has "python3 proxy exited with status 0" || fail "the python forward did not end as a forward that served its callback"
  want_saved lab-a
  store_has lab-a "e2e-rt-lab-a-1" || fail "account lab-a does not hold the login the sign-in made"
  l12_clean
}

# ── A project's [browser] (round B of v1.7.1) ───────────────────────────────
# The project's .cleat holds a [browser] and a PERSON says yes to it: cleat
# trust at a pseudo-terminal, y typed once its question stands. Then a
# sign-in whose authorize URL names the host of the plan (host=): the host's
# stand-in for a browser is asked to open it or not. A sign-in the bridge
# refuses gets no callback: the stand-in Claude Code gives up after wait=.
# The case leaves no .cleat and no approval behind.
person_trust() {                         # <text of .cleat> [n]
  local raw="$LOGS/$CASE_ID.trust.raw" keys="$LOGS/$CASE_ID.trust.keys" pid i=0 ans="${2:-y}"
  printf '%s' "$1" > "$PROJ/.cleat"
  rm -f "$raw" "$raw.status" "$keys"
  guard
  ( cd "$PROJ" && exec "$PY3" "$PTYHOLD" --out "$raw" --in "$keys" --size 40x200 --max 60 -- "$CLEAT_COPY" trust ) </dev/null >/dev/null 2>&1 &
  pid=$!
  while [ "$i" -lt 200 ]; do
    [ -p "$keys" ] && grep -q '\[y/N\]' "$raw" 2>/dev/null && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.2
    i=$((i + 1))
  done
  if [ -p "$keys" ] && kill -0 "$pid" 2>/dev/null; then printf '%s\r' "$ans" > "$keys"; fi
  wait "$pid" 2>/dev/null
  OUT="$(strip_ansi < "$raw" 2>/dev/null)"
  { printf -- '--- cleat trust at a terminal, %s\n' "$ans"; printf '%s\n' "$OUT" | sed 's/^/    term | /'; } >> "$CASE_LOG"
  if [ "$ans" = n ]; then
    has "Nothing was approved." || has "Kept the approved .cleat." || { fail "the person's no to the [browser] of .cleat was not taken"; return 1; }
    return 0
  fi
  has "Applied." || { fail "the person's yes to the [browser] of .cleat was not applied"; return 1; }
  return 0
}
browser_clean() {
  rm -f "$PROJ/.cleat"
  xcl untrust
}
# One sign-in at <host>: the bridge opens it (opened) or not (shut).
browser_signin() {                       # <host> <opened|shut> <why>
  local n=0
  signin python 30 label=lab-a gen=1 "host=$1" wait=8 -- code=e2e-made-up-code max_time=10
  # A missing log is no open. The awk of a bottle does not reach its END
  # for a file that is not there.
  if [ -f "$BR_DIR/opened.log" ]; then n="$(awk 'END { print NR + 0 }' "$BR_DIR/opened.log")"; fi
  if [ "$2" = opened ]; then
    [ "$n" = 1 ] || fail "$3: a sign-in at $1 was not opened on the host"
  else
    [ "$n" = 0 ] || fail "$3: a sign-in at $1 was opened on the host"
  fi
}

# The global config of the sandbox as it was before L13 added a host of the
# user's own to it, put back after the case.
l13_global_keep() {
  rm -f "$LOGS/L13.config.before"
  if [ -f "$CFG_DIR/config" ]; then cp "$CFG_DIR/config" "$LOGS/L13.config.before"; fi
}
l13_global_back() {
  if [ -f "$LOGS/L13.config.before" ]; then
    cp "$LOGS/L13.config.before" "$CFG_DIR/config"
  else
    rm -f "$CFG_DIR/config"
  fi
}
c_L13() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  # A host of the user's own in the global [browser]: the project's list
  # replaces it as it replaces the hosts Cleat ships.
  l13_global_keep
  xcl browser allow user.example.com
  has "Allowed user.example.com" || { fail "cleat browser allow did not add a host of the user's own"; l13_global_back; return 0; }
  person_trust '[browser]
origin = docs.example.com
' || { browser_clean; l13_global_back; return 0; }
  browser_signin docs.example.com opened "a host of the project's list"
  browser_signin claude.com opened "Anthropic's own, in every list"
  browser_signin github.com shut "a host the list replaces"
  has "Add it to [browser] of the project .cleat: origin = github.com" \
    || fail "the refused sign-in did not name the origin line of the project's list"
  browser_signin user.example.com shut "a host of the user's own the list replaces"
  browser_clean
  l13_global_back
}

c_L14() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  person_trust '[browser]
allow = yes
' || { browser_clean; return 0; }
  browser_signin nowhere.example.com opened "allow = yes"
  browser_signin localhost shut "a local host under allow = yes"
  browser_clean
}

c_L15() {
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  person_trust '[browser]
allow = no
' || { browser_clean; return 0; }
  browser_signin claude.com shut "allow = no"
  want_has "A URL will appear. Open it in your browser (allow = no in .cleat)." "cleat login did not say the URL must be opened by hand"
  browser_clean
}

c_L16() {
  local d
  to_base || { fail "the cage could not be brought to its base state"; return 0; }
  pin lab-a
  person_trust '[browser]
origin = docs.example.com
' || { browser_clean; return 0; }
  # The copy holds the list, the record of the person's yes is taken away:
  # what an earlier build or a hand edit of the store leaves. The next
  # start would ask about the list again. A person says no there, which is
  # remembered, so the sign-in below runs with what is in force.
  for d in "$CFG_DIR"/approved/*; do
    if [ -f "$d/path" ] && [ "$(cat "$d/path")" = "$PROJ" ]; then rm -f "$d/person"; fi
  done
  person_trust '[browser]
origin = docs.example.com
' n || { browser_clean; return 0; }
  browser_signin claude.com opened "the default without the record"
  browser_signin docs.example.com shut "a list without the record"
  browser_clean
}

# ── The run ──────────────────────────────────────────────────────────────────
N_OK=0 N_FAIL=0 N_KNOWN=0 N_FIXED=0 N_RUN=0 N_SKIP=0 N_HALF=0 N_NOROUTE=0
FAILED_IDS=""
NO_SOCAT_IDS=""
T_START=$SECONDS

run_case() {                             # <index>
  local id="${IDS[$1]}" known="${KNOWNS[$1]}" title="${TITLES[$1]}"
  local t0=$SECONDS word tail=""
  CASE_ID="$id"; CASE_LOG="$LOGS/$id.log"; CASE_FAIL=0; CASE_GAP=0; CASE_NOTES=""; OUT=""; RC=0; S_N=0
  CASE_SKIP=""; CASE_SKIP_KIND=""; CASE_HALF=""
  : > "$CASE_LOG"
  rm -f "$LOGS/$id.fail" "$LOGS/$id.gap"
  "c_$id"
  signin_kill
  N_RUN=$((N_RUN + 1))
  if [ "$CASE_FAIL" -gt 0 ]; then
    word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
  elif [ -n "$CASE_SKIP" ]; then
    # It could not run on this host. Never ok, never a known gap that holds.
    word="skip"; tail="$CASE_SKIP"
    if [ "$CASE_SKIP_KIND" = route ]; then
      N_NOROUTE=$((N_NOROUTE + 1))
    else
      N_SKIP=$((N_SKIP + 1)); NO_SOCAT_IDS="$NO_SOCAT_IDS $id"
    fi
  elif [ "$CASE_GAP" -gt 0 ]; then
    if [ -n "$known" ]; then
      word="known"; N_KNOWN=$((N_KNOWN + 1)); tail="known gap $known, expected to fail"
    else
      word="FAIL"; N_FAIL=$((N_FAIL + 1)); FAILED_IDS="$FAILED_IDS $id"
    fi
  else
    word="ok"; N_OK=$((N_OK + 1))
    if [ -n "$known" ]; then N_FIXED=$((N_FIXED + 1)); tail="was known gap $known and HOLDS now: drop its mark"; fi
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
  # One half of the case could not run on this host. It gets a line of its
  # own, so the case line above never stands for a half nobody ran.
  if [ -n "$CASE_HALF" ]; then
    N_HALF=$((N_HALF + 1)); NO_SOCAT_IDS="$NO_SOCAT_IDS $id(half)"
    printf '%-5s %-5s %s\n' "skip" "$id" "$CASE_HALF"
  fi
}

# The last line of a run (LAST_LINE) and its exit status (LAST_RC), from the
# counts. The line starts PASS: or FAIL: and nothing else, which is the shape
# the runners of this tree read (test/e2e/bottle.sh run, test/e2e/check.sh).
# Why a run with no failed case is still no PASS comes after the colon. With
# --need-socat a run that left a part out is no PASS: a case or a half skipped
# for want of socat, the real sign-in of L01 skipped for want of a route.
last_line() {                            # <seconds the run took>
  local verdict="PASS" why="" skips
  LAST_RC=0
  if [ "$SETUP_OK" != 1 ]; then verdict="FAIL"; why="the setup failed, no case ran. "; LAST_RC=1; fi
  if [ "$N_FAIL" -gt 0 ]; then verdict="FAIL"; LAST_RC=1; fi
  if [ -n "$LEFT" ]; then verdict="FAIL"; why="${why}objects were left behind. "; LAST_RC=1; fi
  if [ "$OPT_NEED_SOCAT" = 1 ] && [ "$LAST_RC" = 0 ]; then
    if [ $((N_SKIP + N_HALF)) -gt 0 ]; then
      verdict="FAIL"; why="--need-socat and the socat forward did not run. "; LAST_RC=1
    fi
    if [ "$N_NOROUTE" -gt 0 ]; then
      verdict="FAIL"; why="${why}--need-socat and the real sign-in did not run for want of a route to Anthropic. "; LAST_RC=1
    fi
  fi
  skips="$N_SKIP skipped and $N_HALF halves skipped for want of socat"
  [ "$N_NOROUTE" = 0 ] || skips="$skips, $N_NOROUTE skipped for no route to Anthropic"
  LAST_LINE="$verdict: ${why}$N_OK ok, $N_FAIL failed, $N_KNOWN known gaps still open, $skips. Cases run: $N_RUN, in ${1}s"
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
if [ $((N_SKIP + N_HALF)) -gt 0 ]; then
  say "  NOT RUN for want of socat:$NO_SOCAT_IDS. This run proves nothing about the socat forward: not its fix of finding F1, not its side of R02."
fi
if [ "$N_NOROUTE" -gt 0 ]; then say "  NOT RUN for want of a route to Anthropic: the real sign-in of L01."; fi
if [ "$N_FIXED" -gt 0 ]; then say "  $N_FIXED known gap(s) hold now. Drop their marks in the case table."; fi
if [ -n "$FAILED_IDS" ]; then say "  failed:$FAILED_IDS"; fi
[ -z "$CLAUDE_VERSION" ] || say "  claude code in the box: $CLAUDE_VERSION"
say "  logs: $LOGS"
last_line "$((SECONDS - T_START))"
say "$LAST_LINE"
exit "$LAST_RC"
