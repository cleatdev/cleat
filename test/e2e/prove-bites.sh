#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-bites.sh: proves that egress-real.sh fails when the product is
# broken. A harness that passes on a good tree says little until it has been
# seen to fail on a bad one.
#
#   ./test/e2e/prove-bites.sh
#
# It makes deliberately broken copies of bin/cleat, runs egress-real.sh against
# each through --cleat and checks that the run fails on the cases that should
# notice. Each break is one exact line of the source, so a refactor that moves
# the line stops this script with a message instead of proving nothing.
#
# It takes the same environment as egress-real.sh (CLEAT_E2E_ROOT and so on)
# and hands --assume-validated through. Everything it creates on the engine is
# created and removed by egress-real.sh, except one image: a gateway that
# writes no denial row, built here as cleat-mtval-gw-nolog and removed here.
#
# Written for bash 3.2 and BSD coreutils, like its neighbour.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
HARNESS="$SELF_DIR/egress-real.sh"
CLI="$REPO/bin/cleat"
GW_PY="$REPO/docker/gateway/gateway.py"
GW_MUT_IMAGE="cleat-mtval-gw-nolog"
MUT_LABEL="sh.cleat.e2e-mutant"

# name | cases to run | what must fail | what is broken
#   what must fail: case ids, or the word setup when the product itself must
#   refuse to build the cage.
BREAKS='
resolver-adds-host|E05|E05|the resolver adds a host nobody listed
box-on-a-network|E01,E30,E31|E01 E30 E31|the box is created with a network and the shape check of the CLI is blinded
box-on-a-network-gate-intact|E01|setup|the box is created with a network, the shape check left as it ships
denial-writes-no-row|E06,E20,E33|E06 E20 E33|the gateway refuses as before and writes no denial row
held-host-let-through|E83|E83|a host the pin holds is named as held and let through all the same
report-counts-old-rows|E24|E24|the session-end report counts what was denied before the session began
section-layer-dropped|E87|E87|the compose of the CLAUDE.md a box reads leaves the section for Claude out
section-names-no-docker|E87|E87|the section for Claude never names the docker capability a box was made with
section-switch-ignored|E87|E87|the switch in the global config leaves the section for Claude on
'

usage() {
  cat <<'EOF'
test/e2e/prove-bites.sh: prove egress-real.sh fails on a broken product.

  ./test/e2e/prove-bites.sh [options]

  --list               print the breaks and the cases that must catch each
  --only <names>       run a subset of the breaks (comma or space separated)
  --full               run every case against each break, not only the ones
                       that must fail. Slow: one full run per break
  --assume-validated   handed to egress-real.sh
  --help

The environment egress-real.sh reads (CLEAT_E2E_ROOT, CLEAT_E2E_CREATED_LOG,
CLEAT_E2E_ASSUME_VALIDATED) is read by the runs this script starts.
EOF
}

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-bites: %s\n' "$*" >&2; exit 2; }

OPT_LIST=0 OPT_FULL=0 OPT_ONLY="" PASS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --full) OPT_FULL=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS="--assume-validated" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done

NAMES=() ; ONLYS=() ; WANTS=() ; WHATS=()
while IFS='|' read -r b_name b_only b_want b_what; do
  [ -n "$b_name" ] || continue
  NAMES+=("$b_name"); ONLYS+=("$b_only"); WANTS+=("$b_want"); WHATS+=("$b_what")
done <<EOF
$BREAKS
EOF

if [ "$OPT_LIST" = 1 ]; then
  i=0
  while [ "$i" -lt "${#NAMES[@]}" ]; do
    printf '%-30s %s\n%-30s must fail: %s\n' "${NAMES[$i]}" "${WHATS[$i]}" "" "${WANTS[$i]}"
    i=$((i + 1))
  done
  exit 0
fi

OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"
for want in $OPT_ONLY; do
  found=0
  for b_name in "${NAMES[@]}"; do [ "$b_name" = "$want" ] && found=1; done
  [ "$found" = 1 ] || die "no such break: $want (see --list)"
done
selected() {
  [ -z "${OPT_ONLY// /}" ] && return 0
  case " $OPT_ONLY " in *" $1 "*) return 0 ;; esac
  return 1
}

[ -x "$HARNESS" ] || die "no harness at $HARNESS"
[ -f "$CLI" ] || die "no CLI at $CLI"
[ -f "$GW_PY" ] || die "no gateway source at $GW_PY"
command -v docker >/dev/null 2>&1 || die "docker is not on PATH"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cleat-e2e-bites.XXXXXX")" || die "cannot make a work directory"
BUILT_IMAGE=0
MADE=""

