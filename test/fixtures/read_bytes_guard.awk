# The read builtin of some bash versions does not end a line where a tool
# under the C locale ends it, when the locale of the process is a UTF-8 one.
# Text that one part of cleat measures or counts by awk and another part
# reads by the shell must hold the same lines for both. So every read of
# text in bin/cleat takes its line by its bytes: LC_ALL=C stands on the
# command itself, as the word right in front of it.
#
#   while IFS= LC_ALL=C read -r line; do ...
#   IFS= LC_ALL=C read -r -d '' text < "$file"
#
# The locale of the process stays the user's, since the screens count
# characters in it. For the same reason no function sets it for its reads: a
# local LC_ALL reaches every function that one calls.
#
# This prints file, line and text of each line that calls the read builtin
# without that word right in front of it and exits 1 when there is one:
#
#   LC_ALL=C awk -f read_bytes_guard.awk bin/cleat
#
# It sees a call at the start of a line and behind while, until, if, elif,
# then, else, do, time, a bang, &&, ||, a pipe, an ampersand, a semicolon, an
# opening brace or parenthesis, a command substitution inside double quotes,
# the parenthesis of a case arm, the words builtin and command and any number
# of assignments (IFS=, IFS=$'\t', IFS="$(printf '\t')"). LC_ALL=C has to be
# the last of the assignments. LC_ALL="C" and LC_CTYPE=C are named.
#
# The lines of a here-document are read like every other line, each by
# itself. So are the lines of a text in single quotes that spans lines, up to
# the line that ends it. A read of a text that runs somewhere else is let
# through by the name of the function that holds it, never by its place:
#
#   awk -v allowed='one_function|another' -f read_bytes_guard.awk bin/cleat
#
# A function is one whose name begins in the first column. The test that runs
# this over bin/cleat names every one it lets through and why.
#
# What it does not see: a read in a text in quotes on one line (bash -c
# 'read x', eval "read x") or in double quotes over several lines, a read in
# quotes or behind a backslash ("read", \read), a read named by a variable, a
# read behind another word than those above (nohup, a function that runs its
# arguments), behind a redirection that stands in front of the command
# (< file read x), behind an assignment whose value holds a blank outside
# quotes (IFS=`printf x`), a read with no word and no blank behind it in
# front of a parenthesis ($(read)), what follows an apostrophe in a line of a
# here-document, the second here-document of one line and mapfile. It holds
# no opinion on what LC_ALL is where the word stands twice.
# Two of the shapes it does not see, by name: coproc read x and a read in
# the text of a trap on one line.
#
# The other way round it names a few lines that call nothing: a line of
# prose in a here-document that begins with the word read, a case arm of
# several patterns that begins with it and has blanks between them
# (read | write) and an argument at the start of a line that a backslash
# joins to the one before. It errs towards naming.

function reset_state() { inq = ""; depth = 0; dqd = 0 }

# The line as long as it is, every quoted character masked, into U. The depth
# of command substitutions of each character into DP (9 at the most). The
# characters that open and close one count to the outside. The state goes on
# from the line before. A comment is cut off.
function scan(line,    n, i, c, u, dp, g) {
  n = length(line); i = 1; u = ""; dp = ""
  while (i <= n) {
    c = substr(line, i, 1)
    g = (depth > 9 ? 9 : depth) ""
    if (inq == "'") {
      if (c == "'") inq = ""
      u = u M; dp = dp g; i++; continue
    }
    if (inq == "$'") {
      if (c == "\\") { u = u M M; dp = dp g g; i += 2; continue }
      if (c == "'") inq = ""
      u = u M; dp = dp g; i++; continue
    }
    if (c == "\\") { u = u M M; dp = dp g g; i += 2; continue }
    if (c == "$" && substr(line, i + 1, 1) == "(") {
      depth++; saveq[depth] = inq; savedqd[depth] = dqd; inq = ""
      u = u "$("; dp = dp g g; i += 2; continue
    }
    if (inq == "\"") {
      if (c == "\"" && dqd == depth) inq = ""
      u = u M; dp = dp g; i++; continue
    }
    if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;(|&]/)) break
    if (c == "$" && substr(line, i + 1, 1) == "'") { inq = "$'"; u = u M M; dp = dp g g; i += 2; continue }
    if (c == "'") { inq = "'"; u = u M; dp = dp g; i++; continue }
    if (c == "\"") { inq = "\""; dqd = depth; u = u M; dp = dp g; i++; continue }
    # A parenthesis opened inside a substitution is closed inside it.
    if (c == "(" && depth) { depth++; saveq[depth] = "("; savedqd[depth] = dqd; u = u c; dp = dp g; i++; continue }
    if (c == ")" && depth) {
      inq = (saveq[depth] == "(" ? "" : saveq[depth]); dqd = savedqd[depth]
      depth--; g = (depth > 9 ? 9 : depth) ""
    }
    u = u c; dp = dp g; i++
  }
  U = u; DP = dp
}

