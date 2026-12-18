#!/usr/bin/env bats
# The stand-ins of test/e2e/egress-login.sh, run as programs with no engine.
# The suite runs this file on every leg, so the Mac legs prove the browser and
# curl stand-ins under bash 3.2 with BSD tools. A refactor of bin/cleat that
# moves a line a break names is seen here too. So are the two things that keep
# a run from doing harm on a developer's machine: the guard before every cleat
# command and the rule for the directory the bite script empties. What no stub
# can show (the forward on a real engine into a caged box) is the business of
# the cases.
load "../setup"

setup() {
  _common_setup
  E2E_DIR="$PROJECT_ROOT/test/e2e"
  BR="$TEST_TEMP/browser"
  AN="$TEST_TEMP/anthropic"
  mkdir -p "$BR" "$AN/profiles" "$AN/usage" "$TEST_TEMP/bin"
  cp "$E2E_DIR/lib/fake-browser.sh" "$BR/fake-browser.sh"
  cp "$E2E_DIR/lib/fake-curl.sh" "$AN/curl"
  chmod +x "$BR/fake-browser.sh" "$AN/curl"
  printf '#!/bin/sh\nexec %s "$@"\n' "$AN/curl" > "$TEST_TEMP/bin/curl"
  chmod +x "$TEST_TEMP/bin/curl"
}

# A listener that takes one request, keeps it and answers 200.
one_shot_listener() {
  python3 - "$TEST_TEMP/port" "$TEST_TEMP/request" <<'PY' &
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.bind(("127.0.0.1", 0))
s.listen(1)
with open(sys.argv[1] + ".tmp", "w") as f:
    f.write(str(s.getsockname()[1]))
import os
os.rename(sys.argv[1] + ".tmp", sys.argv[1])
s.settimeout(20)
c, _ = s.accept()
data = c.recv(8192)
with open(sys.argv[2], "wb") as f:
    f.write(data)
c.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK")
c.close()
PY
  LISTENER_PID=$!
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$TEST_TEMP/port" ] && break
    sleep 0.2
  done
}

wait_for_file() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40; do
    [ -e "$1" ] && return 0
    sleep 0.25
  done
  return 1
}

@test "sign-in cases: --list names every case and needs no engine" {
  run env PATH="/usr/bin:/bin" bash "$E2E_DIR/egress-login.sh" --list
  assert_success
  assert_line --index 0 --partial "L01  "
  assert_output --partial "L08  "
  assert_output --partial "(known gap: R02)"
  run bash -c 'bash "$1" --list | grep -c "^L[0-9][0-9]  "' _ "$E2E_DIR/egress-login.sh"
  assert_output "12"
}

@test "sign-in bites: every break still names exactly one line of the file it breaks" {
  run bash "$E2E_DIR/prove-login-bites.sh" --check
  assert_success
  assert_output --partial "each names one line of the file it breaks"
}

@test "sign-in bites: a work directory the script did not make is refused and left as it was" {
  mkdir -p "$TEST_TEMP/root-bites"
  echo keep > "$TEST_TEMP/root-bites/somebody-elses-file"
  run env CLEAT_E2E_LOGIN_ROOT="$TEST_TEMP/root" bash "$E2E_DIR/prove-login-bites.sh" --only no-such-row
  assert_failure 2
  assert_output --partial "was not made by this script"
  run cat "$TEST_TEMP/root-bites/somebody-elses-file"
  assert_output "keep"
}

