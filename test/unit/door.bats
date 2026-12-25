#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# The door (U1 and U2 of round T2): every file of a project that a box can
# write and Cleat reads as config is measured before the shell reads a line
# of it. A file over a limit is refused whole (bin/cleat, _door_within).
#
# Coverage:
#   1. The worst files that pass the door: each limit met exactly (65536
#      bytes, 1000 lines, a line of 2048 bytes, 32 box sections, the limits
#      of a script) with each hostile kind of byte, in each kind of section,
#      against an approved copy whose box sections the file drops and keeps.
#      A launch of a person at 30x80, a launch off a terminal, a readonly
#      resolve, cleat trust and cleat trust --show each end inside what
#      the host they run on allows (_door_ends).
#      Each worst file is also laid by cleat trust and --show in a window
#      of 10x20 and of 60x200. A launch asks in one of 60x200. Four
#      more shapes of each kind: 32 lines that name a script, one in
#      each box setup section, whose scripts fill the bytes all the
#      scripts of a config may hold together, the same with a script of
#      its own a section and the file filled to its limits with setup
#      lines of the kind, an approved copy of 32 own setup sections all
#      dropped under one bare setup at the limits (a payload is laid
#      once) and long lists of names and excludes against an approved
#      copy of others (lists compared in one pass). The kinds of round H:
#      a file of ports of the kind in [ports] and 31 box sections against
#      an approved copy of ports and the rm capability, a file of origin
#      lines of the kind in [browser] (at most 64 of them are parsed).
#   2. A file a bound over each limit is refused in under a second, the
#      largest at a tenth of a read of it on the host it runs on.
#   3. The measure itself on hostile bytes: a NUL, a long line, no final
#      newline, CRLF, a link, a FIFO.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../lib/lin_common"

setup() {
  _common_setup
  unset CLEAT_TRUST_PROJECT
  source_cli
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  CLEAT_TRUST_FILE="$CLEAT_CONFIG_DIR/trust"
  mkdir -p "$CLEAT_CONFIG_DIR"
  # The env capability can be on, so the host variables of an env file
  # are asked about and shown.
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
}

teardown() { _common_teardown; }

# What a command over a worst file may take on this host: 28 times a read of
# the kind's largest file (_door_yard, _door_ends). A ceiling of 19.6 s for
# every host stood here before. A healthy command went over it once on a
# loaded host. On the machine of the rounds at
# a load of 33 the slowest command was 12.3 times that read on bash 5.2 and
# 14.8 on bash 3.2.57 (cleat trust of ownscripts). A cleat trust that lays the
# payload again for each dropped box (t2f1_b1_payload_laid_again) took 57 and
# 90 times it. A read of 0.7 s allows what the fixed ceiling did.
_DOOR_RATIO=28

# One unit of each hostile kind of byte, as bytes.
_door_unit() {                           # <kind>
  case "$1" in
    spaces) printf ' ' ;;
    tabs) printf '\t' ;;
    cr) printf '\r' ;;
    backslash) printf '\\' ;;
    c1) printf '\302\233' ;;
    marks) printf '\342\200\256' ;;
    nested) printf '\342\342\200\256\200\256' ;;
    wide) printf '\344\270\255' ;;
    combining) printf 'e\314\201' ;;
    word) printf 'a' ;;
    bom) printf '\357\273\277' ;;
  esac
}

_DOOR_KINDS="spaces tabs cr backslash c1 marks nested wide combining word bom"

