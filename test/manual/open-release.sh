#!/bin/bash
#
# open-release.sh: the release steps of cleat open that only a Mac, WSL2 or a real
# browser can show. The automated suite runs every other check on Linux against stand-ins
# (test/unit/open.bats, smoke.bats, open_pty.bats). This script runs nothing of cleat itself:
# it prints each numbered step with its expected result, asks pass, fail or skip and keeps
# the answers in a file, so a sitting can stop and go on another day.
#
# Q-2 comes first: it is the launch demo. If its first load through cleat open is more
# than three times slower than native, stop there and tell the lead before going on.
#
# USING IT
#   ./open-release.sh                 walk the steps not answered yet (a Mac or WSL2)
#   ./open-release.sh --list          every step with its expected result, nothing asked
#   ./open-release.sh --step ID       one step, asked again (ID as in the list: M1, W3)
#   ./open-release.sh --status        the answers so far
#   ./open-release.sh --help          this text
#
# OPEN_RELEASE_RESULTS names the file of answers (default ~/open-release-results.txt).
# Each line is: <step id> <PASS|FAIL|SKIP> <epoch seconds> <note>. Write no account name,
# address, token or machine name into a note.
#
# On a Mac run every step under /bin/bash 3.2: start cleat as `/bin/bash "$(command -v cleat)"`
# where a step names cleat, or check that `head -1 "$(command -v cleat)"` names /bin/bash.
#
# Exit codes: 0 done or quit, 2 a wrong flag.

set -u

OR_RESULTS="${OPEN_RELEASE_RESULTS:-$HOME/open-release-results.txt}"

# Each step: an id, a leg and the text. The text says what to do, then Expected: what
# a pass looks like. A step that measures says what to write into the note.
OR_IDS=()
OR_LEGS=()
OR_TEXTS=()
or_step() {
  OR_IDS+=("$1")
  OR_LEGS+=("$2")
  OR_TEXTS+=("$3")
}

or_step M1 "macOS: Docker Desktop (Apple Silicon and Intel), then OrbStack" \
"Q-2, the launch demo. In a box, a Vite app of about 300 modules: npm run dev.
In another terminal: cleat open 5173. Time the first load in the browser (devtools,
Network, the load event) and one HMR edit (save a file, time until it shows). Then run
the same app natively on the Mac and time the same two.
Note: the four numbers, through cleat open and native.
Expected: the first load through cleat open is at most three times the native one.
If it is not, mark FAIL, stop here and tell the lead."

or_step M2 "macOS: each engine" \
"The demo. In a box, cleat shell, then npm create vite@latest and npm run dev.
In another terminal of the same project: cleat open 5173.
Expected: the default browser opens http://localhost:5173, the page loads and an edit in
the box shows in place without a reload. The output's URL line reads
http://localhost:5173 and no line names 127.0.0.1."

or_step M3 "macOS: each engine" \
"Q-1. With any server in the box forwarded (python3 -m http.server 8000, then
cleat open 8000), on the Mac run 20 times:
curl -s -o /dev/null -w '%{time_starttransfer}\\n' http://localhost:8000/
Note: the median and the 95th percentile, per engine.
Expected: every request answers. The numbers are recorded, not judged."

or_step M4 "macOS: each engine" \
"Next.js. In a box: npx create-next-app@latest and npm run dev. Then cleat open 3000.
Expected: the page loads at http://localhost:3000 and an edit shows in place (HMR).
Then open http://127.0.0.1:3000 by hand. Expected: the page loads with no HMR. The dev
log in the box names a blocked cross-origin request. That is why only localhost is
supported."

or_step M5 "macOS: Terminal.app and iTerm2" \
"The terminal that typed cleat open goes away (K17). A session runs in tab A. In tab B:
cleat open 8000 against a server that streams (for example a page with a websocket, or
curl -N against an endpoint that sends a line a second, started in tab C). Close tab B
while the stream runs.
Expected: the stream in tab C goes on, the page still loads. Then in a fresh tab D run
cleat open 8000 again and press Ctrl-C at the prompt after it returned.
Expected: the same, the forward lives."

