# A builtin that writes into a pipe whose reader leaves before the end. On
# bash 3.2 under a trap on EXIT, which every bats test has, the printf or echo
# that loses that race lives to say "write error: Broken pipe" on stderr. run
# joins the line into $output and an assertion on the whole output fails by
# chance: one run of twelve on an idle machine, more on a busy one. Under
# pipefail the pipeline is false though its reader found the line. No bash 5
# run shows the first and no idle run shows either.
#
# This flags, on one line, a printf or an echo whose next reader may leave:
# a grep with -q, -m, -l or -L, a head, a sed that quits at a line, an awk
# with an exit outside its END rule, a read. The reader may stand behind a
# bang, the word if, command, env, timeout with its time or a variable set
# for it, inside a group and under its path (/usr/bin/grep). The writer's
# words may hold a command substitution with a pipe of its own. A here-string
# has no writer and is the mend:
#
#   grep -q "$want" <<< "$list"
#
# In a .bats file only the lines outside a test are read: the helpers a test
# calls under run. Inside a test the line of bash goes to the test's own
# stderr and fails nothing. Every other file is read whole.
#
# Two tests of regressions.bats run it: one over the helpers of the tests and
# every test script under pipefail, one over bin/cleat, install.sh and the
# scripts of docker/. The binary runs under pipefail, so there the shape was
# a wrong answer by chance. Its mends are a test in the shell itself
# (_egress_in_list), a cut by expansion and a here-string.
#
# What it does not see: a pipeline that spans lines, a writer that is a
# function, a loop, a group or a command (a command dies of the signal without
# a word, but under pipefail it fails its pipeline all the same), a reader
# that is a loop which leaves by break, a reader named by a variable ("$GREP")
# or behind a backslash (\grep), a function or another word than those above
# (nohup, xargs, a tool of the tree that bounds a command), text in single
# quotes such as the script of a bash -c, the body of a heredoc and a sed that
# quits by a form other than a line number, a line number out of a variable
# in braces ("${n}q"), a pattern or a q of its own behind a semicolon or a
# brace. An awk is read by its braces: an exit behind an END whose brace
# stands on another line is taken for one outside it. A line is read by
# itself, so a quoted text of several lines is read as code. Nor does it see
# a writer into a process substitution (printf ... > >(grep -q x)), an option
# behind env or command in front of the reader (env -i grep, command -p grep),
# a reader or a writer in quotes ("grep", "printf") or a writer behind a
# backslash (\printf) or a reader that leaves at an error and not at a match
# (jq stops at its first parse error). The other way round it names three
# forms that read to the end: a sed whose script holds a q in quotes
# (sed 's/a/ q /'), an awk that prints the word exit (awk '{ print "exit" }')
# and a grep that looks for the text -q (grep -- -q). It errs towards naming.
#
# Prints file:line for each and exits 1 when there is one. A heredoc or a
# test that never ends is reported too: the lines behind it were not read.
#
#   awk -f pipe_into_leaver.awk test/setup.bash test/unit/*.bats
#
# With -v writers=<names> the writers are those words alone, a list joined
# by bars, in place of printf and echo. The scripts of test/e2e and
# test/manual run the CLI under test through a function of their own
# (cli_eval, xeval), a bash that sources bin/cleat. Such a writer piped into
# a head said "printf: write error: Broken pipe" four times on the bash 3.2
# of a Mac runner. Those scripts run without pipefail, so their own printf
# into a grep -q risks no wrong answer and is not read there. A test of
# e2e_check.bats reads them for the CLI's writers alone:
#
#   awk -v writers='cli_eval|xeval' -f pipe_into_leaver.awk test/e2e/*.sh
#
# Without writers it also reads loops. A loop that can leave (return, exit,
# or a break of its own) while a process substitution writes to it is
# flagged when that writer is a function of the files read, a printf or an
# echo, or a command list:
#
#   while read -r l; do [ "$l" = x ] && return 0; done < <(a_function)
#
# The function goes on writing after the loop has left. On a Mac the pipe
# takes a long write in parts. The catalogue of egress said "printf: write
# error: Broken pipe" into the launch summary that way. The writer of
# a pipeline in the substitution is its last command: an external one there
# dies of the signal without a word. Nothing reads the status of a process
# substitution. The mend is the output taken whole first and a
# here-string. -v allowed=<names> lets the loops of those functions through,
# a list joined by bars. The test that runs this over the product names the
# one loop allowed there and why. A keyword counts at the start of a command
# only (after a separator, the parenthesis of a case arm, then, do, else
# or a bang). It does not see a
# substitution that spans lines, a break with a count of a variable or a
# writer behind a word it does not know (command, env). An exit inside a
# subshell of the loop is taken for one that leaves it.