# A line of exactly <len> bytes with its newline: <prefix>, then 'a' to
# make up what whole units cannot, then <unit> repeated. The unit goes
# last, so a run of blanks stays at the end of the line.
_door_line() {                           # <prefix> <unit> <len>
  local LC_ALL=C p="$1" u="$2" n s r
  n=$(( $3 - 1 - ${#p} ))
  s="$u"
  while [[ ${#s} -lt $n ]]; do s="$s$s"; done
  r=$(( n % ${#u} ))
  s="${s:0:$(( n - r ))}"
  printf '%s' "$p"
  [[ $r -eq 0 ]] || printf 'a%.0s' $(seq 1 "$r")
  printf '%s\n' "$s"
}

# The approved copy every worst file is a change of: 16 box sections the
# file keeps and 16 it drops.
_door_copy() {                           # <project>
  local i
  {
    printf '[caps]\ngit\n'
    for i in $(seq 1 16); do printf '[box.k%s.caps]\ngit\n' "$i"; done
    for i in $(seq 1 16); do printf '[box.d%s.caps]\ngit\n' "$i"; done
  } > "$1/.cleat"
  printf 'DOOR_OLD\n' > "$1/.cleat.env"
  approve_cleat "$1"
}

# Shape long: a .cleat of exactly 65536 bytes, 32 box sections and lines of
# 2048 bytes in every kind of section, an env file of exactly 65536 bytes in
# lines of 2048 and a script of exactly 65536 bytes in lines of 4096.
# Shape many: 1000 lines and 65536 bytes in each config file, 2000 lines
# and 65536 bytes in the script.
_door_files() {                          # <project> <kind> <long|many>
  local p="$1" u fixed i n left each extra len
  u="$(_door_unit "$2")"
  {
    printf '[caps]\ngit\n'
    if [[ "$3" == long ]]; then
      _door_line "" "$u" 2049
      printf '[resources]\n'
      _door_line "memory = " "$u" 2049
      printf '[fork]\n'
      _door_line "exclude = " "$u" 2049
    else
      for i in $(seq 1 100); do _door_line "" "$u" 20; done
      printf '[resources]\nmemory = 8g\n'
      printf '[fork]\n'
      for i in $(seq 1 200); do _door_line "exclude = x$i" "$u" 40; done
    fi
    # Box sections: k1 to k16 kept from the copy (k1 with a line of the
    # kind), n1 to n16 new, d1 to d16 of the copy dropped.
    printf '[box.k1.caps]\ngit\n'
    if [[ "$3" == long ]]; then _door_line "" "$u" 2049; else _door_line "" "$u" 20; fi
    for i in $(seq 2 16); do printf '[box.k%s.caps]\ngit\n' "$i"; done
    for i in $(seq 1 16); do printf '[box.n%s.fork]\n' "$i"; _door_line "exclude = n$i" "$u" 24; done
    printf '[setup]\nscript ./s.sh\n'
  } > "$p/.cleat.head"
  # The setup lines fill the file to its limits exactly.
  fixed="$(wc -c < "$p/.cleat.head" | tr -d ' ')"
  left=$(( 65536 - fixed ))
  if [[ "$3" == long ]]; then
    {
      cat "$p/.cleat.head"
      while [[ $left -gt 2049 ]]; do _door_line "echo " "$u" 2049; left=$(( left - 2049 )); done
      [[ $left -lt 8 ]] || _door_line "echo " "$u" "$left"
    } > "$p/.cleat"
  else
    n=$(( 1000 - $(wc -l < "$p/.cleat.head" | tr -d ' ') ))
    each=$(( left / n ))
    extra=$(( left % n ))
    {
      cat "$p/.cleat.head"
      for i in $(seq 1 "$n"); do
        len=$each
        [[ $i -gt $extra ]] || len=$(( each + 1 ))
        _door_line "echo " "$u" "$len"
      done
    } > "$p/.cleat"
  fi
  rm -f "$p/.cleat.head"
  # The env file: bare names and values of the kind.
  {
    if [[ "$3" == long ]]; then
      for i in $(seq 1 31); do printf 'DOOR_N%s\n' "$i"; _door_line "DOOR_V$i=" "$u" 2049; done
    else
      for i in $(seq 1 500); do printf 'DOOR_N%s\n' "$i"; done
    fi
  } > "$p/.cleat.env"
  fixed="$(wc -c < "$p/.cleat.env" | tr -d ' ')"
  left=$(( 65536 - fixed ))
  if [[ "$3" == long ]]; then
    [[ $left -lt 12 ]] || _door_line "DOOR_W=" "$u" "$left" >> "$p/.cleat.env"
  else
    n=$(( 1000 - $(wc -l < "$p/.cleat.env" | tr -d ' ') ))
    each=$(( left / n ))
    extra=$(( left % n ))
    for i in $(seq 1 "$n"); do
      len=$each
      [[ $i -gt $extra ]] || len=$(( each + 1 ))
      _door_line "DOOR_V$i=" "$u" "$len"
    done >> "$p/.cleat.env"
  fi
  _door_script "$p" "$u" "$3"
}

# The script of the worst files: exactly 65536 bytes, in lines of 4096
# (long) or in 2000 lines (many).
_door_script() {                         # <project> <unit> <long|many>
  local i each extra len
  if [[ "$3" == long ]]; then
    for i in $(seq 1 16); do _door_line "echo " "$2" 4096; done > "$1/s.sh"
  else
    each=$(( 65536 / 2000 ))
    extra=$(( 65536 % 2000 ))
    for i in $(seq 1 2000); do
      len=$each
      [[ $i -gt $extra ]] || len=$(( each + 1 ))
      _door_line "echo " "$2" "$len"
    done > "$1/s.sh"
  fi
}

# Four shapes more of a kind, each inside every limit of the door.
# scripts: a project first seen whose .cleat names a script in each of 32
# box setup sections, a script of one line of 2048 bytes of the kind: the
# lines that name a script and the bytes of the scripts together both met
# (932 lines naming a script of 8 bytes held every command near 20 s
# before the door counted them). ownscripts: against the approved copy
# of _door_copy, each of 32 box setup sections names a script of its own
# of 64 lines and 2048 bytes of the kind. Short setup lines of the
# kind fill the file to 1000 lines and 65536 bytes (F6 of round T2's last
# check, slower than scripts). dropmul: an approved copy of 32 own setup
# sections, all dropped by a file whose bare [setup] fills it to 65536
# bytes with lines of the kind. lists: an approved copy of 450 excludes
# and 990 host variable names against a file and an env file of 450 other
# excludes of the kind and 990 other names of 58 bytes.
# The kinds of round H, each filling a file to 1000 lines and 65536 bytes:
# ports: [ports] and 31 box sections of ports of lines that begin with a
# port and go on with bytes of the kind, against an approved copy of ports
# and the rm capability. origins: [browser] of origin lines of the kind,
# each a value the parser of a host takes (at most 64 are parsed).
_door_more() {                           # <project> <kind> <scripts|ownscripts|dropmul|lists|ports|origins>
  local p="$1" u i fixed left n each extra len
  u="$(_door_unit "$2")"
  case "$3" in
    ports|origins)
      if [[ "$3" == ports ]]; then
        printf '[caps]\ngit\neven-more-dangerous\n[ports]\n3000\n' > "$p/.cleat"
        for i in $(seq 1 31); do printf '[box.b%s.ports]\n%s\n' "$i" $(( 3000 + i )); done >> "$p/.cleat"
        ( _is_interactive() { return 0; }
          _cfg_snapshot "$p" && _cfg_payloads "$_CFG_SNAP" "$p" && _cfg_approve "$p" PSH
          _cfg_snap_drop )
        printf '[caps]\ngit\n[ports]\n' > "$p/.cleat"
      else
        printf '[caps]\ngit\n' > "$p/.cleat"
        approve_cleat "$p"
        printf '[caps]\ngit\n[browser]\n' > "$p/.cleat"
      fi
      fixed="$(wc -c < "$p/.cleat" | tr -d ' ')"
      left=$(( 65536 - fixed ))
      n=$(( 1000 - $(wc -l < "$p/.cleat" | tr -d ' ') ))
      if [[ "$3" == ports ]]; then n=$(( n - 31 )); left=$(( left - 31 * 16 )); fi
      each=$(( left / n ))
      extra=$(( left % n ))
      for i in $(seq 1 "$n"); do
        len=$each
        [[ $i -gt $extra ]] || len=$(( each + 1 ))
        if [[ "$3" == ports ]]; then
          _door_line "$(( 1000 + i % 9000 ))" "$u" "$len"
          # 31 box sections of ports among the lines.
          if [[ $(( i % 30 )) -eq 0 && $(( i / 30 )) -le 31 ]]; then printf '[box.b%02d.ports]\n' $(( i / 30 )); fi
        else
          _door_line "origin = h$i." "$u" "$len"
        fi
      done >> "$p/.cleat" ;;
    ownscripts)
      _door_copy "$p"
      {
        printf '[caps]\ngit\n'
        for i in $(seq 1 32); do printf '[box.b%s.setup]\nscript ./e%s.sh\n' "$i" "$i"; done
        printf '[setup]\n'
      } > "$p/.cleat"
      fixed="$(wc -c < "$p/.cleat" | tr -d ' ')"
      left=$(( 65536 - fixed ))
      n=$(( 1000 - $(wc -l < "$p/.cleat" | tr -d ' ') ))
      each=$(( left / n ))
      extra=$(( left % n ))
      for i in $(seq 1 "$n"); do
        len=$each
        [[ $i -gt $extra ]] || len=$(( each + 1 ))
        _door_line "echo " "$u" "$len"
      done >> "$p/.cleat"
      for i in $(seq 1 64); do _door_line "echo " "$u" 32; done > "$p/e1.sh"
      for i in $(seq 2 32); do cp "$p/e1.sh" "$p/e$i.sh"; done ;;
    scripts)
      {
        printf '[caps]\ngit\n'
        for i in $(seq 1 32); do printf '[box.b%s.setup]\nscript ./e.sh\n' "$i"; done
      } > "$p/.cleat"
      _door_line "echo " "$u" 2048 > "$p/e.sh" ;;
    dropmul)
      { printf '[caps]\ngit\n'; for i in $(seq 1 32); do printf '[box.b%s.setup]\necho own %s\n' "$i" "$i"; done; } > "$p/.cleat"
      approve_cleat "$p"
      printf '[caps]\ngit\n[setup]\n' > "$p/.cleat"
      fixed="$(wc -c < "$p/.cleat" | tr -d ' ')"
      left=$(( 65536 - fixed ))
      {
        while [[ $left -gt 2049 ]]; do _door_line "echo " "$u" 2049; left=$(( left - 2049 )); done
        [[ $left -lt 8 ]] || _door_line "echo " "$u" "$left"
      } >> "$p/.cleat" ;;
    lists)
      { printf '[caps]\ngit\n[fork]\n'; for i in $(seq 1 450); do _door_line "exclude = old$i" "$u" 60; done; } > "$p/.cleat"
      for i in $(seq 1 990); do printf 'DOOR_OLD_NAME_%044d\n' "$i"; done > "$p/.cleat.env"
      approve_cleat "$p"
      { printf '[caps]\ngit\n[fork]\n'; for i in $(seq 1 450); do _door_line "exclude = new$i" "$u" 60; done; } > "$p/.cleat"
      for i in $(seq 1 990); do printf 'DOOR_NEW_NAME_%044d\n' "$i"; done > "$p/.cleat.env" ;;
  esac
}

# One command of <project>, its output in <project>.<how>.out.
# <how> is launch (a person at 30x80), offterm, readonly, trust (a person
# who answers no) or show.
_door_command() {                        # <project> <how>
  local out="$1.$2.out"
  rm -f "$out"
  _term_size() { printf '%s' "${DOOR_SIZE:-30 80}"; }
  case "$2" in
    launch) _is_interactive() { return 0; }; _is_tty() { return 0; }
      resolve_caps "$1" <<< "n" > "$out" 2>&1 || true ;;
    offterm) _is_interactive() { return 1; }; _is_tty() { return 1; }
      resolve_caps "$1" < /dev/null > "$out" 2>&1 || true ;;
    readonly) resolve_caps "$1" readonly < /dev/null > "$out" 2>&1 || true ;;
    trust) _is_interactive() { return 0; }; _is_tty() { return 0; }
      ( cmd_trust "$1" ) <<< "n" > "$out" 2>&1 || true ;;
    show) _is_interactive() { return 0; }; _is_tty() { return 0; }
      ( cmd_trust --show "$1" ) < /dev/null > "$out" 2>&1 || true ;;
  esac
}

