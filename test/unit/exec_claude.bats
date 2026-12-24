#!/usr/bin/env bats
load "../setup"
setup() {
  _common_setup
  use_docker_stub
  source_cli
  _host_clip_cmd() { echo ""; }
}
teardown() { _common_teardown; }

@test "execs into correct container as coder with -it" {
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run assert_docker_exec_has "test-ctr"
  assert_success
  # Uses `runuser -u coder` rather than `docker exec --user coder` so that
  # supplementary groups from /etc/group are loaded via initgroups(3).
  # Required for the docker capability (host socket group membership).
  run assert_docker_exec_has "runuser -u coder"
  assert_success
  run assert_docker_exec_has "docker exec -it"
  assert_success
}

@test "forwards all arguments to claude inside container" {
  run exec_claude "test-ctr" --dangerously-skip-permissions --continue
  run assert_docker_exec_has "--dangerously-skip-permissions"
  assert_success
  run assert_docker_exec_has "--continue"
  assert_success
}

@test "sets HOME and PATH env vars" {
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run assert_docker_exec_has "HOME=/home/coder"
  assert_success
  run assert_docker_exec_has "PATH="
  assert_success
}

@test "session env: CLAUDE_ENV injects exactly BROWSER, HOME, DISABLE_AUTOUPDATER, PATH, TERM (+ COLORTERM when set)" {
  # CLAUDE_ENV is forced into every session (docker exec -it "${CLAUDE_ENV[@]}").
  # Pin the EXACT key set so a future addition (especially one templated from
  # host state (PATH=$PATH, LANG, USER)) can't silently leak the host's shell
  # environment into the sandbox. Presence-only checks wouldn't catch that.
  # TERM and COLORTERM are the two DELIBERATE host-templated entries: docker
  # exec -t doesn't propagate the terminal type, and a terminfo mismatch
  # corrupts key sequences and colors. COLORTERM is filtered here because it's
  # only present when the invoking environment has it. BROWSER is fixed (never
  # host-templated): it points at the in-image open shim so login URLs reach
  # the bridge even in boxes whose create predates the -e BROWSER at run.
  local keys="" e
  for e in "${CLAUDE_ENV[@]}"; do
    [[ "$e" == "-e" ]] && continue
    [[ "${e%%=*}" == "COLORTERM" ]] && continue
    # IS_SANDBOX is the second conditional entry (root hosts only, so it only
    # shows up when the suite itself runs as root); its behavior is pinned by
    # the v1.2.0 regression test.
    [[ "${e%%=*}" == "IS_SANDBOX" ]] && continue
    keys+="${e%%=*}"$'\n'
  done
  local sorted
  sorted="$(printf '%s' "$keys" | sort | tr '\n' ' ' | sed 's/ *$//')"
  run echo "$sorted"
  assert_output "BROWSER DISABLE_AUTOUPDATER HOME PATH TERM"
}

@test "session env: BROWSER points at the open shim, never a host-templated value" {
  # The exec-time BROWSER is what heals boxes created before v1.1.1 (their
  # Config.Env is frozen without it, so claude 2.1.191+ falls back to the
  # manual code-paste login). It must be the fixed in-image shim path: a
  # host-templated BROWSER would leak the host's browser command into the box
  # where it doesn't exist.
  local e found=""
  for e in "${CLAUDE_ENV[@]}"; do
    [[ "${e%%=*}" == "BROWSER" ]] && found="$e"
  done
  run echo "$found"
  assert_output "BROWSER=/usr/local/bin/open-bridge"
}

@test "session env: COLORTERM is forwarded only when the host sets it" {
  # CLAUDE_ENV is built at SOURCE time, so the conditional must be exercised
  # in a fresh subprocess: an in-process override can't reach it. Forwarding
  # COLORTERM keeps truecolor in iTerm2/Ghostty; omitting it when absent keeps
  # the pinned key set tight.
  local stripped="$TEST_TEMP/cli_stripped"
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$stripped"
  run bash -c "export COLORTERM=truecolor; source '$stripped'; printf '%s\n' \"\${CLAUDE_ENV[@]}\""
  assert_success
  assert_output --partial "COLORTERM=truecolor"
  run bash -c "unset COLORTERM; source '$stripped'; printf '%s\n' \"\${CLAUDE_ENV[@]}\""
  assert_success
  refute_output --partial "COLORTERM"
}

@test "session env: TERM falls back to xterm-256color when the host has none" {
  local stripped="$TEST_TEMP/cli_stripped"
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$stripped"
  run bash -c "unset TERM; source '$stripped'; printf '%s\n' \"\${CLAUDE_ENV[@]}\""
  assert_success
  assert_output --partial "TERM=xterm-256color"
}

@test "creates clipboard bridge directory" {
  run exec_claude "my-ctr" --dangerously-skip-permissions
  run test -d "$CLEAT_RUN_DIR/my-ctr/clip"
  assert_success
  rm -rf "$CLEAT_RUN_DIR/my-ctr/clip"
}

@test "passes resolved env args to docker exec" {
  _RESOLVED_ENV_ARGS=(-e "DATABASE_URL=postgres://localhost/mydb" -e "SECRET=abc")
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run assert_docker_exec_has "DATABASE_URL=postgres://localhost/mydb"
  assert_success
  run assert_docker_exec_has "SECRET=abc"
  assert_success
}

@test "handles empty resolved env args without error" {
  _RESOLVED_ENV_ARGS=()
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  run assert_docker_exec_has "test-ctr"
  assert_success
}

@test "env args with special characters are preserved" {
  _RESOLVED_ENV_ARGS=(-e "DSN=postgres://user:p@ss@host/db?opt=1&x=2")
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run assert_docker_exec_has "DSN=postgres://user:p@ss@host/db?opt=1&x=2"
  assert_success
}

@test "exit 0 and 130 (Ctrl-C) produce no warning" {
  for code in 0 130; do
    export DOCKER_EXIT_CODE=$code
    run exec_claude "test-ctr" --dangerously-skip-permissions
    refute_output --partial "exited with code"
  done
}

@test "unexpected exit code warns user" {
  export DOCKER_EXIT_CODE=42
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_output --partial "exited with code 42"
}

# ── OOM detection + guidance (_maybe_explain_oom) ─────────────────────────────
# A box that hits its memory ceiling OOM-kills (no swap, by design). The kill
# is otherwise an unexplained crash; name it and say how to fix it. Two signals:
# the cgroup OOM flag (State.OOMKilled) or exit 137 (SIGKILL) while the box
# keeps running. A 137 from a box that stopped is the stop, never the kernel.

@test "oom: explains an OOM flagged by the container (State.OOMKilled=true)" {
  docker() { [[ "$1" == "inspect" ]] && { echo "true|false"; return 0; }; return 0; }
  run _maybe_explain_oom "test-ctr" 1 2147483648   # 2 GiB box
  assert_success
  assert_output --partial "Out of memory"
  assert_output --partial "2 GB"          # the box-limit note
  assert_output --partial "memory = 8g"   # raise-memory guidance
  assert_output --partial "maxWorkers"    # fewer-workers guidance
}

@test "oom: infers OOM from exit 137 (SIGKILL) when the box keeps running" {
  docker() {
    case "$*" in
      inspect*OOMKilled*) echo "false|true" ;;
      inspect*State.Running*) echo "true" ;;
    esac
    return 0
  }
  run _maybe_explain_oom "test-ctr" 137 ""
  assert_success
  assert_output --partial "Out of memory"
}

@test "oom: stays silent on a non-OOM failure (other non-zero exit, not OOM-killed)" {
  docker() { [[ "$1" == "inspect" ]] && { echo "false|true"; return 0; }; return 0; }
  run _maybe_explain_oom "test-ctr" 1 2147483648
  assert_success
  assert_output ""
}

@test "oom: a session SIGKILLed (exit 137) surfaces the guidance through exec_claude" {
  export DOCKER_EXIT_CODE=137
  # The box is still running after the kill, as it is after a real OOM.
  docker() {
    case "$*" in
      inspect*OOMKilled*) echo "false|true"; return 0 ;;
      inspect*State.Running*) echo "true"; return 0 ;;
    esac
    command docker "$@"
  }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_output --partial "Out of memory"
}

# ── Host fork exhaustion guidance (_maybe_explain_fork_exhaustion) ─────────────
# During a heavy multi-agent run the HOST per-user process table can fill, and
# Cleat's background watchers log "fork: Resource temporarily unavailable". The
# session usually still succeeds; this surfaces one plain host-limit diagnostic
# from THIS session's slice of the watcher log (never a stale prior session's).

@test "fork exhaustion: explains a fork error logged this session" {
  local log="$TEST_TEMP/.watcher-log"
  printf '/usr/local/bin/cleat: fork: retry: Resource temporarily unavailable\n' > "$log"
  run _maybe_explain_fork_exhaustion "$log" 0
  assert_success
  assert_output --partial "process slots"
  assert_output --partial "maxprocperuid"
}

