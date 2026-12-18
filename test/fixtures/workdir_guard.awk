# cleat stands in / while it runs (the top block of bin/cleat leaves the
# folder the command was typed in before any program starts). The box writes
# every file of its project. A host tool that reads files of its working
# directory would read the box's files if anything brought cleat or a tool it
# starts back into that folder. This guard holds new code to the rule by its
# text. It reads bin/cleat and install.sh and prints one line per finding,
# file, line and what it found. No output is a pass.
#
# It flags:
#   1. a cd, a builtin cd or a command cd, unless it is
#      - a cd to / (cd / or cd -- /),
#      - the only command of a command substitution or a subshell that then
#        prints the folder: $(cd X && pwd), (cd -P X && pwd -P), with
#        CDPATH set for it or not (with no &&, ||, ; or | between the cd and
#        the pwd, so no tool runs there),
#      - the only command of a subshell: (cd X) with nothing after it,
#      - in a function named in ENTER below. After such a cd, until a cd to
#        /, a cd back to "$here" or the end of the function, every command
#        word must be a builtin or one of the words ENTER lists for that
#        function.
#   2. a read of the working folder: $PWD, ${PWD, $(pwd) or a pwd between
#      backquotes, outside the functions READ names and the top block.
#   3. everywhere: pushd, popd, $OLDPWD, env -C, --chdir, -execdir. Also a
#      -C whose folder is neither / nor one of the folders of cleat's own
#      install (REPO_DIR, INSTALL_DIR and the argument of a git helper that
#      is handed one).
#   4. a name of the work folder .cleat.work in code, a line of output
#      included: the host never stats, reads, writes, runs or deletes
#      anything there. The one place it may stand is the value of the
#      constant _WORK_HEAL_SH, the script that runs inside the box (and, as
#      everywhere, a comment or the body of a here-document, the text the
#      box is told). The functions WORK names may name the folder itself:
#      the refusal of a [setup] script that lies in it tests the folder by
#      identity and reads nothing under it.
#
# A cd that follows a backquote is a cd like any other. In a function EXECFD
# names an exec after the cd may only open a descriptor (exec 8<file) as a
# whole command: exec 8<file followed by a word starts that word.
#
# What it does not see: a cd inside the text eval runs (eval "cd X" then a
# tool), a cd inside a quoted text that another shell runs
# (a bash -c of several lines is read line by line as code, which is why the
# functions that hold one are in ENTER), a tool started by a relative path,
# a folder change by a program other than those named in 3 (make -C, tar -C
# with a literal folder), the body of a here-document, a line of output
# (echo, printf, warn, info, error, success) that names a cd as text. Nor
# a command word that follows a line break inside a pipeline.
# Rule 4 sees the name of the work folder only as one word of a line: not a
# name built from parts (n=".cleat"".work", or a folder and a name joined
# later) and not a here-document handed to a shell (bash <<EOF) whose body
# names it, since a body is never read.

function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }

function flag(what) {
  printf "%s:%d: %s: %s\n", FILENAME, FNR, what, trim($0)
}

