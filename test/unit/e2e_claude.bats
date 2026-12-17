#!/usr/bin/env bats
# The parts of test/e2e/egress-claude.sh that need no engine: its case list,
# its refusals, the table of its bite script and its two helpers, the stand-in
# for the model and the terminal driver. The suite runs this file on every
# leg, so the Mac legs prove them under bash 3.2 and the system's Python.
# What only a real engine can show is the case script's own business.
load "../setup"

setup() {
  _common_setup
  E2E="$PROJECT_ROOT/test/e2e"
  FAKEMODEL="$E2E/lib/fakemodel.py"
  TTYDRIVE="$E2E/lib/ttydrive.py"
  mkdir -p "$TEST_TEMP/stubbin"
  # A docker that records that it was asked and answers nothing.
  export DOCKER_ASKED="$TEST_TEMP/docker.asked"
  printf '#!/bin/sh\necho "$*" >> "$DOCKER_ASKED"\nexit 1\n' > "$TEST_TEMP/stubbin/docker"
  chmod +x "$TEST_TEMP/stubbin/docker"
  FM_PID=""
  FM_PIDS=""
  # How long fm_start waits is a test's to say and never the caller's of
  # bats: a number left in the environment would be the wait of every start.
  unset FM_WAIT
}

teardown() {
  local p
  for p in $FM_PIDS; do kill "$p" 2>/dev/null || true; done
  _common_teardown 2>/dev/null || true
}

need_python() { command -v python3 >/dev/null 2>&1 || skip "python3 is not installed"; }

# One function of a script, as the script defines it, for a test that calls
# the real code with no engine: the text from "name() {" to its closing brace.
fn_of() {                                # <script> <function>...
  local script="$1" f
  shift
  for f in "$@"; do
    E_FN="$f" awk 'index($0, ENVIRON["E_FN"] "() {") == 1 { p = 1 } p { print } p && $0 == "}" { exit }' "$script"
  done
}

# The stand-in with its script and its record under TEST_TEMP, on a port the
# kernel hands it. FM_PORT is read off the stand-in's own "listening" line:
# no second process picks a port that a third can take before it is bound.
# A port may be given, for the tests of that.
#
# When the stand-in does not come up within FM_WAIT tenths of a second (ten
# seconds unless a test says less), the failure says what the stand-in
# printed and whether its process is still running, so that a failure on a
# machine nobody can look into explains itself. A stand-in that did not come
# up is ended here: nothing of a failed start is left running.
fm_start() {                             # <script json> [<port>]
  need_python
  local i=0 line state
  printf '%s\n' "$1" > "$TEST_TEMP/script.json"
  : > "$TEST_TEMP/requests.jsonl"
  # Emptied here and not by the redirection of the background command, which
  # opens the file some time after this function went on: the loop below
  # would read the line of a stand-in started before this one.
  : > "$TEST_TEMP/fm.out"
  # Without descriptor 3, which is where bats writes its results: a stand-in
  # that outlived its test would keep the whole file waiting for its end.
  python3 "$FAKEMODEL" "${2:-0}" "$TEST_TEMP/script.json" "$TEST_TEMP/requests.jsonl" >> "$TEST_TEMP/fm.out" 2>&1 3>&- &
  FM_PID=$!
  FM_PIDS="$FM_PIDS $FM_PID"
  FM_PORT=""
  while [ "$i" -lt "${FM_WAIT:-100}" ]; do
    # read is true only for a line that has its end, so a port is never
    # taken from a line half written.
    while IFS= read -r line; do
      case "$line" in
        "fakemodel listening on 127.0.0.1:"*) FM_PORT="${line##*:}" ;;
      esac
    done < "$TEST_TEMP/fm.out"
    case "$FM_PORT" in ''|*[!0-9]*) FM_PORT="" ;; *) return 0 ;; esac
    kill -0 "$FM_PID" 2>/dev/null || break
    i=$((i + 1))
    sleep 0.1
  done
  if kill -0 "$FM_PID" 2>/dev/null; then
    state="its process $FM_PID was still running and is ended now"
    kill "$FM_PID" 2>/dev/null || true
    wait "$FM_PID" 2>/dev/null || true
  else
    state=0
    wait "$FM_PID" 2>/dev/null || state=$?
    state="its process $FM_PID had ended by itself with status $state"
  fi
  {
    echo "fm_start: the stand-in did not say that it listens, waited $i tenths of a second of ${FM_WAIT:-100}"
    echo "fm_start: $state"
    if [ -s "$TEST_TEMP/fm.out" ]; then
      echo "fm_start: what it printed:"
      sed -e 's/^/  /' "$TEST_TEMP/fm.out" | head -n 40
    else
      echo "fm_start: it printed nothing"
    fi
  } >&2
  FM_PID=""
  return 1
}
# fm_start for a test that expects the start to fail and calls it under run.
# A stand-in that came up against the expectation is ended before the
# subshell of run is left, where its process number would be lost.
fm_start_refused() {                     # <script json> [<port>]
  local rc=0
  fm_start "$@" || rc=$?
  if [ "$rc" = 0 ]; then
    echo "fm_start: the stand-in came up, on port $FM_PORT"
    kill "$FM_PID" 2>/dev/null || true
    wait "$FM_PID" 2>/dev/null || true
  fi
  return "$rc"
}
# One request to the stand-in. The body comes from a small Python program so
# that no test depends on curl.
fm_post() {                              # <python expression that builds the body>
  python3 - "$FM_PORT" "$1" <<'PY'
import json, sys, urllib.request
body = eval(sys.argv[2])
req = urllib.request.Request("http://127.0.0.1:%s/v1/messages?beta=true" % sys.argv[1],
                             data=json.dumps(body).encode(), headers={"content-type": "application/json", "x-api-key": "never-recorded"})
with urllib.request.urlopen(req, timeout=10) as r:
    sys.stdout.write(r.read().decode())
PY
}
TURN_TOOLS='[{"name": "Bash"}, {"name": "Read"}]'

