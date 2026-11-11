#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-owned-bites.sh: proves that egress-owned.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the case that line exists for against each copy and checks the case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-owned-bites.sh --assume-validated
#
# Like egress-owned.sh it reaches across the daemon, so it runs only where
# /etc/cleat-e2e-owned-engine exists. Each break is one exact line inside one
# named function ("(top)" is a line outside every function), so a refactor
# that moves the line stops this script with a message instead of proving
# nothing.
#
# O15 has no break here. It records what the engine reports and judges
# nothing of the CLI.
#
# One check of O11 has no break either: that the end of a session leaves the
# box's run dir with a fresh time. A break of the stamp line was tried
# (exec_claude, touch "$CLEAT_RUN_DIR/${cname}") and the case stayed ok,
# rightly: the session also removes its own marker file from that directory,
# which renews the time as well.
#
# A break that does not work, kept out for the same reason: _CONFIG_FP_VERSION
# raised by one. A box whose stored fingerprint has another format version is
# not compared at all, so nothing reads as changed.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
OWNED="$SELF_DIR/egress-owned.sh"
CLI="$REPO/bin/cleat"

# name ~ case ~ how the case must end ~ function ~ the whole old line ~ the whole new line
#   how it must end: FAIL.
breaks() {
  cat <<'BREAKS_END'
released-box-reads-as-changed~O01~FAIL~compute_config_fingerprint~  if [[ "${_EGRESS_FP_CAGED:-0}" == 1 ]]; then~  if true; then
box-before-its-policy-passes-the-gate~O02~FAIL~_egress_create_drift~    _egress_recreate_refuse policy "$_cname" "it was created before its egress policy, so it has no cage." "" " recreates it under the policy"~    return 0
second-image-question~O03~FAIL~_resolve_config_drift~      _REBUILD_PROMPTED=1~      :
teardown-skips-the-image-check~O04~FAIL~_egress_refuse_before_teardown~  _egress_images_before_teardown~  :
refresh-without-the-relay-recreates~O05~FAIL~_resolve_config_drift~        _egress_image_has_relay || exit 1~        :
every-image-reads-as-old~O06~FAIL~_egress_image_relay_ready~  [ "$((10#$_s))" -ge "$_EGRESS_SHIM_IMAGE_SPEC" ]~  false
recreate-keeps-the-network~O07~FAIL~cmd_run~    egress_args=(--network none --cap-drop "$_EGRESS_BOX_CAPDROP")~    egress_args=(--cap-drop "$_EGRESS_BOX_CAPDROP")
rm-leaves-the-gateway~O08~FAIL~_egress_teardown~    docker rm -f "$(_egress_gateway_name "$cname")" >/dev/null 2>&1 || true~    :
sweep-stops-the-gateway-being-launched~O09~FAIL~_egress_sweep_gateways~    if [ -n "$self_bh" ] && [ "$gfor" = "$self_bh" ]; then continue; fi~    :
sweep-leaves-an-orphan-running~O09~FAIL~_egress_sweep_gateways~      docker stop "$gw" >/dev/null 2>&1 || true~      :
sweep-keeps-a-gateway-with-no-box~O10~FAIL~_egress_sweep_gateways~    docker rm -f "$gw" >/dev/null 2>&1 || true~    :
sweep-keeps-the-rendered-policy~O10~FAIL~_egress_sweep_gateways~    rm -rf "$CLEAT_CONFIG_DIR/egress-rendered/$gfor"~    :
sweep-ignores-the-grace~O11~FAIL~_sweep_idle_boxes~    (( now - age < grace_secs )) && continue~    :
sweep-leaves-the-gateway-of-the-box-it-stopped~O11~FAIL~_sweep_idle_boxes~  for _v in "${victims[@]}"; do _egress_stop "$_v"; done~  :
sweep-ignores-the-create-window~O12~FAIL~_egress_sweep_gateways~    cands+="$(_egress_box_hash "$c")|$c|creating"$'\n'~    :
a-stale-marker-reads-fresh~O13~FAIL~_egress_create_marker_fresh~  [ "$(( now - age ))" -lt "$_EGRESS_CREATE_GRACE_SECS" ]~  true
sweep-stops-a-box-somebody-works-in~O16~FAIL~_sweep_idle_boxes~    _box_has_live_agent "$name" && continue~    :
hooks-without-the-flag-is-created~O14~FAIL~_egress_hooks_conflict~  cap_is_active hooks 2>/dev/null || return 1~  return 1
summary-hides-the-void-claim~O14~FAIL~_egress_summary_row~    if [ "$(_egress_claim_void "$_c")" = void ]; then _word="$_word, claim void"; fi~    :
status-hides-the-void-claim~O14~FAIL~_egress_claim_void_line~      echo -e "  ${AMBER}!${RESET} ${BOLD}The claim is void for this box${RESET}   CLEAT_EGRESS_ALLOW_HOOKS=1 was set at create time"~      :
a-changed-create-fact-passes-the-gate~O14~FAIL~_egress_create_drift~  [ "$_EG_LABEL" = "$_want" ] && return 0~  return 0
host-hook-never-runs~O14~FAIL~_hook_bridge_watcher~        _execute_host_hook_bg "$_HOOK_EV_OUT" "$_HOOK_EV_DIR" "$_hb_ws" "${settings_files[@]+"${settings_files[@]}"}"~        :
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-owned-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-46s %-5s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

[ -f /etc/cleat-e2e-owned-engine ] || die "refused: /etc/cleat-e2e-owned-engine is missing. See egress-owned.sh."
[ -f "$CLI" ] || die "no CLI at $CLI"
[ -n "${HOME:-}" ] || die "HOME is not set"
WORK="${CLEAT_E2E_OWNED_ROOT:-$HOME/.cleat-e2e-owned}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be absolute: $WORK" ;; esac
rm -rf "$WORK"
mkdir -p "$WORK" || die "cannot create $WORK"
# A broken copy can leave a question unanswered. The case then ends at this
# bound instead of the case script's own, which is sized for a slow pull.
export CLEAT_E2E_PTY_DEADLINE="${CLEAT_E2E_PTY_DEADLINE:-60}"

# The copy of <src> with exactly one line changed, inside one function or,
# for "(top)", anywhere in the file.
break_line() {                           # <src> <dst> <function> <old line> <new line>
  local n
  if [ "$3" = "(top)" ]; then
    n="$(E_OLD="$4" awk '$0 == ENVIRON["E_OLD"] { n++ } END { print n + 0 }' "$1")"
    [ "$n" = 1 ] || die "the break expects exactly one line reading: $4 (found $n)"
    E_OLD="$4" E_NEW="$5" awk '$0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next } { print }' "$1" > "$2" || die "could not write $2"
  else
    n="$(E_FN="$3" E_OLD="$4" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 } f && $0 == ENVIRON["E_OLD"] { n++ } f && $0 == "}" { f = 0 } END { print n + 0 }' "$1")"
    [ "$n" = 1 ] || die "the break expects exactly one line in $3 reading: $4 (found $n)"
    E_FN="$3" E_OLD="$4" E_NEW="$5" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
      f && $0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next }
      f && $0 == "}" { f = 0 } { print }' "$1" > "$2" || die "could not write $2"
  fi
  n="$(diff "$1" "$2" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines, not one"
  chmod 0755 "$2"
}

