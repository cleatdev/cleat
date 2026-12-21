# Shared by test/unit/trust.bats and test/unit/door.bats: a test that
# judges the cost of a piece of work by the host it runs on, never by
# seconds of one machine. Loaded after ../setup.

# ── A host compared with itself ─────────────────────────────────────────────
# A test that says "this does not grow faster than its input" no longer
# trusts a number of seconds chosen on one machine. A bound of 25 s was too
# tight for a macOS runner (68 s for a frame a Linux runner built in 10) and
# too loose for a fast Linux runner, where two slow mutants ended inside
# their bounds (the CI run of 2026-12-21). Each such test times on the host
# it runs on and judges by a comparison the host's speed cancels out of.
#
# _lin_within: the same operation at a size and at k times that size. The
# larger may take at most _LIN_RATIO times the smaller. Where k is 10 the
# allowance is 30: linear work takes about ten times, less where a fixed
# cost counts, so a slow or loaded run has room of three. The square of ten
# times a size is a hundred times, the cube a thousand. A whole launch
# has a fixed cost (a launch of an empty line), so it is timed against a
# launch of a line a hundredth as long and may take 25 times that (see
# _launch_within for the numbers of three hosts). The fixed cost is most
# of the smaller and linear work stays under twenty. A reader that costs
# the square or the cube of the line is still cheap at a hundredth and far
# past it at the whole. A mutant must show at least twice
# the allowance: the larger run is killed there, so a mutant never runs
# long. A measure under a floor of this host (_LIN_REF, a fixed piece of
# shell work timed first) counts as the floor, so a few milliseconds of
# noise are never judged.
#
# _lin_ref_within: where the fault is a cost a line and not a growth (a
# subshell for each line of a list), the operation may take at most a
# multiple of _LIN_REF on this host.
#
# Every run has a ceiling of its own: the smaller 60 s, the larger twice
# what it may take (at least 3 s) and never past 240 s, after which it is
# killed and the test fails. A healthy macOS runner took 68 s for the
# longest of them. A stall of the host inside one short run must not move
# the verdict: the smaller is the least of three runs and a larger over
# its allowance but under its ceiling runs once more, the lesser judged.
_LIN_RATIO=30

# Milliseconds by the clock of this host.
_lin_ms() {
  local t
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    t="${EPOCHREALTIME/[.,]/}"
    printf '%s' "${t:0:$(( ${#t} - 3 ))}"
  elif command -v perl > /dev/null 2>&1; then
    perl -MTime::HiRes=time -e 'printf "%d", time * 1000'
  else
    python3 -c 'import time; print(int(time.time() * 1000))'
  fi
}

# The floor of this host into _LIN_REF, in milliseconds: a loop of 20000
# passes of the shell, the least of three tries, never under 1.
_lin_ref() {
  local a b i k best=""
  for k in 1 2 3; do
    a="$(_lin_ms)"
    i=0
    while [[ $i -lt 20000 ]]; do i=$(( i + 1 )); done
    b="$(_lin_ms)"
    if [[ -z "$best" || $(( b - a )) -lt $best ]]; then best=$(( b - a )); fi
  done
  [[ $best -ge 1 ]] || best=1
  _LIN_REF="$best"
}

# <command> in a child with the debug trap of bats off (it costs each
# command of a walk fifty times over), its milliseconds in <mark>. Past
# <ceiling> milliseconds, counted in polls of 0.1 s (a slow host only makes
# them longer), the child and all under it are killed by process id and
# the call fails.
_lin_run() {                             # <ceiling ms> <mark> <command>...
  local cap="$1" mark="$2" pid n=0 kids k
  shift 2
  rm -f "$mark" "$mark.tmp"
  (
    trap - DEBUG
    set +T
    _LIN_A="$(_lin_ms)"
    "$@"
    _LIN_B="$(_lin_ms)"
    printf '%s\n' "$(( _LIN_B - _LIN_A ))" > "$mark.tmp"
    mv "$mark.tmp" "$mark"
  ) &
  pid=$!
  while [[ ! -f "$mark" && $n -lt $(( (cap + 99) / 100 )) ]]; do
    sleep 0.1
    n=$(( n + 1 ))
  done
  if [[ ! -f "$mark" ]]; then
    kids="$(ps -A -o pid=,ppid= | awk -v root="$pid" '
      { pp[$1] = $2 }
      END { for (p in pp) { q = p; n = 0
              while (q != root && q != "" && q > 1 && n < 50) { q = pp[q]; n++ }
              if (q == root && p != root) print p } }')"
    kill -KILL "$pid" 2>/dev/null || true
    for k in $kids; do kill -KILL "$k" 2>/dev/null || true; done
    wait "$pid" 2>/dev/null || true
    return 1
  fi
  wait "$pid" 2>/dev/null || true
}

# The ceiling of a larger run: <allowed> milliseconds twice, at least 3 s,
# at most 240 s. At least 3 s so that a stall of the host of a second in a
# healthy run ends under the ceiling and is run again (_lin_judged).
_lin_cap() {                             # <allowed ms>
  local q=$(( 2 * $1 ))
  [[ $q -ge 3000 ]] || q=3000
  [[ $q -le 240000 ]] || q=240000
  printf '%s' "$q"
}

