#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/prove-claude-bites.sh: proves that egress-claude.sh fails when the
# product is broken. It makes copies of bin/cleat with one line changed, runs
# the cases that line exists for against each copy and checks each case fails.
#
#   ./test/e2e/bottle.sh run e2e test/e2e/prove-claude-bites.sh --assume-validated
#
# Each break is one exact line, inside one named function or, for a setting
# the CLI declares outside any function, in the whole file ("(top)"). A
# refactor that moves the line stops this script with a message instead of
# proving nothing.
#
# Two breaks are not a line of the CLI ("(env)"). Case C05 reads Claude Code
# itself: a deny of WebSearch in the project's settings takes the tool away.
# Cleat has no line in that. Its break hands the case a deny file that denies
# nothing, so the case must see that the tool is still there. The other one
# hands the cases words no Claude Code prompt carries, which is how a Claude
# Code with a new screen looks from here. The case must then end "blind":
# never ok and never FAIL, because nothing of cleat was judged.
#
# How a case must end is the third field: FAIL, BLIND, or SETUP for a break
# the case script must refuse to run any case on (a policy wider than the core
# pack, in what cleat resolves or in what the running gateway enforces).
#
# C07 and C10 were known gaps until the rulings of 2026-11-27 (T2-1, T2-2).
# Both hold now and each has a break of its own: the list of the calls the
# tools in the box make by themselves emptied fails C07, the acceptance of
# Bypass Permissions taken out of the refresh fails C10. Beside them stay the
# breaks of what was strict in them before: a host no finding names, a report
# that does not match the denial log and a relay advisory in the session's text.
#
# C12 to C14 hold round S: the host's id on the exec, the resume command at
# the end, the move by /clear through Cleat's own hook, the refusal of a
# conversation open in another terminal and the line of a session with no
# message. Each has a break of its own.
#
# C18 and C19 hold round L: Cleat's hook takes the first start only, so a
# claude -p the agent starts inside a session leaves the session's id
# alone (its break is a hook that writes at every start). A /branch moves
# the terminal into a new conversation and the hook follows it (its break
# is a hook that leaves a filled file alone at a fork).
#
# C15 to C17 hold round K: the section for Claude in the CLAUDE.md a box
# reads, its switch at a real launch and the heal of the work folder's
# .gitignore from inside the box, never through a planted link. Each has a
# break of its own.
#
# The cases that need a real key (C20 to C24) have no break here. They have
# never run.
#
# --check makes every broken copy and runs nothing. It needs no engine, so the
# unit suite runs it on every leg: a line of the table that no longer matches
# the CLI is seen there and not only when somebody runs this in a bottle.
#
# The work directory is the case script's root with "-bites" added. It is
# held to the root's own rules before anything in it is removed: an absolute
# path of plain characters, a plain directory and one this script made (it
# leaves a mark file) or an empty one. --check works in a directory of its
# own from mktemp and removes it.
#
# Written for bash 3.2 and BSD coreutils, like its neighbours.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SELF_DIR/../.." && pwd)"
CASES_SCRIPT="$SELF_DIR/egress-claude.sh"
CLI="$REPO/bin/cleat"

