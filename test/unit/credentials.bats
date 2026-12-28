#!/usr/bin/env bats
# ── macOS Keychain → box OAuth credential bridge ──────────────────────────────
#
# macOS keeps Claude Code's OAuth login in the login Keychain, NOT in
# ~/.claude/.credentials.json. The box only sees the mounted ~/.claude dir, so a
# freshly-auth'd host still re-prompted inside the box ("Auth shared" was a lie
# on macOS). _seed_macos_credentials materializes the Keychain blob into the
# file Claude reads on Linux, but only when the box has no token yet (never
# clobbering a fresher in-box token, and never running on Linux hosts where the
# file already exists). See bin/cleat (_is_macos / _macos_keychain_credentials /
# _seed_macos_credentials).
load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli
  CRED="${HOME}/.claude/.credentials.json"
  # A realistic credential blob (we treat it opaquely, written verbatim).
  BLOB='{"claudeAiOauth":{"accessToken":"sk-ant-oat01-abc","refreshToken":"rt-xyz","expiresAt":1234567890,"scopes":["user:inference"],"subscriptionType":"max"}}'
  # The cases of the seed below look at the file of the host's Claude folder,
  # which gets the rule while a box that mounts that folder exists. The same
  # rule at the boxes' own login folder has its cases at the end.
  _old_box_exists() { return 0; }
  STORE="$CLEAT_LOGIN_DIR/.credentials.json"
  MARK="$CLEAT_STATE_DIR/login-copied"
}
teardown() { _common_teardown; }

# ── _is_macos ─────────────────────────────────────────────────────────────────
# Two signals: OSTYPE or `uname -s`. These tests override `uname` so they assert
# the same result on a Linux OR a macOS CI host (the real macOS runner's uname is
# Darwin, which would otherwise leak into the "false" case).

@test "is_macos: true under a darwin OSTYPE (OSTYPE signal alone, regardless of host)" {
  uname() { echo "Linux"; }   # prove OSTYPE alone is enough; don't rely on the host
  OSTYPE="darwin24"
  run _is_macos
  assert_success
}

@test "is_macos: true via the uname fallback when OSTYPE is not darwin" {
  uname() { echo "Darwin"; }
  OSTYPE="linux-gnu"
  run _is_macos
  assert_success
}

@test "is_macos: false when neither OSTYPE nor uname is darwin" {
  uname() { echo "Linux"; }   # host-independent; a macOS runner's uname must not leak in
  OSTYPE="linux-gnu"
  run _is_macos
  assert_failure
}

# ── _macos_keychain_credentials ──────────────────────────────────────────────

@test "keychain: reads the blob from the primary service name" {
  local bin="$TEST_TEMP/kc-bin"; mkdir -p "$bin"
  cat > "$bin/security" <<EOF
#!/usr/bin/env bash
# Emit the blob only for the primary service; fail otherwise.
if [[ "\$*" == *"Claude Code-credentials"* ]]; then printf '%s' '$BLOB'; exit 0; fi
exit 44
EOF
  chmod +x "$bin/security"
  PATH="$bin:$PATH" run _macos_keychain_credentials
  assert_success
  assert_output "$BLOB"
}

@test "keychain: falls back to the legacy 'Claude Code' service name" {
  local bin="$TEST_TEMP/kc-bin"; mkdir -p "$bin"
  cat > "$bin/security" <<EOF
#!/usr/bin/env bash
# Primary fails (errSecItemNotFound); only the legacy name has it.
if [[ "\$*" == *"Claude Code-credentials"* ]]; then exit 44; fi
if [[ "\$*" == *"Claude Code"* ]]; then printf '%s' '$BLOB'; exit 0; fi
exit 44
EOF
  chmod +x "$bin/security"
  PATH="$bin:$PATH" run _macos_keychain_credentials
  assert_success
  assert_output "$BLOB"
}

@test "keychain: returns failure when security is absent" {
  # No `security` on PATH (Linux test host) → command -v guard fails.
  run _macos_keychain_credentials
  assert_failure
}

@test "keychain: returns failure when the item is not found (empty output)" {
  local bin="$TEST_TEMP/kc-bin"; mkdir -p "$bin"
  printf '#!/usr/bin/env bash\nexit 44\n' > "$bin/security"
  chmod +x "$bin/security"
  PATH="$bin:$PATH" run _macos_keychain_credentials
  assert_failure
}