# The sign-in cases and the harness they hand over to hold their root to
# letters, digits and four marks. Under a natural-language locale bash 3.2
# took a letter with an accent there. Both scripts pin the collation.
@test "sign-in cases: a root with a letter with an accent is refused under a natural-language locale" {
  local loc how
  loc="$(ui_natural_locale)"
  [ -n "$loc" ] || skip "no natural-language UTF-8 locale on this host"
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TEMP/bin/docker"
  chmod +x "$TEST_TEMP/bin/docker"
  for how in LANG LC_ALL; do
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" PATH="$TEST_TEMP/bin:$PATH" \
      CLEAT_E2E_LOGIN_ROOT="$TEST_TEMP/rooté" bash "$E2E_DIR/egress-login.sh"
    assert_failure
    assert_output --partial "CLEAT_E2E_LOGIN_ROOT may hold only letters, digits, / . _ and -"
    run env -u LANG -u LC_ALL -u LC_COLLATE "$how=$loc" PATH="$TEST_TEMP/bin:$PATH" \
      CLEAT_E2E_ROOT="$TEST_TEMP/rooté" bash "$E2E_DIR/egress-real.sh"
    assert_failure
    assert_output --partial "CLEAT_E2E_ROOT may hold only letters, digits, / . _ and -"
  done
  run ls "$TEST_TEMP"
  refute_output --partial "rooté"
}

@test "sign-in bites: a work directory that carries the mark is emptied and used again" {
  mkdir -p "$TEST_TEMP/root-bites"
  : > "$TEST_TEMP/root-bites/.cleat-e2e-login-bites"
  echo old > "$TEST_TEMP/root-bites/an-earlier-row.out"
  run env CLEAT_E2E_LOGIN_ROOT="$TEST_TEMP/root" bash "$E2E_DIR/prove-login-bites.sh" --only no-such-row
  assert_failure 1
  assert_output --partial "FAIL: 0 of 0 breaks were not caught"
  run test -e "$TEST_TEMP/root-bites/an-earlier-row.out"
  assert_failure
  run test -f "$TEST_TEMP/root-bites/.cleat-e2e-login-bites"
  assert_success
}

# A sandbox root of the case scripts carries the mark .cleat-e2e-root. One
# that happened to be named like the work directory is somebody's sandbox and
# must not be emptied.
@test "sign-in bites: a sandbox root of the case scripts named like the work directory is refused and left as it was" {
  mkdir -p "$TEST_TEMP/root-bites/home"
  : > "$TEST_TEMP/root-bites/.cleat-e2e-root"
  echo keep > "$TEST_TEMP/root-bites/home/a-login"
  run env CLEAT_E2E_LOGIN_ROOT="$TEST_TEMP/root" bash "$E2E_DIR/prove-login-bites.sh" --only no-such-row
  assert_failure 2
  assert_output --partial "was not made by this script"
  run cat "$TEST_TEMP/root-bites/home/a-login"
  assert_output "keep"
}

# The last line of the case script, made by the script's own function from
# the counts of a run. A runner of this tree reads a line that starts PASS:
# or FAIL: and nothing else (test/e2e/bottle.sh run, test/e2e/check.sh).
last_line_of() {                         # <assignments of the counts that differ from a clean run>
  (
    eval "$(sed -n '/^last_line() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    SETUP_OK=1 N_OK=9 N_FAIL=0 N_KNOWN=2 N_SKIP=0 N_HALF=0 N_NOROUTE=0 N_RUN=11 LEFT="" OPT_NEED_SOCAT=0
    eval "$1"
    last_line 104
    printf '%s\nstatus %s\n' "$LAST_LINE" "$LAST_RC"
  )
}

@test "sign-in cases: every ending of a run starts PASS: or FAIL: and says why after the colon" {
  run last_line_of ""
  assert_line --index 0 "PASS: 9 ok, 0 failed, 2 known gaps still open, 0 skipped and 0 halves skipped for want of socat. Cases run: 11, in 104s"
  assert_line --index 1 "status 0"
  run last_line_of "SETUP_OK=0 N_OK=0 N_KNOWN=0 N_RUN=0"
  assert_line --index 0 --partial "FAIL: the setup failed, no case ran. 0 ok, 0 failed"
  assert_line --index 1 "status 1"
  run last_line_of "LEFT=' cleat-e2ecage-0a1b2c3d'"
  assert_line --index 0 --partial "FAIL: objects were left behind. 9 ok, 0 failed"
  assert_line --index 1 "status 1"
  run last_line_of "N_FAIL=1 N_OK=8"
  assert_line --index 0 --partial "FAIL: 8 ok, 1 failed"
  assert_line --index 1 "status 1"
}

