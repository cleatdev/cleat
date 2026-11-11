#!/usr/bin/env bats
# The stand-ins of test/e2e/egress-login.sh, run as programs with no engine.
# The suite runs this file on every leg, so the Mac legs prove the browser and
# curl stand-ins under bash 3.2 with BSD tools, and a refactor of bin/cleat that
# moves a line a break names is seen here. What no stub can show (the forward
# on a real engine into a caged box) is the business of the cases themselves.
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
  assert_output "11"
}

@test "sign-in bites: every break still names exactly one line of bin/cleat" {
  run bash "$E2E_DIR/prove-login-bites.sh" --check
  assert_success
  assert_output --partial "each names one line of bin/cleat"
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
  # It was the stand-in that answered, and not the real endpoint.
  run cat "$AN/requests.log"
  assert_output --partial "/api/oauth/profile e2e-at-nobody-1"
}

@test "curl stand-in: any other call that names an Anthropic host is refused and sent nowhere" {
  run "$AN/curl" -sS -m 2 https://api.anthropic.com/api/oauth/profile
  assert_failure 7
  assert_output --partial "refused"
  run cat "$AN/requests.log"
  assert_output --partial "REFUSED https://api.anthropic.com/api/oauth/profile"
}
