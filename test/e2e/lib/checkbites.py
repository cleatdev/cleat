#!/usr/bin/env python3
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/lib/checkbites.py: do the tests of test/unit/e2e_check.bats bite?
#
#   python3 test/e2e/lib/checkbites.py [--list] [--check] [<name prefix>...]
#
# A test that passes when the thing it guards is broken is worth nothing. For
# each line of BREAKS this script breaks one place of check.sh, portlint.py,
# host-facts.sh, engine-desktop-mac.sh or (for the seam the two share) of
# bottle.sh, runs the one test that guards that place and expects it to FAIL. A break that no test notices is printed as
# MISSED and the script ends with 1. Five breaks are made in e2e_check.bats
# itself: two in its setup, which takes variables out of the environment of
# its tests, one in the test that starts its check with a signal at its
# default and two in the small terminal programs of the tests that type a
# Ctrl-C.
#
# Nothing of the tree is written. The breaks are made in a copy of test/ and
# test.sh under a temporary directory, which is removed at the end. One bats
# filter runs at a time. All of it takes about half an hour, which is a sum
# of its parts: eight minutes for the 149 breaks it held before the progress
# of check.sh, whose tests are paced by real pauses. No Docker.
#
# Before any break the tests run once on the unbroken copy and must pass. A
# test that fails by itself would read as CAUGHT under every break, which
# proves nothing. Then the script ends with 1 and names the test.
#
# Each entry: a name, the file, the text to find (it must be there exactly
# once, so a rewrite of the line shows as SKIPPED and not as a silent pass),
# what replaces it and the bats filter of the test that must fail.
#
# --check runs no test. It only says whether every entry still finds its
# text exactly once. The suite runs that, so a rewrite that leaves an entry
# behind fails a test the same day and not at the next run by hand.
#
# A break named in OLD_BASH undoes a mend of something only a bash before 4
# does (macOS has 3.2). Under a newer bash its test passes whatever the line
# says, so there it is printed as LEFT OUT and is neither caught nor missed.
# The bash that counts is the one PATH gives, which runs the tests.
#
# Runs on the host: Python 3.9 and the standard library only.
# ─────────────────────────────────────────────────────────────────────────────
import os
import shutil
import signal
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
D = "test/e2e/lib/engine-desktop-mac.sh"
C = "test/e2e/check.sh"
P = "test/e2e/lib/portlint.py"
H = "test/e2e/host-facts.sh"
B = "test/e2e/bottle.sh"
W = "test/pty/walk.sh"
U = "test/unit/e2e_check.bats"
BREAKS = [
 ("M01 bottle run without --assume-validated", C, 'if [ "$assume" = 1 ] && takes_flag "$script" "--assume-validated"; then', 'if false; then', "every case but the five"),
 ("M02 no slow case left out", C, 'SLOW_CASES="E76 E78 E79 E80 E84"', 'SLOW_CASES=""', "every case but the five"),
 ("M03 a run with no verdict line passes", C, 'L_RESULT=FAIL L_DETAIL="$script ended with $rc and printed no verdict, see $id.out"', 'L_RESULT=ok L_DETAIL="none"', "prints no verdict line"),
 ("M04 a script's exit status is ignored", C, '  elif [ "$rc" != 0 ]; then\n    L_RESULT=FAIL L_DETAIL="$line"\n  else\n    case', '  elif [ "$rc" != 0 ]; then\n    L_RESULT=ok L_DETAIL="$line"\n  else\n    case', "a failed harness turns"),
 ("M05 a FAIL verdict with exit 0 passes", C, '      *) L_RESULT=FAIL L_DETAIL="$line" ;;\n    esac\n  fi\n}', '      *) L_RESULT=ok L_DETAIL="$line" ;;\n    esac\n  fi\n}', "whose verdict line says FAIL"),
 ("M06 the facts layer asks docker in bottle mode", C, '--no-docker --tsv', '--tsv', "nothing asks this machine"),
 ("M07 the bottle is never removed", C, 'bottle_remove\n\n# ── The table', ':\n\n# ── The table', "the bottle is removed at the end"),
 ("M08 --keep-bottle keeps it after a signal", C, 'if [ "$KEEP_BOTTLE" = 1 ] && [ "$STOPPED" = 0 ]; then', 'if [ "$KEEP_BOTTLE" = 1 ]; then', "a signal stops the layer"),
 ("M09 no signal trap", C, 'trap on_signal INT TERM', ':', "a signal stops the layer"),
 ("M10 the quick check runs the whole suite", C, '  budget="$(skip_budget)"\n  if [ "$MODE" = full ]; then', '  budget="$(skip_budget)"\n  if true; then', "check quick: the lint"),
 ("M11 the full check runs the egress files only", C, '  budget="$(skip_budget)"\n  if [ "$MODE" = full ]; then', '  budget="$(skip_budget)"\n  if false; then', "check full: the whole suite once"),
 ("M12 skipped terminal tests pass", C, '  elif [ "$skip" != 0 ]; then\n    L_RESULT=FAIL L_DETAIL="$ok passed, but $skip tests were skipped', '  elif false; then\n    L_RESULT=FAIL L_DETAIL="$ok passed, but $skip tests were skipped', "terminal tests that were skipped"),
 ("M13 a unit run with no test passes", C, 'L_RESULT=FAIL L_DETAIL="no test ran, $skip skipped, see unit.out"', 'L_RESULT=ok L_DETAIL="none"', "a failing unit test fails"),
 ("M14 a suite with no summary passes", C, 'L_RESULT=FAIL L_DETAIL="./test.sh ended with $rc and printed no summary, see unit.out"', 'L_RESULT=ok L_DETAIL="none"', "ends without its summary"),
 ("M15 native on a Mac edits the validated line", C, 'if [ "$native" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then assume=0; fi', ':', "native on a Mac: the harness"),
 ("M16 native off a Mac keeps the shipped line", C, 'if [ "$native" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then assume=0; fi', 'if [ "$native" = 1 ]; then assume=0; fi', "native off a Mac"),
 ("M17 --native runs the owned-engine scripts on this daemon with no mark", C, 'owned) if [ -e "$OWNED_MARK" ]; then native=1; fi ;;', 'owned) native=1 ;;', "native on a Mac without that file"),
 ("N01 the engine script runs on this daemon beside the mark", C, '      engine) native=1 ;;', '      engine|bottle) native=1 ;;', "beside the file that marks"),
 ("N02 both flags are handed whatever the script names", C, 'takes_flag() { grep -q -e "$2" "$SELF_DIR/$1" 2>/dev/null; }', 'takes_flag() { true; }', "only when its own text names them"),
 ("N03 the owned flag is never handed", C, 'if [ "$native" = 0 ] || [ -e "$OWNED_MARK" ]; then args="--i-own-this-daemon $args"; fi', ':', "only when its own text names them"),
 ("N04 the evidence is pulled from the harness's place only", C, '[ -n "$inlogs" ] || inlogs=/home/dev/.cleat-e2e/logs', 'inlogs=/home/dev/.cleat-e2e/logs', "from the directory the script named"),
 ("N05 a layer's programs ignore an interrupt", C, 'as_own_group "$@" > "$log" 2>&1 < /dev/null &', '"$@" > "$log" 2>&1 < /dev/null &', "can still be ended by an interrupt"),
 ("N06 a bottle that is already there is used", C, 'if [ "$was_there" = 1 ] && [ "$KEEP_BOTTLE" != 1 ]; then', 'if false; then', "is already there is another check"),
 ("N07 a bottle this run did not make is removed", C, '[ "$BOTTLE_OURS" = 1 ] || return 0', ':', "is already there is another check"),
 ("N08 a bottle is matched by the end of its name", C, 'if ($1 == n) found = 1', 'if (index($1, n)) found = 1', "a bottle of another name"),
 ("N09 --keep-bottle refuses a bottle that is there", C, 'if [ "$was_there" = 1 ] && [ "$KEEP_BOTTLE" != 1 ]; then', 'if [ "$was_there" = 1 ]; then', "keep-bottle uses a bottle"),
 ("N10 memory is named for a native run too", C, '    if [ "$native" = 0 ]; then\n      L_DETAIL="$L_DETAIL. One possible', '    if true; then\n      L_DETAIL="$L_DETAIL. One possible', "names memory as one possible cause"),
 ("N11 memory is never named", C, '    if [ "$native" = 0 ]; then\n      L_DETAIL="$L_DETAIL. One possible', '    if false; then\n      L_DETAIL="$L_DETAIL. One possible', "names memory as one possible cause"),
 ("N12 a bottle name of any length is taken", C, '[ "${#BNAME}" -le 12 ] || die "--bottle-name takes at most 12 characters"', ':', "bottle-name picks the bottle"),
 ("M18 a bottle that did not start is used", C, 'if ! run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; then', 'run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; if false; then', "a bottle that does not start"),
 ("M19 no layer ran reads PASS", C, 'if [ "$N_OK" = 0 ]; then', 'if false; then', "no layer ran is a FAIL"),
 ("M20 a failed layer is not counted", C, 'FAIL|stop) N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $1" ;;', 'FAIL|stop) : ;;', "a failed harness turns"),
 ("M21 a lint finding passes", C, '  if [ "$rc" != 0 ]; then\n    L_RESULT=FAIL L_DETAIL="${last:-portlint printed nothing}"', '  if false; then\n    L_RESULT=FAIL L_DETAIL="${last:-portlint printed nothing}"', "a lint finding fails"),
 ("M22 a shellcheck error passes", C, 'L_RESULT=FAIL L_DETAIL="shellcheck found errors, see lint-shellcheck.out"', ':', "a shellcheck error fails"),
 ("M23 the Mac run stays on the list after it passed", C, 'if [ "$cond" = mac-run ] && [ "$MAC_RUN" = 1 ]; then', 'if false; then', "the Mac run leaves the list only when"),
 ("M24 --skip is ignored", C, '''  case " $OPT_SKIP " in *" $1 "*) printf 'left out with --skip'; return ;; esac''', ':', "only and --skip pick"),
 ("M25 the quick check runs the full-only layers", C, '''if [ "$MODE" = quick ] && [ "$2" != yes ]; then printf 'in the full check only'; fi''', ':', "check quick: the lint"),
 ("M26 the evidence of a failed bottle run is not pulled", C, 'bash "$BOTTLE" pull "$BNAME" "$inlogs" "$LOGS/$id-evidence" > /dev/null 2>&1 < /dev/null || true', ':', "a failed harness turns"),
 ("M27 the tree is not copied into the bottle", C, 'if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli; then', 'if false; then', "check quick: the lint"),
 ("M28 the quick check leaves the screen kit's file out", C, '"$REPO"/test/unit/egress_*.bats "$REPO"/test/unit/ui_kit.bats "$REPO"/test/unit/e2e_*.bats', '"$REPO"/test/unit/egress_*.bats "$REPO"/test/unit/e2e_*.bats', "the unit layer runs ui_kit.bats too"),
 ("P01 the sed -i rule finds nothing", P, '("sed-in-place", CMD + r"sed\\s+"', '("sed-in-place", CMD + r"sedx\\s+"', "a GNU-ism planted"),
 ("P02 the same, seen by the self-test", P, '("sed-in-place", CMD + r"sed\\s+"', '("sed-in-place", CMD + r"sedx\\s+"', "each rule finds the line"),
 ("P11 anything after || passes for the BSD twin", P, '"stat-c": r"\\|\\|\\s*stat\\s+" + SHORT + r"-f\\b",', '"stat-c": r"\\|\\|",', "each rule finds the line"),
 ("P12 a two-way branch on one line is a finding", P, 'if rule in TWO_WAY and re.search(TWO_WAY[rule], view):', 'if False:', "each rule finds the line"),
 ("P03 the linux-only mark is not read", P, 'if any(LINUX_ONLY.search(l) for l in text.split("\\n")[:40]):', 'if False:', "the linux-only mark"),
 ("P04 no syntax pass", P, 'def check_syntax(rel, path, shells, findings):\n', 'def check_syntax(rel, path, shells, findings):\n    return\n', "does not parse is a finding"),
 ("P05 no Python 3.9 parse", P, 'def check_python(rel, text, findings):\n', 'def check_python(rel, text, findings):\n    return\n', "host Python newer"),
 ("P06 a GNU-ism in a script of the tree", W, '\nscratch="$(mktemp -d', '\nreadlink -f "$0" >/dev/null\nscratch="$(mktemp -d', "every script a Mac run executes"),
 ("P07 the portable: mark is not read", P, '        if ALLOW.search(line):\n            continue\n', '', "each rule finds the line"),
 ("P08 in-box lines are read as host lines", P, '        inbox = bool(INBOX.search(line))', '        inbox = False', "each rule finds the line"),
 ("P09 a program over several lines is not read", P, '            if body is not None:\n                yield num, line, body\n', '', "each rule finds the line"),
 ("P10 a finding does not change the exit status", P, '        sys.stdout.write("portlint: %d finding(s) in %d file(s)%s (bash: %s)\\n" % (len(findings), checked, marked, names))\n        return 1', '        sys.stdout.write("portlint: %d finding(s) in %d file(s)%s (bash: %s)\\n" % (len(findings), checked, marked, names))\n        return 0', "a GNU-ism planted"),
 ("H01 Docker VMM is not told from the framework", H, 'if [ "$krun" = true ]; then vmm="Docker VMM"', 'if false; then vmm="Docker VMM"', "Docker VMM is named"),
 ("H02 keys are matched in one case only", H, 'LC_ALL=C grep -iEo "\\"$2\\"[[:space:]]*:[[:space:]]*(true|false)"', 'LC_ALL=C grep -Eo "\\"$2\\"[[:space:]]*:[[:space:]]*(true|false)"', "the older settings.json"),
 ("H03 --no-docker still asks the daemon", H, 'if [ "$OPT_NO_DOCKER" = 0 ] && command -v docker >/dev/null 2>&1; then\n  engine_raw=', 'if command -v docker >/dev/null 2>&1; then\n  engine_raw=', "asks the daemon nothing"),
 ("H04 a value is guessed when no key is there", H, '  else vmm="unknown"', '  else vmm="Apple Virtualization framework"', "names neither kind"),
 ("H06 a missing settings file is an error", H, '\nif [ -n "$OPT_TSV" ]; then', '\n[ -n "$settings" ] || exit 1\nif [ -n "$OPT_TSV" ]; then', "every fact is the word unknown"),
 ("N14 the path of the tree is handed over unquoted", C, 'bash "$BOTTLE" push "$BNAME" "$REPO" cli', 'bash "$BOTTLE" push "$BNAME" $REPO cli', "with a space in their paths"),
 ("N15 a layer stays in the session the terminal signals", C, 'exec perl -MPOSIX -e \'POSIX::setsid(); $SIG{INT}', 'exec perl -MPOSIX -e \'$SIG{INT}', "a Ctrl-C typed at a terminal reaches the harness once"),
 ("N16 a signal is passed to the command alone", C, 'kill -TERM -- "-$CHILD" 2>/dev/null || kill -TERM "$CHILD" 2>/dev/null', 'kill -TERM "$CHILD" 2>/dev/null', "a Ctrl-C typed at a terminal reaches the harness once"),
 ("N17 the harness runs before prove-bites", C, 'bites|no|engine|the harness fails on broken copies of the CLI (prove-bites.sh)\nreal|yes|engine|the cage on a real engine (egress-real.sh, quick: all but the five cases that wait minutes)\n', 'real|yes|engine|the cage on a real engine (egress-real.sh, quick: all but the five cases that wait minutes)\nbites|no|engine|the harness fails on broken copies of the CLI (prove-bites.sh)\n', "prove-bites runs before the harness"),
 ("N13 the verdict does not wait for a signalled harness", C, '    wait "$CHILD" 2>/dev/null\n  fi\n  CHILD=""', '    :\n  fi\n  CHILD=""', "the verdict waits until the harness"),
 ("D01 the driver does not ask for the mark", D, '[ -f "$MARK" ] || die "refused:', 'true || die "refused:', "without the file that marks a throwaway engine every verb"),
 ("D02 the driver runs off a Mac", D, '[ "$(uname -s 2>/dev/null)" = Darwin ] || die "macOS only"', ':', "without the file that marks a throwaway engine every verb"),
 ("D03 a docker info that never returns is waited for", D, 'if [ "$i" -ge $((secs * 5)) ]; then', 'if false; then', "state is up while docker info answers"),
 ("D04 state says up whatever docker info says", D, 'if engine_answers; then echo up; else echo down; fi', 'echo up', "state is up while docker info answers"),
 ("D05 stop never sends the quit event", D, 'told osascript 30 osascript -e "tell application id \\"$APP_ID\\" to quit" || rc=$?', 'rc=1', "stop sends the quit Apple event"),
 ("D06 no fallback when the quit event fails", D, '    if [ -n "$why" ]; then\n      how="docker desktop stop ($why)"', '    if false; then\n      how="docker desktop stop ($why)"', "falls back to docker desktop stop"),
 ("D07 stop says stopped while the engine answers", D, 'wait_down "$DOWN_WAIT" || die "the engine still answers after', 'wait_down "$DOWN_WAIT" || : "the engine still answers after', "falls back to docker desktop stop"),
 ("D08 crash signals nothing", D, '    told "kill -KILL $pids" 0 kill -KILL $pids || true\n    wait_down "$CRASH_WAIT"', '    : $pids\n    wait_down "$CRASH_WAIT"', "crash kills the process that holds the VM"),
 ("D09 crash stops Docker Desktop whole", D, '    told "kill -KILL $pids" 0 kill -KILL $pids || true\n    wait_down "$CRASH_WAIT"', '    docker desktop stop >/dev/null 2>&1\n    wait_down "$CRASH_WAIT"', "crash kills the process that holds the VM"),
 ("D10 crash knows one VM manager only", D, 'VM_NAMES="com.docker.virtualization com.docker.krun com.docker.hyperkit qemu-system"', 'VM_NAMES="com.docker.virtualization"', "under the name of each VM manager"),
 ("D11 crash with no VM process ends with 0", D, '[ -n "$pids" ] || die "found no process that holds the VM', '[ -n "$pids" ] || exit 0; : "found no process that holds the VM', "under the name of each VM manager"),
 ("D12 start asks for a restart when the application does not run", D, '    if app_running; then\n      if wait_up "$HEAL_WAIT"; then', '    if true; then\n      if wait_up "$HEAL_WAIT"; then', "start opens the application"),
 ("D13 start opens the application though it runs", D, '    if app_running; then\n      if wait_up "$HEAL_WAIT"; then', '    if false; then\n      if wait_up "$HEAL_WAIT"; then', "start after a crash waits"),
 ("D14 start never waits for Docker Desktop itself", D, '      if wait_up "$HEAL_WAIT"; then', '      if false; then', "start after a crash waits"),
 ("D15 start says started though nothing answers", D, 'wait_up "$START_WAIT" || die "the engine did not answer', 'wait_up "$START_WAIT" || : "the engine did not answer', "start after a crash waits"),
 ("D16 freeze ends with 0", D, 'die "freeze is not modelled', 'echo "freeze is not modelled', "freeze fails and says"),
 ("H08 --help prints the code too", H, "awk 'NR >= 2 { print } NR > 2 && /^# ──/ { exit }' \"$0\"", "awk 'NR >= 2 { print }' \"$0\"", "help prints the header whole"),
 ("H09 the guessed keys are not flagged", H, '    say "  ! the VM manager is read from two keys', '    : "  ! the VM manager is read from two keys', "a settings-store.json with the keys"),
 ("H10 the guess is flagged when nothing was read", H, '    fact "vm manager" "$VMM_P" "$VMM_P_FROM"\n  else', '    fact "vm manager" "$VMM_P" "$VMM_P_FROM"\n    say "  ! the VM manager is read from two keys"\n  else', "names neither kind"),
 ("H07 VirtioFS is named without a VM that can do it", H, 'if [ "$vfs" = true ] && { [ "$vf" = true ] || [ "$krun" = true ]; }; then share="VirtioFS"', 'if [ "$vfs" = true ]; then share="VirtioFS"', "host-facts"),
]