function flag(why) { print FILENAME ":" FNR ": " why ": " substr(src, 1, 100); bad++ }

# The line twice, each as long as the line: U with every quoted character
# masked, K with only the quoted separators masked. A $( inside double quotes
# opens code again. A comment is cut off both.
#
# DP has the depth of every character of U: how many command substitutions
# it stands in, 9 at the most. The two characters that open one and the one
# that closes it count to the outside. DEEP is the deepest of the line.
function scan(line,    n, i, c, inq, depth, dqd, u, k, q, dp, g) {
  n = length(line); i = 1; inq = ""; depth = 0; dqd = 0; u = ""; k = ""; dp = ""; DEEP = 0
  while (i <= n) {
    c = substr(line, i, 1)
    g = (depth > 9 ? 9 : depth) ""
    if (inq == "'") {
      if (c == "'") inq = ""
      u = u M; k = k (c ~ /[|;&()#'"]/ ? M : c); dp = dp g
      i++; continue
    }
    if (inq == "$'") {
      if (c == "\\") { u = u M M; k = k M M; dp = dp g g; i += 2; continue }
      if (c == "'") inq = ""
      u = u M; k = k (c ~ /[|;&()#'"]/ ? M : c); dp = dp g
      i++; continue
    }
    if (c == "\\") { u = u M M; k = k M M; dp = dp g g; i += 2; continue }
    if (c == "$" && substr(line, i + 1, 1) == "(") {
      depth++; saveq[depth] = inq; savedqd[depth] = dqd; inq = ""
      if (depth > DEEP) DEEP = depth
      u = u "$("; k = k "$("; dp = dp g g; i += 2; continue
    }
    if (inq == "\"") {
      if (c == "\"" && dqd == depth) { inq = ""; u = u M; k = k M; dp = dp g; i++; continue }
      u = u M; k = k (c ~ /[|;&()#'"]/ ? M : c); dp = dp g
      i++; continue
    }
    if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;(|&]/)) break
    if (c == "$" && substr(line, i + 1, 1) == "'") { inq = "$'"; u = u M M; k = k M M; dp = dp g g; i += 2; continue }
    if (c == "'") { inq = "'"; u = u M; k = k M; dp = dp g; i++; continue }
    if (c == "\"") { inq = "\""; dqd = depth; u = u M; k = k M; dp = dp g; i++; continue }
    if (c == ")" && depth) { inq = saveq[depth]; dqd = savedqd[depth]; depth--; g = (depth > 9 ? 9 : depth) "" }
    u = u c; k = k c; dp = dp g
    i++
  }
  U = u; K = k; DP = dp
  if (DEEP > 9) DEEP = 9
}

# U with every character masked that stands deeper than <d> command
# substitutions: the words of a writer at that depth with the pipes, the
# semicolons and the ampersands of the substitutions among them taken away.
function shallow(d,    i, n, v) {
  n = length(U); v = ""
  for (i = 1; i <= n; i++) v = v (substr(DP, i, 1) + 0 > d ? M : substr(U, i, 1))
  return v
}

# True when an awk program has an exit outside its END rule. <p> is the
# reader's words with only the quoted separators masked, so its braces stand.
# Every END rule is taken out by its braces first.
function awk_leaves(p,    i, j, n, c, d) {
  while (match(p, /(^|[^A-Za-z0-9_])END[ \t]*[{]/)) {
    i = RSTART; j = RSTART + RLENGTH; n = length(p); d = 1
    while (j <= n && d > 0) {
      c = substr(p, j, 1)
      if (c == "{") d++
      else if (c == "}") d--
      j++
    }
    p = substr(p, 1, i - 1) " " substr(p, j)
  }
  return (p ~ /(^|[^A-Za-z0-9_])exit([^A-Za-z0-9_]|$)/)
}

# The word that ends the heredoc a line opens, or "" for none. A shift inside
# an arithmetic command is no heredoc.
function heredoc_word(    i, w) {
  i = index(U, "<<")
  if (!i || substr(U, i + 2, 1) == "<" || substr(U, 1, i) ~ /\(\(/) return ""
  w = substr(src, i + 2)
  heretabs = (w ~ /^-/)
  sub(/^-/, "", w)
  sub(/^[ \t]*/, "", w)
  gsub(/["'\\]/, "", w)
  sub(/[^A-Za-z0-9_].*$/, "", w)
  if (w !~ /^[A-Za-z_]/) return ""
  return w
}

# Why the reader that starts at <from> may leave early, or "" when it reads on.
function leaver(from,    su, sk, e, rest, w) {
  rest = substr(U, from)
  e = match(rest, /[|;&)]/)
  su = e ? substr(rest, 1, e - 1) : rest
  sk = substr(K, from, length(su))
  sub(/^[ \t]+/, "", su)
  # A reader inside a group is the reader. So is one behind a bang, the word
  # if, command, env, timeout with its options and its time or a variable
  # set for it, in any order.
  sub(/^[({][ \t]*/, "", su)
  while (1) {
    if (sub(/^(!|if|command|env)[ \t]+/, "", su)) continue
    if (sub(/^timeout[ \t]+((-[sk]|--signal|--kill-after)[ \t]+[^ \t]+[ \t]+|-[^ \t]*[ \t]+)*[^ \t]+[ \t]+/, "", su)) continue
    if (sub(/^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+/, "", su)) continue
    break
  }
  if (su ~ /^read([ \t]|$)/) {
    if (rest ~ /(^|[^A-Za-z0-9_])(while|until|cat)([^A-Za-z0-9_]|$)/) return ""
    return "a read takes one line and leaves"
  }
  w = su
  sub(/[ \t].*$/, "", w)
  # Under its path the reader is the same reader.
  sub(/^.*\//, "", w)
  if (w ~ /^[ef]?grep$/) {
    if (su ~ /[ \t]-[A-Za-z]*[qm][A-Za-z0-9]*([ \t]|$)/ || su ~ /[ \t]--(quiet|silent|max-count)/) return "grep -q and grep -m leave at a match"
    if (su ~ /[ \t]-[A-Za-z]*[lL][A-Za-z]*([ \t]|$)/ || su ~ /[ \t]--files-with(out)?-match/) return "grep -l and grep -L leave at a match"
    return ""
  }
  if (w == "head") return "head leaves when it has its lines"
  if (w == "sed") {
    if (sk ~ /(^|[^A-Za-z0-9_\/\\])[0-9]+[ \t]*q([^A-Za-z0-9_]|$)/) return "this sed quits at a line"
    if (sk ~ /\/[ \t]*q([ \t}]|$)/ || sk ~ ("/[ \t]*q" M)) return "this sed quits at a line"
    if (sk ~ ("[{" M "][ \t]*q[ \t]*([}]|" M "|$)")) return "this sed quits at a line"
    if (sk ~ ("(^|[ \t" M "])[$][{][A-Za-z_][A-Za-z0-9_]*[}][ \t]*q([ \t}" M "]|$)")) return "this sed quits at a line"
    return ""
  }
  if (w ~ /^[gmn]?awk$/) {
    if (awk_leaves(sk)) return "this awk exits before the end"
    return ""
  }
  return ""
}

# Every printf and echo of <v> with the reader its pipe leads to. Why the
# first reader that may leave does so, or "" when none does.
function sweep(v,    rest, off, at, why) {
  rest = v; off = 0
  while (match(rest, WRITER)) {
    at = off + RSTART + RLENGTH
    if (substr(v, at, 1) != "|") {
      why = leaver(at)
      if (why != "") return why
    }
    off = at - 1
    rest = substr(v, at)
  }
  return ""
}

BEGIN {
  M = sprintf("%c", 1); hd = ""; intest = 0
  WRITER = "(^|[^A-Za-z0-9_./$-])(" (writers != "" ? writers : "printf|echo") ")([ \t][^|;&]*)?[|]"
  LOOPS = (writers == "")
  # The functions of every file, before the first line is read: a loop may
  # stand above the function that writes to it.
  if (LOOPS) for (i = 1; i < ARGC; i++) {
    if (ARGV[i] == "" || ARGV[i] ~ /=/) continue
    while ((getline l < ARGV[i]) > 0)
      if (match(l, /^[ \t]*(function[ \t]+)?[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*\(\)/)) {
        fn = substr(l, RSTART, RLENGTH)
        sub(/^[ \t]*(function[ \t]+)?/, "", fn); sub(/[ \t]*\(\)$/, "", fn)
        FUNCS[fn] = 1
      }
    close(ARGV[i])
  }
  nal = split(allowed, al, "|")
  for (i = 1; i <= nal; i++) ALLOWED[al[i]] = 1
}

# True when the text before a keyword at <pos> of U puts it at the start of
# a command.
function cmd_start(pos,    pre) {
  pre = substr(U, 1, pos - 1)
  sub(/^.*[;&|(){]/, "", pre)
  gsub(/^[ \t]+|[ \t]+$/, "", pre)
  return (pre == "" || pre == "then" || pre == "do" || pre == "else" || pre == "!")
}

# The writer of a process substitution that starts right after <from> in U
# (at "< <("), or "" when it is none this guard names.
function subst_writer(from,    rest, i, n, d, c, w, last, k) {
  rest = substr(U, from)
  if (!match(rest, /^[ \t]*<[ \t]*<\(/)) return ""
  rest = substr(rest, RLENGTH + 1)
  n = length(rest); d = 1
  for (i = 1; i <= n && d > 0; i++) {
    c = substr(rest, i, 1)
    if (c == "(") d++
    else if (c == ")") d--
  }
  w = (d == 0) ? substr(rest, 1, i - 2) : rest
  gsub(/>&/, ">" M, w)
  if (w ~ /;|&&|[|][|]/ || w ~ /^[ \t]*[({]/) return "a command list"
  k = split(w, parts, "|")
  last = parts[k]
  sub(/^[ \t]+/, "", last)
  while (sub(/^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+/, "", last)) ;
  sub(/[ \t].*$/, "", last)
  sub(/^.*\//, "", last)
  if (last == "printf" || last == "echo") return "a builtin"
  if (last in FUNCS) return "a function"
  return ""
}

# The loops of the line: a frame for each while, until and for, marked by
# what leaves it and judged at its done.
function loops(    rest, off, at, kw, n, k, why) {
  rest = U; off = 0
  while (match(rest, /(^|[^A-Za-z0-9_$.\/-])(while|until|for|done|return|break|exit)([^A-Za-z0-9_.=\/-]|$)/)) {
    kw = substr(rest, RSTART, RLENGTH)
    sub(/^[^a-z]/, "", kw); sub(/[^a-z]$/, "", kw)
    at = off + RSTART + (substr(rest, RSTART, 1) ~ /[a-z]/ ? 0 : 1)
    off = at + length(kw) - 1
    rest = substr(U, off + 1)
    if (!cmd_start(at)) continue
    if (kw == "while" || kw == "until" || kw == "for") { SP++; LEAVES[SP] = 0; continue }
    if (kw == "break") {
      n = 1
      if (match(rest, /^[ \t]+[0-9]+/)) n = substr(rest, RSTART, RLENGTH) + 0
      for (k = 0; k < n && SP - k >= 1; k++) LEAVES[SP - k] = 1
      continue
    }
    if (kw == "return" || kw == "exit") { for (k = 1; k <= SP; k++) LEAVES[k] = 1; continue }
    if (kw == "done" && SP > 0) {
      why = subst_writer(off + 1)
      if (LEAVES[SP] && why != "" && !(CURF in ALLOWED))
        flag("a loop that can leave reads " why " behind a process substitution")
      SP--
    }
  }
}

FNR == 1 {
  SP = 0; CURF = ""
  if (hd != "") { print prev ":" hdline ": a heredoc that never ends, so the lines behind it were not read"; bad++ }
  if (intest) { print prev ":" testline ": a test that never ends, so the lines behind it were not read"; bad++ }
  hd = ""; intest = 0; prev = FILENAME; bats = (FILENAME ~ /\.bats$/)
}

{
  src = $0
  if (hd != "") {
    t = src
    if (heretabs) sub(/^[\t]*/, "", t)
    if (t == hd) hd = ""
    next
  }
  if (bats && !intest && src ~ /^@test /) {
    # A test on one line opens no body.
    if (src ~ /\{[ \t]*$/) { intest = 1; testline = FNR }
    next
  }
  if (intest && src ~ /^}[ \t]*$/) { intest = 0; next }
  if (LOOPS && !intest && match(src, /^[ \t]*(function[ \t]+)?[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*\(\)/)) {
    CURF = substr(src, RSTART, RLENGTH)
    sub(/^[ \t]*(function[ \t]+)?/, "", CURF); sub(/[ \t]*\(\)$/, "", CURF)
  }
  kw = LOOPS && src ~ /(while|until|for|done|return|break|exit)/
  if (src !~ /[|]/ && src !~ /<</ && !kw) next
  if (src ~ /^[ \t]*#/) next
  scan(src)
  w = heredoc_word()
  if (w != "") { hd = w; hdline = FNR }
  if (intest) next
  if (kw) loops()
  if (src !~ /[|]/ && src !~ /<</) next
  # A descriptor sent to another (2>&1) is no end of the writer's words.
  gsub(/>&/, ">" M, U)
  # The line as it is, then once for each depth of command substitution with
  # everything deeper masked: a pipe inside a substitution among the writer's
  # words is no end of those words.
  why = sweep(U)
  for (d = 0; why == "" && d < DEEP; d++) why = sweep(shallow(d))
  if (why != "") flag(why)
}

END {
  if (hd != "") { print prev ":" hdline ": a heredoc that never ends, so the lines behind it were not read"; bad++ }
  if (intest) { print prev ":" testline ": a test that never ends, so the lines behind it were not read"; bad++ }
  exit bad ? 1 : 0
}