# ── _seed_macos_credentials ──────────────────────────────────────────────────

@test "credentials: the keychain is read under the locale of the user" {
  utf8_type
  local how
  for how in LANG LC_ALL; do
    # Nothing under the first service, a made-up text under the second.
    locale_teller "$TEST_TEMP/$how/bin/security" "$TEST_TEMP/$how/told" \
      'case "$*" in *"Claude Code-credentials"*) exit 44 ;; esac
printf "a made-up text"'
    run eval 'PATH="$TEST_TEMP/$how/bin:$PATH"; user_locale_start "$how"; _macos_keychain_credentials'
    assert_success
    assert_output "a made-up text"
    run cat "$TEST_TEMP/$how/told"
    assert_output "$how=$UTF8_TYPE
---
$how=$UTF8_TYPE
---"
  done
}

@test "seed: writes the keychain blob into ~/.claude/.credentials.json on macOS" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }
  rm -f "$CRED"
  _seed_macos_credentials
  [[ -f "$CRED" ]] || { echo "creds file not created"; return 1; }
  run cat "$CRED"
  assert_output "$BLOB"
  [[ "$_SEEDED_CREDS" == "1" ]] || { echo "_SEEDED_CREDS not set"; return 1; }
}

@test "seed: the written creds file is mode 600 (token must not be world-readable)" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }
  rm -f "$CRED"
  _seed_macos_credentials
  local mode
  mode="$(stat -c '%a' "$CRED" 2>/dev/null || stat -f '%Lp' "$CRED" 2>/dev/null)"
  assert_equal "$mode" "600"
}

@test "seed: never clobbers an existing, still-valid in-box token (even if the Keychain is fresher)" {
  _is_macos() { return 0; }
  # In-box token is still VALID; the Keychain's is even fresher. The box refreshes
  # its own long-lived token (concept/23), so a valid file is never overwritten.
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"KC-EVEN-FRESHER","expiresAt":9000000000}}'; }
  mkdir -p "${HOME}/.claude"
  printf '%s' '{"claudeAiOauth":{"accessToken":"IN-BOX-VALID","expiresAt":5000000000}}' > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials   # now_ms 2e9: file (5e9) valid, kc (9e9) fresher
  run cat "$CRED"
  assert_output --partial "IN-BOX-VALID"
  refute_output --partial "KC-EVEN-FRESHER"
}

@test "seed: no-op off macOS (Linux keeps its existing dir-mounted creds file)" {
  _is_macos() { return 1; }
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }   # would be used if it ran
  rm -f "$CRED"
  _seed_macos_credentials
  [[ ! -f "$CRED" ]] || { echo "must not write a creds file off macOS"; return 1; }
}

@test "seed: silent no-op when the keychain has nothing" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { return 1; }
  rm -f "$CRED"
  run _seed_macos_credentials
  assert_success
  [[ ! -f "$CRED" ]] || { echo "must not create an empty creds file"; return 1; }
}

@test "seed: refuses to write a non-JSON-object blob (never poison the creds file)" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { printf '%s' 'errSecInteractionNotAllowed'; }
  rm -f "$CRED"
  _seed_macos_credentials
  [[ ! -f "$CRED" ]] || { echo "wrote a non-JSON creds file"; return 1; }
}

@test "seed: leaves no .tmp file behind on the reject path" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { printf '%s' 'not json'; }
  rm -f "$CRED"
  mkdir -p "$HOME/.claude"
  local before
  before="$(ls -A "$HOME/.claude")"
  _seed_macos_credentials
  run bash -c "ls ${HOME}/.claude/.credentials.json.tmp.* 2>/dev/null | wc -l | tr -d ' '"
  assert_output "0"
  # The login is staged outside every mount now, so ~/.claude alone proves
  # nothing: the stage has to be gone too.
  run ls -A "$HOME/.claude"
  assert_output "$before"
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
}

# ── _oauth_expires_at ────────────────────────────────────────────────────────

@test "oauth_expires_at: extracts the ms epoch from a credential blob" {
  local r
  r="$(printf '%s' '{"claudeAiOauth":{"accessToken":"x","expiresAt":1719000000000,"scopes":["a"]}}' | _oauth_expires_at)"
  assert_equal "$r" "1719000000000"
}

@test "oauth_expires_at: empty when there is no expiresAt" {
  local r
  r="$(printf '%s' '{"claudeAiOauth":{"accessToken":"x"}}' | _oauth_expires_at)"
  assert_equal "$r" ""
}

