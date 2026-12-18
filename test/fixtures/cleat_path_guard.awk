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
# A second rule (Y14 of the lead's rulings) flags a call of
# _project_proposal_file outside the functions CALLERS names, each with why
# it may name the file the box writes. A new reader that takes the path from
# _project_proposal_file is then a finding too.
#
# What it does not see: a path joined in pieces (d="$p/"; f="${d}.cleat"),
# one printed by printf with a format ('%s/.cleat'), one built inside a text
# that eval or another shell runs, a name read from a file or from the
# environment. Nor does it see a reader that is handed a path some allowed
# function built, or a call by a name held in a variable. A comment line is
# not read.

BEGIN {
  ALLOWED["_project_proposal_file"] = 1
  # Cleat's own install folder, ~/.cleat, is no project.
  ALLOWED["_migrate_state_files"] = 1
  # The one read of the file: a host-only copy through the reader that
  # refuses a link, a FIFO and a device.
  CALLERS["_cfg_snapshot"] = 1
  # Names the file in the warnings about it. What applies is read from the
  # copy.
  CALLERS["resolve_caps"] = 1
  # Compare a target of cleat config with the path to know an edit of a
  # project's file. They read nothing of it.
  CALLERS["_cfg_edit_begin"] = 1
  CALLERS["_cfg_edit_ready"] = 1
  CALLERS["_config_view_file"] = 1
  # The writers of cleat config: the file is where their write goes.
  CALLERS["cmd_config"] = 1
  CALLERS["_config_editor_save"] = 1
  CALLERS["_generate_project_cleat"] = 1
  CALLERS["_config_generate_project"] = 1
  # cleat trust: the warning about unknown names in the file it approves.
  CALLERS["_trust_approve"] = 1
  # cleat trust --revert writes the approved copy back into the file.
  CALLERS["_trust_revert"] = 1
}

/^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { fn = $1; sub(/\(\).*/, "", fn) }

{
  line = $0
  sub(/^[ \t]+/, "", line)
  if (line ~ /^#/) next
  if (line ~ /(\$(\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?!$-])|[)"'])\/\.cleat([^.A-Za-z0-9_-]|$)/) {
    if (!(fn in ALLOWED)) printf "%s:%d: %s: %s\n", FILENAME, FNR, fn, line
  }
  if (line ~ /(^|[^A-Za-z0-9_])_project_proposal_file([^A-Za-z0-9_(]|$)/) {
    if (!(fn in CALLERS)) printf "%s:%d: %s: %s\n", FILENAME, FNR, fn, line
  }
}
