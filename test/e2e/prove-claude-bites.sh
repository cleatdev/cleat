#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-claude-bites.sh: proves that egress-claude.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the cases that line exists for against each copy and checks each case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-claude-bites.sh --assume-validated
#
# Each break is one exact line, inside one named function or, for a setting
# the CLI declares outside any function, in the whole file ("(top)"). A
# refactor that moves the line stops this script with a message instead of
# proving nothing.
#
# One break is not a line of the CLI. Case C05 reads Claude Code itself: a
# deny of WebSearch in the project's settings takes the tool away. Cleat has
# no line in that. Its break ("(env)") hands the case a deny file that denies
# nothing, so the case must see that the tool is still there.
#
# C07 and C10 are known gaps: the product does not hold them as it ships and
# the cases say so. C07 still has a break here, for the half of it that is
# strict: a host no finding names must fail it.
#
# The cases that need a real key (C20 to C24) have no break here. They have
# never run.
#
# --check makes every broken copy and runs nothing. It needs no engine, so the
# unit suite runs it on every leg: a line of the table that no longer matches
# the CLI is seen there and not only when somebody runs this in a bottle.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
CASES_SCRIPT="$SELF_DIR/egress-claude.sh"
CLI="$REPO/bin/cleat"

# name ~ cases ~ how each case must end ~ function ~ the whole old line ~ the whole new line
#   how it must end: FAIL.
#   function: a function of bin/cleat, (top) for the whole file, or (env) for
#   a variable handed to the case script, named in the old-line field.
breaks() {
  cat <<'BREAKS_END'
relay-address-wrong~C01,C04,C06~FAIL~(top)~_EGRESS_PROXY_URL="http://127.0.0.1:3128"~_EGRESS_PROXY_URL="http://127.0.0.1:3129"
telemetry-setting-dropped~C02,C07~FAIL~(top)~_EGRESS_PAIRED_ENV=(-e "DISABLE_TELEMETRY=1" -e "DISABLE_ERROR_REPORTING=1"~_EGRESS_PAIRED_ENV=(-e "DISABLE_ERROR_REPORTING=1"
node-switch-dropped~C03,C08~FAIL~(top)~  -e "NODE_USE_ENV_PROXY=1")~  )
report-says-nothing~C08~FAIL~_maybe_report_egress_denials~  [ -n "$rows" ] || return 0~  return 0
summary-loses-its-egress-row~C06~FAIL~_egress_summary_row~    echo -e "  ${DIM}Egress:${RESET}     ${BOLD}${_word}${RESET}  ${_tone}·  ${_desc}${RESET}"~    :
hook-not-made-with-the-box~C09~FAIL~cmd_run~    _inject_unsafe_rm_hook "$settings_overlay_dir/settings.json"~    :
hook-not-put-back~C09~FAIL~_refresh_settings_overlays~        _inject_unsafe_rm_hook "$settings_overlay_dir/settings.json"~        :
deny-that-denies-nothing~C05~FAIL~(env)~CLEAT_E2E_CLAUDE_DENY~{"permissions":{"deny":[]}}
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-claude-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,29p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-30s %-12s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

[ -f "$CLI" ] || die "no CLI at $CLI"
[ -f "$CASES_SCRIPT" ] || die "the case script is missing: $CASES_SCRIPT"
WORK="${CLEAT_E2E_CLAUDE_ROOT:-$HOME/.cleat-e2e-claude}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be absolute: $WORK" ;; esac
case "$WORK" in *[!A-Za-z0-9/._-]*) die "the work directory may hold only letters, digits, / . _ and -: $WORK" ;; esac
rm -rf "$WORK"
mkdir -p "$WORK" || die "cannot create $WORK"

# The copy of <src> with exactly one line changed: inside one function, or
# anywhere in the file when the function is (top).
break_line() {                           # <src> <dst> <function> <old line> <new line>
  local n
  n="$(E_FN="$3" E_OLD="$4" awk 'BEGIN { top = (ENVIRON["E_FN"] == "(top)"); f = top }
    !top && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { n++ }
    !top && f && $0 == "}" { f = 0 }
    END { print n + 0 }' "$1")"
  [ "$n" = 1 ] || die "the break expects exactly one line in $3 reading: $4 (found $n)"
  E_FN="$3" E_OLD="$4" E_NEW="$5" awk 'BEGIN { top = (ENVIRON["E_FN"] == "(top)"); f = top }
    !top && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next }
    !top && f && $0 == "}" { f = 0 }
    { print }' "$1" > "$2" || die "could not write $2"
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
  args=(--only "$cases")
  if [ "$OPT_CHECK" = 1 ]; then
    if [ "$fn" = "(env)" ]; then
      grep -q "$old" "$CASES_SCRIPT" || die "the case script no longer reads $old"
    else
      break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
      bash -n "$WORK/cleat-$name" 2>/dev/null || die "the broken copy for $name is not a script bash can read"
    fi
    printf 'breaks %-30s one line of %s, for %s\n' "$name" "$fn" "$cases"
    continue
  fi
  if [ "$fn" = "(env)" ]; then
    env "$old=$new" bash "$CASES_SCRIPT" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} "${args[@]}" > "$out" 2>&1 </dev/null
  else
    break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
    args+=(--cleat "$WORK/cleat-$name")
    bash "$CASES_SCRIPT" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} "${args[@]}" > "$out" 2>&1 </dev/null
  fi
  ok=1
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    line="$(grep -E "^(ok|FAIL|known|skip) +$c " "$out" | head -n 1)"
    one=1
    case "$must" in
      FAIL) case "$line" in FAIL*) ;; *) one=0 ;; esac ;;
      *) die "the break table asks for an ending this script does not know: $must" ;;
    esac
    if [ "$one" = 1 ]; then
      printf 'bites  %-30s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      grep -A2 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-200
    else
      ok=0
      printf 'NO BITE %-29s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
    fi
  done
  [ "$ok" = 1 ] || N_BAD=$((N_BAD + 1))
done <<EOF
$BREAKS
EOF

if [ "$OPT_CHECK" = 1 ]; then
  rm -rf "$WORK"
  say "PASS: $N breaks, each still one line of the CLI. Nothing was run."
  exit 0
fi
say ""
say "  logs: $WORK"
if [ "$N_BAD" = 0 ] && [ "$N" -gt 0 ]; then
  say "PASS: $N breaks, each caught by the cases it was made for"
  exit 0
fi
say "FAIL: $N_BAD of $N breaks were not caught"
exit 1