# ── _seed_macos_credentials: expiresAt-aware re-seed (host re-login propagation) ─
# A host re-login rotates the Keychain token and invalidates the file's now-stale
# refresh token. A freshly-created box that has never refreshed reads that dead
# token and drops to an interactive LOGIN. The re-seed closes that gap WITHOUT
# ever clobbering a still-valid (possibly fresher) in-box token. now is pinned
# via _CLEAT_NOW_S (=2,000,000 s -> now_ms 2,000,000,000).

@test "seed: re-seeds when the file token is EXPIRED and the Keychain has a fresher one" {
  _is_macos() { return 0; }
  EXPIRED='{"claudeAiOauth":{"accessToken":"STALE-FILE","expiresAt":1000000000}}'
  FRESH='{"claudeAiOauth":{"accessToken":"FRESH-KC","refreshToken":"new","expiresAt":3000000000}}'
  _macos_keychain_credentials() { printf '%s' "$FRESH"; }
  mkdir -p "${HOME}/.claude"
  printf '%s' "$EXPIRED" > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "FRESH-KC"
  refute_output --partial "STALE-FILE"
  [[ "$_SEEDED_CREDS" == "1" ]] || { echo "_SEEDED_CREDS not set on re-seed"; return 1; }
}

@test "seed: does NOT clobber an expired file when the Keychain token is older" {
  _is_macos() { return 0; }
  EXPIRED='{"claudeAiOauth":{"accessToken":"STALE-FILE","expiresAt":1500000000}}'
  OLDER_KC='{"claudeAiOauth":{"accessToken":"OLDER-KC","expiresAt":1200000000}}'
  _macos_keychain_credentials() { printf '%s' "$OLDER_KC"; }
  mkdir -p "${HOME}/.claude"
  printf '%s' "$EXPIRED" > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "STALE-FILE"
  refute_output --partial "OLDER-KC"
}

@test "seed: does NOT re-seed from a Keychain token that is itself expired" {
  _is_macos() { return 0; }
  EXPIRED='{"claudeAiOauth":{"accessToken":"STALE-FILE","expiresAt":1000000000}}'
  NEWER_BUT_EXPIRED='{"claudeAiOauth":{"accessToken":"KC-EXPIRED","expiresAt":1800000000}}'
  _macos_keychain_credentials() { printf '%s' "$NEWER_BUT_EXPIRED"; }
  mkdir -p "${HOME}/.claude"
  printf '%s' "$EXPIRED" > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "STALE-FILE"
  refute_output --partial "KC-EXPIRED"
}

@test "seed: keeps the file when the Keychain blob has no parseable expiry" {
  _is_macos() { return 0; }
  EXPIRED='{"claudeAiOauth":{"accessToken":"STALE-FILE","expiresAt":1000000000}}'
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"NOEXP-KC"}}'; }
  mkdir -p "${HOME}/.claude"
  printf '%s' "$EXPIRED" > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "STALE-FILE"
  refute_output --partial "NOEXP-KC"
}

@test "seed: keeps a file token that has no parseable expiry (cannot prove it stale)" {
  _is_macos() { return 0; }
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }
  mkdir -p "${HOME}/.claude"
  printf '%s' '{"claudeAiOauth":{"accessToken":"NOEXP-FILE"}}' > "$CRED"
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "NOEXP-FILE"
  refute_output --partial "sk-ant-oat01-abc"
}

# ── claudeAiOauth scoping: MCP logins share the credentials file ─────────────
# Claude Code 2.1.270 keeps MCP server logins in the same file under mcpOAuth,
# each with its own accessToken, refreshToken and expiresAt. It writes that key
# AFTER claudeAiOauth once an MCP login follows a Claude login. Only the Claude
# login's own expiry may drive a decision. Shaped like Claude's bytes: compact,
# the login's fields in its own order and a nested discoveryState in the MCP
# entry. $1 = cm (login first) or mc, $2 = claudeAiOauth.expiresAt, $3 = MCP.
_claude_written_cred() {
  local c m
  c='"claudeAiOauth":{"accessToken":"sk-ant-oat01-FAKE","refreshToken":"sk-ant-ort01-FAKE","expiresAt":'"$2"',"scopes":["user:inference","user:profile"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}'
  m='"mcpOAuth":{"labmcp|cda6d80a97111f6e":{"serverName":"labmcp","serverUrl":"http://127.0.0.1:36963/mcp","accessToken":"FAKE-MCP-at","discoveryState":{"authorizationServerUrl":"http://127.0.0.1:36963","oauthMetadataFound":true},"clientId":"lab-mcp-client","refreshToken":"FAKE-MCP-rt","expiresAt":'"$3"',"scope":"read"}}'
  if [[ "$1" == cm ]]; then printf '{%s,%s}' "$c" "$m"; else printf '{%s,%s}' "$m" "$c"; fi
}

