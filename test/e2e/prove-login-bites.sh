#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-login-bites.sh: proves that egress-login.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the case that line exists for against each copy and checks the case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-login-bites.sh --assume-validated
#   ./test/e2e/prove-login-bites.sh --check     only that every row still
#                                                names one line (no engine)
#
# Each break is one exact line inside one named function, so a refactor that
# moves the line stops this script with a message instead of proving nothing.
# Two rows break the stand-in Claude Code instead of the CLI: a box that picks
# where the browser is sent and a sign-in that needs one host more. The cases
# must see a hostile or a changed box too.
#
# How a row must end:
#   FAIL    the case ends FAIL.
#   HOLDS   the case is a known gap and the row puts a fix into the copy: it
#           must end ok and say HOLDS now. That shows the case can pass, which
#           a case that is only ever "known" never shows.
#   KNOWN   the row puts HALF a fix into the copy. The case must stay "known".
#           A half fix that read HOLDS would take the mark off an open finding.
#   SKIP    the case script is run as a host with no socat (--no-socat). Every
#           named case must print "skip", none may read ok unseen and the last
#           line must count them apart.
#   NEEDS   the same with --need-socat: the run must end FAIL.
# A row marked +socat needs the socat forward. On a host with no socat it is
# not run and is counted apart in the last line, never as a bite. With
# --need-socat such a row fails this script.
#
# L10, finding R02 on the socat forward, is a known gap by the ruling of
# 2026-11-27 (socat is the fallback of a host with no python3) and has no HOLDS
# row. It shares every line of its check with L09, which holds now: its rows
# put the relay back into the python forward and must end FAIL.
#
# What a run leaves under the home directory: the work directory, which is the
# sandbox root of egress-login.sh with -bites added (default
# ~/.cleat-e2e-login-bites). It holds the output of each row and the broken
# copy of a row that did not bite.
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
REPO="$(cd "$SELF_DIR/../.." && pwd)"
LOGIN="$SELF_DIR/egress-login.sh"
CLI="$REPO/bin/cleat"
WORK_MARK=".cleat-e2e-login-bites"

