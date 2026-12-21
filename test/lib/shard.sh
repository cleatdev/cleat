# The deal of the test files to the shards of CI. Sourced by test.sh when
# TEST_SHARD_TOTAL is set and by the tests of the deal. bash 3.2, no tool
# but grep and sort.
#
# A file weighs the count of its tests (the lines that begin with @test, no
# bats run) times a factor in tenths. The files are taken from the heaviest
# down, ties by name. Each goes to the shard that holds the least so far,
# ties to the lowest index. Every shard computes the same deal from the
# same list, so each file runs in exactly one shard.
#
# Until 2026-11-30 the files were dealt by their place in the sorted list.
# Shard 0 of 4 then held accounts, browser_bridge, egress_gateway, egress_ui,
# handoff, idle_sweep, pty_screens and ui_kit. The macOS job was cut at its
# cap of 75 minutes. The WSL2 shard 0 ran 3817 seconds for 1411 tests
# where shard 1 ran 1811 for 1504: the count of tests alone does not say how
# long a file runs.
#
# The factors in tenths: 10 is a file that runs at the pace of most. Timed
# on 2026-11-30 (r2-logs/cla/timing of the egress work): every file of
# test/unit once under bash 5.2, one at a time, on the Linux box the work
# was built in. The 62 files that run at most twice the seconds per test of
# the rest ran 0.224 seconds a test. Each file over twice that has its own
# factor, its seconds per test over 0.224, rounded to a tenth. A file added
# later weighs 10 until it is timed. Run the timing again when a file grows
# a slow kind of test (a real terminal, a fixture tree, a bottle stand-in).
# door and open came later and were dealt at 10 until the CI run of the
# release commit on 2026-12-21 cut two legs. Their factors are their seconds
# a test on those legs over the seconds a test of the rest there: door 3204
# (Linux arm64), 3230 (Linux) and 3491 (macOS), open 51 to 55.
_shard_factor() {                        # <name of the file without .bats>
  case "$1" in
    door) _SHARD_F=3300 ;;
    e2e_check) _SHARD_F=115 ;;
    pty_screens) _SHARD_F=93 ;;
    egress_ui) _SHARD_F=91 ;;
    egress_pty) _SHARD_F=78 ;;
    clipboard_bridge) _SHARD_F=57 ;;
    open) _SHARD_F=53 ;;
    egress_catalogue) _SHARD_F=45 ;;
    ui_kit) _SHARD_F=30 ;;
    browser_bridge) _SHARD_F=29 ;;
    clipimg|regressions) _SHARD_F=27 ;;
    egress_require) _SHARD_F=25 ;;
    hooks) _SHARD_F=24 ;;
    docker_commands) _SHARD_F=23 ;;
    box_fuzz|entrypoint|egress_gateway) _SHARD_F=22 ;;
    *) _SHARD_F=10 ;;
  esac
}

# The files of shard <index> of <total>, one a line, in the order given.
_shard_deal() {                          # <total> <index> <file>...
  local total="$1" index="$2" f n name list="" sorted w i min mine="" tab
  local -a load
  tab="$(printf '\t')"
  shift 2
  for f in "$@"; do
    n="$(grep -c '^@test ' "$f" 2>/dev/null || true)"
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    [ "$n" -gt 0 ] || n=1
    name="${f##*/}"
    _shard_factor "${name%.bats}"
    list="$list$(( n * _SHARD_F ))$tab$f
"
  done
  sorted="$(printf '%s' "$list" | LC_ALL=C sort -t "$tab" -k1,1nr -k2)"
  i=0
  while [ "$i" -lt "$total" ]; do load[i]=0; i=$((i + 1)); done
  while IFS="$tab" read -r w f; do
    [ -n "$f" ] || continue
    min=0
    i=1
    while [ "$i" -lt "$total" ]; do
      if [ "${load[i]}" -lt "${load[min]}" ]; then min="$i"; fi
      i=$((i + 1))
    done
    load[min]=$(( ${load[min]} + w ))
    if [ "$min" = "$index" ]; then mine="$mine$f
"; fi
  done <<SHARD_SORTED
$sorted
SHARD_SORTED
  for f in "$@"; do
    case "
$mine" in *"
$f
"*) printf '%s\n' "$f" ;; esac
  done
}