# The breaks of the fix round, 2026-11-11. The first of each group is the
# break a reviewer used or the code as it was before the fix.
FIX = [
 # A skip is never a pass.
 ("R01 a row of the suite that says skipped reads ok in the full check", C, '        *skipped*) why="$n: $line. A skipped terminal test drove no terminal" ;;\n', '', "a terminal file whose tests were skipped in the suite"),
 ("R02 a row of the suite with no test reads ok", C, '        "0 passed"*) why="$n: no test ran" ;;\n', '', "a terminal file whose tests were skipped in the suite"),
 ("R03 the suite is not handed a skip budget", C, 'env -u TEST_SHOW_TIMES "TEST_MAX_SKIPPED=$budget" "$REPO/test.sh" || rc=$?', 'env -u TEST_SHOW_TIMES "$REPO/test.sh" || rc=$?', "the suite is handed the skip budget"),
 ("R04 the skip budget is whatever the environment holds", C, 'skip_budget() { if [ "$(uname -s 2>/dev/null)" = Darwin ]; then printf 1; else printf 0; fi; }', 'skip_budget() { printf %s "${TEST_MAX_SKIPPED:-0}"; }', "the suite is handed the skip budget"),
 ("R05 a suite that failed on its budget does not say why", C, 'L_RESULT=FAIL L_DETAIL="$line${over:+. $over}"', 'L_RESULT=FAIL L_DETAIL="$line"', "the suite is handed the skip budget"),
 ("R06 a test skipped for a missing tool passes the quick unit layer", C, '  elif [ "$tool" -gt "$budget" ]; then', '  elif false; then', "a unit test skipped for a missing tool"),
 ("R07 a skipped test is counted as passed", C, '"$((${ok:-0} - ${skip:-0}))"', '"${ok:-0}"', "a unit test skipped for a missing tool"),
 ("R08 a skip is not shown beside an ok", C, '    if [ "$skip" != 0 ]; then\n      L_DETAIL="$L_DETAIL, $skip skipped and not counted', '    if false; then\n      L_DETAIL="$L_DETAIL, $skip skipped and not counted', "a unit test skipped for a missing tool"),
 ("R09 the tool skips are a list of check.sh's own and not the one of test.sh", C, """  printf '%s' "${got:-$TOOL_SKIPS_COPY}\"""", """  printf '%s' "$TOOL_SKIPS_COPY\"""", "are read out of test.sh"),
 # The golden frames.
 ("R10 the quick check leaves pty_screens.bats out", C, 'PTY_FILES="egress_pty pty_screens"', 'PTY_FILES="egress_pty"', "the terminal layer runs pty_screens.bats too"),
 ("R11 the full check does not read the row of pty_screens", C, 'PTY_FILES="egress_pty pty_screens"', 'PTY_FILES="egress_pty"', "row for pty_screens is read too"),
 ("R12 the lint does not read pty_screens.bats", P, '    "test/unit/pty_screens.bats",\n', '', "pty_screens.bats is read where the tree has it"),
 # A script that is not there.
 ("R13 a layer whose script is missing reads as left out", C, 'L_RESULT=FAIL L_DETAIL="test/e2e/$script is not in this tree, so nothing of this layer was proven" L_WHERE=-', 'L_RESULT=- L_DETAIL="no test/e2e/$script in this tree" L_WHERE=-', "whose script is not in the tree fails"),
 # The list for a person.
 ("R14 the Mac run leaves the list though prove-bites failed or was left out", C, '  && [ "$(result_of bites)" = ok ] && [ "$(result_of real)" = ok ]; then', '  && [ "$(result_of real)" = ok ]; then', "the Mac run leaves the list only when"),
 ("R15 the Mac run leaves the list on a machine that is not a Mac", C, '[ "$NATIVE" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ] \\\n  && [ "$(result_of bites)" = ok ]', '[ "$NATIVE" = 1 ] \\\n  && [ "$(result_of bites)" = ok ]', "the Mac run leaves the list only when"),
 ("R16 the Docker Desktop quit is not on the list", C, '6|always|Docker Desktop quit and reopened under a caged session. The engine layer here takes the engine of a bottle away, never Docker Desktop\n', '', "names every item of the coverage map"),
 ("R17 the facts item leaves the list with the Mac run", C, '8|always|The VM manager', '8|mac-run|The VM manager', "the facts item stays on the list"),
 ("R18 one of the three lines is not printed", C, '    mac_line E77 "it has to carry no remark about the box user being root"\n', '', "the three lines of the harness a person still reads"),
 ("R19 a line the harness did not print is passed over", C, 'say "         ${line:-(real.out has no such line: $1)}"', '[ -z "$line" ] || say "         $line"', "the three lines of the harness a person still reads"),
 # The bottle.
 ("R20 a new bottle is never offered the image", C, 'if run_logged "$LOGS/bottle-seed.out" bash "$BOTTLE" seed "$BNAME"; then', 'if false; then', "a new bottle is offered the box image"),
 ("R21 a kept bottle is offered the image again", C, 'if [ "$was_there" = 0 ] && [ "$STOPPED" = 0 ]; then', 'if [ "$STOPPED" = 0 ]; then', "a new bottle is offered the box image"),
 ("R22 the removal stays in the session the terminal signals", C, 'as_own_group bash "$BOTTLE" down "$BNAME"', "perl -e '$SIG{INT} = \"DEFAULT\"; exec @ARGV' bash \"$BOTTLE\" down \"$BNAME\"", "typed while the bottle is removed does not reach the removal"),
 ("R23 the same, with a Ctrl-C under the harness first", C, 'as_own_group bash "$BOTTLE" down "$BNAME"', "perl -e '$SIG{INT} = \"DEFAULT\"; exec @ARGV' bash \"$BOTTLE\" down \"$BNAME\"", "two Ctrl-C, one under the harness"),
 ("R24 a signal while the bottle is removed turns the verdict", C, '  if [ "$REMOVING" = 1 ]; then\n', '  if false; then\n', "typed while the bottle is removed does not reach the removal"),
 ("R25 the wait for the removal is not taken up again after a signal", C, 'while kill -0 "$pid" 2>/dev/null; do wait "$pid" 2>/dev/null; done', 'wait "$pid" 2>/dev/null', "typed while the bottle is removed does not reach the removal"),
 ("R26 a removal that failed is not said", C, "  if ! grep -q ' removed$' \"$LOGS/bottle-down.out\" 2>/dev/null; then", '  if false; then', "could not be removed is named with the command"),
 ("R27 a removal that failed names no command", C, ' Remove them with: test/e2e/bottle.sh down $BNAME"', '"', "could not be removed is named with the command"),
 ("R28 a removal is called failed whatever the tool said", C, "  if ! grep -q ' removed$' \"$LOGS/bottle-down.out\" 2>/dev/null; then", '  if true; then', "could not be removed is named with the command"),
 # host-facts.sh: what never reaches the record.
 ("H11 the shared folders are printed by name", H, "fact \"shared folders\" \"$n_dirs, not Docker's default list (their names are not printed)\" \"$shown: FilesharingDirectories\"", "fact \"shared folders\" \"$(printf '%s' \"$dirs\" | tr '\\n' ' ')\" \"$shown: FilesharingDirectories\"", "the shared folders are a count and never a name"),
 ("H12 five folders of any name are called the default", H, "if [ \"$(printf '%s\\n' \"$dirs\" | tr '\\n' ' ')\" = \"$(printf '%s\\n' \"$DEFAULT_SHARED\" | tr ' ' '\\n' | LC_ALL=C sort | tr '\\n' ' ')\" ]; then", 'if [ "$n_dirs" = 5 ]; then', "the shared folders are a count and never a name"),
 ("H13 the string value of a settings key is carried", H, "-e 's/:[[:space:]]*\".*$/:a-string/' ", "", "is counted and never named, with no switch"),
 ("H14 a key the script does not know is named in the row", H, 'if is_known_key "${kv%%=*}"; then', 'if true; then', "is counted and never named, with no switch"),
 ("H15 the keys the script does not know are printed under the row", H, '    say "      grep -Eio \'$RELATED_KEYS\' ~/Library/Group\\\\ Containers/group.com.docker/$shown"', '    say "      $(printf \'%s\' "$related" | tr \'\\n\' \' \')"', "is counted and never named, with no switch"),
 ("H23 the number of a settings key is carried", H, "-e 's/:[[:space:]]*[0-9][0-9]*$/:a-number/' ", "", "is counted and never named, with no switch"),
 ("H24 the command for the key names carries the path of the settings file", H, '~/Library/Group\\\\ Containers/group.com.docker/$shown"', '$settings"', "is counted and never named, with no switch"),
 ("H25 a switch names the keys the script does not know", H, '    --no-docker) OPT_NO_DOCKER=1 ;;\n', '    --no-docker) OPT_NO_DOCKER=1 ;;\n    --key-names) ;;\n', "is counted and never named, with no switch"),
 ("H26 a file that cannot be written is named by its path", H, 'die "cannot write the file named with --tsv"', 'die "cannot write $OPT_TSV"', "cannot be written fails without its path"),
 ("H27 the shell names the file that cannot be written", H, 'printf \'%s\' "$FACTS" 2>/dev/null > "$OPT_TSV"', 'printf \'%s\' "$FACTS" > "$OPT_TSV"', "cannot be written fails without its path"),
 ("H16 the path of the settings file is printed", H, 'shown="${settings##*/}"', 'shown="$settings"', "no path of this machine is printed"),
 ("H17 the settings folder is named by its path", H, 'vm_from_processes "no settings-store.json or settings.json in $DD_WHERE"', 'vm_from_processes "no settings-store.json or settings.json under $DD_DIR"', "no path of this machine is printed"),
 ("H18 the path of the app is printed", H, 'fact "docker desktop" "unknown" "no Docker.app/Contents/Info.plist with a version that defaults can read"', 'fact "docker desktop" "unknown" "no $DD_APP/Contents/Info.plist that defaults can read"', "no path of this machine is printed"),
 ("H19 the name the daemon gives itself is printed as it came", H, 'engine="$(expected "$engine_raw" "$ENGINE_FORM")" || engine=""', 'engine="$engine_raw"', "of a form nobody expected"),
 ("H20 a text is printed whatever its form", H, "  printf '%s\\n' \"$1\" | LC_ALL=C grep -Eq -e \"^($2)\\$\" || return 1\n", '', "of a form nobody expected"),
 ("H21 the file system type is printed as it came", H, '*) word="a kind this script does not know" fst="a type that is not printed" ;;', '*) word="a kind this script does not know" ;;', "of a form nobody expected"),
 ("H22 the image named with --measure is printed", H, '"the mount table of a container of the image named with --measure"', '"the mount table of a container of $OPT_MEASURE"', "of a form nobody expected"),
 ("R29 what the bottle tool said while it copied stays in a log", C, '  bottle_said "$LOGS/bottle-push.out"\n', '', "what the bottle tool says while it starts and copies"),
 ("R30 what the bottle tool said while it started stays in a log", C, '  bottle_said "$LOGS/bottle-up.out"\n', '', "what the bottle tool says while it starts and copies"),
 ("R31 a refusal of the bottle tool stays in a log", C, 'BOTTLE_WHY="this tree could not be copied into the bottle${why:+: $why}. See $LOGS/bottle-push.out"', 'BOTTLE_WHY="this tree could not be copied into the bottle, see $LOGS/bottle-push.out"', "no git checkout fails the layer with the tool's own words"),
 ("R32 a tree that could not be copied is run all the same", C, '  if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli; then', '  if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli && false; then', "no git checkout fails the layer with the tool's own words"),
 ("R33 a facts layer that read neither fact reads ok", C, '    L_RESULT=- L_DETAIL="neither the VM manager nor the file sharing kind could be read here', '    L_RESULT=ok L_DETAIL="neither the VM manager nor the file sharing kind could be read here', "read neither fact reads as not run"),
 ("R34 the sign-in cases are not handed --need-socat", C, '''    login) printf '%s' "--need-socat" ;;''', '''    login) printf '%s' "" ;;''', "always handed --need-socat"),
 # The seam with the real bottle tool. Three of the four break the tool and
 # not check.sh: what one prints is what the other reads.
 ("S01 the bottle tool lists the status before the name", B, "--format '{{.Names}}  {{.Status}}'", "--format '{{.Status}}  {{.Names}}'", "read off the tool's own list"),
 ("S02 the bottle tool's pull unpacks nothing", B, '"$(basename "$p")" | tar -xf - -C "$d" \\', '"$(basename "$p")" | cat > /dev/null \\', "the evidence of a failed run out"),
 ("S03 check.sh hands exec the command before the name", C, 'bash "$BOTTLE" exec "$BNAME" "cd cli && ./test/e2e/$script $args"', 'bash "$BOTTLE" exec "cd cli && ./test/e2e/$script $args" "$BNAME"', "the evidence of a failed run out"),
 ("S04 the bottle tool ends a removal with another word", B, "    printf '%s removed\\n' \"$c\" ;;", "    printf '%s is gone\\n' \"$c\" ;;", "the evidence of a failed run out"),
 # The driver for Docker Desktop.
 ("D17 crash kills a process of the same name outside Docker.app", D, '      if (index(path, "/Docker.app/Contents/") == 0) next\n', '', "outside Docker.app alone"),
 ("D18 crash matches a VM name anywhere in the path", D, 'if (index(base, want[i]) == 1) { print pid; next }', 'if (index(path, want[i])) { print pid; next }', "outside Docker.app alone"),
 ("D19 stop does not ask whose containers the engine holds", D, '    guard stop\n', '', "holds a container the caller did not name"),
 ("D20 crash does not ask whose containers the engine holds", D, '    guard crash\n', '', "holds a container the caller did not name"),
 ("D21 a list that cannot be read is taken for an empty one", D, "docker ps -a --format '{{.Names}}' || rc=2", "docker ps -a --format '{{.Names}}' || rc=0", "holds a container the caller did not name"),
 ("D22 a container the caller named is taken for somebody's", D, '    case "$mine" in *" $n "*) ;; *) OTHERS="$OTHERS $n" ;; esac\n  done\n  [ -z "$OTHERS" ]\n}\n# The guard of the two verbs', '    OTHERS="$OTHERS $n"\n  done\n  [ -z "$OTHERS" ]\n}\n# The guard of the two verbs', "holds a container the caller did not name"),
 # The lint.
 ("P13 a program inside a quoted command substitution is not read", P, '''            if c == "'":\n                in_s = True\n            elif c == '"':\n                stack.append("d")''', '''            if c == "'" and not stack:\n                in_s = True\n            elif c == '"':\n                stack.append("d")''', "inside a quoted command substitution"),
 ("P14 the same, seen by the self-test", P, '''            if c == "'":\n                in_s = True\n            elif c == '"':\n                stack.append("d")''', '''            if c == "'" and not stack:\n                in_s = True\n            elif c == '"':\n                stack.append("d")''', "each rule finds the line"),
 ("P15 sleep infinity is not found", P, 'CMD + r"sleep\\s+inf(?:inity)?\\b"', 'CMD + r"sleepx\\s+inf(?:inity)?\\b"', "inside a quoted command substitution"),
 ("P16 head -c with a negative count is not found", P, 'CMD + r"head\\s+(?:-[A-Za-z]\\s+)*-[nc]\\s*-[0-9]"', 'CMD + r"head\\s+-n\\s*-[0-9]"', "inside a quoted command substitution"),
 ("P17 a clean run reads as a verdict on the Mac", P, 'no finding by the rules%s (bash: %s)', 'nothing a Mac lacks%s (bash: %s)', "every script a Mac run executes"),
 ("P18 a brace inside the pattern of an address is taken for a block", P, 'r"(?:^|[/;!0-9}])\\s*\\{(?![0-9]+(?:,[0-9]*)?\\})', 'r"(?<![\\\\\\[$])\\{(?![0-9]+(?:,[0-9]*)?\\})', "each rule finds the line"),
]
BREAKS += FIX