# name ~ cases ~ how each case must end ~ where ~ the whole old line ~ the whole new line
#   where: a function of bin/cleat, or a file under test/e2e (the stand-in).
breaks() {
  cat <<'BREAKS_END'
login-without-the-proxy~L01~FAIL~cmd_login~  _egress_proxy_env_add~  :
a-sign-in-needs-one-host-more~L01~FAIL~lib/fake-claude.py~    p["also"] = ""~    p["also"] = "github.com"
login-never-harvests~L02~FAIL~cmd_login~  _account_sync_out "$cname" || _login_harvest=$?~  :
login-into-the-shared-store~L02~FAIL~cmd_login~  _account_apply_exec_env "$cname" || _login_acct="$_ACCOUNT_DEFAULT"~  :
the-box-picks-the-redirect~L03,L04~FAIL+socat~lib/fake-claude.py~SUCCESS = "https://platform.claude.com/oauth/code/success?app=claude-code"~SUCCESS = "https://evil.example/oauth/code/success?app=claude-code"
socat-falls-back-on-the-host~L03~FAIL+socat~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port} 2>/dev/null" ) \~        "SYSTEM:docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" ) \
no-socat-is-never-ok~L03,L04,L10~SKIP~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port} 2>/dev/null" ) \~        "SYSTEM:docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" ) \
no-socat-fails-a-release-run~L03~NEEDS~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port} 2>/dev/null" ) \~        "SYSTEM:docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" ) \
socat-is-never-picked~L01,L04~FAIL+socat~_auth_callback_proxy~  if command -v socat &>/dev/null; then~  if false; then
python-forward-tries-v4-alone~L04~FAIL~_auth_callback_proxy~    for proto in ['TCP6', 'TCP']:~    for proto in ['TCP4']:
socat-forward-tries-v4-alone~L04~FAIL+socat~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port} 2>/dev/null" ) \~        "SYSTEM:exec docker exec -i ${cname} socat -\\,ignoreeof TCP4\\:localhost\\:${port}" ) \
switch-stages-nothing~L05~FAIL~_account_switch_locked~  if ! _account_sync_in_locked "$cname" "$stage_mode"; then~  if false; then
switch-drops-the-outgoing-login~L05~FAIL~_account_switch_locked~  elif ! _account_release_staged_locked "$cname"; then~  elif false; then
unpin-drops-the-outgoing-login~L05~FAIL~_account_switch_locked~    if ! _account_release_staged_locked "$cname"; then~    if false; then
a-stranger-is-written~L06~FAIL~_account_harvest_from~    if [[ "$uuid" != "$rec" ]]; then~    if false; then
unsaved-reads-as-saved~L07~FAIL~cmd_login~  elif [[ $_login_harvest -eq 0 && "$(_account_auth_state "$_login_acct")" != "signed out" ]]; then~  elif [[ $_login_harvest -eq 0 ]]; then
a-dead-token-is-sent~L08~FAIL~_account_cred_identity~  [[ "$exp" -gt "$now_ms" ]] || return 3~  :
a-dead-token-asks-for-usage~L08~FAIL~_account_usage_fetch~  [[ "$exp" -gt $(( now * 1000 )) ]] || return 1~  :
rm-drops-the-newer-login~L08~FAIL~_account_hold_staged_locked~  _account_hold_box "$snap" "$acct" "$cname" "$reason" || rc=1~  :
python-relays-the-box-again~L09~FAIL~_auth_callback_proxy~        _send_generic_success(cli)~        cli.sendall(stdout)
python-relays-only-a-redirect~L09~FAIL~_auth_callback_proxy~        _send_generic_success(cli)~        cli.sendall(stdout) if stdout.startswith(b"HTTP/1.1 302") else _send_generic_success(cli)
socat-first-again~L02,L09~FAIL+socat~_auth_callback_proxy~  if command -v python3 &>/dev/null; then~  if ! command -v socat &>/dev/null && command -v python3 &>/dev/null; then
off-opens-anyway~L11~FAIL~_browser_should_open~    off)    return 1 ;;~    off)    return 0 ;;
python-imports-from-the-project~L12~FAIL~_auth_callback_proxy~    ( cd / && unset PYTHONEXECUTABLE __PYVENV_LAUNCHER__ && exec python3 -I -S - "$port" "$cname" "$log_file" "$ready_file" "$_ACP_WAIT_SECS" "$_ACP_HEAD_MAX" "$_ACP_HEAD_SECS" "$_ACP_REPLY_MAX" "$_ACP_EXEC_SECS" ) <<'PYEOF' &~    ( cd / && unset PYTHONEXECUTABLE __PYVENV_LAUNCHER__ && exec python3 -S - "$port" "$cname" "$log_file" "$ready_file" "$_ACP_WAIT_SECS" "$_ACP_HEAD_MAX" "$_ACP_HEAD_SECS" "$_ACP_REPLY_MAX" "$_ACP_EXEC_SECS" ) <<'PYEOF' &
python-reads-a-pth-of-a-venv~L12~FAIL~_auth_callback_proxy~    ( cd / && unset PYTHONEXECUTABLE __PYVENV_LAUNCHER__ && exec python3 -I -S - "$port" "$cname" "$log_file" "$ready_file" "$_ACP_WAIT_SECS" "$_ACP_HEAD_MAX" "$_ACP_HEAD_SECS" "$_ACP_REPLY_MAX" "$_ACP_EXEC_SECS" ) <<'PYEOF' &~    ( cd / && unset PYTHONEXECUTABLE __PYVENV_LAUNCHER__ && exec python3 -I - "$port" "$cname" "$log_file" "$ready_file" "$_ACP_WAIT_SECS" "$_ACP_HEAD_MAX" "$_ACP_HEAD_SECS" "$_ACP_REPLY_MAX" "$_ACP_EXEC_SECS" ) <<'PYEOF' &
project-list-adds-the-built-in~L13~FAIL~_bridge_origins_effective~    [ -z "${_BRIDGE_HOSTS:-}" ] || printf '%s\n' "$_BRIDGE_HOSTS"~    [ -z "${_BRIDGE_HOSTS:-}" ] || printf '%s\n' "$_BRIDGE_HOSTS"; for o in $_BROWSER_ORIGINS; do printf '%s\n' "$o"; done
project-list-drops-anthropic~L13~FAIL~_bridge_origins_effective~    for o in $_BROWSER_ORIGINS_ANTHROPIC; do~    for o in ; do
project-list-adds-the-global~L13~FAIL~_bridge_origins_effective~    [ -z "${_BRIDGE_HOSTS:-}" ] || printf '%s\n' "$_BRIDGE_HOSTS"~    [ -z "${_BRIDGE_HOSTS:-}" ] || printf '%s\n' "$_BRIDGE_HOSTS"; _bridge_origins_from_config ok
project-yes-opens-a-local-host~L14~FAIL~_bridge_dest_allowed~  _bridge_host_is_local "$host" && return 1~  [ "${_BRIDGE_STATE:-}" != yes ] || return 0; _bridge_host_is_local "$host" && return 1
project-yes-read-as-safe~L14~FAIL~_bridge_take_project_state~      yes) _BRIDGE_STATE=yes; _BRIDGE_MODE=any ;;~      yes) ;;
project-no-opens~L15~FAIL~_bridge_take_project_state~      no) _BRIDGE_STATE=no; _BRIDGE_MODE=off ;;~      no) _BRIDGE_STATE=no ;;
project-record-ignored~L16~FAIL~_cfg_eff~  printf '%s\n' "$1" | _cfg_eff_awk "$rec"~  printf '%s\n' "$1"
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-login-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 OPT_NEED_SOCAT=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --need-socat) OPT_NEED_SOCAT=1 ;;
    --help|-h) sed -n '3,37p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-34s %-11s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