@test "egress-claude: the case list needs no engine and names every case once" {
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --list
  assert_success
  assert_line --index 0 --partial "C01  "
  assert_output --partial "C07  a session that asks for nothing ends with no amber report: the calls of the tools are named as such and the log keeps each"
  # One known gap, C27 of round F: a hook or a wrapper the box writes.
  assert_line --partial "C27  round F: with the rm switch off a PermissionRequest hook"
  assert_output --partial "(known gap: F12 of round F)"
  run bash -c 'grep -c "known gap" <<< "$1"' _ "$output"
  assert_output "1"
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --list
  assert_output --partial "C11  step 2.25c by script:"
  assert_output --partial "C12  round S: a session of cleat runs under the id the host made"
  assert_output --partial "C14  round S: a session ended before any message"
  assert_output --partial "C15  the section for Claude in a caged box"
  assert_output --partial "C17  a session with the switch on again"
  assert_output --partial "C18  round L: a claude -p the agent starts in a session after /clear"
  assert_output --partial "C19  round L: after /branch the end names the branch the terminal is in"
  assert_output --partial "C24  real key:"
  assert_output --partial "C25  round H: even-more-dangerous from a .cleat a person approved"
  assert_output --partial "C26  round F: with the rm switch off the env block of the project settings"
  # 27 cases, no id twice (rounds S and K once both named theirs C12 to C14).
  assert_line --index 26 --partial "C27  "
  local ids
  ids="$(printf '%s\n' "${lines[@]}" | awk '{ print $1 }' | LC_ALL=C sort | uniq -d)"
  run printf '%s' "$ids"
  assert_output ""
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "egress-claude: every id of the list is a case function and no id comes twice" {
  run bash -c 'ids="$(bash "$1" --list | cut -d" " -f1)"; for i in $ids; do grep -q "^c_$i() {" "$1" || echo "no function for $i"; done; printf "%s\n" "$ids" | sort | uniq -d' _ "$E2E/egress-claude.sh"
  assert_success
  assert_output ""
}

@test "egress-claude: a key with a character no API key has is refused before docker is asked" {
  CLEAT_E2E_ANTHROPIC_API_KEY='abc def' PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --only C01
  assert_failure 2
  assert_output --partial "CLEAT_E2E_ANTHROPIC_API_KEY holds a character no API key has"
  refute_output --partial "abc def"
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "egress-claude: an unknown case id is refused by name" {
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --only C99
  assert_failure 2
  assert_output --partial "no such case: C99"
}

@test "prove-claude-bites: every break of the table is still exactly one line of the CLI" {
  mkdir -p "$TEST_TEMP/tmp" "$TEST_TEMP/root-bites"
  echo "an earlier run's evidence" > "$TEST_TEMP/root-bites/keep.txt"
  TMPDIR="$TEST_TEMP/tmp" CLEAT_E2E_CLAUDE_ROOT="$TEST_TEMP/root" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --check
  assert_success
  assert_output --partial "breaks relay-address-wrong "
  assert_output --partial "breaks switch-not-on-the-exec             one line of exec_claude, for C09"
  assert_output --partial "breaks shim-advisory-at-every-launch "
  assert_output --partial "breaks report-names-a-host-nobody-called "
  assert_output --partial "breaks gateway-never-rereads-the-policy "
  assert_output --partial "breaks acceptance-not-put-back            one line of _refresh_settings_overlays, for C10"
  assert_output --partial "breaks tools-list-emptied                 one line of (top), for C07"
  assert_output --partial "breaks switch-set-to-zero                 one line of _emd_exec_env, for C09"
  assert_output --partial "breaks host-id-not-passed                 one line of _session_argv_take, for C12"
  assert_output --partial "breaks section-layer-dropped "
  assert_output --partial "breaks heal-through-a-folder-link "
  assert_output --partial "breaks section-not-written-at-create      one line of cmd_run, for C15"
  assert_output --partial "breaks heal-through-a-folder-link         one line of (top), for C17"
  assert_output --partial "breaks short-id-twelve                    one line of _session_short_id, for C12,C13"
  assert_output --partial "breaks hook-takes-every-start             one line of (top), for C18"
  assert_output --partial "breaks hook-skips-a-fork                  one line of (top), for C19"
  assert_output --partial "breaks switch-from-project-ignored        one line of resolve_caps, for C25"
  assert_output --partial "breaks switch-from-project-without-record one line of _cfg_rm_honoured, for C25"
  assert_line --index 37 "PASS: 37 breaks, each still one line of the CLI. Nothing was run."
  run cat "$DOCKER_ASKED"
  assert_failure
  # --check works in a directory of its own under the temp directory and
  # leaves none behind. The work directory of a real run is not touched.
  run ls -A "$TEST_TEMP/tmp"
  assert_output ""
  run cat "$TEST_TEMP/root-bites/keep.txt"
  assert_output "an earlier run's evidence"
  run ls -A "$TEST_TEMP"
  refute_line "root"
}

@test "prove-claude-bites: a work directory it did not make is refused and nothing in it is removed" {
  mkdir -p "$TEST_TEMP/root-bites"
  echo "somebody's file" > "$TEST_TEMP/root-bites/keep.txt"
  CLEAT_E2E_CLAUDE_ROOT="$TEST_TEMP/root" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --only deny-that-denies-nothing
  assert_failure 2
  # A temp directory whose name holds a character the root may not hold (a
  # Mac's can) is refused by that rule first. Either way nothing is removed.
  case "$TEST_TEMP" in
    *[!A-Za-z0-9/._-]*) assert_output --partial "the work directory may hold only letters" ;;
    *) assert_output --partial "the work directory exists, is not empty and was not made by this script" ;;
  esac
  run cat "$TEST_TEMP/root-bites/keep.txt"
  assert_output "somebody's file"
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "prove-claude-bites: a work directory that is a link, or whose name holds a character the root may not, is refused" {
  # A link to a directory that even carries this script's mark.
  mkdir -p "$TEST_TEMP/real"
  echo "kept" > "$TEST_TEMP/real/keep.txt"
  : > "$TEST_TEMP/real/.cleat-e2e-bites"
  ln -s "$TEST_TEMP/real" "$TEST_TEMP/root-bites"
  CLEAT_E2E_CLAUDE_ROOT="$TEST_TEMP/root" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --only deny-that-denies-nothing
  assert_failure 2
  case "$TEST_TEMP" in
    *[!A-Za-z0-9/._-]*) assert_output --partial "the work directory may hold only letters" ;;
    *) assert_output --partial "the work directory is not a plain directory" ;;
  esac
  run cat "$TEST_TEMP/real/keep.txt"
  assert_output "kept"
  CLEAT_E2E_CLAUDE_ROOT="/tmp/cleat e2e;x" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --only deny-that-denies-nothing
  assert_failure 2
  assert_output --partial "the work directory may hold only letters, digits, / . _ and -"
  CLEAT_E2E_CLAUDE_ROOT="relative/root" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --only deny-that-denies-nothing
  assert_failure 2
  assert_output --partial "the work directory must be an absolute path"
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "prove-claude-bites: a root with a letter with an accent is refused under a natural-language locale" {
  local loc how
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  for how in LANG LC_ALL; do
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" CLEAT_E2E_CLAUDE_ROOT="$TEST_TEMP/rooté" \
      PATH="$TEST_TEMP/stubbin:$PATH" bash "$E2E/prove-claude-bites.sh" --only deny-that-denies-nothing
    assert_failure
    assert_output --partial "the work directory may hold only letters, digits, / . _ and -"
  done
  run ls "$TEST_TEMP"
  refute_output --partial "rooté"
}