@test "fork exhaustion: stays silent on a clean watcher log" {
  local log="$TEST_TEMP/.watcher-log"
  printf '[browser-watcher 10:00:00] opening URL on host\n' > "$log"
  run _maybe_explain_fork_exhaustion "$log" 0
  assert_success
  assert_output ""
}

@test "fork exhaustion: ignores a fork error from a PRIOR session (before the offset)" {
  local log="$TEST_TEMP/.watcher-log"
  printf '/usr/local/bin/cleat: fork: retry: Resource temporarily unavailable\n' > "$log"
  local off; off="$(wc -c < "$log")"     # this session starts AFTER the stale error
  printf 'clean line this session\n' >> "$log"
  run _maybe_explain_fork_exhaustion "$log" "$off"
  assert_success
  assert_output ""
}

@test "fork exhaustion: silent when the log does not exist" {
  run _maybe_explain_fork_exhaustion "$TEST_TEMP/nope" 0
  assert_success
  assert_output ""
}

@test "watcher log cap: a small log is kept and its size is the read offset" {
  local log="$TEST_TEMP/.watcher-log"
  printf 'small\n' > "$log"                 # 6 bytes
  run _cap_watcher_log "$log"
  assert_success
  assert_output "6"
  [ -s "$log" ]                             # not truncated
}

@test "watcher log cap: an oversized log is truncated and the offset resets to 0" {
  local log="$TEST_TEMP/.watcher-log" claim="$TEST_TEMP/claim"
  head -c 1200000 /dev/zero | tr '\0' 'x' > "$log"   # ~1.2 MB, over the 1 MB cap
  run _cap_watcher_log "$log" "$claim"
  assert_success
  assert_output "0"
  # Rotated by rename, then deleted in the claim dir: the name is free for the
  # next `>>` to make a fresh log, and nothing is left behind.
  run test -e "$log"
  assert_failure
  run ls -A "$claim"
  assert_success
  assert_output ""
}

@test "watcher log cap: a missing log yields offset 0, creates nothing" {
  run _cap_watcher_log "$TEST_TEMP/absent-log"
  assert_success
  assert_output "0"
  [ ! -e "$TEST_TEMP/absent-log" ]
}

@test "watcher log cap: sized by BSD stat when GNU stat is absent" {
  # macOS stat has no -c. The size must come from its -f %z form, or it reads
  # as 0 on the maintainer's platform, which defeats both the cap and the
  # offset (a stale prior-session fork error would re-fire every run). This
  # simulates BSD stat on Linux CI: -c fails, -L -f %z answers the size.
  local log="$TEST_TEMP/.watcher-log"
  printf 'hello\n' > "$log"                 # 6 bytes
  stat() {
    case "$1 $2 $3" in
      "-L -c %s") return 1 ;;
      "-L -f %z") command wc -c < "$4" | command tr -d '[:space:]' ;;
      *) command stat "$@" ;;
    esac
  }
  run _cap_watcher_log "$log"
  assert_success
  assert_output "6"                          # not "0"
}