# The copy of <src> with exactly one line changed. With a function name the
# line is looked for inside that function alone, else in the whole file.
break_line() {                           # <src> <dst> <function or ""> <old line> <new line>
  local n
  n="$(E_FN="$3" E_OLD="$4" awk 'BEGIN { whole = (ENVIRON["E_FN"] == ""); f = whole }
    !whole && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { n++ }
    !whole && f && $0 == "}" { f = 0 }
    END { print n + 0 }' "$1")"
  [ "$n" = 1 ] || die "the break expects exactly one line in ${3:-${1##*/}} reading: $4 (found $n)"
  E_FN="$3" E_OLD="$4" E_NEW="$5" awk 'BEGIN { whole = (ENVIRON["E_FN"] == ""); f = whole }
    !whole && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next }
    !whole && f && $0 == "}" { f = 0 }
    { print }' "$1" > "$2" || die "could not write $2"
  n="$(diff "$1" "$2" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines, not one"
  chmod 0755 "$2"
}
# make_copy <where> <dst> <old> <new>: the broken copy of the CLI or of a
# stand-in. Prints the option that hands it to the case script.
make_copy() {
  case "$1" in
    lib/*)
      [ -f "$SELF_DIR/$1" ] || die "no such file to break: $SELF_DIR/$1"
      break_line "$SELF_DIR/$1" "$2" "" "$3" "$4"
      case "$1" in lib/fake-claude.py) printf '%s' "--fake-claude" ;; *) die "no option hands a broken $1 to the case script" ;; esac ;;
    *)
      break_line "$CLI" "$2" "$1" "$3" "$4"
      printf '%s' "--cleat" ;;
  esac
}

[ -f "$CLI" ] || die "no CLI at $CLI"
[ -f "$LOGIN" ] || die "its neighbour is missing: $LOGIN"

# --check: every row still names exactly one line of the file it breaks. No
# engine, no case run. The unit suite calls this, so a refactor that moves a
# line is seen there and not first by whoever runs the breaks in a bottle.
if [ "$OPT_CHECK" = 1 ]; then
  CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/login-bites.XXXXXX")" || die "cannot make a scratch directory"
  trap 'rm -rf "$CHECK_DIR"' EXIT
  N=0
  while IFS='~' read -r name cases must where old new; do
    [ -n "$name" ] || continue
    case "${must%+socat}" in FAIL|HOLDS|KNOWN|SKIP|NEEDS) ;; *) die "row $name asks for an ending this script does not know: $must" ;; esac
    [ -n "$cases" ] || die "row $name names no case"
    make_copy "$where" "$CHECK_DIR/copy" "$old" "$new" >/dev/null
    N=$((N + 1))
  done <<EOF
$BREAKS
EOF
  say "ok: $N breaks, each names one line of the file it breaks"
  exit 0
fi

# The work directory is removed and made again by every run, so it is held to
# the rule of the sandbox roots: a path of its own in plain characters. When
# it exists already it must be a directory this script made (it carries the mark).
# The mark is this script's own. A sandbox root of the case scripts carries
# another one (.cleat-e2e-root), so one that happened to be named like the
# work directory is refused here and never emptied.
[ -n "${CLEAT_E2E_LOGIN_ROOT:-${HOME:-}}" ] || die "HOME is not set and CLEAT_E2E_LOGIN_ROOT names no root, so there is no place for the work directory"
WORK="${CLEAT_E2E_LOGIN_ROOT:-${HOME:-}/.cleat-e2e-login}"
WORK="${WORK%/}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be an absolute path: $WORK" ;; esac
case "$WORK" in *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789/._-]*) die "the work directory may hold only letters, digits, / . _ and -: $WORK" ;; esac
case "$WORK" in */../*|*/..|*/./*) die "the work directory may not hold a . or .. step: $WORK" ;; esac
if [ -e "$WORK" ] || [ -L "$WORK" ]; then
  if [ ! -d "$WORK" ] || [ -L "$WORK" ]; then die "the work directory is not a plain directory: $WORK"; fi
  if [ ! -f "$WORK/$WORK_MARK" ] && [ -n "$(ls -A "$WORK" 2>/dev/null)" ]; then
    die "the work directory exists, is not empty and was not made by this script: $WORK (an earlier version of this script left no mark: remove such a directory yourself)"
  fi
  rm -rf "$WORK"
fi
mkdir -p "$WORK" || die "cannot create $WORK"
: > "$WORK/$WORK_MARK" || die "cannot write in $WORK"

HOST_SOCAT=0
command -v socat >/dev/null 2>&1 && HOST_SOCAT=1

N=0 N_BIT=0 N_BAD=0 N_NOTRUN=0
while IFS='~' read -r name cases must where old new; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  N=$((N + 1))
  needs=""
  case "$must" in *+socat) needs=socat; must="${must%+socat}" ;; esac
  if [ "$needs" = socat ] && [ "$HOST_SOCAT" = 0 ]; then
    N_NOTRUN=$((N_NOTRUN + 1))
    printf 'not run %-33s %s needs the socat forward and this host has no socat\n' "$name" "$cases"
    continue
  fi
  out="$WORK/$name.out"
  copy="$WORK/copy-$name"
  opt="$(make_copy "$where" "$copy" "$old" "$new")" || exit 2
  [ -n "$opt" ] || exit 2
  more=()
  case "$must" in
    SKIP) more=(--no-socat) ;;
    NEEDS) more=(--no-socat --need-socat) ;;
  esac
  bash "$LOGIN" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} --only "$cases" "$opt" "$copy" ${more[@]+"${more[@]}"} > "$out" 2>&1 </dev/null
  last="$(grep -E '^(PASS|FAIL)' "$out" | tail -n 1)"
  ok=1 notrun=0
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known|skip) +$c " "$out" | head -n 1)"
    cok=1
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; skip*) notrun=1 ;; *) cok=0 ;; esac ;;
      HOLDS) case "$line" in ok*"HOLDS now"*) ;; skip*) notrun=1 ;; *) cok=0 ;; esac ;;
      KNOWN) case "$line" in known*) ;; skip*) notrun=1 ;; *) cok=0 ;; esac ;;
      SKIP|NEEDS)
        # A line that starts skip for the case. Where the case has a half
        # that needs no socat its first line may be ok, never known or FAIL.
        grep -qE "^skip +$c " "$out" || cok=0
        case "$line" in ok*|skip*) ;; *) cok=0 ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    [ "$cok" = 1 ] || ok=0
    if [ "$cok" = 1 ] && [ "$notrun" = 0 ]; then
      printf 'bites  %-34s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      grep -A2 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-200
    elif [ "$cok" = 1 ]; then
      printf 'not run %-33s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-160)"
    else
      printf 'NO BITE %-33s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
    fi
  done
  # What the last line of the case script must say for the two socat rows.
  case "$must" in
    SKIP)
      case "$last" in
        PASS:*", 0 skipped and 0 halves skipped for want of socat"*) ok=0; printf 'NO BITE %-33s the last line counts no skip: %s\n' "$name" "$last" ;;
        PASS:*"skipped for want of socat"*) printf '       %-34s %s\n' "" "$(printf '%s' "$last" | cut -c1-140)" ;;
        *) ok=0; printf 'NO BITE %-33s the last line must start PASS: and count the skips, it reads: %s\n' "$name" "${last:-nothing}" ;;
      esac ;;
    NEEDS)
      case "$last" in
        "FAIL: --need-socat and the socat forward did not run. "*) printf '       %-34s %s\n' "" "$(printf '%s' "$last" | cut -c1-140)" ;;
        *) ok=0; printf 'NO BITE %-33s with --need-socat the last line must start FAIL: and say that the socat forward did not run, it reads: %s\n' "$name" "${last:-nothing}" ;;
      esac ;;
  esac
  if [ "$ok" != 1 ]; then
    N_BAD=$((N_BAD + 1))
  elif [ "$notrun" = 1 ]; then
    N_NOTRUN=$((N_NOTRUN + 1)); rm -f "$copy"
  else
    N_BIT=$((N_BIT + 1)); rm -f "$copy"
  fi
done <<EOF
$BREAKS
EOF

say ""
say "  logs: $WORK"
if [ "$N_BAD" -gt 0 ] || [ "$N" = 0 ]; then
  say "FAIL: $N_BAD of $N breaks were not caught"
  exit 1
fi
if [ "$N_NOTRUN" -gt 0 ] && [ "$OPT_NEED_SOCAT" = 1 ]; then
  say "FAIL: $N_NOTRUN of $N breaks could not run on this host and --need-socat was given. $N_BIT were caught"
  exit 1
fi
say "PASS: $N_BIT breaks, each caught by the case it was made for. $N_NOTRUN not run on this host"
exit 0