@test "prove-claude-bites: a break whose ending the script does not know stops the check" {
  # A copy of the script with one ending misspelt. It looks for the CLI and
  # the case script where the tree keeps them, two directories above itself.
  mkdir -p "$TEST_TEMP/x/test/e2e" "$TEST_TEMP/x/bin"
  sed 's/~C05~FAIL~(env)~/~C05~MAYBE~(env)~/' "$E2E/prove-claude-bites.sh" > "$TEST_TEMP/x/test/e2e/prove-claude-bites.sh"
  cp "$E2E/egress-claude.sh" "$TEST_TEMP/x/test/e2e/egress-claude.sh"
  cp "$PROJECT_ROOT/bin/cleat" "$TEST_TEMP/x/bin/cleat"
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$TEST_TEMP/x/test/e2e/prove-claude-bites.sh" --check --only deny-that-denies-nothing
  assert_failure 2
  assert_output --partial "the break table asks for an ending this script does not know: MAYBE"
}

# The guard and the reader of the session-end report, called as the case
# script defines them. Its engine half is the case script's own business.
guard_run() {                            # <shell lines run before guard>
  mkdir -p "$TEST_TEMP/sbx/home" "$TEST_TEMP/sbx/tmp"
  {
    printf '%s\n' 'die() { printf "refused: %s\n" "$*"; exit 2; }'
    fn_of "$E2E/egress-claude.sh" foreign_caged guard
    printf '%s\n' 'SBX="$GUARD_SBX"; SBX_HOME="$SBX/home"; CN=cleat-e2ecage-0a1b2c3d; CN2=cleat-e2ecage-0a1b2c3d-two; BOX_IMAGE=cleat-mtval'
    printf '%s\n' 'export HOME="$SBX_HOME" TMPDIR="$SBX/tmp" XDG_CONFIG_HOME="$SBX_HOME/.config" CLEAT_NO_IDLE_SWEEP=1'
    printf '%s\n' "$1"
    printf '%s\n' 'guard' 'echo "guard passed"'
  } > "$TEST_TEMP/guard.sh"
  GUARD_SBX="$TEST_TEMP/sbx" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$TEST_TEMP/guard.sh"
}
# A docker that knows the image and lists the caged boxes a file names.
guard_docker() {                         # <names of running caged boxes, one per line>
  printf '%s\n' "$1" > "$TEST_TEMP/caged.txt"
  cat > "$TEST_TEMP/stubbin/docker" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "image inspect") [ "$3" = cleat-mtval ] && { echo "sha256:0000"; exit 0; }; exit 1 ;;
  "ps --filter") grep -v '^$' "$(dirname "$0")/../caged.txt"; exit 0 ;;
esac
exit 1
STUB
  chmod +x "$TEST_TEMP/stubbin/docker"
}

@test "egress-claude: the guard passes with only this run's boxes up and refuses a caged box that is not this run's" {
  guard_docker "cleat-e2ecage-0a1b2c3d
cleat-e2ecage-0a1b2c3d-two"
  guard_run ":"
  assert_success
  assert_output "guard passed"
  guard_docker "cleat-e2ecage-0a1b2c3d
cleat-myproject-9f8e7d6c"
  guard_run ":"
  assert_failure 2
  assert_output --partial "guard: a caged box that is not this run's is running: cleat-myproject-9f8e7d6c"
  refute_output --partial "guard passed"
}

@test "egress-claude: the guard refuses outside the sandbox, with the idle sweep on, with no image and when docker does not answer" {
  guard_docker ""
  guard_run 'export HOME=/somewhere/else'
  assert_failure 2
  assert_output --partial "guard: HOME is /somewhere/else, not the sandbox"
  guard_run 'export XDG_CONFIG_HOME=/somewhere/else/.config'
  assert_failure 2
  assert_output --partial "guard: XDG_CONFIG_HOME left the sandbox"
  guard_run 'export TMPDIR=/tmp'
  assert_failure 2
  assert_output --partial "guard: TMPDIR left the sandbox"
  guard_run 'unset CLEAT_NO_IDLE_SWEEP'
  assert_failure 2
  assert_output --partial "guard: CLEAT_NO_IDLE_SWEEP is not set"
  guard_run 'BOX_IMAGE=cleat-some-other-image'
  assert_failure 2
  assert_output --partial "guard: the image cleat-some-other-image is missing"
  printf '#!/bin/sh\ncase "$1 $2" in "image inspect") echo sha256:0000; exit 0 ;; esac\nexit 1\n' > "$TEST_TEMP/stubbin/docker"
  guard_run ":"
  assert_failure 2
  assert_output --partial "guard: docker did not answer the caged-box listing"
}

# The report as cleat prints it, with the session's last line before it. The
# mark cleat opens a warning with is written BANG here: a line of a test that
# starts with the mark itself reads as a negated command to the suite's check
# for bare checks.
report_of() {                            # <the report's lines>
  printf '%s\n%s\n' "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e" "$1" | sed 's/^\( *\)BANG /\1! /' > "$TEST_TEMP/end.txt"
  {
    fn_of "$E2E/egress-claude.sh" report_read
    printf '%s\n' 'S_END="$(cat "$REPORT_END")"' 'report_read' 'printf "count=[%s] hosts=[%s] more=[%s] tools=[%s] of=[%s]\n" "$R_COUNT" "$R_HOSTS" "$R_MORE" "$T_COUNT" "$T_HOSTS"'
  } > "$TEST_TEMP/report.sh"
  REPORT_END="$TEST_TEMP/end.txt" run bash "$TEST_TEMP/report.sh"
}

@test "egress-claude: the report's count line, its rows and the ones it leaves out are read off the terminal's words" {
  report_of "
  BANG 5 destinations were denied by egress policy this session
      registry.npmjs.org                           pack npm   contained
      sentry.io                                    no pack      unaudited
      example.org                                  no pack      unaudited
      and 2 more
      1 connection on a port other than 443 was refused.

    cleat egress log     every denial with timestamps

    cleat egress allow <host>   lets one of them through
    A host you never asked for can be an MCP server of your Claude config.
    Claude Code calls each at every start."
  assert_success
  assert_output "count=[5] hosts=[registry.npmjs.org sentry.io example.org] more=[2] tools=[] of=[]"
}

@test "egress-claude: the block of the calls the tools make is read apart from the amber block" {
  # Both blocks: the amber one has no log line of its own then. The lines on
  # a host no pack carries end it.
  report_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited

    cleat egress allow <host>   lets one of them through
    A host you never asked for can be an MCP server of your Claude config.
    Claude Code calls each at every start.

  ▸ 2 destinations the tools in the box call by themselves were denied
      downloads.claude.ai                          Claude Code at start
      raw.githubusercontent.com                    Claude Code at start
      Expected in every session. If you needed one: cleat egress log"
  assert_success
  assert_output "count=[1] hosts=[example.org] more=[0] tools=[2] of=[downloads.claude.ai raw.githubusercontent.com]"
  # The block alone, in the singular.
  report_of "
  ▸ 1 destination the tools in the box call by themselves was denied
      cafe.github.com                              GitHub CLI usage report
      Expected in every session. If you needed one: cleat egress log"
  assert_output "count=[] hosts=[] more=[0] tools=[1] of=[cafe.github.com]"
}