# The progress of check.sh, 2026-11. Each break takes one thing back that a
# person or a log reader sees while a layer runs.
PROGRESS = [
 ("G01 --no-progress is taken and changes nothing", C, '    --no-progress) PROGRESS=off ;;\n', '    --no-progress) ;;\n', "no-progress and CLEAT_E2E_PROGRESS=0"),
 ("G02 CLEAT_E2E_PROGRESS=0 is not read", C, 'case "${CLEAT_E2E_PROGRESS:-1}" in 0|off|no) PROGRESS=off ;; esac', ':', "no-progress and CLEAT_E2E_PROGRESS=0"),
 ("G03 the status line is drawn off a terminal too", C, 'if [ "$PROGRESS" = on ] && [ -t 1 ]; then', 'if [ "$PROGRESS" = on ]; then', "off a terminal a case script that runs"),
 ("G04 a terminal that says it is dumb gets the status line", C, 'case "${TERM:-dumb}" in dumb) ;; *) P_TTY=1 ;; esac', 'P_TTY=1', "on a terminal the progress is one line"),
 ("G05 the status line is not cut to the window", C, """printf '\\r%s\\033[K' "${line:0:$((cols - 1))}\"""", """printf '\\r%s\\033[K' "$line\"""", "on a terminal the progress is one line"),
 ("G06 the status line is left standing under the next line", C, """    printf '\\r\\033[K'\n    P_DRAWN=0""", """    P_DRAWN=0""", "on a terminal the progress is one line"),
 ("G07 a failed test is not counted", C, 'else if ($0 ~ /^not ok /) { done++; bad++ }', 'else if ($0 ~ /^not ok /) { done++ }', "the unit and the terminal layer say"),
 ("G08 a case whose row comes twice is counted twice", C, '($2 in want) && !seen[$2]++) {', '($2 in want) && ++seen[$2]) {', "off a terminal a case script that runs"),
 ("G09 the row of the setup is counted as a case", C, '($2 in want) && !seen[$2]++) {', '!seen[$2]++) {', "off a terminal a case script that runs"),
 ("G10 the file named is the one before", C, 'if (done < upto) { s = s ", in " id[i]; break }', 'if (done <= upto) { s = s ", in " id[i]; break }', "the unit and the terminal layer say"),
 ("G11 a file is named although the plan is not the sum of the files", C, 'else if (plan && sum == plan) {', 'else if (plan) {', "the unit and the terminal layer say"),
 ("G12 the interval asked for is not read", C, 'P_EVERY="${CLEAT_E2E_PROGRESS_EVERY:-30}"', 'P_EVERY=30', "off a terminal a case script that runs"),
 ("G13 a line a second where nothing asked for one", C, 'P_EVERY="${CLEAT_E2E_PROGRESS_EVERY:-30}"', 'P_EVERY="${CLEAT_E2E_PROGRESS_EVERY:-1}"', "off a terminal a case script that runs"),
 ("G14 no line says how a layer ended", C, """    say "  ended   $id: $how after $(fmt_secs "$((SECONDS - t0))"). ${L_DETAIL:-the layer set no result}\"""", '    :', "off a terminal a case script that runs"),
 ("G15 the times are kept with --no-progress too", C, """  local key="$MODE|$NATIVE|$1" tmp="$DUR_FILE.$$"\n  [ "$PROGRESS" = on ] || return 0\n""", """  local key="$MODE|$NATIVE|$1" tmp="$DUR_FILE.$$"\n""", "no-progress and CLEAT_E2E_PROGRESS=0"),
 ("G16 what the layer took last time is not shown", C, """  P_LAST=" (last run: $res after $(fmt_secs "$secs"))\"""", """  P_LAST=\"\"""", "the time a layer took is kept"),
 ("G17 a time that is no number is shown", C, """  case "$secs" in ''|*[!0123456789]*) return 0 ;; esac\n""", '', "the time a layer took is kept"),
 ("G18 a layer that was stopped leaves its time", C, """  case "$2" in ok|FAIL) ;; *) return 0 ;; esac\n  mkdir -p""", """  mkdir -p""", "nothing of the progress is left"),
 ("G19 the copy of the tree into the bottle is not said", C, '  progress_plain "copying this tree into the bottle"\n', '', "while the bottle starts and takes the tree"),
 ("G20 what the bottle tool said is not shown", C, 'if (tool != "") s = s (s != "" ? ". " : "") "The bottle tool says: " tool', 'if (0) s = s', "while the bottle starts and takes the tree"),
 ("G21 a colour of a log is shown as its letters", C, '      gsub(/\\033\\[[0-9;?]*[A-Za-z]/, "")\n', '', "off a terminal a case script that runs"),
 ("G22 a control byte of a log reaches the reader", C, '      gsub(/[^ -~]/, "")\n      if ($0 ~ /[^ ]/) last = $0', '      if ($0 ~ /[^ ]/) last = $0', "off a terminal a case script that runs"),
 ("G23 the progress leaves a process behind that holds the output of the check", C, '  progress_clear\n}\n\n# What a layer took', '  sleep 5 &\n  progress_clear\n}\n\n# What a layer took', "nothing of the progress is left"),
 ("G24 the files of the suite are counted from rows that are none", C, 'else if ($0 ~ /^ +[A-Za-z0-9_]+ +\\([0-9]+ passed/) {', 'else if ($0 ~ /passed/) {', "the whole suite says the files done"),
 ("G25 a file with a failed test is not counted as one", C, '        if ($0 ~ / failed/) bad++\n', '', "the whole suite says the files done"),
 ("G26 the seconds start again with every command of a layer", C, '  local log="$1" naps=0 next\n', '  local log="$1" naps=0 next\n  P_T0=$SECONDS\n', "while the bottle starts and takes the tree"),
]
BREAKS += PROGRESS