# Copies <src> to <dst> with one whole line replaced, and proves it was one.
break_line() {                           # <src> <dst> <the whole old line> <the whole new line>
  local n
  n="$(E2E_OLD="$3" awk '$0 == ENVIRON["E2E_OLD"] { n++ } END { print n + 0 }' "$1")"
  [ "$n" = 1 ] || die "this break no longer applies: ${1#"$REPO"/} has $n lines reading
    $3
  The source moved. Point the break at the line that does the same job now."
  E2E_OLD="$3" E2E_NEW="$4" awk '$0 == ENVIRON["E2E_OLD"] { print ENVIRON["E2E_NEW"]; next } { print }' "$1" > "$2.new" \
    || die "could not write $2"
  n="$(diff "$1" "$2.new" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines of ${1#"$REPO"/}, not one"
  mv "$2.new" "$2" || die "could not write $2"
  MADE="$MADE $2"
}

mutant_image_is_ours() {
  [ "$(docker image inspect "$GW_MUT_IMAGE" --format "{{index .Config.Labels \"$MUT_LABEL\"}}" 2>/dev/null || true)" = 1 ]
}

remove_mutant_image() {
  docker image inspect "$GW_MUT_IMAGE" >/dev/null 2>&1 || return 0
  if mutant_image_is_ours; then
    docker rmi "$GW_MUT_IMAGE" >/dev/null 2>&1 || say "  could not remove the image $GW_MUT_IMAGE: a container still uses it"
  fi
}

# The broken copy for one break, its path on stdout.
make_break() {                           # <name>
  local out="$WORK/cleat-$1" pinned
  case "$1" in
    resolver-adds-host)
      break_line "$CLI" "$out" \
        "  _EG_HOSTS=\"\$(printf '%s\\n%s\\n' \"\$_core\" \"\$_r_hosts\" | { grep -v '^\$' || true; } | LC_ALL=C sort -u)\"" \
        "  _EG_HOSTS=\"\$(printf '%s\\n%s\\ntelemetry.example.net\\n' \"\$_core\" \"\$_r_hosts\" | { grep -v '^\$' || true; } | LC_ALL=C sort -u)\"" ;;
    box-on-a-network-gate-intact)
      break_line "$CLI" "$out" \
        '    egress_args=(--network none --cap-drop "$_EGRESS_BOX_CAPDROP")' \
        '    egress_args=(--cap-drop "$_EGRESS_BOX_CAPDROP")' ;;
    box-on-a-network)
      break_line "$CLI" "$out.1" \
        '    egress_args=(--network none --cap-drop "$_EGRESS_BOX_CAPDROP")' \
        '    egress_args=(--cap-drop "$_EGRESS_BOX_CAPDROP")'
      break_line "$out.1" "$out.2" '  if [ "$_v" != none ]; then' '  if false; then'
      break_line "$out.2" "$out" '  if [ "$_v" != "none " ]; then' '  if false; then' ;;
    denial-writes-no-row)
      pinned="$(sed -n 's/^_GATEWAY_IMAGE="\(.*\)"$/\1/p' "$CLI" | head -n 1)"
      [ -n "$pinned" ] || die "could not read _GATEWAY_IMAGE from the CLI"
      if docker image inspect "$GW_MUT_IMAGE" >/dev/null 2>&1 && ! mutant_image_is_ours; then
        die "an image named $GW_MUT_IMAGE exists and is not this script's. It was left alone and nothing ran."
      fi
      mkdir -p "$WORK/gw" || die "cannot create $WORK/gw"
      break_line "$GW_PY" "$WORK/gw/gateway.py" \
        '            os.write(self.dfd, row)' \
        '            pass'
      printf 'FROM %s\nCOPY gateway.py /usr/local/lib/cleat-gw/gateway.py\nLABEL %s=1\n' "$pinned" "$MUT_LABEL" > "$WORK/gw/Dockerfile"
      MADE="$MADE $WORK/gw/Dockerfile"
      if ! docker build -t "$GW_MUT_IMAGE" "$WORK/gw" > "$WORK/gw-build.log" 2>&1; then
        tail -n 12 "$WORK/gw-build.log" >&2
        die "could not build the broken gateway image"
      fi
      BUILT_IMAGE=1
      if [ -n "${CLEAT_E2E_CREATED_LOG:-}" ]; then
        printf '%s prove-bites: image %s (a gateway that writes no denial row, FROM the pinned gateway image, removed when its run ends)\n' \
          "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$GW_MUT_IMAGE" >> "$CLEAT_E2E_CREATED_LOG" 2>/dev/null || true
      fi
      break_line "$CLI" "$out" "_GATEWAY_IMAGE=\"$pinned\"" "_GATEWAY_IMAGE=\"$GW_MUT_IMAGE\"" ;;
    held-host-let-through)
      break_line "$CLI" "$out" \
        '  if [ -n "$_EG_HELD" ]; then _EG_HOSTS="$(_egress_subtract "$_EG_HOSTS" "$_EG_HELD")"; fi' \
        '  :' ;;
    report-counts-old-rows)
      break_line "$CLI" "$out" \
        '  off="$(_egress_denials_window "$gw" "$mark_gen:$mark_off" "$copy")"' \
        '  off=0' ;;
    section-layer-dropped)
      break_line "$CLI" "$out" \
        '  _cleat_section_layer "$kit_dir" >> "$kit_dir/CLAUDE.md"' \
        '  :' ;;
    section-names-no-docker)
      break_line "$CLI" "$out" \
        '  if _cleat_section_has_docker "$_EMD_DESTS" "$ws"; then docker=1; fi' \
        '  :' ;;
    section-switch-ignored)
      break_line "$CLI" "$out" \
        '  [[ "$v" != off ]]' \
        '  true' ;;
    *) die "no recipe for the break $1" ;;
  esac
  chmod 0755 "$out"
}