@test "sign-in cases: with --need-socat a run that skipped for want of socat or of a route to Anthropic ends FAIL:" {
  # Without the flag both skips are counted in the last line and the run passes.
  run last_line_of "N_SKIP=2 N_HALF=1 N_NOROUTE=1 N_OK=6"
  assert_line --index 0 --partial "PASS: 6 ok, 0 failed, 2 known gaps still open, 2 skipped and 1 halves skipped for want of socat, 1 skipped for no route to Anthropic."
  assert_line --index 1 "status 0"
  run last_line_of "OPT_NEED_SOCAT=1 N_SKIP=2 N_HALF=1 N_OK=6"
  assert_line --index 0 --partial "FAIL: --need-socat and the socat forward did not run. 6 ok, 0 failed"
  assert_line --index 1 "status 1"
  # The real sign-in of L01 skipped for no route, with socat on the host.
  run last_line_of "OPT_NEED_SOCAT=1 N_NOROUTE=1 N_OK=8"
  assert_line --index 0 --partial "FAIL: --need-socat and the real sign-in did not run for want of a route to Anthropic. 8 ok, 0 failed"
  assert_line --index 0 --partial "1 skipped for no route to Anthropic"
  assert_line --index 1 "status 1"
  # With the flag and nothing skipped the run passes.
  run last_line_of "OPT_NEED_SOCAT=1"
  assert_line --index 0 --partial "PASS: 9 ok"
  assert_line --index 1 "status 0"
}

# The real sign-in got no 4xx from the token endpoint. The case asks this
# host's own curl whether Anthropic is reachable at all. The script's own two
# functions run here against a curl that answers what the test says.
no_refusal() {                           # <the real curl, or nothing> <checks that failed before>
  (
    eval "$(sed -n '/^route_to_anthropic() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^judge_no_refusal() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^skip_case() {/p' "$E2E_DIR/egress-login.sh")"
    note() { :; }
    fail() { CASE_FAIL=$((CASE_FAIL + 1)); printf 'failed: %s\n' "$1"; }
    REAL_CURL="$1" REAL_CURL_PLACES="/nowhere/curl /nowhere/else/curl" CASE_FAIL="$2" CASE_SKIP="" CASE_SKIP_KIND=""
    r=0
    judge_no_refusal 502 "" socat || r=$?
    printf 'returned %s, skip kind [%s], skip [%s], failed checks %s\n' "$r" "$CASE_SKIP_KIND" "$CASE_SKIP" "$CASE_FAIL"
  )
}
a_curl() {                               # <the status it prints>
  printf '#!/bin/sh\nprintf %%s "%s"\n' "$1" > "$TEST_TEMP/real-curl"
  chmod +x "$TEST_TEMP/real-curl"
}

@test "sign-in cases: no refusal from the token endpoint is a skip only where this host's own curl says there is no route" {
  # This host does not reach Anthropic: skipped for no route, nothing failed.
  a_curl 000
  run no_refusal "$TEST_TEMP/real-curl" 0
  assert_output --partial "returned 1, skip kind [route], skip [no route to Anthropic from this host"
  assert_output --partial "failed checks 0"
  # It does: the cage, the forward or Anthropic. A failure and no skip.
  a_curl 403
  run no_refusal "$TEST_TEMP/real-curl" 0
  assert_output --partial "failed: the token endpoint never refused the made-up code with a 4xx status (the sign-in reported: 502). This host reaches platform.claude.com"
  assert_output --partial "returned 0, skip kind [], skip [], failed checks 1"
  # A check failed before this one: the case stays failed and is not skipped.
  a_curl 000
  run no_refusal "$TEST_TEMP/real-curl" 1
  assert_output --partial "returned 0, skip kind [], skip [], failed checks 1"
}