# The yard of the worst files of a kind: a read by _cfg_canon of its largest
# file, the project of the shape many (1000 lines and 65536 bytes), its
# milliseconds and the floor of the host into <project>.yard. As in
# _door_refused_by_host. What the read itself may cost is held by trust.bats
# (longread). Prints nothing and succeeds, or says what it did not do.
_door_yard() {                           # <project>
  [[ -n "${_LIN_REF:-}" ]] || _lin_ref
  if ! _lin_run 120000 "$1.canon.lin" _door_canon_one "$1"; then
    printf 'the read of the file did not end within 120 s\n'
    return 1
  fi
  printf '%s %s\n' "$(cat "$1.canon.lin")" "$_LIN_REF" > "$1.yard"
}

# Whether one command of <project> ends within what the host allows: at most
# _DOOR_RATIO times the yard, killed at twice that. The load of the host can
# change after the yard was timed, so a command over it is judged once more
# beside a yard timed anew. A slow product is over both times. The slowest
# command of the test, by its share of the allowance, goes into
# $TEST_TEMP/door.slow for _door_say_measure.
_door_ends() {                           # <project> <how> <project of the yard>
  local r a b="" m="$1.$2.lin" try s=0
  for try in 1 2; do
    if [[ $try -eq 2 ]]; then _door_yard "$3" || return 1; fi
    read -r r _ < "$3.yard"
    a=$(( _DOOR_RATIO * r ))
    if _lin_run "$(_lin_cap "$a")" "$m" _door_command "$1" "$2"; then
      b="$(cat "$m")"
      if [[ $b -le $a ]]; then
        if [[ -f "$TEST_TEMP/door.slow" ]]; then read -r s _ < "$TEST_TEMP/door.slow"; fi
        if [[ $(( b * 1000 / a )) -ge $s ]]; then
          printf '%s %s %s %s %s\n' $(( b * 1000 / a )) "$b" "$r" "${1##*/}" "$2" > "$TEST_TEMP/door.slow"
        fi
        printf 'ended\n'
        return 0
      fi
    else
      b="over $(_lin_cap "$a")"
    fi
  done
  if [[ -n "${LIN_TIMES:-}" ]]; then
    printf '%s door worst %s %s yard %s not within: %s\n' "${BASH_VERSION%%(*}" "${1##*/}" "$2" "$r" "$b" >> "$LIN_TIMES"
  fi
  printf '%s took %s ms, more than %s times a read of %s ms\n' "$2" "$b" "$_DOOR_RATIO" "$r"
  return 1
}