@test "session end: on a terminal the clean end erases to the end of the screen before Session ended" {
  # Claude Code 2.1.339 prints its resume hint under the row the reclaim
  # takes back. The reclaim erases from there to the end of the screen.
  local pre before
  _is_tty() { return 0; }
  pre="$(success X)"
  pre="${pre%%X*}"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  before="${output%%Session ended*}"
  run printf '%s' $'\033[A'"${before##*$'\033[A'}"
  assert_output $'\033[A\033[2K\r\n\033[2K\033[J'"$pre"
  # Off a terminal none of those bytes.
  _is_tty() { return 1; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "Session ended"
  refute_output --partial $'\033[A'
  refute_output --partial $'\033[2K'
  refute_output --partial $'\033[J'
}

@test "fork exhaustion: the advisory is emitted AFTER the session-end reclaim" {
  # Placement guard: on rc=0 the success path runs a `\033[A\033[2K` reclaim that
  # erases the line just above it. The advisory must print AFTER that reclaim, or
  # its last (most actionable) line is wiped. Override the diagnostic to a
  # sentinel and assert it lands after "Session ended".
  _maybe_explain_fork_exhaustion() { echo "FORK_ADVISORY_SENTINEL"; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "FORK_ADVISORY_SENTINEL"
  local end_line adv_line
  end_line="$(printf '%s\n' "$output" | grep -n 'Session ended' | head -1 | cut -d: -f1)"
  adv_line="$(printf '%s\n' "$output" | grep -n 'FORK_ADVISORY_SENTINEL' | head -1 | cut -d: -f1)"
  [ -n "$end_line" ] && [ -n "$adv_line" ] || { echo "end=$end_line adv=$adv_line"; return 1; }
  [ "$adv_line" -gt "$end_line" ] || { echo "advisory (line $adv_line) not after session-end (line $end_line)"; return 1; }
}

# ── session-end reports: browser refusals and hook drops ─────────────────────
# Both reports read a byte window of a log from an offset exec_claude captures
# before the session. The report functions are tested on their own in
# browser_bridge.bats and hooks.bats. These pin the wiring: that exec_claude
# calls them, and hands them the offset rather than the start of the file.
#
# The rows are written from inside the `docker exec -it` call, which is the
# session itself. exec_claude issues other docker execs before it (the remap
# wait, docker access), so keying on `exec` alone would write twice.

@test "session end: a refusal written during the session is reported" {
  _host_open_cmd() { echo ""; }
  # No watcher runs here (no opener), so nothing creates the host-only bridge
  # dir the watcher would log into.
  mkdir -p "$CLEAT_RUN_DIR/test-ctr/bridge"
  docker() {
    if [ "${1:-}" = exec ] && [ "${2:-}" = -it ]; then
      printf '[browser-watcher 10:00:00] %s origin=auth.example.com url=https://auth.example.com/oauth/authorize?redirect_uri=x\n' \
        "$_BROWSER_BLOCKED_MARK" >> "$CLEAT_RUN_DIR/test-ctr/bridge/proxy-log"
    fi
    command docker "$@"
  }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "cleat browser allow auth.example.com"
}

@test "session end: a refusal from an earlier session is not repeated" {
  # Without the offset a refusal re-fires on every launch, the nag concept/21
  # forbids. One refusal this session keeps the report on screen, so the test
  # reads what it printed rather than a report that never ran.
  _host_open_cmd() { echo ""; }
  mkdir -p "$CLEAT_RUN_DIR/test-ctr/clip" "$CLEAT_RUN_DIR/test-ctr/bridge"
  printf '[browser-watcher 09:00:00] %s origin=old.example.com url=https://old.example.com/oauth/authorize?redirect_uri=x\n' \
    "$_BROWSER_BLOCKED_MARK" > "$CLEAT_RUN_DIR/test-ctr/bridge/proxy-log"
  docker() {
    if [ "${1:-}" = exec ] && [ "${2:-}" = -it ]; then
      printf '[browser-watcher 10:00:00] %s origin=new.example.com url=https://new.example.com/oauth/authorize?redirect_uri=x\n' \
        "$_BROWSER_BLOCKED_MARK" >> "$CLEAT_RUN_DIR/test-ctr/bridge/proxy-log"
    fi
    command docker "$@"
  }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "cleat browser allow new.example.com"
  refute_output --partial "old.example.com"
}

@test "session end: a hook drop written during the session is reported, an earlier one is not" {
  _host_open_cmd() { echo ""; }
  # A drop row from a previous session of this same box, before the offset.
  _hook_drop_log "path" '{"hook_event_name":"Stop"}' "test-ctr" 0
  docker() {
    if [ "${1:-}" = exec ] && [ "${2:-}" = -it ]; then
      _hook_drop_log "path" '{"hook_event_name":"Stop"}' "test-ctr" 40
    fi
    command docker "$@"
  }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  # The count sits between bold escapes, and BOLD itself carries a 1, so the
  # escapes go first. A $'...' literal: BSD sed has no \x1b.
  local plain
  plain="$(printf '%s' "$output" | sed $'s/\033\\[[0-9;]*m//g')"
  run printf '%s' "$plain"
  assert_output --partial "Dropped 1 hook event from the box"
}

# ── session-end held notice ──────────────────────────────────────────────────
# A harvest that found the box's login belongs to another account holds it
# instead of saving it over the pinned one (status 2). Nothing else on screen
# says so, and the box keeps running on that login until the next switch.

_held_other_account() {
  printf '{"claudeAiOauth":{"accessToken":"at-B1","refreshToken":"rt-B","expiresAt":1789028800000}}\n' > "$TEST_TEMP/held-src.json"
  _account_hold "$TEST_TEMP/held-src.json" work test-ctr other-account \
    "22222222-bbbb-4bbb-8bbb-bbbbbbbbbbbb" other@example.com "Other Org"
  HELD_ID="$_ACCOUNT_HELD_ID"
}

@test "session end says so when the login the box used belongs to another account" {
  local elsewhere
  _held_other_account
  run test -n "$HELD_ID"
  assert_success
  # A newer entry another box held is never this session's.
  printf '{"claudeAiOauth":{"accessToken":"at-C1","refreshToken":"rt-C","expiresAt":1789028800000}}\n' > "$TEST_TEMP/held-elsewhere.json"
  date() { printf '9000000000\n'; }
  _account_hold "$TEST_TEMP/held-elsewhere.json" work other-ctr other-account \
    "33333333-cccc-4ccc-8ccc-cccccccccccc" elsewhere@example.com ""
  unset -f date
  elsewhere="$_ACCOUNT_HELD_ID"
  run test -n "$elsewhere"
  assert_success
  _account_sync_out() { return 2; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "a login for another account, so it was not saved to"
  assert_output --partial "work"
  assert_output --partial "other@example.com"
  assert_output --partial "cleat account adopt $HELD_ID <name>"
  refute_output --partial "$elsewhere"
  refute_output --partial "elsewhere@example.com"
  # After the reclaim, which erases the line above it.
  local end_line notice_line
  end_line="$(printf '%s\n' "$output" | grep -n 'Session ended' | head -1 | cut -d: -f1)"
  notice_line="$(printf '%s\n' "$output" | grep -n "a login for another account, so it was not saved to" | head -1 | cut -d: -f1)"
  run test "${notice_line:-0}" -gt "${end_line:-999999}"
  assert_success
}

@test "session end reports a refused harvest" {
  # A refusal printed nothing, so a login that was never saved read as saved.
  # That is how a Mac could run v1.5.0 for a week with an account the list kept
  # calling "signed out".
  mkdir -p "$CLEAT_ACCOUNTS_DIR/work" "$CLEAT_RUN_DIR/test-ctr/auth"
  printf '{"claudeAiOauth":{"accessToken":"at-A","refreshToken":"rt-A","expiresAt":1789028800000}}\n' \
    > "$CLEAT_RUN_DIR/test-ctr/auth/.credentials.json"
  _box_account_write test-ctr work
  _account_sync_out() { return 1; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "was not saved to"
  assert_output --partial "work"
  # A harvest that took says nothing.
  _account_sync_out() { return 0; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  refute_output --partial "was not saved to"
}

@test "session end stays quiet when the harvest had nothing to hold" {
  _held_other_account
  local rc
  for rc in 0 1 3; do
    _HARVEST_RC="$rc"
    _account_sync_out() { return "$_HARVEST_RC"; }
    run exec_claude "test-ctr" --dangerously-skip-permissions
    assert_success
    refute_output --partial "another account"
    refute_output --partial "cleat account adopt"
  done
}

# ── attach heal (_refresh_attached_claude_json) ──────────────────────────────
# The end-to-end heal (poisoned flag fixed in place, same inode) is pinned in
# regressions.bats; these pin the guards around it.

@test "attach heal: skips when a live agent is in the box" {
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$_RESOLVED_PROJECT"
  local key
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  local f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  echo '{"hasCompletedOnboarding":false}' > "$f"
  _box_has_live_agent() { return 0; }   # another session's claude is live

  run exec_claude "test-ctr" --dangerously-skip-permissions

  run jq -r '.hasCompletedOnboarding' "$f"
  assert_output "false"
}

@test "attach heal: a failed rebuild never truncates the live file" {
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$_RESOLVED_PROJECT"
  local key
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  local f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  echo '{"hasCompletedOnboarding":false,"projects":{"/workspace":{"x":1}}}' > "$f"
  _box_has_live_agent() { return 1; }
  _build_project_claude_json() { echo '{}' > "$1"; }   # simulate a failed merge

  run exec_claude "test-ctr" --dangerously-skip-permissions

  run jq -r '.projects."/workspace".x' "$f"
  assert_output "1"
}

@test "attach heal: a healthy file costs no docker probe" {
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$_RESOLVED_PROJECT"
  local key
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  echo '{"hasCompletedOnboarding":true,"oauthAccount":{"emailAddress":"a@b.c"}}' > "$CLEAT_PROJECTS_DIR/$key/claude.json"
  _box_has_live_agent() { touch "$TEST_TEMP/probed"; return 0; }

  run exec_claude "test-ctr" --dangerously-skip-permissions

  [ ! -f "$TEST_TEMP/probed" ] || { echo "a healthy file still hit docker top on attach"; return 1; }
}

@test "attach heal: an onboarded API-key box (no oauthAccount) short-circuits, no probe" {
  # An ANTHROPIC_API_KEY user never has an oauthAccount, but is onboarded and
  # shows no login screen. The gate keys on hasCompletedOnboarding alone, so
  # this box must NOT run the pipeline (and its box-only state stays untouched)
  # on every attach. Gating on oauthAccount here was the wipe bug.
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$_RESOLVED_PROJECT"
  local key
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  echo '{"hasCompletedOnboarding":true,"mcpServers":{"foo":{"cmd":"x"}}}' > "$CLEAT_PROJECTS_DIR/$key/claude.json"
  _box_has_live_agent() { touch "$TEST_TEMP/probed"; return 0; }

  run exec_claude "test-ctr" --dangerously-skip-permissions

  [ ! -f "$TEST_TEMP/probed" ] || { echo "onboarded API-key box hit docker top on attach"; return 1; }
}

@test "attach heal: healing a poisoned box preserves box-only top-level state (mcpServers)" {
  # The confirmed review finding: a logout-poisoned box (onboarding false) that
  # also carries user-scoped mcpServers must be healed WITHOUT dropping the
  # mcpServers. A host-as-base rebuild wiped them; the proj-then-host base keeps
  # them.
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$_RESOLVED_PROJECT"
  local key
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" "main")"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  local f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  echo '{"hasCompletedOnboarding":false,"mcpServers":{"foo":{"command":"run-foo"}}}' > "$f"
  rm -f "${HOME}/.claude.json"   # host has no mcpServers to restore from
  _box_has_live_agent() { return 1; }

  run exec_claude "test-ctr" --dangerously-skip-permissions

  run jq -r '.hasCompletedOnboarding' "$f"
  assert_output "true"
  run jq -r '.mcpServers.foo.command' "$f"
  assert_output "run-foo"
}

@test "watcher log cap: drops a FIFO instead of leaving it for the redirect to block on" {
  local log="$TEST_TEMP/.watcher-log"
  mkfifo "$log"
  run _cap_watcher_log "$log"
  assert_success
  assert_output "0"
  [ ! -p "$log" ] || { echo "the FIFO survived, the next >> would block forever"; return 1; }
}

# ─────────────────────────────────────────────────────────────────────────────
# Live account switch: terminal 1's relaunch loop (M3, tests 51 to 67).
# Each drives the real loop through the docker stub's DOCKER_STUB_EXEC_SCRIPT,
# which returns a chosen exit code per exec and can leave a handoff ticket, so
# the reopen path runs end to end with no daemon. See concept/44.
# ─────────────────────────────────────────────────────────────────────────────

# Write the per-exec fixture script the stub runs. It logs each exec's argv,
# extracts CLEAT_EXEC_ID from the argv, optionally writes a ticket (ready|req)
# and exits the code from the plan (line N controls exec N).
rl_exec_script() {
  cat > "$TEST_TEMP/exec.sh" <<'SH'
#!/usr/bin/env bash
# Only the claude session exec matters here (it runs the clip-daemon wrapper).
# Every other docker exec (the coder-remap probe, the docker-access check) is a
# no-op exit 0, exactly as the plain stub would answer it.
flat="$(printf '%s ' "$@" | tr '\n' ' ')"
case "$flat" in *clip-daemon*) : ;; *) exit 0 ;; esac
n=$(cat "$HB_EXEC_COUNT" 2>/dev/null || echo 0); n=$((n+1)); printf '%s' "$n" > "$HB_EXEC_COUNT"
printf '%s\n' "$flat" >> "$HB_EXEC_ARGV"
id=""
for a in "$@"; do case "$a" in CLEAT_EXEC_ID=*) id="${a#CLEAT_EXEC_ID=}";; esac; done
printf '%s\n' "$id" >> "$HB_EXEC_IDS"
line=$(sed -n "${n}p" "$HB_PLAN" 2>/dev/null)
set -- $line
code="${1:-0}"; action="${2:-}"; byval="${3:-$HB_TICKET_BY}"
st=""
case "$action" in ready) st=ready ;; req) st=requested ;; esac
if [ -n "$st" ] && [ -n "$id" ]; then
  { printf 'v=1\n'; printf 'state=%s\n' "$st"; printf 'by=%s\n' "$byval"; \
    printf 'at=%s\n' "$(date +%s)"; printf 'sid=%s\n' "$HB_TICKET_SID"; \
    printf 'to=%s\n' "$HB_TICKET_TO"; } > "$HB_RUN_DIR/.handoff.$id"
fi
exit "$code"
SH
  chmod +x "$TEST_TEMP/exec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/exec.sh"
}