# The repair after the check of the progress, 2026-11-23. The first two and
# the last take back what the tests do for themselves, the rest break
# check.sh.
REPAIR = [
 ("J01 the tests of the progress take CLEAT_E2E_PROGRESS from the caller of bats", U, 'unset CLEAT_E2E_ROOT CLEAT_E2E_PROGRESS CLEAT_E2E_PROGRESS_EVERY', 'unset CLEAT_E2E_ROOT CLEAT_E2E_PROGRESS_EVERY', "the tests of this file hold whatever"),
 ("J02 the tests of the progress take CLEAT_E2E_PROGRESS_EVERY from the caller of bats", U, 'unset CLEAT_E2E_ROOT CLEAT_E2E_PROGRESS CLEAT_E2E_PROGRESS_EVERY', 'unset CLEAT_E2E_ROOT CLEAT_E2E_PROGRESS', "the tests of this file hold whatever"),
 ("J03 a line written to a reader that left ends the check", C, 'trap : PIPE\n', '', "a reader of its output that goes away"),
 ("J04 the same where a Ctrl-C ended tee first", C, 'trap : PIPE\n', '', "typed while the output goes through tee"),
 ("J05 the check ignores a broken pipe, so every tool it asks does", C, 'trap : PIPE\n', "trap '' PIPE\n", "a program a layer starts and a tool the check asks"),
 ("J06 a layer keeps a broken pipe ignored that the check was started with", C, ' $SIG{PIPE} = "DEFAULT";', '', "a program a layer starts and a tool the check asks"),
 ("J07 the check goes on writing to a reader that left", C, '  OUT_GONE=1\n  exec > /dev/null\n', '  OUT_GONE=1\n', "a reader of its output that goes away"),
 ("J08 nothing says that the reader left", C, """  { printf '%s\\n' "$GONE_LINE" >&9; } 2>/dev/null || printf '%s\\n' "$GONE_LINE" >&2 2>/dev/null\n""", '', "a reader of its output that goes away"),
 ("J09 a window under 20 columns is taken for one of 80", C, '  [ "$cols" -gt 0 ] || cols=80\n', '  [ "$cols" -ge 20 ] || cols=80\n', "cut to a window of any width"),
 ("J10 a window that says 0 columns is cut to", C, '  [ "$cols" -gt 0 ] || cols=80\n', '', "cut to a window of any width"),
 ("J11 the last line of a script is quoted whole", C, '      last = quoted(last)\n', '', "what a progress line quotes from a log"),
 ("J12 the last word of the bottle tool is quoted whole", C, '      tool = quoted(tool)\n', '', "what a progress line quotes from a log"),
 ("J13 a line of 120 characters is cut too", C, 'return length(text) > quote ?', 'return length(text) >= quote ?', "what a progress line quotes from a log"),
 ("J14 the times go to the harness's root whatever --logs says", C, '[ -n "$TIMES_DIR" ] || TIMES_DIR="$LOGS"\n', 'TIMES_DIR="${CLEAT_E2E_ROOT:-${HOME:-/tmp}/.cleat-e2e}/check"\n', "with --logs the times of the layers"),
 ("J15 the place of the logs follows CLEAT_E2E_ROOT, which is the harness's root", C, 'CHECK_HOME="${HOME:-/tmp}/.cleat-e2e-check"\n', 'CHECK_HOME="${CLEAT_E2E_ROOT:-${HOME:-/tmp}/.cleat-e2e-check}"\n', "with --logs the times of the layers"),
 ("J16 a status line is drawn in a command's first second", C, '    [ "$naps" -ge 7 ] || continue\n', '', "on a terminal the progress is one line"),
 ("J17 the words of a stop are written into a status line that stands", C, 'say() { progress_clear; printf', 'say() { printf', "typed at a status line that stands"),
 ("J18 a script is asked for its list with --no-progress too", C, '  P_KIND=cases P_NOTE="" P_LIST=""\n  [ "$PROGRESS" = on ] || return 0\n', '  P_KIND=cases P_NOTE="" P_LIST=""\n', "no-progress and CLEAT_E2E_PROGRESS=0"),
 ("J19 what bash says of a failed write reaches stderr, for a line between two layers", C, """printf '%s\\n' "$*" 2>/dev/null || out_gone""", """printf '%s\\n' "$*" || out_gone""", "a reader of its output that goes away"),
 ("J20 the same for a line of the progress, which is written while a layer is watched", C, 'progress_watch "$log" 9>&2 2>/dev/null', 'progress_watch "$log" 9>&2', "a reader of its output that goes away"),
 ("J21 the test of a tool the check asks takes the signal of a broken pipe as bats was started with it", U, 'import os, signal, sys\nsignal.signal(signal.SIGPIPE, signal.SIG_DFL)\nos.execvp', 'import os, signal, sys\nos.execvp', "the test of a pipe that breaks holds where bats itself"),
]
BREAKS += REPAIR

