# screen_guard.awk: who reads a key, who calls stty, who writes an escape
# sequence, who touches a frame. The source half of the screen kit's guards
# (regressions.bats).
#
#   awk -f screen_guard.awk bin/cleat
#
# Walks a bash file and keeps the name of the function it is in, from
# `name() {` at column 1 to `}` at column 1. A comment line is skipped. Prints
# one line for each thing it finds, the kind first:
#
#   read <function>   a read with n, N, s, t or p in any cluster of options
#                     before its command ends: a key, a silent line, a wait
#                     or a prompt. Also a read whose line goes on with a
#                     backslash, whose options are on the next line
#   stty <function>   a call of stty, by its name or by a path. A key read
#                     through any other program (dd, head -c) needs the
#                     terminal out of line mode first
#   perl <function>   a start of perl, by its name, a path, a default of a
#                     variable (${PERL:-perl}) or a name of its version
#                     (perl5.34). The kit's
#                     drain before a key read runs one on a Mac and the
#                     bound of a command runs one where no timeout exists.
#                     A new one elsewhere is a child a person waits for
#   menu <function>   bash select, dialog, whiptail, fzf or gum
#   esc <function>    an escape byte in any spelling: octal with or without
#                     leading zeros (\033, \33, \0033), \e, \E, \x1b, \c[,
#                     \u001b and \U0000001b, the byte itself. Or a call of
#                     tput, by its name or by a path
#   kit <function> <in|out>
#                     a function named _ui_, defined inside the kit's block
#                     or outside it
#   banners <opened> <closed>
#                     how often the kit's block opens and closes, at the end
#   frame <function>  a line that names what a frame is made with: _ui_line
#                     (one line into the frame), _UI_F and _UI_N (the frame
#                     and its count) or one of the kit's colours as bytes
#                     (_UI_B _UI_D _UI_R _UI_G _UI_A _UI_E _UI_C _UI_K). A
#                     screen hands plain text to a builder and the builder
#                     does the rest. A line of the kit's block outside any
#                     function is in `(kit)`
#
#   ask <function>    a line that holds the bracket of a yes or no question,
#                     [Y/n] or [y/N], in code or in a comment: the one kind
#                     that reads comment lines too. The kit's question
#                     helper writes the bracket, so a question built by hand
#                     shows itself by carrying one. The line of a function's
#                     closing brace is the function's
#   open <function> <name>
#                     a call of _ui_open with the word it hands over: the
#                     name a region opens under. A name that is not written
#                     out (a variable) is printed as it stands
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
  ask($0)
  scan($0)
  if (oneline) cur = ""
  next
}
/^\}/ { ask($0); cur = ""; next }
{ ask($0) }
/^[ \t]*#/ { next }
{ scan($0) }

END { print "banners " (opened + 0) " " (closed + 0) }

function ask(line) {
  if (line ~ /\[Y\/n\]|\[y\/N\]/) print "ask " here()
}

function scan(line,   rest, opts, n, i, word, hit) {
  # read, then every word up to the end of its command: a separator or a
  # redirection. Quoted text is one word, so nothing inside it counts and an
  # option's own argument is stepped over whatever it is. A word that starts
  # with a dash is a cluster of options.
  rest = line
  gsub(/\$'[^']*'|"[^"]*"|'[^']*'/, "Q", rest)
  while (match(rest, /(^|[^A-Za-z0-9_.\/-])read([ \t]|\\$)/)) {
    rest = substr(rest, RSTART + RLENGTH - 1)
    opts = rest
    if (match(opts, /[;|&<>)]/)) opts = substr(opts, 1, RSTART - 1)
    hit = 0
    n = split(opts, word, /[ \t]+/)
    for (i = 1; i <= n; i++) if (word[i] ~ /^-[A-Za-z0-9]*[nNstp]/) hit = 1
    # Its options are on the next line: it cannot be read, so it is named.
    if (opts ~ /\\$/) hit = 1
    if (hit) print "read " here()
  }
  if (line ~ /(^|[^A-Za-z0-9_.-])stty([ \t<>;|&)]|$)/) print "stty " here()
  if (line ~ /(^|[^A-Za-z0-9_.-]|:-)perl(5[.0-9]*)?([ \t<>;|&)}"']|$)/) print "perl " here()
  if (line ~ /(^|[;&|(]|then|do|else)[ \t]*(dialog|whiptail|fzf|gum)([ \t]|$)/) print "menu " here()
  if (line ~ /(^|[;&|(]|then|do|else)[ \t]*select[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in([ \t]|$)/) print "menu " here()
  if (line ~ /(^|[^A-Za-z0-9_])(_ui_line|_UI_F|_UI_N|_UI_[BDRGAECK])([^A-Za-z0-9_]|$)/) print "frame " (cur == "" && inkit ? "(kit)" : here())
  # Every call on the line, each with the word after it.
  rest = line
  while (match(rest, /(^|[^A-Za-z0-9_])_ui_open[ \t]+[^ \t;|&)]+/)) {
    word[0] = substr(rest, RSTART, RLENGTH)
    rest = substr(rest, RSTART + RLENGTH)
    sub(/^.*_ui_open[ \t]+/, "", word[0])
    print "open " here() " " word[0]
  }
  if (line ~ /\\033|\\0*33([^0-9]|$)|\\e|\\E|\\[xX]1[bB]|\\c\[|\\[uU]0*1[bB]|\033/ || line ~ /(^|[^A-Za-z0-9_.-])tput([ \t<>;|&)]|$)/) {
    if (cur == "" && line ~ /^(BOLD|DIM|RED|GREEN|YELLOW|AMBER|BLUE|CYAN|UNDERLINE|RESET)='\\033\[[0-9;]*m'$/) return
    print "esc " here()
  }
}