@test "egress-claude: hosts of one pack share a row, a cut name is still a name and one denial is counted as one" {
  report_of "
  BANG 3 destinations were denied by egress policy this session
      github.com, api.github.com                   pack github   contained
      a-very-long-name.example.net (truncated)     no pack      unaudited

    cleat egress log     every denial with timestamps"
  assert_success
  assert_output "count=[3] hosts=[github.com api.github.com a-very-long-name.example.net] more=[0] tools=[] of=[]"
  report_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited

    cleat egress log     every denial with timestamps"
  assert_output "count=[1] hosts=[example.org] more=[0] tools=[] of=[]"
}

@test "egress-claude: a session end with no report reads as no count and no host" {
  report_of ""
  assert_success
  assert_output "count=[] hosts=[] more=[0] tools=[] of=[]"
  # A refusal on another port alone is no host the policy denied.
  report_of "
  BANG 2 connections on a port other than 443 were refused this session

    cleat egress log     every denial with timestamps"
  assert_output "count=[] hosts=[] more=[0] tools=[] of=[]"
}

# The judge of that report, with the box's denial log read from a file. The
# session ended at 10:00:30 by the box's clock.
judge_of() {                             # <the report's lines> <the log's rows> <hosts the case asked for>
  printf '%s\n%s\n' "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e" "$1" | sed 's/^\( *\)BANG /\1! /' > "$TEST_TEMP/end.txt"
  printf '%s\n' "$2" | grep -v '^$' > "$TEST_TEMP/rows.txt" || true
  {
    printf '%s\n' 'fail() { echo "FAIL: $1"; }' 'denied_rows() { cat "$ROWS"; }'
    grep '^UNASKED_KNOWN=' "$E2E/egress-claude.sh"
    printf '%s\n' 'CASE_LOG=/dev/null' 'S_T1="2026-11-12T10:00:30Z"'
    grep -E '^(in_list|want_eq)\(\) \{' "$E2E/egress-claude.sh"
    fn_of "$E2E/egress-claude.sh" denied_policy_hosts report_read report_judge
    printf '%s\n' 'S_END="$(cat "$REPORT_END")"' 'report_judge "$ASKED"' 'echo "judged"'
  } > "$TEST_TEMP/judge.sh"
  REPORT_END="$TEST_TEMP/end.txt" ROWS="$TEST_TEMP/rows.txt" ASKED="$3" run bash "$TEST_TEMP/judge.sh"
}
ROW_RAW="2026-11-12T10:00:05Z code=policy sub=- origin=box host=raw.githubusercontent.com port=443 trunc=0"
ROW_DL="2026-11-12T10:00:06Z code=policy sub=- origin=box host=downloads.claude.ai port=443 trunc=0"
ROW_ORG="2026-11-12T10:00:20Z code=policy sub=- origin=box host=example.org port=443 trunc=0"
ROW_DOG="2026-11-12T10:00:21Z code=policy sub=- origin=box host=http-intake.logs.us5.datadoghq.com port=443 trunc=0"
TOOLS_DL_RAW="
  ▸ 2 destinations the tools in the box call by themselves were denied
      downloads.claude.ai                          Claude Code at start
      raw.githubusercontent.com                    Claude Code at start
      Expected in every session. If you needed one: cleat egress log"

@test "egress-claude: a report that names what the log holds, the asked-for host apart from the calls of the tools, is judged sound" {
  judge_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited
$TOOLS_DL_RAW" "$ROW_RAW
$ROW_DL
$ROW_ORG
$ROW_ORG" "example.org"
  assert_success
  assert_output "judged"
  # The calls of the tools alone: no amber line.
  judge_of "$TOOLS_DL_RAW" "$ROW_RAW
$ROW_DL" ""
  assert_output "judged"
  # A row that is no denial of the policy is no host the report owes a line.
  # Neither is one from after the session's end.
  judge_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited

    cleat egress log     every denial with timestamps" "$ROW_ORG
2026-11-12T10:00:22Z code=upstream sub=- origin=box host=api.anthropic.com port=443 trunc=0
2026-11-12T10:00:31Z code=policy sub=- origin=box host=downloads.claude.ai port=443 trunc=0" "example.org"
  assert_output "judged"
  # No denial and no report.
  judge_of "" "" ""
  assert_output "judged"
}

@test "egress-claude: a report that names a host nobody asked for fails, in the log or not" {
  # The reviewer's break: the row is in the report alone.
  judge_of "
  BANG 1 destination was denied by egress policy this session
      http-intake.logs.us5.datadoghq.com           no pack      unaudited
$TOOLS_DL_RAW" "$ROW_RAW
$ROW_DL" ""
  assert_line "FAIL: the report names http-intake.logs.us5.datadoghq.com, a host nobody asked for and no finding names"
  assert_line "FAIL: the report names http-intake.logs.us5.datadoghq.com and the denial log of this session has no row for it"
  assert_line --partial "FAIL: the number in the report's count line against the hosts the log holds"
  # The host was really called: the report is true and the session is not.
  judge_of "
  BANG 1 destination was denied by egress policy this session
      http-intake.logs.us5.datadoghq.com           no pack      unaudited

  ▸ 1 destination the tools in the box call by themselves was denied
      downloads.claude.ai                          Claude Code at start
      Expected in every session. If you needed one: cleat egress log" "$ROW_DL
$ROW_DOG" ""
  assert_line "FAIL: the report names http-intake.logs.us5.datadoghq.com, a host nobody asked for and no finding names"
  assert_line "FAIL: the denial log names http-intake.logs.us5.datadoghq.com, a host nobody asked for and no finding names"
  # A host one case asked for is nobody's in a case that asked for none.
  judge_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited

    cleat egress log     every denial with timestamps" "$ROW_ORG" ""
  assert_line "FAIL: the report names example.org, a host nobody asked for and no finding names"
}

@test "egress-claude: a call of the tools in the amber line, or a host of no list in their block, fails" {
  # As the report was before the ruling: the calls of the tools as amber rows.
  judge_of "
  BANG 2 destinations were denied by egress policy this session
      raw.githubusercontent.com                    no pack      unaudited
      downloads.claude.ai                          no pack      unaudited

    cleat egress log     every denial with timestamps" "$ROW_RAW
$ROW_DL" ""
  assert_line "FAIL: the amber line of the report names raw.githubusercontent.com, a host the tools in the box call by themselves"
  assert_line "FAIL: the amber line of the report names downloads.claude.ai, a host the tools in the box call by themselves"
  assert_line --partial "FAIL: the denial log has rows of the calls of the tools"
  # A host of no list in the block of the tools.
  judge_of "
  BANG 1 destination was denied by egress policy this session
      example.org                                  no pack      unaudited

  ▸ 1 destination the tools in the box call by themselves was denied
      example.org                                  Claude Code at start
      Expected in every session. If you needed one: cleat egress log" "$ROW_ORG" "example.org"
  assert_line "FAIL: the block of the calls of the tools names example.org, a host not of their list"
}