# The second repair, 2026-11-23, after a test of the first one failed by
# chance on a busy machine. The first three are the two marks of a status
# line. K03 is the order as it was with the moment between the draw and the
# mark made long enough to type into: the race itself, which the test of a
# Ctrl-C at a standing line lost now and then.
SECOND = [
 ("K01 a status line is marked as drawn only behind the draw", C, '  local line cols\n  P_DRAWN=1\n', '  local line cols\n', "typed while a status line is being made"),
 ("K02 a status line drawn after a signal took its mark away stands unmarked", C, """  printf '\\r%s\\033[K' "${line:0:$((cols - 1))}"\n  P_DRAWN=1\n""", """  printf '\\r%s\\033[K' "${line:0:$((cols - 1))}"\n""", "typed while a status line is being made"),
 ("K03 the order as it was, with two tenths of a second between the draw and the mark", C, """  printf '\\r%s\\033[K' "${line:0:$((cols - 1))}"\n  P_DRAWN=1\n""", """  P_DRAWN=0\n  printf '\\r%s\\033[K' "${line:0:$((cols - 1))}"\n  sleep 0.2\n  P_DRAWN=1\n""", "typed at a status line that stands"),
 ("K04 an interval that begins with a zero is read as bash reads it", C, 'P_EVERY=$((10#$P_EVERY))\n', '', "an interval of 08 seconds"),
 ("K05 zeros alone are an interval of no seconds", C, '[ "$P_EVERY" -gt 0 ] || P_EVERY=30\n', '', "an interval of 08 seconds"),
 ("K06 a kept time that begins with a zero is read as bash reads it", C, '  secs=$((10#$secs))\n', '', "the time a layer took is kept"),
 ("K07 a command that was stopped under the progress reads as one that ended well", C, '      rc=143\n', '      rc=0\n', "a signal while the bottle starts"),
 ("K08 the watch of a command leaves its status line standing when the command ends", C, '  done\n  progress_clear\n}\n', '  done\n}\n', "what the bottle tool said stands on a row of its own"),
 ("K09 a script is asked for its list whether its own text names the flag or not", C, '  if ! takes_flag "$1" "--list"; then P_KIND=plain; return 0; fi\n', '', "does not name the flag is never asked"),
 ("K10 a native run is shown the time of a run in a bottle", C, """row="$(grep -F -e "$MODE|$NATIVE|$1|\"""", """row="$(grep -F -e "$MODE|0|$1|\"""", "the time a layer took is kept"),
 ("K11 a native run replaces the time of a run in a bottle", C, 'local key="$MODE|$NATIVE|$1"', 'local key="$MODE|0|$1"', "the time a layer took is kept"),
 ("K12 the result of a kept row is not looked at when its time is read", C, """  case "$res" in ok|FAIL) ;; *) return 0 ;; esac\n  # A decimal number""", """  # A decimal number""", "the time a layer took is kept"),
 ("K13 a layer that was not counted ends with a dash for its result", C, """    if [ "$how" = - ]; then how="not counted"; fi\n""", '', "a facts layer that read neither fact"),
 ("K14 nothing says that bats has not printed its plan yet", C, 'if (!plan && !done) s = "bats is counting the tests"', 'if (0) s = ""', "the unit and the terminal layer say"),
 ("K15 nothing says that bats ran its last test", C, 'if (plan && done >= plan) s = s ", bats is ending"', 'if (0) s = ""', "the unit and the terminal layer say"),
 ("K16 nothing says that the suite has not printed its first line yet", C, 'if (!plan) s = "the suite is starting"', 'if (0) s = ""', "the whole suite says the files done"),
 ("K17 a script with no list shows nothing of what it wrote", C, 'else if (s == "" && last != "") s = "its last line: " last', 'else if (0) s = ""', "does not name the flag is never asked"),
 ("K18 the program that types a Ctrl-C starts its command with the interrupt as bats was started with it", U, '    signal.signal(signal.SIGINT, signal.SIG_DFL)\n    signal.signal(signal.SIGPIPE, signal.SIG_DFL)\n    os.execvp(sys.argv[2], sys.argv[2:])', '    signal.signal(signal.SIGPIPE, signal.SIG_DFL)\n    os.execvp(sys.argv[2], sys.argv[2:])', "the tests that type a Ctrl-C hold where bats itself"),
 ("K19 the same for the program that runs the check in a terminal of a given size", U, '    signal.signal(signal.SIGINT, signal.SIG_DFL)\n    signal.signal(signal.SIGPIPE, signal.SIG_DFL)\n    os.execvp(sys.argv[3], sys.argv[3:])', '    signal.signal(signal.SIGPIPE, signal.SIG_DFL)\n    os.execvp(sys.argv[3], sys.argv[3:])', "the tests that type a Ctrl-C hold where bats itself"),
 ("K20 an interval that begins with a zero is taken for the default", C, 'P_EVERY=$((10#$P_EVERY))\n', 'case "$P_EVERY" in 0*) P_EVERY=30 ;; esac\n', "an interval of 08 seconds"),
 ("K21 a script with no list is shown with the counts of a list it never gave", C, 'then P_KIND=plain; return 0; fi', 'then return 0; fi', "does not name the flag is never asked"),
]
BREAKS += SECOND