@test "sign-in cases: with no curl to ask this host's route the real sign-in fails and does not skip" {
  run no_refusal "" 0
  assert_output --partial "failed: the token endpoint never refused the made-up code with a 4xx status (the sign-in reported: 502) and this host has no curl to ask whether it reaches Anthropic (looked at: /nowhere/curl /nowhere/else/curl)"
  assert_output --partial "returned 0, skip kind [], skip [], failed checks 1"
}

@test "sign-in bites: a work directory with a step upwards in its path is refused" {
  mkdir -p "$TEST_TEMP/a/b"
  run env CLEAT_E2E_LOGIN_ROOT="$TEST_TEMP/a/b/../../up" bash "$E2E_DIR/prove-login-bites.sh" --only no-such-row
  assert_failure 2
  assert_output --partial "may not hold a . or .. step"
  run test -e "$TEST_TEMP/up-bites"
  assert_failure
}

@test "sign-in bites: with no home directory and no root named nothing is made or removed" {
  run env -u HOME -u CLEAT_E2E_LOGIN_ROOT bash "$E2E_DIR/prove-login-bites.sh" --only no-such-row
  assert_failure 2
  assert_output --partial "HOME is not set"
  run test -e "/.cleat-e2e-login-bites"
  assert_failure
}

# The guard of egress-login.sh, cut out of the script and run against a docker
# that answers from two files. The script cannot be sourced: it runs.
guard_world() {
  G_SBX="$TEST_TEMP/sbx"
  G_CN="cleat-e2ecage-0a1b2c3d"
  mkdir -p "$G_SBX/bin" "$G_SBX/home/.config" "$G_SBX/tmp" "$TEST_TEMP/dk"
  local t
  for t in open xdg-open curl; do
    printf '#!/bin/sh\nexit 0\n' > "$G_SBX/bin/$t"
    chmod +x "$G_SBX/bin/$t"
  done
  cat > "$TEST_TEMP/dk/docker" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "image inspect") [ -f "$GUARD_STATE/no-image" ] && exit 1; echo "sha256:0001"; exit 0 ;;
  "ps --filter") cat "$GUARD_STATE/caged" 2>/dev/null; exit 0 ;;