# egress-real.sh keeps the copy of the CLI it tested under its sandbox root.
# After a run of this script that copy is a broken one. It goes, so nobody
# picks it up by hand afterwards. Only under a root egress-real.sh marked.
RAN_HARNESS=0
drop_broken_copy() {
  local root="${CLEAT_E2E_ROOT:-${HOME:-}/.cleat-e2e}" f
  [ "$RAN_HARNESS" = 1 ] || return 0
  root="${root%/}"
  case "$root" in /*) ;; *) return 0 ;; esac
  [ -f "$root/.cleat-e2e-root" ] && [ ! -L "$root" ] || return 0
  for f in "$root"/cli/bin/cleat "$root"/cli/bin/cleat-*; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then rm -f "$f"; fi
  done
}

on_exit() {
  local rc=$? f
  trap - EXIT INT TERM HUP
  if [ "$BUILT_IMAGE" = 1 ]; then remove_mutant_image; fi
  # The broken copies go. The outputs of the runs stay for reading.
  for f in $MADE; do
    case "$f" in "$WORK"/*) rm -f "$f" ;; esac
  done
  rmdir "$WORK/gw" 2>/dev/null
  drop_broken_copy
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

say "egress-real.sh against deliberately broken copies of the CLI"
say "  tree      $REPO"
say "  outputs   $WORK"
say ""

N_CAUGHT=0 N_MISSED=0 N_RUN=0
MISSED=""
i=0
while [ "$i" -lt "${#NAMES[@]}" ]; do
  name="${NAMES[$i]}"; only="${ONLYS[$i]}"; wants="${WANTS[$i]}"; what="${WHATS[$i]}"
  i=$((i + 1))
  selected "$name" || continue
  N_RUN=$((N_RUN + 1))
  t0=$SECONDS
  make_break "$name"
  out="$WORK/$name.out"
  RAN_HARNESS=1
  if [ "$OPT_FULL" = 1 ]; then
    # shellcheck disable=SC2086
    "$HARNESS" --cleat "$WORK/cleat-$name" $PASS > "$out" 2>&1
  else
    # shellcheck disable=SC2086
    "$HARNESS" --cleat "$WORK/cleat-$name" --only "$only" $PASS > "$out" 2>&1
  fi
  rc=$?
  if [ "$name" = denial-writes-no-row ]; then remove_mutant_image; BUILT_IMAGE=0; fi
  if [ "$rc" != 0 ] && [ "$rc" != 1 ]; then
    say "NOT RUN $name: egress-real.sh stopped before it could judge (exit status $rc)"
    tail -n 6 "$out" | sed 's/^/        | /'
    exit 2
  fi
  missing=""
  for w in $wants; do
    if [ "$w" = setup ]; then
      grep -q '^FAIL  *setup ' "$out" || missing="$missing setup"
    else
      grep -q "^FAIL  *$w " "$out" || missing="$missing $w"
    fi
  done
  failed="$(sed -n 's/^FAIL  *\([A-Za-z0-9]*\) .*/\1/p' "$out" | tr '\n' ' ')"
  left=0
  grep -q 'nothing of this run is left' "$out" || left=1
  if [ "$rc" = 1 ] && [ -z "$missing" ] && [ "$left" = 0 ]; then
    N_CAUGHT=$((N_CAUGHT + 1))
    printf 'caught  %-30s %3ss  %s\n' "$name" "$((SECONDS - t0))" "$what"
    printf '        failed: %s\n' "${failed% }"
  else
    N_MISSED=$((N_MISSED + 1)); MISSED="$MISSED $name"
    printf 'MISSED  %-30s %3ss  %s\n' "$name" "$((SECONDS - t0))" "$what"
    [ "$rc" = 1 ] || say "        egress-real.sh exited $rc on a broken CLI"
    [ -z "$missing" ] || say "        did not fail:$missing (failed: ${failed:-nothing})"
    [ "$left" = 0 ] || say "        the run did not report a clean teardown"
    say "        output: $out"
  fi
done

say ""
if [ "$N_RUN" = 0 ]; then
  die "nothing ran"
fi
if [ "$N_MISSED" = 0 ]; then
  say "PASS: every broken copy was caught ($N_CAUGHT of $N_RUN). Outputs: $WORK"
  exit 0
fi
say "FAIL: $N_MISSED of $N_RUN broken copies went unnoticed:$MISSED. Outputs: $WORK"
exit 1