or_step M6 "macOS: each engine" \
"The last session ends. With a forward up, quit the only session of the box (exit
Claude Code, or exit the cleat shell). Then again with two sessions of the box open:
quit one of them first.
Expected: the terminal of the last session shows, after its own end lines,
Closed http://localhost:<port> → port <port> with the session. Within 3 s the port
refuses (curl http://localhost:<port> fails at once) and cleat open --close <port> says
no forward of that port is open. With two sessions the first to quit says nothing and
the forward still serves until the second quits.
Note: whether the dev server still runs in the box after the last session quit (I-7:
on a Linux engine one started with & in a cleat shell did, after exit and after a hangup)."

or_step M7 "macOS: a laptop" \
"Sleep. With a session and a forward up, close the lid for five minutes, then open it.
Expected: if the box survived, the forward still serves. If Docker restarted the box,
the forward has ended (the port refuses) and the next cleat status of the project says
once: Forward http://localhost:<port> of box \"main\" ended: the box stopped. (or:
Docker went away., or: with its last session.)
Note: which of the two it was and the line, if any."

or_step M8 "macOS: each engine" \
"docker stop of the box under a live forward, then docker start of it. Then the
tombstone: with a forward up, kill -9 the pid= of the session's cleat (ps, the cleat
shell or claude of the box), then cleat status twice.
Expected: the forward ended within 5 s (the port refuses) and it does not come back
after the start. The terminal of the session shows Closed ... with the session. or the
next cleat status, cleat open or session of the box shows one line Forward
http://localhost:<port> of box \"main\" ended: ... The second cleat status shows none.
After the kill -9: the first cleat status says ended with its last session., once."

or_step M9 "macOS: each engine" \
"The cost of an idle forward. With a forward up and no browser connected:
ps -o rss=,args= -p <pid> for the supervisor (the pid= line of the state file under
~/.config/cleat/run/<box>/forwards/<port>.fwd) and for its relay_pid, then
time docker inspect <box>.
Note: both resident sizes in MB and the time of one inspect.
Expected: recorded. Over 50 MB for the supervisor goes to the lead."