@test "egress-claude: a report that keeps a denied host back, miscounts or is missing fails" {
  judge_of "
  ▸ 1 destination the tools in the box call by themselves was denied
      downloads.claude.ai                          Claude Code at start
      Expected in every session. If you needed one: cleat egress log" "$ROW_RAW
$ROW_DL" ""
  assert_line "FAIL: the number of the block of the calls of the tools against those the log holds (downloads.claude.ai raw.githubusercontent.com): expected '2', got '1'"
  # The count is right and a row is gone.
  judge_of "
  ▸ 2 destinations the tools in the box call by themselves were denied
      downloads.claude.ai                          Claude Code at start
      Expected in every session. If you needed one: cleat egress log" "$ROW_RAW
$ROW_DL" ""
  assert_line "FAIL: the rows of the block of the calls of the tools against its own count: expected '2', got '1'"
  # Of the amber line, the same.
  judge_of "
  BANG 2 destinations were denied by egress policy this session
      example.org                                  no pack      unaudited

    cleat egress log     every denial with timestamps" "$ROW_ORG" "example.org"
  assert_line "FAIL: the rows of the report plus the ones it says it left out, against its own count line: expected '2', got '1'"
  # The log has rows and the session end says nothing.
  judge_of "" "$ROW_ORG" "example.org"
  assert_line "FAIL: the denial log has new rows (example.org) and the session end has no amber line for them"
  judge_of "" "$ROW_DL" ""
  assert_line "FAIL: the denial log has rows of the calls of the tools (downloads.claude.ai) and the session end has no block for them"
}

# What the case script makes of the rows of a box's denial log.
refusals_of() {                          # <the log's rows>
  printf '%s\n' "$1" | grep -v '^$' > "$TEST_TEMP/rows.txt" || true
  {
    printf '%s\n' 'fail() { echo "FAIL: $1"; }' 'remark() { echo "remark: $1"; }' 'denied_rows() { cat "$ROWS"; }'
    grep '^denied_hosts() {' "$E2E/egress-claude.sh"
    fn_of "$E2E/egress-claude.sh" denied_policy_hosts other_refusals refusals_judge
    printf '%s\n' 'echo "denied=[$(denied_hosts)]"' 'refusals_judge' 'echo "judged"'
  } > "$TEST_TEMP/refusals.sh"
  ROWS="$TEST_TEMP/rows.txt" run bash "$TEST_TEMP/refusals.sh"
}

@test "egress-claude: only a row of the policy makes a denied host, a host the gateway could not reach is said and fails nothing" {
  refusals_of "$ROW_ORG
$ROW_DL
$ROW_ORG"
  assert_success
  assert_line --index 0 "denied=[downloads.claude.ai example.org]"
  assert_line --index 1 "judged"
  refusals_of "$ROW_ORG
2026-11-12T10:00:22Z code=upstream sub=- origin=box host=api.anthropic.com port=443 trunc=0
2026-11-12T10:00:23Z code=upstream sub=- origin=box host=api.anthropic.com port=443 trunc=0"
  assert_line --index 0 "denied=[example.org]"
  assert_line --index 1 "remark: the gateway could not reach api.anthropic.com, 2 connection(s): the network, no denial"
  assert_line --index 2 "judged"
  refusals_of ""
  assert_output "denied=[]
judged"
}

@test "egress-claude: a connection the gateway refused by a check of its own fails the case and names the code" {
  refusals_of "$ROW_ORG
2026-11-12T10:00:22Z code=sni sub=no-clienthello origin=box host=api.anthropic.com port=443 trunc=0
2026-11-12T10:00:24Z code=port sub=- origin=box host=example.com port=80 trunc=0
2026-11-12T10:00:25Z code=address sub=- origin=box host=claude.ai port=443 trunc=0"
  assert_line --index 0 "denied=[example.org]"
  assert_line "FAIL: the gateway refused 1 connection(s) to api.anthropic.com for a reason that is not the policy's list (sni/no-clienthello)"
  assert_line "FAIL: the gateway refused 1 connection(s) to example.com for a reason that is not the policy's list (port/-)"
  assert_line "FAIL: the gateway refused 1 connection(s) to claude.ai for a reason that is not the policy's list (address/-)"
  refute_output --partial "remark:"
}

# One line functions of the case script, as it defines them.
line_of() {                              # <script> <function>...
  local script="$1" f
  shift
  for f in "$@"; do grep "^$f() {" "$script"; done
}

# The check that the docs page came back, on a report of the stand-in.
docs_page_of() {                         # <the stand-in's report>
  {
    printf '%s\n' 'fail() { echo "FAIL: $1"; }' 'remark() { echo "remark: $1"; }'
    grep '^DOCS_MIN_HOSTS=' "$E2E/egress-claude.sh"
    line_of "$E2E/egress-claude.sh" turn_line named_hosts
    fn_of "$E2E/egress-claude.sh" want_docs_page
    printf '%s\n' 'OUT="$(cat "$1")"' 'want_docs_page 1'
  } > "$TEST_TEMP/docs.sh"
  printf '%s\n' "$1" > "$TEST_TEMP/fm-report.txt"
  run bash "$TEST_TEMP/docs.sh" "$TEST_TEMP/fm-report.txt"
}

@test "egress-claude: the sentence Claude Code refuses a fetch with is not the docs page, though it names a host" {
  # What a WebFetch returns when Claude Code cannot check the domain: seen
  # with the relay's address broken. It names claude.ai and is no page.
  docs_page_of "turn 0 answer=WebFetch result=
turn 1 answer=text result=Unable to verify if domain code.claude.com is safe to fetch. This may be due to network restrictions or enterprise security policies blocking claude.ai.
named 1: claude.ai code.claude.com"
  assert_output --partial "FAIL: WebFetch of the docs page did not bring the page back: the result names 1 host(s) besides the page's own"
  refute_output --partial "remark:"
  # Two names are still no page of hosts. Neither is a result that names none.
  docs_page_of "turn 1 answer=text result=some words
named 1: api.anthropic.com claude.ai code.claude.com"
  assert_output --partial "the result names 2 host(s) besides the page's own"
  docs_page_of "turn 1 answer=text result=proxy refused the connection"
  assert_output --partial "the result names 0 host(s) besides the page's own"
  # The page: three names and more besides its own.
  docs_page_of "turn 1 answer=text result=> ## Documentation Index
named 1: api.anthropic.com claude.ai code.claude.com platform.claude.com"
  assert_output "remark: the docs page names api.anthropic.com claude.ai platform.claude.com"
}

