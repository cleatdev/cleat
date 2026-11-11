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
#
# One row runs the other way. L09 is a known gap (finding R02): the python
# forward relays whatever page the box answers with. Its row puts the one line
# fix into the copy and asks for the case to end ok and say HOLDS now. That
# shows the case can pass, which a case that is only ever "known" never shows.
# L10, the same gap on the socat forward, has no one line fix and no row.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
LOGIN="$SELF_DIR/egress-login.sh"
CLI="$REPO/bin/cleat"

# name ~ case ~ how the case must end ~ function ~ the whole old line ~ the whole new line
#   how it must end: FAIL, or HOLDS (ok, with the words HOLDS now).
breaks() {
  cat <<'BREAKS_END'
login-without-the-proxy~L01~FAIL~cmd_login~  _egress_proxy_env_add~  :
login-never-harvests~L02~FAIL~cmd_login~  _account_sync_out "$cname" || _login_harvest=$?~  :
login-into-the-shared-store~L02~FAIL~cmd_login~  _account_apply_exec_env "$cname" || _login_acct="$_ACCOUNT_DEFAULT"~  :
socat-falls-back-on-the-host~L03~FAIL~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" \~        "SYSTEM:docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} 2>/dev/null || docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" \
python-forward-tries-v4-alone~L04~FAIL~_auth_callback_proxy~    for proto in ['TCP6', 'TCP']:~    for proto in ['TCP4']:
socat-forward-tries-v4-alone~L04~FAIL~_auth_callback_proxy~        "SYSTEM:docker exec ${cname} socat -u /dev/null TCP6\\:localhost\\:${port} </dev/null 2>/dev/null && exec docker exec -i ${cname} socat -\\,ignoreeof TCP6\\:localhost\\:${port} || exec docker exec -i ${cname} socat -\\,ignoreeof TCP\\:localhost\\:${port}" \~        "SYSTEM:exec docker exec -i ${cname} socat -\\,ignoreeof TCP4\\:localhost\\:${port}" \
switch-stages-nothing~L05~FAIL~_account_switch_locked~  if ! _account_sync_in_locked "$cname" "$stage_mode"; then~  if false; then
a-stranger-is-written~L06~FAIL~_account_harvest_from~    if [[ "$uuid" != "$rec" ]]; then~    if false; then
unsaved-reads-as-saved~L07~FAIL~cmd_login~  elif [[ $_login_harvest -eq 0 && "$(_account_auth_state "$_login_acct")" != "signed out" ]]; then~  elif [[ $_login_harvest -eq 0 ]]; then
a-dead-token-is-sent~L08~FAIL~_account_cred_identity~  [[ "$exp" -gt "$now_ms" ]] || return 3~  :
rm-drops-the-newer-login~L08~FAIL~_account_hold_staged_locked~  _account_hold_box "$snap" "$acct" "$cname" "$reason" || rc=1~  :
python-answers-with-its-own-page~L09~HOLDS~_auth_callback_proxy~                cli.sendall(stdout)~                _send_generic_success(cli)
off-opens-anyway~L11~FAIL~_browser_should_open~    off)    return 1 ;;~    off)    return 0 ;;
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-login-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-34s %-5s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

# The copy of <src> with exactly one line changed, inside one function.
break_line() {                           # <src> <dst> <function> <old line> <new line>
  local n
  n="$(E_FN="$3" E_OLD="$4" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 } f && $0 == ENVIRON["E_OLD"] { n++ } f && $0 == "}" { f = 0 } END { print n + 0 }' "$1")"
  [ "$n" = 1 ] || die "the break expects exactly one line in $3 reading: $4 (found $n)"
  E_FN="$3" E_OLD="$4" E_NEW="$5" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next }
    f && $0 == "}" { f = 0 } { print }' "$1" > "$2" || die "could not write $2"
  n="$(diff "$1" "$2" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines, not one"
  chmod 0755 "$2"
}

[ -f "$CLI" ] || die "no CLI at $CLI"
[ -f "$LOGIN" ] || die "its neighbour is missing: $LOGIN"

# --check: every row still names exactly one line of the CLI. No engine, no
# case run. The unit suite calls this, so a refactor that moves a line is
# seen there and not first by whoever runs the breaks in a bottle.
if [ "$OPT_CHECK" = 1 ]; then
  CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/login-bites.XXXXXX")" || die "cannot make a scratch directory"
  N=0
  while IFS='~' read -r name cases must fn old new; do
    [ -n "$name" ] || continue
    case "$must" in FAIL|HOLDS) ;; *) rm -rf "$CHECK_DIR"; die "row $name asks for an ending this script does not know: $must" ;; esac
    break_line "$CLI" "$CHECK_DIR/cleat" "$fn" "$old" "$new"
    N=$((N + 1))
  done <<EOF
$BREAKS
EOF
  rm -rf "$CHECK_DIR"
  say "ok: $N breaks, each names one line of bin/cleat"
  exit 0
fi

WORK="${CLEAT_E2E_LOGIN_ROOT:-$HOME/.cleat-e2e-login}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be absolute: $WORK" ;; esac
rm -rf "$WORK"
mkdir -p "$WORK" || die "cannot create $WORK"

N=0 N_BAD=0
while IFS='~' read -r name cases must fn old new; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  N=$((N + 1))
  out="$WORK/$name.out"
  break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
  bash "$LOGIN" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} --only "$cases" --cleat "$WORK/cleat-$name" > "$out" 2>&1 </dev/null
  ok=1
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known) +$c " "$out" | head -n 1)"
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; *) ok=0 ;; esac ;;
      HOLDS) case "$line" in ok*"HOLDS now"*) ;; *) ok=0 ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    if [ "$ok" = 1 ]; then
      printf 'bites  %-34s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      grep -A2 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-200
    else
      printf 'NO BITE %-33s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
    fi
  done
  [ "$ok" = 1 ] || N_BAD=$((N_BAD + 1))
done <<EOF
$BREAKS
EOF

say ""
say "  logs: $WORK"
if [ "$N_BAD" = 0 ] && [ "$N" -gt 0 ]; then
  say "PASS: $N breaks, each caught by the case it was made for"
  exit 0
fi
say "FAIL: $N_BAD of $N breaks were not caught"
exit 1