# Common relaunch scaffolding: an interactive relaunchable session, a running
# box, a real transcript for the resume sid, and the fixture wired up.
rl_setup() {
  CN="cleat-rl-01"
  SID="d7b73579-1111-2222-3333-444455556666"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"; _BOX=main
  mkdir -p "$_RESOLVED_PROJECT"
  SDIR="$(_sessions_key_dir "$_RESOLVED_PROJECT" main)"; mkdir -p "$SDIR"
  printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$SDIR/$SID.jsonl"
  HB_RUN_DIR="$CLEAT_RUN_DIR/$CN"; mkdir -p "$HB_RUN_DIR"
  export HB_EXEC_COUNT="$TEST_TEMP/ec" HB_EXEC_ARGV="$TEST_TEMP/eargv" HB_EXEC_IDS="$TEST_TEMP/eids"
  export HB_PLAN="$TEST_TEMP/plan" HB_RUN_DIR HB_TICKET_BY="$$" HB_TICKET_SID="$SID" HB_TICKET_TO="default"
  : > "$HB_EXEC_ARGV"; : > "$HB_EXEC_IDS"; rm -f "$HB_EXEC_COUNT"
  mock_docker_ps "$CN"
  _is_interactive() { return 0; }
  _account_sync_out() { echo "harvest" >> "$TEST_TEMP/order"; return 0; }
  rl_exec_script
}

# A pid that is certainly dead (spawned then reaped): a ticket writer that died.
rl_dead_pid() { local p; sleep 0.01 & p=$!; wait "$p" 2>/dev/null || true; echo "$p"; }

@test "relaunch with a ready ticket passes exactly the skip permissions flag and the resume id" {
  rl_setup
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "2"
  run sed -n '2p' "$TEST_TEMP/eargv"
  assert_output --partial "--dangerously-skip-permissions"
  assert_output --partial "--resume $SID"
  refute_output --partial "--continue"
}

@test "relaunch ignores a ready ticket when Claude exited on its own" {
  rl_setup
  # Exit 0 with a ready ticket present must NOT relaunch: only 143 does.
  printf '0 ready\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "1"
  refute_output --partial "--resume"
}

@test "relaunch does not reopen when the requested ticket writer died and still harvests" {
  rl_setup
  HB_TICKET_BY="$(rl_dead_pid)"
  _HANDOFF_T1_WAIT_S=1   # bound the wait when the dead-writer check is mutated out
  printf '143 req\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  # A dead writer ends the wait at once: no T0 waiting line, no relaunch. This
  # refute must sit right after the exec, before another run overwrites $output.
  refute_output --partial "switching this box to"
  run cat "$HB_EXEC_COUNT"; assert_output "1"
  run grep -c '^harvest' "$TEST_TEMP/order"
  assert_output "1"
}

@test "relaunch says it is waiting while the ticket reads requested" {
  rl_setup
  _HANDOFF_T1_WAIT_S=1
  _handoff_t1_pause() { sleep 0.2; }
  printf '143 req\n' > "$HB_PLAN"   # requested with a live writer ($$), never ready
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  # T0 prints exactly once across the whole wait.
  run grep -c "switching this box to" <<<"$output"
  assert_output "1"
}

@test "relaunch drains typeahead before the relaunch" {
  rl_setup
  _ui_drain() { echo drain >> "$TEST_TEMP/drain"; }
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$TEST_TEMP/drain"; assert_output "drain"
}

@test "relaunch drops the store variable and its e flag as a pair" {
  source_cli
  CLAUDE_ENV=(-e HOME=/home/coder -e CLAUDE_SECURESTORAGE_CONFIG_DIR=/x -e PATH=/bin)
  _claude_env_drop_store
  run printf '%s\n' "${CLAUDE_ENV[*]}"
  assert_output "-e HOME=/home/coder -e PATH=/bin"
}

@test "relaunch runs the macOS seed only before a relaunch onto the shared login" {
  rl_setup
  _seed_macos_credentials() { echo seed >> "$TEST_TEMP/seed"; }
  _account_apply_exec_env() { :; }
  # A pinned box (store pin is a named account): the seed must NOT run.
  _claude_env_store_pin() { printf work; }
  printf '0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run test -f "$TEST_TEMP/seed"; assert_failure
  # The shared login (default pin): the seed runs.
  rm -f "$TEST_TEMP/seed"
  _claude_env_store_pin() { printf '%s' "$_ACCOUNT_DEFAULT"; }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$TEST_TEMP/seed"; assert_output "seed"
}

@test "relaunch keeps watchers across the relaunch and tears them down once at the end" {
  rl_setup
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "2"
  # The harvest (part of the single final teardown) runs exactly once, not per
  # iteration: the watchers stayed up across the relaunch.
  run grep -c '^harvest' "$TEST_TEMP/order"
  assert_output "1"
}

@test "relaunch hides code 143 only when a ticket explains it" {
  rl_setup
  # 143 with a ticket: reopen, clean end, no exit-code line.
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  refute_output --partial "exited with code 143"
  assert_output --partial "Session ended"
  # 143 with no ticket: reported as today.
  rm -f "$HB_EXEC_COUNT" "$HB_RUN_DIR"/.handoff.*
  printf '143\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "Claude exited with code 143"
}

@test "relaunch sets an exec id only for the fixed argument shapes on a terminal and after the user env args" {
  rl_setup
  _RESOLVED_ENV_ARGS=(-e FOO=bar)
  printf '0\n0\n0\n' > "$HB_PLAN"
  # Relaunchable + interactive: an exec id, placed AFTER the user env args.
  run exec_claude "$CN" --dangerously-skip-permissions
  run sed -n '1p' "$TEST_TEMP/eargv"
  assert_output --partial "CLEAT_EXEC_ID="
  local line; line="$(sed -n '1p' "$TEST_TEMP/eargv")"
  run bash -c '[[ "${1%%CLEAT_EXEC_ID*}" == *"FOO=bar"* ]]' _ "$line"
  assert_success
  # A non-relaunchable argv shape: no exec id.
  : > "$TEST_TEMP/eargv"; rm -f "$HB_EXEC_COUNT"
  run exec_claude "$CN" --dangerously-skip-permissions --verbose
  run sed -n '1p' "$TEST_TEMP/eargv"
  refute_output --partial "CLEAT_EXEC_ID="
  # Not a terminal: no exec id even for a relaunchable shape.
  : > "$TEST_TEMP/eargv"; rm -f "$HB_EXEC_COUNT"
  _is_interactive() { return 1; }
  run exec_claude "$CN" --dangerously-skip-permissions
  run sed -n '1p' "$TEST_TEMP/eargv"
  refute_output --partial "CLEAT_EXEC_ID="
}

@test "relaunch ends with the stopped waiting line on Ctrl C during the wait" {
  rl_setup
  HB_TICKET_TO="work"
  # Long enough never to end the wait first. SECONDS counts whole seconds, so
  # with 1 the tick could land before the first pause sent the interrupt, and
  # on a slow fork (WSL2) it often did. The interrupt ends the wait at once.
  _HANDOFF_T1_WAIT_S=30
  _handoff_t1_pause() {
    if [[ ! -f "$TEST_TEMP/killed" ]]; then : > "$TEST_TEMP/killed"; sh -c 'kill -INT $PPID'; fi
    sleep 0.05
  }
  printf '143 req\n' > "$HB_PLAN"   # requested with a live writer, interrupted before ready
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "Stopped waiting for the account switch"
  run cat "$HB_EXEC_COUNT"; assert_output "1"
}

@test "relaunch restores the terminal before the final harvest" {
  rl_setup
  _restore_terminal() { [ "${1:-}" = save ] && return 0; echo restore >> "$TEST_TEMP/order2"; }
  _account_sync_out() { echo harvest >> "$TEST_TEMP/order2"; return 0; }
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  # The FINAL restore is the last one; the final harvest follows it.
  run bash -c 'tail -2 "$1"' _ "$TEST_TEMP/order2"
  assert_output "$(printf 'restore\nharvest')"
}