@test "egress-claude: every cleat command and every session in a terminal runs the guard first" {
  {
    printf '%s\n' 'guard() { echo "guard"; }' 'x() { echo "ran: $1"; }' 'docker() { :; }' 'box_end_claude() { :; }' 'has() { return 1; }'
    line_of "$E2E/egress-claude.sh" xcl xclk
    fn_of "$E2E/egress-claude.sh" session
    printf '%s\n' 'LOGS="$1"; CASE_ID=C00; CASE_LOG="$1/C00.log"; OUT=""; MADE_UP_KEY=k'
    printf '%s\n' 'xcl egress deny example.com' 'xclk run' 'session t1 box k claude two -- wait:x'
  } > "$TEST_TEMP/sites.sh"
  run bash "$TEST_TEMP/sites.sh" "$TEST_TEMP"
  assert_success
  assert_line --index 0 "guard"
  assert_line --index 1 "ran: cleat egress deny example.com"
  assert_line --index 2 "guard"
  assert_line --index 3 "ran: cleat run"
  assert_line --index 4 "guard"
  assert_line --index 5 "ran: cleat in a terminal (t1)"
}

@test "egress-claude: a core pack that is not the five hosts of the release gate fails the setup" {
  {
    printf '%s\n' 'fail() { echo "FAIL: $1 [$OUT]"; }'
    grep '^GATE_HOSTS=' "$E2E/egress-claude.sh"
    fn_of "$E2E/egress-claude.sh" core_judge
    printf '%s\n' 'CORE_HOSTS="$1"' 'core_judge && echo "the gate'"'"'s pack"'
  } > "$TEST_TEMP/core.sh"
  run bash "$TEST_TEMP/core.sh" "api.anthropic.com claude.ai claude.com code.claude.com platform.claude.com"
  assert_output "the gate's pack"
  # One host more, one host fewer and none at all.
  run bash "$TEST_TEMP/core.sh" "api.anthropic.com claude.ai claude.com code.claude.com github.com platform.claude.com"
  assert_output --partial "FAIL: the core pack of the CLI under test is not the hosts of the release gate"
  assert_output --partial "[the core pack of the CLI under test: api.anthropic.com claude.ai claude.com code.claude.com github.com platform.claude.com]"
  run bash "$TEST_TEMP/core.sh" "api.anthropic.com claude.ai claude.com platform.claude.com"
  assert_output --partial "FAIL: the core pack of the CLI under test is not the hosts of the release gate"
  run bash "$TEST_TEMP/core.sh" ""
  assert_output --partial "[the core pack of the CLI under test: no host]"
  # The pack of this tree's CLI is the gate's, read the way the case script reads it.
  source_cli
  core_of_cli() { _egress_pack_hosts claude all | grep -v '^$' | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//'; }
  run core_of_cli
  assert_output "api.anthropic.com claude.ai claude.com code.claude.com platform.claude.com"
}

# The last line of the case script, made by the script's own function from
# the counts of a run. A runner reads a line that starts PASS: or FAIL: and
# nothing else. The words beside the blind count take no side: on the version
# the cases know a blind case points at cleat's launch first, so a last line
# that blamed Claude Code's screen in every run named the wrong suspect.
last_line_of() {                         # <assignments of the counts that differ from a clean run>
  {
    fn_of "$E2E/egress-claude.sh" last_line
    printf '%s\n' 'SETUP_OK=1 N_OK=24 N_FAIL=0 N_BLIND=0 N_KNOWN=2 N_SKIP=5 N_RUN=31 LEFT="" CLAUDE_VERSION=2.1.322 WRITTEN_FOR=2.1.322'
    printf '%s\n' "$1"
    printf '%s\n' 'last_line 388' 'printf "%s\nstatus %s\n" "$LAST_LINE" "$LAST_RC"'
  } > "$TEST_TEMP/last.sh"
  run bash "$TEST_TEMP/last.sh"
}

@test "egress-claude: every ending of a run starts PASS: or FAIL: and the blind count is labelled the same whatever the version" {
  last_line_of ""
  assert_line --index 0 "PASS: 24 ok, 0 failed, 0 blind (nothing was judged), 2 known gaps still open, 5 skipped for want of a key. Cases run: 31, in 388s. Claude Code 2.1.322 in the box, cases written against 2.1.322"
  assert_line --index 1 "status 0"
  # A blind case is no pass. The last line counts it and blames nobody.
  last_line_of "N_BLIND=3 N_OK=21"
  assert_line --index 0 --partial "FAIL: 21 ok, 0 failed, 3 blind (nothing was judged), 2 known gaps"
  assert_line --index 1 "status 1"
  refute_output --partial "screen changed"
  last_line_of "N_BLIND=3 N_OK=21 CLAUDE_VERSION=2.1.400"
  assert_line --index 0 --partial "3 blind (nothing was judged)"
  assert_line --index 0 --partial "Claude Code 2.1.400 in the box, cases written against 2.1.322"
  refute_output --partial "screen changed"
  last_line_of "SETUP_OK=0 N_OK=0 N_KNOWN=0 N_SKIP=0 N_RUN=0"
  assert_line --index 0 --partial "FAIL: the setup failed, no case ran. 0 ok, 0 failed"
  assert_line --index 1 "status 1"
  last_line_of "LEFT=' cleat-e2ecage-0a1b2c3d'"
  assert_line --index 0 --partial "FAIL: objects were left behind. 24 ok"
  assert_line --index 1 "status 1"
  last_line_of "N_FAIL=2 N_OK=22"
  assert_line --index 0 --partial "FAIL: 22 ok, 2 failed"
  assert_line --index 1 "status 1"
}

@test "prove-claude-bites: every case a break names is a case of the list" {
  run bash -c 'ids=" $(bash "$1" --list | cut -d" " -f1 | tr "\n" " ")"; for c in $(bash "$2" --list | awk "{ print \$2 }" | tr "," " "); do case "$ids" in *" $c "*) ;; *) echo "no case $c" ;; esac; done' _ "$E2E/egress-claude.sh" "$E2E/prove-claude-bites.sh"
  assert_success
  assert_output ""
}

@test "fakemodel: turn N of a conversation is answered with step N of the script" {
  fm_start '[{"tool": "Bash", "input": {"command": "echo one"}}, {"text": "all said"}]'
  run fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial 'event: content_block_start'
  assert_output --partial '"type": "tool_use"'
  assert_output --partial '"name": "Bash"'
  assert_output --partial 'echo one'
  assert_output --partial '"stop_reason": "tool_use"'
  run fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}, {"role": "assistant", "content": []}, {"role": "user", "content": [{"type": "tool_result", "content": "one"}]}]}'
  assert_success
  assert_output --partial '"text": "all said"'
  assert_output --partial '"stop_reason": "end_turn"'
}

@test "fakemodel: a request past the end of the script is answered done and one without stream is one JSON message" {
  fm_start '[]'
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial '"type": "message"'
  assert_output --partial '"text": "done"'
  refute_output --partial 'event:'
}