@test "oauth_expires_at: reads the Claude login whichever side of mcpOAuth it is written, with or without jq" {
  local mode order r pretty
  # The pretty form is what `jq .` or an editor leaves, here with CRLF line
  # ends. Line breaks are only ever whitespace between JSON tokens.
  pretty="$(printf '{\r\n  "claudeAiOauth": {\r\n    "accessToken": "sk-ant-oat01-FAKE",\r\n    "expiresAt": 1789028800000,\r\n    "scopes": [\r\n      "user:inference"\r\n    ]\r\n  },\r\n  "mcpOAuth": {\r\n    "labmcp|cda6d80a97111f6e": {\r\n      "discoveryState": {\r\n        "oauthMetadataFound": true\r\n      },\r\n      "expiresAt": 1789086400000\r\n    }\r\n  }\r\n}\r\n')"
  for mode in jq nojq; do
    [[ "$mode" == nojq ]] && _hide_jq
    for order in cm mc; do
      r="$(_claude_written_cred "$order" 1789028800000 1789086400000 | _oauth_expires_at)"
      assert_equal "$mode $order $r" "$mode $order 1789028800000"
    done
    r="$(printf '%s' "$pretty" | _oauth_expires_at)"
    assert_equal "$mode pretty $r" "$mode pretty 1789028800000"
  done
}

@test "oauth_expires_at: empty when the Claude login cannot be isolated" {
  # Empty is the keep-safe answer: the seed keeps the file and a harvest reads
  # 0, which never counts as newer. Guessing here is how the MCP expiry got in.
  local j r
  for j in \
    '{"expiresAt":1789028800000}' \
    '{"mcpOAuth":{"s":{"expiresAt":1789028800000}}}' \
    '{"claudeAiOauth":{"expiresAt":1789028800000,"extra":{"x":1}}}' \
    '{"claudeAiOauth":{"expiresAt":1},"other":{"claudeAiOauth":{"expiresAt":1789028800000}}}' \
    '{"claudeAiOauth":{"expiresAt":1,"expiresAt":1789028800000}}' \
    '{"claudeAiOauth":{"expiresAt":1.789e12}}' \
    '{"claudeAiOauth":{"expiresAt":"1789028800000"}}' \
    '{"claudeAiOauth":"expiresAt"}' \
    '{"claudeAiOauth":{"expiresAt":01789028800000}}' \
    '{"claudeAiOauth":{"expiresAt":1789028800000000}}'; do
    r="$(printf '%s' "$j" | _oauth_expires_at)"
    assert_equal "$j -> $r" "$j -> "
  done
  # The edges of the integer rule still read. 15 digits is allowed. A login
  # Claude blanked to 0 after invalid_grant has to read as expired and not as
  # unknown.
  r="$(printf '%s' '{"claudeAiOauth":{"expiresAt":178902880000000}}' | _oauth_expires_at)"
  assert_equal "$r" "178902880000000"
  r="$(printf '%s' '{"claudeAiOauth":{"expiresAt":0}}' | _oauth_expires_at)"
  assert_equal "$r" "0"
}

@test "json_flat_object: prints the login object alone or nothing when the key is ambiguous" {
  # The shared primitive every scoped credential reader stands on. A second
  # claudeAiOauth anywhere, flat or nested, means the reader cannot know which
  # one Claude reads.
  local r
  r="$(_claude_written_cred cm 1789028800000 1789086400000 | _json_flat_object claudeAiOauth)"
  assert_equal "$r" '{"accessToken":"sk-ant-oat01-FAKE","refreshToken":"sk-ant-ort01-FAKE","expiresAt":1789028800000,"scopes":["user:inference","user:profile"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"}'
  r="$(printf '%s' '{"claudeAiOauth":{"accessToken":"A"},"x":{"claudeAiOauth":{"accessToken":"B"}}}' | _json_flat_object claudeAiOauth)"
  assert_equal "$r" ""
  r="$(printf '%s' '{"claudeAiOauth":{"accessToken":"A"},"x":{"claudeAiOauth":{"n":{"accessToken":"B"}}}}' | _json_flat_object claudeAiOauth)"
  assert_equal "$r" ""
  # A brace inside a string is text. It neither ends the object early nor
  # refuses it, so the reader sees what jq sees.
  r="$(printf '%s' '{"claudeAiOauth":{"accessToken":"a}b\"{","expiresAt":5},"z":1}' | _json_flat_object claudeAiOauth)"
  assert_equal "$r" '{"accessToken":"a}b\"{","expiresAt":5}'
}