esac
exit 0
STUB
  chmod +x "$TEST_TEMP/dk/docker"
  export GUARD_STATE="$TEST_TEMP/dk"
  echo "$G_CN" > "$GUARD_STATE/caged"
}
# run_guard [a command that spoils the world first]
run_guard() {
  (
    eval "$(sed -n '/^guard() {$/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    die() { printf 'egress-login: %s\n' "$*" >&2; exit 2; }
    SBX="$G_SBX"; SBX_HOME="$G_SBX/home"; CN="$G_CN"; E2E_IMAGE="cleat-mtval"
    HOME="$SBX_HOME"; XDG_CONFIG_HOME="$SBX_HOME/.config"; TMPDIR="$SBX/tmp"; CLEAT_NO_IDLE_SWEEP=1
    PATH="$SBX/bin:$TEST_TEMP/dk:$PATH"
    [ $# -eq 0 ] || eval "$1"
    guard
    echo "the guard let the command through"
  )
}

@test "sign-in cases: the guard lets a command through inside the sandbox with the stand-ins first on PATH" {
  guard_world
  run run_guard
  assert_success
  assert_output --partial "the guard let the command through"
}

@test "sign-in cases: the guard ends the run when open would be the real one" {
  guard_world
  rm "$G_SBX/bin/open"
  mkdir -p "$TEST_TEMP/realbin"
  printf '#!/bin/sh\nexit 0\n' > "$TEST_TEMP/realbin/open"
  chmod +x "$TEST_TEMP/realbin/open"
  run run_guard 'PATH="$PATH:$TEST_TEMP/realbin"'
  assert_failure 2
  assert_output --partial "guard: open would be"
  refute_output --partial "the guard let the command through"
}

@test "sign-in cases: the guard ends the run when curl would be the real one" {
  guard_world
  rm "$G_SBX/bin/curl"
  run run_guard
  assert_failure 2
  assert_output --partial "guard: curl would be"
}

@test "sign-in cases: the guard ends the run when a caged box of somebody else is up" {
  guard_world
  echo "cleat-myproject-99887766" >> "$GUARD_STATE/caged"
  run run_guard
  assert_failure 2
  assert_output --partial "a caged box that is not this run's is running: cleat-myproject-99887766"
}

@test "sign-in cases: the guard ends the run when HOME is not the sandbox" {
  guard_world
  run run_guard 'HOME="$TEST_TEMP/home"'
  assert_failure 2
  assert_output --partial "guard: HOME is"
}

@test "sign-in cases: the guard ends the run when the test image is missing" {
  guard_world
  : > "$GUARD_STATE/no-image"
  run run_guard
  assert_failure 2
  assert_output --partial "guard: the image cleat-mtval is missing"
}

@test "browser stand-in: it calls the loopback callback of the URL with that URL's state" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  one_shot_listener
  run cat "$TEST_TEMP/port"
  assert_success
  local port="$output"
  printf 'code=made-up-1\nmax_time=10\n' > "$BR/play"
  run "$BR/fake-browser.sh" "https://claude.com/cai/oauth/authorize?code=true&redirect_uri=http%3A%2F%2Flocalhost%3A${port}%2Fcallback&scope=a+b&state=S-123"
  assert_success
  run wait_for_file "$BR/done"
  assert_success
  wait "$LISTENER_PID" 2>/dev/null || true
  run cat "$TEST_TEMP/request"
  assert_output --partial "GET /callback?code=made-up-1&state=S-123 HTTP/1.1"
  run cat "$BR/reply.status"
  assert_output --partial "200 2 "
  run cat "$BR/opened.log"
  assert_output --partial "redirect_uri=http%3A%2F%2Flocalhost%3A${port}%2Fcallback"
}

@test "browser stand-in: it waits the seconds the play names before it calls" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  one_shot_listener
  local port t0
  port="$(cat "$TEST_TEMP/port")"
  printf 'delay=3\nmax_time=10\n' > "$BR/play"
  t0=$SECONDS
  run "$BR/fake-browser.sh" "https://claude.com/cai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A${port}%2Fcallback&state=S-123"
  assert_success
  run wait_for_file "$BR/done"
  assert_success
  wait "$LISTENER_PID" 2>/dev/null || true
  run test "$((SECONDS - t0))" -ge 2
  assert_success
  run cat "$BR/reply.status"
  assert_output --partial "200 2 "
}

# The stand-in Claude Code and the stand-in browser as a pair, with no cleat
# between them: the box side of a sign-in and what it answers the browser with.
standin_signin() {                       # <plan lines...>
  export CLEAT_E2E_CLAUDE_CTL="$TEST_TEMP/ctl"
  mkdir -p "$CLEAT_E2E_CLAUDE_CTL" "$TEST_TEMP/store"
  printf '%s\n' "wait=15" "linger=0" "$@" > "$CLEAT_E2E_CLAUDE_CTL/plan"
  printf 'code=made-up-1\nmax_time=10\n' > "$BR/play"
  BROWSER="$BR/fake-browser.sh" CLAUDE_SECURESTORAGE_CONFIG_DIR="$TEST_TEMP/store" \
    python3 "$E2E_DIR/lib/fake-claude.py" auth login
}