# One line for LIN_TIMES: the slowest command of the test and its share.
_door_say_measure() {                    # <project of the yard>
  local s b r p how ref
  [[ -n "${LIN_TIMES:-}" ]] || return 0
  read -r s b r p how < "$TEST_TEMP/door.slow"
  read -r _ ref < "$1.yard"
  printf '%s door worst %s %s yard %s ref %s took %s %s.%s of %s\n' "${BASH_VERSION%%(*}" "$p" "$how" \
    "$r" "$ref" "$b" $(( b / r )) $(( b * 10 / r % 10 )) "$_DOOR_RATIO" >> "$LIN_TIMES"
}

# The five commands of one worst file, each inside what the host allows.
_door_worst() {                          # <kind>
  local shape p how yard="$TEST_TEMP/$1-many"
  ui_utf8
  for shape in many long; do
    p="$TEST_TEMP/$1-$shape"
    mkdir -p "$p"
    _door_copy "$p"
    _door_files "$p" "$1" "$shape"
    # The files meet the limits exactly and pass the door.
    run wc -c < "$p/.cleat"
    assert_output --regexp '^ *65536$'
    run _door_within "$p/.cleat" 65536 cfg
    assert_success
    run _door_within "$p/.cleat.env" 65536 cfg
    assert_success
    run _door_within "$p/s.sh" 65536 script
    assert_success
    if [[ "$shape" == many ]]; then
      run _door_yard "$yard"
      assert_output ""
    fi
    for how in launch offterm readonly trust show; do
      run _door_ends "$p" "$how" "$yard"
      assert_output "ended"
    done
    # The launch read the file: it asked or named cleat trust, it did not
    # refuse it.
    run cat "$p.launch.out"
    refute_output --partial "is larger than"
    assert_output --regexp "Apply the changes|Review it: cleat trust"
    # A narrow window and a wide one.
    for how in launch trust show; do
      DOOR_SIZE="10 20" run _door_ends "$p" "$how" "$yard"
      assert_output "ended"
      DOOR_SIZE="60 200" run _door_ends "$p" "$how" "$yard"
      assert_output "ended"
    done
  done
  for shape in scripts ownscripts dropmul lists ports origins; do
    p="$TEST_TEMP/$1-$shape"
    mkdir -p "$p"
    _door_more "$p" "$1" "$shape"
    run _door_within "$p/.cleat" "" cfg
    assert_success
    if [[ -f "$p/.cleat.env" ]]; then
      run _door_within "$p/.cleat.env" "" cfg
      assert_success
    fi
    for how in launch offterm readonly trust show; do
      run _door_ends "$p" "$how" "$yard"
      assert_output "ended"
    done
    run cat "$p.launch.out"
    refute_output --partial "is larger than a project config"
    run cat "$p.trust.out"
    refute_output --partial "not read"
  done
  _door_say_measure "$yard"
}