@test "seed: re-seeds a dead Claude login even when a live MCP login follows it" {
  _is_macos() { return 0; }
  # invalid_grant blanks the Claude login to expiresAt 0 on disk. The MCP entry
  # after it is still valid and must not make the file read as signed in.
  mkdir -p "${HOME}/.claude"
  printf '%s' '{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0},"mcpOAuth":{"s":{"accessToken":"m","expiresAt":2500000000}}}' > "$CRED"
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"FRESH-KC","refreshToken":"new","expiresAt":3000000000}}'; }
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "FRESH-KC"
  assert_equal "$_SEEDED_CREDS" "1"
}

@test "seed: never re-seeds from an expired Keychain login on the strength of its MCP entry" {
  _is_macos() { return 0; }
  mkdir -p "${HOME}/.claude"
  printf '%s' '{"claudeAiOauth":{"accessToken":"STALE-FILE","expiresAt":1000000000}}' > "$CRED"
  # The Keychain's Claude login expired (1.8e9 < now 2e9). Its MCP entry runs far out.
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"KC-EXPIRED","expiresAt":1800000000},"mcpOAuth":{"s":{"expiresAt":9000000000}}}'; }
  _CLEAT_NOW_S=2000000 _seed_macos_credentials
  run cat "$CRED"
  assert_output --partial "STALE-FILE"
  refute_output --partial "KC-EXPIRED"
}

# ── The login the boxes of a Mac share ──────────────────────────────────────

# A Mac where no box mounts the host's Claude folder and the Keychain is empty.
_own_login() {
  _is_macos() { return 0; }
  _old_box_exists() { return 1; }
  _macos_keychain_credentials() { echo asked >> "$TEST_TEMP/kc"; return 1; }
  mkdir -p "$HOME/.claude"
}

_mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

@test "boxes' login: the old login is copied once, whole and for the user alone" {
  local kind
  for kind in login mcp both; do
    source_cli
    _own_login
    rm -rf "$CLEAT_LOGIN_DIR" "$MARK"
    case "$kind" in
      login) printf '%s' "$BLOB" > "$CRED" ;;
      mcp) printf '%s\n' '{"mcpOAuth":{"s":{"accessToken":"m","expiresAt":2500000000}}}' > "$CRED" ;;
      both) _claude_written_cred cm 1789028800000 1789086400000 > "$CRED" ;;
    esac
    cp "$CRED" "$TEST_TEMP/was"
    run _login_store_ready
    assert_success
    assert_output ""
    run cmp "$CRED" "$STORE"
    assert_success
    run cmp "$CRED" "$TEST_TEMP/was"
    assert_success
    run _mode_of "$STORE"
    assert_output "600"
    run _mode_of "$CLEAT_LOGIN_DIR"
    assert_output "700"
    # A sign-out in a box empties the store. The old login does not come back.
    rm -f "$STORE"
    run _login_store_ready
    assert_success
    run test -e "$STORE"
    assert_failure
  done
  # Nothing of the copy stays behind.
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
  run bash -c 'ls -A "$1" | grep -c "^\.snap"' _ "$CLEAT_ACCOUNTS_DIR"
  assert_output "0"
}

@test "boxes' login: with nothing to copy no marker is made and a login that comes later is taken" {
  _own_login
  rm -f "$CRED"
  run _login_store_ready
  assert_success
  assert_output ""
  run test -e "$MARK"
  assert_failure
  printf '%s' "$BLOB" > "$CRED"
  run _login_store_ready
  assert_success
  run cat "$STORE"
  assert_output "$BLOB"
}

