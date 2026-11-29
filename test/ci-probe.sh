#!/usr/bin/env bash
# What this runner is: the facts a red leg of CI needs before anyone can read
# it. Each line starts with a fixed word. It never fails: a probe that cannot
# answer says so on its line and the next one runs.
#
#   bash test/ci-probe.sh
#
# It asks the shell, the locale and awk what the first run on macOS showed to
# differ: whether a range of a pattern follows the collation of the host (a
# range of bash 3.2 in a UTF-8 locale of a Mac took an upper case letter),
# what awk does with a byte that is no UTF-8 and what one rebuild of PATH
# costs on this disk.

here="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)"
cli="$here/bin/cleat"

say() { printf '%s\n' "$*"; }

say "uname: $(uname -srm 2>&1)"
say "bash-bin: /bin/bash $(/bin/bash -c 'printf %s "$BASH_VERSION"' 2>&1)"
envbash="$(env bash -c 'printf %s "$BASH"' 2>/dev/null)"
say "bash-env: ${envbash:-none} $(env bash -c 'printf %s "$BASH_VERSION"' 2>&1)"
for v in LANG LC_ALL LC_COLLATE LC_CTYPE; do
  if [ -n "$(eval "printf %s \"\${$v+x}\"")" ]; then
    say "$v: [$(eval "printf %s \"\$$v\"")]"
  else
    say "$v: unset"
  fi
done

# One shell, one locale, three words: an upper case letter, a letter with an
# accent and a path that climbs. A range of a-z and 0-9 should refuse each.
_ranges() {   # <bash> <label> [env assignments...]
  local b="$1" l="$2"
  shift 2
  local c r w
  w=""
  if [ -n "$(env "$@" "$b" -c : 2>&1)" ]; then w=" (this host lacks the locale)"; fi
  c="$(env "$@" "$b" -c '
    for w in My "$(printf "\303\251")" ../a; do
      case "$w" in *[!a-z0-9]*) printf " %s=refused" "$w" ;; *) printf " %s=accepted" "$w" ;; esac
    done' 2>/dev/null)"
  r="$(env "$@" "$b" -c '
    re="^[a-z0-9]+\$"
    for w in My "$(printf "\303\251")"; do
      if [[ "$w" =~ $re ]]; then printf " %s=accepted" "$w"; else printf " %s=refused" "$w"; fi
    done' 2>/dev/null)"
  say "case-range: $b $l$c$w"
  say "regex-range: $b $l$r$w"
}
for b in /bin/bash ${envbash:+"$envbash"}; do
  _ranges "$b" runner
  _ranges "$b" LC_ALL=C LC_ALL=C
  _ranges "$b" LC_COLLATE=C -u LC_ALL LC_COLLATE=C
  _ranges "$b" LC_ALL=en_US.UTF-8 LC_ALL=en_US.UTF-8
done

# awk and a line that holds the byte 0xff, in the runner's locale and in C.
_awkff() {   # <label> [env assignments...]
  local l="$1" o s
  shift
  o="$(printf 'a \377 b\n' | env "$@" awk '{ print NF " " length($0) }' 2>&1)"
  s=$?
  say "awk-ff: $l status=$s words=[$(printf '%s' "$o" | LC_ALL=C tr -c '[:print:]' '?')]"
}
_awkff runner
_awkff LC_ALL=C LC_ALL=C
# Whether its length counts characters: the width checks of the tests rely
# on it.
say "awk-length: runner $(printf '\303\251\342\200\246\n' | awk '{ print length($0) }' 2>&1) LC_ALL=C $(printf '\303\251\342\200\246\n' | LC_ALL=C awk '{ print length($0) }' 2>&1)"

# Where two dots of a folder of the data volume of a Mac lead: the rule of
# PATH takes a chain that meets that volume for one it cannot read.
if [ -d /System/Volumes/Data ]; then
  for d in /private /Users; do
    if [ -d "$d" ]; then
      if [ "$d/.." -ef / ]; then say "dotdot: $d/.. is /"
      elif [ "$d/.." -ef /System/Volumes/Data ]; then say "dotdot: $d/.. is the data volume"
      else say "dotdot: $d/.. is neither"; fi
    fi
  done
else
  say "dotdot: no data volume of a Mac on this host"
fi

# Whether the test builtin of /bin/bash survives a long name under /dev/fd/.
# bash 3.2.57 of Linux copies such a name into a buffer of 32 bytes and ends
# with a bus error (status 135). 1 is the answer of a bash that holds.
long=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
( /bin/bash -c "[[ -d /dev/fd/$long ]]" ) > /dev/null 2>&1
say "devfd: /bin/bash status=$?"

n=0
m=0
rest="$PATH:"
while [ -n "$rest" ]; do
  e="${rest%%:*}"
  rest="${rest#*:}"
  n=$((n + 1))
  case "$e" in /mnt/*) m=$((m + 1)) ;; esac
done
say "path-entries: $n"
say "path-mnt: $m"

# Five rebuilds of this PATH by the functions of bin/cleat, cut out between
# its two marks. Then one start of bin/cleat --version.
if [ -f "$cli" ]; then
  for b in /bin/bash ${envbash:+"$envbash"}; do
    t="$("$b" -c '
      eval "$(sed -n "/^_SAFE_PATH_FALLBACK=/,/^_CLEAT_PATH_REBUILT=0/p" "$1" | sed "\$d")"
      TIMEFORMAT="%3R"
      { time for i in 1 2 3 4 5; do _cleat_safe_path "$PATH" "$PWD" "$HOME" "$HOME/.config/cleat" > /dev/null; done; } 2>&1' _ "$cli" 2>&1)"
    say "rebuild-5: $b ${t:-no answer} seconds"
  done
  t="$( { TIMEFORMAT='%3R'; time bash "$cli" --version > /dev/null 2>&1; } 2>&1)"
  say "version: ${t:-no answer} seconds"
else
  say "rebuild-5: no bin/cleat beside this script"
  say "version: no bin/cleat beside this script"
fi
exit 0
