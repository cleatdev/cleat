#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-engine-bites.sh: proves that egress-engine.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the case that line exists for against each copy and checks the case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-engine-bites.sh --assume-validated
#
# Like egress-engine.sh it stops and kills the Docker daemon, so it runs only
# where /etc/cleat-e2e-owned-engine exists. Each break is one exact line inside
# one named function, so a refactor that moves the line stops this script with
# a message instead of proving nothing.
#
# Two breaks are not a line of the CLI. relay-dead-after-thaw and
# relay-dead-in-the-night swap the engine driver for one that kills the box's
# relay for good after each freeze, which is what a sleep that broke the relay
# would look like. Each runs alone, so neither fails for what the other did.
#
# G04 says a deny saved while Docker was down is in force after the resume.
# Two things in the CLI each make that true alone: the policy is written
# before the gateway starts and its digest is compared after. So no one line
# of the resume breaks it, which a first try showed (the write skipped, the
# compare repaired it, the case stayed ok). The break here is on the save
# instead: a deny that saves an allow.
#
# G10 has no break here. It is a known gap: the product is broken as it ships
# and the case says so.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
ENGINE="$SELF_DIR/egress-engine.sh"
CLI="$REPO/bin/cleat"
REAL_DRIVER="$SELF_DIR/lib/engine-bottle.sh"

# name ~ case ~ how the case must end ~ function ~ the whole old line ~ the whole new line
#   how it must end: FAIL.
breaks() {
  cat <<'BREAKS_END'
no-exit-line~G01~FAIL~exec_claude~        warn "Claude exited with code $rc"~        :
oom-on-any-exit~G01~FAIL~_maybe_explain_oom~  [[ "$oomkilled" == "true" || ( "$rc" == "137" && "$running" == "true" ) ]] || return 0~  :
status-asks-a-dead-daemon~G02~FAIL~_egress_status_render~    if ! _daemon_up; then~    if false; then
stopped-reads-orphaned~G03~FAIL~_egress_gateway_state~  is_running "$gw" || { printf stopped; return 0; }~  :
deny-saves-an-allow~G04~FAIL~_egress_cmd_edit~    if [[ "$verb" == allow ]]; then~    if true; then
down-save-says-nothing~G04~FAIL~_egress_apply_unasked_line~  echo -e "    ${DIM}Docker did not answer, so no running box was given the change. If one is running:${RESET} ${BOLD}cleat egress reload${RESET}"~  :
summary-loses-its-egress-row~G04~FAIL~_egress_summary_row~    echo -e "  ${DIM}Egress:${RESET}     ${BOLD}${_word}${RESET}  ${_tone}·  ${_desc}${RESET}"~    :
down-says-nothing~G05~FAIL~_ensure_daemon~    error "Docker isn't running."~    :
orphan-reads-healthy~G06~FAIL~_egress_gateway_state~  is_running "$cname" || { printf orphaned; return 0; }~  :
resume-restarts-the-gateway~G07~FAIL~_egress_start_gateway~  if ! is_running "$gw"; then~  if docker restart "$gw" >/dev/null 2>&1; then
relay-dead-after-thaw~G08~FAIL~(driver)~~
relay-dead-in-the-night~G09~FAIL~(driver)~~
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-engine-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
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
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-28s %-8s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

[ -f /etc/cleat-e2e-owned-engine ] || die "refused: /etc/cleat-e2e-owned-engine is missing. See egress-engine.sh."
[ -f "$CLI" ] || die "no CLI at $CLI"
# The same question every run below asks first: does the engine hold a
# container that is not this script's? Asked here once, before a copy is made.
bash "$ENGINE" --check >/dev/null || exit 2
WORK="${CLEAT_E2E_ENGINE_ROOT:-$HOME/.cleat-e2e-engine}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be absolute: $WORK" ;; esac
rm -rf "$WORK"
mkdir -p "$WORK" || die "cannot create $WORK"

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

# The driver for the two relay breaks: the real one, then the relay of every
# caged box is killed, its supervisor first, so nothing starts it again. The
# box image has no pkill, so the shell's own kill walks /proc. The brackets
# keep the walk from matching the shell that runs it.
sabotage_driver() {                      # <path>
  {
    printf '#!/bin/bash\nREAL=%s\n' "$(printf '%q' "$REAL_DRIVER")"
    cat <<'DRIVER_END'
"$REAL" "$@"
rc=$?
if [ "${1:-}" = freeze ]; then
  for c in $(docker ps -q --filter label=sh.cleat.role=box); do
    docker exec -u 0 "$c" sh -c 'for n in 1 2; do for d in /proc/[0-9]*; do
      if tr "\0" " " < "$d/cmdline" 2>/dev/null | grep -q "[c]leat-egress-shim\|^[s]ocat "; then kill -KILL "${d#/proc/}" 2>/dev/null; fi
    done; done; exit 0' >/dev/null 2>&1
  done
fi
exit $rc
DRIVER_END
  } > "$1"
  chmod 0755 "$1"
}

N=0 N_BAD=0
while IFS='~' read -r name cases must fn old new; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  N=$((N + 1))
  out="$WORK/$name.out"
  args=(--only "$cases" --freeze-secs 20)
  if [ "$fn" = "(driver)" ]; then
    sabotage_driver "$WORK/driver-$name"
    args+=(--driver "$WORK/driver-$name")
  else
    break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
    args+=(--cleat "$WORK/cleat-$name")
  fi
  bash "$ENGINE" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} "${args[@]}" > "$out" 2>&1 </dev/null
  ok=1
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known) +$c " "$out" | head -n 1)"
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; *) ok=0 ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    if [ "$ok" = 1 ]; then
      printf 'bites  %-28s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      grep -A2 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-200
    else
      printf 'NO BITE %-27s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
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