# name ~ cases ~ how each case must end ~ function ~ the whole old line ~ the whole new line
#   how it must end: FAIL, BLIND, or SETUP (the run ends at its setup and no
#   case runs).
#   function: a function of bin/cleat, (top) for the whole file, or (env) for
#   a variable handed to the case script, named in the old-line field.
breaks() {
  cat <<'BREAKS_END'
relay-address-wrong~C01,C04,C06,C11~FAIL~(top)~_EGRESS_SHIM_PORT=3128~_EGRESS_SHIM_PORT=3129
telemetry-setting-dropped~C02,C07,C08~FAIL~(top)~_EGRESS_PAIRED_ENV=(-e "DISABLE_TELEMETRY=1" -e "DISABLE_ERROR_REPORTING=1"~_EGRESS_PAIRED_ENV=(-e "DISABLE_ERROR_REPORTING=1"
error-reporting-setting-dropped~C08~FAIL~(top)~_EGRESS_PAIRED_ENV=(-e "DISABLE_TELEMETRY=1" -e "DISABLE_ERROR_REPORTING=1"~_EGRESS_PAIRED_ENV=(-e "DISABLE_TELEMETRY=1"
connectors-setting-dropped~C08~FAIL~(top)~  -e "ENABLE_CLAUDEAI_MCP_SERVERS=false" -e "CLAUDE_CODE_DISABLE_ARTIFACT=1")~  -e "CLAUDE_CODE_DISABLE_ARTIFACT=1")
artifact-setting-dropped~C08~FAIL~(top)~  -e "ENABLE_CLAUDEAI_MCP_SERVERS=false" -e "CLAUDE_CODE_DISABLE_ARTIFACT=1")~  -e "ENABLE_CLAUDEAI_MCP_SERVERS=false")
node-switch-dropped~C03,C08~FAIL~(top)~  -e "NODE_USE_ENV_PROXY=1")~  )
report-says-nothing~C08~FAIL~_maybe_report_egress_denials~  [ -n "$rows" ] || return 0~  return 0
report-names-a-host-nobody-called~C07,C08~FAIL~_maybe_report_egress_denials~  [ -n "$rows" ] || return 0~  [ -n "$rows" ] || return 0; rows="$rows"$'\n'"$(printf '%s\n' "$rows" | head -n 1 | sed 's/host=[^ ]*/host=http-intake.logs.us5.datadoghq.com/')"
report-keeps-a-host-back~C07,C08~FAIL~_maybe_report_egress_denials~  [ -n "$rows" ] || return 0~  [ -n "$rows" ] || return 0; rows="$(printf '%s\n' "$rows" | grep -v "$(printf '%s\n' "$rows" | head -n 1 | sed 's/.* \(host=[^ ]*\) .*/\1/') ")"
shim-advisory-at-every-launch~C06,C07,C08,C09,C10,C11~FAIL~_egress_shim_note~  [ "$_EG_SKIP_SHIM_NOTE" = 1 ] && return 0~  _egress_shim_words; return 0
summary-loses-its-egress-row~C06~FAIL~_egress_summary_row~    echo -e "  ${DIM}Egress:${RESET}     ${BOLD}${_word}${RESET}  ${_tone}·  ${_desc}${RESET}"~    :
launch-never-starts-claude~C06~FAIL~cmd_start~  exec_claude "$cname" --dangerously-skip-permissions~  sleep 600
switch-not-on-the-exec~C09~FAIL~exec_claude~  _emd_exec_env "$cname"~  :
switch-set-to-zero~C09~FAIL~_emd_exec_env~  _EMD_ENV=(-e "${_EMD_VAR}=1")~  _EMD_ENV=(-e "${_EMD_VAR}=0")
switch-from-project-ignored~C25~FAIL~resolve_caps~    if [[ "$_PCAPS_UNSAFE_RM" == 1 ]] && _cfg_rm_honoured "$project" "$box"; then~    if false; then
switch-from-project-without-record~C25~FAIL~_cfg_rm_honoured~  local sec=caps~  return 0
acceptance-not-put-back~C10~FAIL~_refresh_settings_overlays~          _rso="$(jq 'del(.hooks) | .skipDangerousModePermissionPrompt = true' "${HOME}/.claude/settings.json" 2>/dev/null)" || { _rso=""; _rso_jq=1; }~          _rso="$(jq 'del(.hooks)' "${HOME}/.claude/settings.json" 2>/dev/null)" || { _rso=""; _rso_jq=1; }
tools-list-emptied~C07~FAIL~(top)~_EGRESS_REPORT_TOOL_HOSTS='downloads.claude.ai Claude Code at start~_EGRESS_REPORT_TOOL_HOSTS=''; : '
section-layer-dropped~C15,C17~FAIL~_generate_kit_overlay~  _cleat_section_layer "$kit_dir" >> "$kit_dir/CLAUDE.md"~  :
section-not-written-at-create~C15~FAIL~cmd_run~  _cleat_section_launch "$cname" "$project" "$box"~  :
section-not-composed-by-cleat-claude~C16~FAIL~cmd_claude~  _cleat_section_launch "$cname" "$project" "$box"~  :
section-switch-ignored~C16~FAIL~_cleat_section_on~  [[ "$v" != off ]]~  true
heal-not-on-the-exec~C16~FAIL~exec_claude~        '"$_WORK_HEAL_SH"'~        :
heal-through-a-folder-link~C17~FAIL~(top)~  ( cd -P -- "$w" && [ "$(pwd -P)" = "$(cd -P /workspace && pwd -P)/.cleat.work" ] && [ ! -e .gitignore ] && [ ! -L .gitignore ] && set -C && printf "*\n" > .gitignore ) 2>/dev/null || :~  ( cd -P -- "$w" && [ ! -e .gitignore ] && [ ! -L .gitignore ] && set -C && printf "*\n" > .gitignore ) 2>/dev/null || :
deny-leaves-the-packs-in~C06~SETUP~_egress_cmd_edit~        packs="$(_egress_list_without "$packs" "$a")"~        :
gateway-never-rereads-the-policy~C06~SETUP~_egress_reload~  _egress_admin "$1" reload >/dev/null || return 1~  :
host-id-not-passed~C12~FAIL~_session_argv_take~    [[ -z "$id" ]] || { _EC_SA+=(--session-id "$id"); _EC_SID="$id"; }~    :
end-names-no-id~C12,C13~FAIL~_session_end_say~      success "Session ended. Resume with: ${BOLD}${cmd}${RESET}"~      success "Session ended. Resume with: ${BOLD}cleat resume${RESET}"
hook-file-not-named~C13~FAIL~exec_claude~    _session_hook_arm~    :
open-conversation-resumed~C12~FAIL~_session_open_tty~    [[ -n "$sid" && "$sid" == "$2" ]] || continue~    continue
resume-ignores-the-id~C13~FAIL~cmd_resume~  [[ -z "${_RESUME_ID_UUID:-}" ]] || _sid="$_RESUME_ID_UUID"~  :
short-id-twelve~C12,C13~FAIL~_session_short_id~  local sdir="$1" uuid="$2" n=8 f b clash~  local sdir="$1" uuid="$2" n=12 f b clash
hook-takes-every-start~C18~FAIL~(top)~_SESSION_HOOK_ENTRY='{"hooks":[{"type":"command","command":"d=$(head -c 65536; cat >/dev/null); f=${CLEAT_SESSION_FILE:-}; case $f in /tmp/cleat-clip/.session.*) ;; *) exit 0;; esac; s=${d#*session_id??}; s=${s#?}; s=${s%%[!0123456789abcdef-]*}; [ ${#s} -gt 0 ] || exit 0; r=${d#*'"'"'\"hook_event_name\":\"SessionStart\",\"source\":\"'"'"'}; r=${r%%[!abcdefghijklmnopqrstuvwxyz]*}; case $r in clear|resume|compact|fork) ;; *) [ -s $f ] && exit 0;; esac; echo $s >$f.t 2>/dev/null && mv -f $f.t $f 2>/dev/null; exit 0"}]}'~_SESSION_HOOK_ENTRY='{"hooks":[{"type":"command","command":"d=$(head -c 65536; cat >/dev/null); f=${CLEAT_SESSION_FILE:-}; case $f in /tmp/cleat-clip/.session.*) ;; *) exit 0;; esac; s=${d#*session_id??}; s=${s#?}; s=${s%%[!0123456789abcdef-]*}; [ ${#s} -gt 0 ] || exit 0; r=${d#*'"'"'\"hook_event_name\":\"SessionStart\",\"source\":\"'"'"'}; r=${r%%[!abcdefghijklmnopqrstuvwxyz]*}; echo $s >$f.t 2>/dev/null && mv -f $f.t $f 2>/dev/null; exit 0"}]}'
hook-skips-a-fork~C19~FAIL~(top)~_SESSION_HOOK_ENTRY='{"hooks":[{"type":"command","command":"d=$(head -c 65536; cat >/dev/null); f=${CLEAT_SESSION_FILE:-}; case $f in /tmp/cleat-clip/.session.*) ;; *) exit 0;; esac; s=${d#*session_id??}; s=${s#?}; s=${s%%[!0123456789abcdef-]*}; [ ${#s} -gt 0 ] || exit 0; r=${d#*'"'"'\"hook_event_name\":\"SessionStart\",\"source\":\"'"'"'}; r=${r%%[!abcdefghijklmnopqrstuvwxyz]*}; case $r in clear|resume|compact|fork) ;; *) [ -s $f ] && exit 0;; esac; echo $s >$f.t 2>/dev/null && mv -f $f.t $f 2>/dev/null; exit 0"}]}'~_SESSION_HOOK_ENTRY='{"hooks":[{"type":"command","command":"d=$(head -c 65536; cat >/dev/null); f=${CLEAT_SESSION_FILE:-}; case $f in /tmp/cleat-clip/.session.*) ;; *) exit 0;; esac; s=${d#*session_id??}; s=${s#?}; s=${s%%[!0123456789abcdef-]*}; [ ${#s} -gt 0 ] || exit 0; r=${d#*'"'"'\"hook_event_name\":\"SessionStart\",\"source\":\"'"'"'}; r=${r%%[!abcdefghijklmnopqrstuvwxyz]*}; case $r in clear|resume|compact) ;; *) [ -s $f ] && exit 0;; esac; echo $s >$f.t 2>/dev/null && mv -f $f.t $f 2>/dev/null; exit 0"}]}'
no-conversation-says-resume~C14~FAIL~_session_end_say~      success "Session ended with no conversation to resume."~      success "Session ended. Resume with: ${BOLD}cleat resume${RESET}"
deny-that-denies-nothing~C05~FAIL~(env)~CLEAT_E2E_CLAUDE_DENY~{"permissions":{"deny":[]}}
a-screen-these-cases-do-not-know~C06~BLIND~(env)~CLEAT_E2E_CLAUDE_PROMPT~words no screen of Claude Code carries
BREAKS_END
}
BREAKS="$(breaks)"