@test "door: the worst files of spaces pass and end inside the ceiling" { _door_worst spaces; }
@test "door: the worst files of tabs pass and end inside the ceiling" { _door_worst tabs; }
@test "door: the worst files of carriage returns pass and end inside the ceiling" { _door_worst cr; }
@test "door: the worst files of backslashes pass and end inside the ceiling" { _door_worst backslash; }
@test "door: the worst files of C1 pairs pass and end inside the ceiling" { _door_worst c1; }
@test "door: the worst files of direction marks pass and end inside the ceiling" { _door_worst marks; }
@test "door: the worst files of nested direction marks pass and end inside the ceiling" { _door_worst nested; }
@test "door: the worst files of wide characters pass and end inside the ceiling" { _door_worst wide; }
@test "door: the worst files of combining marks pass and end inside the ceiling" { _door_worst combining; }
@test "door: the worst files of one long word pass and end inside the ceiling" { _door_worst word; }
@test "door: the worst files of BOMs pass and end inside the ceiling" { _door_worst bom; }

# Whether _cfg_snapshot of <project> ends within a second with the state
# over.
_door_refused_within_a_second() {        # <project>
  local out="$1.snap" pid n=0
  rm -f "$out"
  (
    trap - DEBUG
    set +T
    _cfg_snapshot "$1" || true
    printf '%s\n' "$_CFG_SNAP_STATE" > "$out.tmp"
    _cfg_snap_drop
    mv "$out.tmp" "$out"
  ) &
  pid=$!
  while [[ ! -f "$out" && $n -lt 10 ]]; do
    sleep 0.1
    n=$(( n + 1 ))
  done
  if [[ ! -f "$out" ]]; then
    kill -KILL "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    printf 'not refused within a second\n'
    return 1
  fi
  wait "$pid" 2>/dev/null || true
  cat "$out"
}

# Whether _cfg_snapshot of <project> refuses its config at a cost judged by
# the host it runs on, never by seconds of one machine (lin_common.bash): a
# read of the same file by _cfg_canon is timed first and the snapshot may
# take at most a tenth of it. A door that measured after the shell read the
# file (x3_measure_after_read) takes about six times that allowance, not ten:
# the snapshot's copy is cut at the read bound of 262144 bytes, which is half
# of this file. The copy and the count make the rest. A snapshot over its
# allowance but under its ceiling runs once more (a stall of the host).
# Prints the state, or what it took and fails.
_door_canon_one() { _cfg_canon "$1/.cleat" "$1/.cleat" > /dev/null 2>&1 || true; }
_door_snap_one() {
  _cfg_snapshot "$1" || true
  printf '%s\n' "$_CFG_SNAP_STATE" > "$1.state"
  _cfg_snap_drop
}
_door_refused_by_host() {               # <project>
  local r a b
  if ! _lin_run 120000 "$1.canon.lin" _door_canon_one "$1"; then
    printf 'the read of the file did not end within 120 s\n'
    return 1
  fi
  r="$(cat "$1.canon.lin")"
  a=$(( r / 10 ))
  rm -f "$1.state"
  if ! _lin_judged "$(_lin_cap "$a")" "$a" "$1.snap.lin" _door_snap_one "$1"; then
    printf 'not refused within %s ms, a read took %s ms\n' "$(_lin_cap "$a")" "$r"
    return 1
  fi
  b="$(cat "$1.snap.lin")"
  if [[ -n "${LIN_TIMES:-}" ]]; then
    printf '%s door read %s refusal %s allowed %s\n' "${BASH_VERSION%%(*}" "$r" "$b" "$a" >> "$LIN_TIMES"
  fi
  if [[ $b -gt $a ]]; then
    printf 'refused in %s ms, more than a tenth of a read (%s ms)\n' "$b" "$r"
    return 1
  fi
  cat "$1.state"
}