@test "fakemodel: a request that is no turn is answered with what it sent" {
  fm_start '[{"text": "never used"}]'
  run fm_post '{"model": "small", "messages": [{"role": "user", "content": "Web page content: Example Domain"}]}'
  assert_success
  assert_output --partial 'stand-in read: Web page content: Example Domain'
  refute_output --partial 'never used'
}

@test "fakemodel: the report names each turn's result, the tools, the names held back and the server tools but never a header" {
  fm_start '[{"tool": "Bash", "input": {"command": "true"}}, {"text": "bye"}]'
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "The tools held back:\nWebFetch\nWebSearch\n\nnot a name line"}]}' >/dev/null
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}, {"role": "assistant", "content": []}, {"role": "user", "content": [{"type": "tool_result", "content": [{"type": "text", "text": "status\n200"}]}]}]}' >/dev/null
  fm_post '{"model": "m", "tools": [{"type": "web_search_20250305", "name": "web_search"}], "messages": [{"role": "user", "content": "Perform a web search"}]}' >/dev/null
  run python3 "$FAKEMODEL" report "$TEST_TEMP/requests.jsonl"
  assert_success
  assert_line --index 0 "turn 0 answer=Bash result="
  assert_line --index 1 "turn 1 answer=text result=status 200"
  assert_line --index 2 "side model=m server_tools=web_search_20250305 read=Perform a web search"
  assert_line --index 3 "tools: Bash Read"
  assert_line --index 4 "held_back: WebFetch WebSearch"
  assert_line --index 5 "server_tool_requests=1"
  run grep -c 'never-recorded' "$TEST_TEMP/requests.jsonl"
  assert_output 0
}

@test "fakemodel: the report names the hosts a tool result carries and takes a file name or a mail address for none" {
  fm_start '[{"tool": "WebFetch", "input": {"url": "https://code.claude.com/docs"}}, {"text": "bye"}]'
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}' >/dev/null
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}, {"role": "assistant", "content": []}, {"role": "user", "content": [{"type": "tool_result", "content": "See https://code.claude.com/docs/llms.txt. Allow api.anthropic.com and claude.ai, set it in settings.json, write to a@b.com, not x.community or <org>-review.googlesource.com. " + "pad " * 3000 + "platform.claude.com is named late"}]}]}' >/dev/null
  run python3 "$FAKEMODEL" report "$TEST_TEMP/requests.jsonl"
  assert_success
  assert_line "named 1: api.anthropic.com claude.ai code.claude.com platform.claude.com"
  refute_line --partial "named 0:"
}

@test "fakemodel: port 0 takes a port from the kernel and the listening line names it, two started at once get one each" {
  # fm_start picked a free port with one process and bound it with another.
  # The stand-in asks the kernel itself now and says what it got.
  local first
  fm_start '[]'
  first="$FM_PORT"
  run grep -c '^fakemodel listening on 127\.0\.0\.1:[1-9][0-9]*$' "$TEST_TEMP/fm.out"
  assert_output 1
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial '"text": "done"'
  # A second one beside the first, which still listens.
  fm_start '[]'
  run test "$FM_PORT" != "$first"
  assert_success
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  FM_PORT="$first"
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
}

@test "fakemodel: a port that is given is the port it binds, as the case script needs inside a box" {
  # egress-claude.sh tells Claude Code the address before the stand-in runs,
  # so there the port is a fixed one. Here it is the port a stand-in just
  # gave back: the one number this test knows to be free.
  local given
  fm_start '[]'
  given="$FM_PORT"
  kill "$FM_PID"
  wait "$FM_PID" 2>/dev/null || true
  fm_start '[{"text": "on the given port"}]' "$given"
  assert_equal "$FM_PORT" "$given"
  run cat "$TEST_TEMP/fm.out"
  assert_output "fakemodel listening on 127.0.0.1:$given"
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial '"text": "on the given port"'
}

# A resolver that writes down that it was asked and then hangs for a minute,
# put into every python3 that is started with PYTHONPATH on this directory:
# python3 loads a module named sitecustomize before the program it runs.
hanging_resolver() {
  mkdir -p "$TEST_TEMP/slowres"
  printf '%s\n' \
    'import os' \
    'import socket' \
    'import time' \
    '' \
    '' \
    'def hangs(what):' \
    '    def asked(*args, **kwargs):' \
    '        with open(os.environ["FM_RESOLVER"] + ".asked", "a") as f:' \
    '            f.write("%s %s\n" % (what, " ".join(str(a) for a in args)))' \
    '        time.sleep(60)' \
    '        return args[0] if args else ""' \
    '    return asked' \
    '' \
    '' \
    'for name in ("getfqdn", "gethostbyaddr", "gethostbyname", "gethostbyname_ex", "getnameinfo"):' \
    '    setattr(socket, name, hangs(name))' \
    'with open(os.environ["FM_RESOLVER"] + ".loaded", "w") as f:' \
    '    f.write("loaded\n")' \
    > "$TEST_TEMP/slowres/sitecustomize.py"
  export FM_RESOLVER="$TEST_TEMP/resolver"
}

@test "fakemodel: it asks no resolver for a name of its address, so one that hangs does not delay the start" {
  # http.server.HTTPServer.server_bind calls socket.getfqdn on the address
  # it bound, which sends 127.0.0.1 to the host's name service for a reverse
  # name. Where that service is slow the first line came seconds late. On
  # the first run on a Mac two tests in a row failed at fm_start with no
  # listening line in ten seconds, right after three that started fine.
  #
  # What bounds the test: the resolver hangs for a minute, six times as long
  # as fm_start waits. The stand-in as it is never reaches the hang. The one
  # before it never left it in time.
  need_python
  hanging_resolver
  export PYTHONPATH="$TEST_TEMP/slowres"
  fm_start '[{"text": "no resolver was asked"}]'
  unset PYTHONPATH
  # The hanging resolver really was in the stand-in's process.
  run cat "$TEST_TEMP/resolver.loaded"
  assert_output "loaded"
  # A request is answered and still nothing asked for a name.
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial '"text": "no resolver was asked"'
  run cat "$TEST_TEMP/resolver.asked"
  assert_failure
}

@test "fm_start: a stand-in that ended before it listened fails the start with its status and what it printed" {
  # The port of a stand-in that still listens: the second one cannot bind it.
  fm_start '[]'
  run fm_start_refused '[]' "$FM_PORT"
  assert_failure
  assert_line --index 0 --partial "fm_start: the stand-in did not say that it listens, waited "
  assert_line --index 1 --regexp '^fm_start: its process [0-9]+ had ended by itself with status 1$'
  assert_line --index 2 "fm_start: what it printed:"
  assert_output --partial "Address already in use"
  # It did not wait its ten seconds out for a process that was gone.
  run sed -n 's/^fm_start: the stand-in did not say that it listens, waited \([0-9]*\) tenths.*/\1/p' <<< "$output"
  run test "$output" -lt 50
  assert_success
}

