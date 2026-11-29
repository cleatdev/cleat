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
# A break counts only when the case fails ON THE LINE THE BREAK WAS MADE FOR.
# Every row names the words that line must hold. A broken copy that fails the
# case somewhere else (in its setup, on a timeout) is reported as NO BITE.
#
# Three assertions of the cases have no row. The three lines of the 403 body
# that want_reach reads beside the fix line (its first sentence, no outage, no
# authentication failure) are written by the gateway, whose image is pinned,
# so no line of bin/cleat breaks them.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours. NOT YET SHOWN:
# it has run under bash 5 in a Linux bottle only. Under bash 3.2 it has run as
# far as --list and its refusal (test/unit/e2e_bottle.bats).
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
ENGINE="$SELF_DIR/egress-engine.sh"
CLI="$REPO/bin/cleat"
REAL_DRIVER="$SELF_DIR/lib/engine-bottle.sh"

# name ~ cases ~ how each case must end ~ function ~ the whole old line ~ the whole new line ~ the words its failing line must hold
#   cases: one id, or several joined by commas. Then every one of them must
#   end that way and hold the words.
#   how it must end: FAIL.
#   the words: one text, or several joined by " && " that must all be there,
#   each on a line of its own among the lines the case printed under its FAIL.
breaks() {
  cat <<'BREAKS_END'
no-exit-line~G01~FAIL~exec_claude~        warn "Claude exited with code $rc"~        :~the session ended with neither an exit line nor Session ended
oom-on-any-exit~G01~FAIL~_maybe_explain_oom~  [[ "$oomkilled" == "true" || ( "$rc" == "137" && "$running" == "true" ) ]] || return 0~  :~after a quit: the session end says Out of memory
status-asks-a-dead-daemon~G02~FAIL~_egress_status_render~    if ! _daemon_up; then~    if false; then~egress status does not say Docker is not running
stopped-reads-orphaned~G03~FAIL~_egress_gateway_state~  is_running "$gw" || { printf stopped; return 0; }~  :~status does not name the state Docker holds
deny-saves-an-allow~G04~FAIL~_egress_cmd_edit~    if [[ "$verb" == allow ]]; then~    if true; then~example.com was denied while Docker was down and still answers
down-save-says-nothing~G04~FAIL~_egress_apply_unasked_line~  echo -e "    ${DIM}Docker did not answer, so no running box was given the change. If one is running:${RESET} ${BOLD}cleat egress reload${RESET}"~  :~the deny saved while down does not say so
summary-loses-its-egress-row~G04~FAIL~_egress_summary_row~    echo -e "  ${DIM}Egress:${RESET}     ${BOLD}${_word}${RESET}  ${_tone}·  ${_desc}${RESET}"~    :~the resume summary has no Egress row
resume-says-nothing~G04,G07,G09~FAIL~cmd_resume~  success "Session resumed"~  :~does not say Session resumed
relay-never-heard~G04,G07,G09~FAIL~_egress_shim_alive~  [ "$_age" -le "$_EGRESS_SHIM_STALE" ]~  false~says Shim not listening
down-says-nothing~G05~FAIL~_ensure_daemon~    error "Docker isn't running."~    :~cleat does not say Docker isn't running
orphan-reads-healthy~G06~FAIL~_egress_gateway_state~  is_running "$cname" || { printf orphaned; return 0; }~  :~status reads Gateway healthy while the box is down
resume-restarts-the-gateway~G07~FAIL~_egress_start_gateway~  if ! is_running "$gw"; then~  if docker restart "$gw" >/dev/null 2>&1; then~the resume replaced the gateway the daemon had started again
relay-dead-after-thaw~G08~FAIL~(driver)~~~status did not read Gateway healthy and Shim listening, from a beat after the thaw
relay-dead-in-the-night~G09~FAIL~(driver)~~~the morning status does not read Shim listening && requests failed outside every freeze and the ten seconds after it
remap-probe-unguarded~G10~FAIL~_wait_for_coder_remap~    got="$(docker exec "$cname" id -u coder 2>/dev/null)" || got=""~    got="$(docker exec "$cname" id -u coder 2>/dev/null)"~one failed read of the box (probe) as the session started and no session opened
remap-told-unguarded~G10~FAIL~_wait_for_coder_remap~    | sed -n 's/^HOST_UID=//p' | head -1)" || told=""~    | sed -n 's/^HOST_UID=//p' | head -1)"~one failed read of the box (told) as the session started and no session opened && cleat ended with exit 1 right after its launch summary and no line that says why
oom-on-any-137~G11~FAIL~_maybe_explain_oom~  [[ "$oomkilled" == "true" || ( "$rc" == "137" && "$running" == "true" ) ]] || return 0~  [[ "$oomkilled" == "true" || "$rc" == "137" ]] || return 0~stopped: the session end says Out of memory && killed: the session end says Out of memory
gate-does-not-wait~G12~FAIL~_egress_shim_note~      -1) ;;~      -1) break ;;~says Shim not listening, though the relay beat inside the gate's wait && no question of the gate was answered with a relay it had heard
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
while IFS='~' read -r name cases must fn old new words; do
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
  [ -n "$words" ] || die "the break $name names no words its failing line must hold"
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known) +$c " "$out" | head -n 1)"
    # What the case printed under its FAIL: one "      - " line per assertion
    # that did not hold.
    said="$(awk -v c="$c" '$1 == "FAIL" && $2 == c { f = 1; next } f && /^      full evidence:/ { exit } f && /^      - / { print }' "$out")"
    why=""
    c_ok=1
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; *) c_ok=0; why="$c must end $must and ended: ${line:-with no line}" ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    if [ "$c_ok" = 1 ]; then
      rest="$words"
      while [ -n "$rest" ]; do
        case "$rest" in
          *" && "*) w="${rest%% && *}"; rest="${rest#* && }" ;;
          *) w="$rest"; rest="" ;;
        esac
        printf '%s\n' "$said" | grep -qF -- "$w" || { c_ok=0; why="$c failed, but no failing line of it holds: $w"; }
      done
    fi
    if [ "$c_ok" = 1 ]; then
      printf 'bites  %-28s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      printf '%s\n' "$said" | cut -c1-200
    else
      ok=0
      printf 'NO BITE %-27s %s\n' "$name" "$why"
      printf '%s\n' "$said" | cut -c1-200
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
