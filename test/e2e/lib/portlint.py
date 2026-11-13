#!/usr/bin/env python3
"""portlint.py: does a test script still run on a Mac?

  portlint.py [--no-syntax] [--list] [<file>...]
  portlint.py --self-test

With no file it checks every script a Mac run of the egress tests executes:
test/e2e/*.sh, test/e2e/lib/*, test/pty/*, test/unit/egress_pty.bats,
test/unit/pty_screens.bats where the tree has it, test/unit/e2e_*.bats and
the helpers those load (test/setup.bash, the docker stub,
test/lib/testlock.sh, test.sh).

A Mac has bash 3.2, BSD sed, stat, date, mktemp and readlink, a wc that pads
its count, no timeout, no /proc and python 3.9. Linux has none of those
limits, so a script written and run on Linux alone picks up GNU habits that
nobody sees until the first Mac run. This file is the tripwire. It checks:

  1. Each shell script parses under every bash it can find: the one first in
     PATH, /bin/bash (3.2 on a Mac) and a bash 3.2 built under
     ~/.local/opt/bash-3.2 when there is one.
  2. No line that runs on the HOST uses a tool, a flag or a bash feature a
     Mac does not have. The list is RULES below.
  3. No sed script or awk program a host line runs uses a GNU-only form, also
     when the program runs over several lines.
  4. The host-side Python parses as Python 3.9.

What runs INSIDE a box or a bottle is Linux and may use anything. A line is
taken as in-box when it starts with one of the words in INBOX (xr, xu,
docker exec and their like) and so is every line of a quoted string that
such a line opens. A here document is text and is not read.

A line that must keep a flagged form says why at its end:

    stat -c %u "$f"   # portable: runs only on the Linux leg

A whole script that only ever runs on Linux (inside a bottle, on the Linux
CI runner) says so in a comment among its first 40 lines:

    # portlint: linux-only, it runs inside the bottle

Such a file is not checked. The last line of the output counts them and
--list names them, so the mark cannot hide a script a Mac runs.

--self-test runs every rule against a line it must find and against lines
it must leave alone (BAD and GOOD below). A rule that finds nothing is no
tripwire, so the suite runs this beside the check of the tree.

Prints one line for each finding, `file:line: [rule] the line`, then the
portable form. Exit 0 when there is none, 1 when there is one, 2 on a usage
error. With none the last line says "no finding by the rules" and no more
than that: the rules are a list of forms somebody thought of, so a clean
run is not a verdict that a Mac runs the script.

It cannot see what only running shows. bash 3.2 refuses some expansions when
it reaches them and not when it parses them (rule nested-default-in-subst is
one such, found by running). An empty array under set -u is another and no
rule here can know that an array is empty. So this never replaces a run
under bash 3.2 or a run on a Mac.

Python 3.9 standard library only.
"""
import ast
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))

DEFAULT_GLOBS = [
    ("test/e2e", (".sh",)),
    ("test/e2e/lib", (".py", ".sh", ".bash")),
    ("test/pty", (".sh", ".bash", ".py")),
]
DEFAULT_FILES = [
    "test/unit/egress_pty.bats",
    "test/unit/pty_screens.bats",
    "test/setup.bash",
    "test/fixtures/mock_bin/docker",
    "test/lib/testlock.sh",
    "test.sh",
]
DEFAULT_PREFIXES = [("test/unit", "e2e_", ".bats")]

# At the head of a line, so the example in the text above does not mark this file.
LINUX_ONLY = re.compile(r"^#[^!].*\bportlint:\s*linux-only\b")
ALLOW = re.compile(r"#\s*portable:\s*\S")

# A line that starts with one of these runs its quoted text inside a box or
# a bottle.
INBOX = re.compile(
    r"^\s*(?:(?:if|then|else|elif|while|until|do|!)\s+)*"
    r"(?:[A-Za-z_][A-Za-z0-9_]*=\"?\$\(\s*)?"
    r"(?:x\s+\"[^\"]*\"\s+)?"
    r"(?:xr|xu|xu_retry|xp|box_root_sh|box_user_sh|probe_in|rows_of|in_bottle|"
    r"docker\s+exec|docker\s+run|\S*bottle\S*\s+(?:exec|root))\b")

# Where a command may start: the head of a line, after a pipe, a list
# operator, an opening parenthesis or a keyword, after the x and bounded
# helpers of egress-real.sh, with any VAR=value words in front. Without it
# `docker ps` would read as ps and `docker volume ls` as ls. A value holds no
# parenthesis, so the `v="$(docker` of `v="$(docker ps)"` is not one.
CMD = (r"(?:^\s*|[|;&(]\s*|\b(?:then|do|else|elif|if|while|until|exec|command|time|run)\s+|!\s+"
       r"|\bx\s+\"[^\"]*\"\s+|\bbounded\s+\S+\s+)(?:[A-Za-z_][A-Za-z0-9_]*=[^\s(]*\s+)*")
# The words of one command: up to the next pipe, list operator, comment or
# closing parenthesis.
ARGS = r"[^|;&#)]*"
SHORT = r"(?:-[A-Za-z0-9]*\s+)*"

