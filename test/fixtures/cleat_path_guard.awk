# The host reads no value from a project's .cleat, only its approved copy
# (concept/16, round C of v1.7.0). Every reader takes the copy through
# _project_caps_file. The file in the project is named by
# _project_proposal_file alone, which the snapshot, cleat trust, the writers
# of cleat config and the warnings about the file call. This guard holds new
# code to that rule by its text. It reads bin/cleat and prints one line per
# finding: file, line, function and the line. No output is a pass.
#
# It flags a path that ends in /.cleat built from an expansion: a variable
# ($p/.cleat, ${project}/.cleat, $1/.cleat), a command substitution
# ($(...)/.cleat) or a quoted word ("$p"/.cleat), outside the functions
# ALLOWED names. The name may be followed by nothing a file name holds, so
# .cleat.env and .cleat.<box> are not flagged.
#
# What it does not see: a path joined in pieces (d="$p/"; f="${d}.cleat"),
# one printed by printf with a format ('%s/.cleat'), one built inside a text
# that eval or another shell runs, a name read from a file or from the
# environment. Nor does it see a reader that is handed a path some allowed
# function built. A comment line is not read.

BEGIN {
  ALLOWED["_project_proposal_file"] = 1
  # Cleat's own install folder, ~/.cleat, is no project.
  ALLOWED["_migrate_state_files"] = 1
}

/^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { fn = $1; sub(/\(\).*/, "", fn) }

{
  line = $0
  sub(/^[ \t]+/, "", line)
  if (line ~ /^#/) next
  if (line ~ /(\$(\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?!$-])|[)"'])\/\.cleat([^.A-Za-z0-9_-]|$)/) {
    if (!(fn in ALLOWED)) printf "%s:%d: %s: %s\n", FILENAME, FNR, fn, line
  }
}