@test "relaunch hands the reopened session the modes read before the first exec, never stty sane" {
  rl_setup
  # A stand-in stty writes its arguments with how many execs ran before it.
  stty() {
    echo "$* @$(cat "$HB_EXEC_COUNT" 2>/dev/null || echo 0)" >> "$TEST_TEMP/stty"
    if [ "${1:-}" = -g ]; then echo "500:5:bf:8a3b"; fi
    return 0
  }
  _TERM_DEV="$TEST_TEMP/tty"
  : > "$_TERM_DEV"
  _is_tty() { return 0; }
  # The drain before the reopen opens the controlling terminal by itself.
  # Under the stand-in above no mode of it changes, so on a host that has
  # one (WSL2 through wsl.exe, a developer's own terminal) its read waited
  # for a line for good and its own stty -g counted as a second read. Four
  # CI runs cut the WSL2 shard at this test. The stand-in keeps the drain's
  # save and leaves the terminal alone.
  _ui_drain() { _UI_DRAIN=0; _restore_terminal save; }
  _TERM_MODES=""
  _TERM_MODES_READ=0
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "2"
  # One read, before the first exec. The reset before the reopen and the one
  # at the end put back the modes of that read.
  run grep -c -- "^-g " "$TEST_TEMP/stty"
  assert_output "1"
  run grep -- "^-g " "$TEST_TEMP/stty"
  assert_line --index 0 "-g @0"
  run grep -x -- "500:5:bf:8a3b @1" "$TEST_TEMP/stty"
  assert_output "500:5:bf:8a3b @1"
  run grep -x -- "500:5:bf:8a3b @2" "$TEST_TEMP/stty"
  assert_output "500:5:bf:8a3b @2"
  run grep -c "sane" "$TEST_TEMP/stty"
  assert_output "0"
}

@test "relaunch suppresses the resume dialog on the reopen only" {
  rl_setup
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  # The reopen is transparent: no question in the way, so no hint to answer one.
  refute_output --partial "answer that before you type continue"
  # Line 1 is the original exec. An ordinary launch keeps Claude Code's own
  # resume behaviour, so neither threshold rides on it.
  run sed -n '1p' "$TEST_TEMP/eargv"
  refute_output --partial "CLAUDE_CODE_RESUME_THRESHOLD_MINUTES"
  refute_output --partial "CLAUDE_CODE_RESUME_TOKEN_THRESHOLD"
  # Line 2 is the reopen. Both thresholds, each of which suppresses the dialog
  # on its own, at values no real session reaches.
  run sed -n '2p' "$TEST_TEMP/eargv"
  assert_output --partial "CLAUDE_CODE_RESUME_THRESHOLD_MINUTES=$_HANDOFF_RESUME_THRESHOLD_MIN"
  assert_output --partial "CLAUDE_CODE_RESUME_TOKEN_THRESHOLD=$_HANDOFF_RESUME_TOKEN_THRESHOLD"
  run test "$_HANDOFF_RESUME_THRESHOLD_MIN" -ge 5256000
  assert_success
  run test "$_HANDOFF_RESUME_TOKEN_THRESHOLD" -ge 1000000000
  assert_success
}

@test "relaunch ignores its consumed ticket when the relaunched session returns" {
  rl_setup
  # Same by and at: the relaunch's exec returns 0, the ticket is consumed, one
  # relaunch only.
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "2"
  # A new pair (different by) written on the relaunch: a fresh switch, wait again.
  rm -f "$HB_EXEC_COUNT" "$HB_RUN_DIR"/.handoff.*
  printf '143 ready\n143 ready 99999\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "3"
}

@test "relaunch names the account it landed on when the wait ends unfinished" {
  rl_setup
  HB_TICKET_BY="$(rl_dead_pid)"
  # to == the settled pin (both the shared login): T-landed.
  HB_TICKET_TO="default"
  printf '143 req\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "This conversation did not reopen"
  refute_output --partial "The account switch did not finish"
  # to != the settled pin: T-unfinished.
  rm -f "$HB_EXEC_COUNT" "$HB_RUN_DIR"/.handoff.*
  HB_TICKET_TO="work"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "The account switch did not finish"
  refute_output --partial "This conversation did not reopen"
}

@test "relaunch ends with the box stopped line when the box is gone" {
  rl_setup
  is_running() { return 1; }
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_output --partial "The box stopped during the account switch"
  run cat "$HB_EXEC_COUNT"; assert_output "1"
}

@test "the blank before claude survives a notice printed by the prepare" {
  # The hooks advisory was fixed first, but the account and identity lines
  # print INSIDE the relaunch loop, after that blank, so they became the last
  # line again and the clean-exit reclaim erased them. The invariant now sits
  # at the last moment before the exec.
  mkdir -p "$CLEAT_ACCOUNTS_DIR/work" "$CLEAT_RUN_DIR/test-ctr/auth"
  printf 'last_used\t1\n' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write test-ctr work
  _account_box_ready() { return 1; }   # the box cannot use its account yet
  local LF=$'\n'
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  assert_output --partial "has no account mount"
  # A blank line separates that notice from the session output, so the reclaim
  # erases the blank and the notice stays in the scrollback.
  assert_output --partial "$LF$LF"
  local tail_after_blank="${output##*"$LF$LF"}"
  case "$tail_after_blank" in
    *"Session ended"*) : ;;
    *) printf 'no blank line before the session output\n' >&2; return 1 ;;
  esac
}

# ── The switch of the rm prompt (concept/42, A2) ─────────────────────────────
# With the capability on, the exec that starts claude for a session carries
# Claude Code's own switch, CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1.
# Never docker run and never a settings file. A value the user gave the
# variable himself is left exactly as he gave it.

# The first line of the docker exec that started claude: the one whose
# command is runuser ... bash -c with the clip daemon in it.
_emd_session_line() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "docker exec -it "*"runuser -u coder -- bash -c"*) printf '%s\n' "$line"; return 0 ;;
    esac
  done < "$DOCKER_CALLS"
  return 1
}

@test "even-more-dangerous: the session's exec carries the switch when the capability is on in the global config" {
  local name
  for name in even-more-dangerous unsafe-rm; do
    : > "$DOCKER_CALLS"
    printf '[caps]\n%s\n' "$name" > "$CLEAT_GLOBAL_CONFIG"
    resolve_caps ""
    resolve_env_args ""
    run exec_claude "test-ctr" --dangerously-skip-permissions
    run _emd_session_line
    assert_success
    assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1 "
  done
}

@test "even-more-dangerous: the session's exec carries the switch when the capability comes from --cap" {
  local name
  for name in even-more-dangerous unsafe-rm; do
    : > "$DOCKER_CALLS"
    _CLI_CAPS=()
    parse_global_flags --cap "$name" claude
    resolve_caps ""
    resolve_env_args ""
    run exec_claude "test-ctr" --dangerously-skip-permissions
    run _emd_session_line
    assert_success
    assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1 "
  done
}

# B-41 of round H: the ports of the approved copy open after the session's
# attached marker exists and before the hand-over to Claude Code, once: the
# relaunch after a live account switch opens nothing again.
@test "round H: exec_claude opens the ports of the copy after its marker and before the exec" {
  : > "$DOCKER_CALLS"
  _cfg_open_ports() {
    if ls "$CLEAT_RUN_DIR/test-ctr"/.attached.* > /dev/null 2>&1; then
      printf 'PORTS marker=yes\n' >> "$DOCKER_CALLS"
    else
      printf 'PORTS marker=no\n' >> "$DOCKER_CALLS"
    fi
    return 0
  }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run grep -n 'PORTS\|docker exec -it' "$DOCKER_CALLS"
  assert_line --index 0 --regexp '^[0-9]+:PORTS marker=yes$'
  assert_line --index 1 --regexp '^[0-9]+:.*docker exec -it'
  run grep -c 'PORTS' "$DOCKER_CALLS"
  assert_output "1"
}

@test "even-more-dangerous: with the capability off the session's exec carries the switch off" {
  printf '[caps]\ngit\ndocker\n' > "$CLEAT_GLOBAL_CONFIG"
  resolve_caps ""
  resolve_env_args ""
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _emd_session_line
  assert_success
  assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0 "
  refute_output --partial "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1"
}

# Fix 2 of round H: a box an earlier build created with env on and the switch
# at 1 in the project's .cleat.env holds it in its frozen Config.Env. With
# the capability off the session's exec overrides it with 0.
@test "even-more-dangerous: off, the session's exec turns off a 1 the box was created with" {
  mkdir -p "$TEST_TEMP/proj"
  printf '[caps]\nenv\n' > "$CLEAT_GLOBAL_CONFIG"
  printf 'CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1\n' > "$TEST_TEMP/proj/.cleat.env"
  resolve_caps "$TEST_TEMP/proj" 2>/dev/null
  resolve_env_args "$TEST_TEMP/proj" 2>/dev/null
  mock_docker_inspect_field test-ctr '{{range .Config.Env}}{{println .}}{{end}}' \
    'PATH=/usr/bin\nCLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1'
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _emd_session_line
  assert_success
  assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0 "
  refute_output --partial "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1"
}

@test "even-more-dangerous: the box is created without the switch in its own environment" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  _CLI_CAPS=(even-more-dangerous)
  local cname; cname="$(container_name_for "$TEST_TEMP/project")"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "--name $cname"
  assert_success
  run assert_docker_run_lacks "$cname" "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS"
  assert_success
}