# U up to <pos> with every character masked that stands deeper than <d>.
function before(pos, d,    i, v) {
  v = ""
  for (i = 1; i < pos; i++) v = v (substr(DP, i, 1) + 0 > d ? M : substr(U, i, 1))
  return v
}

# True when <pre> ends where a command begins.
function at_start(pre) {
  while (1) {
    sub(/[ \t]+$/, "", pre)
    if (pre == "") return 1
    if (pre ~ ("[$][(]" M "*[)]$")) return 0
    if (pre ~ /[;&|(){`]$/) return 1
    if (!match(pre, /(^|[ \t;&|(){`])(while|until|if|elif|then|else|do|time|!)$/)) return 0
    sub(/(while|until|if|elif|then|else|do|time|!)$/, "", pre)
  }
}

# <pre> without the word the last match found at its end. The character in
# front of the word, when the match holds one, belongs to what is before it.
function cut(pre) { return substr(pre, 1, RSTART - (substr(pre, RSTART, 1) ~ /[A-Za-z_]/ ? 1 : 0)) }

# True when the scanned line calls the read builtin without the word.
function bare_read(    rest, off, at, d, pre, bytes) {
  rest = U; off = 0
  while (match(rest, /(^|[^A-Za-z0-9_.\/$=-])read([ \t;<>&]|$)/)) {
    at = off + RSTART
    if (substr(U, at, 5) !~ /^read/) at++
    off = at + 3
    rest = substr(U, off + 1)
    d = substr(DP, at, 1) + 0
    pre = before(at, d)
    while (match(pre, /(^|[ \t;&|(){`])(builtin|command)[ \t]+$/)) pre = cut(pre)
    bytes = (pre ~ /(^|[ \t;&|(){`])LC_ALL=C[ \t]+$/)
    while (match(pre, ASSIGN)) pre = cut(pre)
    if (at_start(pre) && !bytes) return 1
  }
  return 0
}

# <text> judged as a line of its own. The state of the lines around it stays.
function alone(text,    i, q, d, k) {
  q = inq; d = depth; k = dqd
  for (i = 1; i <= d; i++) { keptq[i] = saveq[i]; keptd[i] = savedqd[i] }
  reset_state(); scan(text); look()
  for (i = 1; i <= d; i++) { saveq[i] = keptq[i]; savedqd[i] = keptd[i] }
  inq = q; depth = d; dqd = k
}

function look() {
  if (bare_read() && !(CURF != "" && CURF in ALLOWED)) { print FILENAME ":" FNR ": " src; bad++ }
}

# The word that ends the here-document a line opens, or "" for none.
function heredoc_word(    i, w) {
  i = index(U, "<<")
  if (!i || substr(U, i + 2, 1) == "<" || substr(U, 1, i) ~ /[(][(]/) return ""
  w = substr(src, i + 2)
  heretabs = (w ~ /^-/)
  sub(/^-/, "", w); sub(/^[ \t]*/, "", w); gsub(/["'\\]/, "", w); sub(/[^A-Za-z0-9_].*$/, "", w)
  return (w ~ /^[A-Za-z_]/) ? w : ""
}

BEGIN {
  M = sprintf("%c", 1); hd = ""; CURF = ""
  ASSIGN = "(^|[ \t;&|(){`])[A-Za-z_][A-Za-z0-9_]*(\\[[^]]*\\])?[+]?=([^ \t;&|()`]|[$][(]" M "*[)])*[ \t]+$"
  n = split(allowed, al, "|")
  for (i = 1; i <= n; i++) ALLOWED[al[i]] = 1
}

function unread() { print prev ":" hdline ": a here-document that never ends"; bad++ }

FNR == 1 { if (hd != "") unread(); hd = ""; CURF = ""; prev = FILENAME; reset_state() }

{
  src = $0
  if (hd != "") {
    t = src
    if (heretabs) sub(/^\t*/, "", t)
    if (t == hd) { hd = ""; next }
    if (src !~ /read/) next
    alone(src)
    next
  }
  # A function begins in the first column. A state other than code there is
  # one this reader lost, but for a text in single quotes.
  if (inq != "'" && match(src, /^[A-Za-z_][A-Za-z0-9_]*[(][)]/)) {
    CURF = substr(src, 1, RLENGTH - 2)
    reset_state()
  }
  if (inq == "'") {
    i = index(src, "'")
    if (src ~ /read/) alone(i ? substr(src, 1, i - 1) : src)
    if (!i) next
  } else if (inq == "" && !depth && src !~ /["'()\\]/ && src !~ /read/ && src !~ /<</) {
    if (src ~ /^}/) CURF = ""
    next
  } else if (inq == "" && src ~ /^[ \t]*#/) next
  scan(src)
  if (src ~ /read/) look()
  w = heredoc_word()
  if (w != "") { hd = w; hdline = FNR }
  if (src ~ /^}/ || src ~ /^[A-Za-z_][A-Za-z0-9_]*[(][)].*}[ \t]*$/) CURF = ""
}

END { if (hd != "") unread(); exit bad ? 1 : 0 }