# A larger run by _lin_run under <ceiling>. When it ended over <allowed>
# milliseconds but under its ceiling it runs once more and <mark> holds the
# lesser of the two: a mutant is over twice the allowance in both, a stall
# of the host seldom hits two runs. Fails as _lin_run does.
_lin_judged() {                          # <ceiling> <allowed> <mark> <command>...
  local cap="$1" allowed="$2" mark="$3" b
  shift 3
  _lin_run "$cap" "$mark" "$@" || return 1
  b="$(cat "$mark")"
  [[ $b -gt $allowed ]] || return 0
  _lin_run "$cap" "$mark" "$@" || { printf '%s\n' "$b" > "$mark"; return 0; }
  [[ $(cat "$mark") -le $b ]] || printf '%s\n' "$b" > "$mark"
}

# <runner> <input> [arg] at the smaller input and then at the larger, each
# in a child of its own. Prints nothing and succeeds when the larger took
# at most _LIN_RATIO times the smaller. Otherwise prints what grew how much
# and fails. LIN_TIMES names a file each judgement appends its numbers to,
# for a measurement.
_lin_within() {                          # <runner> <larger> <smaller> [arg]
  local s b q k what="${2##*/}${4:+ $4}"
  [[ -n "${_LIN_REF:-}" ]] || _lin_ref
  # The smaller is the least of three runs: a stall of the host in one of
  # them would raise the allowance of the larger and let a slow mutant
  # through. It costs a tenth or a hundredth of the larger.
  s=""
  for k in 1 2 3; do
    if ! _lin_run 60000 "$3.lin" "$1" "$3" "${4:-}"; then
      printf '%s: the smaller did not end within 60 s\n' "$what"
      return 1
    fi
    b="$(cat "$3.lin")"
    if [[ -z "$s" || $b -lt $s ]]; then s="$b"; fi
  done
  [[ $s -ge $_LIN_REF ]] || s="$_LIN_REF"
  q="$(_lin_cap $(( _LIN_RATIO * s )))"
  if ! _lin_judged "$q" $(( _LIN_RATIO * s )) "$2.lin" "$1" "$2" "${4:-}"; then
    if [[ -n "${LIN_TIMES:-}" ]]; then
      printf '%s %s %s over %s\n' "${BASH_VERSION%%(*}" "$what" "$s" "$q" >> "$LIN_TIMES"
    fi
    printf '%s: larger past %s ms, %sx the smaller (%s ms) or more, max %s\n' \
      "$what" "$q" $(( q / s )) "$s" "$_LIN_RATIO"
    return 1
  fi
  b="$(cat "$2.lin")"
  if [[ -n "${LIN_TIMES:-}" ]]; then
    printf '%s %s %s %s %s.%s\n' "${BASH_VERSION%%(*}" "$what" "$s" "$b" $(( b / s )) $(( b * 10 / s % 10 )) >> "$LIN_TIMES"
  fi
  if [[ $b -gt $(( _LIN_RATIO * s )) ]]; then
    printf '%s: larger %s ms, %s.%sx the smaller (%s ms), max %s\n' \
      "$what" "$b" $(( b / s )) $(( b * 10 / s % 10 )) "$s" "$_LIN_RATIO"
    return 1
  fi
}

# <runner> <input> [arg] in a child, judged against the floor of this host:
# at most <multiple> times _LIN_REF. Prints nothing and succeeds, or prints
# how long it took and fails.
_lin_ref_within() {                      # <runner> <input> <multiple> [arg]
  local b q what="${2##*/}${4:+ $4}"
  [[ -n "${_LIN_REF:-}" ]] || _lin_ref
  q="$(_lin_cap $(( $3 * _LIN_REF )))"
  if ! _lin_judged "$q" $(( $3 * _LIN_REF )) "$2.lin" "$1" "$2" "${4:-}"; then
    if [[ -n "${LIN_TIMES:-}" ]]; then
      printf '%s %s ref %s over %s\n' "${BASH_VERSION%%(*}" "$what" "$_LIN_REF" "$q" >> "$LIN_TIMES"
    fi
    printf '%s: past %s ms, %sx the floor (%s ms) or more, max %s\n' \
      "$what" "$q" $(( q / _LIN_REF )) "$_LIN_REF" "$3"
    return 1
  fi
  b="$(cat "$2.lin")"
  if [[ -n "${LIN_TIMES:-}" ]]; then
    printf '%s %s ref %s %s %s.%s\n' "${BASH_VERSION%%(*}" "$what" "$_LIN_REF" "$b" $(( b / _LIN_REF )) $(( b * 10 / _LIN_REF % 10 )) >> "$LIN_TIMES"
  fi
  if [[ $b -gt $(( $3 * _LIN_REF )) ]]; then
    printf '%s: took %s ms, %s.%sx the floor (%s ms), max %s\n' \
      "$what" "$b" $(( b / _LIN_REF )) $(( b * 10 / _LIN_REF % 10 )) "$_LIN_REF" "$3"
    return 1
  fi
}
