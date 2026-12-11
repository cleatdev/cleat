#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-owned-bites.sh: proves that egress-owned.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the case that line exists for against each copy and checks the case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-owned-bites.sh --assume-validated
#   ./test/e2e/prove-owned-bites.sh --list     the breaks and their cases
#   ./test/e2e/prove-owned-bites.sh --check    every break still applies to
#                                              bin/cleat (no engine is asked)
#
# Like egress-owned.sh it reaches across the daemon, so it runs only where
# /etc/cleat-e2e-owned-engine exists. Each break is one exact line inside one
# named function ("(top)" is a line outside every function), so a refactor
# that moves the line stops this script with a message instead of proving
# nothing. Where a function holds the same line more than once the function
# is written name#K/M: the Kth of exactly M such lines.
#
# A break counts as caught only when the case ends FAIL and one of the lines
# it failed on holds the text the row names. A case that fails for another
# reason (no network, a slow engine) proves nothing about the break.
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
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
OWNED="$SELF_DIR/egress-owned.sh"
CLI="$REPO/bin/cleat"

# name ~ case ~ how the case must end ~ function ~ the whole old line ~ the whole new line ~ a text one of the failing lines must hold
#   how it must end: FAIL.
breaks() {
  cat <<'BREAKS_END'
released-box-reads-as-changed~O01~FAIL~compute_config_fingerprint~  if [[ "${_EGRESS_FP_CAGED:-0}" == 1 ]]; then~  if true; then~the released box reads as changed to the new CLI with no policy saved
box-before-its-policy-passes-the-gate~O02~FAIL~_egress_create_drift~    _egress_recreate_refuse policy "$_cname" "it was created before its egress policy, so it has no cage." "" " recreates it under the policy"~    return 0~the refusal does not say the box predates its policy
second-image-question~O03~FAIL~_resolve_config_drift~      _REBUILD_PROMPTED=1~      :~the launch after a declined recreate
teardown-skips-the-image-check~O04~FAIL~_egress_refuse_before_teardown~  _egress_images_before_teardown~  :~the box was recreated although its host paths refusal should come first
refresh-without-the-relay-recreates~O05~FAIL~_resolve_config_drift~        _egress_image_has_relay || exit 1~        :~the box was recreated on an image without the relay
every-image-reads-as-old~O06~FAIL~_egress_image_relay_ready~  [ "$((10#$_s))" -ge "$_EGRESS_SHIM_IMAGE_SPEC" ]~  false~the plain recreate question was not asked
recreate-keeps-the-network~O07~FAIL~cmd_run~    egress_args=(--network none --cap-drop "$_EGRESS_BOX_CAPDROP")~    egress_args=(--cap-drop "$_EGRESS_BOX_CAPDROP")~the box did not come back caged
summary-hides-the-pin-line~O07~FAIL~_egress_summary_pin_lines~    echo -e "              ${DIM}Packs pinned at catalogue rev ${_EGRESS_CATALOGUE_REV}. Later additions wait for review.${RESET}"~    :~the summary does not say the packs were pinned at catalogue rev
summary-miscounts-the-hosts~O07~FAIL~_egress_summary_row~    _n="$(printf '%s\n' "$_EG_HOSTS" | grep -c . || true)"~    _n=0~the summary of the recreated box has no row reading exactly
summary-reads-not-verified~O07~FAIL~_egress_summary_row~  elif [ "$_EG_GATE_CN" = "$_c" ] && [ "$_EG_CAGED" != 1 ]; then~  elif true; then~the summary says the cage was not verified on this launch
rm-leaves-the-gateway~O08~FAIL~_egress_teardown~    docker rm -f "$(_egress_gateway_name "$cname")" >/dev/null 2>&1 || true~    :~the gateway the downgrade left is still there after cleat rm
sweep-stops-the-gateway-being-launched~O09~FAIL~_egress_sweep_gateways~    if [ -n "$self_bh" ] && [ "$gfor" = "$self_bh" ]; then continue; fi~    :~the gateway of the box being launched (state and start time)
sweep-leaves-an-orphan-running~O09~FAIL~_egress_sweep_gateways~      docker stop "$gw" >/dev/null 2>&1 || true~      :~the gateway of the stopped box after the sweep
sweep-keeps-a-gateway-with-no-box~O10~FAIL~_egress_sweep_gateways~    docker rm -f "$gw" >/dev/null 2>&1 || true~    :~the gateway with no box is still there after the sweep
sweep-keeps-the-rendered-policy~O10~FAIL~_egress_sweep_gateways~    rm -rf "$CLEAT_CONFIG_DIR/egress-rendered/$gfor"~    :~its rendered policy is still there after the sweep
sweep-ignores-the-grace~O11~FAIL~_sweep_idle_boxes~    (( now - age < grace_secs )) && continue~    :~a box inside the grace was swept
sweep-leaves-the-gateway-of-the-box-it-stopped~O11~FAIL~_sweep_idle_boxes~  for _v in "${victims[@]}"; do _egress_stop "$_v"; done~  :~the gateway of the box the sweep stopped
stop-keeps-the-session-marker~O11~FAIL~_egress_stop~  rm -f "$CLEAT_CONFIG_DIR/egress-boxes/$cname.session"~  :~the session marker of the box the sweep stopped is left
sweep-ignores-the-create-window~O12~FAIL~_egress_sweep_gateways~    cands+="$(_egress_box_hash "$c")|$c|creating"$'\n'~    :~the sweep removed a gateway inside another terminal's create window
sweep-removes-a-gateway-inside-the-window~O12~FAIL~_egress_sweep_gateways#1/2~    if [ -n "$crt" ] && _egress_create_marker_fresh "$crt"; then continue; fi~    :~the sweep removed a gateway inside another terminal's create window
a-stale-marker-reads-fresh~O13~FAIL~_egress_create_marker_fresh~  [ "$(( now - age ))" -lt "$_EGRESS_CREATE_GRACE_SECS" ]~  true~the gateway of the dead create is still there once the window is over
sweep-stops-a-box-somebody-works-in~O16~FAIL~_sweep_idle_boxes~    _box_has_live_agent "$name" && continue~    :~a box with Claude Code working in it was swept after its cleat was killed
sweep-stops-the-box-being-launched~O17~FAIL~_sweep_idle_boxes~    [[ "$name" == "$self" ]] && continue~    :~the launch swept the box it was launching
sweep-removes-the-volume-of-a-create-in-flight~O18~FAIL~_egress_sweep_gateways#2/2~    if [ -n "$crt" ] && _egress_create_marker_fresh "$crt"; then continue; fi~    :~the socket volume of a create that had not made its gateway yet, after the sweep
hooks-without-the-flag-is-created~O14~FAIL~_egress_hooks_conflict~  cap_is_active hooks 2>/dev/null || return 1~  return 1~a caged create with the hooks capability and no escape flag
a-capability-change-is-not-drift~O14~FAIL~_resolve_config_drift~  [[ "$stored_hash" == "$current_hash" ]] && return 0~  return 0~the launch of the escape over the caged box does not say its config changed
summary-hides-the-void-claim~O14~FAIL~_egress_summary_row~    if [ "$(_egress_claim_void "$_c")" = void ]; then _word="$_word, claim void"; fi~    :~the launch summary does not say the claim is void
status-hides-the-void-claim~O14~FAIL~_egress_claim_void_line~      echo -e "  ${AMBER}!${RESET} ${BOLD}The claim is void for this box${RESET}   CLEAT_EGRESS_ALLOW_HOOKS=1 was set at create time"~      :~the session-end report does not say the claim is void
status-opens-without-the-void-claim~O14~FAIL~_egress_status_render~    [ "$lbl" = 1 ] && _egress_claim_void_line "$cname"~    :~status does not open with the claim-void line
a-changed-create-fact-passes-the-gate~O14~FAIL~_egress_create_drift~  [ "$_EG_LABEL" = "$_want" ] && return 0~  return 0~the refusal does not name the escape
host-hook-never-runs~O14~FAIL~_hook_bridge_watcher~        _execute_host_hook_bg "$_HOOK_EV_OUT" "$_HOOK_EV_DIR" "$_hb_ws" "${settings_files[@]+"${settings_files[@]}"}"~        :~no host command ran on the event the box wrote
box-line-off-a-terminal-silent~O01~FAIL~_box_image_branch~    _box_image_say off "$cname" "$own" "$mem"~    :~the launch did not name the box made from an older image
box-question-compare-flipped~O19~FAIL~_box_spec_older~  [ "$((10#$1))" -lt "$((10#$_IMAGE_SPEC_VERSION))" ]~  [ "$((10#$1))" -ge "$((10#$_IMAGE_SPEC_VERSION))" ]~the box made from the older image was not asked
box-question-yes-says-nothing~O20~FAIL~_box_image_branch~    _ui_say info "Recreating ${BOLD}${cname}${RESET} on the current image."~    :~a yes did not say it recreates the box
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-owned-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-46s %-5s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

# The copy of <src> with exactly one line changed, inside one function or,
# for "(top)", anywhere in the file. A function written name#K/M holds the
# line M times and the Kth is the one that changes.
break_line() {                           # <src> <dst> <function> <old line> <new line>
  local n fn="$3" k=1 m=1
  case "$fn" in
    *"#"*/*)
      k="${fn#*#}"; m="${k#*/}"; k="${k%%/*}"; fn="${fn%%#*}"
      case "$k$m" in ''|*[!0123456789]*) die "the break table names an occurrence this script cannot read: $3" ;; esac
      if [ "$k" -lt 1 ] || [ "$k" -gt "$m" ]; then die "the break table names occurrence $k of $m: $3"; fi ;;
  esac
  if [ "$fn" = "(top)" ]; then
    n="$(E_OLD="$4" awk '$0 == ENVIRON["E_OLD"] { n++ } END { print n + 0 }' "$1")"
    [ "$n" = 1 ] || die "the break expects exactly one line reading: $4 (found $n)"
    E_OLD="$4" E_NEW="$5" awk '$0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next } { print }' "$1" > "$2" || die "could not write $2"
  else
    n="$(E_FN="$fn" E_OLD="$4" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 } f && $0 == ENVIRON["E_OLD"] { n++ } f && $0 == "}" { f = 0 } END { print n + 0 }' "$1")"
    [ "$n" = "$m" ] || die "the break expects exactly $m line(s) in $fn reading: $4 (found $n)"
    E_FN="$fn" E_OLD="$4" E_NEW="$5" E_K="$k" awk 'index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
      f && $0 == ENVIRON["E_OLD"] { n++; if (n == ENVIRON["E_K"] + 0) { print ENVIRON["E_NEW"]; next } }
      f && $0 == "}" { f = 0 } { print }' "$1" > "$2" || die "could not write $2"
  fi
  n="$(diff "$1" "$2" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines, not one"
  chmod 0755 "$2"
}

# The lines a case failed on, as the case script prints them under its FAIL
# line: every "      - " line up to the next case.
fail_lines() {                           # <output file> <case id>
  E_C="$2" awk '
    $1 == "FAIL" && $2 == ENVIRON["E_C"] { f = 1; next }
    f && ($1 == "ok" || $1 == "FAIL" || $1 == "known") { f = 0 }
    f && index($0, "      - ") == 1 { print }' "$1"
}

# --check: every break still applies to this tree's CLI and leaves a script
# bash can read. No engine is asked and nothing outside a temporary directory
# is written, so it runs anywhere, the unit suite included. It proves the
# table is in step with bin/cleat. It proves no bite.
if [ "$OPT_CHECK" = 1 ]; then
  [ -f "$CLI" ] || die "no CLI at $CLI"
  CHK="$(mktemp -d "${TMPDIR:-/tmp}/owned-bites-check.XXXXXX")" || die "cannot make a temporary directory"
  trap 'rm -rf "$CHK"' EXIT
  n=0
  while IFS='~' read -r name cases must fn old new why; do
    [ -n "$name" ] || continue
    [ "$must" = FAIL ] || die "the break $name asks for an ending this script does not know: $must"
    [ -n "$why" ] || die "the break $name names no text its case must fail on"
    bash "$OWNED" --list | grep -q "^$cases  " || die "the break $name names a case the case script does not list: $cases"
    grep -qF -- "$why" "$OWNED" || die "the break $name must fail on a text the case script never prints: $why"
    break_line "$CLI" "$CHK/cleat" "$fn" "$old" "$new"
    bash -n "$CHK/cleat" 2>/dev/null || die "the break $name leaves a script bash cannot read"
    n=$((n + 1))
    printf 'applies  %-46s %s\n' "$name" "$cases"
  done <<EOF
$BREAKS
EOF
  say ""
  say "PASS: $n breaks apply to $CLI, one line each"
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

N=0 N_BAD=0
while IFS='~' read -r name cases must fn old new why; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  [ -n "$why" ] || die "the break $name names no text its case must fail on"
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
    if [ "$ok" = 1 ] && ! fail_lines "$out" "$c" | grep -qF -- "$why"; then
      ok=0
      printf 'NO BITE %-45s %s ended FAIL, but on no line that holds: %s\n' "$name" "$c" "$why"
      fail_lines "$out" "$c" | cut -c1-220
    elif [ "$ok" = 1 ]; then
      printf 'bites  %-46s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-70)"
      fail_lines "$out" "$c" | grep -F -- "$why" | head -n 1 | cut -c1-220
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