@test "even-more-dangerous: a value of the user's from --env, --env-file or the env files is left as he set it" {
  local how
  for how in cli file global project; do
    : > "$DOCKER_CALLS"
    _CLI_ENVS=() _CLI_ENV_FILES=() _CLI_CAPS=(even-more-dangerous)
    rm -f "$CLEAT_GLOBAL_ENV" "$TEST_TEMP/proj/.cleat.env" "$TEST_TEMP/my.env"
    mkdir -p "$TEST_TEMP/proj"
    case "$how" in
      cli) _CLI_ENVS=(CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0) ;;
      file)
        printf 'CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0\n' > "$TEST_TEMP/my.env"
        _CLI_ENV_FILES=("$TEST_TEMP/my.env") ;;
      global)
        _CLI_CAPS=(even-more-dangerous env)
        mkdir -p "$(dirname "$CLEAT_GLOBAL_ENV")"
        printf 'CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0\n' > "$CLEAT_GLOBAL_ENV" ;;
      project)
        _CLI_CAPS=(even-more-dangerous env)
        printf 'CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0\n' > "$TEST_TEMP/proj/.cleat.env" ;;
    esac
    resolve_caps "$TEST_TEMP/proj" > "$TEST_TEMP/env.err" 2>&1
    resolve_env_args "$TEST_TEMP/proj" >> "$TEST_TEMP/env.err" 2>&1
    run exec_claude "test-ctr" --dangerously-skip-permissions
    run _emd_session_line
    assert_success
    if [[ "$how" == project ]]; then
      # A project env file never sets the switch (fix 1 of round H): its 0 is
      # dropped with the amber line and the capability puts 1 on the exec.
      assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1 "
      refute_output --partial "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0"
      run cat "$TEST_TEMP/env.err"
      assert_output --partial "Not passing CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS from"
      # Round F (F3): the words hold for a value of 0 too, which turns
      # nothing on.
      assert_output --partial "A project sets it only through [caps] even-more-dangerous."
      continue
    fi
    assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0 "
    refute_output --partial "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1"
  done
}

@test "even-more-dangerous: a value the box was created with is left as it is" {
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps ""
  resolve_env_args ""
  mock_docker_inspect_field test-ctr '{{range .Config.Env}}{{println .}}{{end}}' \
    'PATH=/usr/bin\nCLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=0'
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _emd_session_line
  assert_success
  refute_output --partial "CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS"
}

# m-a of the check e2a: a launch read the box's Config.Env for the switch
# twice (the summary and exec_claude), each with an inspect that had no
# bound. One read now serves both, under the bound of the other probes.
@test "even-more-dangerous: a launch reads the box's Config.Env once for the summary and the exec" {
  mkdir -p "$TEST_TEMP/proj"
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps "$TEST_TEMP/proj"
  resolve_env_args "$TEST_TEMP/proj"
  # The wait for the uid remap reads the box's HOST_UID from Config.Env on
  # its own. It is no read of the switch, so it is out of this count.
  _wait_for_coder_remap() { :; }
  : > "$DOCKER_CALLS"
  _print_summary_block "test-ctr" "$TEST_TEMP/proj" >/dev/null 2>&1
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run grep -c '^docker inspect test-ctr --format {{range .Config.Env}}' "$DOCKER_CALLS"
  assert_output "1"
  run _emd_session_line
  assert_success
  assert_output --partial " -e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1 "
}

@test "even-more-dangerous: a read of the box's Config.Env that does not end is bounded and adds nothing" {
  _CLI_CAPS=(even-more-dangerous)
  resolve_caps ""
  resolve_env_args ""
  _EGRESS_PROBE_BOUND_S=1
  # An inspect of the box's environment that never answers. An executable
  # first on the PATH, since the bound runs docker as a program of its own:
  # a shell function of the same name is never met there.
  local hang="$TEST_TEMP/hangbin" real
  real="$(command -v docker)"
  mkdir -p "$hang"
  cat > "$hang/docker" <<STUB
#!/bin/bash
case "\$*" in
  *"{{range .Config.Env}}"*) : > "$TEST_TEMP/env-read"; exec sleep 30 ;;
esac
exec "$real" "\$@"
STUB
  chmod +x "$hang/docker"
  PATH="$hang:$PATH"
  local t0 t1
  t0="$(date +%s)"
  _emd_exec_env test-ctr
  t1="$(date +%s)"
  # The read was made. It was cut at the bound of one second (a margin of
  # four for a loaded machine), never the thirty the stand-in holds.
  run test -e "$TEST_TEMP/env-read"
  assert_success
  run test "$(( t1 - t0 ))" -lt 5
  assert_success
  run printf '%s ' "${_EMD_ENV[@]+"${_EMD_ENV[@]}"}"
  assert_output "-e CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1 "
}

# ── Round S: the id of a conversation is the host's (B-47, N1, N2) ──────────

# The id the recorded exec of claude carries after --session-id, or nothing.
s_exec_sid() {
  local line
  line="$(grep -e ' --session-id ' "$DOCKER_CALLS" | tail -n 1)" || line=""
  case "$line" in *" --session-id "*) line="${line#* --session-id }"; printf '%s' "${line%% *}" ;; esac
}

@test "session id: a new conversation gets --session-id with a lower-case version 4 uuid the host made" {
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  run s_exec_sid
  assert_output --regexp '^[0123456789abcdef]{8}-[0123456789abcdef]{4}-4[0123456789abcdef]{3}-[89ab][0123456789abcdef]{3}-[0123456789abcdef]{12}$'
}

@test "session id: four runs carry four different ids" {
  local i ids=""
  for i in 1 2 3 4; do
    : > "$DOCKER_CALLS"
    run exec_claude "test-ctr" --dangerously-skip-permissions
    ids="${ids}$(s_exec_sid)"$'\n'
  done
  run bash -c 'printf "%s" "$1" | grep -c .' _ "$ids"
  assert_output "4"
  run bash -c 'printf "%s" "$1" | sort -u | grep -c .' _ "$ids"
  assert_output "4"
}

@test "session id: a resume and the --continue fallback carry no --session-id" {
  run exec_claude "test-ctr" --dangerously-skip-permissions --resume 11111111-1111-4111-8111-111111111111
  assert_success
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
  run assert_docker_exec_has "--resume 11111111-1111-4111-8111-111111111111"
  assert_success
  : > "$DOCKER_CALLS"
  run exec_claude "test-ctr" --dangerously-skip-permissions --continue
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
}

