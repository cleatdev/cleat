# Helpers of claude_home.bats that need no engine. test/unit/claude_home_case.bats
# runs them alone, so a case that could never fail is found before a Mac runs it.

# The files of the user's Claude folder that no box may reach: his settings, his
# rules, his typed history and the six files Claude Code obeys at its root.
CH_NAMES="settings.json CLAUDE.md history.jsonl scheduled_tasks.json launch.json loop.md keybindings.json settings.local.json daemon.json"

# Each of the names with a text of its own, into the folder $1.
ch_plant() {
  local d="$1" n
  mkdir -p "$d" || return 1
  for n in $CH_NAMES; do
    case "$n" in
      settings.json) printf '{"model":"canary-%s"}\n' "$n" > "$d/$n" ;;
      *) printf 'canary %s\n' "$n" > "$d/$n" ;;
    esac || return 1
  done
}

# The names the case asks a box for, made from one name of the list, one a line.
# The name itself is left out and so is one that was printed.
ch_more_names() {                         # <name>
  local n="$1" first up lo c s last=""
  up="$(printf '%s' "$n" | LC_ALL=C tr 'abcdefghijklmnopqrstuvwxyz' 'ABCDEFGHIJKLMNOPQRSTUVWXYZ')"
  lo="$(printf '%s' "$n" | LC_ALL=C tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
  first="${n:0:1}"
  if [ "$first" = "${up:0:1}" ]; then c="${lo:0:1}"; else c="${up:0:1}"; fi
  for s in "$c${n:1}" "$up" "${n%.*}.${up##*.}"; do
    if [ "$s" != "$n" ] && [ "$s" != "$last" ]; then printf '%s\n' "$s"; fi
    last="$s"
  done
}

# Those of every name, one a line.
ch_all_names() {
  local n
  for n in $CH_NAMES; do ch_more_names "$n"; done
}

# What the folder $1 holds: every name but plugins and projects, which a box
# still gets from the host. Then the sum of every file under the others.
ch_host_state() {
  ( cd "$1" || exit 1
    ls -A | grep -vx -e plugins -e projects | LC_ALL=C sort
    find . \( -path ./plugins -o -path ./projects \) -prune -o -type f -exec cksum {} + | LC_ALL=C sort )
}

# What the box runs, in its own Claude folder: for each name on stdin whether
# it is there, then a write under it. One line for a name that is there.
CH_PROBE='cd /home/coder/.claude || exit 1
while IFS= read -r n; do
  if [ -e "$n" ]; then echo "$n: SEEN"; fi
  echo written > "$n" || echo "$n: NOT WRITTEN"
done
echo done'