@test "boxes' login: a link, a pipe and a file that is no JSON object are not copied, an unreadable size is said" {
  local kind
  _own_login
  printf '%s' "$BLOB" > "$TEST_TEMP/target"
  for kind in link pipe text empty; do
    rm -f "$CRED"
    case "$kind" in
      link) ln -s "$TEST_TEMP/target" "$CRED" ;;
      pipe) mkfifo "$CRED" ;;
      text) printf 'no login here' > "$CRED" ;;
      empty) : > "$CRED" ;;
    esac
    run _login_store_ready
    assert_success
    assert_output ""
    run ls -A "$CLEAT_LOGIN_DIR"
    assert_output ""
    run test -e "$MARK"
    assert_failure
  done
  # Over the cap: a login may be in it, so it is said and nothing is marked.
  rm -f "$CRED"
  { printf '{"claudeAiOauth":{"accessToken":"'; head -c "$_ACCOUNT_CRED_MAX_BYTES" /dev/zero | tr '\0' a; printf '"}}'; } > "$CRED"
  _BOX=main
  run _login_store_ready
  assert_success
  assert_line --index 0 "$(warn "The login of your boxes was not copied. Sign in with:")"
  assert_line --index 1 "$(echo -e "    ${AMBER}cleat login${RESET}")"
  _BOX=lab
  run _login_store_ready
  assert_line --index 1 "$(echo -e "    ${AMBER}cleat login lab${RESET}")"
  run test -e "$MARK"
  assert_failure
  # Once a process.
  _login_store_ready > "$TEST_TEMP/first"
  _login_store_ready > "$TEST_TEMP/second"
  run grep -c 'was not copied' "$TEST_TEMP/first"
  assert_output "1"
  run cat "$TEST_TEMP/second"
  assert_output ""
}

# The snapshot of the old login, with something that lands in the store between
# the look at it and the last step of the copy.
_store_moves_during_copy() {             # <command>
  _STORE_MOVE="$1"
  _account_snapshot_cred() {
    local t
    eval "$_STORE_MOVE"
    t="$(mktemp "$TEST_TEMP/snap.XXXXXX")"
    cat "$1" > "$t"
    printf '%s' "$t"
  }
}

@test "boxes' login: a login that lands in the store during the copy is not replaced" {
  _own_login
  printf '%s' "$BLOB" > "$CRED"
  _store_moves_during_copy 'printf NEWER > "$STORE"'
  run _login_store_ready
  assert_success
  assert_output ""
  run cat "$STORE"
  assert_output "NEWER"
  run test -e "$MARK"
  assert_success
}

@test "boxes' login: the copy follows no link that stands at its name" {
  local to
  _own_login
  printf '%s' "$BLOB" > "$CRED"
  mkdir -p "$TEST_TEMP/other"
  printf 'KEEP\n' > "$TEST_TEMP/afile"
  for to in other afile nowhere; do
    rm -rf "$CLEAT_LOGIN_DIR" "$MARK"
    _store_moves_during_copy 'ln -s "$TEST_TEMP/'"$to"'" "$STORE"'
    run _login_store_ready
    assert_success
    run readlink "$STORE"
    assert_output "$TEST_TEMP/$to"
    run ls -A "$TEST_TEMP/other"
    assert_output ""
    run cat "$TEST_TEMP/afile"
    assert_output "KEEP"
    run test -e "$TEST_TEMP/nowhere"
    assert_failure
  done
}

@test "boxes' login: the Keychain rule holds for the login folder of the boxes" {
  local file kc want n=0
  _own_login
  _macos_keychain_credentials() { cat "$TEST_TEMP/kcblob"; }
  _tok() { printf '{"claudeAiOauth":{"accessToken":"%s","expiresAt":%s}}' "$1" "$2"; }
  # now is 2,000,000 s. Missing, valid, expired with a fresher login in the
  # Keychain, with an older one and with one that has expired too.
  while read -r file kc want; do
    n=$((n + 1))
    rm -rf "$CLEAT_LOGIN_DIR"
    rm -f "$CRED"
    mkdir -p "$CLEAT_LOGIN_DIR"
    if [ "$file" != none ]; then _tok FILE "$file" > "$STORE"; fi
    _tok KC "$kc" > "$TEST_TEMP/kcblob"
    _CLEAT_NOW_S=2000000 _seed_macos_credentials
    run cat "$STORE"
    assert_output --partial "\"$want\""
    run _mode_of "$CLEAT_LOGIN_DIR"
    assert_output "700"
    # No box mounts the host's Claude folder, so its file is left alone.
    run test -e "$CRED"
    assert_failure
  done <<ROWS
none 3000000000 KC
5000000000 9000000000 FILE
1000000000 3000000000 KC
1500000000 1200000000 FILE
1000000000 1800000000 FILE
ROWS
  assert_equal "$n" 5
}