# The third repair, 2026-11-23. L01 to L04 are the word of bash about a layer
# that a signal killed and the descriptor that keeps the real stderr while a
# layer is watched. L05 to L08 are the commands that were started after the
# check had been told to stop. L09 to L15 are the place of the logs, which
# was inside the root the harness guards. They are also the stop of a native
# run that finds the logs of earlier checks still there.
THIRD = [
 ("L01 the watch of a layer runs with stderr open, so bash writes its word about a layer that a signal killed", C, 'progress_watch "$log" 9>&2 2>/dev/null', 'progress_watch "$log" 9>&2', "a layer that a signal killed brings no word of bash"),
 ("L02 the same on a terminal, where that word stood behind the status line", C, 'progress_watch "$log" 9>&2 2>/dev/null', 'progress_watch "$log" 9>&2', "on a terminal a layer that a signal killed"),
 ("L03 the line that says the reader left is written to the closed stderr of the watch", C, """  { printf '%s\\n' "$GONE_LINE" >&9; } 2>/dev/null || printf""", """  printf""", "a reader of its output that goes away"),
 ("L04 a descriptor 9 the check was started with takes the line that says the reader left", C, 'exec 9>&-\n', '', "a reader of its output that goes away"),
 ("L05 a signal while the box image is copied leaves the bottle ready, so the harness is asked for its list", C, '  if [ "$STOPPED" = 1 ]; then\n    BOTTLE_WHY="stopped by a signal while the bottle was made ready"\n    return 1\n  fi\n', '', "while the box image is copied into a new bottle"),
 ("L06 a command is started although the check was told to stop", C, """  if [ "$STOPPED" = 1 ]; then\n    printf 'check: not started, the check had been told to stop\\n' 2>/dev/null > "$log"\n    return 143\n  fi\n""", '', "between two commands of a layer"),
 ("L07 a bottle is claimed after a stop that came while the bottles were listed", C, '  if [ "$STOPPED" = 1 ]; then\n    BOTTLE_STATE=failed BOTTLE_WHY="stopped by a signal before the bottle was started"\n    return 1\n  fi\n', '', "between two commands of a layer"),
 ("L08 the evidence of a run is looked for after a stop that came while the harness was asked for its list", C, '    if [ "$STOPPED" = 1 ]; then return; fi\n', '', "between two commands of a layer"),
 ("L09 the logs go into the root the harness guards, as they did", C, 'CHECK_HOME="${HOME:-/tmp}/.cleat-e2e-check"\n', 'CHECK_HOME="${HOME:-/tmp}/.cleat-e2e/check"\n', "is no root of the harness"),
 ("L10 a native run starts although the harness will refuse its root", C, 'if [ "$NATIVE" = 1 ] && [ -d "$HARNESS_ROOT/check" ] && [ ! -f "$HARNESS_ROOT/$HARNESS_MARK" ]; then', 'if false; then', "where the logs of earlier checks still stand"),
 ("L11 the stop looks for no mark of the harness", C, ' && [ ! -f "$HARNESS_ROOT/$HARNESS_MARK" ]; then', '; then', "where the logs of earlier checks still stand"),
 ("L12 the stop comes for a run in a bottle too", C, 'if [ "$NATIVE" = 1 ] && [ -d "$HARNESS_ROOT/check" ]', 'if [ -d "$HARNESS_ROOT/check" ]', "where the logs of earlier checks still stand"),
 ("L13 the stop comes for a native run that starts no harness", C, "  if [ -z \"$(wanted real \"$(layer_field real 2)\")\" ] || [ -z \"$(wanted bites \"$(layer_field bites 2)\")\" ]; then", '  if true; then', "where the logs of earlier checks still stand"),
 ("L14 the stop looks at the home directory whatever root the caller named for the harness", C, 'HARNESS_ROOT="${CLEAT_E2E_ROOT:-${HOME:-/tmp}/.cleat-e2e}"', 'HARNESS_ROOT="${HOME:-/tmp}/.cleat-e2e"', "where the logs of earlier checks still stand"),
 ("L15 the times of the layers are read where they were kept until 2026-11-23", C, 'DUR_FILE="$TIMES_DIR/last-times"', 'DUR_FILE="$TIMES_DIR/last-times"; [ -f "$DUR_FILE" ] || DUR_FILE="$HARNESS_ROOT/check/last-times"', "A time kept at the old place"),
]
BREAKS += THIRD