@test "door: a file a bound over each limit is refused in under a second" {
  local p="$TEST_TEMP/over" i
  mkdir -p "$p"
  # 65537 bytes in 501 lines, each under 2048 bytes: over the bytes alone.
  { printf '[setup]\n'; for i in $(seq 1 499); do printf 'echo %0125d\n' "$i"; done; } > "$p/.cleat"
  printf 'echo %0*d\n' $(( 65537 - $(wc -c < "$p/.cleat" | tr -d ' ') - 6 )) 0 >> "$p/.cleat"
  run wc -c < "$p/.cleat"
  assert_output --regexp '^ *65537$'
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # 1001 lines.
  { printf '[setup]\n'; for i in $(seq 1 1000); do printf 'echo %s\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # A line of 2049 bytes.
  { printf '[setup]\n'; _door_line "echo " a 2050; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # 33 box sections.
  { for i in $(seq 1 33); do printf '[box.b%s.caps]\ngit\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # 33 lines that name a script, in any section: 932 such lines naming a
  # script of 8 bytes held every command near 20 seconds.
  printf 'echo hi\n' > "$p/e.sh"
  { printf '[setup]\n'; for i in $(seq 1 900); do printf 'script ./e.sh\n'; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  { printf '[setup]\n'; for i in $(seq 1 17); do printf 'script ./e.sh\n'; done
    for i in $(seq 1 16); do printf '[box.b%s.setup]\n\tscript\t./e.sh\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # Each at its limit passes.
  { printf '[setup]\n'; for i in $(seq 1 999); do printf 'echo %s\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  { printf '[setup]\n'; _door_line "echo " a 2049; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  { for i in $(seq 1 32); do printf '[box.b%s.caps]\ngit\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  { printf '[setup]\n'; for i in $(seq 1 16); do printf 'script ./e.sh\n'; done
    for i in $(seq 1 16); do printf '[box.b%s.setup]\n\tscript\t./e.sh\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  # The largest file the read takes, of many short lines: the shell would
  # take seconds to read it, the door refuses it first. Judged by the host:
  # the refusal at most a tenth of a read of the file.
  { printf '[setup]\n'; head -c 262000 /dev/zero | tr '\0' '\n' | sed 's/^/e/'; } > "$p/.cleat"
  run _door_refused_by_host "$p"
  assert_output "over"
}

@test "door: a setup script a bound over each limit is refused" {
  local p="$TEST_TEMP/sover" i
  mkdir -p "$p"
  printf '[setup]\nscript ./s.sh\n' > "$p/.cleat"
  # 65537 bytes.
  { for i in $(seq 1 1999); do printf 'echo %026d\n' "$i"; done; } > "$p/s.sh"
  printf 'echo %0*d\n' $(( 65537 - $(wc -c < "$p/s.sh" | tr -d ' ') - 6 )) 0 >> "$p/s.sh"
  run wc -c < "$p/s.sh"
  assert_output --regexp '^ *65537$'
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ! Setup script s.sh is larger than a setup script may be. It is not read."
  assert_output --partial "    The limits: 64 KB, 2000 lines, 4096 bytes a line."
  # 2001 lines.
  { for i in $(seq 1 2001); do printf 'echo %s\n' "$i"; done; } > "$p/s.sh"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_failure
  # A line of 4097 bytes.
  _door_line "echo " a 4098 > "$p/s.sh"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_failure
  # At each limit it is read.
  { for i in $(seq 1 2000); do printf 'echo %s\n' "$i"; done; } > "$p/s.sh"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_success
  _door_line "echo " a 4097 > "$p/s.sh"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_success
}

# The scripts one config names are bounded together, across its sections:
# 990 lines naming one script at its limits held a launch near a minute and
# 33 sections naming it held cleat trust half a minute.
@test "door: the scripts a config names are bounded together" {
  local p="$TEST_TEMP/sall" i
  mkdir -p "$p"
  # 40000 bytes each.
  for i in 1 2; do seq -f 'echo %034g' 1 1000 > "$p/s$i.sh"; done
  run wc -c < "$p/s1.sh"
  assert_output --regexp '^ *40000$'
  printf '[setup]\nscript ./s1.sh\nscript ./s2.sh\n' > "$p/.cleat"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ! Setup script s2.sh is not read. The scripts of a config are too large in all."
  assert_output --partial "    The limits: 64 KB for all the scripts of one config together."
  # One script named twice counts twice.
  printf '[setup]\nscript ./s1.sh\nscript ./s1.sh\n' > "$p/.cleat"
  run _build_setup_payload "$p" main "$p/.cleat"
  assert_failure
  # Across the sections of one config: the bare section takes s1, the
  # section of box b that names s2 is not built, though alone it would be.
  printf '[setup]\nscript ./s1.sh\n[box.b.setup]\nscript ./s2.sh\n' > "$p/.cleat"
  _cfg_payloads "$p/.cleat" "$p"
  run printf '%s\n' "${_CFG_PL_SEC[@]}"
  assert_output "setup"
  run _build_setup_payload "$p" b "$p/.cleat"
  assert_success
  # A box's own launch builds what the frame built (W7 of round H): the
  # section of box b is refused there too, with the same words.
  run _setup_payload_for "$p" b "$p/.cleat"
  assert_failure
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "  ! Setup script s2.sh is not read. The scripts of a config are too large in all."
  run _setup_payload_for "$p" main "$p/.cleat"
  assert_success
  assert_output --partial "# cleat setup: begin script s1.sh"
  # One script named by the bare section and by box ci: approved, ci's
  # launch neither builds nor runs it (R6 of round T2's second check).
  printf '[setup]\nscript ./s1.sh\n[box.ci.setup]\nscript ./s1.sh\n' > "$p/.cleat"
  approve_cleat "$p"
  _cfg_setup_state "$p" ci
  run printf '%s %s' "$_SETUP_DECLARED" "$_SETUP_TRUSTED"
  assert_output "0 0"
  _cfg_setup_state "$p" main
  run printf '%s %s' "$_SETUP_DECLARED" "$_SETUP_TRUSTED"
  assert_output "1 1"
  # Two scripts of 32768 bytes meet the bound exactly and are read.
  for i in 1 2; do seq -f 'echo %026g' 1 1024 > "$p/s$i.sh"; done
  run wc -c < "$p/s1.sh"
  assert_output --regexp '^ *32768$'
  printf '[setup]\nscript ./s1.sh\n[box.b.setup]\nscript ./s2.sh\n' > "$p/.cleat"
  _cfg_payloads "$p/.cleat" "$p"
  run printf '%s\n' "${_CFG_PL_SEC[@]}"
  assert_output "$(printf 'setup\nbox.b.setup')"
  run _setup_payload_for "$p" b "$p/.cleat"
  assert_success
  assert_output --partial "# cleat setup: begin script s2.sh"
}

# The door on an awk that ends a line at a NUL (BSD awk, the awk of a Mac):
# its measure falls short of the size, which names the NUL for a config and
# refuses a script as over. Run with each such awk this host has and with
# its own awk, which keeps a NUL in the line.
@test "door: a NUL is named on an awk that keeps it and on one that ends a line at it" {
  local p="$TEST_TEMP/bsdnul" a out
  mkdir -p "$p"
  for a in awk original-awk nawk; do
    command -v "$a" > /dev/null 2>&1 || continue
    printf '[caps]\ngit\n\000docker\n' > "$p/c1"
    head -c 300 /dev/zero > "$p/c2"
    { printf '[setup]\necho a'; printf '\000'; head -c 3000 /dev/zero | tr '\0' b; printf '\n'; } > "$p/c3"
    printf '[caps]\ngit\n' > "$p/ok"
    for f in c1 c2 c3; do
      out="$(awk() { command "$a" "$@"; }; _door_within "$p/$f" "$(_path_size "$p/$f")" cfg; printf '%s' "$_DOOR_WHY")"
      run printf '%s %s %s' "$a" "$f" "$out"
      assert_output "$a $f nul"
    done
    out="$(awk() { command "$a" "$@"; }; _door_within "$p/c1" "$(_path_size "$p/c1")" script; printf '%s' "$_DOOR_WHY")"
    if printf 'a\000b\n' | command "$a" '{ exit (length($0) == 3 ? 0 : 1) }'; then
      # An awk that keeps the NUL counts it as a byte of a script.
      run printf '%s' "$out"
      assert_output ""
    else
      run printf '%s %s' "$a" "$out"
      assert_output "$a over"
    fi
    out="$(awk() { command "$a" "$@"; }; _door_within "$p/ok" "$(_path_size "$p/ok")" cfg && printf ok)"
    run printf '%s %s' "$a" "$out"
    assert_output "$a ok"
  done
}

@test "door: the measure is safe on a NUL, a long line, no final newline, CRLF, a link and a FIFO" {
  local p="$TEST_TEMP/hostile" i
  mkdir -p "$p"
  # A NUL with a long line after it is refused on every awk: one counts the
  # bytes after it, another stops at it and counts fewer than the size.
  # A config no larger than the limits that holds a NUL is named for it.
  { printf '[setup]\necho a'; printf '\000'; head -c 3000 /dev/zero | tr '\0' b; printf '\n'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "nul"
  # A NUL inside a box head: every reader drops it, so the door counts the
  # head as a box section. 33 such heads are refused.
  { for i in $(seq 1 33); do printf '[\000box.b%s.caps]\ngit\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "nul"
  # A config that holds a NUL is refused whole, 32 such heads too: the
  # bytes read are measured before the NULs go. A sparse file of 2 GiB
  # with a config at its head was read as that head.
  { for i in $(seq 1 32); do printf '[\000box.b%s.caps]\ngit\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "nul"
  printf '[caps]\nssh\n' > "$p/.cleat"
  dd if=/dev/null of="$p/.cleat" bs=1 count=0 seek=2147483648 2> /dev/null
  run _door_refused_within_a_second "$p"
  assert_output "over"
  { printf '[caps]\nssh\n'; head -c 270000 /dev/zero; printf '\n[caps]\ngit\ndocker\n'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  { printf '[caps]\nssh\n'; head -c 100 /dev/zero; printf '\n'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "nul"
  { for i in $(seq 1 32); do printf '[box.b%s.caps]\ngit\n' "$i"; done; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  # A line of 1 MiB: the read takes at most the bound, the door refuses.
  { printf '[setup]\necho '; head -c 1048576 /dev/zero | tr '\0' a; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  # No final newline: 1000 lines, the last without one, pass.
  { printf '[setup]\n'; for i in $(seq 1 998); do printf 'echo %s\n' "$i"; done; printf 'echo end'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  # CRLF: the CR is a byte of the line.
  { printf '[setup]\r\n'; _door_line "echo " a 2049 | tr '\n' '\r'; printf '\n'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "over"
  { printf '[setup]\r\n'; _door_line "echo " a 2048 | tr '\n' '\r'; printf '\n'; } > "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "ok"
  # A link and a FIFO: the reader that refuses them decides first.
  rm -f "$p/.cleat"
  ln -s /dev/zero "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "refused"
  rm -f "$p/.cleat"
  mkfifo "$p/.cleat"
  run _door_refused_within_a_second "$p"
  assert_output "refused"
}

# Round F (F1): an awk of a Mac's lineage loses one byte at a NUL that ends a
# line, the slack of one byte for a file with no final newline, so a config
# with one NUL before a line end passed the door there. The shell's own read
# names it on every awk this host has and on macawk, a stand-in that loses
# each NUL of its file as a Mac's awk loses one at a line end, so the test
# needs no awk of a Mac's lineage on the host. A file with no NUL passes
# with a final newline and without one.
_door_awk_as() {                         # <awk name or macawk> <awk args...>
  local a="$1" last c n
  shift
  if [[ "$a" != macawk ]]; then
    command "$a" "$@"
    return
  fi
  for last in "$@"; do :; done
  c="$TEST_TEMP/macawk.in"
  tr -d '\000' < "$last" > "$c"
  n=$(( $# - 1 ))
  command awk "${@:1:$n}" "$c"
}
@test "door: one NUL before a line end is named on every awk, with no final newline too" {
  local p="$TEST_TEMP/lastnul" a f out
  mkdir -p "$p"
  printf '[caps]\ngit\nssh\000' > "$p/n1"
  printf '[caps]\ngit\000\nssh' > "$p/n2"
  printf '[caps]\ngit\nssh\000\n' > "$p/n3"
  printf '[caps]\ngit\nssh' > "$p/o1"
  printf '[caps]\ngit\nssh\n' > "$p/o2"
  for a in macawk awk original-awk nawk mawk gawk; do
    case "$a" in
      macawk) ;;
      *) command -v "$a" > /dev/null 2>&1 || continue ;;
    esac
    for f in n1 n2 n3; do
      out="$(awk() { _door_awk_as "$a" "$@"; }; _door_within "$p/$f" "$(_path_size "$p/$f")" cfg; printf '%s' "$_DOOR_WHY")"
      run printf '%s %s %s' "$a" "$f" "$out"
      assert_output "$a $f nul"
    done
    for f in o1 o2; do
      out="$(awk() { _door_awk_as "$a" "$@"; }; _door_within "$p/$f" "$(_path_size "$p/$f")" cfg && printf ok)"
      run printf '%s %s %s' "$a" "$f" "$out"
      assert_output "$a $f ok"
    done
  done
}

# Round RB of v1.7.1: the shell's own read takes the file by its bytes. It
# names a NUL under a UTF-8 locale as under the C locale, on an awk that loses
# a NUL too.
@test "door: a NUL is refused under a UTF-8 locale on every awk, whatever stands in front of it" {
  utf8_type
  unset LC_ALL
  export LC_CTYPE="$UTF8_TYPE" LANG="$UTF8_TYPE"
  local p="$TEST_TEMP/cutnul" a f cut out
  mkdir -p "$p"
  for cut in '\303' '\342' '\342\200' '\360\237\230'; do
    # One NUL at the end of a line, one inside the last line.
    printf "[caps]\ngit\n# x$cut\000\n[box.main.caps]" > "$p/n1"
    printf "[caps]\ngit\n# x$cut\000y" > "$p/n2"
    printf "[caps]\ngit\n# x$cut\n[box.main.caps]" > "$p/ok"
    for a in macawk awk; do
      for f in n1 n2; do
        out="$(awk() { _door_awk_as "$a" "$@"; }; _door_within "$p/$f" "$(_path_size "$p/$f")" cfg; printf '%s' "$_DOOR_WHY")"
        assert_equal "$a $cut $f $out" "$a $cut $f nul"
      done
      out="$(awk() { _door_awk_as "$a" "$@"; }; _door_within "$p/ok" "$(_path_size "$p/ok")" cfg && printf passes)"
      assert_equal "$a $cut ok $out" "$a $cut ok passes"
    done
  done
}