@test "claude stand-in: a sign-in writes the made-up login where it is pointed and answers with the success redirect" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  run standin_signin label=lab-a gen=4
  assert_success
  assert_output --partial "Login successful."
  run wait_for_file "$BR/done"
  assert_success
  run cat "$TEST_TEMP/store/.credentials.json"
  assert_output --partial '"refreshToken": "e2e-rt-lab-a-4"'
  run grep -i '^location:' "$BR/reply.headers"
  assert_output --partial "https://platform.claude.com/oauth/code/success?app=claude-code"
  run cat "$TEST_TEMP/ctl/trace"
  assert_output --partial "state-ok=1"
}

@test "claude stand-in: reply=redirect:<url> sends the browser where the box picks, under the header that marks its answers" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  run standin_signin "reply=redirect:https://box-picked.example/oauth/code/success?app=claude-code"
  assert_success
  run wait_for_file "$BR/done"
  assert_success
  run grep -i '^location:' "$BR/reply.headers"
  assert_output --partial "https://box-picked.example/oauth/code/success?app=claude-code"
  run grep -ci '^x-e2e-box-wrote:' "$BR/reply.headers"
  assert_output "1"
}

@test "claude stand-in: reply=page:N answers with a page of N bytes that starts with its mark" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  run standin_signin "reply=page:5000"
  assert_success
  run wait_for_file "$BR/done"
  assert_success
  run cat "$BR/reply.status"
  assert_output --partial "200 5000 "
  run head -c 17 "$BR/reply.body"
  assert_output "BOX-AUTHORED-PAGE"
  run grep -ci '^x-e2e-box-wrote:' "$BR/reply.headers"
  assert_output "1"
}

@test "browser stand-in: a wrong state is sent when the play asks for one" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not installed on this host"
  command -v curl >/dev/null 2>&1 || skip "curl is not installed on this host"
  one_shot_listener
  local port
  port="$(cat "$TEST_TEMP/port")"
  printf 'state=wrong\nmax_time=10\n' > "$BR/play"
  run "$BR/fake-browser.sh" "https://claude.com/cai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A${port}%2Fcallback&state=S-123"
  assert_success
  run wait_for_file "$BR/done"
  assert_success
  wait "$LISTENER_PID" 2>/dev/null || true
  run cat "$TEST_TEMP/request"
  assert_output --partial "state=e2e-wrong-state"
  refute_output --partial "S-123"
}

@test "browser stand-in: a redirect that is not a loopback one is never called" {
  printf 'code=made-up-1\n' > "$BR/play"
  run "$BR/fake-browser.sh" "https://claude.com/cai/oauth/authorize?redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&state=S-123"
  assert_success
  run cat "$BR/reply.status"
  assert_output --partial "no loopback redirect_uri"
  run test -e "$BR/callback.url"
  assert_failure
}

@test "browser stand-in: with no play file it keeps the URL and opens nothing" {
  run "$BR/fake-browser.sh" "https://claude.com/cai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1%2Fcallback&state=S"
  assert_failure
  run cat "$BR/opened.log"
  assert_output --partial "https://claude.com/cai/oauth/authorize"
  run test -e "$BR/callback.url"
  assert_failure
}

@test "curl stand-in: it answers the profile request cleat really sends, from its directory" {
  source_cli
  printf '{"account":{"uuid":"11111111-1111-4111-8111-111111111111","email":"a@example.com"},"organization":{"uuid":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","name":"Example Lab A"}}' > "$AN/profiles/e2e-at-lab-a-1"
  PATH="$TEST_TEMP/bin:$PATH" run _account_profile_curl "e2e-at-lab-a-1"
  assert_success
  assert_output --partial '"email":"a@example.com"'
  assert_line --index 1 "200"
  # The same answer read the way the harvest reads it: who the login belongs to.
  cat > "$TEST_TEMP/cred.json" <<EOF
{"claudeAiOauth":{"accessToken":"e2e-at-lab-a-1","refreshToken":"e2e-rt-lab-a-1","expiresAt":$(( ($(date +%s) + 3600) * 1000 )),"scopes":["user:inference"]}}
EOF
  PATH="$TEST_TEMP/bin:$PATH" run _account_cred_identity "$TEST_TEMP/cred.json"
  assert_success
  assert_output --partial "11111111-1111-4111-8111-111111111111"
  assert_output --partial "a@example.com"
  run cat "$AN/requests.log"
  assert_output --partial "/api/oauth/profile e2e-at-lab-a-1"
}

