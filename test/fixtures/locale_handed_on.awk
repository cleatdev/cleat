# The shell of bin/cleat keeps the character type of the user and every program
# it starts reads bytes: LANG, LC_CTYPE and LC_MESSAGES are variables of the
# shell and stand in no environment (_cleat_locale_pin). A program that has to
# be told the locale of the user gets it back by _cleat_locale_user. This
# prints file, line and text of each line that hands a locale on and exits 1
# when there is one:
#
#   LC_ALL=C awk -f locale_handed_on.awk bin/cleat
#
# Such a line does one of three things:
#
#   it calls _cleat_locale_user            (its own definition is no call)
#   it exports LANG, LC_CTYPE, LC_MESSAGES or LC_ALL, by export with or without
#   an option (-n too) or by declare, typeset or local with an x among the
#   options
#   it gives one of the four a value other than C: LC_ALL="$x", LANG=, a
#   default taken by ${LC_ALL:=x}. LC_ALL=C is not named. LC_ALL="C" is.
#
# A name that only ends or begins as one of the four does is none of them
# (_CLEAT_USER_LANG, _UI_LOCALE, LC_ALL_OLD). Comment lines are left out.
#
# A function whose lines are let through is named, never a line by its place:
#
#   awk -v allowed='one_function|another' -f locale_handed_on.awk bin/cleat
#
# A function is one whose name begins in the first column. With -v functions=1
# it prints the name of each function that holds such a line, once, in place
# of the lines. The test that runs this over bin/cleat names every function it
# lets through and why. It fails for one that holds no such line any more.
#
# What it does not see: a name held in a variable (export "$v"), a value given
# by printf -v, read or a for loop, an export whose names stand on the next
# line behind a backslash, set -a, an env -i and what a program of cleat sets
# for a child of its own. It says nothing of LC_COLLATE, LC_NUMERIC, LC_TIME
# and LC_MONETARY.
#
# The other way round it names a line of a here-document, a text in quotes and
# a comment behind a command that look like one of the three. It errs towards
# naming.

BEGIN {
  V = "(LANG|LC_ALL|LC_CTYPE|LC_MESSAGES)"
  n = split(allowed, al, "|")
  for (i = 1; i <= n; i++) ALLOWED[al[i]] = 1
}

# True when <s> gives one of the four a value other than C.
function gives(s) {
  while (match(s, "(^|[^A-Za-z0-9_])" V "(:|[+])?=")) {
    s = substr(s, RSTART + RLENGTH)
    if (s !~ /^C([ \t;&|()<>]|$)/) return 1
  }
  return 0
}

function hands_on(s) {
  if (s ~ /(^|[^A-Za-z0-9_])_cleat_locale_user([^A-Za-z0-9_]|$)/ && s !~ /^_cleat_locale_user[(][)]/) return 1
  if (s ~ ("(^|[^A-Za-z0-9_-])export[ \t]([^;&|]*[^A-Za-z0-9_;&|])?" V "([^A-Za-z0-9_]|$)")) return 1
  if (s ~ ("(^|[^A-Za-z0-9_-])(declare|typeset|local)[ \t]([^;&|]*[ \t])?-[A-Za-z]*x[A-Za-z]*[ \t]([^;&|]*[^A-Za-z0-9_;&|])?" V "([^A-Za-z0-9_]|$)")) return 1
  return gives(s)
}

FNR == 1 { CURF = "" }
/^[A-Za-z_][A-Za-z0-9_]*[(][)]/ { CURF = $0; sub(/[(].*/, "", CURF) }
!/^[ \t]*#/ && hands_on($0) && !(CURF != "" && CURF in ALLOWED) {
  bad++
  if (!functions) print FILENAME ":" FNR ": " $0
  else if (!(CURF in SEEN)) { SEEN[CURF] = 1; print (CURF == "" ? "(no function)" : CURF) }
}
/^}/ || /^[A-Za-z_][A-Za-z0-9_]*[(][)].*}[ \t]*$/ { CURF = "" }

END { exit bad ? 1 : 0 }