# The fourth repair, 2026-11-24. Q01: a check that was started with stderr
# closed said nothing while a layer ran, under bash 3.2 only. Q02: a signal
# that came between the start of a command and the note of its process was
# not passed on to that command. Q03: the head of the table was the one line
# this shell wrote to a reader that may have left with a word of bash to
# follow.
FOURTH = [
 ("Q01 the watch copies stderr whether there is one or not, which a bash 3.2 takes for a failed redirection", C, '    if true >&2; then\n      progress_watch "$log" 9>&2 2>/dev/null\n    else\n      progress_watch "$log" 2>/dev/null\n    fi\n', '    progress_watch "$log" 9>&2 2>/dev/null\n', "started with stderr closed it still says"),
 ("Q02 a stop that was marked before the command was noted is not passed on to it", C, '  if [ "$STOPPED" = 1 ]; then tell_child; fi\n', '', "between the start of a command and the note of it"),
 ("Q03 the head of the table is written by a printf of the shell itself", C, """say "$(printf '  %-7s %-6s %6s  %-7s %s' "layer" "result" "time" "where" "what it said")\"""", """printf '  %-7s %-6s %6s  %-7s %s\\n' "layer" "result" "time" "where" "what it said\"""", "leaves at the empty line before the table"),
]
BREAKS += FOURTH