# (rule, pattern on a host line, what to write instead)
# TOOL_RULES read the command view of a line: the text of a double-quoted
# string is blanked there unless it sits in a $( ), so a message that names
# a tool is not taken for a call of it.
TOOL_RULES = [
    # ── tools and flags a Mac does not have ──
    ("sed-in-place", CMD + r"sed\s+" + SHORT + r"-i(?=\s|$)", "GNU sed -i takes no argument and BSD sed -i needs one. Write -i.bak, or write to a new file and move it"),
    ("sed-r", CMD + r"sed\s+" + SHORT + r"-r\b", "sed -E"),
    ("gnu-long-flag", CMD + r"(?:sed|stat|date|readlink|mktemp|cp|mv|ln|ls|du|df|wc|head|tail|sort|cut|touch|xargs|find|ps|tr|diff|cmp|chmod|chown|mkdir|rm|uniq|tee|cat|sleep|kill|pkill|pgrep)\s+(?:" + ARGS + r"\s)?--[a-z][a-z-]+",
     "BSD tools take no GNU long flags. Use the short POSIX form"),
    ("stat-c", CMD + r"stat\s+" + SHORT + r"-c\b", "stat -f on a Mac. Branch on the tool, or read the fact another way (ls -ln, find -perm)"),
    ("date-d", CMD + r"date\s+(?:-u\s+)?-d\b", "BSD date has no -d. Ask python3, or branch on the tool"),
    ("date-r", CMD + r"date\s+(?:-u\s+)?-r\b", "date -r takes a file on GNU and seconds on BSD. Ask python3, or branch on the tool"),
    ("date-nanos", CMD + r"date\s" + ARGS + r"%N", "BSD date has no %N. Use whole seconds or python3"),
    ("date-iso", CMD + r"date\s+(?:-u\s+)?-I", "date +%Y-%m-%dT%H:%M:%S"),
    ("readlink-f", CMD + r"readlink\s+-[A-Za-z]*[fem]", 'cd "$(dirname "$p")" && pwd -P'),
    ("realpath", CMD + r"realpath\b", 'not on a stock Mac before 13. cd "$d" && pwd -P'),
    ("mktemp-p", CMD + r"mktemp\s+" + SHORT + r"-p\b", 'mktemp -d "${TMPDIR:-/tmp}/name.XXXXXX"'),
    ("mktemp-t", CMD + r"mktemp\s+" + SHORT + r"-t\b", 'mktemp -t means a prefix on BSD and a template on GNU. Give the whole path: "${TMPDIR:-/tmp}/name.XXXXXX"'),
    ("timeout", CMD + r"g?timeout\s+-?[0-9a-z]", "macOS has no timeout. Use the bounded helper of egress-real.sh"),
    ("head-negative", CMD + r"head\s+(?:-[A-Za-z]\s+)*-[nc]\s*-[0-9]", "BSD head takes no negative count. Use sed '$d' or awk"),
    ("sleep-infinity", CMD + r"sleep\s+inf(?:inity)?\b", "BSD sleep takes a number only. Sleep a long number of seconds, or wait on a process"),
    ("pgrep-a", CMD + r"pgrep\s+" + SHORT + r"-[A-Za-z]*a", "pgrep -a prints the command line on Linux and means include ancestors on a Mac. Use pgrep -l -f, or ps"),
    ("base64-w", CMD + r"base64\s+" + SHORT + r"-w", "BSD base64 has no -w. Pipe through tr -d '\\n'"),
    ("find-gnu", CMD + r"find\s" + ARGS + r"-(?:printf|regextype|executable|readable|writable)\b", "BSD find has no -printf, -regextype or -executable. Use -exec, -E or -perm"),
    ("gnu-only-tool", CMD + r"(?:tac|nproc|setsid|flock|stdbuf|shuf|numfmt|truncate|fallocate|pidof|free|getent|systemctl|journalctl|lsb_release|apt-get|dpkg|unshare|nsenter|iptables|ss)\b(?!=)", "not on a stock Mac"),
    # ip only with one of its objects behind it: a variable of that name in
    # an arithmetic expression is no call of the tool.
    ("gnu-only-tool", CMD + r"ip\s+(?:-[A-Za-z0-9]+\s+)*(?:addr|address|link|route|neigh|netns|rule|a|r|l)\b", "no ip on a Mac. Use ifconfig or route, or do it inside the box"),
    ("ps-gnu", CMD + r"ps\s" + ARGS + r"(?:--[a-z]|\betimes\b|-o\s*\S*\bcmd\b)", "BSD ps has no long flags, no etimes and no cmd column (it is command)"),
    ("grep-P", CMD + r"grep\s+" + SHORT + r"-[A-Za-z]*P", "BSD grep has no -P. Use grep -E or awk"),
    ("xargs-d", CMD + r"xargs\s+" + SHORT + r"-d\b", "BSD xargs has no -d. Use tr and xargs -0"),
    ("ln-relative", CMD + r"ln\s+" + SHORT + r"-[A-Za-z]*[rT]", "BSD ln has no -r and no -T"),
    ("cp-target", CMD + r"(?:cp|mv)\s+" + SHORT + r"-[A-Za-z]*[tT]\b", "BSD cp and mv have no -t and no -T. Put the directory last"),
    ("install-D", CMD + r"install\s+" + SHORT + r"-[A-Za-z]*D", "BSD install has no -D. mkdir -p first"),
    ("touch-d", CMD + r"touch\s+" + SHORT + r"-d\b", "touch -d reads different forms on BSD and GNU. Use -t [[CC]YY]MMDDhhmm"),
    ("read-new", CMD + r"read\s" + ARGS + r"(?:-t\s*[0-9]*\.[0-9]|-[A-Za-z]*N\b|-[A-Za-z]*i\b)", "bash 3.2 read takes whole seconds only and has no -N or -i"),
    ("du-bytes", CMD + r"du\s+" + SHORT + r"-[A-Za-z]*b\b", "BSD du has no -b. Use wc -c or stat"),
]
# BASH_RULES read the line with only its single-quoted text blanked.
BASH_RULES = [
    ("wc-compare", r"\$\([^)]*\bwc\s+-[lcwm][^)]*\)\"?\s+(?:!?=|==)\s", "BSD wc pads its count. Compare with -eq, or pipe through tr -d ' '"),
    # ── paths a Mac does not have ──
    ("proc-path", r"(?<![A-Za-z0-9_$\"'])/proc/(?:self|\$|[0-9]|[a-z])", "no /proc on a Mac. Ask ps, or do it inside the box"),
    ("linux-path", r"(?<![A-Za-z0-9_$\"'.])(?:/sys/(?:class|fs|bus|kernel|devices)/|/dev/shm\b|/etc/os-release\b)", "not on a Mac. Do it inside the box, or branch on uname"),
    # ── bash newer than 3.2 ──
    ("assoc-array", r"\b(?:declare|local|typeset)\s+-[A-Za-z]*A\b", "bash 3.2 has no associative arrays"),
    ("declare-new", r"\b(?:declare|local|typeset)\s+-[A-Za-z]*[glu]\b", "bash 3.2 has no declare -g, -l or -u"),
    ("mapfile", r"(?:^|[|;&]\s*)(?:mapfile|readarray)\b", "bash 3.2 has no mapfile. while IFS= read -r"),
    ("pipe-stderr", r"\|&", "bash 3.2 has no |&. Write 2>&1 |"),
    ("append-both", r"&>>", "bash 3.2 has no &>>. Write >> file 2>&1"),
    ("case-mod", r"\$\{[A-Za-z_][A-Za-z0-9_]*(?:\[[^]]*\])?(?:,,|\^\^|,|\^)\}", "bash 3.2 has no ${v,,} or ${v^^}. Use tr"),
    ("param-transform", r"\$\{[A-Za-z_][A-Za-z0-9_]*(?:\[[^]]*\])?@[A-Za-z]\}", "bash 3.2 has no ${v@Q}. Use printf %q"),
    ("nameref", r"\b(?:declare|local)\s+-[A-Za-z]*n\b", "bash 3.2 has no namerefs"),
    ("wait-n", r"\bwait\s+-n\b", "bash 3.2 has no wait -n"),
    ("coproc", r"(?:^|[|;&]\s*)coproc\b", "bash 3.2 has no coproc"),
    ("test-v", r"\[\[?\s+-v\s", "bash 3.2 has no -v test. Use ${v+x}"),
    ("printf-v-index", r"\bprintf\s+-v\s+[A-Za-z_][A-Za-z0-9_]*\[", "bash 3.2 printf -v takes no array element. Use a plain variable first"),
    ("new-bash-var", r"\$\{?(?:EPOCHSECONDS|EPOCHREALTIME|BASHPID|SRANDOM|BASH_ARGV0)\b", "not in bash 3.2"),
    ("negative-index", r"\$\{[A-Za-z_][A-Za-z0-9_]*\[-[0-9]+\]\}", "bash 3.2 has no negative array index"),
    ("negative-length", r"\$\{[A-Za-z_][A-Za-z0-9_]*:(?![-+=?])[^:}]+:\s*-[0-9]+\}", "bash 3.2 has no negative substring length"),
    ("case-fallthrough", r";;&|;&\s*$", "bash 3.2 has no ;& or ;;&"),
    ("shopt-new", r"\bshopt\s+-s\s+[a-z ]*\b(?:globstar|lastpipe|inherit_errexit)\b", "not in bash 3.2"),
    ("brace-step", r"\{-?[0-9]+\.\.-?[0-9]+\.\.-?[0-9]+\}|\{0[0-9]+\.\.[0-9]+\}", "bash 3.2 brace ranges take no step and no leading zero. Use a while loop"),
    ("fd-alloc", r"\bexec\s+\{[A-Za-z_][A-Za-z0-9_]*\}[<>]", "bash 3.2 cannot allocate a descriptor by name. Pick a number"),
    ("nested-default-in-subst", r"\$\{[A-Za-z_][A-Za-z0-9_]*/[/#%]?\$\{[^}]*:[-=+?][^}]*/",
     "bash 3.2 cannot parse a default with a slash inside ${v/pattern/..}. Put the default in a variable first"),
]