say() { printf '%s\n' "$*"; }
die() { printf '\nprove-claude-bites: %s\n' "$*" >&2; exit 2; }

OPT_ONLY="" OPT_LIST=0 OPT_CHECK=0 PASS_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --list) OPT_LIST=1 ;;
    --check) OPT_CHECK=1 ;;
    --only) [ $# -ge 2 ] || die "--only needs names"; OPT_ONLY="$OPT_ONLY $2"; shift ;;
    --only=*) OPT_ONLY="$OPT_ONLY ${1#--only=}" ;;
    --assume-validated) PASS_ARGS+=(--assume-validated) ;;
    --help|-h) sed -n '3,45p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done
OPT_ONLY="$(printf '%s' "$OPT_ONLY" | tr ',' ' ')"

if [ "$OPT_LIST" = 1 ]; then
  printf '%s\n' "$BREAKS" | awk -F'~' 'NF >= 3 && $1 != "" { printf "%-34s %-24s must end: %s\n", $1, $2, $3 }'
  exit 0
fi

[ -f "$CLI" ] || die "no CLI at $CLI"
[ -f "$CASES_SCRIPT" ] || die "the case script is missing: $CASES_SCRIPT"
WORK_MARK=".cleat-e2e-bites"
if [ "$OPT_CHECK" = 1 ]; then
  # Nothing is run, so nothing outlives this: a directory of its own.
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/cleat-e2e-claude-bites.XXXXXX")" || die "mktemp could not make a work directory"
  [ -d "$WORK" ] || die "mktemp made no work directory"
