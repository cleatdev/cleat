#!/usr/bin/env python3
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/lib/checkbites.py: do the tests of test/unit/e2e_check.bats bite?
#
#   python3 test/e2e/lib/checkbites.py [--list] [--check] [<name prefix>...]
#
# A test that passes when the thing it guards is broken is worth nothing. For
# each line of BREAKS this script breaks one place of check.sh, portlint.py,
# host-facts.sh or engine-desktop-mac.sh, runs the one test that guards that
# place and expects it to FAIL. A break that no test notices is printed as
# MISSED and the script ends with 1.
#
# Nothing of the tree is written. The breaks are made in a copy of test/ and
# test.sh under a temporary directory, which is removed at the end. One bats
# filter runs at a time. All of it takes about four minutes. No Docker.
#
# Each entry: a name, the file, the text to find (it must be there exactly
# once, so a rewrite of the line shows as SKIPPED and not as a silent pass),
# what replaces it and the bats filter of the test that must fail.
#
# --check runs no test. It only says whether every entry still finds its
# text exactly once. The suite runs that, so a rewrite that leaves an entry
# behind fails a test the same day and not at the next run by hand.
#
# Runs on the host: Python 3.9 and the standard library only.
# ─────────────────────────────────────────────────────────────────────────────
import os
import shutil
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
D = "test/e2e/lib/engine-desktop-mac.sh"
C = "test/e2e/check.sh"
P = "test/e2e/lib/portlint.py"
H = "test/e2e/host-facts.sh"
W = "test/pty/walk.sh"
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
 ("M10 the quick check runs the whole suite", C, '  if [ "$MODE" = full ]; then\n    run_logged "$LOGS/unit.out" "$REPO/test.sh" || rc=$?', '  if true; then\n    run_logged "$LOGS/unit.out" "$REPO/test.sh" || rc=$?', "check quick: the lint"),
 ("M11 the full check runs the egress files only", C, '  if [ "$MODE" = full ]; then\n    run_logged "$LOGS/unit.out" "$REPO/test.sh" || rc=$?', '  if false; then\n    run_logged "$LOGS/unit.out" "$REPO/test.sh" || rc=$?', "check full: the whole suite once"),
 ("M12 skipped terminal tests pass", C, "if grep -q '# skip' \"$LOGS/pty.out\" 2>/dev/null; then", 'if false; then', "terminal tests that were skipped"),
 ("M13 a unit run with no test passes", C, 'L_RESULT=FAIL L_DETAIL="no test ran, see unit.out"', 'L_RESULT=ok L_DETAIL="none"', "a failing unit test fails"),
 ("M14 a suite with no summary passes", C, 'L_RESULT=FAIL L_DETAIL="./test.sh ended with $rc and printed no summary, see unit.out"', 'L_RESULT=ok L_DETAIL="none"', "ends without its summary"),
 ("M15 native on a Mac edits the validated line", C, 'if [ "$native" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then assume=0; fi', ':', "native on a Mac: the harness"),
 ("M16 native off a Mac keeps the shipped line", C, 'if [ "$native" = 1 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then assume=0; fi', 'if [ "$native" = 1 ]; then assume=0; fi', "native off a Mac"),
 ("M17 --native runs the owned-engine scripts on this daemon with no mark", C, 'owned) if [ -e "$OWNED_MARK" ]; then native=1; fi ;;', 'owned) native=1 ;;', "native on a Mac without that file"),
 ("N01 the engine script runs on this daemon beside the mark", C, '      engine) native=1 ;;', '      engine|bottle) native=1 ;;', "beside the file that marks"),
 ("N02 both flags are handed whatever the script names", C, 'takes_flag() { grep -q -e "$2" "$SELF_DIR/$1" 2>/dev/null; }', 'takes_flag() { true; }', "only when its own text names them"),
 ("N03 the owned flag is never handed", C, 'if [ "$native" = 0 ] || [ -e "$OWNED_MARK" ]; then args="--i-own-this-daemon $args"; fi', ':', "only when its own text names them"),
 ("N04 the evidence is pulled from the harness's place only", C, '[ -n "$inlogs" ] || inlogs=/home/dev/.cleat-e2e/logs', 'inlogs=/home/dev/.cleat-e2e/logs', "from the directory the script named"),
 ("N05 a layer's programs ignore an interrupt", C, 'as_own_group "$@" > "$log" 2>&1 < /dev/null &', '"$@" > "$log" 2>&1 < /dev/null &', "can still be ended by an interrupt"),
 ("N06 a bottle that is already there is used", C, 'if bottle_exists && [ "$KEEP_BOTTLE" != 1 ]; then', 'if false; then', "is already there is another check"),
 ("N07 a bottle this run did not make is removed", C, '[ "$BOTTLE_OURS" = 1 ] || return 0', ':', "is already there is another check"),
 ("N08 a bottle is matched by the end of its name", C, 'if ($1 == n) found = 1', 'if (index($1, n)) found = 1', "a bottle of another name"),
 ("N09 --keep-bottle refuses a bottle that is there", C, 'if bottle_exists && [ "$KEEP_BOTTLE" != 1 ]; then', 'if bottle_exists; then', "keep-bottle uses a bottle"),
 ("N10 memory is named for a native run too", C, '    if [ "$native" = 0 ]; then\n      L_DETAIL="$L_DETAIL. One possible', '    if true; then\n      L_DETAIL="$L_DETAIL. One possible', "names memory as one possible cause"),
 ("N11 memory is never named", C, '    if [ "$native" = 0 ]; then\n      L_DETAIL="$L_DETAIL. One possible', '    if false; then\n      L_DETAIL="$L_DETAIL. One possible', "names memory as one possible cause"),
 ("N12 a bottle name of any length is taken", C, '[ "${#BNAME}" -le 12 ] || die "--bottle-name takes at most 12 characters"', ':', "bottle-name picks the bottle"),
 ("M18 a bottle that did not start is used", C, 'if ! run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; then', 'run_logged "$LOGS/bottle-up.out" bash "$BOTTLE" up "$BNAME"; if false; then', "a bottle that does not start"),
 ("M19 no layer ran reads PASS", C, 'if [ "$N_OK" = 0 ]; then', 'if false; then', "no layer ran is a FAIL"),
 ("M20 a failed layer is not counted", C, 'FAIL|stop) N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $1" ;;', 'FAIL|stop) : ;;', "a failed harness turns"),
 ("M21 a lint finding passes", C, '  if [ "$rc" != 0 ]; then\n    L_RESULT=FAIL L_DETAIL="${last:-portlint printed nothing}"', '  if false; then\n    L_RESULT=FAIL L_DETAIL="${last:-portlint printed nothing}"', "a lint finding fails"),
 ("M22 a shellcheck error passes", C, 'L_RESULT=FAIL L_DETAIL="shellcheck found errors, see lint-shellcheck.out"', ':', "a shellcheck error fails"),
 ("M23 the Mac run stays on the list after it passed", C, 'until-mac-full) [ "$MAC_FULL" = 1 ] && continue ;;', 'until-mac-full) : ;;', "the list for a person drops"),
 ("M24 --skip is ignored", C, '''  case " $OPT_SKIP " in *" $1 "*) printf 'left out with --skip'; return ;; esac''', ':', "only and --skip pick"),
 ("M25 the quick check runs the full-only layers", C, '''if [ "$MODE" = quick ] && [ "$2" != yes ]; then printf 'in the full check only'; fi''', ':', "check quick: the lint"),
 ("M26 the evidence of a failed bottle run is not pulled", C, 'bash "$BOTTLE" pull "$BNAME" "$inlogs" "$LOGS/$id-evidence" > /dev/null 2>&1 < /dev/null || true', ':', "a failed harness turns"),
 ("M27 the tree is not copied into the bottle", C, 'if ! run_logged "$LOGS/bottle-push.out" bash "$BOTTLE" push "$BNAME" "$REPO" cli; then', 'if false; then', "check quick: the lint"),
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
 ("H03 --no-docker still asks the daemon", H, 'if [ "$OPT_NO_DOCKER" = 0 ] && command -v docker >/dev/null 2>&1; then\n  engine=', 'if command -v docker >/dev/null 2>&1; then\n  engine=', "asks the daemon nothing"),
 ("H04 a value is guessed when no key is there", H, '  else vmm="unknown"', '  else vmm="Apple Virtualization framework"', "names neither kind"),
 ("H05 the home path is printed whole", H, '''    "$FACTS_HOME"|"$FACTS_HOME"/*) printf '~%s' "${1#"$FACTS_HOME"}" ;;''', '''    "$FACTS_HOME"|"$FACTS_HOME"/*) printf '%s' "$1" ;;''', "written with a tilde"),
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
 ("D05 stop never sends the quit event", D, 'bounded 30 osascript -e "tell application id \\"$APP_ID\\" to quit" || rc=$?', 'rc=1', "stop sends the quit Apple event"),
 ("D06 no fallback when the quit event fails", D, '    if [ -n "$why" ]; then\n      how="docker desktop stop ($why)"', '    if false; then\n      how="docker desktop stop ($why)"', "falls back to docker desktop stop"),
 ("D07 stop says stopped while the engine answers", D, 'wait_down "$DOWN_WAIT" || die "the engine still answers after', 'wait_down "$DOWN_WAIT" || : "the engine still answers after', "falls back to docker desktop stop"),
 ("D08 crash signals nothing", D, '    kill -KILL $pids 2>/dev/null\n    wait_down "$CRASH_WAIT"', '    : $pids\n    wait_down "$CRASH_WAIT"', "crash kills the process that holds the VM"),
 ("D09 crash stops Docker Desktop whole", D, '    kill -KILL $pids 2>/dev/null\n    wait_down "$CRASH_WAIT"', '    docker desktop stop >/dev/null 2>&1\n    wait_down "$CRASH_WAIT"', "crash kills the process that holds the VM"),
 ("D10 crash knows one VM manager only", D, 'VM_NAMES="com.docker.virtualization com.docker.krun com.docker.hyperkit qemu-system"', 'VM_NAMES="com.docker.virtualization"', "under the name of each VM manager"),
 ("D11 crash with no VM process ends with 0", D, '[ -n "$pids" ] || die "found no process that holds the VM', '[ -n "$pids" ] || exit 0; : "found no process that holds the VM', "under the name of each VM manager"),
 ("D12 start asks for a restart when the application does not run", D, '    if app_running; then\n      if wait_up "$HEAL_WAIT"; then', '    if true; then\n      if wait_up "$HEAL_WAIT"; then', "start opens the application"),
 ("D13 start opens the application though it runs", D, '    if app_running; then\n      if wait_up "$HEAL_WAIT"; then', '    if false; then\n      if wait_up "$HEAL_WAIT"; then', "start after a crash waits"),
 ("D14 start never waits for Docker Desktop itself", D, '      if wait_up "$HEAL_WAIT"; then', '      if false; then', "start after a crash waits"),
 ("D15 start says started though nothing answers", D, 'wait_up "$START_WAIT" || die "the engine did not answer', 'wait_up "$START_WAIT" || : "the engine did not answer', "start after a crash waits"),
 ("D16 freeze ends with 0", D, 'die "freeze is not modelled', 'echo "freeze is not modelled', "freeze fails and says"),
 ("H08 --help prints the code too", H, "awk 'NR >= 2 { print } NR > 2 && /^# ──/ { exit }' \"$0\"", "awk 'NR >= 2 { print }' \"$0\"", "help prints the header whole"),
 ("H09 the guessed keys are not flagged", H, '  if [ "$vmm" != unknown ]; then\n    say "  ! the VM manager', '  if false; then\n    say "  ! the VM manager', "a settings-store.json with the keys"),
 ("H10 the guess is flagged when nothing was read", H, '  if [ "$vmm" != unknown ]; then\n    say "  ! the VM manager', '  if true; then\n    say "  ! the VM manager', "names neither kind"),
 ("H07 VirtioFS is named without a VM that can do it", H, 'if [ "$vfs" = true ] && { [ "$vf" = true ] || [ "$krun" = true ]; }; then share="VirtioFS"', 'if [ "$vfs" = true ]; then share="VirtioFS"', "host-facts"),
]


def main(argv):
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
    caught = missed = 0
    try:
        shutil.copytree(os.path.join(REPO, "test"), os.path.join(work, "test"), symlinks=True,
                        ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy2(os.path.join(REPO, "test.sh"), os.path.join(work, "test.sh"))
        bats = os.path.join(work, "test/bats/bin/bats")
        for name, rel, old, new, flt in BREAKS:
            if only and not any(name.startswith(o) for o in only):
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
    if caught + missed == 0:
        sys.stdout.write("FAIL: no break has a name that starts with %s\n" % " or ".join(only))
        return 1
    if missed:
        sys.stdout.write("FAIL: %d of %d breaks were not caught\n" % (missed, caught + missed))
        return 1
    sys.stdout.write("PASS: %d breaks, each caught by its test\n" % caught)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