or_step M10 "macOS: each engine" \
"A program of the Mac on the wildcard address. Start
python3 -c 'import socket; s = socket.socket(); s.bind((\"0.0.0.0\", 3000)); s.listen(); input()'
then cleat open 3000 against a box that serves 3000.
Expected: the line Port 3000 is taken on this machine. Using 3001. The connect probe of
the relay passes 3000 over, which a bind alone would not on a Mac. Then the same with
socket.socket(socket.AF_INET6) bound to (\"::\", 3000). Expected the same."

or_step M11 "macOS: each engine" \
"K16: a program that comes later. cleat open 3000 first (a box that serves 3000, so the
URL line reads http://localhost:3000), then on the Mac in another terminal:
python3 -m http.server 3000 --bind 0.0.0.0
Then curl -s http://localhost:3000/ | head -3 and the same at the Mac's own network
address (ipconfig getifaddr en0) and port 3000.
Expected: the second program starts without an error (a BSD stack lets a wildcard bind
sit beside the forward's 127.0.0.1 and ::1). curl at localhost gets the box's page, the
forward wins. curl at the network address gets the Mac's directory listing. That is what
the docs say: a program that later listens on the same port with a wildcard address can
lose its localhost clients to the box. Anything else goes to the lead with what curl got."

or_step M12 "macOS: a user or a VM with no Command Line Tools and no Homebrew" \
"R-9. First run xcode-select -p. Expected: it prints an error and raises no dialog.
Then cleat open 3000 with a box and a session up.
Expected: two lines, cleat open needs python3 on this machine. and under it
Install Apple's Command Line Tools:  xcode-select --install
and no dialog opens."

or_step M13 "macOS: Safari" \
"Safari. Steps 1 to 9 of S2's What Safari must still show on the Mac (concept/30), with
cleat open in place of the spike's relay.
Note: which loopback Safari tries first for localhost and whether it keeps a cookie set
with SameSite=None and Secure over http.
Expected: the page and HMR work at http://localhost:<port>."

or_step M14 "macOS: any browser" \
"The cap (K17). A page served from the box that opens 40 websockets to its own server,
each echoing a message.
Expected: 32 echo, the other 8 fail at once, nothing hangs. Close the tab. Expected:
after 10 s no python3 -I -S -c process of the forward runs in the box (ps in cleat shell)."

or_step M15 "macOS: /bin/bash 3.2" \
"The relay on kqueue. From the cli checkout: test/bats/bin/bats test/unit/open.bats
under /bin/bash 3.2 (PATH unchanged on a Mac).
Expected: every test passes, none skips. Then
ps -o pid,stat,args of any pid the run printed: none left, no zombie."

or_step M16 "macOS: Colima" \
"Colima: step M2.
Expected: as M2."

or_step M17 "macOS: each engine" \
"The listing. In a box: python3 -m http.server 8000 --bind 127.0.0.1 & and npm run dev
(Vite on 5173). In another terminal of the project, with a session in the box:
cleat open 5173, then cleat open alone. Then echo \$?.
Expected: two blocks, Forwarded from box \"main\": with
http://localhost:5173 → port 5173, then Listening in box \"main\": with cleat open 8000.
Status 0. Then stop the session (exit the cleat shell) and cleat open again: the list,
then the dim line A forward needs a session in the box: cleat resume, or cleat shell.
Note: the time of cleat open alone (time cleat open), one inspect and one exec."

or_step M18 "macOS: Terminal.app and iTerm2, /bin/bash 3.2" \
"The question. In a box only one server: python3 -m http.server 8000 --bind 0.0.0.0.
With a session in the box: cleat open alone.
Expected: Open port 8000 of box \"main\" in your browser? [Y/n]. Enter alone opens
http://localhost:8000 in the browser as cleat open 8000 does. Then cleat open --close 8000,
cleat open again and n: the list with cleat open 8000, nothing opened. Then cleat open
again and Ctrl-C at the question: the prompt comes back at once, typed keys echo, no
forward is up (cleat open lists it again)."

or_step M19 "macOS: each engine" \
"The listing of a caged box. A box under an egress policy (cleat egress, any host) with
one server on 5173 in it: cleat open alone.
Expected: cleat open 5173 is listed and 3128 never is, though the egress relay listens
on it in the box. In a box without the cage a server on 3128 is listed."

or_step M20 "macOS: each engine, then with Docker quit" \
"cleat stop and cleat rm under a live forward. With a session and cleat open 8000 up, in
a third terminal of the project: cleat stop. Then start a session again, cleat open 8000
and cleat rm. Then the same two with Docker quit from its menu after cleat open.
Expected: each prints Closed http://localhost:<port> → port 8000 of box \"main\". as
its first line, before anything about the box. The port refuses at once after it. No
stop is refused or waits more than 15 s. With Docker quit the forward still ends.
Note: how long each took."

or_step M21 "macOS: each engine" \
"cleat stop beside a cleat open still coming up. With a session in the box, run
cleat open 8000 and, before its URL shows, cleat stop in a third terminal of the project.
Expected: cleat open prints its URL. cleat stop prints Closed http://localhost:<port> →
port 8000 of box \"main\". as its first line. No line Forward ... ended: the box stopped.
shows at the next cleat status."

or_step M22 "macOS: each engine" \
"The rows of cleat status with Docker out of its reach. With a session in box dev
(cleat shell dev) and cleat open --box dev 8000 up:
DOCKER_HOST=unix:///nonexistent.sock cleat status
(the forward keeps its own engine, so it stays up while this one status sees none).
Expected: under Boxes a row for dev that says Docker is not running or out of reach,
with the dim row http://localhost:<port> → port 8000 under it."

or_step M23 "macOS: each engine" \
"A client that half-closes. With a session in the box, a server in it that answers once
its client closed its sending side, cleat open 9000 and in a terminal of the Mac:
python3 -c 'import socket, sys; c = socket.create_connection((\"localhost\", int(sys.argv[1]))); c.sendall(b\"hello\"); c.shutdown(socket.SHUT_WR); print(c.recv(65536))' <port>
(in the box: python3 -c 'import socket; s = socket.socket(); s.bind((\"127.0.0.1\", 9000)); s.listen(); c = s.accept()[0]; d = b\"\"
while True:
    b = c.recv(65536)
    if not b: break
    d += b
c.sendall(b\"got \" + str(len(d)).encode())')
Expected: b'got 5' on the Mac. Then a page that streams (an endless SSE or a video) closed in
the browser: within 7 s no python3 of cleat open is left in the box
(cleat shell, then ps -ewwo args | grep -c 'EXIT_REF[U]SED' says 0)."

or_step W1 "WSL2: Windows 11, NAT mode" \
"The demo with the browser on Windows: step M2 in a WSL2 distro.
Expected: the Windows default browser opens http://localhost:5173, or the line Open the
link above in your browser. shows when WSL2 has no working xdg-open (cleat uses the same
opener as its browser bridge and no other)."

or_step W2 "WSL2: Windows 11, NAT mode" \
"http://localhost:<port> of a forward from Windows Edge, Chrome and Firefox.
Expected: each loads the page."

or_step W3 "WSL2: Windows 11, NAT mode" \
"A Windows program on 127.0.0.1:3000 (python on Windows:
python -c \"import socket; s = socket.socket(); s.bind(('127.0.0.1', 3000)); s.listen(); input()\"),
then cleat open 3000 in WSL2.
Note: the port cleat bound and what http://localhost:3000 reaches in the browser.
Expected: recorded. cleat cannot see a Windows program from inside WSL2, so a result where
localhost reaches the Windows program is the stated residual, not a failure."

or_step W4 "WSL2: Windows 11, NAT mode" \
"As W3 with the Windows program on [::1]:3000 (socket.AF_INET6, ('::1', 3000)).
Note and Expected: as W3."

or_step W5 "WSL2: Windows 11, NAT mode" \
"As W3 with the Windows program on [::]:3000 (socket.AF_INET6, ('::', 3000)).
Note and Expected: as W3."

or_step W6 "WSL2: Windows 11, mirrored mode, where the machine has it" \
"Mirrored mode (networkingMode=mirrored in .wslconfig, then wsl --shutdown): W1 to W5
again, one note for each.
Expected: as each of them."

or_step W7 "WSL2: Windows 11, NAT mode" \
"The listing in a WSL2 distro: step M17.
Expected: as M17."

or_step L1 "Linux desktop, rootless Docker" \
"Steps M2 and M6 on a Linux desktop with rootless Docker.
Expected: as M2 and M6."

or_usage() {
  sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'
}

or_answer_of() {
  local id="$1" line ans=""
  [ -f "$OR_RESULTS" ] || return 0
  while IFS= read -r line; do
    case "$line" in "$id "*) ans="$line" ;; esac
  done < "$OR_RESULTS"
  printf '%s' "$ans"
}

or_show() {
  local i="$1"
  printf '\n%s  [%s]\n' "${OR_IDS[$i]}" "${OR_LEGS[$i]}"
  printf '%s\n' "${OR_TEXTS[$i]}" | sed 's/^/  /'
}

or_ask() {
  local i="$1" a note now
  or_show "$i"
  while :; do
    printf '\n  p pass, f fail, s skip, q quit: '
    IFS= read -r a || return 1
    case "$a" in
      p | P) a=PASS ;;
      f | F) a=FAIL ;;
      s | S) a=SKIP ;;
      q | Q) return 1 ;;
      *) continue ;;
    esac
    break
  done
  printf '  A note (numbers, what you saw), or Enter for none: '
  IFS= read -r note || note=""
  now="$(date +%s)"
  printf '%s %s %s %s\n' "${OR_IDS[$i]}" "$a" "$now" "$note" >> "$OR_RESULTS"
  return 0
}