# RAW_RULES read the line as it is written: what they look for sits inside
# single quotes.
RAW_RULES = [
    ("printf-time", r"\bprintf\s+(?:-v\s+\S+\s+)?['\"]?[^'\"]*%\([^)]*\)T", "bash 3.2 printf has no %(...)T. Use date"),
    ("unicode-escape", r"\$'[^']*\\[uU][0-9A-Fa-f]{4}|\bprintf\s+(?:-v\s+\S+\s+)?['\"][^'\"]*\\[uU][0-9A-Fa-f]{4}", "bash 3.2 does not read \\u escapes. Write the character itself, or its octal bytes"),
]

# A tool no stock Mac has is fine behind a guard. A file that asks
# `command -v <tool>` somewhere may run it.
GUARDED_TOOLS = ("sha256sum", "md5sum", "gdate", "gsed", "gstat", "greadlink", "inotifywait", "fswatch", "jq", "socat", "shellcheck", "tmux")
GUARDED_FIX = "not on a stock Mac. Ask `command -v` first and fall back (shasum -a 256, md5)"

# GNU habits inside the program handed to a host sed, grep or awk.
REGEX_TOOL = re.compile(CMD + r"(sed|grep|awk)\b")
REGEX_RULES = [
    ("regex-class-escape", r"(?<!\\)\\[sSwWd]", "write [[:space:]], [[:alnum:]_] or [0-9]"),
    ("regex-word-edge", r"(?<!\\)\\[b<>yB]", "BSD sed and awk have no word edge escapes. Spell the edge out"),
    ("bre-gnu-repeat", r"(?<!\\)\\[+?|]", "\\+ \\? and \\| are GNU. Use -E with + ? |, or \\{1,\\}"),
]
SED_ONLY_RULES = [
    ("sed-escape-in-text", r"\\[tn]", "BSD sed does not read \\t or \\n. Use a literal, or printf into a variable"),
    # The brace of a block follows an address or another command. One that
    # follows anything else is a character of a pattern, as in /^f() {$/.
    ("sed-brace", r"(?:^|[/;!0-9}])\s*\{(?![0-9]+(?:,[0-9]*)?\})[^{}]*[^;{}\s]\s*\}", "BSD sed wants a semicolon before the closing brace: {p;q;}"),
    ("sed-one-line-text", r"(?:^|[;/$0-9]\s*)[aic]\s+[^\\\s]", "BSD sed wants a\\ and the text on the next line"),
    ("sed-gnu-flag", r"/[gp0-9]*[IMe][gp0-9]*(?:$|;|\s)", "the I, M and e flags of s are GNU. Spell the cases out"),
]
AWK_ONLY_RULES = [
    ("awk-gnu", r"\b(?:gensub|strtonum|asorti?|systime|strftime|mktime|PROCINFO|IGNORECASE|FPAT|BEGINFILE|ENDFILE|lshift|rshift)\b|\bmatch\([^;{}]*,[^;{}]*,\s*[A-Za-z_][A-Za-z0-9_]*\s*\)",
     "gawk only. A Mac has the one true awk"),
]