@test "boxes' login: the old login goes in before the Keychain is asked" {
  _own_login
  printf '%s' '{"claudeAiOauth":{"accessToken":"A","expiresAt":9000000000000}}' > "$CRED"
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"B","expiresAt":9900000000000}}'; }
  _refresh_attached_claude_json() { :; }
  CLAUDE_ENV=()
  _exec_claude_prepare_account cleat-x
  run cat "$STORE"
  assert_output --partial '"A"'
  run _mode_of "$CLEAT_LOGIN_DIR"
  assert_output "700"
}

@test "boxes' login: both files are seeded while an old box exists, with one question to the Keychain" {
  _own_login
  _macos_keychain_credentials() { echo asked >> "$TEST_TEMP/kc"; printf '%s' "$BLOB"; }
  _old_box_exists() { return 0; }
  rm -f "$CRED" "$STORE"
  _seed_macos_credentials
  run cat "$CRED"
  assert_output "$BLOB"
  run cat "$STORE"
  assert_output "$BLOB"
  run grep -c asked "$TEST_TEMP/kc"
  assert_output "1"
  # With none only the folder of the boxes.
  _old_box_exists() { return 1; }
  rm -f "$CRED" "$STORE"
  _seed_macos_credentials
  run cat "$STORE"
  assert_output "$BLOB"
  run test -e "$CRED"
  assert_failure
}

@test "boxes' login: an answer about old boxes that did not come seeds both files" {
  source_cli
  pin_host_mac
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }
  export DOCKER_PS_EXIT_CODE=1
  rm -f "$CRED"
  _seed_macos_credentials
  run cat "$CRED"
  assert_output "$BLOB"
}

@test "boxes' login: nothing in the host's Claude folder changes when a box signs in or out" {
  _own_login
  printf '%s' "$BLOB" > "$CRED"
  _seed_macos_credentials
  printf '%s' '{"claudeAiOauth":{"accessToken":"BOX","expiresAt":0}}' > "$STORE"
  _macos_keychain_credentials() { printf '%s' '{"claudeAiOauth":{"accessToken":"KC","expiresAt":9900000000000}}'; }
  _seed_macos_credentials
  run cat "$STORE"
  assert_output --partial '"KC"'
  rm -f "$STORE"
  _seed_macos_credentials
  run cat "$CRED"
  assert_output "$BLOB"
  run ls -A "$HOME/.claude"
  assert_output ".credentials.json"
}

@test "boxes' login: a store that cannot be made seeds nothing, says nothing and ends no session" {
  local kind
  _own_login
  _macos_keychain_credentials() { printf '%s' "$BLOB"; }
  _old_box_exists() { return 0; }
  _refresh_attached_claude_json() { echo went-on; }
  CLAUDE_ENV=()
  for kind in file link; do
    rm -rf "$CLEAT_LOGIN_DIR"
    rm -f "$CRED"
    if [ "$kind" = file ]; then : > "$CLEAT_LOGIN_DIR"; else ln -s "$TEST_TEMP/nowhere" "$CLEAT_LOGIN_DIR"; fi
    run _exec_claude_prepare_account cleat-x
    assert_success
    assert_output "went-on"
    run test -e "$CRED"
    assert_failure
    run test -e "$TEST_TEMP/nowhere"
    assert_failure
  done
}

@test "boxes' login: the file a reader takes is the one the box reads" {
  _own_login
  _box_home_state() { _BOX_HOME="$BH_IS"; }
  BH_IS=own
  # Nothing copied yet: the old file still says whether there is a login.
  run _shared_login_file cleat-x
  assert_output "$CRED"
  mkdir -p "$CLEAT_LOGIN_DIR"
  printf '%s' "$BLOB" > "$STORE"
  run _shared_login_file cleat-x
  assert_output "$STORE"
  rm -f "$STORE"
  _login_copy_done "$MARK"
  run _shared_login_file cleat-x
  assert_output "$STORE"
  BH_IS=old
  run _shared_login_file cleat-x
  assert_output "$CRED"
  _is_macos() { return 1; }
  BH_IS=own
  run _shared_login_file cleat-x
  assert_output "$CRED"
}