N=0 N_BAD=0
while IFS='~' read -r name cases must fn old new; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  N=$((N + 1))
  out="$WORK/$name.out"
  # The case script takes docker/ from beside the bin/ of the CLI it is given.
  mkdir -p "$WORK/$name/bin" || die "cannot create $WORK/$name"
  cp -R "$REPO/docker" "$WORK/$name/docker" || die "cannot copy docker/ beside the broken copy"
  break_line "$CLI" "$WORK/$name/bin/cleat" "$fn" "$old" "$new"
  bash "$OWNED" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} --only "$cases" --cleat "$WORK/$name/bin/cleat" > "$out" 2>&1 </dev/null
  ok=1
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known) +$c " "$out" | head -n 1)"
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; *) ok=0 ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    if [ "$ok" = 1 ]; then
      printf 'bites  %-46s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-70)"
      grep -A1 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-220
    else
      printf 'NO BITE %-45s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
    fi
  done
  [ "$ok" = 1 ] || N_BAD=$((N_BAD + 1))
  rm -rf "${WORK:?}/$name"
done <<EOF
$BREAKS
EOF

say ""
if [ "$N_BAD" = 0 ] && [ "$N" -gt 0 ]; then
  say "PASS: $N breaks, each caught by the case it was made for"
  say "  logs: $WORK"
  exit 0
fi
say "FAIL: $N_BAD of $N breaks were not caught"
say "  logs: $WORK"
exit 1