# The command words of a line: the first word of each part of a list, a
# pipeline, a group, a subshell or a command substitution, past assignments
# and the keywords if, while, until, elif and time.
function words(line,    n, i, j, part, w, k, out) {
  gsub(/\$\(\([^)]*\)\)/, "%", line)
  gsub(/\$\{[^}]*\}/, "%", line)
  gsub(/'[^']*'/, "%", line)
  gsub(/"/, " ", line)
  gsub(/\$\(/, " ; ", line)
  gsub(/&&|\|\||[;|(){}!`]/, " ; ", line)
  n = split(line, part, / ; /)
  out = ""
  for (i = 1; i <= n; i++) {
    k = split(trim(part[i]), w, /[ \t]+/)
    j = 1
    while (j <= k && (w[j] ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/ || w[j] ~ /^(if|while|until|elif|then|do|else|time|fi|done|esac|in|case)$/)) j++
    if (j <= k && w[j] ~ /^([A-Za-z_][A-Za-z0-9_.-]*|\[\[|\[)$/) out = out " " w[j]
  }
  return out
}

# An exec that only opens a descriptor, in a function EXECFD names, is read
# as the builtin : so that any other exec there is still a word to judge.
# Only a whole command: exec N<file with nothing after the file but blanks
# and the end of the line, ||, && or a semicolon. A word after the file is a
# program that exec starts (exec 8<file jq), so that exec stays a word to
# judge.
function fdopen(line,    out, rest, m, t) {
  if (!(fn in EXECFD)) return line
  out = ""
  rest = line
  while (match(rest, /(^|[^A-Za-z0-9_-])exec [0-9]+<[^ \t;&|<>]+/)) {
    m = substr(rest, RSTART, RLENGTH)
    t = substr(rest, RSTART + RLENGTH)
    if (t ~ /^[ \t]*($|\|\||&&|;)/) sub(/exec [0-9]+</, ": <", m)
    out = out substr(rest, 1, RSTART - 1) m
    rest = t
  }
  return out rest
}

BEGIN {
  # Builtins and keywords start no program. They may run anywhere.
  BUILTIN = " [[ [ test true false : return exit local export unset shift set shopt printf echo read cd pwd break continue declare typeset let for while until if case break wait kill trap "
  # The functions that enter a folder on purpose and the only other words
  # that may run there after the cd: functions of the file made of builtins.
  ENTER["_cleat_safe_path"] = " _add_root _fold _under _judge _add_iroot _holds_home _cleat_roots_prep _keep _drop _chain _cmp "
  ENTER["_hook_enter_run_dir"] = " _hook_phys_inside "
  ENTER["_hook_physical_path"] = " "
  ENTER["_reexec_cli"] = " _cleat_locale_user _cleat_locale_pin exec "
  ENTER["_project_settings_snapshot"] = " _fd_holds_path _inode_of "
  # The functions where exec may follow the cd only to open a descriptor
  # (exec 8<file), which starts no program.
  EXECFD["_project_settings_snapshot"] = 1
  # The functions that read the working folder on purpose.
  READ["_cleat_caller_dir"] = 1
  READ["_cleat_safe_path"] = 1
  READ["_hook_enter_run_dir"] = 1
  READ["_hook_physical_path"] = 1
  # The functions that may name the work folder itself (rule 4).
  WORK["_build_setup_payload"] = 1
  # The folders a -C may name.
  CFOLD["\"$REPO_DIR\""] = 1
  CFOLD["\"$INSTALL_DIR\""] = 1
  CFOLD["\"$1\""] = 1
  CFOLD["/"] = 1
}

FNR == 1 { fn = ""; incd = 0; heredoc = ""; top = 0; inheal = 0 }

{
  line = $0
  if (heredoc != "") {
    t = line
    sub(/^[ \t]+/, "", t)
    if (t == heredoc) heredoc = ""
    next
  }
  if (line ~ /^[ \t]*#/ && !inheal) next
  # 4. the work folder, outside the in-box script of _WORK_HEAL_SH. Its value
  # runs from the line that opens it to the line that ends in its quote.
  healline = inheal
  if (line ~ /^_WORK_HEAL_SH='/) { healline = 1; inheal = 1; if (line ~ /^_WORK_HEAL_SH='.*'[ \t]*$/) inheal = 0 }
  else if (inheal && line ~ /'[ \t]*$/) inheal = 0
  if (healline) next
  if (line ~ /\.cleat\.work/ && !(fn in WORK)) {
    wcode = line
    sub(/[ \t]#[^'"]*$/, "", wcode)
    if (wcode ~ /\.cleat\.work/) flag("a name of the work folder .cleat.work")
  }
  # A here-document starts on this line: its body is skipped.
  if (match(line, /<<-?[ \t]*['"]?[A-Za-z_][A-Za-z0-9_]*['"]?/)) {
    tag = substr(line, RSTART, RLENGTH)
    sub(/^<<-?[ \t]*/, "", tag)
    gsub(/['"]/, "", tag)
    heredoc = tag
  }
  if (line ~ /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/) {
    fn = line
    sub(/\(.*/, "", fn)
    incd = 0
  } else if (line ~ /^}/) {
    fn = ""
    incd = 0
  }
  if (line ~ /^if \[\[ "\$\{BASH_SOURCE\[0\]\}" == "\$\{0\}" \]\]; then/) top = 1
  else if (top && line ~ /^fi/) top = 0
  # A comment at the end of the line is no code.
  code = line
  sub(/[ \t]#[^'"]*$/, "", code)
  output = (code ~ /^[ \t]*(echo|printf|warn|info|error|success|warn_sandbox)[ \t]/)

  # 3. everywhere
  if (code ~ /(^|[^A-Za-z0-9_-])(pushd|popd)([ \t;]|$)/) flag("pushd or popd")
  if (code ~ /\$\{?OLDPWD/) flag("a read of OLDPWD")
  if (code ~ /(^|[ \t])env[ \t]+(-[A-Za-z]*[ \t]+)*-C/ || code ~ /--chdir/) flag("a change of folder by env")
  if (code ~ /-execdir/) flag("find -execdir")
  rest = code
  while (match(rest, /[ \t]-C[ \t]+[^ \t;|&)]+/)) {
    arg = substr(rest, RSTART, RLENGTH)
    sub(/^[ \t]-C[ \t]+/, "", arg)
    if (!(arg in CFOLD)) flag("a -C that names " arg)
    rest = substr(rest, RSTART + RLENGTH)
  }

  # 2. a read of the working folder
  if (!top && !(fn in READ) && (code ~ /\$PWD|\$\{PWD|\$\(pwd|`pwd/)) {
    # The words of a substitution that prints the folder it just entered.
    probe = code
    gsub(/\$\((CDPATH='' |CDPATH="" )?cd [^()&|;]*(\$\([^()]*\)[^()&|;]*)*&& pwd( -P)?\)/, "", probe)
    if (probe ~ /\$PWD|\$\{PWD|\$\(pwd|`pwd/) flag("a read of the working folder")
  }

  # 1. a cd
  if (output) next
  # A cd back to the folder the function was called in ends its stay.
  if (fn in ENTER && code ~ /(^|[^A-Za-z0-9_-])cd -- "\$here"/) { incd = 0; next }
  if (!top && fn in ENTER && incd) {
    ws = words(fdopen(code))
    n = split(ws, w, " ")
    for (i = 1; i <= n; i++) {
      if (w[i] == "cd" && code ~ /(^|[^A-Za-z0-9_-])cd (-- )?\/( |;|\)|$)/) { incd = 0; continue }
      if (index(BUILTIN, " " w[i] " ") == 0 && index(ENTER[fn], " " w[i] " ") == 0) flag("the word " w[i] " runs in a folder " fn " entered")
    }
  }
  probe = code
  # The shapes that are let through anywhere.
  gsub(/\$?\((CDPATH='' |CDPATH="" )?(builtin |command )?cd( -P)?( --)? [^()&|;]*(\$\([^()]*(\$\([^()]*\)[^()]*)*\)[^()&|;]*)*&& pwd( -P)?\)/, "", probe)
  gsub(/(^|[^A-Za-z0-9_$-])\((CDPATH='' |CDPATH="" )?cd( -P)?( --)? [^()&|;]*\)/, " ", probe)
  gsub(/(^|[^A-Za-z0-9_-])(builtin |command )?cd (-- )?\/( |;|\)|$)/, " ", probe)
  if (probe ~ /(^[ \t]*|[;&|({!`][ \t]*|\$\([ \t]*|(then|do|else|if)[ \t]+)(CDPATH=[^ ]* )?(builtin |command )?cd( |$)/) {
    if (!top && fn in ENTER) {
      # The words after the cd on its own line run in that folder too.
      incd = 1
      after = code
      sub(/.*(^|[^A-Za-z0-9_-])cd( -P)?( --)? [^ ;&|)]*/, "", after)
      ws = words(fdopen(after))
      n = split(ws, w, " ")
      for (i = 1; i <= n; i++)
        if (index(BUILTIN, " " w[i] " ") == 0 && index(ENTER[fn], " " w[i] " ") == 0) flag("the word " w[i] " runs in a folder " fn " entered")
      next
    }
    flag("a cd")
  }
}