@test "curl stand-in: a token it was not given a person for is answered 401" {
  source_cli
  PATH="$TEST_TEMP/bin:$PATH" run _account_profile_curl "e2e-at-nobody-1"
  assert_success
  assert_output --partial "authentication_error"
  assert_line --index 1 "401"
  # It was the stand-in that answered. The real endpoint was never asked.
  run cat "$AN/requests.log"
  assert_output --partial "/api/oauth/profile e2e-at-nobody-1"
}

@test "curl stand-in: with the file down beside it no question is answered and cleat cannot say whose a login is" {
  source_cli
  printf '{"account":{"uuid":"11111111-1111-4111-8111-111111111111","email":"a@example.com"},"organization":{"uuid":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","name":"Example Lab A"}}' > "$AN/profiles/e2e-at-lab-a-1"
  : > "$AN/down"
  cat > "$TEST_TEMP/cred.json" <<EOF
{"claudeAiOauth":{"accessToken":"e2e-at-lab-a-1","refreshToken":"e2e-rt-lab-a-1","expiresAt":$(( ($(date +%s) + 3600) * 1000 )),"scopes":["user:inference"]}}
EOF
  PATH="$TEST_TEMP/bin:$PATH" run _account_cred_identity "$TEST_TEMP/cred.json"
  assert_failure 3
  refute_output --partial "a@example.com"
  run cat "$AN/requests.log"
  assert_output --partial "/api/oauth/profile e2e-at-lab-a-1 unreachable"
}

@test "curl stand-in: any other call that names an Anthropic host is refused and sent nowhere" {
  run "$AN/curl" -sS -m 2 https://api.anthropic.com/api/oauth/profile
  assert_failure 7
  assert_output --partial "refused"
  run cat "$AN/requests.log"
  assert_output --partial "REFUSED https://api.anthropic.com/api/oauth/profile"
}

# ── Which forward ran and what answer a forward may give (finding R02) ───────
# python3 is the first backend and socat the fallback of a host with no
# python3 (the ruling of 2026-11-27). want_backend, want_answered and what they
# read, cut out of the script and run with a fail that counts.
case_checks() {                          # <commands that set the world and call the checks>
  (
    eval "$(sed -n '/^want_backend() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^plog_has() {/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^SUCCESS_URL=/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^want_answered() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    want_host_page() { printf 'a page of the host was asked for\n'; }
    fail() { CASE_FAIL=$((CASE_FAIL + 1)); printf 'failed: %s\n' "$1"; }
    CASE_FAIL=0 PLOG="" B_CODE="" B_LOC="" R02_OPEN=1 S_BACKEND="" HAVE_SOCAT=1
    eval "$1"
    printf 'failed checks %s\n' "$CASE_FAIL"
  )
}
PY_LOG='[proxy 12:00:00] using python3 on host'
SOCAT_LOG='[proxy 12:00:00] using socat on host, the fallback of a host with no python3: the answer of the box goes to the browser'

@test "sign-in cases: a case that asked for the socat forward fails when python3 ran" {
  run case_checks "PLOG='$PY_LOG'; want_backend socat"
  assert_output --partial "failed: the socat forward was asked for and another one ran"
  assert_output --partial "failed checks 1"
  run case_checks "PLOG='$SOCAT_LOG'; want_backend socat"
  assert_output "failed checks 0"
}