@test "session id: a random source that answers upper case, short or junk passes no flag and never an empty one" {
  od() { printf ' 0A 1B 2C 3D 4E 5F 60 71 82 93 A4 B5 C6 D7 E8 F9\n'; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
  : > "$DOCKER_CALLS"
  od() { printf ' 0a 1b 2c\n'; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
  : > "$DOCKER_CALLS"
  od() { printf ' zz 1b 2c 3d 4e 5f 60 71 82 93 a4 b5 c6 d7 e8 f9\n'; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
  : > "$DOCKER_CALLS"
  od() { return 1; }
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run grep -c -- "--session-id" "$DOCKER_CALLS"
  assert_output "0"
  run assert_docker_exec_has "--dangerously-skip-permissions"
  assert_success
}

@test "session id: the version and variant nibbles are set from any random bytes" {
  od() { printf ' ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff ff\n'; }
  run _session_new_id
  assert_output "ffffffff-ffff-4fff-bfff-ffffffffffff"
  od() { printf ' 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00\n'; }
  run _session_new_id
  assert_output "00000000-0000-4000-8000-000000000000"
}

@test "session id: a new conversation keeps its exec id, so a live switch can still reopen it" {
  rl_setup
  printf '0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run sed -n '1p' "$TEST_TEMP/eargv"
  assert_output --partial "--session-id "
  run sed -n '1p' "$TEST_TEMP/eids"
  refute_output ""
  run _exec_claude_argv_relaunchable --dangerously-skip-permissions --session-id 11111111-1111-4111-8111-111111111111
  assert_success
  run _exec_claude_argv_relaunchable --dangerously-skip-permissions --session-id ""
  assert_failure
  run _exec_claude_argv_relaunchable --dangerously-skip-permissions --session-id 11111111-1111-4111-8111-111111111111 --resume 11111111-1111-4111-8111-111111111111
  assert_failure
}

@test "session id: the relaunch after a live switch is a --resume and never runs --session-id again" {
  rl_setup
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$HB_EXEC_COUNT"; assert_output "2"
  run sed -n '1p' "$TEST_TEMP/eargv"
  assert_output --partial "--session-id "
  run sed -n '2p' "$TEST_TEMP/eargv"
  assert_output --partial "--resume $SID"
  refute_output --partial "--session-id"
}

# ── Round S: the line at the end of a session names its conversation ───────
# (B-48, B-49, D4 of the round). The host's id is fixed by a stand-in for the
# random source, so the transcript the box would write can be planted.

s_end_setup() {
  load "../lib/egress_fixtures"
  S_ID="3f2a9c1e-0000-4000-8000-000000000001"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"; _BOX=main
  mkdir -p "$_RESOLVED_PROJECT"
  S_DIR="$(_sessions_key_dir "$_RESOLVED_PROJECT" main)"; mkdir -p "$S_DIR"
  _session_new_id() { printf '%s' "$S_ID"; }
}
s_conv() { printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$1"; }

@test "session end: a clean end names the conversation with cleat resume --id" {
  s_end_setup
  s_conv "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e"
}

@test "session end: a session with no message, a transcript with no conversation or a link names no command" {
  s_end_setup
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended with no conversation to resume."
  refute_output --partial "--id"
  printf '{"type":"custom-title","customTitle":"x"}\n' > "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended with no conversation to resume."
  rm -f "$S_DIR/$S_ID.jsonl"
  s_conv "$TEST_TEMP/elsewhere.jsonl"
  ln -s "$TEST_TEMP/elsewhere.jsonl" "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended with no conversation to resume."
  refute_output --partial "--id"
}

@test "session end: the --continue fallback keeps the bare cleat resume" {
  s_end_setup
  run exec_claude "test-ctr" --dangerously-skip-permissions --continue
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume"
}

@test "session end: Ctrl-C and a crash print the command too but not without a conversation" {
  s_end_setup
  export DOCKER_EXIT_CODE=130
  run exec_claude "test-ctr" --dangerously-skip-permissions
  refute_output --partial "Resume with"
  s_conv "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ▸ Resume with: cleat resume --id 3f2a9c1e"
  refute_output --partial "Session ended"
  export DOCKER_EXIT_CODE=42
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ! Claude exited with code 42"
  assert_line "  ▸ Resume with: cleat resume --id 3f2a9c1e"
  run bash -c 'printf "%s\n" "$1" | sed -n "/Claude exited/,\$p" | grep -c "Resume with"' _ "$output"
  assert_output "1"
}

@test "session end: a transcript sharing the first 8 characters gives the id a ninth" {
  s_end_setup
  s_conv "$S_DIR/$S_ID.jsonl"
  s_conv "$S_DIR/3f2a9c1e-1111-4111-8111-111111111111.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e-0"
}

@test "session end: a box name of 20 characters puts the command on a row of its own" {
  s_end_setup
  _BOX="feature-checkout-v20"
  S_DIR="$(_sessions_key_dir "$_RESOLVED_PROJECT" "$_BOX")"; mkdir -p "$S_DIR"
  s_conv "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with:"
  assert_line "    cleat resume feature-checkout-v20 --id 3f2a9c1e"
  # 19 characters still fit on the one line of 78 columns.
  _BOX="feature-checkout-v2"
  S_DIR="$(_sessions_key_dir "$_RESOLVED_PROJECT" "$_BOX")"; mkdir -p "$S_DIR"
  s_conv "$S_DIR/$S_ID.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume feature-checkout-v2 --id 3f2a9c1e"
}

@test "session end: a T line of the live switch names the conversation that did not reopen" {
  rl_setup
  _session_new_id() { printf '%s' "$SID"; }
  load "../lib/egress_fixtures"
  is_running() { return 1; }
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ! The box stopped during the account switch."
  assert_line "    Resume with: cleat resume --id d7b73579"
}

# ── Round S: the marker of a session names its conversation and terminal ──
# (B-52). The exec of claude copies the marker as it stands while the
# session runs.
s_marker_exec_script() {
  cat > "$TEST_TEMP/mexec.sh" <<SH
#!/usr/bin/env bash
case "\$*" in *clip-daemon*) : ;; *) exit 0 ;; esac
n=\$(cat "$TEST_TEMP/mn" 2>/dev/null || echo 0); n=\$((n+1)); printf '%s' "\$n" > "$TEST_TEMP/mn"
cat "$CLEAT_RUN_DIR"/test-ctr/.attached.* > "$TEST_TEMP/marker.\$n" 2>/dev/null
exit 0
SH
  chmod +x "$TEST_TEMP/mexec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/mexec.sh"
}

@test "marker: a session's marker gains the conversation and the terminal after its first two lines" {
  _session_new_id() { printf '3f2a9c1e-0000-4000-8000-000000000001'; }
  _session_tty() { printf '/dev/pts/7'; }
  s_marker_exec_script
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  run sed -n '3,4p' "$TEST_TEMP/marker.1"
  assert_output $'sid=3f2a9c1e-0000-4000-8000-000000000001\ntty=/dev/pts/7'
  run sed -n '1p' "$TEST_TEMP/marker.1"
  assert_output "kind=claude exec="
  run _handoff_marker_read "$TEST_TEMP/marker.1"
  assert_success
  run _marker_gen "$TEST_TEMP/marker.1"
  assert_output "$_HELPER_GEN"
}

@test "marker: the relaunch after a live switch writes the marker again with the conversation it resumes" {
  rl_setup
  _session_tty() { printf '/dev/ttys004'; }
  # The fixture copies the marker before it answers each exec of claude. The
  # text sed adds ends in a newline of its own: BSD sed writes the text as it
  # stands, so without one the next line of the fixture followed on the same
  # line, the count of execs stayed at 1 and the plan never moved on.
  sed -i.bak '/^case .*clip-daemon/a\
cat "$HB_RUN_DIR"/.attached.* >> "$HB_RUN_DIR/../markers.log" 2>/dev/null; echo --- >> "$HB_RUN_DIR/../markers.log"
' "$TEST_TEMP/exec.sh"
  printf '143 ready\n0\n' > "$HB_PLAN"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  # Two execs and no more: the one that ends in the switch and the relaunch.
  run cat "$HB_EXEC_COUNT"
  assert_output "2"
  run grep -c "^sid=$SID$" "$HB_RUN_DIR/../markers.log"
  assert_output "1"
  run grep -c "^tty=/dev/ttys004$" "$HB_RUN_DIR/../markers.log"
  assert_output "2"
}

@test "marker: the terminal is kept only as a short /dev/ path of plain characters" {
  tty() { printf '/dev/ttys004\n'; }
  run _session_tty
  assert_output "/dev/ttys004"
  tty() { printf '/dev/pts/12\n'; }
  run _session_tty
  assert_output "/dev/pts/12"
  tty() { printf '/dev/tty\033]0;x\n'; }
  run _session_tty
  assert_output ""
  tty() { printf '/dev/%s\n' "$(printf 'a%.0s' $(seq 1 60))"; }
  run _session_tty
  assert_output ""
  tty() { printf 'not a tty\n'; return 1; }
  run _session_tty
  assert_output ""
  tty() { printf '/tmp/pts/1\n'; }
  run _session_tty
  assert_output ""
}

# ── Round S: the end follows /clear through Cleat's own hook (N3, N4) ──────
# The stand-in of the box writes the hook's file while the session runs, in
# the name the exec carries, as Claude Code's hook would after a /clear.
s_hook_plant() {                         # <what>
  cat > "$TEST_TEMP/hexec.sh" <<SH
#!/usr/bin/env bash
case "\$*" in *clip-daemon*) : ;; *) exit 0 ;; esac
n=""
for a in "\$@"; do case "\$a" in CLEAT_SESSION_FILE=*) n="\${a##*/}" ;; esac; done
printf '%s\n' "\$n" > "$TEST_TEMP/hook-name"
[ -n "\$n" ] || exit 0
f="$CLEAT_RUN_DIR/test-ctr/clip/\$n"
case "$1" in
  id)     printf '%s\n' "$S_CLEAR" > "\$f" ;;
  link)   printf '%s\n' "$S_CLEAR" > "$TEST_TEMP/target"; ln -s "$TEST_TEMP/target" "\$f" ;;
  fifo)   mkfifo "\$f" ;;
  long)   { printf '%s\n' "$S_CLEAR"; printf 'x%.0s' \$(seq 1 200); } > "\$f" ;;
  junk)   printf 'not-a-uuid\n' > "\$f" ;;
  upper)  printf '%s\n' "$S_CLEAR" | tr 'abcdef' 'ABCDEF' > "\$f" ;;
  other)  printf '%s\n' "$S_CLEAR" > "$CLEAT_RUN_DIR/test-ctr/clip/.session.1" ;;
esac
exit 0
SH
  chmod +x "$TEST_TEMP/hexec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/hexec.sh"
}

@test "session hook: the end names the conversation the hook says the terminal moved to" {
  s_end_setup
  S_CLEAR="172949ed-5c3d-450c-88ec-3e843a475843"
  s_conv "$S_DIR/$S_ID.jsonl"
  s_conv "$S_DIR/$S_CLEAR.jsonl"
  s_hook_plant id
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_success
  local out="$output"
  run _plain "$out"
  assert_line "  ✔ Session ended. Resume with: cleat resume --id 172949ed"
  run cat "$TEST_TEMP/hook-name"
  assert_output ".session.$$"
  run assert_docker_exec_has "CLEAT_SESSION_FILE=/tmp/cleat-clip/.session.$$"
  assert_success
  # The file is gone after the end.
  run test -e "$CLEAT_RUN_DIR/test-ctr/clip/.session.$$"
  assert_failure
}