@test "fm_start: a stand-in that never says it listens fails the start, is named as still running and is ended" {
  # A program that prints nothing and sleeps a minute. fm_start is told to
  # wait one second, so the minute is what bounds this test. The start has
  # to be over long before that minute: with the stand-in only waited for
  # and not ended, every assertion below held after a minute lost. Twenty
  # seconds are twenty times what the start takes on an idle host and a
  # third of what it took then.
  need_python
  printf 'import time\ntime.sleep(60)\n' > "$TEST_TEMP/mute.py"
  FAKEMODEL="$TEST_TEMP/mute.py"
  FM_WAIT=10
  local t0="$SECONDS" took
  run fm_start_refused '[]'
  took=$((SECONDS - t0))
  assert_failure
  assert_line --index 0 "fm_start: the stand-in did not say that it listens, waited 10 tenths of a second of 10"
  assert_line --index 1 --regexp '^fm_start: its process [0-9]+ was still running and is ended now$'
  assert_line --index 2 "fm_start: it printed nothing"
  local pid
  pid="$(printf '%s\n' "$output" | sed -n 's/^fm_start: its process \([0-9]*\) was still running.*/\1/p')"
  run kill -0 "$pid"
  assert_failure
  run test "$took" -lt 20
  assert_success
}

@test "fm_start: the ten seconds it waits are its own, whatever FM_WAIT the caller of bats exported" {
  # FM_WAIT is read with a default and carries no prefix of this tree. Held
  # as a caller meets it: bats is started again on one test that starts the
  # stand-in, with a wait of no time at all exported.
  need_python
  run env FM_WAIT=0 "$PROJECT_ROOT/test/bats/bin/bats" -f "a request that is no turn is answered" "$BATS_TEST_FILENAME"
  assert_success
  assert_line "1..1"
  assert_line --regexp '^ok 1 fakemodel: a request that is no turn '
}

@test "fakemodel: called with nothing it says how it is called" {
  need_python
  run python3 "$FAKEMODEL"
  assert_failure 2
  assert_output --partial "usage: fakemodel.py <port> <script.json> <requests.jsonl>"
}

# A program that asks, the way a full-screen one does: with the cursor moved
# where a person sees a space.
asker() {
  cat > "$TEST_TEMP/asker.sh" <<'ASK'
#!/bin/sh
printf 'Ready\033[5Cnow\n'
if [ "${1:-}" = question ]; then
  printf 'Do you accept?\n'
  read -r a
  printf 'answered:%s\n' "$a"
fi
printf 'name> '
read -r line
printf 'got:%s the key is %s\n' "$line" "${SECRET:-none}"
ASK
  chmod +x "$TEST_TEMP/asker.sh"
}

@test "ttydrive: a wait matches words whatever white space the screen put between them and a typed line is read" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 --text "$TEST_TEMP/words.txt" -- "$TEST_TEMP/asker.sh" -- "wait:Ready now" "wait:name>" "line:hello there" "wait:got:hello there" "exit"
  assert_success
  assert_line "ok wait:Ready now"
  assert_line "ok wait:got:hello there"
  assert_line "exit=0"
  run grep -c 'got:hello there' "$TEST_TEMP/words.txt"
  assert_output 1
}

@test "ttydrive: a question is answered when it comes and the run says so" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 --answer "Do you accept?=y<ENTER>" --answer "Never asked=n<ENTER>" -- "$TEST_TEMP/asker.sh" question -- "wait:answered:y" "line:x" "wait:got:x" "exit"
  assert_success
  assert_line "answered Do you accept?"
  refute_output --partial "answered Never asked"
}

@test "ttydrive: a hidden text reaches neither the words file, the raw file nor the output" {
  need_python
  asker
  SECRET="s3cret-value-123" run python3 "$TTYDRIVE" --deadline 20 --hide "s3cret-value-123" --text "$TEST_TEMP/words.txt" --raw "$TEST_TEMP/raw.bin" -- "$TEST_TEMP/asker.sh" -- "line:x" "wait:the key is" "exit"
  assert_success
  refute_output --partial "s3cret-value-123"
  run grep -c 's3cret-value-123' "$TEST_TEMP/words.txt" "$TEST_TEMP/raw.bin"
  assert_line "$TEST_TEMP/words.txt:0"
  assert_line "$TEST_TEMP/raw.bin:0"
  run grep -c 'the key is <hidden>' "$TEST_TEMP/words.txt"
  assert_output 1
}

@test "ttydrive: a step that runs out of time fails the run, names the step and shows the last words" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 1 -- "$TEST_TEMP/asker.sh" -- "wait:Ready now" "wait:words that never come" "exit"
  assert_failure 1
  assert_line "ok wait:Ready now"
  assert_output --partial "FAILED step 2 (wait:words that never come) ran out of time"
  assert_output --partial "--- the last words written"
}

@test "ttydrive: a program that ended before the words came is told apart from one that ran out of time" {
  need_python
  run python3 "$TTYDRIVE" --deadline 20 -- sh -c 'echo started; exit 3' -- "wait:words that never come" "exit"
  assert_failure 1
  assert_output --partial "FAILED step 1 (wait:words that never come): the program ended before the words came"
  refute_output --partial "ran out of time"
  assert_line "exit=3"
}

@test "ttydrive: the look at a timeout runs while the program is still there, hides what is hidden and is not run when every step was met" {
  need_python
  asker
  # A program that says who it is and then waits to be typed at.
  printf '#!/bin/sh\necho $$ > "$1"\necho Ready\nread -r line\n' > "$TEST_TEMP/waits.sh"
  chmod +x "$TEST_TEMP/waits.sh"
  PIDFILE="$TEST_TEMP/waits.pid" run python3 "$TTYDRIVE" --deadline 1 --hide "s3cret" \
    --at-timeout 'echo looked; echo the key is s3cret; kill -0 "$(cat "$PIDFILE")" && echo the-program-was-still-there' \
    -- "$TEST_TEMP/waits.sh" "$TEST_TEMP/waits.pid" -- "wait:Ready" "wait:words that never come" "exit"
  assert_failure 1
  assert_line "--- at the timeout"
  assert_line "looked"
  assert_line "the key is <hidden>"
  assert_line "the-program-was-still-there"
  refute_output --partial "s3cret"
  run kill -0 "$(cat "$TEST_TEMP/waits.pid")"
  assert_failure
  LOOKED="$TEST_TEMP/looked" run python3 "$TTYDRIVE" --deadline 20 --at-timeout 'echo looked > "$LOOKED"' -- "$TEST_TEMP/asker.sh" -- "wait:Ready now" "line:x" "wait:got:x" "exit"
  assert_success
  refute_output --partial "at the timeout"
  run cat "$TEST_TEMP/looked"
  assert_failure
}

@test "ttydrive: any reports which of its texts came" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 -- "$TEST_TEMP/asker.sh" -- "line:x" "any:no such words|got:x|the key" "exit"
  assert_success
  assert_line "ok any:no such words|got:x|the key any=got:x"
}