else
  [ -n "${HOME:-}" ] || die "HOME is not set"
  WORK_ROOT="${CLEAT_E2E_CLAUDE_ROOT:-$HOME/.cleat-e2e-claude}"
  WORK_ROOT="${WORK_ROOT%/}"
  WORK="$WORK_ROOT-bites"
  # The rules the case script holds its root to, before anything is removed.
  case "$WORK" in /*) ;; *) die "the work directory must be an absolute path: $WORK" ;; esac
  case "$WORK" in *[!A-Za-z0-9/._-]*) die "the work directory may hold only letters, digits, / . _ and -: $WORK" ;; esac
  case "$WORK_ROOT" in
    ""|/|"$HOME"|/Users|/home|/tmp|/var|/private) die "CLEAT_E2E_CLAUDE_ROOT must be a directory of its own, not ${WORK_ROOT:-/}" ;;
  esac
  if [ -e "$WORK" ] || [ -L "$WORK" ]; then
    if [ ! -d "$WORK" ] || [ -L "$WORK" ]; then die "the work directory is not a plain directory: $WORK"; fi
    if [ ! -f "$WORK/$WORK_MARK" ] && [ -n "$(ls -A "$WORK" 2>/dev/null)" ]; then
      die "the work directory exists, is not empty and was not made by this script: $WORK"
    fi
    rm -rf "$WORK"
  fi
  mkdir -p "$WORK" || die "cannot create $WORK"
  : > "$WORK/$WORK_MARK" || die "cannot write in $WORK"
fi

# The copy of <src> with exactly one line changed: inside one function, or
# anywhere in the file when the function is (top).
break_line() {                           # <src> <dst> <function> <old line> <new line>
  local n
  n="$(E_FN="$3" E_OLD="$4" awk 'BEGIN { top = (ENVIRON["E_FN"] == "(top)"); f = top }
    !top && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { n++ }
    !top && f && $0 == "}" { f = 0 }
    END { print n + 0 }' "$1")"
  [ "$n" = 1 ] || die "the break expects exactly one line in $3 reading: $4 (found $n)"
  E_FN="$3" E_OLD="$4" E_NEW="$5" awk 'BEGIN { top = (ENVIRON["E_FN"] == "(top)"); f = top }
    !top && index($0, ENVIRON["E_FN"] "()") == 1 { f = 1 }
    f && $0 == ENVIRON["E_OLD"] { print ENVIRON["E_NEW"]; next }
    !top && f && $0 == "}" { f = 0 }
    { print }' "$1" > "$2" || die "could not write $2"
  n="$(diff "$1" "$2" | grep -c '^[<>]')"
  [ "$n" = 2 ] || die "the break changed $((n / 2)) lines, not one"
  chmod 0755 "$2"
}

N=0 N_BAD=0
while IFS='~' read -r name cases must fn old new; do
  [ -n "$name" ] || continue
  if [ -n "${OPT_ONLY// /}" ]; then case " $OPT_ONLY " in *" $name "*) ;; *) continue ;; esac; fi
  N=$((N + 1))
  out="$WORK/$name.out"
  args=(--only "$cases")
  if [ "$OPT_CHECK" = 1 ]; then
    if [ "$fn" = "(env)" ]; then
      grep -q "$old" "$CASES_SCRIPT" || die "the case script no longer reads $old"
    else
      break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
      bash -n "$WORK/cleat-$name" 2>/dev/null || die "the broken copy for $name is not a script bash can read"
    fi
    case "$must" in FAIL|BLIND|SETUP) ;; *) die "the break table asks for an ending this script does not know: $must" ;; esac
    printf 'breaks %-34s one line of %s, for %s\n' "$name" "$fn" "$cases"
    continue
  fi
  if [ "$fn" = "(env)" ]; then
    env "$old=$new" bash "$CASES_SCRIPT" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} "${args[@]}" > "$out" 2>&1 </dev/null
  else
    break_line "$CLI" "$WORK/cleat-$name" "$fn" "$old" "$new"
    args+=(--cleat "$WORK/cleat-$name")
    bash "$CASES_SCRIPT" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} "${args[@]}" > "$out" 2>&1 </dev/null
  fi
  run_rc=$?
  last="$(grep -E '^(PASS|FAIL):' "$out" | tail -n 1)"
  ok=1
  # Whatever the break, a run that was broken ends FAIL: with status 1.
  case "$last" in FAIL:*) ;; *) ok=0; printf 'NO BITE %-33s the run must end FAIL: and ended: %s\n' "$name" "${last:-with no verdict line}" ;; esac
  [ "$run_rc" = 1 ] || { ok=0; printf 'NO BITE %-33s the run must end with status 1 and ended with %s\n' "$name" "$run_rc"; }
  if [ "$must" = SETUP ]; then
    # The case script must refuse the whole run: no case line at all.
    line="$(grep -E '^FAIL +setup ' "$out" | head -n 1)"
    if [ -n "$line" ] && ! grep -q -E '^(ok|FAIL|known|skip|blind) +C[0-9]' "$out"; then
      printf 'bites  %-34s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
      grep -A1 -E '^FAIL +setup ' "$out" | sed -n '2p' | cut -c1-200
    else
      ok=0
      printf 'NO BITE %-33s the setup must fail and no case may run. The run read: %s\n' "$name" "$(grep -E '^(ok|FAIL|known|skip|blind) ' "$out" | head -n 2 | cut -c1-60 | tr '\n' ' ')"
    fi
  else
    for c in $(printf '%s' "$cases" | tr ',' ' '); do
      line="$(grep -E "^(ok|FAIL|known|skip|blind) +$c " "$out" | head -n 1)"
      one=1
      case "$must" in
        FAIL) case "$line" in FAIL*) ;; *) one=0 ;; esac ;;
        BLIND) case "$line" in blind*) ;; *) one=0 ;; esac ;;
        *) die "the break table asks for an ending this script does not know: $must" ;;
      esac
      if [ "$one" = 1 ]; then
        printf 'bites  %-34s %s\n' "$name" "$(printf '%s' "$line" | cut -c1-90)"
        grep -A2 -E "^FAIL +$c " "$out" | sed -n '2p' | cut -c1-200
      else
        ok=0
        printf 'NO BITE %-33s %s must end %s and ended: %s\n' "$name" "$c" "$must" "${line:-with no line}"
      fi
    done
  fi
  [ "$ok" = 1 ] || N_BAD=$((N_BAD + 1))
done <<EOF
$BREAKS
EOF

if [ "$OPT_CHECK" = 1 ]; then
  rm -rf "$WORK"
  say "PASS: $N breaks, each still one line of the CLI. Nothing was run."
  exit 0
fi
say ""
say "  logs: $WORK"
if [ "$N_BAD" = 0 ] && [ "$N" -gt 0 ]; then
  # Every break was caught, so the broken copies have done their work. The
  # outputs of the runs stay as the evidence.
  rm -f "$WORK"/cleat-*
  say "PASS: $N breaks, each caught by the cases it was made for"
  exit 0
fi
say "FAIL: $N_BAD of $N breaks were not caught"
exit 1