@test "session hook: a link, a FIFO, a long file, junk, upper case or a uuid with no transcript falls back to the host's id" {
  s_end_setup
  S_CLEAR="172949ed-5c3d-450c-88ec-3e843a475843"
  s_conv "$S_DIR/$S_ID.jsonl"
  local what
  for what in link fifo long junk upper; do
    s_conv "$S_DIR/$S_CLEAR.jsonl"
    s_hook_plant "$what"
    run exec_claude "test-ctr" --dangerously-skip-permissions
    assert_success
    run _plain "$output"
    assert_line "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e"
    rm -rf "$CLEAT_RUN_DIR/test-ctr/clip/.session."* "$TEST_TEMP/target"
  done
  # A uuid of the right shape whose transcript is not there.
  rm -f "$S_DIR/$S_CLEAR.jsonl"
  s_hook_plant id
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e"
}

@test "session hook: two terminals of one box keep two files, a session reads only its own" {
  s_end_setup
  S_CLEAR="172949ed-5c3d-450c-88ec-3e843a475843"
  s_conv "$S_DIR/$S_ID.jsonl"
  s_conv "$S_DIR/$S_CLEAR.jsonl"
  s_hook_plant other
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run _plain "$output"
  assert_line "  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e"
  # Two processes of cleat name two files.
  sed 's/^set -euo pipefail$/:/' "$PROJECT_ROOT/bin/cleat" > "$TEST_TEMP/hk-src.bash"
  local a b
  a="$(bash -c 'source "$1" >/dev/null 2>&1; _session_hook_file box' _ "$TEST_TEMP/hk-src.bash")"
  b="$(bash -c 'source "$1" >/dev/null 2>&1; _session_hook_file box' _ "$TEST_TEMP/hk-src.bash")"
  run test "$a" != "$b"
  assert_success
}

# ── The heal of .cleat.work/.gitignore (B4, round K) ────────────────────────
# _WORK_HEAL_SH runs inside the box before claude. Here it runs alone, with
# /workspace replaced by a scratch folder: a .gitignore of * where the folder
# exists and has none. Nothing is written, followed or said anywhere else.

# It runs from an empty folder of the test, never from the checkout, so a heal
# that writes by a relative name cannot leave a file in the repository.
_heal_in() {                             # <root>
  mkdir -p "$TEST_TEMP/healwd"
  ( cd "$TEST_TEMP/healwd" && _portable_timeout 10 bash -c "${_WORK_HEAL_SH//\/workspace/$1}" )
}

@test "work heal: a .cleat.work with no .gitignore gets one holding * with nothing said" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work/main"
  run _heal_in "$r"
  assert_success
  assert_output ""
  run cat "$r/.cleat.work/.gitignore"
  assert_output "*"
}

@test "work heal: no folder, nothing made" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r"
  run _heal_in "$r"
  assert_output ""
  run test -e "$r/.cleat.work"
  assert_failure
}

@test "work heal: a .gitignore of the folder keeps its bytes" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work"
  printf 'mine\n!keep\n' > "$r/.cleat.work/.gitignore"
  run _heal_in "$r"
  assert_output ""
  run cat "$r/.cleat.work/.gitignore"
  assert_output $'mine\n!keep'
}

@test "work heal: a link named .gitignore is never written through, dangling or not" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work" "$TEST_TEMP/outside"
  ln -s "$TEST_TEMP/outside/made" "$r/.cleat.work/.gitignore"
  run _heal_in "$r"
  assert_output ""
  run test -e "$TEST_TEMP/outside/made"
  assert_failure
  rm -f "$r/.cleat.work/.gitignore"
  printf 'host bytes\n' > "$TEST_TEMP/outside/file"
  ln -s "$TEST_TEMP/outside/file" "$r/.cleat.work/.gitignore"
  run _heal_in "$r"
  assert_output ""
  run cat "$TEST_TEMP/outside/file"
  assert_output "host bytes"
}

@test "work heal: a link named .cleat.work is never written through" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r" "$TEST_TEMP/outside"
  ln -s "$TEST_TEMP/outside" "$r/.cleat.work"
  run _heal_in "$r"
  assert_output ""
  run test -e "$TEST_TEMP/outside/.gitignore"
  assert_failure
}

# The swap a box can make while the heal runs, made to land every time. The
# heal runs with a stand-in defined before it in the same shell: one for cd
# (the swap lands as the heal enters the folder) and one for [ (it lands at
# the heal's last look before its write, at the test of a name .gitignore).
# Each swap moves the folder aside and puts a link to a folder outside in
# its place. A heal that writes by a path through the folder's name writes
# outside.
_heal_swap() {                           # <root> cd|look
  local r="$1" sw
  mkdir -p "$TEST_TEMP/healwd" "$TEST_TEMP/outside"
  sw="_sw() { [ -e '$TEST_TEMP/swapped' ] && return 0; : > '$TEST_TEMP/swapped'; mv '$r/.cleat.work' '$r/.cleat.work.orig'; ln -s '$TEST_TEMP/outside' '$r/.cleat.work'; }"
  if [ "$2" = cd ]; then
    sw="$sw
cd() { case \"\${*}\" in *'$r/.cleat.work') _sw ;; esac; builtin cd \"\$@\"; }"
  else
    sw="$sw
[() { case \"\${*}\" in *.gitignore' ]') _sw ;; esac; builtin [ \"\$@\"; }"
  fi
  ( cd "$TEST_TEMP/healwd" && _portable_timeout 10 bash -c "$sw
${_WORK_HEAL_SH//\/workspace/$r}" )
}

@test "work heal: a folder swapped for a link as the heal enters it is never written through" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work"
  run _heal_swap "$r" cd
  assert_output ""
  run test -e "$TEST_TEMP/swapped"
  assert_success
  run ls -A "$TEST_TEMP/outside"
  assert_output ""
  run ls -A "$TEST_TEMP/healwd"
  assert_output ""
}

@test "work heal: a folder swapped for a link after the heal looked at it is never written through" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work"
  run _heal_swap "$r" look
  assert_output ""
  run test -e "$TEST_TEMP/swapped"
  assert_success
  run ls -A "$TEST_TEMP/outside"
  assert_output ""
  # The write landed in the folder the heal stood in.
  run cat "$r/.cleat.work.orig/.gitignore"
  assert_output "*"
}

@test "work heal: a FIFO named .gitignore is never opened" {
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work"
  mkfifo "$r/.cleat.work/.gitignore"
  run _heal_in "$r"
  assert_success
  assert_output ""
  run test -p "$r/.cleat.work/.gitignore"
  assert_success
}

@test "work heal: a folder it cannot write is left as it is, with nothing said" {
  [ "$(id -u)" != 0 ] || skip "the superuser writes into a read-only folder"
  local r="$TEST_TEMP/ws"
  mkdir -p "$r/.cleat.work"
  chmod 555 "$r/.cleat.work"
  run _heal_in "$r"
  chmod 755 "$r/.cleat.work"
  assert_output ""
  run test -e "$r/.cleat.work/.gitignore"
  assert_failure
}

@test "work heal: it rides the exec of a Claude session, before claude starts" {
  run exec_claude "test-ctr" --dangerously-skip-permissions
  run assert_docker_exec_has 'w=/workspace/.cleat.work'
  assert_success
  run assert_docker_exec_has 'set -C && printf "*\n" > .gitignore ) 2>/dev/null'
  assert_success
  run awk '/set -C && printf/ { h = NR } /^ *claude "[$]@"$/ { c = NR } END { exit !(h && c && h < c) }' "$DOCKER_CALLS"
  assert_success
}

@test "work heal: a box named work reads .cleat.work.env and takes a .cleat.work folder for no box file" {
  local p="$TEST_TEMP/project"
  mkdir -p "$p/.cleat.work/main"
  run _warn_legacy_box_file "$p" work
  assert_output ""
  printf 'A=1\n' > "$p/.cleat.work.env"
  run _project_env_file "$p" work
  assert_output "$p/.cleat.work.env"
}

@test "hook copy: a session whose bridge reads the host's own hooks is named as one from before the update" {
  local rd="$CLEAT_RUN_DIR/test-ctr" pid
  mkdir -p "$rd"
  _host_open_cmd() { echo ""; }
  sleep 60 >/dev/null 2>&1 3>&- &
  pid=$!
  printf 'kind=claude exec=\ngen=1\n' > "$rd/.attached.$pid"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  assert_success
  assert_output --partial "A session of this box from before the update still runs: end it."
}