@test "sign-in cases: a case that asked for the python forward fails when socat ran, on a host with socat or without" {
  run case_checks "PLOG='$SOCAT_LOG'; want_backend python"
  assert_output --partial "failed: the python forward was asked for and another one ran"
  run case_checks "HAVE_SOCAT=0; PLOG='$SOCAT_LOG'; want_backend python"
  assert_output --partial "failed checks 1"
  run case_checks "PLOG='$PY_LOG'; want_backend python"
  assert_output "failed checks 0"
}

@test "sign-in cases: a redirect is taken on the socat forward alone, the one success page, while L10 carries R02" {
  run case_checks "S_BACKEND=python B_CODE=302 B_LOC=\"\$SUCCESS_URL\"; want_answered"
  assert_output --partial "failed: the python forward handed the browser a redirect"
  assert_output --partial "failed checks 1"
  run case_checks "S_BACKEND=socat B_CODE=302 B_LOC=\"\$SUCCESS_URL\"; want_answered"
  assert_output "failed checks 0"
  run case_checks "S_BACKEND=socat B_CODE=302 B_LOC=https://box-picked.example/; want_answered"
  assert_output --partial "failed: the browser was sent somewhere else than the one success page"
  run case_checks "R02_OPEN=0 S_BACKEND=socat B_CODE=302 B_LOC=\"\$SUCCESS_URL\"; want_answered"
  assert_output --partial "finding R02 is marked as fixed"
  run case_checks "S_BACKEND=python B_CODE=200; want_answered"
  assert_output --partial "a page of the host was asked for"
  assert_output --partial "failed checks 0"
}

@test "sign-in cases: L09 holds and carries no mark, L10 is the known gap R02 by ruling" {
  run env PATH="/usr/bin:/bin" bash "$E2E_DIR/egress-login.sh" --list
  assert_success
  assert_line --partial "L09  the python forward hands the host browser nothing the box wrote: no page, no redirect the box picks, no header"
  refute_line --partial "L09  the python forward hands the host browser nothing the box wrote: no page, no redirect the box picks, no header  (known gap"
  assert_line --partial "L10  the socat forward, the fallback of a host with no python3, relays what the box wrote: a known gap by the ruling of 2026-11-27  (known gap: R02)"
}

# What the real Claude Code said, run through the script's own two readers.
refusal_read() {                         # <what the terminal showed>
  (
    eval "$(sed -n '/^has() {/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^refused_status() {/,/^}$/p' "$E2E_DIR/egress-login.sh")"
    eval "$(sed -n '/^said_refused() {/p' "$E2E_DIR/egress-login.sh")"
    OUT="$1"
    s=no
    if said_refused; then s=yes; fi
    printf 'status [%s] said [%s]\n' "$(refused_status)" "$s"
  )
}

@test "sign-in cases: L01 reads the refusal of the token endpoint in the words of each Claude Code" {
  # Up to 2.1.323.
  run refusal_read "$(printf 'Opening browser\nLogin failed: Request failed with status code 400\n')"
  assert_output "status [400] said [yes]"
  # By 2.1.332.
  run refusal_read "$(printf "Opening browser\nCouldn't log in: Request failed with status code 429\n")"
  assert_output "status [429] said [yes]"
  # By 2.1.352.
  run refusal_read "$(printf "Opening browser\nPaste code here if prompted > Couldn't log in: The sign-in service couldn't finish signing you in (HTTP 400).\n")"
  assert_output "status [400] said [yes]"
  # That form in other words is no refusal of the token endpoint.
  run refusal_read "$(printf 'Opening browser\nThe page answered (HTTP 400).\n')"
  assert_output "status [] said [no]"
  # Neither: no status and no refusal.
  run refusal_read "$(printf 'Opening browser\nLogin successful.\n')"
  assert_output "status [] said [no]"
  # A status code in other words is no refusal of the token endpoint.
  run refusal_read "$(printf 'Opening browser\nRequest failed with status code 400\n')"
  assert_output "status [] said [no]"
}
