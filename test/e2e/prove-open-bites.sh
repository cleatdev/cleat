#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-open-bites.sh: proves that open-owned.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the case that line exists for against each copy and checks the case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-open-bites.sh --assume-validated
#   ./test/e2e/prove-open-bites.sh --list     the breaks and their cases
#   ./test/e2e/prove-open-bites.sh --check    every break still applies to
#                                             bin/cleat (no engine is asked)
#
# Like open-owned.sh it stops boxes and the engine from outside cleat, so it
# runs only where /etc/cleat-e2e-owned-engine exists. Each break is one exact
# line inside one named function ("(top)" is a line outside every function,
# such as a line of the programs held in bash constants), so a refactor that
# moves the line stops this script with a message instead of proving nothing.
#
# A break counts as caught only when the case ends FAIL and one of the lines
# it failed on holds the text the row names. A case that fails for another
# reason (no network, a slow engine) proves nothing about the break. A case
# the host cannot make (open-owned.sh prints it as not run, such as OP03 and
# OP04 where the engine cannot be stopped for good or frozen) counts as not
# run on this host, apart from the bites and never as one.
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
OWNED="$SELF_DIR/open-owned.sh"
CLI="$REPO/bin/cleat"

# name ~ case ~ how the case must end ~ function ~ the whole old line ~ the whole new line ~ a text one of the failing lines must hold
#   how it must end: FAIL.
breaks() {
  cat <<'BREAKS_END'
caged-page-without-the-amber-line~OP01~FAIL~_open_show~    _open_say warn_sandbox "Box \"$box\" is caged. Its page runs in your browser, outside the cage."~    :~the caged box got no amber line
page-loses-a-byte~OP01~FAIL~(top)~        v = memoryview(d)~        v = memoryview(d[1:])~the body of the page through the forward
backstop-blind-to-a-stopped-box~OP02~FAIL~_open_backstop~      if [ "$out" != "true|$2" ]; then printf 'box-stopped'; fi~      :~the forward still stands 20 s after docker stop of its box
backstop-blind-to-a-gone-engine~OP03~FAIL~_open_backstop~    *) printf 'engine-gone' ;;~    *) ;;~the forward still stands 25 s after the engine stopped
no-handshake-bound~OP04~FAIL~(top)~        if k.rc is None and not k.answered and now - k.born >= HANDSHAKE:~        if False:~the client of a frozen engine was not reset within its bound
half-close-unbounded~OP05~FAIL~(top)~GRACE = '"$_OPEN_HALF_CLOSE_SECS"'~GRACE = 3600~in-box halves left in the box
first-session-closes~OP06~FAIL~_open_session_end_begin~  _box_has_attached_session "$1" "$2" && return 0~  :~the first session to end closed the forward while another ran
ports-of-copy-not-opened~OP07~FAIL~cmd_shell~  _cfg_open_ports "$box" || true~  :~the session printed no line of port 3060 of .cleat
ports-of-copy-ignored~OP07~FAIL~resolve_caps~    _CFG_PORTS="$_CFG_BOX_PORTS"~    _CFG_PORTS=""~the session printed no line of port 3060 of .cleat
port-not-up-said-nowhere~OP08~FAIL~_cfg_open_ports~      *) _ui_say warn "Port $bad of .cleat was not forwarded. cleat open $bad says why." ;;~      *) : ;;~no amber line named the port that could not come up
ports-of-caged-box-without-cage-line~OP08~FAIL~_cfg_open_ports~    [[ $c -eq 0 ]] || caged=1~    :~the cage lines of the caged box's ports
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-open-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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

# The reason under the row of a case that was not run, its folded rows joined.
not_run_why() {                          # <output file> <case id>
  E_C="$2" awk '
    $1 == "-" && $2 == ENVIRON["E_C"] { f = 1; next }
    f && index($0, "      ") != 1 { f = 0 }
    f { sub(/^ +/, ""); sub(/^not run: /, ""); t = t (t == "" ? "" : " ") $0 }
    END { print t }' "$1"
}
# How the case <id> ended in <output file> for the break <name>: one line,
# then status 0 for a bite, 3 for a case not run on this host, 1 for no bite.
judge_case() {                           # <output file> <id> <must> <name> <text>
  local out="$1" c="$2" must="$3" name="$4" why="$5" line
  line="$(grep -E "^(ok|FAIL|known|-) +$c " "$out" | head -n 1)"
  [ "$must" = FAIL ] || die "the break table asks for an ending this script does not know: $must"
  case "$line" in
    "- "*)
      printf 'not run %-45s %s %s\n' "$name" "$c" "$(not_run_why "$out" "$c" | cut -c1-160)"
      return 3 ;;
    FAIL*) ;;
    *)
      printf 'NO BITE %-45s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
      return 1 ;;
  esac
  if ! fail_lines "$out" "$c" | grep -qF -- "$why"; then
    printf 'NO BITE %-45s %s ended FAIL, but on no line that holds: %s\n' "$name" "$c" "$why"
    fail_lines "$out" "$c" | cut -c1-220
    return 1
  fi
  printf 'bites  %-46s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-70)"
  fail_lines "$out" "$c" | grep -F -- "$why" | head -n 1 | cut -c1-220
  return 0
}

# --check: every break still applies to this tree's CLI and leaves a script
# bash can read. No engine is asked and nothing outside a temporary directory
# is written, so it runs anywhere, the unit suite included. It proves the
# table is in step with bin/cleat. It proves no bite.
if [ "$OPT_CHECK" = 1 ]; then
  [ -f "$CLI" ] || die "no CLI at $CLI"
  CHK="$(mktemp -d "${TMPDIR:-/tmp}/open-bites-check.XXXXXX")" || die "cannot make a temporary directory"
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

[ -f /etc/cleat-e2e-owned-engine ] || die "refused: /etc/cleat-e2e-owned-engine is missing. See open-owned.sh."
[ -f "$CLI" ] || die "no CLI at $CLI"
[ -n "${HOME:-}" ] || die "HOME is not set"
WORK="${CLEAT_E2E_OPEN_ROOT:-$HOME/.cleat-e2e-open}-bites"
case "$WORK" in /*) ;; *) die "the work directory must be absolute: $WORK" ;; esac
rm -rf "$WORK"
mkdir -p "$WORK" || die "cannot create $WORK"

N=0 N_BAD=0 N_BIT=0 N_NOTRUN=0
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
  ok=1 notrun=0
  for c in $(printf '%s' "$cases" | tr ',' ' '); do
    jrc=0
    judge_case "$out" "$c" "$must" "$name" "$why" || jrc=$?
    case "$jrc" in 0) ;; 3) notrun=1 ;; *) ok=0 ;; esac
  done
  if [ "$ok" != 1 ]; then
    N_BAD=$((N_BAD + 1))
  elif [ "$notrun" = 1 ]; then
    N_NOTRUN=$((N_NOTRUN + 1))
  else
    N_BIT=$((N_BIT + 1))
  fi
  rm -rf "${WORK:?}/$name"
done <<EOF
$BREAKS
EOF

say ""
if [ "$N_BAD" = 0 ] && [ "$N" -gt 0 ]; then
  say "PASS: $N_BIT breaks, each caught by the case it was made for. $N_NOTRUN not run on this host"
  say "  logs: $WORK"
  exit 0
fi
say "FAIL: $N_BAD of $N breaks were not caught"
say "  logs: $WORK"
exit 1