def default_files():
    out = []
    for rel, exts in DEFAULT_GLOBS:
        d = os.path.join(REPO, rel)
        if not os.path.isdir(d):
            continue
        for n in sorted(os.listdir(d)):
            if n.endswith(exts) and os.path.isfile(os.path.join(d, n)):
                out.append(os.path.join(rel, n))
    for rel, pre, ext in DEFAULT_PREFIXES:
        d = os.path.join(REPO, rel)
        if os.path.isdir(d):
            for n in sorted(os.listdir(d)):
                if n.startswith(pre) and n.endswith(ext):
                    out.append(os.path.join(rel, n))
    for rel in DEFAULT_FILES:
        if os.path.isfile(os.path.join(REPO, rel)):
            out.append(rel)
    seen = []
    for f in out:
        if f not in seen:
            seen.append(f)
    return seen


def bashes():
    found = []
    for cand in ("bash", "/bin/bash", os.path.expanduser("~/.local/opt/bash-3.2/bin/bash")):
        try:
            v = subprocess.run([cand, "-c", "printf %s \"$BASH_VERSION\""], stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, universal_newlines=True, timeout=10).stdout
        except (OSError, subprocess.SubprocessError):
            continue
        if v and all(v != w for _, w in found):
            found.append((cand, v))
    return found


def odd_quotes(line, q):
    """True when the line leaves a string of quote q open or closes one."""
    n = 0
    i = 0
    other = '"' if q == "'" else "'"
    inside_other = False
    while i < len(line):
        c = line[i]
        if c == "\\" and not (q == "'" and n % 2 == 1):
            i += 2
            continue
        if c == other and n % 2 == 0:
            inside_other = not inside_other
        elif c == q and not inside_other:
            n += 1
        i += 1
    return n % 2 == 1


OPENS_PROGRAM = re.compile(CMD + r"(sed|awk)\b[^|;]*'[^']*$")