# The fifth repair, 2026-11-27. Two halves of mends of the third that no
# break held: the stop of a native run of the bites layer alone and the
# guard of a command in a run without the progress.
FIFTH = [
 ("V01 the stop of a native run looks at the real layer only", C, ' || [ -z "$(wanted bites "$(layer_field bites 2)")" ]; then', '; then', "where the logs of earlier checks still stand"),
 ("V02 a command is started after a stop where the progress does not watch", C, """  if [ "$STOPPED" = 1 ]; then\n    printf 'check: not started""", """  if [ "$STOPPED" = 1 ] && [ "$PROGRESS" = on ]; then\n    printf 'check: not started""", "between two commands of a layer"),
]
BREAKS += FIFTH
OLD_BASH = ("Q01 ",)


def bash_major():
    """The first number of the version of the bash PATH gives, 0 when it says none."""
    try:
        r = subprocess.run(["bash", "-c", "echo ${BASH_VERSINFO[0]}"], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
        return int(r.stdout.strip() or 0)
    except (OSError, ValueError):
        return 0


def main(argv):
    # A script's background command starts with the interrupt and quit signals
    # ignored and every program under it inherits that. The tests that type
    # a Ctrl-C into a terminal once failed by themselves when started so.
    # Their small terminal programs give the interrupt back now and two
    # breaks below take that away again. Both signals still get a
    # disposition a child starts afresh with here, whatever this script was
    # started under, so no other test can meet the same.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    signal.signal(signal.SIGQUIT, signal.SIG_DFL)
    if "--help" in argv or "-h" in argv:
        sys.stdout.write("usage: checkbites.py [--list] [--check] [<name prefix>...]\n")
        return 0
    if "--check" in argv:
        stale = 0
        for name, rel, old, _new, _flt in BREAKS:
            try:
                with open(os.path.join(REPO, rel)) as f:
                    n = f.read().count(old)
            except OSError:
                n = -1
            if n != 1:
                stale += 1
                sys.stdout.write("STALE   %s: its text is in %s %s\n"
                                 % (name, rel, "not at all, the file is missing" if n < 0 else "%d times, not once" % n))
        if stale:
            sys.stdout.write("FAIL: %d of %d breaks no longer find their text\n" % (stale, len(BREAKS)))
            return 1
        sys.stdout.write("PASS: %d breaks, each finds its text once\n" % len(BREAKS))
        return 0
    if "--list" in argv:
        for name, rel, _old, _new, flt in BREAKS:
            sys.stdout.write("%-70s %s\n" % (name, rel))
        return 0
    only = [a for a in argv if not a.startswith("-")]
    work = tempfile.mkdtemp(prefix="cleat-checkbites.")
    caught = missed = left = 0
    major = bash_major()
    try:
        shutil.copytree(os.path.join(REPO, "test"), os.path.join(work, "test"), symlinks=True,
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy2(os.path.join(REPO, "test.sh"), os.path.join(work, "test.sh"))
        bats = os.path.join(work, "test/bats/bin/bats")
        chosen = [b for b in BREAKS if not only or any(b[0].startswith(o) for o in only)]
        if not chosen:
            sys.stdout.write("FAIL: no break has a name that starts with %s\n" % " or ".join(only))
            return 1
        # The whole file once when every break runs, else the tests the
        # chosen breaks name.
        base = [None] if not only else sorted(set(b[4] for b in chosen))
        for flt in base:
            cmd = [bats] + (["-f", flt] if flt else []) + [os.path.join(work, "test/unit/e2e_check.bats")]
            r = subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               universal_newlines=True, cwd=work)
            lines = r.stdout.split("\n")
            ran = [l for l in lines if l.startswith(("ok ", "not ok "))]
            bad = [l for l in lines if l.startswith("not ok ")]
            if r.returncode != 0 or bad or not ran:
                sys.stdout.write("FAIL: before any break %d test(s) ran and %d failed (%s), so a break caught by one of them proves nothing\n"
                                 % (len(ran), len(bad), "the filter %r" % flt if flt else "the whole file"))
                for l in bad[:5]:
                    sys.stdout.write("  %s\n" % l)
                return 1
        sys.stdout.write("unbroken: %s\n" % ("the whole file passes" if not only else "%d test filter(s) pass" % len(base)))
        sys.stdout.flush()
        for name, rel, old, new, flt in chosen:
            if name.startswith(OLD_BASH) and major >= 4:
                left += 1
                sys.stdout.write("LEFT OUT %s: it bites under a bash before 4 only and the bash here is %d\n" % (name, major))
                continue
            path = os.path.join(work, rel)
            with open(path) as f:
                orig = f.read()
            if orig.count(old) != 1:
                sys.stdout.write("SKIPPED %s: its text is there %d times, not once\n" % (name, orig.count(old)))
                missed += 1
                continue
            mode = os.stat(path).st_mode
            try:
                with open(path, "w") as f:
                    f.write(orig.replace(old, new, 1))
                r = subprocess.run([bats, "-f", flt, os.path.join(work, "test/unit/e2e_check.bats")],
                                   stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   universal_newlines=True, cwd=work)
            finally:
                with open(path, "w") as f:
                    f.write(orig)
                os.chmod(path, mode)
            lines = r.stdout.split("\n")
            bad = [l for l in lines if l.startswith("not ok ")]
            ran = [l for l in lines if l.startswith(("ok ", "not ok "))]
            if r.returncode != 0 and bad:
                caught += 1
                sys.stdout.write("CAUGHT  %s\n          by: %s\n" % (name, bad[0].split(" ", 3)[3]))
            else:
                missed += 1
                sys.stdout.write("MISSED  %s (the filter %r ran %d test(s), bats ended with %d)\n"
                                 % (name, flt, len(ran), r.returncode))
            sys.stdout.flush()
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if caught + missed + left == 0:
        sys.stdout.write("FAIL: no break has a name that starts with %s\n" % " or ".join(only))
        return 1
    if missed:
        sys.stdout.write("FAIL: %d of %d breaks were not caught\n" % (missed, caught + missed))
        return 1
    sys.stdout.write("PASS: %d breaks, each caught by its test%s\n"
                     % (caught, ". %d left out, for a bash before 4" % left if left else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
