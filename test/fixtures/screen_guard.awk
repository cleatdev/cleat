# screen_guard.awk: who reads a key, who calls stty, who writes an escape
# sequence. The source half of the screen kit's guards (regressions.bats).
#
#   awk -f screen_guard.awk bin/cleat
#
# Walks a bash file and keeps the name of the function it is in, from
# `name() {` at column 1 to `}` at column 1. A comment line is skipped. Prints
# one line for each thing it finds, the kind first:
#
#   read <function>   a read whose options hold n, N, s, t or p: a key, a
#                     silent line, a wait or a prompt
#   stty <function>   a call of stty. A key read through any other program
#                     (dd, head -c) needs the terminal out of line mode first
#   menu <function>   bash select, dialog, whiptail, fzf or gum
#   esc <function>    an escape byte in any spelling (\033, \e, \x1b, $'\e',
#                     the byte itself) or a call of tput
#   kit <function> <in|out>
#                     a function named _ui_, defined inside the kit's block
#                     or outside it
#   banners <opened> <closed>
#                     how often the kit's block opens and closes, at the end
#
# A line outside any function is in `(top)`. The colour table at the top of
# the file is the one place there that may hold an escape, by its ten names.
# The caller sorts the lines and compares them with its lists. POSIX awk.

function here() { return (cur == "" ? "(top)" : cur) }

/^# [^ ]+ The screen kit / { opened++; inkit = 1 }
/^# [^ ]+ End of the screen kit / { closed++; inkit = 0 }

/^[A-Za-z_][A-Za-z0-9_]*\(\)[ \t]*\{/ {
  cur = $0
  sub(/\(\).*$/, "", cur)
  if (cur ~ /^_ui_/) print "kit " cur " " (inkit ? "in" : "out")
  # A function of one line ends where it starts.
  oneline = ($0 ~ /\}[ \t]*(#.*)?$/)
  scan($0)
  if (oneline) cur = ""
  next
}
/^\}/ { cur = ""; next }
/^[ \t]*#/ { next }
{ scan($0) }

END { print "banners " (opened + 0) " " (closed + 0) }

function scan(line,   rest, opts, o, hit) {
  # read, then its options one cluster at a time. An option's own argument
  # (a number, a quoted text) is stepped over.
  rest = line
  while (match(rest, /(^|[^A-Za-z0-9_.\/-])read[ \t]+-/)) {
    rest = substr(rest, RSTART + RLENGTH - 1)
    opts = rest
    hit = 0
    while (match(opts, /^-[A-Za-z0-9]+[ \t]*/)) {
      o = substr(opts, 1, RLENGTH)
      if (o ~ /^-[A-Za-z0-9]*[nNstp]/) hit = 1
      opts = substr(opts, RLENGTH + 1)
      if (match(opts, /^([0-9.]+|"[^"]*"|'[^']*')[ \t]+/)) opts = substr(opts, RLENGTH + 1)
    }
    if (hit) print "read " here()
  }
  if (line ~ /(^|[^A-Za-z0-9_.\/-])stty([ \t]|$)/) print "stty " here()
  if (line ~ /(^|[;&|(]|then|do|else)[ \t]*(dialog|whiptail|fzf|gum)([ \t]|$)/) print "menu " here()
  if (line ~ /(^|[;&|(]|then|do|else)[ \t]*select[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in([ \t]|$)/) print "menu " here()
  if (line ~ /\\033|\\e|\\E|\\[xX]1[bB]|\\u001[bB]|\033/ || line ~ /(^|[^A-Za-z0-9_.\/-])tput[ \t]/) {
    if (cur == "" && line ~ /^(BOLD|DIM|RED|GREEN|YELLOW|AMBER|BLUE|CYAN|UNDERLINE|RESET)='\\033\[[0-9;]*m'$/) return
    print "esc " here()
  }
}