or_main() {
  local i want=""
  case "${1:-}" in
    --help | -h) or_usage; return 0 ;;
    --list)
      for i in "${!OR_IDS[@]}"; do or_show "$i"; done
      return 0 ;;
    --status)
      for i in "${!OR_IDS[@]}"; do
        printf '%-4s %s\n' "${OR_IDS[$i]}" "$(or_answer_of "${OR_IDS[$i]}")"
      done
      return 0 ;;
    --step)
      want="${2:-}"
      [ -n "$want" ] || { printf 'open-release.sh: --step takes an id, such as M1\n' >&2; return 2; }
      for i in "${!OR_IDS[@]}"; do
        if [ "${OR_IDS[$i]}" = "$want" ]; then
          or_ask "$i" || true
          return 0
        fi
      done
      printf 'open-release.sh: no step %s. See --list\n' "$want" >&2
      return 2 ;;
    "") ;;
    *) printf 'open-release.sh: unknown flag %s. See --help\n' "$1" >&2; return 2 ;;
  esac
  printf 'Answers go to %s\n' "$OR_RESULTS"
  for i in "${!OR_IDS[@]}"; do
    [ -z "$(or_answer_of "${OR_IDS[$i]}")" ] || continue
    or_ask "$i" || return 0
  done
  printf '\nEvery step has an answer. ./open-release.sh --status lists them.\n'
  return 0
}

or_main "$@"