def host_lines(text):
    """Yields (number, line, kind) for what runs on the host. kind is code
    for a line of shell, sed or awk for a line inside a program that a host
    sed or awk was handed over several lines."""
    open_q = None
    body = None
    heredoc = None
    for num, line in enumerate(text.split("\n"), 1):
        if heredoc is not None:
            if line.strip() == heredoc:
                heredoc = None
            continue
        if open_q is not None:
            closes = odd_quotes(line, open_q)
            if body is not None:
                yield num, line, body
            if closes:
                open_q = None
                body = None
            continue
        if line.lstrip().startswith("#"):
            continue
        m = None
        if "<<<" not in line:
            m = re.search(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", line)
        inbox = bool(INBOX.search(line))
        if not inbox:
            yield num, line, "code"
        left = scan_quotes(line)[1]
        if left is not None:
            open_q = left
            if left == "'" and not inbox:
                opened = OPENS_PROGRAM.search(strip_strings(line, keep_last_open=True))
                body = opened.group(1) if opened else None
        if m and open_q is None:
            # A here document is text: a usage message, a case table, the
            # body of a stub.
            heredoc = m.group(1)


def scan_quotes(line):
    """Walks the line as a shell reads its quotes. Returns the line with what
    is inside single quotes blanked, the quote left open at its end (a single
    quote, a double quote or None) and whether a double quote is open
    anywhere. A single quote opens a string at the top level and inside a
    $( ), also when that $( ) sits in a double-quoted string: in
    x="$(awk '{ print $1 }' f)" the program is in single quotes. Inside a
    double-quoted string itself a single quote is a plain character."""
    out = []
    stack = []      # d: in a double-quoted string, p: in a $( ) or a ( )
    in_s = False
    i = 0
    n = len(line)
    while i < n:
        c = line[i]
        top = stack[-1] if stack else ""
        if in_s:
            if c == "'":
                in_s = False
                out.append(c)
            else:
                out.append(" ")
        elif c == "\\" and i + 1 < n:
            out.append(line[i:i + 2])
            i += 1
        elif top == "d":
            if c == '"':
                stack.pop()
            elif c == "$" and line[i + 1:i + 2] == "(":
                stack.append("p")
                out.append("$(")
                i += 2
                continue
            out.append(c)
        else:
            if c == "'":
                in_s = True
            elif c == '"':
                stack.append("d")
            elif c == "(":
                stack.append("p")
            elif c == ")" and top == "p":
                stack.pop()
            out.append(c)
        i += 1
    in_d = "d" in stack
    left = "'" if in_s else ('"' if in_d else None)
    return "".join(out), left, in_d


def strip_strings(line, keep_last_open=False):
    """The line with what is inside single quotes blanked, as long as the
    line itself: an awk program or a sed script is data to the rules for
    commands."""
    s, _left, in_d = scan_quotes(line)
    if keep_last_open:
        return s.rstrip()
    # A comment at the end of a line of code, blanked and not cut.
    m = re.search(r"\s#\s.*$", s)
    if m and not in_d:
        s = s[:m.start()] + " " * (len(s) - m.start())
    return s


def command_view(bare):
    """bare with the text of every double-quoted string blanked, but for what
    a $( ) inside it runs. As long as bare."""
    out = list(bare)
    stack = []
    i = 0
    n = len(bare)
    while i < n:
        c = bare[i]
        top = stack[-1] if stack else ""
        if c == "\\" and i + 1 < n:
            if top == "d":
                out[i] = out[i + 1] = " "
            i += 2
            continue
        if top == "d":
            if c == '"':
                stack.pop()
            elif c == "$" and bare[i + 1:i + 2] == "(":
                stack.append("p")
                i += 2
                continue
            else:
                out[i] = " "
        elif c == '"':
            stack.append("d")
        elif c == "(":
            stack.append("p")
        elif c == ")" and top == "p":
            stack.pop()
        i += 1
    return "".join(out)


def program_rules(tool, flags):
    rules = list(REGEX_RULES)
    if tool == "sed":
        rules += SED_ONLY_RULES
    if tool == "awk":
        rules += AWK_ONLY_RULES
    if tool == "awk" or re.search(r"\s-[A-Za-z]*E", flags):
        rules = [r for r in rules if r[0] != "bre-gnu-repeat"]
    return rules


# A GNU form with its BSD twin after || on the same line is a deliberate
# two-way branch: one of the two runs on every host. Nothing else is taken
# for one. A branch over several lines still wants the "# portable:" mark.
TWO_WAY = {
    "stat-c": r"\|\|\s*stat\s+" + SHORT + r"-f\b",
    "date-d": r"\|\|\s*date\s+(?:-u\s+)?-[rjv]\b",
    # The twin itself: date -r means seconds only where date -d failed first.
    "date-r": r"\bdate\s+(?:-u\s+)?-d\b[^|]*\|\|\s*date\s+(?:-u\s+)?-r\b",
}


def check_shell(rel, text, findings):
    guarded = set(t for t in GUARDED_TOOLS if re.search(r"command\s+-v\s+" + re.escape(t) + r"\b", text))
    body_flags = ""
    for num, line, kind in host_lines(text):
        if ALLOW.search(line):
            continue
        if kind != "code":
            for rule, pat, fix in program_rules(kind, body_flags):
                if re.search(pat, line):
                    findings.append((rel, num, rule, line.strip(), fix))
            continue
        bare = strip_strings(line)
        view = command_view(bare)
        for rule, pat, fix in TOOL_RULES:
            if re.search(pat, view):
                if rule in TWO_WAY and re.search(TWO_WAY[rule], view):
                    continue
                findings.append((rel, num, rule, line.strip(), fix))
        for rule, pat, fix in BASH_RULES:
            if re.search(pat, bare):
                findings.append((rel, num, rule, line.strip(), fix))
        for rule, pat, fix in RAW_RULES:
            if re.search(pat, line):
                findings.append((rel, num, rule, line.strip(), fix))
        for t in GUARDED_TOOLS:
            if t not in guarded and re.search(CMD + re.escape(t) + r"\b(?!=)", view):
                findings.append((rel, num, "unguarded-tool", line.strip(), GUARDED_FIX))
        for tool in REGEX_TOOL.finditer(view):
            # What the tool was handed: up to the next pipe, semicolon or
            # closing parenthesis. bare and line are as long as each other,
            # so a place in one is the same place in the other.
            end = len(view)
            for stop in ("|", ")", ";"):
                at = view.find(stop, tool.end())
                if at != -1:
                    end = min(end, at)
            piece = line[tool.start(1):end]
            flags = view[tool.end():end]
            body_flags = flags
            quoted = " ".join(re.findall(r"'([^']*)'", piece) + re.findall(r'"([^"]*)"', piece))
            for rule, pat, fix in program_rules(tool.group(1), flags):
                if re.search(pat, quoted):
                    findings.append((rel, num, rule, line.strip(), fix))


def check_syntax(rel, path, shells, findings):
    for cand, version in shells:
        try:
            r = subprocess.run([cand, "-n", path], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               universal_newlines=True, timeout=60)
        except (OSError, subprocess.SubprocessError) as e:
            findings.append((rel, 0, "syntax", "bash %s could not be run: %s" % (version, e), "fix the shell"))
            continue
        if r.returncode != 0:
            first = (r.stderr.strip().split("\n") or [""])[0]
            findings.append((rel, 0, "syntax", "does not parse under bash %s: %s" % (version, first),
                             "rewrite the construct for bash 3.2"))


def check_python(rel, text, findings):
    try:
        ast.parse(text, filename=rel, feature_version=(3, 9))
    except SyntaxError as e:
        findings.append((rel, e.lineno or 0, "python-3.9", "does not parse as Python 3.9: %s" % e.msg,
                         "the Mac's /usr/bin/python3 is 3.9"))
    lines = text.split("\n")
    for num, line in enumerate(lines, 1):
        if "portable:" in line or line.lstrip().startswith("#"):
            continue
        if re.search(r"\btermios\.tc[gs]etwinsize\b|\bos\.login_tty\b|\bzip\([^)]*strict\s*=|\bfrom\s+typing\s+import\s+[^#]*\b(?:ParamSpec|TypeAlias|Self)\b"
                     r"|\bimport\s+tomllib\b|\b(?:int|str)\.bit_count\b|\basyncio\.TaskGroup\b|\bitertools\.pairwise\b", line):
            findings.append((rel, num, "python-3.9", line.strip(), "added after Python 3.9"))
        guarded = any(re.match(r"\s*try:\s*$", l) for l in lines[max(0, num - 4):num - 1])
        if not guarded and re.search(r"(?<![\"'A-Za-z0-9_])open\(\s*[\"']/proc/", line):
            findings.append((rel, num, "proc-path", line.strip(), "no /proc on a Mac. Read it inside a try, so a host without it gets an answer"))


# One line a Mac cannot run for every rule. Then lines it can run that look
# alike. --self-test checks that each of the first is found under its own
# rule and that none of the second is found at all. A rule without a line
# here fails the self-test, so a new rule comes with its proof.
BAD = [
    ("sed-in-place", "sed -i 's/a/b/' \"$f\""),
    ("sed-in-place", "x \"edit\" sed -E -i 's/a/b/' \"$f\""),
    ("sed-r", "out=\"$(sed -r 's/a+/b/' \"$f\")\""),
    ("gnu-long-flag", "ls --color=never \"$d\""),
    ("gnu-long-flag", "n=\"$(printf '%s' \"$x\" | wc --bytes)\""),
    ("stat-c", "owner=\"$(stat -c %u \"$f\")\""),
    ("stat-c", "gid=\"$(stat -c %g \"$s\" 2>/dev/null || echo 0)\""),
    ("date-d", "t=\"$(date -d \"$when\" +%s 2>/dev/null || echo 0)\""),
    ("date-d", "date -u -d @0 +%s"),
    ("date-r", "date -r \"$f\" +%s"),
    ("date-nanos", "t0=$(date +%s%N)"),
    ("date-iso", "date -Iseconds"),
    ("readlink-f", "here=\"$(readlink -f \"$0\")\""),
    ("realpath", "here=\"$(realpath \"$0\")\""),
    ("mktemp-p", "mktemp -d -p \"$base\""),
    ("mktemp-t", "mktemp -t cleat.XXXXXX"),
    ("timeout", "if timeout 5 docker info; then :; fi"),
    ("head-negative", "printf '%s' \"$x\" | head -n -1"),
    ("base64-w", "base64 -w 0 < \"$f\""),
    ("find-gnu", "find \"$d\" -type f -printf '%s'"),
    ("gnu-only-tool", "cores=\"$(nproc)\""),
    ("gnu-only-tool", "docker logs \"$c\" | tac"),
    ("ps-gnu", "ps -o etimes= -p \"$pid\""),
    ("ps-gnu", "ps --ppid \"$pid\""),
    ("grep-P", "grep -oP 'a\\d+' \"$f\""),
    ("xargs-d", "printf '%s' \"$x\" | xargs -d , echo"),
    ("ln-relative", "ln -sr \"$a\" \"$b\""),
    ("cp-target", "cp -t \"$d\" \"$a\" \"$b\""),
    ("install-D", "install -D -m 0755 \"$a\" \"$b\""),
    ("touch-d", "touch -d '2 hours ago' \"$f\""),
    ("read-new", "read -r -t 0.2 key"),
    ("du-bytes", "du -sb \"$d\""),
    ("wc-compare", "[ \"$(wc -l < \"$f\")\" = 3 ]"),
    ("wc-compare", "[ \"$(printf '%s' \"$x\" | wc -c)\" != 0 ]"),
    ("proc-path", "tr '\\0' ' ' < /proc/$pid/cmdline"),
    ("linux-path", "cat /sys/class/net/eth0/address"),
    ("assoc-array", "declare -A seen"),
    ("declare-new", "declare -g total=0"),
    ("mapfile", "mapfile -t rows < \"$f\""),
    ("pipe-stderr", "docker info |& head -n 1"),
    ("append-both", "docker info &>> \"$log\""),
    ("case-mod", "name=\"${name,,}\""),
    ("param-transform", "printf '%s' \"${name@Q}\""),
    ("nameref", "local -n ref=\"$1\""),
    ("wait-n", "wait -n"),
    ("coproc", "coproc cat"),
    ("test-v", "if [[ -v HOME ]]; then :; fi"),
    ("printf-time", "printf '%(%s)T' -1"),
    ("printf-v-index", "printf -v rows[3] '%s' x"),
    ("new-bash-var", "t0=$EPOCHSECONDS"),
    ("negative-index", "last=\"${rows[-1]}\""),
    ("negative-length", "mid=\"${name:1:-1}\""),
    ("case-fallthrough", "  a) echo a ;;&"),
    ("shopt-new", "shopt -s globstar"),
    ("brace-step", "for i in {0..10..2}; do :; done"),
    ("fd-alloc", "exec {fd}< \"$f\""),
    ("unicode-escape", "tick=$'\\u2713'"),
    ("nested-default-in-subst", "shown=\"${p/#${HOME:-/nonexistent}/~}\""),
    ("unguarded-tool", "sum=\"$(sha256sum < \"$f\")\""),
    ("regex-class-escape", "grep -E 'a\\s+b' \"$f\""),
    ("regex-word-edge", "sed -n 's/\\bword\\b//p' \"$f\""),
    ("bre-gnu-repeat", "grep 'a\\+b' \"$f\""),
    ("sed-escape-in-text", "sed 's/,/\\n/g' \"$f\""),
    ("sed-brace", "sed -n '/a/{p;q}' \"$f\""),
    ("sed-brace", "sed -n '/a/,/b/ { s/x/y/; p }' \"$f\""),
    ("sed-brace", "last=\"$(sed -n '/a/{p;q}' \"$f\")\""),
    ("sed-one-line-text", "sed '1i first line' \"$f\""),
    ("sed-gnu-flag", "sed 's/abc/x/I' \"$f\""),
    ("awk-gnu", "awk '{ print gensub(/a/, \"b\", 1) }' \"$f\""),
    ("awk-gnu", "awk 'match($0, /a(b)/, m) { print m[1] }' \"$f\""),
    ("head-negative", "x=\"$(tail -n +2 \"$f\" | head -c -1)\""),
    ("sleep-infinity", "sleep infinity &"),
    ("pgrep-a", "pgrep -a bash"),
    ("gnu-only-tool", "addr=\"$(ip addr)\""),
    # A program inside a command substitution inside double quotes, the
    # commonest place for one.
    ("awk-gnu", "out=\"$(awk '{ print gensub(/a/, 1, 2) }' \"$f\")\""),
    ("awk-gnu", "out=\"$(awk '{ print gensub(/a/, \"b\", \"g\") }' \"$f\")\""),
    ("bre-gnu-repeat", "out=\"$(sed 's/a\\|b/c/' \"$f\")\""),
    ("sed-escape-in-text", "out=\"$(sed 's/\"a\"/\\t/' \"$f\")\""),
    ("regex-class-escape", "n=\"$(printf '%s' \"$x\" | grep -cE 'a\\s+b')\""),
    # A program over several lines is read too.
    ("awk-gnu", "n=\"$(awk '\n  { n = strtonum($1) }\n  END { print n }' \"$f\")\""),
    ("awk-gnu", "awk '\n  { n = strtonum($1) }\n  END { print n }' \"$f\""),
    ("sed-escape-in-text", "sed '\n  s/,/\\n/g\n' \"$f\""),
]
GOOD = [
    # The GNU form with its BSD twin after || on the same line.
    "gid=\"$(stat -c %g \"$s\" 2>/dev/null || stat -f %g \"$s\" 2>/dev/null || true)\"",
    "t=\"$(date -u -d \"@$n\" +%H:%M 2>/dev/null || date -u -r \"$n\" +%H:%M 2>/dev/null)\"",
    "list=\"$(docker ps --filter label=x --format '{{.Names}}' 2>/dev/null)\" || return 2",
    "docker volume ls --format '{{.Name}}' | LC_ALL=C sort > \"$f\"",
    "docker run --rm --network none \"$img\" true",
    "say \"macOS has no timeout 5 and no sed -i, so neither is used\"",
    "sed -n 's/^FAIL  *\\([A-Za-z0-9]*\\) .*/\\1/p' \"$out\" | tr '\\n' ' '",
    "sed -n '/a/{p;q;}' \"$f\"",
    "sed -E 's/a{2,3}/b/' \"$f\"",
    "sed 's/a\\{1,\\}/b/' \"$f\"",
    "awk -F: '$1 > 3 { n++ } END { print n + 0 }' \"$f\"",
    "awk '\n  { all = all $0 }\n  END { print length(all) }' \"$f\"",
    "n=\"$(wc -l < \"$f\" | tr -d ' ')\"; [ \"$n\" = 3 ]",
    "[ \"$(wc -l < \"$f\")\" -eq 3 ]",
    "_vrc=\"${A_CODE:-${B_CODE:-0}}\"",
    "tail=\"${name: -3}\"",
    "scratch=\"$(mktemp -d \"${TMPDIR:-/tmp}/cleat-x.XXXXXX\")\"",
    "if command -v md5 >/dev/null 2>&1; then md5 -q \"$f\"; fi",
    "stat -c %u \"$f\"   # portable: runs only on the Linux leg",
    "xu \"timeout 5 curl -s https://example.com/ | head -n -1\"",
    "docker exec \"$c\" sh -c 'stat -c %u /run/x; cat /proc/1/status'",
    "x \"the gateway\" docker exec \"$c\" sed -i 's/a/b/' /tmp/x",
    "got=\"$(docker exec \"$c\" readlink -f /proc/self/exe)\"",
    "xr '\n  stat -c %u /run/x\n  nproc\n'",
    "ss=\"$1\"; free=3; local ip=\"$2\"",
    "for i in 1 2 3; do read -r -t 2 key || true; done",
    "printf '%s\\n' \"$x\" | sort -u | head -n 5",
    "kill -TERM \"$pid\" 2>/dev/null; pkill -TERM -P \"$pid\" 2>/dev/null",
    "sed -i.bak -f \"$script\" \"$target\"",
    "sed \"s/^coder:x:${OLD_GID}:/coder:x:${NEW_GID}:/\" \"$f\"",
    "printf '%s' \"$1\" | sed 's/|/\\\\|/g'",
    "sed 's/:[[:space:]]*[{][[:space:]]*[}]/:null/g' \"$f\"",
    # The same shapes inside a command substitution inside double quotes.
    "n=\"$(awk -F: '$1 > 3 { n++ } END { print n + 0 }' \"$f\")\"",
    "v=\"$(sed -n 's/^FAIL  *\\([A-Za-z0-9]*\\) .*/\\1/p' \"$out\" | head -n 1)\"",
    "n=\"$(awk '\n  { all = all $0 }\n  END { print length(all) }' \"$f\")\"",
    "say \"the box's own address: $(printf '%s' \"$ip\")\"",
    "sleep 3600 &",
    "head -c 16 \"$f\"; head -n 5 \"$f\"",
    "pgrep -f \"$name\"; pgrep -l -f \"$name\"",
    "ip=\"$1\"; local ip=\"$2\"; printf '%s' \"$ip\"",
    "if [ $(( ip >> (32 - bits) )) -eq $(( base >> (32 - bits) )) ]; then return 0; fi",
    # A brace inside the pattern of an address is no block.
    "eval \"$(sed -n '/^guard() {$/,/^}$/p' \"$script\")\"",
    "sed -n '/^guard() {$/,/^}$/p' \"$script\"",
]


def self_test():
    bad = 0
    names = [r[0] for r in TOOL_RULES + BASH_RULES + RAW_RULES + REGEX_RULES + SED_ONLY_RULES + AWK_ONLY_RULES] + ["unguarded-tool"]
    for name in names:
        if not any(rule == name for rule, _ in BAD):
            sys.stdout.write("self-test: rule %s has no line that proves it\n" % name)
            bad += 1
    for rule, text in BAD:
        found = []
        check_shell("bad", text, found)
        if rule not in [f[2] for f in found]:
            sys.stdout.write("self-test: [%s] did not find: %s\n" % (rule, text.replace("\n", " / ")))
            bad += 1
    for text in GOOD:
        found = []
        check_shell("good", text, found)
        for f in found:
            sys.stdout.write("self-test: [%s] wrongly found: %s\n" % (f[2], text.replace("\n", " / ")))
            bad += 1
    py_bad = []
    check_python("bad.py", "match x:\n    case 1:\n        pass\n", py_bad)
    check_python("bad.py", "rows = open(\"/proc/self/status\").read()\n", py_bad)
    if sorted(f[2] for f in py_bad) != ["proc-path", "python-3.9"]:
        sys.stdout.write("self-test: the Python checks found %s\n" % [f[2] for f in py_bad])
        bad += 1
    py_good = []
    check_python("good.py", "try:\n    rows = open(\"/proc/self/status\").read()\nexcept OSError:\n    rows = \"\"\n", py_good)
    if py_good:
        sys.stdout.write("self-test: a guarded /proc read was found\n")
        bad += 1
    if bad:
        sys.stdout.write("self-test: FAIL, %d problem(s)\n" % bad)
        return 1
    sys.stdout.write("self-test: ok, %d rules, %d lines found, %d lines left alone\n" % (len(names), len(BAD), len(GOOD)))
    return 0


def is_shell(path, text):
    if path.endswith((".sh", ".bash", ".bats")):
        return True
    first = text.split("\n", 1)[0]
    return first.startswith("#!") and ("bash" in first or first.rstrip().endswith("/sh"))


def main(argv):
    syntax = True
    only_list = False
    files = []
    for a in argv[1:]:
        if a == "--no-syntax":
            syntax = False
        elif a == "--list":
            only_list = True
        elif a == "--self-test":
            return self_test()
        elif a in ("-h", "--help"):
            sys.stdout.write(__doc__)
            return 0
        elif a.startswith("-"):
            sys.stderr.write("portlint: unknown argument: %s\n" % a)
            return 2
        else:
            files.append(a)
    listed = bool(files)
    if not files:
        files = default_files()
    shells = bashes() if syntax and not only_list else []
    findings = []
    checked = 0
    linux_only = []
    for rel in files:
        path = rel if os.path.isabs(rel) or listed else os.path.join(REPO, rel)
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as e:
            sys.stderr.write("portlint: cannot read %s: %s\n" % (rel, e))
            return 2
        if any(LINUX_ONLY.search(l) for l in text.split("\n")[:40]):
            linux_only.append(rel)
            if only_list:
                sys.stdout.write("linux-only  %s\n" % rel)
            continue
        if only_list:
            sys.stdout.write("checked     %s\n" % rel)
            continue
        checked += 1
        if path.endswith(".py"):
            check_python(rel, text, findings)
            continue
        if not is_shell(path, text):
            continue
        if syntax and not path.endswith(".bats"):
            check_syntax(rel, path, shells, findings)
        check_shell(rel, text, findings)
    if only_list:
        return 0
    for rel, num, rule, what, fix in findings:
        sys.stdout.write("%s:%d: [%s] %s\n    portable form: %s\n" % (rel, num, rule, what, fix))
    names = ", ".join(v for _, v in shells) or "no syntax pass"
    marked = ""
    if linux_only:
        marked = ", %d marked linux-only and not checked (%s)" % (len(linux_only), " ".join(linux_only))
    if findings:
        sys.stdout.write("portlint: %d finding(s) in %d file(s)%s (bash: %s)\n" % (len(findings), checked, marked, names))
        return 1
    sys.stdout.write("portlint: %d file(s), no finding by the rules%s (bash: %s)\n" % (checked, marked, names))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
