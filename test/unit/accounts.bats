#!/usr/bin/env bats
# `cleat account`: named Claude logins a box can be pinned to.
#
# The whole feature rests on one undocumented Claude Code env var,
# CLAUDE_SECURESTORAGE_CONFIG_DIR, which relocates the CREDENTIAL STORE and
# nothing else. See concept/44-account-switching.md. What is tested here is
# mostly refusal and mostly silence: the failures that matter (a lost refresh
# token, a credential written world-readable, the macOS Keychain quietly
# reverting a switch) all produce no error at the time.

load "../setup"

setup() {
  _common_setup
  use_docker_stub
  source_cli
  _has_unicode() { return 1; }
  CLEAT_ACCOUNTS_DIR="$TEST_TEMP/home/.config/cleat/accounts"
  CLEAT_BOX_ACCOUNTS_DIR="$TEST_TEMP/home/.config/cleat/box-accounts"
  CLEAT_RUN_DIR="$TEST_TEMP/home/.config/cleat/run"
  # Pinned too: the identity tests write a sibling project file, and without
  # this they would write it into the developer's REAL config directory.
  CLEAT_PROJECTS_DIR="$TEST_TEMP/home/.config/cleat/projects"
  mkdir -p "$CLEAT_ACCOUNTS_DIR" "$CLEAT_BOX_ACCOUNTS_DIR" "$CLEAT_RUN_DIR" "$CLEAT_PROJECTS_DIR"
  # A fixed clock, because the harvest refuses an expiry further out than any
  # real access token could be. Fixtures are dated against THIS, not against a
  # year-2286 sentinel, or they exercise the refusal instead of the harvest.
  _CLEAT_NOW_S=1789000000
  # No test reaches a real Anthropic host. Tests that assert on curl redefine it.
  curl() { cat >/dev/null 2>&1; return 7; }
}
teardown() { _common_teardown; }

CN="cleat-proj-abcdef12"

# A credential blob shaped like the real one. $1 = expiresAt (epoch ms),
# $2 = refreshToken (empty means signed out), $3 = refreshTokenExpiresAt.
#
# Fixture convention for every harvest test: a GENERATION tag (which refresh of
# a login this is) lives in accessToken. refreshToken names the GRANT (which
# login it is). A refresh keeps the grant, so two generations of one login share
# a refreshToken. That keeps an identity check that recognises the same grant
# offline, with no profile request.
_cred_blob() {
  # `${2-...}` and not `${2:-...}`: an EXPLICITLY empty refresh token is the
  # invalid_grant state and has to survive being passed in.
  local exp="${1:-1789003600000}" rt="${2-r-token}" rte="${3:-}"
  if [[ -n "$rte" ]]; then
    printf '{"claudeAiOauth":{"accessToken":"a-token","refreshToken":"%s","expiresAt":%s,"refreshTokenExpiresAt":%s,"subscriptionType":"max"}}\n' "$rt" "$exp" "$rte"
  else
    printf '{"claudeAiOauth":{"accessToken":"a-token","refreshToken":"%s","expiresAt":%s,"subscriptionType":"max"}}\n' "$rt" "$exp"
  fi
}

_mk_account() {   # $1 = name, $2 = expiresAt, $3 = refreshToken, $4 = refreshTokenExpiresAt
  mkdir -p "$CLEAT_ACCOUNTS_DIR/$1"
  chmod 700 "$CLEAT_ACCOUNTS_DIR/$1"
  _cred_blob "${2:-1789003600000}" "${3-r-token}" "${4:-}" > "$CLEAT_ACCOUNTS_DIR/$1/.credentials.json"
  chmod 600 "$CLEAT_ACCOUNTS_DIR/$1/.credentials.json"
}

_mk_staged() {   # $1 = cname, $2 = expiresAt
  mkdir -p "$CLEAT_RUN_DIR/$1/auth"
  _cred_blob "${2:-1789003600000}" > "$CLEAT_RUN_DIR/$1/auth/.credentials.json"
}

_pass_gates() {
  _daemon_up() { return 1; }          # no daemon: the verb must work anyway
  container_exists() { return 1; }
  _box_has_live_agent() { return 1; }
}

# Two account uuids in the alphabet the server uses.
UUID_WORK="0b8f2a6e-1c3d-4e5f-8a9b-0c1d2e3f4a5b"
UUID_OTHER="7d6c5b4a-3928-4716-9504-a3b2c1d0e9f8"

# A GET /api/oauth/profile body shaped like the real one: a flat account, and an
# organisation that carries an empty object of its own. $1 uuid, $2 email,
# $3 organisation name.
_profile_body() {
  printf '{"account":{"uuid":"%s","email":"%s","full_name":"Lab Person","has_claude_max":true},"organization":{"uuid":"org-0001","name":"%s","cc_onboarding_flags":{}}}' \
    "$1" "$2" "${3:-Acme Ltd}"
}

# The profile request answers 200 with that body, and each request leaves a
# line in $TEST_TEMP/profile-asked. Tests that never set this get the setup's
# curl, which answers nothing, so the identity reads as "cannot tell".
_profile_says() {
  _PROFILE_BODY="$(_profile_body "$@")"
  _account_profile_curl() { printf 'asked\n' >> "$TEST_TEMP/profile-asked"; printf '%s\n200' "$_PROFILE_BODY"; }
}

# ── names ──────────────────────────────────────────────────────────────────

@test "account: accepts the box-name charset" {
  local n
  for n in work a1 work-2 work_2 a012345678901234567890123456789; do
    run _validate_account_name "$n"
    assert_success
  done
}

@test "account: refuses a name that is not the box charset" {
  # Uppercase is the sharpest of these: Work and work are ONE directory on a
  # case-insensitive APFS host and two paths inside the container.
  local n
  for n in "" "Work" "work space" "work.a" "-work" "_work" "work/a" "../etc" "a01234567890123456789012345678901"; do
    run _validate_account_name "$n"
    assert_failure
  done
}

@test "account: refuses the subcommand words as names" {
  # They are reserved before the switch form is parsed, so an account named
  # `rm` could be created and then never selected again.
  local n
  for n in list rename rm delete restore trash held adopt off help; do
    run _validate_account_name "$n"
    assert_failure
  done
}

# ── the store ──────────────────────────────────────────────────────────────

@test "account: a new store is 0700 and its credential 0600" {
  # A credential at the host's default umask is readable by anything on the
  # machine, and it is live for weeks.
  _account_ensure_dir work
  [ "$(stat -c '%a' "$CLEAT_ACCOUNTS_DIR/work" 2>/dev/null || stat -f '%Lp' "$CLEAT_ACCOUNTS_DIR/work")" = "700" ]
  _cred_blob > "$TEST_TEMP/src.json"
  chmod 644 "$TEST_TEMP/src.json"
  run _account_write_cred work "$TEST_TEMP/src.json"
  assert_success
  [ "$(stat -c '%a' "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" 2>/dev/null || stat -f '%Lp' "$CLEAT_ACCOUNTS_DIR/work/.credentials.json")" = "600" ]
}

@test "account: a credential that is not a JSON object is never written" {
  _account_ensure_dir work
  printf 'not json at all\n' > "$TEST_TEMP/src.json"
  run _account_write_cred work "$TEST_TEMP/src.json"
  assert_failure
  [ ! -f "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" ]
}

@test "account: a symlinked store is refused, not followed" {
  # Claude Code's own store opens with O_NOFOLLOW and reports "no credentials"
  # on a symlink, so this failure is silent in both directions.
  mkdir -p "$TEST_TEMP/outside"
  ln -s "$TEST_TEMP/outside" "$CLEAT_ACCOUNTS_DIR/work"
  run _account_dir_ok work
  assert_failure
  _cred_blob > "$TEST_TEMP/src.json"
  run _account_write_cred work "$TEST_TEMP/src.json"
  assert_failure
  [ ! -f "$TEST_TEMP/outside/.credentials.json" ]
}

@test "account: a symlinked credential file is refused" {
  _account_ensure_dir work
  ln -s "$TEST_TEMP/elsewhere.json" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  _cred_blob > "$TEST_TEMP/src.json"
  run _account_write_cred work "$TEST_TEMP/src.json"
  assert_failure
  [ ! -e "$TEST_TEMP/elsewhere.json" ]
}

@test "account: a credential write whose directory has gone creates nothing in its place" {
  # The rename names the destination's directory with a trailing slash. Without
  # it, a write whose box run dir was removed meanwhile would create a file
  # called auth holding the login.
  _mk_account work
  mkdir -p "$CLEAT_RUN_DIR/$CN"
  run _account_write_file_0600 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_failure
  run test -e "$CLEAT_RUN_DIR/$CN/auth"
  assert_failure
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
}

@test "account: a refused credential write leaves nothing staged on the host" {
  # Every exit of the writer removes its stage dir. A leftover there is a 0600
  # copy of a login outside the store it belongs to.
  local auth="$CLEAT_RUN_DIR/$CN/auth"
  mkdir -p "$auth"
  _cred_blob > "$TEST_TEMP/good.json"
  # A source that is not JSON: the merge itself fails.
  printf 'not json at all\n' > "$TEST_TEMP/bad.json"
  run _account_write_file_0600 "$TEST_TEMP/bad.json" "$auth/.credentials.json"
  assert_failure
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
  # A login nested under another key: the store would get no login.
  printf '{"wrap":{"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1789003600000}}}\n' > "$TEST_TEMP/nested.json"
  run _account_write_file_0600 "$TEST_TEMP/nested.json" "$auth/.credentials.json"
  assert_failure
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
  # A write that lands.
  run _account_write_file_0600 "$TEST_TEMP/good.json" "$auth/.credentials.json"
  assert_success
  run ls -A "$CLEAT_STATE_DIR/stage"
  assert_output ""
  run ls -A "$auth"
  assert_output ".credentials.json"
  # A merge that yields something other than a JSON object, on both legs.
  _account_cred_merge() { printf '"a string"'; }
  local leg
  for leg in jq nojq; do
    [ "$leg" = nojq ] && _hide_jq
    run _account_write_file_0600 "" "$auth/.credentials.json"
    assert_failure
    run ls -A "$CLEAT_STATE_DIR/stage"
    assert_output ""
    run grep -c '"a-token"' "$auth/.credentials.json"
    assert_output "1"
  done
}

@test "account: _rename_onto replaces a link at the name and never goes through it" {
  local d="$TEST_TEMP/boxdir" s="$TEST_TEMP/stage"
  mkdir -p "$d" "$s" "$TEST_TEMP/hostdir"
  printf 'DO-NOT-OVERWRITE\n' > "$TEST_TEMP/victim"
  # A link to a host file: replaced, the file it names untouched.
  printf 'staged-1\n' > "$s/f.json"
  ln -s "$TEST_TEMP/victim" "$d/f.json"
  run _rename_onto "$s/f.json" "$d/f.json"
  assert_success
  run test -L "$d/f.json"
  assert_failure
  run cat "$d/f.json"
  assert_output "staged-1"
  run cat "$TEST_TEMP/victim"
  assert_output "DO-NOT-OVERWRITE"
  # A link to a host directory: replaced, nothing moved into the directory.
  rm -f "$d/f.json"
  printf 'staged-2\n' > "$s/f.json"
  ln -s "$TEST_TEMP/hostdir" "$d/f.json"
  run _rename_onto "$s/f.json" "$d/f.json"
  assert_success
  run ls -A "$TEST_TEMP/hostdir"
  assert_output ""
  run cat "$d/f.json"
  assert_output "staged-2"
  # A real directory: refused, left empty, the staged file still there for the
  # caller to remove.
  rm -f "$d/f.json"
  mkdir "$d/f.json"
  printf 'staged-3\n' > "$s/f.json"
  run _rename_onto "$s/f.json" "$d/f.json"
  assert_failure
  run ls -A "$d/f.json"
  assert_output ""
  run cat "$s/f.json"
  assert_output "staged-3"
  # A staged name that is not the destination's: refused, nothing moved.
  printf 'staged-4\n' > "$s/other.json"
  run _rename_onto "$s/other.json" "$d/g.json"
  assert_failure
  run test -e "$d/g.json"
  assert_failure
  run test -e "$d/other.json"
  assert_failure
  run cat "$s/other.json"
  assert_output "staged-4"
}

@test "account: the list skips anything that is not a usable account name" {
  _mk_account work
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash" "$CLEAT_ACCOUNTS_DIR/Bad" "$CLEAT_ACCOUNTS_DIR/has space"
  : > "$CLEAT_ACCOUNTS_DIR/a-file"
  run _account_list
  assert_success
  assert_output "work"
}

@test "account: the list ignores a symlinked directory" {
  _mk_account work
  mkdir -p "$TEST_TEMP/outside"
  ln -s "$TEST_TEMP/outside" "$CLEAT_ACCOUNTS_DIR/sneaky"
  run _account_list
  assert_success
  assert_output "work"
}

# ── the per-box pin ────────────────────────────────────────────────────────

@test "account: a box with no pin reads as the default sentinel" {
  run _box_account_read "$CN"
  assert_success
  assert_output "default"
}

@test "account: a pin round-trips and can be removed" {
  _box_account_write "$CN" work
  run _box_account_read "$CN"
  assert_output "work"
  _box_account_remove "$CN"
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: a pin file is 0600" {
  _box_account_write "$CN" work
  [ "$(stat -c '%a' "$CLEAT_BOX_ACCOUNTS_DIR/$CN" 2>/dev/null || stat -f '%Lp' "$CLEAT_BOX_ACCOUNTS_DIR/$CN")" = "600" ]
}

@test "account: a hand-edited pin that is not a usable name falls back to default" {
  printf 'Not A Name\n' > "$CLEAT_BOX_ACCOUNTS_DIR/$CN"
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: the boxes pinned to an account are listed" {
  _box_account_write "box-one" work
  _box_account_write "box-two" work
  _box_account_write "box-three" other
  run _account_pinned_boxes work
  assert_success
  assert_line "box-one"
  assert_line "box-two"
  refute_line "box-three"
}

# ── staging in and harvesting out ──────────────────────────────────────────

@test "account: staging copies the stored credential into the box at 0600" {
  _mk_account work
  _box_account_write "$CN" work
  run _account_sync_in "$CN"
  assert_success
  [ -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json" ]
  [ "$(stat -c '%a' "$CLEAT_RUN_DIR/$CN/auth/.credentials.json" 2>/dev/null || stat -f '%Lp' "$CLEAT_RUN_DIR/$CN/auth/.credentials.json")" = "600" ]
}

@test "account: switching from a logged-in account to a new one leaves nothing staged to harvest" {
  # An account with nothing stored is the clean scope, so /login lands in the
  # right store. The attach no longer clears a staged file to make it one,
  # because that file can be the only copy of a login made in the box. The
  # switch's own drop is therefore the one thing that keeps the account being
  # LEFT out of the new store: without it the next attach harvests it there.
  _pass_gates
  _mk_account old 1789000100000 old-token
  _box_account_write "$CN" old
  _mk_staged "$CN" 1789003600000
  run _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  assert_success
  _account_box_ready() { return 0; }
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  run test -e "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_failure
  run test -e "$CLEAT_ACCOUNTS_DIR/new/.credentials.json"
  assert_failure
}

@test "account: an attach pinned to a missing account keeps the staged login and recreates nothing" {
  # A pin can outlive its store: a store removed by hand, or trashed or renamed
  # away by a command that raced this box. The staged file can be that login's
  # freshest copy, and `cleat account restore` reconnects it.
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _box_account_write "$CN" gone
  _mk_staged "$CN"
  ln "$staged" "$TEST_TEMP/staged.link"
  run _account_sync_in "$CN"
  assert_success
  # Same inode: neither removed nor replaced.
  run test "$staged" -ef "$TEST_TEMP/staged.link"
  assert_success
  run test -e "$CLEAT_ACCOUNTS_DIR/gone"
  assert_failure
  # A store that is a symlink is not an account either, so nothing it points
  # at is staged over the box's login.
  mkdir -p "$TEST_TEMP/outside"
  _cred_blob 1789007200000 planted > "$TEST_TEMP/outside/.credentials.json"
  ln -s "$TEST_TEMP/outside" "$CLEAT_ACCOUNTS_DIR/gone"
  run _account_sync_in "$CN"
  assert_success
  run test "$staged" -ef "$TEST_TEMP/staged.link"
  assert_success
  run cat "$staged"
  refute_output --partial "planted"
}

@test "account: staging never overwrites a newer credential the box refreshed" {
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  ln "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" "$TEST_TEMP/store.link"
  run _account_sync_in "$CN"
  assert_success
  run grep -c 1789003600000 "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
  # The same grant, refreshed in the box, is recognised from the bytes alone.
  # An attach writes nothing: not the box's file, which a live session holds
  # open, and not the store, which a sibling box on this account may be
  # reading. The session end is what carries the refresh back.
  run test "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" -ef "$TEST_TEMP/store.link"
  assert_success
}

@test "account: the default sentinel stages nothing at all" {
  _mk_account work
  run _account_sync_in "$CN"
  assert_success
  [ ! -d "$CLEAT_RUN_DIR/$CN/auth" ]
}

@test "account: a token the box refreshed is harvested back into the store" {
  # Without this every refresh after a switch is lost and the account is back
  # at /login, which is the exact pain this feature removes.
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  run _account_sync_out "$CN"
  assert_success
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: harvesting never replaces a newer stored credential with an older one" {
  _mk_account work 1789003600000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1000
  run _account_sync_out "$CN"
  assert_success
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: harvesting is a no-op for an unpinned box" {
  _mk_staged "$CN" 1789003600000
  run _account_sync_out "$CN"
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/default" ]
}

@test "account: harvesting refuses a symlinked box credential" {
  _mk_account work 1000
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789003600000 > "$TEST_TEMP/planted.json"
  ln -s "$TEST_TEMP/planted.json" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_sync_out "$CN"
  assert_failure
  run grep -c 1000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: wiping a box run dir harvests first" {
  # cleat rm, every recreate and nuke all wipe this directory. A wipe that does
  # not harvest throws away a token the account has no other copy of.
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  run _account_wipe_run_dir "$CN"
  assert_success
  [ ! -d "$CLEAT_RUN_DIR/$CN" ]
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: the whole-run-dir wipe harvests every pinned box" {
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  run _account_release_all
  assert_success
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

# ── metadata ───────────────────────────────────────────────────────────────

@test "account: metadata round-trips and overwrites in place" {
  _account_ensure_dir work
  _account_meta_set work who "someone@example.com"
  _account_meta_set work plan max
  _account_meta_set work who "other@example.com"
  run _account_meta_get work who
  assert_output "other@example.com"
  run _account_meta_get work plan
  assert_output "max"
}

@test "account: metadata is 0600" {
  _account_ensure_dir work
  _account_meta_set work who "someone@example.com"
  [ "$(stat -c '%a' "$CLEAT_ACCOUNTS_DIR/work/meta" 2>/dev/null || stat -f '%Lp' "$CLEAT_ACCOUNTS_DIR/work/meta")" = "600" ]
}

@test "account: a metadata value cannot forge a second field or a second line" {
  # The file is one key and one value per line, and the values come out of
  # model-adjacent JSON. A tab or a newline in one would make the reader see a
  # key that was never set.
  _account_ensure_dir work
  _account_meta_set work who "$(printf 'a\tb\nplan\tfake')"
  run _account_meta_get work plan
  assert_failure
}

@test "account: a missing metadata key fails rather than printing an empty string" {
  _account_ensure_dir work
  run _account_meta_get work who
  assert_failure
}

# ── what the row says about the credential ─────────────────────────────────

@test "account: an account with no credential reads as signed out" {
  _account_ensure_dir work
  run _account_auth_state work
  assert_output "signed out"
}

@test "account: an account whose tokens were cleared reads as signed out" {
  # On invalid_grant the client writes EMPTY tokens back to disk, so a present
  # file is not the same as a working account.
  _mk_account work 1789003600000 ""
  run _account_auth_state work
  assert_output "signed out"
}

@test "account: an expired refresh token reads as re-login" {
  _mk_account work 1789003600000 r-token 1000
  run _account_auth_state work
  assert_output "re-login"
}

@test "account: a credential with no refresh expiry is not guessed at" {
  # refreshTokenExpiresAt is OPTIONAL. A 2026-05 credential on the maintainer's
  # own machine has no such field, and inventing an expiry for it would render
  # a working account as dead.
  _mk_account work
  run _account_auth_state work
  assert_output "ok"
}

# ── usage ──────────────────────────────────────────────────────────────────

@test "account: usage renders nothing at all without a snapshot" {
  _account_ensure_dir work
  run _account_usage_render work
  assert_failure
  assert_output ""
}

@test "account: usage renders the stored snapshot" {
  _account_ensure_dir work
  _CLEAT_NOW_S=1000000
  _account_meta_set work usage_at 1000000
  _account_meta_set work usage_five 16
  _account_meta_set work usage_week 40
  _account_meta_set work usage_five_resets 1000600
  _account_meta_set work usage_week_resets 1600000
  run _account_usage_render work
  assert_success
  assert_output --partial "5h 16%"
  assert_output --partial "7d 40%"
}

@test "account: a window whose reset time has passed says so instead of a stale number" {
  # resets_at is an absolute future instant, so it stays TRUE while the
  # percentage goes stale. Printing the old percentage after it elapsed would
  # be the one invented figure in the feature.
  _account_ensure_dir work
  _CLEAT_NOW_S=2000000
  _account_meta_set work usage_at 1000000
  _account_meta_set work usage_five 16
  _account_meta_set work usage_five_resets 1000600
  run _account_usage_render work
  assert_success
  assert_output --partial "window reset"
  refute_output --partial "16%"
}

@test "account: a snapshot older than the throttle carries its own age" {
  _account_ensure_dir work
  _CLEAT_NOW_S=1000000
  _account_meta_set work usage_at 900000
  _account_meta_set work usage_five 16
  _account_meta_set work usage_five_resets 9999999
  run _account_usage_render work
  assert_success
  assert_output --partial "as of"
}

@test "account: usage is never polled for an account whose token has expired" {
  # Rule one of three: a refresh MAY rotate the refresh token, so polling a
  # parked account for display could revoke a credential held elsewhere.
  _mk_account work 1000
  _CLEAT_NOW_S=9999999
  curl() { echo "CURL RAN" >> "$TEST_TEMP/curl.log"; }
  run _account_usage_fetch work
  assert_failure
  [ ! -f "$TEST_TEMP/curl.log" ]
}

@test "account: usage is not polled again inside the throttle window" {
  _mk_account work 17890036000009
  _CLEAT_NOW_S=1000000
  _account_meta_set work usage_at 1000000
  curl() { echo "CURL RAN" >> "$TEST_TEMP/curl.log"; }
  run _account_usage_fetch work
  assert_failure
  [ ! -f "$TEST_TEMP/curl.log" ]
}

@test "account: the usage request carries skip_spend and never the token on argv" {
  # skip_spend keeps real billing figures out of a picker. The token goes in on
  # stdin because argv is visible in ps on a shared host.
  curl() { cat > "$TEST_TEMP/curl.stdin"; printf '%s\n' "$*" > "$TEST_TEMP/curl.argv"; }
  run _account_usage_curl "SECRET-TOKEN"
  assert_success
  run cat "$TEST_TEMP/curl.argv"
  refute_output --partial "SECRET-TOKEN"
  run cat "$TEST_TEMP/curl.stdin"
  assert_output --partial "skip_spend=1"
  assert_output --partial "SECRET-TOKEN"
}

# ── trash, restore, rename ─────────────────────────────────────────────────

@test "account: removing an account moves it to the trash" {
  _mk_account work
  run _account_trash work
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  [ -f "$CLEAT_ACCOUNTS_DIR/.trash/"*"-work/.credentials.json" ]
}

@test "account: a trashed account comes back" {
  _mk_account work
  _account_trash work
  run _account_restore work
  assert_success
  [ -f "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" ]
}

@test "account: restore never overwrites an account that came back on its own" {
  _mk_account work
  _account_trash work
  _mk_account work 1234
  run _account_restore work
  assert_failure
  run grep -c 1234 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a harvest for an account that is gone creates nothing and keeps the staged login" {
  # Only an explicit create makes a store. And the harvest says it declined,
  # because the wipe that asked keeps the staged file only on a failure, and
  # that file can be the only copy of what the box refreshed.
  local leg staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  eval "$(declare -f _account_write_cred | sed '1s/^_account_write_cred /_orig_write_cred /')"
  for leg in before during; do
    _GONE_ACCT="gone-$leg"
    # The same grant as the staged login, so the harvest decides with no request.
    _mk_account "$_GONE_ACCT" 1789003600000
    _box_account_write "$CN" "$_GONE_ACCT"
    _mk_staged "$CN" 1789007200000
    if [[ "$leg" == before ]]; then
      _account_trash "$_GONE_ACCT"
    else
      # Gone after the harvest has decided, which is where `cleat account rm`
      # in another terminal lands.
      _account_write_cred() { _account_trash "$_GONE_ACCT" || true; _orig_write_cred "$@"; }
    fi
    run _account_wipe_run_dir "$CN"
    assert_success
    run test -e "$CLEAT_ACCOUNTS_DIR/$_GONE_ACCT"
    assert_failure
    run test -f "$staged"
    assert_success
  done
}

@test "account: a usage poll that outlives account rm does not recreate the account" {
  # The poll waits on the network for up to three seconds and records the
  # numbers afterwards. A store removed meanwhile is not put back to hold them,
  # or `restore` refuses.
  command -v jq >/dev/null 2>&1 || skip "the usage poll needs jq"
  _mk_account work 1789007200000
  curl() {
    cat >/dev/null 2>&1
    _account_trash work
    printf '%s' '{"five_hour":{"utilization":16,"resets_at":"2026-09-10T02:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2026-09-15T02:00:00Z"}}'
  }
  run _account_usage_fetch work
  run test -e "$CLEAT_ACCOUNTS_DIR/work"
  assert_failure
  run _account_restore work
  assert_success
}

@test "account: a symlinked trash directory is refused" {
  mkdir -p "$TEST_TEMP/outside"
  ln -s "$TEST_TEMP/outside" "$CLEAT_ACCOUNTS_DIR/.trash"
  _mk_account work
  run _account_trash work
  [ "$status" -eq 2 ]
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: the trash sweep drops entries past the window and keeps fresh ones" {
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/1-work" "$CLEAT_ACCOUNTS_DIR/.trash/$(date +%s)-other"
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/not-a-stamp-work"
  run _account_trash_sweep
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/.trash/1-work" ]
  [ -d "$CLEAT_ACCOUNTS_DIR/.trash/not-a-stamp-work" ]
}

# ── the trash view ─────────────────────────────────────────────────────────

# $1 = name, $2 = stamp, and optionally $3 = the email its meta should carry.
_mk_trashed() {
  local d="$CLEAT_ACCOUNTS_DIR/.trash/${2}-${1}"
  mkdir -p "$d"
  [ -n "${3:-}" ] && printf 'who\t%s\n' "$3" > "$d/meta"
  return 0
}

@test "account: the trash scan lists what is in the trash, newest first" {
  _mk_trashed old 1788000000
  _mk_trashed recent 1788900000
  run _account_trash_scan_sorted
  assert_success
  [ "$(echo "$output" | head -n1 | cut -f2)" = "recent" ]
  [ "$(echo "$output" | tail -n1 | cut -f2)" = "old" ]
}

@test "account: the trash scan skips what it cannot name" {
  # Same discipline as the sweep: a directory with no stamp, or whose
  # remainder is not a legal account name, is not a row. Otherwise a hand-made
  # directory becomes a row the picker then refuses to restore.
  _mk_trashed work 1788000000
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/not-a-stamp-work"
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/1788000001-Bad Name"
  ln -s "$TEST_TEMP" "$CLEAT_ACCOUNTS_DIR/.trash/1788000002-linked"
  run _account_trash_scan
  assert_success
  [ "$(echo "$output" | wc -l | tr -d ' ')" -eq 1 ]
  assert_output --partial "work"
}

@test "account: the trash count counts exactly what the scan counts" {
  _mk_trashed work 1788000000
  _mk_trashed other 1788000001
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/not-a-stamp-work"
  # A real stamp with a name the picker would refuse to restore. Counting it
  # would advertise a trash the view then draws one row shorter.
  mkdir -p "$CLEAT_ACCOUNTS_DIR/.trash/1788000002-Bad Name"
  run _account_trash_count
  assert_output "2"
}

@test "account: the trash count is zero when the trash is a symlink" {
  # _account_trash_dir refuses it, and a count that fell through to an error
  # would print nothing where the frame expects a number.
  ln -s "$TEST_TEMP/outside" "$CLEAT_ACCOUNTS_DIR/.trash"
  run _account_trash_count
  assert_output "0"
}

@test "account: meta reads by directory, so a removed account still says whose it was" {
  _mk_trashed work 1788000000 "gone@example.com"
  run _account_meta_get_at "$CLEAT_ACCOUNTS_DIR/.trash/1788000000-work" who
  assert_output "gone@example.com"
}

@test "account: the trash rows carry the name, the email and when it went" {
  _mk_trashed work 1788996400 "gone@example.com"
  _accounts_load_trash_rows
  [ "$_ACCT_N" -eq 1 ]
  [ "${_ACCT_NAME[0]}" = "work" ]
  [ "${_ACCT_AUTH[0]}" = "removed" ]
  [ "${_ACCT_WHO[0]}" = "gone@example.com" ]
  # Nothing in the trash is the active account, so no row is ever marked.
  [ "${_ACCT_MARK[0]}" = "0" ]
  echo "${_ACCT_D2[0]}" | grep -q "removed"
  echo "${_ACCT_D2[0]}" | grep -q "kept 30 days"
}

@test "account: a trash row with no meta says so instead of guessing" {
  _mk_trashed work 1788996400
  _accounts_load_trash_rows
  [ "${_ACCT_WHO[0]}" = "no login was recorded" ]
}

@test "account: the frame is its rows and eight lines, nine while the status line speaks, among the accounts and in the trash" {
  # The viewport is sized by these numbers (_ACCOUNTS_CHROME_LINES and the
  # status line _accounts_measure counts). A frame that drew a line more
  # would pass the window's rows less one wherever the list fills it and the
  # screen would give way to the plain list. The lines are counted as they
  # are written, the empty ones too. Then held against the kit's own count.
  _acct_window 24 100
  _mk_account one; _mk_account two
  _ACCT_VIEW="live"
  _accounts_load_rows one
  assert_equal "$_ACCT_N" 3
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 11
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 11
  # With a trash to name, the status line stands above the key hints.
  _ACCT_TRASH_N=1
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 12
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 12
  # The trash always says what it holds.
  _mk_trashed work 1788996400
  _mk_trashed other 1788996401
  _ACCT_VIEW="trash"
  _accounts_load_trash_rows
  assert_equal "$_ACCT_N" 2
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 11
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 11
  # An empty trash has no row and no pane to say what a row is: the head, the
  # status line and the key hints.
  rm -rf "$CLEAT_ACCOUNTS_DIR/.trash"
  _accounts_load_trash_rows
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 5
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 5
}

@test "account: the trash view says restore and says how to get back" {
  ui_utf8
  _acct_window 24 100
  _mk_trashed work 1788996400
  _ACCT_VIEW="trash"
  _accounts_load_trash_rows
  run _acct_text
  assert_line "  Trash: 1 account, kept 30 days"
  assert_line "  ↑/↓ move  ⏎ restore  esc back  q close"
  _mk_trashed other 1788996401
  _accounts_load_trash_rows
  run _acct_text
  assert_line "  Trash: 2 accounts, kept 30 days"
  # A row of the trash: the name, the word removed where a state stands and
  # whose login it was. The pane says when it went.
  assert_line --index 2 "  ▸ other         removed     no login was recorded"
  assert_line --index 4 "    nothing was recorded about this account"
  assert_line --index 5 --regexp '^    removed .*, kept 30 days$'
}

@test "account: an empty trash says so rather than drawing nothing" {
  ui_utf8
  _acct_window 24 100
  _ACCT_VIEW="trash"
  _accounts_load_trash_rows
  assert_equal "$_ACCT_N" 0
  run _acct_text
  assert_line --index 0 "  Claude accounts (box main)"
  assert_line --index 2 "  The trash is empty"
  assert_line --index 3 "  ↑/↓ move  ⏎ restore  esc back  q close"
  assert_equal "${#lines[@]}" 4
}

@test "account: the list names the trash on its status line only when there is one" {
  ui_utf8
  _acct_window 24 100
  _mk_account one
  _ACCT_VIEW="live"
  _accounts_load_rows one
  _ACCT_TRASH_N=0
  run _acct_text
  refute_output --partial "trash"
  # No status line at all: the key hints follow the pane's two lines.
  assert_line --index 4 "    what every box uses until you pin it to a named account"
  assert_line --index 5 "    cannot be renamed or removed"
  assert_line --index 6 "  ↑/↓ move  ⏎ switch or edit  q close"
  _ACCT_TRASH_N=2
  run _acct_text
  # At column 3, right above the key hints, with the key that opens it.
  assert_line --index 6 "  → trash (2)"
  assert_line --index 7 "  ↑/↓ move  ⏎ switch or edit  q close"
}

@test "account: the status line never widens the narrowest supported frame" {
  # The trash and the held logins are named on the status line and not among
  # the key hints, which fill the narrowest window. A line too long for the
  # window is cut at its end, where the command for the held logins stands:
  # the key that opens the trash stays.
  ui_utf8
  _acct_window 24 44
  _mk_account one
  _ACCT_VIEW="live"
  _accounts_load_rows one
  _ACCT_TRASH_N=99
  _ACCT_HELD_N=99
  _acct_frame > "$TEST_TEMP/frame.out"
  run _acct_widest "$TEST_TEMP/frame.out"
  assert [ "$output" -le 43 ]
  assert [ "$output" -ge 40 ]
  run _acct_text
  assert_line --regexp '^  → trash \(99\)  held \(99\): cleat ac.*…$'
}

@test "account: the picker crosses to the trash and restores from it" {
  _pass_gates
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_account keep
  _mk_account work
  _account_trash work
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  # Right into the trash, Enter on its only row, then quit.
  _acct_keys RIGHT ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: left comes back to the live list without acting" {
  _pass_gates
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_account keep
  _mk_account work
  _account_trash work
  # Enter AFTER the left arrow, so the assertion proves which list the picker
  # was actually on. A left arrow that did nothing would leave Enter on the
  # trash row, and the restore would be the thing that ran.
  _acct_keys RIGHT LEFT ENTER QUIT QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: enter on an empty trash does not close the picker" {
  # Pressing Enter on nothing is an ordinary thing to do. Ending the verb there
  # would throw the user back to a shell prompt for a keypress that means
  # nothing.
  _pass_gates
  _acct_window 24 100
  _mk_account keep
  _acct_keys RIGHT ENTER OTHER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  # The empty trash stood before enter, after it and after the key that does
  # nothing. All four keys were read: the screen closed on the last.
  assert_equal "$(printf '%s\n' "$output" | grep -c "The trash is empty")" 3
  # Nothing was handed to a restore: no line of one was printed and the
  # frame never gave way, so the cursor was hidden once, as the screen
  # opened.
  refute_output --partial "No removed account"
  refute_output --partial "already an account"
  refute_output --partial "✖"
  assert_equal "$(printf '%s\n' "$output" | grep -o "$(printf '\033')\[?25l" | grep -c .)" 1
  run cat "$TEST_TEMP/kp"
  assert_output 4
}

@test "account: removing the last account shows the trash instead of dropping out" {
  # The account just removed is in the trash and nowhere else. Being thrown to
  # a shell prompt with a command to retype is the unfriendliness this is about.
  _pass_gates
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_account work
  _account_trash work
  _acct_keys ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Showing the trash"
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: restoring the wrong lookalike is still refused through the picker" {
  # A dash is legal inside an account name, so `*-work` also matches
  # `<stamp>-my-work`. The picker hands a NAME to the restore, which splits on
  # the stamp, so the lookalike must stay where it is.
  _pass_gates
  _term_rows() { echo 24; }; _term_cols() { echo 100; }
  _mk_account keep
  _mk_account my-work
  _account_trash my-work
  _acct_keys RIGHT ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/my-work" ]
}

@test "account: a restore prints its receipt in the frame's place and the trash comes back under it" {
  _pass_gates
  _acct_window 24 100
  _mk_account keep
  _mk_account work
  _mk_account other
  _account_trash work
  _account_trash other
  _acct_keys RIGHT ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  # The frame gives way: up onto the blank line the region opened with,
  # everything below erased, the cursor shown for the printed lines.
  run cat "$TEST_TEMP/tui.out"
  assert_output --partial $'\r\033[1A\033[J\033[?25h'
  # One blank line above the receipt: the one the region opened with.
  _acct_shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run sed -n '/⏎ restore  esc back  q close/,/Restored/p' "$TEST_TEMP/shown"
  assert_output --regexp $'q close\n\n  ✔ Restored other\n'
  # Under the receipt: one blank line, then the trash. The cursor is hidden
  # again for it, as it was when the screen opened.
  run bash -c 'sed -n "/Pin a box to it with cleat account other/,/^  Claude accounts/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 3
  run grep -o $'\033\\[?25l' "$TEST_TEMP/tui.out"
  assert_equal "${#lines[@]}" 2
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line --regexp "Restored .*other"
  # The trash of two before the restore, of one after it, listed anew.
  assert_line "  Trash: 2 accounts, kept 30 days"
  assert_line "  Trash: 1 account, kept 30 days"
  refute_output --partial "Cancelled."
  assert [ -d "$CLEAT_ACCOUNTS_DIR/other" ]
  assert [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: with no named account left the trash is the first level: esc and the left arrow close the screen and the key hints name no way back" {
  # There is no list to go back to. On the screen kit esc goes one level
  # back, so it would have gone to a list of the shared login alone, which
  # shows the trash again under one more copy of the same line, on every
  # press. Esc and the left arrow close the screen there, as in the trash of
  # cleat session: until 2026-11-21 the left arrow did nothing.
  _pass_gates
  _acct_window 24 100
  _mk_account work
  _account_trash work
  local key
  for key in ESC LEFT; do
    _acct_keys OTHER "$key" OTHER OTHER
    _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
    run _acct_shown "$TEST_TEMP/tui.out"
    assert_equal "$(printf '%s\n' "$output" | grep -c "No named accounts left. Showing the trash.")" 1
    assert_line "  ↑/↓ move  ⏎ restore  q close"
    refute_output --partial "esc back"
    # The line stands under one blank line and the trash under one more.
    run head -c 400 "$TEST_TEMP/tui.out"
    assert_output --regexp $'^\n\033\\[\\?25l\r\033\\[1A\033\\[J\033\\[\\?25h\n[^\n]*No named accounts left\\. Showing the trash\\.[^\n]*\n\n\033\\[\\?25l  [^\n]*Claude accounts'
    # Two keys were read: one that does nothing, then the key that closed
    # the screen.
    run cat "$TEST_TEMP/kp"
    assert_output 2
    assert [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  done
}

@test "account: a restore from the trash an emptied list opened on gives the list back to esc" {
  _pass_gates
  _acct_window 24 100
  _mk_account work
  _mk_account other
  _account_trash work
  _account_trash other
  # Enter restores the first row. Esc then goes back to the accounts, where
  # the restored one stands. Then q closes.
  _acct_keys ENTER ESC OTHER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "  ↑/↓ move  ⏎ restore  q close"
  assert_line "  ↑/↓ move  ⏎ restore  esc back  q close"
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ switch or edit")" 2
  run cat "$TEST_TEMP/kp"
  assert_output 4
}

@test "account: a restore that is refused in the trash an emptied list opened on leaves the trash the first level" {
  # The mark that makes the trash the first level is cleared when a restore
  # gave the list something to show. A restore that is refused gave it
  # nothing: the lock of the accounts held by another command is one way.
  # With the mark cleared all the same, esc went back to a list with nothing
  # in it, which showed the trash again under one more copy of the line that
  # says so, on every press.
  _pass_gates
  _acct_window 24 100
  _mk_account work
  _account_trash work
  _account_do_restore() { echo "REFUSED-RESTORE $1"; return 1; }
  _acct_keys ENTER ESC OTHER
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "REFUSED-RESTORE work"
  assert_equal "$(printf '%s\n' "$output" | grep -c "No named accounts left. Showing the trash.")" 1
  # The trash before the restore and again under its refusal, each time with
  # no way back among its key hints.
  assert_equal "$(printf '%s\n' "$output" | grep -c "^  ↑/↓ move  ⏎ restore  q close\$")" 2
  refute_output --partial "esc back"
  # Two keys were read: enter, then esc, which closed the screen.
  run cat "$TEST_TEMP/kp"
  assert_output 2
  assert [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: the line that says no named account is left stands right under the receipt of the removal that emptied the list" {
  # The frame gives way to printed lines once. When the list is found empty
  # with the frame still standing (the screen opened on it), the line gets
  # the blank line every printed line of the screen starts under. After a
  # removal the receipt already stands there: a second blank line would
  # part the line from the removal it follows from.
  _pass_gates
  _acct_window 24 100
  _mk_account only
  _is_interactive() { return 0; }
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< "y" > "$TEST_TEMP/tui.out"
  assert [ ! -d "$CLEAT_ACCOUNTS_DIR/only" ]
  _acct_shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  # The receipt, then the line, with nothing between them.
  run bash -c 'sed -n "/Removed only/,/No named accounts left/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 2
  # One blank line between the line and the trash, as under any printed line.
  run bash -c 'sed -n "/No named accounts left/,/^  Claude accounts/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 3
  run cat "$TEST_TEMP/shown"
  assert_line --partial "No named accounts left. Showing the trash."
  assert_line "  ↑/↓ move  ⏎ restore  q close"
}

@test "account: each view keeps its own cursor across the trash and back" {
  # The row enter acts on must be the row the cursor was left on. A right
  # arrow in the trash that stored the trash's cursor as the list's own would
  # bring the list back with the cursor on another account.
  _pass_gates
  _acct_window 24 100
  _mk_account aaa; _mk_account bbb; _mk_account ccc
  # The newer one is the trash's first row.
  _mk_trashed xxx 1788996400
  _mk_trashed yyy 1788996401
  # Down twice among the accounts (bbb), into the trash, down once there
  # (xxx), a right arrow that does nothing, back, into the trash again and
  # back. The row under the cursor in each of the nine frames.
  _acct_keys DOWN DOWN RIGHT DOWN RIGHT LEFT RIGHT ESC QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" | grep '▸' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([a-z]*\) .*$/\1/' "$TEST_TEMP/marks"
  assert_output "default
aaa
bbb
yyy
xxx
xxx
bbb
xxx
bbb"
}

@test "account: cleat account trash lists the removed ones" {
  _mk_trashed work 1788996400 "gone@example.com"
  run _accounts_trash_text
  assert_success
  assert_output --partial "work"
  assert_output --partial "gone@example.com"
  assert_output --partial "cleat account restore"
}

@test "account: cleat account trash says the trash is empty rather than printing a bare header" {
  run _accounts_trash_text
  assert_success
  assert_output --partial "empty"
}

@test "account: the plain list points at the trash when something is in it" {
  # The picker advertises it on its status line. Without this the non-TTY path
  # is the one place a removed account is invisible.
  _mk_account keep
  _mk_trashed work 1788996400
  run _accounts_picker_text main "$CN"
  assert_success
  assert_output --partial "1 in the trash"
}

@test "account: an empty account list still points at the trash" {
  _mk_trashed work 1788996400
  run _accounts_picker_text main "$CN"
  assert_success
  assert_output --partial "No named accounts yet"
  assert_output --partial "1 in the trash"
}

@test "account: renaming moves the store and every pin follows it" {
  # Without the pin rewrite every box pinned to the old name silently falls
  # back to the shared store at its next attach, which reads as being logged
  # out by cleat.
  _mk_account work
  _box_account_write "$CN" work
  run _account_rename work other
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/other" ]
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  run _box_account_read "$CN"
  assert_output "other"
}

@test "account: renaming onto an existing name is refused" {
  _mk_account work
  _mk_account other
  run _account_rename work other
  assert_failure
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

# ── the actions ────────────────────────────────────────────────────────────

@test "account: switching creates a clean store and pins the box" {
  _pass_gates
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "/login"
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
  run _box_account_read "$CN"
  assert_output "work"
}

@test "account: switching says what a shared conversation costs" {
  # Claude Code ties a conversation to the account that started it, and the
  # suppression it writes is silent at the time.
  _pass_gates
  _mk_account work
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "--resume"
}

@test "account: switching refuses an unusable name and pins nothing" {
  _pass_gates
  run _account_do_switch "Bad Name" main "$CN" "$TEST_TEMP/proj"
  assert_failure
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: switching back to default unpins the box and clears the staged copy" {
  _pass_gates
  _mk_account work
  _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
  [ ! -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json" ]
}

@test "account: switching refuses while the box has a live Claude session" {
  # A running session takes only part of a login change: the next token, not
  # the store path or the account identity it started with. The reason it is
  # told is pinned in regressions.bats.
  _mk_account work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "live Claude session"
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: switching still works with the daemon down" {
  # The verb is deliberately outside the preflight allowlist. _box_has_live_agent
  # answers "live" when it cannot read docker, which is the safe default where
  # it is used and the wrong one here.
  _mk_account work
  _daemon_up() { return 1; }
  container_exists() { return 1; }
  _box_has_live_agent() { return 0; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
}

@test "account: a box that predates the auth mount is told to recreate, not left broken" {
  # Without this /login would create the store inside the container filesystem
  # and cleat rm would destroy the login with no warning.
  _mk_account work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  _box_has_live_agent() { return 1; }
  docker() { case "$1" in exec) return 1 ;; *) return 0 ;; esac; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "cleat rm"
}

@test "account: the recreate remedy for a box without the account mount is a real command" {
  # It printed `cleat rm main then cleat main`, and `cleat main` is not a
  # command: the binary answers "Unknown command: main" with rc 1.
  _mk_account work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  _box_has_live_agent() { return 1; }
  docker() { case "$1" in exec) return 1 ;; *) return 0 ;; esac; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "cleat start main"
  refute_output --regexp "then [^ ]*cleat [^ ]*main"
}

@test "account: removing an account unpins the boxes that used it" {
  _pass_gates
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _mk_account work
  _box_account_write "$CN" work
  _mk_staged "$CN" 1
  run _account_do_remove work 1
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
  [ ! -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json" ]
}

@test "account: removing needs a terminal or --yes, and does nothing without either" {
  _pass_gates
  _is_interactive() { return 1; }
  _mk_account work
  run _account_do_remove work 0
  assert_success
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "    Nothing was removed. Run it again with --yes to answer yes."
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: removing refuses while a box pinned to it has a live session" {
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  run _account_do_remove work 1
  assert_failure
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

# ── the docker wiring ──────────────────────────────────────────────────────

@test "account: a pinned box gets the credential store env var" {
  _mk_account work
  _box_account_write "cleat-envtest" work
  _host_clip_cmd() { echo ""; }
  run exec_claude "cleat-envtest" --dangerously-skip-permissions
  run assert_docker_exec_has "CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-auth"
  assert_success
}

@test "account: an unpinned box gets no credential store env var at all" {
  # The default sentinel has to be byte-identical to the behaviour before this
  # feature existed, or every box that never runs the verb is a migration.
  _host_clip_cmd() { echo ""; }
  run exec_claude "cleat-envtest2" --dangerously-skip-permissions
  run grep -c "CLAUDE_SECURESTORAGE_CONFIG_DIR" "$DOCKER_CALLS"
  assert_output "0"
}

@test "account: a pinned box skips the macOS Keychain seed" {
  # The seed compares token EXPIRY and never identity, so on a Mac it would
  # quietly restore the Keychain's account about eight hours after a switch.
  _mk_account work
  _box_account_write "cleat-seedtest" work
  _host_clip_cmd() { echo ""; }
  _seed_macos_credentials() { : > "$TEST_TEMP/seeded"; }
  run exec_claude "cleat-seedtest" --dangerously-skip-permissions
  [ ! -f "$TEST_TEMP/seeded" ]
}

@test "account: an unpinned box still gets the macOS Keychain seed" {
  _host_clip_cmd() { echo ""; }
  _seed_macos_credentials() { : > "$TEST_TEMP/seeded"; }
  run exec_claude "cleat-seedtest2" --dangerously-skip-permissions
  [ -f "$TEST_TEMP/seeded" ]
}

@test "account: the per-box auth directory is created before any docker run" {
  # A missing bind source makes Docker create a DIRECTORY at the target, which
  # is the failure that once broke git host-wide.
  run _generate_home_overlay "cleat-overlay" "$TEST_TEMP/ws" "key"
  assert_success
  [ -d "$CLEAT_RUN_DIR/cleat-overlay/auth" ]
  [ "$(stat -c '%a' "$CLEAT_RUN_DIR/cleat-overlay/auth" 2>/dev/null || stat -f '%Lp' "$CLEAT_RUN_DIR/cleat-overlay/auth")" = "700" ]
}

@test "account: a planted symlink where the auth directory goes is replaced" {
  mkdir -p "$CLEAT_RUN_DIR/cleat-overlay2"
  ln -s "$TEST_TEMP/outside" "$CLEAT_RUN_DIR/cleat-overlay2/auth"
  run _generate_home_overlay "cleat-overlay2" "$TEST_TEMP/ws" "key"
  assert_success
  [ ! -L "$CLEAT_RUN_DIR/cleat-overlay2/auth" ]
  [ -d "$CLEAT_RUN_DIR/cleat-overlay2/auth" ]
}

# ── the picker ─────────────────────────────────────────────────────────────

# The keys of a walk. The account screen is on the screen kit and reads its
# keys through the kit's reader, so this is the seam every screen's tests
# share (ui_keys, test/setup.bash) under the name the tests of this file have
# always used. Once the words are spent every read is answered QUIT and a
# screen that never leaves on it ends its test with the reason.
_acct_keys() { ui_keys "$@"; }

# A walk whose window changes under it. The word RESIZE:<rows>x<columns> among
# the keys makes the terminal that size, then counts as a key that does
# nothing. No signal tells the screen: it reads the window before every frame.
_acct_keys_resizing() {
  ui_keys "$@"
  eval "_ui_key_plain() $(declare -f _ui_key | sed 1d)"
  _ui_key() {
    _ui_key_plain
    case "$_UI_KEY" in
      RESIZE:*)
        local size="${_UI_KEY#RESIZE:}"
        eval "_term_rows() { echo ${size%x*}; }; _term_cols() { echo ${size#*x}; }"
        _UI_KEY=OTHER ;;
    esac
  }
}

# The window of a test, as rows and columns.
_acct_window() { eval "_term_rows() { echo ${1:-24}; }; _term_cols() { echo ${2:-100}; }"; }

# The list's frame for the rows a test loaded, one line a frame line, as the
# screen kit would write it: the colours and the erase at each line's end are
# in. The window is the test's own. bats drops the empty lines of an output,
# so in $lines the title is 0, the path 1 and the first row 2.
_acct_frame() {
  _ui_colours
  # The head of the box every test of this file walks, unless the test set
  # another.
  if [ -z "$_ACCT_WHAT" ]; then _accounts_head main; fi
  _ACCT_GEOM_DIRTY=1
  _accounts_list_frame
  printf '%s\n' "$_UI_F"
}

# The menu's frame for one row of the loaded list, the same way.
_acct_menu() {   # $1 = the row, $2 = the menu's cursor
  _ui_colours
  _ui_measure
  _ACCT_CURSOR="$1"
  _ACCT_MENU="$2"
  _accounts_menu_frame
  printf '%s\n' "$_UI_F"
}

# Either frame as a terminal shows it: no escape sequence left.
_acct_text() { _acct_frame | sed $'s/\033\\[[0-9;]*[A-Za-z]//g'; }
_acct_menu_text() { _acct_menu "$@" | sed $'s/\033\\[[0-9;]*[A-Za-z]//g'; }

# How many lines a file of frame lines holds, the empty ones counted.
_acct_count() { wc -l < "$1" | tr -d ' '; }

# What a walk wrote, as text in the order it was written: a new line where a
# paint ends (its erase below the frame and the return to column 1), then no
# escape sequence and no carriage return left. Each frame's lines stand on
# lines of their own, the first after the way up of the paint before it.
# Widest line of a file by the kit's own budget of columns (_ui_width).
_acct_rows_widest() {   # $1 = a file of plain lines
  local l m=0
  while IFS= read -r l; do
    _ui_width "$l"
    if [ "$_UI_T" -gt "$m" ]; then m="$_UI_T"; fi
  done < "$1"
  echo "$m"
}

_acct_shown() {   # $1 = the file a walk wrote into
  sed $'s/\033\\[J\r\033\\[[0-9]*A/\\\n/g' "$1" | sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' | tr -d '\r'
}

# Widest line of a draw in the columns the screen kit budgets: two for each
# glyph a terminal may draw wide (the arrows, the ellipsis, the dots) and one
# for the cursor's mark and the enter sign. No line a builder makes passes
# the window's last column but one.
_acct_widest() {   # $1 = a file of frame lines
  sed $'s/\033\\[[0-9;]*[A-Za-z]//g' "$1" \
    | sed 's/↑/^^/g; s/↓/vv/g; s/→/>>/g; s/←/<</g; s/…/../g; s/·/../g; s/●/oo/g; s/○/oo/g; s/▸/>/g; s/⏎/E/g; s/✔/v/g; s/✖/x/g' \
    | awk '{ n = length($0); if (n > m) m = n } END { print m + 0 }'
}

# Counts frames of the list of accounts in the output of a walk. Not by
# "↑/↓ move", which the menu's key hints carry too.
_acct_hints() { printf '%s\n' "$output" | grep -c "⏎ switch or edit"; }

@test "account: the list's frame is the title, the accounts directory, a row an account, the pane and the key hints" {
  pin_host_linux
  ui_utf8
  _acct_window 24 80
  _account_ensure_dir lab-a
  _account_ensure_dir work
  _account_meta_set lab-a who a@example.com
  _account_meta_set work who b@example.com
  _accounts_load_rows default
  run _acct_text
  assert_line --index 0 "  Claude accounts (box main)"
  assert_line --index 1 "  ~/.config/cleat/accounts"
  # The name at column 5, the state at column 19, the login at column 31 and
  # the word now at column 75 on the account the box uses.
  assert_line --index 2 "  ▸ default       shared      your own ~/.claude login                    now"
  assert_line --index 3 "    lab-a         signed out  a@example.com"
  assert_line --index 4 "    work          signed out  b@example.com"
  assert_line --index 5 "    what every box uses until you pin it to a named account"
  assert_line --index 6 "    cannot be renamed or removed"
  assert_line --index 7 "  ↑/↓ move  ⏎ switch or edit  q close"
  assert_equal "${#lines[@]}" 8
  # One blank line after the head, one above the pane and one above the key
  # hints. No other.
  _acct_frame | sed $'s/\033\\[[0-9;]*[A-Za-z]//g' > "$TEST_TEMP/frame.out"
  run grep -n '^$' "$TEST_TEMP/frame.out"
  assert_output "3:
7:
10:"
}

@test "account: the word now marks the account the box uses and nothing else does" {
  pin_host_linux
  # Ruling R4 of the screen kit's plan. Until 2026-11 a green bullet stood
  # beside the cursor on that row.
  ui_utf8
  _acct_window 24 80
  _account_ensure_dir lab-a
  _account_ensure_dir work
  _accounts_load_rows work
  run _acct_text
  assert_line --index 2 "  ▸ default       shared      your own ~/.claude login"
  assert_line --index 3 "    lab-a         signed out  not used yet"
  assert_line --index 4 "    work          signed out  not used yet                                now"
  refute_output --partial "•"
  # Dim, as a tag is, on the row under the cursor too. With the colours in,
  # an empty line of the frame is no empty line of the output: the first row
  # is line 3.
  _ACCT_CURSOR=2
  run _acct_frame
  assert_line --index 5 --partial $'\033[2mnow\033[0m'
}

@test "account: under the cursor the name is bold and the rest of the row loses its dim" {
  pin_host_linux
  ui_utf8
  _acct_window 24 80
  _account_ensure_dir lab-a
  _account_meta_set lab-a who a@example.com
  _accounts_load_rows default
  _ACCT_CURSOR=1
  run _acct_frame
  # Off the cursor: the name in the default colour, the state and the login
  # dim with the tag. With the colours in, an empty line of the frame is no
  # empty line of the output: the first row is line 3.
  assert_line --index 3 --partial $'    default     \033[2m  shared      your own ~/.claude login'
  # Under it: the cyan mark at column 3, the name bold, the rest plain.
  assert_line --index 4 $'  \033[0;36m▸\033[0m \033[1mlab-a       \033[0m  signed out  a@example.com\033[K'
}

@test "account: the pane keeps its two lines for a row that has nothing to say" {
  # The foot must not move when the cursor does.
  _acct_window 24 100
  _mk_account one
  _accounts_load_rows one
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 10
  _ACCT_D1[1]=""
  _ACCT_D2[1]=""
  _ACCT_CURSOR=1
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 10
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 10
}

@test "account: the frame normalises a hostile cursor and offset instead of aborting" {
  # A negative subscript aborts bash 3.2 outright and silently renders the
  # wrong rows on bash 5.
  ui_utf8
  _acct_window 24 100
  _mk_account one
  _accounts_load_rows one
  _ACCT_CURSOR=-5
  _ACCT_OFFSET=-9
  run _acct_text
  assert_success
  assert_line --index 2 --regexp '^  ▸ default '
  assert_equal "${#lines[@]}" 7
  _ACCT_CURSOR=""
  _ACCT_OFFSET=""
  run _acct_text
  assert_success
  assert_line --index 2 --regexp '^  ▸ default '
  _ACCT_CURSOR=99
  _ACCT_OFFSET=99
  run _acct_text
  assert_success
  assert_line --index 3 --regexp '^  ▸ one '
}

@test "account: the viewport is sized from the terminal" {
  local i
  for i in 1 2 3 4 5 6 7 8 9; do _mk_account "acct$i"; done
  _term_rows() { echo 14; }; _term_cols() { echo 100; }
  _accounts_load_rows one
  _accounts_measure "$_ACCT_N"
  # 14 rows - 9 of chrome = 5 rows. A list of ten is cut by them, so one more
  # goes to the status line that says which of the ten are shown: 4. Until
  # 2026-11 the frame had no such line and nothing said a list was cut.
  assert_equal "$_ACCT_PAGE" 4
  assert_equal "$_ACCT_SAYS" 1
  # A window that holds the whole list has no status line to give a row to:
  # ten rows and nine lines are 19.
  _term_rows() { echo 19; }
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_PAGE" 10
  assert_equal "$_ACCT_SAYS" 0
  # One row less and it is cut: 18 - 9 - 1.
  _term_rows() { echo 18; }
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_PAGE" 8
  assert_equal "$_ACCT_SAYS" 1
  # A trash or a held login to name takes the row as well, whole list or not.
  _term_rows() { echo 30; }
  _ACCT_TRASH_N=1
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_PAGE" 10
  assert_equal "$_ACCT_SAYS" 1
  _ACCT_TRASH_N=0
  _ACCT_HELD_N=1
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_SAYS" 1
  _ACCT_HELD_N=0
  _ACCT_VIEW=trash
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_SAYS" 1
  # The fewest rows of all still leave the cursor a row.
  _ACCT_VIEW=live
  _term_rows() { echo 5; }
  _accounts_measure "$_ACCT_N"
  assert_equal "$_ACCT_PAGE" 1
  # A measure clears the mark that asked for it.
  assert_equal "$_ACCT_GEOM_DIRTY" 0
}

@test "account: a list the window cuts says on its status line which rows it shows and follows the cursor" {
  ui_utf8
  local i
  for i in 1 2 3 4 5 6 7 8 9; do _mk_account "acct$i"; done
  _acct_window 14 100
  _accounts_load_rows default
  run _acct_text
  assert_line --index 2 --regexp '^  ▸ default '
  assert_line --index 5 --regexp '^    acct3 '
  assert_line --index 8 "  1-4 of 10"
  # 13 lines in a window of 14: the frame keeps one row of what stood above.
  _acct_frame > /dev/null
  assert_equal "$_UI_N" 13
  _ACCT_CURSOR=9
  run _acct_text
  assert_line --index 2 --regexp '^    acct6 '
  assert_line --index 5 --regexp '^  ▸ acct9 '
  assert_line --index 8 "  7-10 of 10"
  # The window stays put while the cursor is inside it: one row up and the
  # same four accounts are shown.
  _acct_frame > /dev/null
  _ACCT_CURSOR=8
  run _acct_text
  assert_line --index 2 --regexp '^    acct6 '
  assert_line --index 4 --regexp '^  ▸ acct8 '
  assert_line --index 8 "  7-10 of 10"
  _acct_frame > /dev/null
  _ACCT_CURSOR=9
  # With a trash the two share the line, the counter first.
  _ACCT_TRASH_N=3
  run _acct_text
  assert_line --index 8 "  7-10 of 10  → trash (3)"
  # The trash counts its own.
  _ACCT_VIEW=trash
  for i in 1 2 3 4 5 6; do _mk_trashed "gone$i" "178899640$i"; done
  _accounts_load_trash_rows
  _ACCT_CURSOR=0
  run _acct_text
  assert_line --index 8 "  Trash: 1-4 of 6, kept 30 days"
}

@test "account: the cursor cannot end up on a row that is not drawn" {
  _mk_account one; _mk_account two
  _ACCT_PAGE=1
  _ACCT_CURSOR=99
  _ACCT_OFFSET=99
  _accounts_clamp 2
  [ "$_ACCT_CURSOR" -eq 1 ]
  [ "$_ACCT_OFFSET" -eq 1 ]
}

@test "account: a row is cut to the window, never wrapped" {
  ui_utf8
  _acct_window 24 50
  _mk_account one
  _account_meta_set one who "a-very-long-email-address-that-would-wrap@some-long-domain.example.com"
  _accounts_load_rows one
  _acct_frame > "$TEST_TEMP/frame.out"
  # No line passes the window's last column but one, by the kit's budget: two
  # columns for the ellipsis and the arrows.
  run _acct_widest "$TEST_TEMP/frame.out"
  assert [ "$output" -le 49 ]
  assert [ "$output" -ge 46 ]
  run _acct_text
  # The login is the part that is cut. On the row of the account in use it
  # ends one column before the tag.
  assert_line --index 3 "    one           ok          a-very-long…  now"
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    one           ok          a-very-long-email…"
}

@test "account: the shared login is always the first row, so the picker is not a one-way door" {
  _mk_account one
  _accounts_load_rows one
  [ "${_ACCT_NAME[0]}" = "default" ]
  [ "$_ACCT_STORED" -eq 1 ]
}

@test "account: the shared login row is marked when no account is pinned" {
  _mk_account one
  _accounts_load_rows default
  [ "${_ACCT_MARK[0]}" = "1" ]
}

@test "account: the picker puts a box back on the shared login" {
  _pass_gates
  _mk_account one
  _box_account_write "$CN" one
  _acct_keys ENTER ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: the shared login cannot be renamed or removed" {
  _pass_gates
  _mk_account one
  _acct_keys ENTER DOWN DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "nothing to rename or remove"
  [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
}

@test "account: default is refused as a stored account name" {
  # It is the sentinel every staging path reads as "no account", so a real
  # directory of that name could be pinned and then never staged.
  run _validate_account_name default
  assert_failure
}

@test "account: q closes the list with nothing printed under it" {
  # Nothing was pending, so there is nothing to call cancelled: the frame
  # stays, one blank line under it. The cursor and echo come back.
  _acct_window 24 100
  _mk_account one
  _acct_keys QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Cancelled."
  # The way out, after the one paint: down the frame's ten lines less one,
  # two newlines, the cursor shown. Nothing after it.
  assert_output --regexp $'\033\\[J\r\033\\[9A\033\\[9B\r\n\n\033\\[\\?25h$'
}

@test "account: esc closes the list as q does" {
  _acct_window 24 100
  _mk_account one
  _acct_keys ESC OTHER
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Cancelled."
  assert_equal "$(_acct_hints)" 1
  run cat "$TEST_TEMP/kp"
  assert_output 1
}

@test "account: a second run of the screen in one shell starts on its first row with a way back from the trash" {
  # What a run before left in the shell is not this run's: a cursor on its
  # third row, a trash that was the first level.
  _pass_gates
  _acct_window 24 100
  _mk_account one; _mk_account two
  _mk_trashed gone 1788996400
  _ACCT_CURSOR=2
  _ACCT_FORCED=1
  _acct_keys RIGHT QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line --regexp '^  ▸ default '
  refute_line --regexp '^  ▸ two '
  assert_line "  ↑/↓ move  ⏎ restore  esc back  q close"
}

@test "account: the screen of another box names that box in its title" {
  _acct_window 24 100
  _mk_account one
  _acct_keys QUIT
  _accounts_picker_tui dev "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "  Claude accounts (box dev)"
}

@test "account: an unknown key is a no-op and does not close the picker" {
  # Every printable key except q collapses to OTHER. OTHER must fall
  # through to a redraw. So must space and, among the accounts, the left
  # arrow.
  _acct_window 24 100
  _mk_account one
  _acct_keys OTHER SPACE LEFT QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  # Four keys were read, each after a paint of the list. The screen was
  # closed once, by the fourth.
  assert_equal "$(_acct_hints)" 4
  run cat "$TEST_TEMP/kp"
  assert_output 4
}

@test "account: the cursor cannot leave the list" {
  # Up on the first row and down on the last stay where they are, so enter
  # always acts on a row that is drawn.
  ui_utf8
  _pass_gates
  _acct_window 24 100
  _mk_account one; _mk_account two
  _acct_keys UP DOWN DOWN DOWN DOWN UP QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" | grep '▸' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([a-z]*\) .*$/\1/' "$TEST_TEMP/marks"
  assert_output "default
default
one
two
two
two
one"
}

@test "account: the picker switches the box to the highlighted account" {
  _pass_gates
  _mk_account one
  _acct_keys DOWN ENTER ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "one"
}

@test "account: the picker hands a switch no assumed yes and no restart of a session mid-turn" {
  # What the picker hands the switch, read off a stand-in for it: the
  # account under the cursor, the box, its container and its project. Then
  # two words that only a flag of the typed command may set. The fifth is a
  # yes to handing over a live session, which nobody gave here. The sixth
  # restarts that session mid-turn, which loses its reply. No test walks the
  # picker onto a box with a live session, so nothing else reads them.
  _pass_gates
  _mk_account one
  _account_do_switch() { printf 'SWITCH'; printf ' [%s]' "$@"; printf '\n'; }
  _acct_keys DOWN ENTER ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "SWITCH [one] [main] [$CN] [$TEST_TEMP/proj] [0] [0]"
}

@test "account: the picker comes back to the list after an action" {
  _pass_gates
  _mk_account one
  _acct_keys ENTER ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  [ "$(printf '%s\n' "$output" | grep -c "⏎ switch or edit")" -ge 2 ]
}

@test "account: a refused switch, rename and remove and a name whose input ended each bring the list back under strict mode and end nothing" {
  # The three actions of the menu answer 1 when they are refused and the
  # typed line answers 1 when its input ends. cleat runs under set -e, where
  # a command that answers 1 ends the verb: the reason would be the last line
  # printed, the list would not come back and the status would be 1. Each of
  # the four is followed by `|| true` for that. A sourced test has no set -e,
  # so the picker runs here at the top level of a shell that sourced the real
  # file, as cleat runs it, with stand-ins that refuse.
  _mk_account lab-a
  local walk='
    source "$1"
    case "$-" in *e*) echo "strict mode is on" ;; esac
    CLEAT_ACCOUNTS_DIR="$2/home/.config/cleat/accounts"
    CLEAT_BOX_ACCOUNTS_DIR="$2/home/.config/cleat/box-accounts"
    CLEAT_RUN_DIR="$2/home/.config/cleat/run"
    CLEAT_PROJECTS_DIR="$2/home/.config/cleat/projects"
    _ui_terminal() { return 0; }
    _is_interactive() { return 0; }
    _term_rows() { echo 24; }; _term_cols() { echo 80; }
    curl() { cat >/dev/null 2>&1; return 7; }
    _account_do_switch() { echo "REFUSED-SWITCH $1"; return 1; }
    _account_do_rename() { echo "REFUSED-RENAME $1 $2"; return 1; }
    _account_do_remove() { echo "REFUSED-REMOVE $1 $2"; return 1; }
    _accounts_picker_tui main cleat-proj-abcdef12 "$2/proj" < <(printf "$3")
    echo "picker-rc=$?"
  '
  # Down to the account, its menu, Use here. Its menu again, Rename, a name.
  # Its menu again, Remove. Then q.
  run bash -c "$walk" _ "$CLI" "$TEST_TEMP" '\033[B\n\n\n\033[B\nnewname\n\n\033[B\033[B\nq'
  assert_success
  assert_line "strict mode is on"
  assert_line --partial "REFUSED-SWITCH lab-a"
  assert_line --partial "REFUSED-RENAME lab-a newname"
  assert_line --partial "REFUSED-REMOVE lab-a 0"
  assert_line --partial "picker-rc=0"
  # The list as it opened, with the cursor moved and again under each of the
  # three refusals.
  assert_equal "$(_acct_hints)" 5
  # The menu's second row, then the input ends at the typed line: no name, so
  # the account is kept and the list is back before the screen closes.
  run bash -c "$walk" _ "$CLI" "$TEST_TEMP" '\033[B\n\033[B\n'
  assert_success
  assert_line --partial "New name:"
  assert_line --partial "Kept."
  refute_output --partial "REFUSED"
  assert_line --partial "picker-rc=0"
  assert_equal "$(_acct_hints)" 3
}

@test "account: backing out of the menu prints nothing and paints the list in its place" {
  ui_utf8
  _acct_window 24 100
  _mk_account one
  # Esc, the left arrow and the menu's fourth row each go one level back.
  _acct_keys ENTER ESC ENTER LEFT ENTER DOWN DOWN DOWN ENTER QUIT
  eval "_accounts_load_rows_real() $(declare -f _accounts_load_rows | sed 1d)"
  _accounts_load_rows() { printf 'x' >> "$TEST_TEMP/loads"; _accounts_load_rows_real "$@"; }
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  refute_output --partial "Cancelled."
  refute_output --partial "is back on your shared login"
  refute_output --partial "nothing to rename or remove"
  # The list stood four times and the menu for six keys. Nothing but frames
  # was written: the region opened once and gave way to no printed line.
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ switch or edit")" 4
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ choose  esc back  q close")" 6
  run grep -o $'\033\\[?25l' "$TEST_TEMP/tui.out"
  assert_equal "${#lines[@]}" 1
  run cat "$TEST_TEMP/kp"
  assert_output 10
  # The rows were loaded once, as the screen opened. A way back from the
  # menu reads no file: the list is painted from the rows it holds.
  run cat "$TEST_TEMP/loads"
  assert_output "x"
}

@test "account: Enter opens the menu in the list's place and q there closes the whole screen" {
  # Ruling R1 of the screen kit's plan: q leaves the whole screen from any
  # depth. Until 2026-11 it went back to the list from the menu.
  ui_utf8
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _box_account_write "$CN" one
  _acct_keys DOWN ENTER QUIT OTHER
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Pin this box to this account"
  refute_output --partial "Cancelled."
  # The menu stays, one blank line under it: down its nine lines less one,
  # two newlines, the cursor shown. Nothing after it.
  assert_output --regexp $'\033\\[J\r\033\\[8A\033\\[8B\r\n\n\033\\[\\?25h$'
  # The list was painted twice and never again: q in the menu was the last
  # key read. Nothing was switched.
  assert_equal "$(_acct_hints)" 2
  run cat "$TEST_TEMP/kp"
  assert_output 3
  run _box_account_read "$CN"
  assert_output "one"
}

@test "account: the menu is the account's name, its login, four rows and the key hints" {
  pin_host_linux
  ui_utf8
  _acct_window 24 80
  _account_ensure_dir lab-a
  _account_meta_set lab-a who a@example.com
  _accounts_load_rows default
  run _acct_menu_text 1 0
  assert_line --index 0 "  lab-a"
  assert_line --index 1 "  a@example.com"
  assert_line --index 2 "  ▸ Use here  Pin this box to this account"
  assert_line --index 3 "    Rename    Give it a name you will recognise"
  assert_line --index 4 "    Remove    Move it to the trash (restorable for 30 days)"
  assert_line --index 5 "    Cancel    Leave it alone"
  assert_line --index 6 "  ↑/↓ move  ⏎ choose  esc back  q close"
  assert_equal "${#lines[@]}" 7
  # Nine lines with its two blank ones, counted as they are written.
  _acct_menu 1 0 > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 9
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 9
  # The menu of the shared login says what it is in its row's own words.
  # Until 2026-11 it read no login recorded yet.
  run _acct_menu_text 0 0
  assert_line --index 0 "  default"
  assert_line --index 1 "  your own ~/.claude login"
  # An account nobody signed in to yet, the same.
  _account_ensure_dir fresh
  _accounts_load_rows default
  run _acct_menu_text 1 0
  assert_line --index 0 "  fresh"
  assert_line --index 1 "  not used yet"
}

@test "account: in the menu down and up move the cursor between its four rows and stop at both ends" {
  ui_utf8
  _acct_window 24 100
  _mk_account one
  # Enter, then up on the first row, down four times and up once. The row
  # under the cursor in each of the seven frames of the menu.
  _acct_keys ENTER UP DOWN DOWN DOWN DOWN UP QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" | grep '^  ▸ [URC][a-z]* *[a-z]*  ' | grep -v '^  ▸ default' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([A-Z][a-z]*\).*$/\1/' "$TEST_TEMP/marks"
  assert_output "Use
Use
Rename
Remove
Cancel
Cancel
Remove"
}

@test "account: the menu opens on its first row every time, whatever row it was left on" {
  # A menu that came back on Remove because it was left there would have a
  # second enter remove: the row enter takes must be the one a person saw the
  # menu open on.
  ui_utf8
  _acct_window 24 100
  _mk_account one
  _acct_keys ENTER DOWN DOWN ESC ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" | grep '^  ▸ [URC][a-z]* *[a-z]*  ' | grep -v '^  ▸ default' > "$TEST_TEMP/marks"
  run sed 's/^  ▸ \([A-Z][a-z]*\).*$/\1/' "$TEST_TEMP/marks"
  assert_output "Use
Rename
Remove
Use"
}

@test "account: the menu's second row asks for a name and its third for the removal, each of the account under the cursor" {
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _mk_account two
  # A person at a terminal: the typed line answers with a name and the
  # question with yes.
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  _acct_keys DOWN DOWN ENTER DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< "renamed"
  assert_success
  assert_output --partial "New name: "
  assert [ -d "$CLEAT_ACCOUNTS_DIR/renamed" ]
  assert [ ! -d "$CLEAT_ACCOUNTS_DIR/two" ]
  assert [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
  # The list came back under the receipt with the new name.
  assert_equal "$(_acct_hints)" 4
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "This removes the login stored as"
  assert [ ! -d "$CLEAT_ACCOUNTS_DIR/one" ]
  assert [ -d "$CLEAT_ACCOUNTS_DIR/renamed" ]
}

@test "account: a remove from the menu asks first and a no keeps the account" {
  # The screen hands the removal a 0 for do not assume yes. A 1 there would
  # move the account to the trash on enter with its warning unread.
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _is_interactive() { return 0; }
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< "n"
  assert_success
  assert_output --partial "Remove it? [y/N] "
  assert_output --partial "Kept."
  assert [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
  # At the end of input too: no answer is a no.
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" < /dev/null
  assert_success
  assert [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
  # And Enter alone: the default of the question is no.
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< ""
  assert_success
  assert_output --partial "Kept."
  assert [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
}

@test "account: the hint under a refused name and the line about the shared login are folded to the window of the person who reads them" {
  # The hint is 107 columns wide and the line about the shared login 84. A
  # window of 80 broke each in the middle of a word, with the list drawn
  # again right under it. Both are folded at their spaces now, for a person
  # at a window. A pipe gets each on one line as before.
  _pass_gates
  _mk_account one
  local plain=$'s/\033\\[[0-9;]*m//g'
  # No terminal: one line.
  run _account_do_rename one "Bad Name"
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    Lowercase letters, digits, dash and underscore. Up to 31 characters, starting with a letter or a digit."
  # A person at a window of 80 columns, in each of the three places that
  # refuse a name: a switch, a rename and a held login saved under a name.
  _is_tty() { return 0; }
  _term_size() { printf '24 80'; }
  run _account_do_rename one "Bad Name"
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    Lowercase letters, digits, dash and underscore. Up to 31 characters,"
  assert_line "    starting with a letter or a digit."
  run _account_do_switch "Bad Name" main "$CN" "$TEST_TEMP/proj" 0 0
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    Lowercase letters, digits, dash and underscore. Up to 31 characters,"
  assert_line "    starting with a letter or a digit."
  run _account_do_adopt 1789028800-abc123 "Bad Name"
  assert_failure
  run sed "$plain" <<< "$output"
  assert_line "    starting with a letter or a digit."
  # The closing lines of the plain list and its pointer to the trash.
  _mk_account gone
  _account_do_remove gone 1 >/dev/null
  run _accounts_picker_text main "$CN"
  run sed "$plain" <<< "$output"
  assert_line "  Switch with cleat account <name> [box]. Back to your shared login with cleat"
  assert_line "  account default."
  assert_line "  Rename or remove with cleat account rename and cleat account rm."
  assert_line "  1 in the trash. See them with cleat account trash."
  _term_size() { printf '24 43'; }
  run _accounts_picker_text main "$CN"
  run sed "$plain" <<< "$output"
  assert_line "  Rename or remove with cleat account"
  assert_line "  rename and cleat account rm."
  assert_line "  1 in the trash. See them with cleat"
  assert_line "  account trash."
  _term_size() { printf '24 80'; }
  # Rename on the shared login, from its menu.
  _acct_window 24 80
  _is_interactive() { return 0; }
  _acct_keys ENTER DOWN ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_plain "$TEST_TEMP/tui.out"
  assert_output --partial "  ▸ Your shared login is not a stored account, so there is nothing to rename or
    remove."
}

@test "account: an empty line at New name keeps the account as it is" {
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _is_interactive() { return 0; }
  _acct_keys DOWN ENTER DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< ""
  assert_success
  assert_output --partial "New name: "
  assert_output --partial "Kept."
  assert [ -d "$CLEAT_ACCOUNTS_DIR/one" ]
}

@test "account: the lines of an action take the frame's place and the list comes back under them, once" {
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _acct_keys DOWN ENTER ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  # The menu gives way: the cursor steps up onto the blank line the region
  # opened with, everything below is erased and the cursor is shown.
  run cat "$TEST_TEMP/tui.out"
  assert_output --partial $'\r\033[1A\033[J\033[?25h'
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line --regexp "main.* is now on account .*one"
  # Under the receipt: one blank line, then the list with the word now on
  # the account the box was put on.
  assert_line --regexp '^  ▸ one .* now$'
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ switch or edit")" 3
  # The region was resumed once: the cursor hidden as it opened and again
  # for the list that came back.
  run grep -o $'\033\\[?25l' "$TEST_TEMP/tui.out"
  assert_equal "${#lines[@]}" 2
}

@test "account: an action's lines stand under one blank line and the list comes back under one more, with what the action changed" {
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _mk_account two
  _is_interactive() { return 0; }
  _ui_ask() { echo "    Remove it? [y/N] y"; return 0; }
  # The last account, down to Remove, enter, then q.
  _acct_keys DOWN DOWN ENTER DOWN DOWN ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  # Above the first line of the remove: the blank line the screen opened
  # under and no other.
  run sed -n '/⏎ choose  esc back  q close/,/This removes the login/p' "$TEST_TEMP/shown"
  assert_output --regexp $'q close\n\n  ! This removes the login stored as two$'
  # Under the receipt: one blank line, then the list.
  run sed -n '/Removed two/,/^  Claude accounts/p' "$TEST_TEMP/shown"
  assert_line --index 0 --partial "Removed two"
  assert_line --index 1 "  Claude accounts (box main)"
  assert_equal "${#lines[@]}" 2
  run bash -c 'sed -n "/Removed two/,/^  Claude accounts/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 3
  # The list that came back: the two rows that are left, the cursor on the
  # one that is now last. Its status line names the trash it now has.
  run sed -n '/Removed two/,$p' "$TEST_TEMP/shown"
  assert_line --index 3 --regexp '^    default '
  assert_line --index 4 --regexp '^  ▸ one '
  assert_line --index 7 "  → trash (1)"
  refute_line --regexp '^ +two '
}

@test "account: the rename's typed line first drops what was typed at the frame and nothing where no frame gave way to it" {
  # Enter, down, enter and a name typed before New name: was on the screen
  # would have renamed the account without the line being read. The drain is
  # the kit's and is asked for by the frame as it gives way (_UI_DRAIN).
  _pass_gates
  _acct_window 24 100
  _is_interactive() { return 0; }
  _mk_account one
  _ui_drain() { _UI_DRAIN=0; echo "DRAINED"; }
  _UI_DRAIN=1
  run _accounts_action_dispatch 1 one <<< "after"
  assert_success
  assert_line --index 0 "DRAINED"
  assert_line --index 1 --partial "New name: "
  assert [ -d "$CLEAT_ACCOUNTS_DIR/after" ]
  # With nothing asked for, nothing is dropped.
  _UI_DRAIN=0
  run _accounts_action_dispatch 1 after <<< "again"
  assert_success
  refute_output --partial "DRAINED"
  # The screen asks for it: the frame gave way before the rename ran.
  _acct_keys DOWN ENTER DOWN ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" <<< "third"
  assert_success
  assert_output --partial "DRAINED"
  assert [ -d "$CLEAT_ACCOUNTS_DIR/third" ]
}

@test "account: a backslash in a login is one backslash in the list, in the menu and in the plain list. An escape byte reaches none of them" {
  # A login and an organisation come from a file a server's answer was
  # written to. The frame is written as it is and so are the rows of the
  # plain lists: a backslash is a backslash, never the start of an escape.
  # The loader takes every control byte out.
  ui_utf8
  _acct_window 24 100
  _mk_account work
  printf 'who\t%s\norg\t%s\n' 'a\101b\\c'$'\033''[31m@example.com' 'Org\n\x41' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _accounts_load_rows default
  _ACCT_CURSOR=1
  run _acct_text
  assert_line --index 3 '  ▸ work          ok          a\101b\\c[31m@example.com'
  assert_line --index 4 '    Org\n\x41'
  # No byte of the login is an escape sequence of the frame.
  run _acct_frame
  refute_output --partial $'\033[31m'
  run _acct_menu_text 1 0
  assert_line --index 1 '  a\101b\\c[31m@example.com'
  _ui_terminal() { return 1; }
  run _accounts_picker_text main "$CN"
  assert_output --partial 'a\101b\\c[31m@example.com'
  assert_output --partial 'Org\n\x41'
  refute_output --partial $'\033[31m@'
  # The trash list, the same.
  _account_trash work
  run _accounts_trash_text
  assert_output --partial 'a\101b\\c[31m@example.com'
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  _ACCT_CURSOR=0
  run _acct_text
  assert_line --index 2 '  ▸ work          removed     a\101b\\c[31m@example.com'
  assert_line --index 3 '    Org\n\x41'
}

@test "account: a control byte in a plan or an organisation reaches no frame and no plain list, among the accounts and in the trash" {
  # The plan is read from the credential a box writes. The writer of the
  # meta file strips C0 and DEL alone, so a C1 control spelled in UTF-8
  # (C2 9B is CSI) reaches the file, as does anything a hand put there. The
  # loader's sanitizer is all that stands between such a text and the
  # terminal: with it gone from the two calls of the list, the cursor on
  # that row wiped the screen. Each of the four calls is held apart here:
  # the plan and the organisation carry different bytes, among the accounts
  # and in the trash.
  ui_utf8
  _acct_window 24 100
  _mk_account work
  printf 'who\t%s\nplan\t%s\norg\t%s\n' "w@example.com" $'p\033[2Jl\302\2332Jan' $'o\033[Hr\302\233Hg' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _accounts_load_rows default
  _ACCT_CURSOR=1
  # The escape byte is gone and its tail is text. The C1 control is a
  # question mark.
  run _acct_frame
  assert_output --partial "p[2Jl?2Jan · o[Hr?Hg"
  refute_output --partial $'\033[2J'
  refute_output --partial $'\033[H'
  refute_output --partial $'\302\2332J'
  refute_output --partial $'\302\233H'
  run _accounts_picker_text main "$CN"
  assert_output --partial "p[2Jl?2Jan · o[Hr?Hg"
  refute_output --partial $'\033[2J'
  refute_output --partial $'\033[H'
  refute_output --partial $'\302\2332J'
  refute_output --partial $'\302\233H'
  # The trash, whose loader reads the same two texts again.
  _account_trash work
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  _ACCT_CURSOR=0
  run _acct_frame
  assert_output --partial "p[2Jl?2Jan · o[Hr?Hg"
  refute_output --partial $'\033[2J'
  refute_output --partial $'\033[H'
  refute_output --partial $'\302\2332J'
  refute_output --partial $'\302\233H'
}

@test "account: a usage figure that is not digits is no figure, so no byte of it reaches the pane" {
  # The poll writes both figures as digits. The meta file is a file: one
  # edited by hand held an escape byte that went from the figure into the
  # pane's first line, the one text of the row arrays that did not pass a
  # check. A figure that is not digits is now shown as no figure.
  ui_utf8
  _acct_window 24 100
  _mk_account work
  printf 'who\t%s\nusage_at\t1788999990\nusage_five\t%s\nusage_week\t34\n' "w@example.com" $'1\033[2J2' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  run _account_usage_render work
  assert_success
  assert_output "7d 34%"
  printf 'who\t%s\nusage_at\t1788999990\nusage_five\t12\nusage_week\t%s\n' "w@example.com" $'3\033[H4' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  run _account_usage_render work
  assert_success
  assert_output "5h 12%"
  # Neither is a figure: nothing to render. The pane says so in its own
  # words.
  printf 'who\t%s\nusage_at\t1788999990\nusage_five\t%s\nusage_week\t%s\n' "w@example.com" $'1\033[2J2' "3x" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  run _account_usage_render work
  assert_failure
  assert_output ""
  _accounts_load_rows default
  _ACCT_CURSOR=1
  run _acct_frame
  refute_output --partial $'\033[2J'
  assert_output --partial "no usage recorded for this account"
  # A figure of digits is shown as before.
  printf 'who\t%s\nusage_at\t1788999990\nusage_five\t12\nusage_week\t34\n' "w@example.com" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  run _account_usage_render work
  assert_output "5h 12% · 7d 34%"
}

@test "account: the head names the box and the accounts directory, which is cut from its start and holds no control byte" {
  ui_utf8
  _acct_window 24 44
  _mk_account one
  _accounts_load_rows default
  CLEAT_ACCOUNTS_DIR="$HOME/.config/a-directory-with-a-long-name/cleat/accounts"
  _accounts_head dev
  run _acct_text
  assert_line --index 0 "  Claude accounts (box dev)"
  # 41 columns for the line, two of them for the ellipsis: the end of the
  # path, which is its telling part.
  assert_line --index 1 "  …rectory-with-a-long-name/cleat/accounts"
  # A newline in the directory's name would be a line more than the frame
  # counts.
  CLEAT_ACCOUNTS_DIR="$HOME/.config/cle"$'\n'"at/accounts"
  _accounts_head main
  _acct_frame > "$TEST_TEMP/frame.out"
  assert_equal "$_UI_N" 10
  run _acct_count "$TEST_TEMP/frame.out"
  assert_output 10
  run _acct_text
  assert_line --index 1 "  ~/.config/cleat/accounts"
}

@test "account: a long name in the trash is whole where the window has room" {
  ui_utf8
  _acct_window 24 80
  _mk_trashed a-very-long-account-name 1788996400 "gone@example.com"
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  run _acct_text
  assert_line --index 2 "  ▸ a-very-long-account-name  removed     gone@example.com"
}

@test "account: the name column is as wide as the longest name of the list on the screen, not of a list loaded before it" {
  # Every load starts the column at its least. A list read after a longer
  # name has left it (a removal, the way into the trash or back from it)
  # would otherwise keep the column of that name and take it from the login.
  ui_utf8
  _acct_window 24 80
  _mk_account a-very-long-account-name
  _mk_account b
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    a-very-long-account-name  ok          not used yet"
  _account_trash a-very-long-account-name
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    b             ok          not used yet"
  # The trash holds the long name, so its column is that name's. The list
  # that comes back has its own again.
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  run _acct_text
  assert_line --index 2 "  ▸ a-very-long-account-name  removed     no login was recorded"
  _ACCT_VIEW=live
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    b             ok          not used yet"
  # And the other way: a trash read after a list with a longer name.
  _mk_account another-long-account-name
  _account_trash b
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    another-long-account-name  ok          not used yet"
  rm -rf "$(_account_trash_dir)"/*-a-very-long-account-name
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  run _acct_text
  assert_line --index 2 "  ▸ b             removed     no login was recorded"
}

@test "account: a row whose name is no account name opens no menu" {
  # The rows come from directories whose names were held to the charset, so
  # no such row is ever loaded. Were one, enter on it must reach no action:
  # only the shared login is let through by a name that is no account name.
  _pass_gates
  _acct_window 24 100
  _mk_account one
  eval "_accounts_load_rows_real() $(declare -f _accounts_load_rows | sed 1d)"
  _accounts_load_rows() { _accounts_load_rows_real "$@"; _ACCT_NAME[1]="Bad Name"; }
  _acct_keys DOWN ENTER ENTER QUIT
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "Pin this box to this account"
  refute_output --partial "Invalid account name"
  # Both enters were read on the list and the fourth key closed it.
  assert_equal "$(_acct_hints)" 4
  run cat "$TEST_TEMP/kp"
  assert_output 4
}

@test "account: the screen counts the held logins and the trash each time it loads its rows" {
  # The status line says what the machine holds as the list is loaded, not
  # what a test put into the two numbers.
  ui_utf8
  _pass_gates
  _acct_window 24 100
  _mk_account one
  _mk_held held-token
  _mk_trashed gone 1788996400
  _acct_keys QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "  → trash (1)  held (1): cleat account held"
}

@test "account: the trash an emptied list opens on has the cursor on its first row, the account just removed" {
  _pass_gates
  _acct_window 24 100
  _mk_trashed older 1788000000
  _mk_trashed oldest 1787000000
  _mk_account work
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  # The only account, down to Remove, enter. The list has nothing left, so
  # the trash opens: the cursor was on the second row of the list.
  _acct_keys DOWN ENTER DOWN DOWN ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run sed -n '/No named accounts left/,$p' "$TEST_TEMP/shown"
  assert_line --index 0 --partial "No named accounts left. Showing the trash."
  assert_line --index 1 "  Claude accounts (box main)"
  assert_line --index 3 --regexp '^  ▸ work +removed '
  assert_line --index 4 --regexp '^    older +removed '
  # The line stands under the receipt with no blank line of its own and the
  # frame under one blank line.
  run bash -c 'sed -n "/No named accounts left/,/^  Claude accounts/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 3
}

@test "account: an empty list says how to make the first account" {
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "cleat account <name>"
}

@test "account: a window made too narrow or too short while the list stands gets the plain list in the frame's place" {
  _mk_account one
  local size
  for size in 24x43 10x100; do
    _acct_window 24 100
    _acct_keys_resizing DOWN "RESIZE:$size" DOWN QUIT
    _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
    # The region is closed with its frame erased: up onto the blank line it
    # opened with, everything below cleared, the cursor shown again.
    run cat "$TEST_TEMP/tui.out"
    assert_output --partial $'\r\033[1A\033[J\033[?25h'
    run _acct_shown "$TEST_TEMP/tui.out"
    # Two frames stood, then the plain list. No word about a window: until
    # 2026-11 the screen said Window too narrow and listed nothing.
    assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ switch or edit")" 2
    assert_output --partial "Switch with cleat account <name> [box]"
    refute_output --partial "too narrow"
    refute_output --partial "Cancelled."
    # The resize was the last key read: no frame fits the window it left, so
    # none was painted and no key was asked for under it.
    run cat "$TEST_TEMP/kp"
    assert_output 2
  done
}

@test "account: a window made too small under the menu gets the plain list too" {
  _mk_account one
  _acct_window 24 100
  _acct_keys_resizing DOWN ENTER RESIZE:24x43 DOWN QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  # The menu is erased as the list would be: up onto the blank line the
  # region opened with, everything below cleared, the cursor shown again.
  run cat "$TEST_TEMP/tui.out"
  assert_output --partial $'\r\033[1A\033[J\033[?25h'
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_equal "$(printf '%s\n' "$output" | grep -c "⏎ choose  esc back  q close")" 1
  assert_output --partial "Switch with cleat account <name> [box]"
  run cat "$TEST_TEMP/kp"
  assert_output 3
}

@test "account: a resize that still holds the screen draws the list at the new size, the cursor on its account" {
  ui_utf8
  local i
  for i in 1 2 3 4 5 6 7 8 9; do _mk_account "acct$i"; done
  _acct_window 24 100
  # Down to acct6, then a window of 12 rows: two rows and the counter.
  _acct_keys_resizing DOWN DOWN DOWN DOWN DOWN DOWN RESIZE:12x60 OTHER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "  6-7 of 10"
  assert_equal "$(printf '%s\n' "$output" | grep -c '^  ▸ acct6 ')" 3
  refute_output --partial "Switch with cleat account"
}

@test "account: a window of 44 columns and 11 rows gets the drawn list, one row or one column less the plain one" {
  # The two boundaries of the drawn screen, each from both sides.
  _mk_account one
  local size
  for size in "11 44" "24 44" "11 200"; do
    _acct_window $size
    _acct_keys QUIT
    run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
    assert_success
    assert_output --partial "$(printf '\033')[J"
    refute_output --partial "Switch with"
  done
  for size in "10 44" "11 43" "10 200"; do
    _acct_window $size
    _acct_keys QUIT
    run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
    assert_success
    refute_output --partial "$(printf '\033')[J"
    refute_output --partial "$(printf '\033')[?25l"
    assert_output --partial "Switch with"
    run cat "$TEST_TEMP/kp"
    assert_output 0
  done
}

@test "account: in the fewest rows the list shows one account with its counter and the menu still fits" {
  ui_utf8
  _pass_gates
  _mk_account one; _mk_account two
  _acct_window 11 80
  _accounts_load_rows default
  _acct_frame > "$TEST_TEMP/frame.out"
  # Ten lines in a window of eleven.
  assert_equal "$_UI_N" 10
  run _acct_text
  assert_line --index 2 --regexp '^  ▸ default '
  assert_line --index 5 "  1-1 of 3"
  # Enter on an account opens its menu there: nine lines.
  _acct_keys DOWN ENTER QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run _acct_shown "$TEST_TEMP/tui.out"
  assert_line "  ↑/↓ move  ⏎ choose  esc back  q close"
  refute_output --partial "Switch with cleat account"
}

@test "account: a window too small says so once before the plain list, at open and when it becomes too small while the list stands" {
  # Until 2026-12 the plain list came with no word and read as a crash.
  _mk_account one
  local size
  # At open: too few rows, then too few columns.
  for size in "9 100" "24 43"; do
    _acct_window ${size% *} ${size#* }
    _acct_keys QUIT
    _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 1
    # Under one blank line, with the mark of a note, before the title.
    run _acct_shown "$TEST_TEMP/tui.out"
    assert_line --index 0 "  ▸ $UI_SMALL_LINE"
    assert_line --index 1 "  Claude accounts (box main)"
  done
  # While the list stands and while the menu stands: once, after the frame
  # was erased and before the title of the plain list.
  for size in "DOWN RESIZE:24x43" "DOWN ENTER RESIZE:24x43"; do
    _acct_window 24 100
    _acct_keys_resizing $size DOWN QUIT
    _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 1
    run grep -c $'\r\033\[1A\033\[J\033\[?25h$' "$TEST_TEMP/tui.out"
    assert_output 1
    run awk '/\033\[1A\033\[J/ { e = NR } /The window is too small/ { s = NR } /Claude accounts/ { h = NR } END { print (e < s && s < h) }' "$TEST_TEMP/tui.out"
    assert_output 1
  done
  # A screen that closes for another reason says nothing.
  _acct_window 24 100
  _acct_keys QUIT
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run ui_small_count "$TEST_TEMP/tui.out"
  assert_output 0
}

@test "account: where the terminal is why no list is drawn nothing is said and the plain list is the same bytes" {
  _mk_account one
  _acct_window 9 43
  # The plain form as a script gets it: setup says yes for the terminal,
  # where the rows would be cut to the window.
  _ui_terminal() { return 1; }
  _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
  local why
  for why in pipe dumb unsized; do
    ui_not_drawn_for "$why"
    _acct_keys QUIT
    _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
    run ui_small_count "$TEST_TEMP/tui.out"
    assert_output 0
    run cmp "$TEST_TEMP/plain.out" "$TEST_TEMP/tui.out"
    assert_success
  done
}

@test "account: on a terminal the rows of the plain list are cut to the window by columns, off one they are whole" {
  ui_utf8
  _mk_account lab-a
  _account_meta_set lab-a who "a-login-name-that-goes-on-for-a-long-while@example.com"
  _account_meta_set lab-a org "組織の名前はとても長いのでこの窓には収まりません"
  _account_meta_set lab-a plan "Max"
  _box_account_write "$CN" lab-a
  local plain=$'s/\033\\[[0-9;]*m//g'
  # The real check of a terminal, from the file: setup says yes for it.
  eval "$(sed -n '/^_ui_terminal() {$/,/^}$/p' "$CLI")"
  _term_size() { printf '24 30'; }
  TERM=xterm-256color
  # Off a terminal: whole, as before.
  _is_tty() { return 1; }
  _is_interactive() { return 1; }
  _accounts_picker_text main "$CN" > "$TEST_TEMP/whole.out"
  run sed "$plain" "$TEST_TEMP/whole.out"
  assert_line "   • lab-a         ok         a-login-name-that-goes-on-for-a-long-while@example.com"
  assert_line "      what every box uses until you pin it to a named account"
  # A terminal that told its size but takes no escape sequence (TERM dumb
  # or empty) gets the rows in the same bytes as off one: no row is cut.
  # The rows of the accounts only, from the title to the blank under them:
  # the lines below are folded on any terminal that told its size, as they
  # were before the rows were cut.
  local rows_of='/Claude accounts/ { f = 1; next } f && /^$/ { n++ } f && n == 1 && !/^$/'
  awk "$rows_of" "$TEST_TEMP/whole.out" > "$TEST_TEMP/whole.rows"
  run wc -l < "$TEST_TEMP/whole.rows"
  assert_output --regexp '^ *6$'
  _is_interactive() { return 0; }
  _is_tty() { return 0; }
  local term
  for term in dumb ""; do
    TERM="$term"
    _accounts_picker_text main "$CN" > "$TEST_TEMP/dumb.out"
    awk "$rows_of" "$TEST_TEMP/dumb.out" > "$TEST_TEMP/dumb.rows"
    run cmp "$TEST_TEMP/whole.rows" "$TEST_TEMP/dumb.rows"
    assert_success
  done
  TERM=xterm-256color
  # On a terminal that told its size: the rows of each account, three
  # lines each, end before the last column by the columns the kit budgets.
  local cols
  for cols in 60 43 30 20; do
    _term_size() { printf '24 %s' "$cols"; }
    _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
    sed "$plain" "$TEST_TEMP/plain.out" | awk '/^  Claude accounts/ { f = 1; next } f && /^$/ { n++ } f && n == 1 && !/^$/' > "$TEST_TEMP/rows.out"
    run wc -l < "$TEST_TEMP/rows.out"
    assert_output --regexp '^ *6$'
    run _acct_rows_widest "$TEST_TEMP/rows.out"
    assert [ "$output" -le $(( cols - 1 )) ]
    run grep -c '…$' "$TEST_TEMP/rows.out"
    assert [ "$output" -ge 2 ]
    # The mark of the account the box uses keeps its colour.
    run grep -c $'\033\[0;32m•' "$TEST_TEMP/plain.out"
    assert_output 1
  done
  # A list whose rows fit is the same bytes on a terminal as off one.
  _term_size() { printf '24 200'; }
  _accounts_picker_text main "$CN" > "$TEST_TEMP/on.out"
  _is_interactive() { return 1; }
  _is_tty() { return 1; }
  _accounts_picker_text main "$CN" > "$TEST_TEMP/off.out"
  run cmp "$TEST_TEMP/on.out" "$TEST_TEMP/off.out"
  assert_success
}

@test "account: a terminal that takes no escape sequence gets the plain list" {
  _mk_account one
  _acct_window 24 100
  _ui_terminal() { return 1; }
  _acct_keys ENTER ENTER
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "$(printf '\033')[J"
  refute_output --partial "$(printf '\033')[?25l"
  assert_output --partial "Claude accounts"
  assert_output --partial "Switch with"
  run cat "$TEST_TEMP/kp"
  assert_output 0
}

@test "account: a failure during the row load still restores the terminal" {
  # The load shells out for every account and under set -e a failing command
  # in there exits the CLI. The region, whose EXIT trap gives the terminal
  # back, has to open before the load, not after.
  #
  # At the top level of a shell of its own, as cleat runs: under `run` the
  # screen would be in a subshell, where the EXIT trap is not the kit's to
  # set. A real `exit`, not a `return`: only an exit proves the EXIT trap is
  # what put the terminal back.
  _mk_account one
  : > "$TEST_TEMP/stty.log"
  run bash -c '
    source "$1"
    LOG="$3"
    CLEAT_ACCOUNTS_DIR="$2/home/.config/cleat/accounts"
    CLEAT_BOX_ACCOUNTS_DIR="$2/home/.config/cleat/box-accounts"
    _ui_terminal() { return 0; }
    _is_tty() { return 0; }
    _term_rows() { echo 24; }
    _term_cols() { echo 80; }
    stty() { case "$1" in -g) echo "SAVED" ;; *) echo "stty $*" >> "$LOG" ;; esac; }
    _accounts_load_rows() { exit 7; }
    _accounts_picker_tui main cleat-proj-abcdef12 "$2/proj"
  ' _ "$CLI" "$TEST_TEMP" "$TEST_TEMP/stty.log"
  assert_equal "$status" 7
  # The cursor is shown again on the way out.
  assert_output --partial "$(printf '\033')[?25h"
  run cat "$TEST_TEMP/stty.log"
  assert_line --index 0 "stty -echo"
  assert_line --index 1 "stty SAVED"
}

@test "account: a list with nothing to pick shows the head of the screen above the note about the first account and reads no key" {
  pin_host_linux
  # With no named account and nothing in the trash there is no list to draw.
  # The note says how to make the first account. It stands under the head of
  # the screen, the title with the box and the accounts directory, so it
  # names the box it is about. Until 2026-11 the head was printed before the
  # rows were looked at. On the screen kit it became part of the list's
  # frame, this state drew none and the note stood alone.
  ui_utf8
  _is_tty() { return 0; }
  _acct_window 24 100
  : > "$TEST_TEMP/stty.log"
  stty() { case "$1" in -g) echo "SAVED" ;; *) echo "stty $*" >> "$TEST_TEMP/stty.log"; esac; }
  _acct_keys ENTER ENTER
  run _accounts_picker_tui main "$CN" "$TEST_TEMP/proj"
  assert_success
  # The blank line the region opens with, the two lines of the head as one
  # frame, the cursor put under it with one blank line between and shown
  # again, then the note.
  assert_output --regexp $'^\n\033\\[\\?25l  [^\n]*Claude accounts[^\n]*\\(box main\\)[^\n]*\n  [^\n]*~/\\.config/cleat/accounts[^\n]*\033\\[J\r\033\\[1A\033\\[1B\r\n\n\033\\[\\?25h[^\n]*No named accounts yet\\.'
  # As a terminal shows it: no escape sequence and no carriage return left.
  run bash -c 'sed "s/$(printf "\033")\\[[0-9;?]*[A-Za-z]//g" | tr -d "\r"' <<< "$output"
  assert_line --index 0 "  Claude accounts (box main)"
  assert_line --index 1 "  ~/.config/cleat/accounts"
  assert_line --index 2 "  ▸ No named accounts yet."
  assert_line --index 3 "    Make one with cleat account <name>, then start the box and run /login."
  assert_line --index 4 "    Until then every box uses your shared login at ~/.claude."
  assert_equal "${#lines[@]}" 5
  # No key was read and the terminal's state was put back.
  run cat "$TEST_TEMP/kp"
  assert_output 0
  run cat "$TEST_TEMP/stty.log"
  assert_output --partial "stty SAVED"
  # The head is a frame of its own, begun for the window as it is: in the
  # narrowest window that draws the screen a long directory is cut from its
  # start, as in the list's frame. It ends one column short of the edge.
  local keep="$CLEAT_ACCOUNTS_DIR"
  CLEAT_ACCOUNTS_DIR="$TEST_TEMP/home/.config/cleat/a-directory-with-a-long-name/accounts"
  mkdir -p "$CLEAT_ACCOUNTS_DIR"
  _acct_window 24 44
  _acct_keys ENTER
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run bash -c 'sed "s/$(printf "\033")\\[[0-9;?]*[A-Za-z]//g" "$1" | tr -d "\r"' _ "$TEST_TEMP/tui.out"
  assert_line --index 0 "  Claude accounts (box main)"
  assert_line --index 1 --regexp '^  ….*-long-name/accounts$'
  # The ellipsis is budgeted two columns: 43 at the most in a window of 44.
  assert_equal "$(( ${#lines[1]} + 1 ))" 43
  # The note under it is printed whole there, 74 columns wide, since the
  # window told the fold no size. A person at that window gets its two
  # lines folded under their own words. Until 2026-11 the first broke in
  # the middle of a word right under a head that was cut to the window.
  assert_line --index 3 "    Make one with cleat account <name>, then start the box and run /login."
  _term_size() { printf '24 44'; }
  _acct_keys ENTER
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  run bash -c 'sed "s/$(printf "\033")\\[[0-9;?]*[A-Za-z]//g" "$1" | tr -d "\r"' _ "$TEST_TEMP/tui.out"
  assert_line --index 2 "  ▸ No named accounts yet."
  assert_line --index 3 "    Make one with cleat account <name>,"
  assert_line --index 4 "    then start the box and run /login."
  assert_line --index 5 "    Until then every box uses your shared"
  assert_line --index 6 "    login at ~/.claude."
  assert_equal "${#lines[@]}" 7
  # No size told again, as before, for what follows.
  _term_size() { :; }
  CLEAT_ACCOUNTS_DIR="$keep"
  # After an action that left nothing to list the head stands under the
  # action's lines, one blank line between, as a list would.
  _acct_window 24 100
  _pass_gates
  _mk_account only
  _account_do_remove() { rm -rf "${CLEAT_ACCOUNTS_DIR:?}/$1"; echo "REMOVED $1"; }
  _acct_keys DOWN ENTER DOWN DOWN ENTER
  _accounts_picker_tui main "$CN" "$TEST_TEMP/proj" > "$TEST_TEMP/tui.out"
  _acct_shown "$TEST_TEMP/tui.out" > "$TEST_TEMP/shown"
  run bash -c 'sed -n "/^REMOVED only/,/^  Claude accounts/p" "$1" | wc -l | tr -d " "' _ "$TEST_TEMP/shown"
  assert_output 3
  run cat "$TEST_TEMP/shown"
  assert_line --partial "No named accounts yet."
  # Under strict mode a frame that cannot be painted ends nothing: the note
  # is printed all the same.
  mkdir -p "$TEST_TEMP/no-accounts"
  run bash -c '
    source "$1"
    CLEAT_ACCOUNTS_DIR="$2/no-accounts"
    CLEAT_BOX_ACCOUNTS_DIR="$2/home/.config/cleat/box-accounts"
    CLEAT_RUN_DIR="$2/home/.config/cleat/run"
    CLEAT_PROJECTS_DIR="$2/home/.config/cleat/projects"
    _ui_terminal() { return 0; }
    _term_rows() { echo 24; }; _term_cols() { echo 80; }
    curl() { cat >/dev/null 2>&1; return 7; }
    _ui_paint() { return 1; }
    _accounts_picker_tui main cleat-proj-abcdef12 "$2/proj" < /dev/null
    echo "picker-rc=$?"
  ' _ "$CLI" "$TEST_TEMP"
  assert_success
  assert_line --partial "No named accounts yet."
  assert_line --partial "picker-rc=0"
}

@test "account: a key writes one frame and forks nothing" {
  trap - DEBUG
  # The first version of this screen ran its key reader in a subshell and
  # read the window twice for every key. The real loop runs with a DEBUG trap
  # armed from its first key, as the tests of cleat config, cleat kit and
  # cleat session do. It records any command that is no builtin, keyword or
  # function, any command substitution and anything run in a child.
  #
  # Every branch of the two frame functions is walked, each in the state
  # that reaches it: the list whole and cut by the window with its counter,
  # with and without a status line, the name column held by a narrow window,
  # the word now on a row, the trash with a way back and without, the trash
  # cut, whole and with one account, the empty trash and the menu. A change
  # of view and an action load rows, which forks. Neither is in a walk: each
  # state is loaded first.
  local i
  for i in 1 2 3 4 5 6 7 8 9; do _mk_account "acct$i"; done
  _mk_account a-name-as-long-as-a-name-may-be
  for i in 1 2 3 4 5 6; do _mk_trashed "gone$i" "178899640$i"; done
  local words log="$TEST_TEMP/forks" me
  words=" $(compgen -b | tr '\n' ' ') $(compgen -k | tr '\n' ' ') (( [[ "
  me="${BASHPID:-}"
  : > "$log"
  _fk_trap() {
    # First, before any command of the trap replaces them.
    [ "${#PIPESTATUS[@]}" -le 1 ] || printf 'pipeline before: %s\n' "$BASH_COMMAND" >> "$log"
    # The one reading of the window before a frame (ui_reading).
    ui_reading "$BASH_COMMAND" "${FUNCNAME[1]:-}" && return 0
    if [ "$BASH_SUBSHELL" -gt 0 ] || { [ -n "$me" ] && [ "${BASHPID:-$me}" != "$me" ]; }; then
      printf 'child: %s\n' "$BASH_COMMAND" >> "$log"
      return 0
    fi
    case "${BASH_COMMAND//'$(('/}" in *'$('*|*'`'*|*'<('*|*'>('*|*' | '*) printf 'subst: %s\n' "$BASH_COMMAND" >> "$log" ;; esac
    local w="${BASH_COMMAND%% *}"
    case "$w" in *=*) return 0 ;; esac
    if [ "$w" = '"$1"' ] || [ "$w" = '"$2"' ]; then
      [ "${FUNCNAME[1]:-}" = _ui_loop ] && return 0
      [ "${FUNCNAME[2]:-}" = _ui_loop ] && return 0
    fi
    declare -F "$w" >/dev/null 2>&1 && return 0
    case "$words" in *" $w "*) return 0 ;; esac
    printf 'external: %s\n' "$BASH_COMMAND" >> "$log"
  }
  # One walk of the kit's loop over a state that is loaded: the trap is
  # armed at its first key and taken off when its keys are spent. A screen
  # that never leaves on q ends this shell with the reason.
  _acct_walk() {                         # <frame function> <key function> <key>...
    local frame="$1" key="$2"
    shift 2
    K=("$@")
    KI=0
    UI_READS=0
    _ui_key() {
      if [ "$KI" = 0 ]; then
        set -T
        trap '_fk_trap' DEBUG
      fi
      if [ "$KI" -ge $(( ${#K[@]} + 20 )) ]; then
        echo "the screen read 20 keys after its ${#K[@]} were spent and never left" >&2
        exit 97
      fi
      _UI_KEY="${K[$KI]:-QUIT}"
      KI=$((KI + 1))
    }
    _ACCT_GEOM_DIRTY=1
    _ui_loop "$frame" "$key"
    trap - DEBUG
    set +T
    KN=$(( KN + KI ))
    # The window was read once before every frame after the first key.
    assert_equal "$UI_READS" $(( KI - 1 ))
    assert_equal "$KI" "${#K[@]}"
  }
  KN=0
  _ui_colours
  _accounts_head main
  {
    # The accounts in a window that holds them all: every key of the list
    # that loads nothing, the cursor down past the word now and back.
    _acct_window 30 100
    ui_window "30 100"
    _ui_measure
    _ACCT_VIEW=live; _ACCT_TRASH_N=0; _ACCT_HELD_N=0; _ACCT_FORCED=0
    _accounts_load_rows acct2
    _ACCT_CURSOR=0; _ACCT_OFFSET=0
    _acct_walk _accounts_list_frame _accounts_list_key DOWN DOWN DOWN UP LEFT SPACE OTHER DOWN ENTER
    # Its menu, every key of it, then the fourth row.
    _ACCT_MENU=0
    _acct_walk _accounts_menu_frame _accounts_menu_key UP DOWN DOWN DOWN DOWN UP OTHER RIGHT SPACE DOWN ENTER
    _acct_walk _accounts_menu_frame _accounts_menu_key ESC
    _acct_walk _accounts_menu_frame _accounts_menu_key LEFT
    _acct_walk _accounts_menu_frame _accounts_menu_key QUIT
    # A window that cuts the list and is as narrow as the screen gets, with
    # a trash and a held login to name: the counter, the status line, the
    # name column held to the window.
    _acct_window 14 44
    ui_window "14 44"
    _ui_measure
    _ACCT_TRASH_N=6; _ACCT_HELD_N=2
    _ACCT_CURSOR=0; _ACCT_OFFSET=0
    _acct_walk _accounts_list_frame _accounts_list_key DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN DOWN UP ESC
    _acct_walk _accounts_list_frame _accounts_list_key RIGHT
    # The trash, cut by the same window, with a way back.
    _ACCT_VIEW=trash
    _accounts_load_trash_rows
    _ACCT_CURSOR=0; _ACCT_OFFSET=0
    _acct_walk _accounts_list_frame _accounts_list_key DOWN DOWN DOWN DOWN DOWN DOWN UP RIGHT SPACE OTHER LEFT
    _acct_walk _accounts_list_frame _accounts_list_key ESC
    # The trash an emptied list opened on: no way back, so the left arrow
    # and esc each end the loop as q does.
    _ACCT_FORCED=1
    _acct_walk _accounts_list_frame _accounts_list_key DOWN RIGHT ENTER
    _acct_walk _accounts_list_frame _accounts_list_key LEFT
    _acct_walk _accounts_list_frame _accounts_list_key ESC
    # The same trash in a window that holds all six, then with one account
    # in it: the two ways its status line counts a list that is not cut.
    _ACCT_FORCED=0
    _acct_window 30 100
    ui_window "30 100"
    _ui_measure
    _acct_walk _accounts_list_frame _accounts_list_key DOWN UP QUIT
    rm -rf "$CLEAT_ACCOUNTS_DIR"/.trash/*-gone[2-6]
    _accounts_load_trash_rows
    _ACCT_CURSOR=0; _ACCT_OFFSET=0
    _acct_walk _accounts_list_frame _accounts_list_key DOWN QUIT
    # An empty trash: no row and no pane.
    rm -rf "$CLEAT_ACCOUNTS_DIR/.trash"
    _accounts_load_trash_rows
    _acct_walk _accounts_list_frame _accounts_list_key DOWN UP OTHER QUIT
  } > "$TEST_TEMP/frames" < /dev/null
  run cat "$log"
  assert_output ""
  # One frame was painted before each key: a paint is one write that ends in
  # ESC[J.
  run grep -o $'\033\\[J' "$TEST_TEMP/frames"
  assert_equal "${#lines[@]}" "$KN"
  # The walks went where they say.
  run sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' "$TEST_TEMP/frames"
  assert_output --partial "a-name-as-long-as-a-name-may-be  ok"
  assert_output --partial "a-name-as-…   ok"
  assert_output --partial "8-11 of 11  → trash (6)  held (2): cle…"
  assert_output --partial "Trash: 3-6 of 6, kept 30 days"
  assert_output --partial "Trash: 6 accounts, kept 30 days"
  assert_output --partial "Trash: 1 account, kept 30 days"
  assert_output --partial "⏎ restore  esc back  q close"
  assert_output --partial "⏎ restore  q close"
  assert_output --partial "The trash is empty"
  assert_output --partial "⏎ choose  esc back  q close"
}

# ── the command ────────────────────────────────────────────────────────────

@test "account: an unknown flag is refused" {
  run cmd_account --wat
  assert_failure
  assert_output --partial "Unknown flag"
}

@test "account: rename with one argument says what it needs" {
  run cmd_account rename only-one
  assert_failure
  assert_output --partial "rename <old> <new>"
}

@test "account: restore with no name says what it needs" {
  run cmd_account restore
  assert_failure
  assert_output --partial "restore <name>"
}

@test "account: the per-box auth directory is mounted into the container" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run assert_docker_run_has "$cname" "auth:/home/coder/.cleat-auth"
  assert_success
}

@test "account: a wipe that would reach the account store is refused" {
  # cmd_nuke prints "your ~/.claude auth is safe" and then removes four state
  # directories. Today the accounts tree is merely a SIBLING of all four, so
  # the promise holds by directory layout and by nothing else. This is the
  # guard that makes it hold by construction: one future edit that widens a
  # wipe to the config dir, or that moves the store under one of the four,
  # would otherwise destroy weeks of refresh token silently.
  _mk_account work
  run _nuke_wipe_dir "$(dirname "$CLEAT_ACCOUNTS_DIR")"
  assert_failure
  assert_output --partial "named Claude logins"
  [ -f "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" ]
}

@test "account: the store directory itself is refused, not only its parent" {
  _mk_account work
  run _nuke_wipe_dir "$CLEAT_ACCOUNTS_DIR"
  assert_failure
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
  run _nuke_wipe_dir "$CLEAT_BOX_ACCOUNTS_DIR"
  assert_failure
}

@test "account: an ordinary state directory is still wiped" {
  # The guard must refuse the account store and nothing else, or nuke stops
  # doing its job.
  mkdir -p "$CLEAT_RUN_DIR/somebox"
  run _nuke_wipe_dir "$CLEAT_RUN_DIR"
  assert_success
  [ ! -d "$CLEAT_RUN_DIR" ]
}

@test "account: a trailing slash does not defeat the wipe guard" {
  _mk_account work
  run _nuke_wipe_dir "$CLEAT_ACCOUNTS_DIR/"
  assert_failure
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: a directory that merely shares a prefix is not protected" {
  # The guard asks whether the STORE sits under the directory being wiped, so
  # the dangerous shortcut is a prefix test with no slash: the store
  # .../accounts would then read as "under" .../account, and a legitimate wipe
  # of a differently-named sibling would be refused forever. Hence a dir whose
  # name is a strict prefix of the store's.
  local prefix="${CLEAT_ACCOUNTS_DIR%s}"
  [ "$prefix" != "$CLEAT_ACCOUNTS_DIR" ]
  mkdir -p "$prefix/something"
  run _nuke_wipe_dir "$prefix"
  assert_success
  [ ! -d "$prefix" ]
}

@test "account: the store survives cleat nuke, which promises auth is safe" {
  # cmd_nuke says "your ~/.claude auth is safe" and then wipes four state
  # directories. An accounts tree caught in that wipe would destroy weeks of
  # refresh token while the message said it had not.
  _mk_account work
  _box_account_write "$CN" work
  mock_docker_ps ""
  run cmd_nuke <<< "nuke"
  [ -f "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" ]
  [ -f "$CLEAT_BOX_ACCOUNTS_DIR/$CN" ]
}

# ── what the adversarial pass found ────────────────────────────────────────
#
# Everything below is a defect that a green suite did not see. They are grouped
# because they share one property: each is silent when it breaks.

@test "account: switching stages the incoming credential even when the box's is newer" {
  # THE critical one. Newest-wins is only valid WITHIN an account. Across a
  # switch the staged file belongs to the account being LEFT and is usually the
  # fresher of the two, so the staging declined and the box kept the OLD
  # account's credential while pinned to the new one.
  _pass_gates
  _mk_account old 1789003600000 old-token
  _mk_account new 1789000100000 new-token
  _box_account_write "$CN" old
  _mk_staged "$CN" 1789003600000
  run _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  assert_success
  run grep -c "1789000100000" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
}

@test "account: switching does not write the old account's token into the new store" {
  # The second half of the same defect, and the destructive one: the stale
  # staged copy was harvested INTO the account just switched to, destroying its
  # refresh token with no trash and no undo.
  _pass_gates
  _mk_account old 1789003600000 old-token
  _mk_account new 1789000100000 new-token
  _box_account_write "$CN" old
  _mk_staged "$CN" 1789003600000
  _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  _account_sync_out "$CN" || true
  run grep -c "new-token" "$CLEAT_ACCOUNTS_DIR/new/.credentials.json"
  assert_output "1"
}

@test "account: restore does not resurrect a different account whose name ends the same" {
  # A dash is legal inside an account name, so the old suffix glob matched
  # <stamp>-my-work when asked for `work`: it restored the wrong store under
  # the wrong name and stranded the real one in the trash forever.
  _mk_account my-work 1789003600000 mine
  _account_trash my-work
  run _account_restore work
  assert_failure
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  [ -d "$CLEAT_ACCOUNTS_DIR/.trash/"*"-my-work" ]
}

@test "account: restore still finds an account whose own name contains a dash" {
  _mk_account my-work
  _account_trash my-work
  run _account_restore my-work
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/my-work" ]
}

@test "account: a box cannot destroy a stored credential with a tokenless blob" {
  # The harvest reads a directory the box mounts read-write. "Newer" alone
  # earned an overwrite of the host's only copy, so a box could drop a JSON
  # object with a huge expiry and no tokens in it and sign the account out
  # permanently.
  _mk_account work 1789000100000 real-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  printf '{"claudeAiOauth":{"expiresAt":1789003600000}}\n' > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_sync_out "$CN"
  assert_failure
  run grep -c "real-token" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  # A live access token and no refresh token, which the server does vouch for:
  # it is this account's, and saving it would still sign the account out for good.
  printf 'uuid\t%s\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  printf '{"claudeAiOauth":{"accessToken":"live-access","expiresAt":1789003600000}}\n' > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _profile_says "$UUID_WORK" work@example.com
  run _account_sync_out "$CN"
  assert_failure
  run grep -c "real-token" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a harvest is refused when the expiry is further out than any real token" {
  # The same grant, so nothing but the bound stands between it and the store.
  _mk_account work 1789000100000
  _box_account_write "$CN" work
  _mk_staged "$CN" 99999999999999
  run _account_sync_out "$CN"
  assert_failure
  run grep -c "1789000100000" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: an oversized credential file is never read into a shell variable" {
  _account_ensure_dir work
  # A real credential is a few hundred bytes. This is a valid JSON OBJECT, so
  # only the size guard can refuse it: asserting on the predicate alone would
  # pass with the guard removed from the write path. The bulk is trailing
  # whitespace, so the part the merge reads under its own cap is still a whole
  # object and the merge alone would write it.
  { printf '{"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1}}'; head -c 200000 /dev/zero | tr '\0' ' '; printf '\n'; } > "$TEST_TEMP/big.json"
  run _account_write_cred work "$TEST_TEMP/big.json"
  assert_failure
  [ ! -f "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" ]
}

@test "account: switching to a new account does not stamp it with the previous email" {
  # The project store still holds the OUTGOING account's identity, so passing
  # it to the capture made the list name an account it had never seen.
  _pass_gates
  _mk_account old
  _mk_account new
  _box_account_write "$CN" old
  _account_meta_set old who "previous@example.com"
  # The project store still holds the OUTGOING identity. Without it the capture
  # reads nothing either way and this test passes whatever the code does.
  local key
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  printf '{"oauthAccount":{"emailAddress":"previous@example.com","organizationName":"Old Org"}}\n' \
    > "$CLEAT_PROJECTS_DIR/$key/claude.json"
  run _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _account_meta_get new who
  assert_failure
}

@test "account: the accounts directory itself is not world-readable" {
  # mkdir -p creates the PARENT at the host umask, so locking only the leaf
  # left every account NAME listable by anything on the machine.
  rm -rf "$CLEAT_ACCOUNTS_DIR"
  umask 022
  _account_ensure_dir work
  [ "$(stat -c '%a' "$CLEAT_ACCOUNTS_DIR" 2>/dev/null || stat -f '%Lp' "$CLEAT_ACCOUNTS_DIR")" = "700" ]
}

@test "account: cleat clean harvests before it prunes an orphaned run dir" {
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  container_exists() { return 1; }
  mock_docker_ps ""
  run cmd_clean
  run grep -c "1789003600000" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a failed harvest leaves the staged credential rather than deleting it" {
  # The staged file may be the only copy of a token the box refreshed, so a
  # wipe that follows a failed harvest must not destroy the thing the harvest
  # was protecting.
  _mk_account work 1789003600000 newer
  _box_account_write "$CN" work
  _mk_staged "$CN" 1000
  mkdir -p "$CLEAT_RUN_DIR/$CN/clip"
  _account_sync_out_locked() { return 1; }
  run _account_wipe_run_dir "$CN"
  assert_success
  [ -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json" ]
  [ ! -d "$CLEAT_RUN_DIR/$CN/clip" ]
}

@test "account: removing an account harvests every pinned box before the store moves" {
  # After the trash the store path is gone, so a harvest from there is declined
  # and what the box refreshed never reaches the copy restore brings back.
  _pass_gates
  _mk_account work 1000 old-token
  _box_account_write "box-a" work
  mkdir -p "$CLEAT_RUN_DIR/box-a/auth"
  _cred_blob 1789003600000 harvested > "$CLEAT_RUN_DIR/box-a/auth/.credentials.json"
  # The refresh rotated the token, so the server has to say whose login it is.
  _profile_says "$UUID_WORK" work@example.com
  run _account_do_remove work 1
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
  # No -r: BSD grep prefixes each count with the file name when it recurses,
  # so this read "path:1" on macOS and bare "1" on Linux. One file, one count.
  run bash -c 'grep -c harvested "$1"/.trash/*-work/.credentials.json' _ "$CLEAT_ACCOUNTS_DIR"
  assert_output "1"
}

@test "account: cleat login carries the credential store override" {
  # /login is the one command whose whole job is to WRITE a credential, so a
  # pinned box reaching it without the override wrote the new account straight
  # into the shared host login and clobbered it.
  _mk_account work
  _box_account_write "cleat-logintest" work
  docker() {
    case "$1" in
      inspect) printf '%s\n' "/home/coder/.cleat-auth" ;;
      *) command docker "$@" ;;
    esac
  }
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  run _account_apply_exec_env "cleat-logintest"
  assert_success
  printf '%s\n' "${CLAUDE_ENV[@]}" > "$TEST_TEMP/env.out"
  _account_apply_exec_env "cleat-logintest" || true
  printf '%s\n' "${CLAUDE_ENV[@]}" > "$TEST_TEMP/env.out"
  run cat "$TEST_TEMP/env.out"
  assert_output --partial "CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-auth"
}

@test "account: a box with no auth mount is never pointed at a store it does not have" {
  _mk_account work
  _box_account_write "cleat-nomount" work
  docker() { case "$1" in inspect) printf '%s\n' "/workspace" ;; *) return 0 ;; esac; }
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  run _account_apply_exec_env "cleat-nomount"
  assert_failure
  assert_output --partial "cleat rm"
  printf '%s\n' "${CLAUDE_ENV[@]}" > "$TEST_TEMP/env.out"
  run grep -c CLAUDE_SECURESTORAGE "$TEST_TEMP/env.out"
  assert_output "0"
}

@test "account: the mount probe reads a STOPPED box rather than execing into it" {
  # docker exec needs a RUNNING container, so a merely stopped box answered
  # "no mount" and every switch against one was refused for a reason that was
  # not true.
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  : > "$TEST_TEMP/docker.log"
  docker() {
    echo "$1" >> "$TEST_TEMP/docker.log"
    case "$1" in inspect) printf '%s\n' "/home/coder/.cleat-auth" ;; *) return 1 ;; esac
  }
  run _account_box_ready "cleat-stopped"
  assert_success
  run cat "$TEST_TEMP/docker.log"
  refute_output --partial "exec"
}

@test "account: going back to the shared login respects the live-session gate" {
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "live Claude session"
  run _box_account_read "$CN"
  assert_output "work"
}

@test "account: an emptied shared credential is not reported as logged in" {
  # On invalid_grant the client writes EMPTY tokens back to disk, so the file
  # survives a logout. Non-empty is not the same as usable.
  mkdir -p "$HOME/.claude"
  printf '{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0}}\n' > "$HOME/.claude/.credentials.json"
  run _account_cred_plausible "$HOME/.claude/.credentials.json"
  assert_failure
}

@test "account: an age is never printed with the word ago twice" {
  _account_ensure_dir work
  _CLEAT_NOW_S=1789000000
  _account_meta_set work last_used 1788980000
  _accounts_load_rows default
  printf '%s\n' "${_ACCT_D2[1]}" > "$TEST_TEMP/d2"
  run cat "$TEST_TEMP/d2"
  assert_output --partial "ago"
  refute_output --partial "ago ago"
}

@test "account: a stale usage snapshot says so even when the line is truncated" {
  # The pane clamps from the right, so a trailing "(as of ...)" was the first
  # thing cut on a narrow terminal and an hours-old percentage was then shown
  # as if it were current.
  _account_ensure_dir work
  _CLEAT_NOW_S=1789000000
  _account_meta_set work usage_at 1788980000
  _account_meta_set work usage_five 16
  _account_meta_set work usage_five_resets 1789900000
  run _account_usage_render work
  assert_success
  [[ "$output" == "last known "* ]]
}

@test "account: an account name too wide for its column is visibly truncated" {
  # A silent cut would show a name that creates a NEW empty account if it is
  # retyped. The name column is the longest name of the list where the
  # window has the room and 12 columns at the least width.
  ui_utf8
  _mk_account a-very-long-account-name
  _accounts_load_rows default
  _acct_window 24 44
  run _acct_text
  assert_line --index 3 --regexp '^    a-very-lon…   ok '
  refute_output --partial "a-very-long-account-name"
  # Each column more goes to the name until it is whole.
  _acct_window 24 50
  run _acct_text
  assert_line --index 3 --regexp '^    a-very-long-acco…   ok '
  _acct_window 24 56
  run _acct_text
  assert_line --index 3 --regexp '^    a-very-long-account-name  ok '
  assert_line --index 2 --regexp '^  ▸ default                   shared '
  # Its menu has it whole as its title however narrow the window.
  _acct_window 24 44
  run _acct_menu_text 1 0
  assert_line --index 0 "  a-very-long-account-name"
}

@test "account: a short name is never truncated and never padded away" {
  # The name in its column of 12, the state in its own of 10, whatever the
  # length of either: a login starts at column 31 beside ok as it does
  # beside signed out.
  ui_utf8
  _acct_window 24 100
  _mk_account work
  _account_ensure_dir lab-a
  _accounts_load_rows default
  run _acct_text
  assert_line --index 3 "    lab-a         signed out  not used yet"
  assert_line --index 4 "    work          ok          not used yet"
}

@test "account: a line of the pane is cut by two columns for a character outside ASCII and one for every other" {
  # Until 2026-11 a line that held any character outside ASCII got half the
  # window. The dot between a plan and an organisation is one, so a line of
  # nothing else but ASCII was cut at 27 columns in a window of 60.
  ui_utf8
  _mk_account work
  _account_meta_set work plan max
  _account_meta_set work org "Example Organisation with a long name"
  _accounts_load_rows default
  _ACCT_CURSOR=1
  _acct_window 24 60
  run _acct_text
  assert_line --index 4 "    max · Example Organisation with a long name"
  # At 44 columns it is cut where the window ends: 39 columns for the pane,
  # one of them for the dot's second column and two for the ellipsis.
  _acct_window 24 44
  run _acct_text
  assert_line --index 4 "    max · Example Organisation with a lo…"
  # A name in Chinese costs two columns a character: 18 of them and the
  # ellipsis in the 39 columns.
  _account_meta_set work plan ""
  _account_meta_set work org "株式会社株式会社株式会社株式会社株式会社株式会社"
  _accounts_load_rows default
  run _acct_text
  assert_line --index 4 "    株式会社株式会社株式会社株式会社株式…"
}

@test "account: a wide-character organisation name cannot overflow the pane" {
  ui_utf8
  _mk_account work
  _account_meta_set work org "株式会社株式会社株式会社株式会社株式会社株式会社"
  _account_meta_set work who "株式会社株式会社株式会社株式会社株式会社株式会社@example.com"
  _accounts_load_rows work
  _ACCT_CURSOR=1
  _acct_window 24 50
  _acct_frame > "$TEST_TEMP/frame.out"
  # Column cost, not byte cost, and measured without depending on the locale:
  # a CJK glyph is three UTF-8 bytes and paints two columns, ASCII is one of
  # each. awk under LC_ALL=C counts BYTES, which is why the obvious version of
  # this assertion is wrong.
  local line plain ascii wide cols widest=0
  while IFS= read -r line; do
    # The frame's own glyphs are folded to ASCII before the wide-character
    # arithmetic, the ones a terminal may draw wide to two columns.
    plain="$(printf '%s' "$line" | sed $'s/\033\\[[0-9;]*[A-Za-z]//g' \
      | sed 's/▸/>/g; s/…/../g; s/·/../g; s/↑/^^/g; s/↓/vv/g; s/→/>>/g; s/⏎/E/g')"
    ascii="$(printf '%s' "$plain" | LC_ALL=C tr -cd ' -~' | wc -c | tr -d ' ')"
    wide="$(printf '%s' "$plain" | LC_ALL=C tr -d ' -~' | wc -c | tr -d ' ')"
    cols=$(( ascii + (wide / 3) * 2 ))
    [ "$cols" -gt "$widest" ] && widest=$cols
  done < "$TEST_TEMP/frame.out"
  run echo "$widest"
  assert [ "$output" -le 49 ]
  assert [ "$output" -ge 45 ]
}

@test "account: the menu cuts a long login to the window" {
  # A line wider than the window wraps, the frame is a row taller than the
  # kit counted and walks down the window a row on every key.
  ui_utf8
  _mk_account work
  _account_meta_set work who "an-extremely-long-email-address-that-would-certainly-wrap@a-very-long-domain.example.com"
  _accounts_load_rows default
  _acct_window 24 44
  _acct_menu 1 0 > "$TEST_TEMP/frame.out"
  run _acct_widest "$TEST_TEMP/frame.out"
  assert [ "$output" -le 43 ]
  assert [ "$output" -ge 40 ]
  run _acct_menu_text 1 0
  assert_line --index 1 "  an-extremely-long-email-address-that-wo…"
}

@test "account: a pinned box is not re-stamped with the host account's identity" {
  # The per-project builder is HOST-first for identity, which is right for a
  # box on the shared login and wrong for a pinned one: it re-stamped the host
  # account's email and organisation onto a box running as somebody else, on
  # every start.
  command -v jq >/dev/null || skip "needs jq"
  _mk_account work
  _box_account_write "$CN" work
  container_name_for() { echo "$CN"; }
  mkdir -p "$HOME/.claude"
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"userID":"abc"}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  run jq -r '.oauthAccount // "absent"' "$TEST_TEMP/store/claude.json"
  assert_output "absent"
  # userID is machine-scoped rather than account-scoped, so it still comes from
  # the host.
  run jq -r '.userID' "$TEST_TEMP/store/claude.json"
  assert_output "abc"
}

@test "account: an unpinned box still gets the host identity, exactly as before" {
  command -v jq >/dev/null || skip "needs jq"
  mkdir -p "$HOME/.claude"
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"userID":"abc"}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  run jq -r '.oauthAccount.emailAddress' "$TEST_TEMP/store/claude.json"
  assert_output "host@example.com"
}

@test "account: a pinned box does not even read a sibling box's identity file" {
  # The gate sits behind the del, so its effect on the OUTPUT is masked. What
  # it does observably is stop a pinned box reading other projects' files at
  # all, which is the part worth pinning: nothing in those files says which
  # account they belong to.
  command -v jq >/dev/null || skip "needs jq"
  _mk_account work
  _box_account_write "$CN" work
  container_name_for() { echo "$CN"; }
  _newest_sibling_identity() { : > "$TEST_TEMP/sibling-read"; }
  printf '{}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  [ ! -f "$TEST_TEMP/sibling-read" ]
  # And an UNPINNED box still does, so the gate is the only difference.
  _box_account_remove "$CN"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  [ -f "$TEST_TEMP/sibling-read" ]
}

@test "account: a pinned box does not inherit a sibling box's login either" {
  # The sibling scan picks the newest per-project file holding a login, and
  # nothing in that file says which ACCOUNT it belongs to.
  command -v jq >/dev/null || skip "needs jq"
  _mk_account work
  _box_account_write "$CN" work
  container_name_for() { echo "$CN"; }
  mkdir -p "$CLEAT_PROJECTS_DIR/other"
  printf '{"oauthAccount":{"emailAddress":"sibling@example.com"}}\n' > "$CLEAT_PROJECTS_DIR/other/claude.json"
  printf '{}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  run jq -r '.oauthAccount // "absent"' "$TEST_TEMP/store/claude.json"
  assert_output "absent"
}

# ── what the completeness critic found ─────────────────────────────────────

@test "account: a merely STOPPED box is not mistaken for one with a live session" {
  # _box_has_live_agent maps ANY docker top failure to "live", and docker top
  # fails on a stopped container while container_exists (docker ps -a) is true
  # for one. Without is_running every stopped box read as live, which is the
  # normal steady state: the idle sweep stops boxes by itself.
  _pass_gates
  _mk_account work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 1; }
  _box_has_live_agent() { return 0; }
  docker() { case "$1" in inspect) printf '%s\n' "/home/coder/.cleat-auth" ;; *) return 1 ;; esac; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "live Claude session"
}

@test "account: unpinning a stopped box is not refused either" {
  # cleat account default is the escape hatch the picker's first row exists
  # for, so wedging it on a stopped box closes the only way back.
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 1; }
  _box_has_live_agent() { return 0; }
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
}

@test "account: removing is not wedged by one stale stopped box on the machine" {
  # _account_pinned_boxes scans EVERY pin file, not this project's, so one
  # stopped box anywhere made the account unremovable from every directory.
  _pass_gates
  _mk_account work
  _box_account_write "box-elsewhere" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 1; }
  _box_has_live_agent() { return 0; }
  run _account_do_remove work 1
  assert_success
  [ ! -d "$CLEAT_ACCOUNTS_DIR/work" ]
}

@test "account: identity is captured on a host with no jq" {
  # Who an account is comes from the server's answer, read with the flat reader
  # on every host. macOS base has no jq, and a reader that needed it named no
  # account there. The answer is pretty-printed here, whitespace and all.
  _mk_account work 1000 old-token
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  _account_profile_curl() {
    printf '{\n  "account": {\n    "uuid": "%s",\n    "email": "alice@example.com"\n  },\n  "organization": {\n    "uuid": "org-0001",\n    "name": "Acme Ltd",\n    "cc_onboarding_flags": {}\n  }\n}\n200' "$UUID_WORK"
  }
  _hide_jq
  run _account_sync_out "$CN"
  unset -f command
  assert_success
  run _account_meta_get work who
  assert_output "alice@example.com"
  run _account_meta_get work org
  assert_output "Acme Ltd"
  run _account_meta_get work uuid
  assert_output "$UUID_WORK"
}

@test "account: a refused switch leaves no pin file behind at all" {
  # _box_account_read SANITISES, so asserting it reports `default` passes even
  # when a junk pin file is sitting on disk for _account_pinned_boxes and
  # cleat account rm to iterate.
  _pass_gates
  run _account_do_switch "Bad Name" main "$CN" "$TEST_TEMP/proj"
  assert_failure
  [ ! -f "$CLEAT_BOX_ACCOUNTS_DIR/$CN" ]
}

@test "account: every attach re-stages the stored credential" {
  # Another box may have refreshed it since this one last ran, so the staging
  # is not only a switch-time step. Asserting the env var alone passes with
  # the staging deleted.
  _mk_account work 1789003600000 fresher
  _box_account_write "cleat-stagetest" work
  _host_clip_cmd() { echo ""; }
  docker() {
    case "$1" in
      inspect) printf '%s\n' "/home/coder/.cleat-auth" ;;
      *) command docker "$@" ;;
    esac
  }
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  run exec_claude "cleat-stagetest" --dangerously-skip-permissions
  run grep -c "fresher" "$CLEAT_RUN_DIR/cleat-stagetest/auth/.credentials.json"
  assert_output "1"
}

@test "account: the plain listing renders a row rather than only the empty note" {
  # cleat account list is the non-TTY path for every pipe and every CI run,
  # and the smoke test runs it with NO accounts, so the row-rendering half
  # never executed anywhere in the suite.
  _mk_account work
  _account_meta_set work who "you@example.com"
  run _accounts_picker_text main "$CN"
  assert_success
  assert_output --partial "work"
  assert_output --partial "you@example.com"
  assert_output --partial "default"
}

# Three accounts for the two tests below. The first by name has nothing
# recorded, the second everything a row and its pane can say, the third is
# signed out and has nothing recorded either: it comes after the one that
# has, so a line it borrowed from the row above would show.
_mk_three_accounts() {
  _mk_account a-name-longer-than-13
  _mk_account lab-a
  _account_meta_set lab-a who "a@example.com"
  _account_meta_set lab-a plan "Max"
  _account_meta_set lab-a org "Example Org"
  _account_meta_set lab-a usage_at "$_CLEAT_NOW_S"
  _account_meta_set lab-a usage_five 12
  _account_meta_set lab-a usage_week 34
  _account_meta_set lab-a last_used $(( _CLEAT_NOW_S - 7200 ))
  _mk_account work 1789003600000 ""
}

# work into the trash three hours before the test's clock and lab-a two. The
# trash stamps a removal with the machine's clock, which the fixed clock of
# this file is behind, so each is moved to the stamp it should have.
_trash_three_hours_and_two() {
  _account_trash work
  _account_trash lab-a
  mv "$CLEAT_ACCOUNTS_DIR/.trash/"*-work "$CLEAT_ACCOUNTS_DIR/.trash/$(( _CLEAT_NOW_S - 10800 ))-work"
  mv "$CLEAT_ACCOUNTS_DIR/.trash/"*-lab-a "$CLEAT_ACCOUNTS_DIR/.trash/$(( _CLEAT_NOW_S - 7200 ))-lab-a"
}

@test "account: the pane says the plan, the organisation and the usage of the row under the cursor. A row with none of them says that nothing is recorded" {
  # The usage is loaded with the rows and stands in the pane's first line
  # after the plan and the organisation. No test read it there until
  # 2026-11-20. A row with nothing recorded says so in its own words,
  # whatever the row above it holds.
  ui_utf8
  _acct_window 24 80
  _mk_three_accounts
  _accounts_load_rows default
  _ACCT_CURSOR=2
  run _acct_text
  assert_line --index 4 "  ▸ lab-a                  ok          a@example.com"
  assert_line --index 6 "    Max · Example Org · 5h 12% · 7d 34%"
  assert_line --index 7 "    last used 2h ago"
  _ACCT_CURSOR=3
  run _acct_text
  assert_line --index 5 "  ▸ work                   signed out  not used yet"
  assert_line --index 6 "    no usage recorded for this account"
  assert_line --index 7 "    never used in a box"
  _ACCT_CURSOR=1
  run _acct_text
  assert_line --index 6 "    no usage recorded for this account"
  assert_line --index 7 "    never used in a box"
  # The trash says what a removed account was and how long it has been
  # gone, each row in its own words too. No usage: a removed account has no
  # window worth showing.
  _trash_three_hours_and_two
  _ACCT_VIEW=trash
  _accounts_load_trash_rows
  _ACCT_CURSOR=0
  run _acct_text
  assert_line --index 2 "  ▸ lab-a         removed     a@example.com"
  assert_line --index 4 "    Max · Example Org"
  assert_line --index 5 "    removed 2h ago, kept 30 days"
  _ACCT_CURSOR=1
  run _acct_text
  assert_line --index 3 "  ▸ work          removed     no login was recorded"
  assert_line --index 4 "    nothing was recorded about this account"
  assert_line --index 5 "    removed 3h ago, kept 30 days"
}

# A plain list as a terminal shows it, the blank lines in: no colour left.
_acct_plain() { sed $'s/\033\\[[0-9;]*m//g' "$1"; }

@test "account: the plain list keeps the row a script reads: the state as the word after the name and two lines under it" {
  pin_host_linux
  # What a pipe, a window too small and cleat account list get. The scripts
  # of test/e2e and the manual release test read a row as words: the name,
  # then the state. So the list is held here whole, with its blank lines,
  # the mark of the account the box uses, a name longer than its column
  # still followed by its state and a state of two words. Until 2026-11-20
  # no test read more of a row than the name and the login.
  # What a script gets: no terminal, so no row is cut.
  _ui_terminal() { return 1; }
  _mk_three_accounts
  _box_account_write "$CN" lab-a
  local want jq_line=""
  # A host with no jq says so under the list, as its last line.
  if ! command -v jq >/dev/null 2>&1; then
    jq_line=$'\n'"  Usage figures need jq on the host, which is not installed, so they are not shown."
  fi
  want="
  Claude accounts (box main)

     default       shared     your own ~/.claude login
      what every box uses until you pin it to a named account
      cannot be renamed or removed
     a-name-longer-than-13 ok         not used yet
      no usage recorded for this account
      never used in a box
   • lab-a         ok         a@example.com
      Max · Example Org · 5h 12% · 7d 34%
      last used 2h ago
     work          signed out not used yet
      no usage recorded for this account
      never used in a box

  Switch with cleat account <name> [box]. Back to your shared login with cleat account default.
  Rename or remove with cleat account rename and cleat account rm.${jq_line}"
  _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  assert_output "$want"
  # On the shared login the mark stands on its row and on no other.
  _box_account_write "$CN" default
  _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  assert_line --index 1 "   • default       shared     your own ~/.claude login"
  assert_line --index 7 "     lab-a         ok         a@example.com"
  run grep -c "•" "$TEST_TEMP/plain.out"
  assert_output 1
  # An empty trash says for how long a removed account is kept.
  _accounts_trash_text > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  assert_line --index 0 --partial "The account trash is empty."
  assert_line --index 1 "    Removed accounts are kept for 30 days."
  assert_equal "${#lines[@]}" 2
  # The trash, read the same way: the word after a name is removed and the
  # login is the one the account had. Newest first, each with how long it
  # has been gone.
  _trash_three_hours_and_two
  _accounts_trash_text > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  assert_output "
  Removed accounts (kept 30 days)

     lab-a         removed    a@example.com
      removed 2h ago, kept 30 days
     work          removed    no login was recorded
      removed 3h ago, kept 30 days

  Bring one back with cleat account restore <name>."
}

@test "account: the plain list of a host with no jq says that the usage figures need it" {
  _mk_account work
  _hide_jq
  _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  # Its last line, under the two that say how to switch and to rename.
  assert_equal "${lines[${#lines[@]}-1]}" "  Usage figures need jq on the host, which is not installed, so they are not shown."
}

@test "account: with no named account the plain list still names a held login" {
  # The pointer every plain list prints, under the note about the first
  # account too. Until 2026-11-20 only the list with an account was read
  # for it.
  _mk_held kept-token
  _accounts_picker_text main "$CN" > "$TEST_TEMP/plain.out"
  run _acct_plain "$TEST_TEMP/plain.out"
  assert_line --index 0 --partial "No named accounts yet."
  assert_line "    1 held login. See it with cleat account held."
}

@test "account: rename and restore work through their command-level wrappers" {
  _mk_account work
  run _account_do_rename work other
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/other" ]
  _account_trash other
  run _account_do_restore other
  assert_success
  [ -d "$CLEAT_ACCOUNTS_DIR/other" ]
  run _account_do_restore never-existed
  assert_failure
}

@test "account: the mount probe succeeds against a healthy modern box" {
  # Every switch test either takes the daemon down or stubs the probe to fail,
  # so the success path had never executed.
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  docker() { case "$1" in inspect) printf '%s\n%s\n' "/workspace" "/home/coder/.cleat-auth" ;; *) return 1 ;; esac; }
  run _account_box_ready "cleat-healthy"
  assert_success
}

@test "account: capture never reads a project file" {
  # Found on a real Mac. The per-project claude.json holds whatever identity
  # Claude last wrote there, and a box that was pinned but never RAN as the
  # account (no auth mount, or pinned and never started) still holds the
  # SHARED login's. Reading it named a brand-new account with the maintainer's
  # own email. The box writes that file, so it is never read for identity.
  _pass_gates
  _mk_account work
  _box_account_write "$CN" work
  local key
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  printf '{"oauthAccount":{"emailAddress":"primary@example.com","organizationName":"Primary Org"}}\n' \
    > "$CLEAT_PROJECTS_DIR/$key/claude.json"
  # Staged or not, the file names nobody.
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  _mk_staged "$CN" 1789003600000
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _account_meta_get work who
  assert_failure
  run _account_meta_get work org
  assert_failure
  # The plan and last_used still land.
  run _account_meta_get work plan
  assert_output "max"
  run _account_meta_get work last_used
  assert_success
}

@test "account: an account the box did run as still gets its identity captured" {
  # The other half: the list names a human only through a verified harvest, so
  # the switch's harvest has to record it. The project file says one thing and
  # the server another, and the server wins.
  _pass_gates
  _mk_account work 1000 old-token
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  local key
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  printf '{"oauthAccount":{"emailAddress":"stale@example.com","organizationName":"Stale Org"}}\n' \
    > "$CLEAT_PROJECTS_DIR/$key/claude.json"
  _profile_says "$UUID_WORK" real@example.com "Real Org"
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "real@example.com"
  run _account_meta_get work who
  assert_output "real@example.com"
  run _account_meta_get work org
  assert_output "Real Org"
}

@test "account: the launch summary does not call a pinned box's auth shared" {
  # The line sits directly above the summary block that names the account, so
  # "Auth shared" on a pinned box contradicted the line under it.
  _mk_account work
  _box_account_write "$CN" work
  run _print_auth_line "$CN"
  assert_success
  assert_output --partial "work"
  refute_output --partial "shared"
}

@test "account: a pinned box without the account mount says its auth is shared" {
  # The pin stays on a box that predates the account mount, but the exec runs
  # it on the shared login. The launch line read the pin and printed a green
  # "Auth from account work" above a session on the shared login.
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  mock_docker_inspect $'/workspace\n/home/coder/.claude'
  run _print_auth_line "$CN"
  assert_success
  assert_output --partial "Auth shared"
  refute_output --partial "Auth from account"
  # With the mount the pin is in effect.
  mock_docker_inspect $'/workspace\n/home/coder/.claude\n/home/coder/.cleat-auth'
  run _print_auth_line "$CN"
  assert_output --partial "Auth from account"
}

@test "account: the auth line of an account is green from the tick to the name, the name printed as text" {
  _mk_account work
  _box_account_write "$CN" work
  GREEN='\033[32m'; BLUE='\033[34m'; RESET='\033[0m'
  run _print_auth_line "$CN"
  assert_success
  assert_output $'  \033[32m✔ Auth from account work\033[0m'
  # The name is text, never a format: a percent sign or a backslash in what
  # the account read gives no escape and no colour.
  _account_effective() { printf '%s' 'w%sx\033[31m'; }
  run _print_auth_line "$CN"
  assert_output $'  \033[32m✔ Auth from account w%sx\\\\033[31m\033[0m'
  # The other forms keep their words.
  _account_effective() { printf '%s' "$_ACCOUNT_DEFAULT"; }
  run _print_auth_line "$CN"
  assert_output $'  \033[32m✔ Auth shared\033[0m'
}

@test "account: an unpinned box still says its auth is shared" {
  run _print_auth_line "$CN"
  assert_success
  assert_output --partial "Auth shared"
}

@test "account: a box CREATED while pinned is not stamped with the host identity either" {
  # The two refresh paths passed the container name; the create path did not.
  # So `cleat rm` then `cleat account <name>` then a start gave the right
  # credential with the WRONG name on it, which is what /usage shows inside
  # the box. Found on a real Mac, 2026-09-12.
  command -v jq >/dev/null || skip "needs jq"
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  _mk_account work
  _box_account_write "$cname" work
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"userID":"abc"}\n' > "$HOME/.claude.json"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/project" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  [ -f "$f" ]
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
}

@test "account: an unpinned box created the same way still gets the host identity" {
  command -v jq >/dev/null || skip "needs jq"
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"userID":"abc"}\n' > "$HOME/.claude.json"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/project" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  run jq -r '.oauthAccount.emailAddress' "$f"
  assert_output "host@example.com"
}

@test "account: switching drops the identity the box is carrying" {
  # Claude shows the account email from oauthAccount in the per-project
  # claude.json and from nowhere else: the credential blob carries no identity
  # and the access token is opaque. A COMPLETE oauthAccount also freezes it,
  # because profileFetchedAt lives inside that object and the refetch only runs
  # when the key is absent. The start rebuild never reaches a RUNNING box.
  command -v jq >/dev/null || skip "needs jq"
  _pass_gates
  _mk_account work
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  printf '{"oauthAccount":{"emailAddress":"previous@example.com","profileFetchedAt":9999999999999},"userID":"abc","projects":{"/workspace":{}}}\n' > "$f"
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
  # Everything else in the file survives: this is a targeted delete, not a
  # rebuild, and the file is a live bind source.
  run jq -r '.userID' "$f"
  assert_output "abc"
  run jq -r '.projects["/workspace"] | type' "$f"
  assert_output "object"
}

@test "account: unpinning drops it too" {
  command -v jq >/dev/null || skip "needs jq"
  _mk_account work
  _box_account_write "$CN" work
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  printf '{"oauthAccount":{"emailAddress":"named@example.com"},"userID":"abc"}\n' > "$f"
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
}

@test "account: a renamed account still drops its boxes' identity when it is removed" {
  # The remove finds each box's claude.json through the key recorded with the
  # pin, so a rename that rewrote the pin without it stranded the name again.
  command -v jq >/dev/null || skip "needs jq"
  _pass_gates
  _mk_account work
  local f
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  f="$CLEAT_PROJECTS_DIR/$(_derive_project_session_key "$TEST_TEMP/proj" main)/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"work@example.com"},"userID":"abc"}\n' > "$f"
  run _account_do_rename work work2
  assert_success
  run _account_do_remove work2 1
  assert_success
  run jq -r '.oauthAccount // "absent"' "$f"
  assert_output "absent"
}

@test "account: a hand-edited pin key never reaches outside the projects store" {
  # The pin file is hand-editable and its second line is joined into a path.
  command -v jq >/dev/null || skip "needs jq"
  _pass_gates
  _mk_account work
  mkdir -p "$CLEAT_PROJECTS_DIR" "${CLEAT_PROJECTS_DIR%/*}/outside"
  printf '{"oauthAccount":{"emailAddress":"keep@example.com"}}\n' > "${CLEAT_PROJECTS_DIR%/*}/outside/claude.json"
  printf 'work\n../outside\n' > "$CLEAT_BOX_ACCOUNTS_DIR/$CN"
  run _account_do_remove work 1
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
  run jq -r '.oauthAccount.emailAddress' "${CLEAT_PROJECTS_DIR%/*}/outside/claude.json"
  assert_output "keep@example.com"
}

@test "account: the identity delete keeps the file's inode for a live bind mount" {
  # An atomic temp-and-mv swaps the inode out from under a running container,
  # which is why _refresh_project_claude_json refuses to touch a running box at
  # all. This one has to be safe on one.
  command -v jq >/dev/null || skip "needs jq"
  local key f before after
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  printf '{"oauthAccount":{"emailAddress":"x@example.com"}}\n' > "$f"
  before="$(ls -i "$f" | awk '{print $1}')"
  run _account_invalidate_identity "$TEST_TEMP/proj" main
  assert_success
  after="$(ls -i "$f" | awk '{print $1}')"
  [ "$before" = "$after" ]
}

@test "account: the identity delete refuses a symlinked store" {
  command -v jq >/dev/null || skip "needs jq"
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  mkdir -p "$CLEAT_PROJECTS_DIR/$key"
  f="$CLEAT_PROJECTS_DIR/$key/claude.json"
  printf '{"oauthAccount":{"emailAddress":"x@example.com"}}\n' > "$TEST_TEMP/outside.json"
  ln -s "$TEST_TEMP/outside.json" "$f"
  run _account_invalidate_identity "$TEST_TEMP/proj" main
  assert_success
  run jq -r '.oauthAccount.emailAddress' "$TEST_TEMP/outside.json"
  assert_output "x@example.com"
}

@test "account: a pinned box does not inherit the shared usage cache either" {
  # Claude guards cachedUsageUtilization against cross-account reuse by
  # comparing its accountUuid against oauthAccount, and a pinned box has
  # deliberately removed oauthAccount. So the entry is written with no uuid and
  # read back as a match, and a failed live fetch inside the hour would show
  # the OTHER account's numbers as "last-known usage".
  command -v jq >/dev/null || skip "needs jq"
  _mk_account work
  _box_account_write "$CN" work
  container_name_for() { echo "$CN"; }
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"cachedUsageUtilization":{"utilization":42}}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  run jq -r '.cachedUsageUtilization // "absent"' "$TEST_TEMP/store/claude.json"
  assert_output "absent"
}

@test "account: an unpinned box keeps the usage cache, which is its own account's" {
  command -v jq >/dev/null || skip "needs jq"
  printf '{"oauthAccount":{"emailAddress":"host@example.com"},"cachedUsageUtilization":{"utilization":42}}\n' > "$HOME/.claude.json"
  mkdir -p "$TEST_TEMP/store"
  _build_project_claude_json "$TEST_TEMP/store/claude.json" "" "$CN"
  run jq -r '.cachedUsageUtilization.utilization' "$TEST_TEMP/store/claude.json"
  assert_output "42"
}

@test "account: a pin the box cannot honour reports as the shared login, not as the account" {
  # The box keeps its pin (it has to outlive the cleat rm that fixes it) and
  # the attach falls back to the shared login, so anything that REPORTS the
  # account has to ask the same question the attach does.
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  docker() { case "$1" in inspect) printf '%s\n' "/workspace" ;; *) return 1 ;; esac; }
  run _account_effective "$CN"
  assert_failure
  assert_output "default"
}

@test "account: a pin the box CAN honour reports as the account" {
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  docker() { case "$1" in inspect) printf '%s\n' "/home/coder/.cleat-auth" ;; *) return 1 ;; esac; }
  run _account_effective "$CN"
  assert_success
  assert_output "work"
}

@test "account: cannot-tell is not demotion, since the next run creates the mount" {
  # A box that does not exist yet gets the mount from the next docker run, so
  # a probe that cannot answer must not report the pin as broken.
  _mk_account work
  _box_account_write "$CN" work
  _daemon_up() { return 1; }
  container_exists() { return 1; }
  run _account_effective "$CN"
  assert_success
  assert_output "work"
}

@test "account: an unpinned box answers with the sentinel and no docker call" {
  : > "$TEST_TEMP/docker.log"
  docker() { echo "$1" >> "$TEST_TEMP/docker.log"; return 1; }
  run _account_effective "$CN"
  assert_success
  assert_output "default"
  [ ! -s "$TEST_TEMP/docker.log" ]
}

@test "account: the Claude image upgrade keeps the image's own cleat labels" {
  # docker commit writes a fresh config, so without re-stamping, the upgraded
  # image loses sh.cleat.image-spec and sh.cleat.version. That fails OPEN in
  # the rebuild prompt, so it never nags: the cost is that a genuine spec bump
  # can then never reach that user again. Measured on a real Mac.
  : > "$TEST_TEMP/commit.log"
  image_exists() { return 0; }
  _image_claude_version() { echo "2.1.1"; }
  _image_spec_version() { echo "4"; }
  _image_cleat_version() { echo "1.4.3"; }
  docker() {
    case "$1" in
      commit) printf '%s\n' "$*" >> "$TEST_TEMP/commit.log"; return 0 ;;
      *) return 0 ;;
    esac
  }
  run _upgrade_claude_image latest
  run cat "$TEST_TEMP/commit.log"
  assert_output --partial "sh.cleat.image-spec=4"
  assert_output --partial "sh.cleat.version=1.4.3"
}

@test "account: an unlabelled image does not gain a fabricated label" {
  : > "$TEST_TEMP/commit.log"
  image_exists() { return 0; }
  _image_claude_version() { echo "2.1.1"; }
  _image_spec_version() { echo ""; }
  _image_cleat_version() { echo ""; }
  docker() {
    case "$1" in
      commit) printf '%s\n' "$*" >> "$TEST_TEMP/commit.log"; return 0 ;;
      *) return 0 ;;
    esac
  }
  run _upgrade_claude_image latest
  run cat "$TEST_TEMP/commit.log"
  refute_output --partial "sh.cleat"
}

@test "account: usage is never polled on an expired login because an MCP token beside it is alive" {
  # The expiry that gates a poll is the Claude login's own. An MCP server's
  # token written after it in the same file says nothing about the login.
  mkdir -p "$CLEAT_ACCOUNTS_DIR/work"
  printf '{"claudeAiOauth":{"accessToken":"a-token","refreshToken":"r-token","expiresAt":%s},"mcpOAuth":{"s|1":{"accessToken":"m","refreshToken":"m","expiresAt":%s}}}' \
    $(( (_CLEAT_NOW_S - 3600) * 1000 )) $(( (_CLEAT_NOW_S + 86400) * 1000 )) > "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  curl() { cat >/dev/null 2>&1; echo "CURL RAN" >> "$TEST_TEMP/curl.log"; }
  run _account_usage_fetch work
  assert_failure
  [ ! -f "$TEST_TEMP/curl.log" ]
}

@test "account: a credential file past the size cap never reads as a live login" {
  # The staged copy lives in a directory the box can write. Its expiry is read
  # before any size check. Past the cap the login is not there to read.
  local pad f="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  pad="$(printf '%*s' 70000 '' | tr ' ' x)"
  printf '{"pad":"%s","claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1789003600000}}' "$pad" > "$f"
  run _account_cred_expiry "$f"
  assert_output "0"
  # The same login inside the cap reads, so the 0 above is the cap and not the shape.
  printf '{"pad":"x","claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1789003600000}}' > "$f"
  run _account_cred_expiry "$f"
  assert_output "1789003600000"
}

# ── credential readers scoped to the Claude login ──────────────────────────
#
# The file Claude writes also holds mcpOAuth, one entry per MCP server with its
# own tokens. Claude writes it before claudeAiOauth when the MCP login came
# first (mc) and after it otherwise (cm). $1 = order, $2 = the Claude login's
# accessToken, $3 = its refreshToken.
_mcp_order_blob() {
  local claude mcp
  claude="\"claudeAiOauth\":{\"accessToken\":\"$2\",\"refreshToken\":\"$3\",\"expiresAt\":1789007200000,\"scopes\":[\"user:inference\",\"user:profile\"],\"subscriptionType\":\"max\",\"rateLimitTier\":\"default_claude_max_20x\"}"
  mcp="\"mcpOAuth\":{\"linear|0123456789abcdef\":{\"serverName\":\"linear\",\"serverUrl\":\"https://mcp.linear.app/mcp\",\"accessToken\":\"MCP-SERVER-TOKEN\",\"refreshToken\":\"MCP-SERVER-REFRESH\",\"expiresAt\":1789086400000,\"scope\":\"read write\"}}"
  if [ "$1" = cm ]; then
    printf '{%s,%s}\n' "$claude" "$mcp"
  else
    printf '{%s,%s}\n' "$mcp" "$claude"
  fi
}

@test "account: a reader scoped to claudeAiOauth never returns a coresident MCP token" {
  local f="$TEST_TEMP/cred.json" leg order
  for leg in jq nojq; do
    [ "$leg" = nojq ] && _hide_jq
    for order in cm mc; do
      _mcp_order_blob "$order" sk-ant-oat01-OWN sk-ant-ort01-OWN > "$f"
      run _account_cred_str "$f" accessToken
      assert_output "sk-ant-oat01-OWN"
      run _account_cred_str "$f" refreshToken
      assert_output "sk-ant-ort01-OWN"
      # The plan the list shows is the login's own too.
      _mk_account work
      cp "$f" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
      _account_capture_meta work
      run _account_meta_get work plan
      assert_equal "$leg $order $output" "$leg $order max"
    done
  done
  # Two access tokens inside the login are two answers. Neither is read.
  printf '{"claudeAiOauth":{"accessToken":"sk-ant-oat01-FIRST","refreshToken":"r","accessToken":"sk-ant-oat01-SECOND","expiresAt":1789007200000}}\n' > "$f"
  run _account_cred_str "$f" accessToken
  assert_failure
  assert_output ""
  # A refresh token held as a number is not a string, so it reads as absent.
  printf '{"claudeAiOauth":{"accessToken":"a","refreshToken":12345,"expiresAt":1789007200000}}\n' > "$f"
  run _account_cred_str "$f" refreshToken
  assert_failure
  assert_output ""
}

@test "account: a blanked login beside a live MCP entry reads as signed out on either host" {
  # invalid_grant writes EMPTY tokens back into claudeAiOauth and leaves every
  # MCP entry alone. The live MCP tokens must not make the login look alive.
  local leg order
  for leg in jq nojq; do
    [ "$leg" = nojq ] && _hide_jq
    for order in cm mc; do
      _mk_account work
      _mcp_order_blob "$order" "" "" > "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
      run _account_auth_state work
      assert_equal "$leg $order $output" "$leg $order signed out"
      run _account_cred_plausible "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
      assert_failure
      # The same file with the login intact reads as alive, so the two above
      # are the scope and not the fixture.
      _mcp_order_blob "$order" sk-ant-oat01-OWN sk-ant-ort01-OWN > "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
      run _account_auth_state work
      assert_equal "$leg $order $output" "$leg $order ok"
      run _account_cred_plausible "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
      assert_success
    done
  done
}

@test "account: an access token outside the base64url alphabet is refused and never reaches curl" {
  # The store is harvested out of a directory the box mounts read-write. The
  # token goes into a curl config that takes one directive per line.
  curl() { cat >/dev/null 2>&1; echo "CURL RAN" >> "$TEST_TEMP/curl.log"; }
  local f="$CLEAT_ACCOUNTS_DIR/work/.credentials.json" tok
  _mk_account work
  # A JSON newline escape, a raw newline, an escaped quote and a backslash.
  for tok in 'x\noutput = /tmp/pwned' "$(printf 'x\noutput = /tmp/pwned')" 'x\" output = \"/tmp/pwned' 'x\\y'; do
    printf '{"claudeAiOauth":{"accessToken":"%s","refreshToken":"r","expiresAt":1789007200000}}\n' "$tok" > "$f"
    run _account_access_token work
    assert_failure
    assert_output ""
    run _account_usage_fetch work
    assert_failure
  done
  run test -e "$TEST_TEMP/curl.log"
  assert_failure
  # Every character a real OAuth token uses still passes.
  printf '{"claudeAiOauth":{"accessToken":"sk-ant-oat01-Az09_.~+/=","refreshToken":"r","expiresAt":1789007200000}}\n' > "$f"
  run _account_access_token work
  assert_success
  assert_output "sk-ant-oat01-Az09_.~+/="
}

# ── the account lock ───────────────────────────────────────────────────────

_lock_dir() { printf '%s' "$CLEAT_ACCOUNTS_DIR/.lock"; }
_lock_plant() {   # $1 = owner record, empty for none
  mkdir -p "$(_lock_dir)"
  [[ -z "${1:-}" ]] || printf '%s\n' "$1" > "$(_lock_dir)/owner"
}
_lock_live_record() { printf 'host %s pid %s at %s' "${HOSTNAME:-unknown}" "$$" "$(date +%s)"; }
_lock_pinned_pair() {
  _pass_gates
  _mk_account a 1789003600000 token-a
  _mk_account b 1789002000000 token-b
  _box_account_write "$CN" a
  _mk_staged "$CN" 1789003600000
}
_lock_absent() {   # $1 = what just ran
  run test -e "$(_lock_dir)"
  assert_equal "$1 left the lock: $status" "$1 left the lock: 1"
}

@test "account: every locked action releases the account lock" {
  # A lock left behind by a successful action wedges every later attach,
  # session end and switch until it ages out.
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  run _account_sync_in "$CN"
  _lock_absent sync_in
  run _account_sync_out "$CN"
  _lock_absent sync_out
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_success
  _lock_absent switch
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  _lock_absent unpin
  run _account_rename b c
  assert_success
  _lock_absent rename
  run _account_do_remove c 1
  assert_success
  _lock_absent remove
  run _account_restore c
  assert_success
  _lock_absent restore
  _box_account_write "$CN" a
  run _account_release_all
  _lock_absent release_all
  run _account_wipe_run_dir "$CN"
  _lock_absent wipe
  run _box_account_read "$CN"
  assert_output "a"
}

@test "account: a lock whose owner has exited is taken over" {
  # A Ctrl-C inside a locked section leaves the directory behind.
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "host ${HOSTNAME:-unknown} pid 2147483646 at $(date +%s)"
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "b"
}

@test "account: a lock with no owner record yet is honoured, and taken over once past the grace period" {
  # mkdir comes before the record write, so a record-less lock is usually a
  # winner a moment from writing it. One that stays record-less was killed in
  # that moment and must not wedge the feature.
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant ""
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_failure
  run _box_account_read "$CN"
  assert_output "a"
  _path_mtime() { printf '%s' "$(( $(date +%s) - _ACCOUNT_LOCK_GRACE_S - 5 ))"; }
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "b"
}

@test "account: a lock past the age bound is taken over even while its pid is alive" {
  # A pid recycled after a reboot answers kill -0 for a process that never
  # held the lock.
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "host ${HOSTNAME:-unknown} pid $$ at $(( $(date +%s) - _ACCOUNT_LOCK_STALE_S - 5 ))"
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "b"
}

@test "account: a lock held by a live process is waited on, never taken" {
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  local rec
  rec="$(_lock_live_record)"
  _lock_plant "$rec"
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Another cleat command is changing accounts right now."
  run cat "$(_lock_dir)/owner"
  assert_output "$rec"
  # Another machine's pid cannot be probed from here, so a fresh record from
  # one is honoured whatever its pid is, until the age bound.
  rec="host not-${HOSTNAME:-unknown}.example pid 2147483646 at $(date +%s)"
  _lock_plant "$rec"
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_failure
  run cat "$(_lock_dir)/owner"
  assert_output "$rec"
  run _box_account_read "$CN"
  assert_output "a"
}

# A command of its own, not a call nested in the shell that holds the lock.
_lock_second() { ( _ACCOUNT_LOCK_DEPTH=0; "$@" ); }

@test "account: a second command waits and is refused where mkdir tells both yes, and has the lock after the release" {
  local rec
  _lock_pinned_pair
  yes_mkdir
  _account_lock_pause() { echo waited >> "$TEST_TEMP/pauses"; }
  _ACCOUNT_LOCK_WAIT_S=1
  _account_lock
  rec="$(cat "$(_lock_dir)/owner")"
  run _lock_second _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Another cleat command is changing accounts right now."
  run grep -c waited "$TEST_TEMP/pauses"
  assert_output "10"
  run cat "$(_lock_dir)/owner"
  assert_output "$rec"
  run _box_account_read "$CN"
  assert_output "a"
  # The owner record goes before the marker, so nobody can claim a directory
  # whose old record is about to go.
  rm() { printf '%s\n' "$*" >> "$TEST_TEMP/rm.log"; command rm "$@"; }
  _account_unlock
  unset -f rm
  run cat "$TEST_TEMP/rm.log"
  assert_output "-rf $(_lock_dir)/owner $(_lock_dir)"
  _lock_absent unlock
  run _lock_second _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_success
  _lock_absent switch
  run _box_account_read "$CN"
  assert_output "b"
}

@test "account: what a holder killed before its record left is taken over once past the grace period, with a marker or without" {
  local kind
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  for kind in bare marked; do
    _lock_plant ""
    if [ "$kind" = marked ]; then : > "$(_lock_dir)/.claimed"; fi
    run _account_lock
    assert_equal "$kind $status" "$kind $_ACCOUNT_LOCK_BUSY"
    touch -t 200001010000 "$(_lock_dir)"
    _account_lock
    run _account_lock_owned
    assert_success
    _account_unlock
    _lock_absent "$kind"
  done
}

@test "account: a steal gives back a lock that changed hands after it was judged stale" {
  # Two takers can judge the same dead lock stale. The second one's rename then
  # captures the FIRST one's fresh lock, which must go straight back.
  _lock_pinned_pair
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "host ${HOSTNAME:-unknown} pid 2147483646 at $(date +%s)"
  local live
  live="$(_lock_live_record)"
  mv() {
    if [[ "${1:-}" == "$(_lock_dir)" && ! -e "$TEST_TEMP/swapped" ]]; then
      : > "$TEST_TEMP/swapped"
      printf '%s\n' "$live" > "$(_lock_dir)/owner"
    fi
    command mv "$@"
  }
  run _account_do_switch b main "$CN" "$TEST_TEMP/proj"
  assert_failure
  run test -e "$TEST_TEMP/swapped"
  assert_success
  run _box_account_read "$CN"
  assert_output "a"
  run cat "$(_lock_dir)/owner"
  assert_output "$live"
}

@test "account: releasing never removes a lock another process now holds" {
  _account_lock
  printf 'host %s pid 2147483646 at %s\n' "${HOSTNAME:-unknown}" "$(date +%s)" > "$(_lock_dir)/owner"
  _account_unlock
  run test -d "$(_lock_dir)"
  assert_success
}

@test "account: lock ownership reads true only while this shell still holds it" {
  # The live switch writes the store only while it owns the lock. Before it takes
  # the lock, ownership is false. After it takes the lock, true. If an age-bound
  # steal by another command replaces the owner record, ownership must go false
  # again so the switch never writes over a login another command is staging.
  run _account_lock_owned
  assert_failure
  _account_lock
  run _account_lock_owned
  assert_success
  printf 'host %s pid 2147483646 at %s\n' "${HOSTNAME:-unknown}" "$(date +%s)" > "$(_lock_dir)/owner"
  run _account_lock_owned
  assert_failure
  _account_unlock
}

@test "account: something this CLI did not create at the lock path is never cleared or waited on" {
  # Only a directory is ever made there. A symlink is refused at once, even one
  # old enough to read as abandoned, rather than followed, removed or polled.
  mkdir -p "$CLEAT_ACCOUNTS_DIR" "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$(_lock_dir)"
  _path_mtime() { printf '%s' "$(( $(date +%s) - _ACCOUNT_LOCK_STALE_S - 5 ))"; }
  _account_lock_pause() { echo waited >> "$TEST_TEMP/pauses"; }
  _ACCOUNT_LOCK_WAIT_S=2
  run _account_lock
  assert_equal "$status" "$_ACCOUNT_LOCK_BUSY"
  run test -L "$(_lock_dir)"
  assert_success
  run test -e "$TEST_TEMP/elsewhere/owner"
  assert_failure
  run test -e "$TEST_TEMP/pauses"
  assert_failure
}

@test "account: a file or a FIFO at the lock path is refused at once like a symlink" {
  local kind
  _account_lock_pause() { echo waited >> "$TEST_TEMP/pauses"; }
  _ACCOUNT_LOCK_WAIT_S=2
  for kind in file fifo; do
    rm -rf "$CLEAT_ACCOUNTS_DIR" "$TEST_TEMP/pauses"
    mkdir -p "$CLEAT_ACCOUNTS_DIR"
    if [[ $kind == file ]]; then : > "$(_lock_dir)"; else mkfifo "$(_lock_dir)"; fi
    run _account_lock
    assert_equal "$status" "$_ACCOUNT_LOCK_BUSY"
    run test -e "$TEST_TEMP/pauses"
    assert_failure
    run test -d "$(_lock_dir)"
    assert_failure
  done
}

@test "account: a wipe that cannot take the account lock keeps the staged credential" {
  # Never an unlocked delete. The rest of the run dir still goes.
  _lock_pinned_pair
  _mk_account a 1000 token-a
  mkdir -p "$CLEAT_RUN_DIR/$CN/clip"
  # A journal at the run dir root goes with the rest of the directory, so it is
  # held first. That needs no lock.
  _cred_blob 1789000000000 journal-token > "$CLEAT_RUN_DIR/$CN/.prev.1789000000"
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run _account_wipe_run_dir "$CN"
  assert_success
  assert_output --partial "Kept the staged login"
  run test -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_success
  run test -d "$CLEAT_RUN_DIR/$CN/clip"
  assert_failure
  run grep -rl journal-token "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  run grep -c "token-a" "$CLEAT_ACCOUNTS_DIR/a/.credentials.json"
  assert_output "1"
}

@test "account: a nuke that cannot take the account lock keeps the run dir and the login staged in it" {
  # nuke harvests every pinned box before it wipes the run dir. A harvest that
  # cannot run must never fall through to the wipe, or it deletes a login the
  # box refreshed that no store holds yet.
  _mk_account work 1000 stored-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789003600000 staged-token > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  mock_docker_ps ""
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run cmd_nuke <<< "nuke"
  assert_output --partial "Kept $CLEAT_RUN_DIR: another cleat command is changing accounts."
  run grep -c "staged-token" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
  run grep -c "stored-token" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run _box_account_read "$CN"
  assert_output "work"
}

@test "account: an unpinned box's wipe takes no lock and removes everything" {
  # There is no store to harvest into, so a busy lock can never keep a stale run
  # dir around for a box that is not pinned. The login left in it is held
  # first, which needs no lock either.
  mkdir -p "$CLEAT_RUN_DIR/$CN/clip" "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run _account_wipe_run_dir "$CN"
  assert_success
  refute_output --partial "changing accounts"
  refute_output --partial "runtime dir"
  run test -d "$CLEAT_RUN_DIR/$CN"
  assert_failure
}

@test "account: a session that cannot take the account lock touches neither credential and says so" {
  _mk_account work 1000 stored-token
  _box_account_write "cleat-locktest" work
  mkdir -p "$CLEAT_RUN_DIR/cleat-locktest/auth"
  _cred_blob 1789003600000 staged-token > "$CLEAT_RUN_DIR/cleat-locktest/auth/.credentials.json"
  _host_clip_cmd() { echo ""; }
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run exec_claude "cleat-locktest" --dangerously-skip-permissions
  assert_output --partial "starts with the login it already has"
  assert_output --partial "The login this session refreshed was not saved"
  assert_output --partial "saved when the next session ends"
  run grep -c "stored-token" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run grep -c "staged-token" "$CLEAT_RUN_DIR/cleat-locktest/auth/.credentials.json"
  assert_output "1"
  # And the box still reads its own store: the env var is not dropped.
  run assert_docker_exec_has "CLAUDE_SECURESTORAGE_CONFIG_DIR=/home/coder/.cleat-auth"
  assert_success
}

@test "account: the session-end busy note comes after the reclaim, so a clean exit at a terminal never erases it" {
  # On a clean exit at a terminal exec_claude moves the cursor up a line and
  # erases it, to reclaim the line Claude leaves behind. Printed before that,
  # the note's last line was the one erased.
  _mk_account work 1000 stored-token
  _box_account_write "cleat-locktest" work
  mkdir -p "$CLEAT_RUN_DIR/cleat-locktest/auth"
  _cred_blob 1789003600000 staged-token > "$CLEAT_RUN_DIR/cleat-locktest/auth/.credentials.json"
  _host_clip_cmd() { echo ""; }
  _is_tty() { return 0; }
  _restore_terminal() { :; }
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run exec_claude "cleat-locktest" --dangerously-skip-permissions
  # The clean-exit leg, with its reclaim.
  assert_output --partial "Session ended"
  assert_output --partial $'\033[A\033[2K'
  local after="${output#*The login this session refreshed was not saved}"
  run printf '%s' "$after"
  assert_output --partial "It stays in the box and is saved when the next session ends."
  refute_output --partial $'\033[A'
}

@test "account: a verb that cannot take the account lock changes nothing, while list still draws" {
  # The harvest at the top of every cleat account run is the first to wait. A
  # verb that went on to wait a second time would hold the terminal for twice
  # the timeout before saying the same thing.
  _pass_gates
  _mk_account work 1000 stored-token
  _box_account_write "$(container_name_for "$(resolve_project "$PWD")" main)" work
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  eval "$(declare -f _account_lock | sed '1s/^_account_lock /_acct_orig_lock /')"
  _account_lock() { echo attempt >> "$TEST_TEMP/lock-attempts"; _acct_orig_lock "$@"; }
  run cmd_account rename work other
  assert_failure
  assert_output --partial "Another cleat command is changing accounts right now."
  run grep -c attempt "$TEST_TEMP/lock-attempts"
  assert_output "1"
  run test -d "$CLEAT_ACCOUNTS_DIR/work"
  assert_success
  run cmd_account list
  assert_success
  assert_output --partial "work"
}

@test "account: rename and restore that cannot take the account lock say so, not that the account is missing" {
  # The usual case: the project's box is unpinned, so the harvest at the top of
  # the verb takes no lock and the busy status comes back from the rename or the
  # restore itself.
  _pass_gates
  _mk_account work 1000 stored-token
  _mk_account gone 1000 gone-token
  _account_trash gone
  run _box_account_read "$(container_name_for "$(resolve_project "$PWD")" main)"
  assert_output "$_ACCOUNT_DEFAULT"
  _ACCOUNT_LOCK_WAIT_S=0
  _lock_plant "$(_lock_live_record)"
  run cmd_account rename work other
  assert_failure
  assert_output --partial "Another cleat command is changing accounts right now."
  refute_output --partial "Could not rename"
  run cmd_account restore gone
  assert_failure
  assert_output --partial "Another cleat command is changing accounts right now."
  refute_output --partial "No removed account"
  refute_output --partial "Trash:"
  run test -d "$CLEAT_ACCOUNTS_DIR/work"
  assert_success
  run test -e "$CLEAT_ACCOUNTS_DIR/other"
  assert_failure
  run test -e "$CLEAT_ACCOUNTS_DIR/gone"
  assert_failure
  run _account_trash_scan
  assert_output --partial "	gone"
}

@test "account: a pin rewrite never shows a reader an empty pin" {
  # The attach, status and the launch summary read the pin without the lock,
  # and an empty pin reads as the shared login.
  _box_account_write "$CN" a
  local f
  f="$(_box_account_file "$CN")"
  printf() {
    if [[ "${2:-}" == "b" && ! -e "$TEST_TEMP/seen" ]]; then
      head -n1 "$f" > "$TEST_TEMP/seen" 2>/dev/null
    fi
    builtin printf "$@"
  }
  _box_account_write "$CN" b
  unset -f printf
  run cat "$TEST_TEMP/seen"
  assert_output "a"
  run _box_account_read "$CN"
  assert_output "b"
  # No temp file is left for a glob over the pins to trip on.
  run _account_pinned_boxes b
  assert_output "$CN"
}

@test "account: a locked body that calls a locking wrapper nests instead of waiting on itself" {
  # Waiting on its own lock would end in the timeout, and every caller treats
  # that as "change nothing", so the harvest would be skipped without a word.
  _mk_account work 1000
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  _ACCOUNT_LOCK_WAIT_S=0
  _account_lock
  run _account_sync_out "$CN"
  assert_success
  _account_unlock
  _lock_absent "the outer hold"
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: the pin directory is not readable by other users" {
  # At the host umask it listed every container name and the account pinned
  # to it.
  rm -rf "$CLEAT_BOX_ACCOUNTS_DIR"
  umask 022
  _box_account_write "$CN" work
  run stat -c '%a' "$CLEAT_BOX_ACCOUNTS_DIR"
  [ "$status" -eq 0 ] || run stat -f '%Lp' "$CLEAT_BOX_ACCOUNTS_DIR"
  assert_output "700"
}

@test "account: a snapshot refuses a symlink swapped in after the regular-file check" {
  # The staged file is box-writable. A symlink swapped in between the check and
  # the open would have the host read any file the user can read.
  local src="$CLEAT_RUN_DIR/$CN/auth/.credentials.json" secret="$TEST_TEMP/host-secret.json"
  mkdir -p "${src%/*}"
  _cred_blob > "$src"
  printf '{"secret":"FAKE-HOST-SECRET"}\n' > "$secret"
  mktemp() {
    rm -f "$src"
    ln -s "$secret" "$src"
    command mktemp "$@"
  }
  run _account_snapshot_cred "$src"
  assert_failure
  assert_output ""
  unset -f mktemp
  # Nothing is left behind in the accounts directory.
  run bash -c 'ls -A "$1" | grep -c "^[.]snap[.]"' _ "$CLEAT_ACCOUNTS_DIR"
  assert_output "0"
  # The same file with no swap snapshots, so the refusal above is the swap.
  rm -f "$src"
  _cred_blob > "$src"
  run _account_snapshot_cred "$src"
  assert_success
  run cat "$output"
  assert_output --partial "r-token"
}

@test "account: a snapshot copies a regular credential at mode 0600" {
  # The read moved into a bounded child in v1.5.4 and the old subshell umask
  # went with it. mktemp already makes the copy 0600, so this pins the outcome:
  # a normal credential still snapshots and the copy is not world-readable.
  local src="$CLEAT_RUN_DIR/$CN/auth/.credentials.json" snap mode
  mkdir -p "${src%/*}"
  _cred_blob > "$src"
  snap="$(_account_snapshot_cred "$src")"
  [ -n "$snap" ] || fail "the snapshot returned no path for a regular credential"
  run cat "$snap"
  assert_output --partial "r-token"
  mode="$(stat -c '%a' "$snap" 2>/dev/null || stat -f '%Lp' "$snap")"
  assert_equal "$mode" "600"
}

@test "account: a box pinned while rm waits at its prompt is unpinned too" {
  # The pinned boxes were read before the question and never again, so a box
  # pinned while it was on screen stayed pinned to a store in the trash.
  _pass_gates
  _is_interactive() { return 0; }
  _mk_account work
  _box_account_write "$CN" work
  _ui_ask() {
    _box_account_write "cleat-late-abcdef12" work
    _mk_staged "cleat-late-abcdef12" 1
    return 0
  }
  run _account_do_remove work 0
  assert_success
  run _box_account_read "cleat-late-abcdef12"
  assert_output "default"
  run test -e "$CLEAT_RUN_DIR/cleat-late-abcdef12/auth/.credentials.json"
  assert_failure
}

# ── held logins ────────────────────────────────────────────────────────────
#
# A login a box had that no store took is copied to accounts/.held before any
# wipe, switch, remove or attach deletes or replaces it.

_mode_of() { stat -c '%a' "$1" 2>/dev/null || stat -f '%Lp' "$1"; }

# $1 = refreshToken tag. Holds a login for $CN and leaves its id in HELD_ID.
_mk_held() {
  _cred_blob "${2:-1789025200000}" "$1" > "$TEST_TEMP/held-src.json"
  _account_hold "$TEST_TEMP/held-src.json" "${3-work}" "$CN" "${4:-unsaved}"
  HELD_ID="$_ACCOUNT_HELD_ID"
}

@test "account: a switch that cannot keep the outgoing login changes nothing" {
  # The hold is impossible, so the switch away, the unpin and the remove all
  # stop before anything moves, and the lock is released.
  _pass_gates
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789028800000 store-token
  _mk_account other 1789025200000 other-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 box-login > "$staged"
  : > "$CLEAT_ACCOUNTS_DIR/.held"
  run _account_do_switch other main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Nothing was switched"
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Nothing was switched"
  run _account_do_remove work 1
  assert_failure
  assert_output --partial "Nothing was removed"
  run _box_account_read "$CN"
  assert_output "work"
  run _account_exists work
  assert_success
  run grep -c box-login "$staged"
  assert_output "1"
  run test -e "$CLEAT_ACCOUNTS_DIR/.lock"
  assert_failure
}

@test "account: a staged login the store already holds is wiped with no held copy" {
  # The same grant, and the store is at least as fresh. Holding it would bury
  # every real held login under a copy of every box on the account.
  local mode
  for mode in jq nojq; do
    [[ "$mode" == nojq ]] && _hide_jq
    _mk_account work 1789028800000 same-grant
    _box_account_write "$CN" work
    mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
    _cred_blob 1789025200000 same-grant > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
    run _account_sync_out "$CN"
    assert_success
    run _account_wipe_run_dir "$CN"
    assert_success
    refute_output --partial "Kept"
    run test -d "$CLEAT_RUN_DIR/$CN"
    assert_failure
    run test -e "$CLEAT_ACCOUNTS_DIR/.held"
    assert_failure
  done
  unset -f command
}

@test "account: a symlinked staged credential is never copied into the held logins" {
  # The auth dir is the box's own mount, so a link there can point at any file
  # the host user can read.
  _pass_gates
  _mk_account work 1789028800000 store-token
  _mk_account other 1789025200000 other-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 host-secret > "$TEST_TEMP/host.json"
  ln -s "$TEST_TEMP/host.json" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_do_switch other main "$CN" "$TEST_TEMP/proj"
  assert_success
  run grep -rl host-secret "$CLEAT_ACCOUNTS_DIR"
  assert_failure
}

@test "account: setting aside a box's leftover files skips links, pipes, non-credentials and the store's own copy" {
  local rd="$CLEAT_RUN_DIR/$CN" auth="$CLEAT_RUN_DIR/$CN/auth"
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  mkdir -p "$auth"
  _cred_blob 1789025200000 store-token > "$auth/.credentials.json"
  _cred_blob 1789025200000 planted-through-link > "$TEST_TEMP/host.json"
  ln -s "$TEST_TEMP/host.json" "$auth/.cleat-link.json"
  mkfifo "$auth/.pipe.json"
  printf '{"hooks":{}}\n' > "$rd/settings.json"
  cp "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" "$auth/.credentials.json.tmp.AbC123"
  # The one real leftover: a journal at the run dir root.
  _cred_blob 1789021600000 journal-token > "$rd/.prev.1789000000"
  # A second box whose auth dir is itself a link to a host directory.
  mkdir -p "$CLEAT_RUN_DIR/cleat-linked-abcdef12" "$TEST_TEMP/hostdir"
  _cred_blob 1789025200000 linked-dir-secret > "$TEST_TEMP/hostdir/.cleat-prev.json"
  ln -s "$TEST_TEMP/hostdir" "$CLEAT_RUN_DIR/cleat-linked-abcdef12/auth"
  run _account_hold_run_extras "$CN"
  assert_success
  run _account_hold_run_extras cleat-linked-abcdef12
  assert_success
  run grep -rl journal-token "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  run grep -rlE "planted-through-link|store-token|linked-dir-secret" "$CLEAT_ACCOUNTS_DIR/.held"
  assert_failure
}

@test "account: switching an unpinned box keeps a login left in its auth dir" {
  # No harvest looks at a box that is not pinned, so a staged file a crash left
  # there went with the switch.
  _pass_gates
  _mk_account work 1789028800000 store-token
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 left-login > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  assert_output --partial "Kept a login left behind"
  run grep -rl left-login "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  run grep -c store-token "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
}

@test "account: a wipe does not keep a staged file that is not a credential" {
  # Claude blanks both tokens on invalid_grant. The harvest refuses that, and a
  # wipe that kept auth/ on every refusal left the directory for good while
  # cleat clean reported pruning it on every run.
  _mk_account work 1000 store-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  printf '{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":1789025200000}}\n' > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_sync_out "$CN"
  assert_failure
  run _account_wipe_run_dir "$CN"
  assert_success
  run test -d "$CLEAT_RUN_DIR/$CN"
  assert_failure
  run test -e "$CLEAT_ACCOUNTS_DIR/.held"
  assert_failure
}

@test "account: held logins are 0600 in a 0700 directory and a symlinked held directory is refused" {
  local entry
  umask 022
  _mk_held held-token
  entry="$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID"
  run _account_held_id_ok "$HELD_ID"
  assert_success
  run _mode_of "$CLEAT_ACCOUNTS_DIR/.held"
  assert_output "700"
  run _mode_of "$entry"
  assert_output "700"
  run _mode_of "$entry/.credentials.json"
  assert_output "600"
  run _mode_of "$entry/meta"
  assert_output "600"
  # A link where the held logins go is refused, never written through.
  CLEAT_ACCOUNTS_DIR="$TEST_TEMP/accounts2"
  mkdir -p "$CLEAT_ACCOUNTS_DIR" "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$CLEAT_ACCOUNTS_DIR/.held"
  run _account_hold "$TEST_TEMP/held-src.json" work "$CN" unsaved
  assert_failure
  run ls -A "$TEST_TEMP/elsewhere"
  assert_output ""
}

@test "account: held logins are swept after the trash window and fresh ones are kept" {
  local held="$CLEAT_ACCOUNTS_DIR/.held" now
  now="$(date +%s)"
  mkdir -p "$held/1000000000-AbC123" "$held/${now}-XyZ789" "$held/not-an-id"
  _cred_blob > "$held/1000000000-AbC123/.credentials.json"
  _cred_blob > "$held/${now}-XyZ789/.credentials.json"
  run _account_trash_sweep
  assert_success
  run test -d "$held/1000000000-AbC123"
  assert_failure
  run test -d "$held/${now}-XyZ789"
  assert_success
  run test -d "$held/not-an-id"
  assert_success
}

@test "account: held logins are listed with where they were headed and how to save one" {
  _mk_held listed-token
  run _accounts_held_text
  assert_success
  assert_output --partial "$HELD_ID"
  assert_output --partial "from box $CN, for account work"
  assert_output --partial "cleat account adopt <id> <name>"
  run _account_held_count
  assert_output "1"
  # Every plain list points at them.
  _mk_account work
  run _accounts_picker_text main "$CN"
  assert_success
  assert_output --partial "1 held login. See it with"
}

@test "account: the list names held logins on its status line" {
  ui_utf8
  _acct_window 24 100
  _mk_account one
  _ACCT_VIEW="live"
  _accounts_load_rows one
  _ACCT_TRASH_N=0
  _ACCT_HELD_N=0
  run _acct_text
  refute_output --partial "held"
  _ACCT_HELD_N=3
  run _acct_text
  assert_line --index 6 "  held (3): cleat account held"
  # Beside the trash, after it.
  _ACCT_TRASH_N=2
  run _acct_text
  assert_line --index 6 "  → trash (2)  held (3): cleat account held"
  # The trash names none: they are no part of it.
  _ACCT_VIEW="trash"
  _mk_trashed work 1788996400
  _accounts_load_trash_rows
  run _acct_text
  refute_output --partial "held"
}

@test "account: a held login adopted under a new name becomes that account" {
  _mk_held adopted-token 1789025200000 "" left-in-box
  run _account_do_adopt "$HELD_ID" fresh
  assert_success
  run grep -c adopted-token "$CLEAT_ACCOUNTS_DIR/fresh/.credentials.json"
  assert_output "1"
  run _mode_of "$CLEAT_ACCOUNTS_DIR/fresh/.credentials.json"
  assert_output "600"
  run _mode_of "$CLEAT_ACCOUNTS_DIR/fresh"
  assert_output "700"
  run test -e "$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID"
  assert_failure
  # An id that is not held, or a name that cannot be an account, changes nothing.
  _mk_held second-token
  run _account_do_adopt 1789000000-ZZZZZZ other
  assert_failure
  run _account_do_adopt "$HELD_ID" held
  assert_failure
  run _account_exists other
  assert_failure
  run test -d "$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID"
  assert_success
}

@test "account: adopting into an existing account holds the credential it replaces" {
  local first
  _mk_account work 1789028800000 old-store-token
  _mk_held new-token
  first="$HELD_ID"
  run _account_do_adopt "$first" work
  assert_success
  run grep -c new-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run grep -rl old-store-token "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  run test -e "$CLEAT_ACCOUNTS_DIR/.held/$first"
  assert_failure
}

@test "account: an adopted login carries its own identity and the one it replaced keeps its own" {
  local held_old=""
  _mk_account work 1789028800000 old-store-token
  # No uuid: an account saved before any harvest was verified. Two known and
  # different uuids are refused instead (see the adopt identity test).
  printf 'who\tx@example.com\norg\tX Org\n' > "$CLEAT_ACCOUNTS_DIR/work/meta"
  # The held login knows who it is but not its organisation.
  _cred_blob 1789025200000 new-token > "$TEST_TEMP/held-src.json"
  _account_hold "$TEST_TEMP/held-src.json" work "$CN" unsaved new-uuid-0002 y@example.com ""
  run _account_do_adopt "$_ACCOUNT_HELD_ID" work
  assert_success
  run _account_meta_get work who
  assert_output "y@example.com"
  run _account_meta_get work uuid
  assert_output "new-uuid-0002"
  # Never left naming the organisation of the login that was replaced.
  run _account_meta_get work org
  assert_output ""
  # The replaced login is held under the name it was saved with.
  local d
  for d in "$CLEAT_ACCOUNTS_DIR/.held"/*; do held_old="$d"; done
  run grep -c old-store-token "$held_old/.credentials.json"
  assert_output "1"
  run _account_meta_get_at "$held_old" who
  assert_output "x@example.com"
  run _account_meta_get_at "$held_old" org
  assert_output "X Org"
}

@test "account: adopting into an account whose pinned box has a live session changes nothing" {
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  cp "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_held adopted-token 1789025200000 "" left-in-box
  run _account_do_adopt "$HELD_ID" work
  assert_failure
  assert_output --partial "has a live Claude session"
  run test -f "$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID/.credentials.json"
  assert_success
  run grep -c store-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run grep -c store-token "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
}

@test "account: an adopt that cannot keep a pinned box's login saves nothing" {
  _pass_gates
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 box-login > "$staged"
  _mk_held adopted-token 1789025200000 "" left-in-box
  # No copy of the box's login can be taken.
  _account_snapshot_cred() { return 1; }
  run _account_do_adopt "$HELD_ID" work
  assert_failure
  assert_output --partial "Could not keep the login"
  assert_output --partial "Nothing was saved"
  run test -f "$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID/.credentials.json"
  assert_success
  run grep -c store-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run grep -c box-login "$staged"
  assert_output "1"
  run test -e "$CLEAT_ACCOUNTS_DIR/.lock"
  assert_failure
}

@test "account: an adopt whose store write fails keeps the held login" {
  _mk_account work 1789028800000 store-token
  _mk_held adopted-token
  # The write into the store fails, the way a full disk does.
  _account_write_cred() { return 1; }
  run _account_do_adopt "$HELD_ID" work
  assert_failure
  assert_output --partial "The held login is still there"
  run grep -c adopted-token "$CLEAT_ACCOUNTS_DIR/.held/$HELD_ID/.credentials.json"
  assert_output "1"
  run grep -c store-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: an attach that cannot keep the login it would replace stages nothing and says so" {
  # The store's login is newer and a different one. It is staged only once the
  # box's login is held. The held logins have nowhere to go.
  _pass_gates
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 box-login > "$staged"
  : > "$CLEAT_ACCOUNTS_DIR/.held"
  _account_box_ready() { return 0; }
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  assert_output --partial "starts with the login it already has: it could not be kept before staging"
  assert_output --partial "is writable"
  run grep -c box-login "$staged"
  assert_output "1"
  # Re-selecting the account the box is on stages the same way and names why.
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Could not keep the login"
  run grep -c box-login "$staged"
  assert_output "1"
}

@test "account: nuke keeps the run dir when a login in it cannot be kept" {
  mock_docker_ps_a ""
  # Something that is not a directory where the held logins go.
  : > "$CLEAT_ACCOUNTS_DIR/.held"
  # A pinned box with a login its store does not have.
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 box-login > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run cmd_nuke <<< "nuke"
  assert_output --partial "could not be saved anywhere else"
  run grep -c box-login "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_output "1"
  # A box that is not pinned, with a journal in it, while no box is pinned.
  CLEAT_RUN_DIR="$TEST_TEMP/run-unpinned"
  CLEAT_BOX_ACCOUNTS_DIR="$TEST_TEMP/pins-empty"
  mkdir -p "$CLEAT_BOX_ACCOUNTS_DIR" "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 journal-token > "$CLEAT_RUN_DIR/$CN/auth/.cleat-prev.json"
  run cmd_nuke <<< "nuke"
  assert_output --partial "could not be saved anywhere else"
  run grep -c journal-token "$CLEAT_RUN_DIR/$CN/auth/.cleat-prev.json"
  assert_output "1"
}

@test "account: a login whose copy cannot be taken is never deleted" {
  _pass_gates
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json" accts="$CLEAT_ACCOUNTS_DIR"
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789025200000 box-login > "$staged"
  # A box that is not pinned, with no directory to copy its login into.
  CLEAT_ACCOUNTS_DIR="$TEST_TEMP/accounts-is-a-file"
  : > "$CLEAT_ACCOUNTS_DIR"
  run _account_wipe_run_dir "$CN"
  assert_success
  assert_output --partial "could not be saved anywhere else"
  run grep -c box-login "$staged"
  assert_output "1"
  # A pinned box whose login cannot be copied, for a switch and for a wipe.
  CLEAT_ACCOUNTS_DIR="$accts"
  _mk_account work 1789028800000 store-token
  _mk_account other 1789025200000 other-token
  _box_account_write "$CN" work
  _account_snapshot_cred() { return 1; }
  run _account_do_switch other main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Nothing was switched"
  run grep -c box-login "$staged"
  assert_output "1"
  run _account_wipe_run_dir "$CN"
  assert_success
  run grep -c box-login "$staged"
  assert_output "1"
}

# ── identity-verified harvest ──────────────────────────────────────────────
#
# A newer staged login is saved over the store only when it is provably the same
# account: the same refresh token, or the account uuid the server names for it.
# Every test that reaches the server stubs _account_profile_curl, and the setup's
# curl answers nothing for the rest.

@test "account: a login verified as the pinned account is harvested and its identity recorded" {
  # A rotated refresh token is a different grant, so only the server can say it
  # is still this account. The uuid matches the recorded one, so it is saved,
  # and what the account shows afterwards is the server's current answer.
  _mk_account work 1000 old-token
  printf 'uuid\t%s\nwho\told@example.com\norg\tOld Org\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789003600000 rotated-token > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _profile_says "$UUID_WORK" New@Example.com "New Org"
  run _account_sync_out "$CN"
  assert_success
  run grep -c rotated-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run _account_meta_get work uuid
  assert_output "$UUID_WORK"
  run _account_meta_get work who
  assert_output "New@Example.com"
  run _account_meta_get work org
  assert_output "New Org"
  run test -e "$CLEAT_ACCOUNTS_DIR/.held"
  assert_failure
}

@test "account: an unchanged refresh token is harvested without asking the server" {
  # A refresh that kept the grant is the same login, and most refreshes are that.
  _mk_account work 1000
  printf 'uuid\t%s\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write "$CN" work
  _mk_staged "$CN" 1789003600000
  # Were it asked, the server would call this login someone else's.
  _profile_says "$UUID_OTHER" other@example.com
  run _account_sync_out "$CN"
  assert_success
  run grep -c 1789003600000 "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run test -e "$TEST_TEMP/profile-asked"
  assert_failure
}

@test "account: an MCP login both files share never stands in for the same Claude login" {
  # Claude writes mcpOAuth ahead of claudeAiOauth after /login, and an attach
  # copies the store's whole file into the box, so the store and a login made in
  # the box as someone else can open with the same MCP refresh token.
  local leg cn staged
  for leg in jq nojq; do
    [ "$leg" = nojq ] && _hide_jq
    cn="cleat-mcp-$leg"
    _mk_account "work-$leg"
    printf 'uuid\t%s\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work-$leg/meta"
    _mcp_order_blob mc at-store rt-store | sed 's/1789007200000/1789003600000/' \
      > "$CLEAT_ACCOUNTS_DIR/work-$leg/.credentials.json"
    _box_account_write "$cn" "work-$leg"
    staged="$CLEAT_RUN_DIR/$cn/auth/.credentials.json"
    mkdir -p "${staged%/*}"
    _mcp_order_blob mc at-other rt-other > "$staged"
    _profile_says "$UUID_OTHER" other@example.com
    run _account_sync_out "$cn"
    assert_equal "$leg $status" "$leg 2"
    run grep -c rt-store "$CLEAT_ACCOUNTS_DIR/work-$leg/.credentials.json"
    assert_output "1"
  done
  unset -f command
}

@test "account: an expired access token is never sent to the server" {
  # Asking with a dead token only earns a 401, and refreshing it first could
  # rotate a refresh token another copy still holds. It reads as cannot tell.
  _mk_account work 1000 old-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  # Newer than the store, but its access token expired a second ago.
  _cred_blob 1788999999000 rotated-token > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _profile_says "$UUID_WORK" work@example.com
  run _account_sync_out "$CN"
  assert_equal "$status" 3
  run test -e "$TEST_TEMP/profile-asked"
  assert_failure
  run grep -c old-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a login the server cannot be asked about is left where it is" {
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1000 old-token
  _box_account_write "$CN" work
  mkdir -p "${staged%/*}"
  _profile_says "$UUID_WORK" work@example.com
  # An access token a curl config cannot carry safely.
  printf '{"claudeAiOauth":{"accessToken":"at \\"x","refreshToken":"rotated","expiresAt":1789003600000}}\n' > "$staged"
  run _account_sync_out "$CN"
  assert_equal "unsafe $status" "unsafe 3"
  # No curl on the host.
  _cred_blob 1789003600000 rotated > "$staged"
  command() {
    if [ "$1" = "-v" ] && [ "$2" = "curl" ]; then return 1; fi
    builtin command "$@"
  }
  run _account_sync_out "$CN"
  unset -f command
  assert_equal "no-curl $status" "no-curl 3"
  run test -e "$TEST_TEMP/profile-asked"
  assert_failure
  run grep -c old-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: the profile request carries the token on stdin and ends with the status code" {
  command -v curl >/dev/null || skip "needs curl"
  curl() { cat > "$TEST_TEMP/curl.stdin"; printf '%s\n' "$*" > "$TEST_TEMP/curl.argv"; }
  run _account_profile_curl "SECRET-TOKEN"
  assert_success
  run cat "$TEST_TEMP/curl.argv"
  refute_output --partial "SECRET-TOKEN"
  run cat "$TEST_TEMP/curl.stdin"
  assert_output --partial 'header = "Authorization: Bearer SECRET-TOKEN"'
  assert_output --partial 'url = "https://api.anthropic.com/api/oauth/profile"'
  assert_output --partial 'max-time = 3'
  # A real curl reads that config: the last line is the code, 000 when nothing
  # answered, which is "cannot tell".
  unset -f curl
  _ACCOUNT_PROFILE_URL="http://127.0.0.1:9/api/oauth/profile"
  run _account_profile_curl "tok"
  assert_output "$(printf '\n000')"
  _mk_account work 1789003600000 rt
  run _account_cred_identity "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_equal "$status" 3
  assert_output ""
}

@test "account: the profile reader takes the account uuid and nothing forged inside a string" {
  local body leg want
  body='{"account":{"full_name":"x \"uuid\":\"forged-uuid-0000\",\"email\":\"evil@example.com\"","uuid":"'"$UUID_WORK"'","email":"real@example.com"},"organization":{"name":"Org \"name\":\"Forged\"","uuid":"org-0001","cc_onboarding_flags":{}}}'
  want="$(printf '%s\t%s\t%s' "$UUID_WORK" real@example.com 'Org "name":"Forged"')"
  for leg in jq nojq; do
    [ "$leg" = nojq ] && _hide_jq
    run _account_profile_parse "$body"
    assert_success
    assert_output "$want"
  done
  unset -f command
}

@test "account: the profile reader refuses a shape it does not know" {
  # Not a vacuous pass: the reader exists.
  run type -t _account_profile_parse
  assert_output "function"
  local u="$UUID_WORK" e='"email":"a@example.com"' body
  for body in \
    '{"account":{"uuid":"'"$u"'",'"$e"'},"account":{"uuid":"'"$UUID_OTHER"'","email":"b@example.com"}}' \
    '{"account":{"uuid":"'"$u"'",'"$e"'},"meta":{"account":{"role":"member"}}}' \
    '{"account":{"uuid":"'"$u"'",'"$e"',"memberships":{"org":"x"}}}' \
    '{"account":{"uuid":"'"$u"'","uuid":"'"$UUID_OTHER"'",'"$e"'}}' \
    '{"account":{"uuid":"'"$u"'"}}' \
    '{"account":{"uuid":"'"$u"'","email":""}}' \
    '{"account":{"uuid":"not a uuid!",'"$e"'}}' \
    '{"account":{"uuid":"abc",'"$e"'}}' \
    '{"account":{"uuid":12345678901,'"$e"'}}' \
    '{"type":"error","error":{"type":"authentication_error","message":"Invalid bearer token"}}' \
    ''; do
    run _account_profile_parse "$body"
    assert_equal "$status:$output <- $body" "1: <- $body"
  done
}

@test "account: a box that keeps refreshing a foreign login keeps one held entry, the newest" {
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json" gen
  _mk_account work 1000 store-token
  printf 'uuid\t%s\nwho\twork@example.com\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write "$CN" work
  mkdir -p "${staged%/*}"
  _profile_says "$UUID_OTHER" other@example.com
  # Every session end on a box running as another account holds a new generation.
  for gen in 1 2 3; do
    printf '{"claudeAiOauth":{"accessToken":"at-B%s","refreshToken":"rt-B%s","expiresAt":%s}}\n' \
      "$gen" "$gen" "$(( 1789003600000 + gen * 1000 ))" > "$staged"
    run _account_sync_out "$CN"
    assert_equal "gen $gen: $status" "gen $gen: 2"
  done
  run _account_held_count
  assert_output "1"
  run grep -rl '"accessToken":"at-B3"' "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  # An older generation turning up late does not replace it.
  printf '{"claudeAiOauth":{"accessToken":"at-B2","refreshToken":"rt-B2","expiresAt":1789003602000}}\n' > "$staged"
  run _account_sync_out "$CN"
  assert_equal "$status" 2
  run _account_held_count
  assert_output "1"
  run grep -rl '"accessToken":"at-B3"' "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  # A newer login the server names as a third account is not a generation of
  # the second one. Folding it in would delete the only copy of that login.
  printf '{"claudeAiOauth":{"accessToken":"at-C1","refreshToken":"rt-C1","expiresAt":1789003609000}}\n' > "$staged"
  _profile_says "3c2b1a09-8f7e-4d6c-9b5a-4f3e2d1c0b9a" third@example.com
  run _account_sync_out "$CN"
  assert_equal "$status" 2
  run _account_held_count
  assert_output "2"
  run grep -rl '"accessToken":"at-B3"' "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  run grep -rl '"accessToken":"at-C1"' "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  # The store never moved.
  run grep -c store-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a login already held as another account is not sent to the server again" {
  _mk_account work 1000 store-token
  printf 'uuid\t%s\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789003600000 foreign-token > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _profile_says "$UUID_OTHER" other@example.com
  run _account_sync_out "$CN"
  assert_equal "$status" 2
  run _account_sync_out "$CN"
  assert_equal "$status" 2
  run grep -c asked "$TEST_TEMP/profile-asked"
  assert_output "1"
  run _account_held_count
  assert_output "1"
}

@test "account: adopt refuses a login verified as a different person than the account" {
  local id
  _mk_account work 1789028800000 store-token
  printf 'uuid\t%s\nwho\twork@example.com\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _cred_blob 1789025200000 foreign-token > "$TEST_TEMP/held-src.json"
  _account_hold "$TEST_TEMP/held-src.json" work "$CN" other-account "$UUID_OTHER" other@example.com "Other Org"
  id="$_ACCOUNT_HELD_ID"
  run _account_do_adopt "$id" work
  assert_failure
  assert_output --partial "belongs to a different account than"
  assert_output --partial "other@example.com"
  assert_output --partial "Nothing was saved"
  run grep -c store-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
  run _account_meta_get work uuid
  assert_output "$UUID_WORK"
  # Nothing was exchanged: the one entry is still there and nothing joined it.
  run _account_held_count
  assert_output "1"
  run test -d "$CLEAT_ACCOUNTS_DIR/.held/$id"
  assert_success
  # Under a name of its own it is saved, with the identity the server gave it.
  run _account_do_adopt "$id" other
  assert_success
  run _account_meta_get other uuid
  assert_output "$UUID_OTHER"
  run _account_meta_get other who
  assert_output "other@example.com"
}

# ── staging by key ─────────────────────────────────────────────────────────
#
# A box's credential file also holds what the box signed into for itself (an MCP
# server's mcpOAuth, pluginSecrets). Only the account's keys cross between a box
# and a store, and a switch replaces them with one rename.

# $1 = MCP label. A box-owned member, not an object.
_mcp_member() {
  printf '"mcpOAuth":{"s|1":{"accessToken":"MCP-%s","refreshToken":"MCP-R-%s","expiresAt":1789002000000}}' "$1" "$1"
}

@test "account: a switch that cannot stage puts the pin back on the account it left" {
  # Staging replaces the old login by rename and no longer removes it first, so
  # a staging that fails leaves the old login in place. The pin has to go back
  # with it, or the next detach harvests the old account's login INTO the new
  # account's store.
  _pass_gates
  _account_usage_fetch() { return 1; }
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account old 1789003600000 old-token
  _account_ensure_dir new
  # Every reader finds the login, but it is not one JSON object the merge can
  # split, so nothing can be staged from it.
  printf '{"claudeAiOauth":{"accessToken":"a-token","refreshToken":"new-token","expiresAt":1789000100000}} trailing\n' \
    > "$CLEAT_ACCOUNTS_DIR/new/.credentials.json"
  _box_account_write "$CN" old
  mkdir -p "${staged%/*}"
  cp "$CLEAT_ACCOUNTS_DIR/old/.credentials.json" "$staged"
  run _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Could not stage"
  run _box_account_read "$CN"
  assert_output "old"
  run grep -c "old-token" "$staged"
  assert_output "1"
  run test -e "$CLEAT_ACCOUNTS_DIR/.lock"
  assert_failure
}

@test "account: a switch from the shared login that cannot stage leaves the box unpinned" {
  # A directory where the credential goes. A rename onto it would move the new
  # login INTO it, report success and leave the box with no credential at all.
  _pass_gates
  local cn="cleat-proj-dirdir12"
  _mk_account new 1789003600000 new-token
  mkdir -p "$CLEAT_RUN_DIR/$cn/auth/.credentials.json"
  run _account_do_switch new main "$cn" "$TEST_TEMP/proj"
  assert_failure
  assert_output --partial "Could not stage"
  run test -e "$CLEAT_BOX_ACCOUNTS_DIR/$cn"
  assert_failure
  run _box_account_read "$cn"
  assert_output "default"
  run grep -rl "new-token" "$CLEAT_RUN_DIR/$cn"
  assert_failure
}

@test "account: switching replaces a symlink the box planted where its credential goes" {
  # A symlink is not a login. The writer refuses to rename over one, so the
  # switch drops it and stages rather than failing on what the box planted.
  _pass_gates
  _account_usage_fetch() { return 1; }
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account old 1789003600000 old-token
  _mk_account new 1789000100000 new-token
  _box_account_write "$CN" old
  mkdir -p "${staged%/*}"
  printf 'host file\n' > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$staged"
  run _account_do_switch new main "$CN" "$TEST_TEMP/proj"
  assert_success
  run test -L "$staged"
  assert_failure
  run grep -c "new-token" "$staged"
  assert_output "1"
  run cat "$TEST_TEMP/elsewhere"
  assert_output "host file"
}

@test "account: switching to an account with no login signs the box out but keeps its MCP login" {
  # The account being left must not stay staged under the new pin, and the
  # box's own MCP server login must not go with it.
  _pass_gates
  _account_usage_fetch() { return 1; }
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account old 1789003600000 old-token
  _account_ensure_dir fresh
  _box_account_write "$CN" old
  mkdir -p "${staged%/*}"
  printf '{%s,"claudeAiOauth":{"accessToken":"a-token","refreshToken":"old-token","expiresAt":1789003600000}}\n' \
    "$(_mcp_member own)" > "$staged"
  run _account_do_switch fresh main "$CN" "$TEST_TEMP/proj"
  assert_success
  run cat "$staged"
  assert_output --partial "MCP-own"
  refute_output --partial "claudeAiOauth"
  # And the next attach, still with no login stored, leaves it as it is.
  _account_box_ready() { return 0; }
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  run cat "$staged"
  assert_output --partial "MCP-own"
  run test -e "$CLEAT_ACCOUNTS_DIR/fresh/.credentials.json"
  assert_failure
}

# The unpin, account rm and account adopt each ended a box's use of a login by
# deleting the whole staged file, which signed the box out of the MCP servers it
# logged into for itself. A switch between two named accounts kept them. All
# three now take the account's keys out and leave the rest.
_mcp_staged_fixture() {
  _pass_gates
  _account_usage_fetch() { return 1; }
  STAGED="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "${STAGED%/*}"
  printf '{%s,"claudeAiOauth":{"accessToken":"a-token","refreshToken":"work-token","expiresAt":1789003600000}}\n' \
    "$(_mcp_member own)" > "$STAGED"
}

@test "account: unpinning keeps the box's own MCP login in the staged file" {
  _mcp_staged_fixture
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
  run cat "$STAGED"
  assert_output --partial "MCP-own"
  refute_output --partial "claudeAiOauth"
  run _mode_of "$STAGED"
  assert_output "600"
}

@test "account: account rm keeps the unpinned box's own MCP login in the staged file" {
  _mcp_staged_fixture
  _is_interactive() { return 0; }
  _ui_ask() { return 0; }
  run _account_do_remove work 1
  assert_success
  run _box_account_read "$CN"
  assert_output "default"
  run cat "$STAGED"
  assert_output --partial "MCP-own"
  refute_output --partial "claudeAiOauth"
}

@test "account: account adopt keeps a pinned box's own MCP login in the staged file" {
  _mcp_staged_fixture
  _mk_held adopted-token 1789025200000 "" left-in-box
  run _account_do_adopt "$HELD_ID" work
  assert_success
  run cat "$STAGED"
  assert_output --partial "MCP-own"
  refute_output --partial "claudeAiOauth"
  run grep -c adopted-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: an unpin removes a staged file that holds nothing but the account's login" {
  _pass_gates
  _account_usage_fetch() { return 1; }
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  cp "$CLEAT_ACCOUNTS_DIR/work/.credentials.json" "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj"
  assert_success
  run test -e "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_failure
}

@test "account: staging by key writes the same bytes with and without jq" {
  # jq is optional on the host. A Mac without it and a Linux host with it must
  # harvest and stage the same bytes from the same input.
  command -v jq >/dev/null || skip "needs jq for the jq leg"
  _leg() {
    [[ "$1" == nojq ]] && _hide_jq
    _mk_account "w-$1" 1789003600000 grant
    _box_account_write "box-$1" "w-$1"
    mkdir -p "$CLEAT_RUN_DIR/box-$1/auth"
    printf '{\n  "mcpOAuth": {"s|1": {"accessToken": "MCP-own", "expiresAt": 1789002000000}},\n  "pluginSecrets": {"p": {"k": "v \\"}{\\" w"}},\n  "claudeAiOauth": {"accessToken": "harvested", "refreshToken": "grant", "expiresAt": 1789007200000}\n}\n' \
      > "$CLEAT_RUN_DIR/box-$1/auth/.credentials.json"
    _account_sync_out "box-$1"
    cat "$CLEAT_ACCOUNTS_DIR/w-$1/.credentials.json"
    echo "--"
    printf '{"claudeAiOauth":{"accessToken":"other-box","refreshToken":"grant","expiresAt":1789010800000}}\n' \
      > "$CLEAT_ACCOUNTS_DIR/w-$1/.credentials.json"
    _account_sync_in "box-$1"
    cat "$CLEAT_RUN_DIR/box-$1/auth/.credentials.json"
  }
  local out_jq out_nojq
  out_jq="$(_leg jq)"
  out_nojq="$(_leg nojq)"
  assert_equal "$out_nojq" "$out_jq"
  run printf '%s' "${out_nojq%%--*}"
  assert_output --partial "harvested"
  refute_output --partial "MCP-own"
  run printf '%s' "${out_nojq#*--}"
  assert_output --partial "other-box"
  assert_output --partial "MCP-own"
  assert_output --partial '"k": "v \"}{\" w"'
}

@test "account: a box file the splitter cannot read is replaced by the account, never merged" {
  # What a staging writes goes back into the box, so a staged file that is not
  # one clean JSON object contributes nothing rather than half of itself.
  _mk_account work 1789003600000 stored
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  printf '{"mcpOAuth":{"a":1} junk,"claudeAiOauth":{"expiresAt":1}}' > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_sync_in "$CN"
  assert_success
  run cat "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  refute_output --partial "junk"
  refute_output --partial "mcpOAuth"
  assert_output --partial "stored"
}

@test "account: the credential merge refuses to read through a symlink" {
  # Its output goes into a box or a store. Following a link would copy a HOST
  # json file there.
  _mk_account work 1789003600000 stored
  printf '{"hostSecret":"do-not-leak","claudeAiOauth":{"accessToken":"host"}}\n' > "$TEST_TEMP/host.json"
  ln -s "$TEST_TEMP/host.json" "$TEST_TEMP/link.json"
  run _account_cred_merge "$TEST_TEMP/link.json" "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_failure
  refute_output --partial "do-not-leak"
  run _account_cred_merge "" "$TEST_TEMP/link.json"
  assert_failure
  refute_output --partial "host"
}

@test "account: an attach does not rewrite a staged login that already matches the store" {
  # A rewrite moves the file under any session running in the box and gains
  # nothing. The box's own keys around the login do not make it a different one.
  _mk_account work 1789003600000 stored
  _box_account_write "$CN" work
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  mkdir -p "${staged%/*}"
  printf '{%s,"claudeAiOauth":{"accessToken":"a-token","refreshToken":"stored","expiresAt":1789003600000,"subscriptionType":"max"}}\n' \
    "$(_mcp_member own)" > "$staged"
  ln "$staged" "$TEST_TEMP/staged.link"
  run _account_sync_in "$CN"
  assert_success
  run test "$staged" -ef "$TEST_TEMP/staged.link"
  assert_success
}

@test "account: a held login keeps every key the box had" {
  # A held copy is the bytes it was found in, so an MCP login beside it is kept
  # too and a retry finds the same bytes already held.
  _mk_account work 1789028800000 store-token
  _box_account_write "$CN" work
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  mkdir -p "${staged%/*}"
  printf '{%s,"claudeAiOauth":{"accessToken":"a-token","refreshToken":"box-login","expiresAt":1789025200000}}\n' \
    "$(_mcp_member own)" > "$staged"
  cp "$staged" "$TEST_TEMP/staged.orig"
  run _account_sync_in "$CN"
  assert_success
  run grep -rl "box-login" "$CLEAT_ACCOUNTS_DIR/.held"
  assert_success
  assert_equal "${#lines[@]}" 1
  run cmp "${lines[0]}" "$TEST_TEMP/staged.orig"
  assert_success
  # The box has the store's login now, and its own MCP login is still there.
  run cat "$staged"
  assert_output --partial "store-token"
  assert_output --partial "MCP-own"
}

@test "account: a harvest never writes a store without the login it read" {
  # Every reader finds claudeAiOauth at any depth. The store keeps top-level
  # keys only. A login the box nested one level down passed every check as the
  # same grant refreshed and would have been written as {}.
  _mk_account work 1789003600000 grant
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  printf '{"wrapper":{"claudeAiOauth":{"accessToken":"nested","refreshToken":"grant","expiresAt":1789007200000}}}\n' \
    > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _account_sync_out "$CN"
  assert_failure
  run cat "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output --partial '"refreshToken":"grant","expiresAt":1789003600000'
  refute_output --partial "nested"
  # The file stays for the next session end, as for any refused harvest.
  run test -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_success
}

# ── where a login made outside `cleat run` ends up ───────────────────────────

@test "account: a login made in cleat shell on a pinned box is harvested when the shell exits" {
  # `cleat shell` is a place people run `claude`, so it is a place people run
  # `/login`. It never harvested, so the new login stayed in the box until some
  # later session end happened to pick it up, and the next attach's staging
  # deleted it first.
  mkdir -p "$TEST_TEMP/project"
  local cn staged
  cn="$(container_name_for "$TEST_TEMP/project")"
  staged="$CLEAT_RUN_DIR/$cn/auth/.credentials.json"
  _mk_account work 1000 old-token
  printf 'uuid\t%s\nwho\twork@example.com\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _box_account_write "$cn" work
  _profile_says "$UUID_WORK" work@example.com
  mock_docker_ps "$cn"
  _host_open_cmd() { echo ""; }
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  docker() {
    case "$1" in
      inspect) printf '%s\n' "/home/coder/.cleat-auth" ;;
      exec)
        # What a `/login` inside the shell leaves in the relocated store.
        if [[ "$*" == *"-- bash" ]]; then
          mkdir -p "${staged%/*}"
          _cred_blob 1789003600000 shell-login-token > "$staged"
        fi
        command docker "$@" ;;
      *) command docker "$@" ;;
    esac
  }
  run cmd_shell "$TEST_TEMP/project"
  assert_success
  run grep -c shell-login-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: a box with no account mount names its own box in the recreate hint" {
  # A bare `cleat rm` removes main. On any named box the old hint sent the user
  # to remove a different box than the one that needs recreating.
  _mk_account work
  _box_account_write "cleat-proj-deadbeef" work
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  # A mount table with no /home/coder/.cleat-auth in it.
  docker() { case "$1" in inspect) printf '/workspace\n' ;; *) command docker "$@" ;; esac; }
  _BOX=dev
  CLAUDE_ENV=()
  run _account_apply_exec_env "cleat-proj-deadbeef"
  assert_failure
  assert_output --regexp 'Box .*dev.* \(cleat-proj-deadbeef\) has no account mount'
  assert_output --partial "cleat rm dev"
}

# A pinned, running box whose `claude auth login` exec writes WHAT into the
# relocated store. $1 = the credential blob, or empty to write nothing.
_login_box() {
  mkdir -p "$TEST_TEMP/project"
  _LB_CN="$(container_name_for "$TEST_TEMP/project")"
  _LB_BLOB="$1"
  _LB_STAGED="$CLEAT_RUN_DIR/$_LB_CN/auth/.credentials.json"
  mock_docker_ps "$_LB_CN"
  _host_open_cmd() { echo ""; }
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  docker() {
    case "$1" in
      inspect) printf '%s\n' "/home/coder/.cleat-auth" ;;
      exec)
        if [[ -n "$_LB_BLOB" && "$*" == *"-- claude auth login" ]]; then
          mkdir -p "${_LB_STAGED%/*}"
          printf '%s\n' "$_LB_BLOB" > "$_LB_STAGED"
        fi
        command docker "$@" ;;
      *) command docker "$@" ;;
    esac
  }
}

@test "account: cleat login says so when the browser signed in as another account" {
  # The browser is usually signed into the primary account, so `cleat login` on
  # a box pinned to a second one is the easiest way to authorize as the wrong
  # person. The harvest holds that login. Saying nothing would leave the user
  # believing the account now has a login it does not have.
  _mk_account work 1000 old-token
  printf 'uuid\t%s\nwho\twork@example.com\n' "$UUID_WORK" > "$CLEAT_ACCOUNTS_DIR/work/meta"
  _login_box "$(_cred_blob 1789003600000 other-grant)"
  _box_account_write "$_LB_CN" work
  _profile_says "$UUID_OTHER" other@example.com
  run cmd_login "$TEST_TEMP/project"
  assert_success
  assert_output --partial "You signed in as another account, so it was not saved to"
  assert_output --partial "other@example.com"
  assert_output --partial "cleat account adopt"
  refute_output --partial "Auth saved"
  run grep -c old-token "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output "1"
}

@test "account: cleat login says so when the harvest could not take the account lock" {
  # A busy lock writes nothing. The login is in the box and the next session end
  # saves it, so the line has to say that rather than claim or deny a save.
  _mk_account work 1000 old-token
  _login_box ""
  _box_account_write "$_LB_CN" work
  _account_sync_out() { return "$_ACCOUNT_LOCK_BUSY"; }
  run cmd_login "$TEST_TEMP/project"
  assert_success
  assert_output --partial "another cleat command is changing accounts"
  assert_output --partial "saved when the next session ends"
  refute_output --partial "Auth saved"
}

# An accounts directory that cannot take the lock at all (a sudo run left it
# root-owned, a read-only mount, a full disk) was reported at three sites as
# another cleat command changing accounts, with a promise of a later save that
# can never happen. The failure is simulated the way EACCES, EROFS and ENOSPC
# look to the lock: mkdir fails and leaves nothing at the path.
_unwritable_lock() {
  local lock; lock="$(_account_lock_path)"
  eval "mkdir() { [[ \"\$1\" == '$lock' ]] && return 1; command mkdir \"\$@\"; }"
}

@test "account: cleat login names an unwritable accounts directory, not another command" {
  _mk_account work 1000 old-token
  _login_box ""
  _box_account_write "$_LB_CN" work
  _account_sync_out() { _ACCOUNT_LOCK_UNWRITABLE=1; return "$_ACCOUNT_LOCK_BUSY"; }
  run cmd_login "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Cleat cannot write to the accounts directory"
  assert_output --partial "Check that $CLEAT_ACCOUNTS_DIR is writable."
  refute_output --partial "another cleat command"
  refute_output --partial "saved when the next session ends"
}

@test "account: an attach names an unwritable accounts directory, not another command" {
  _mk_account work
  _box_account_write "$CN" work
  _account_box_ready() { return 0; }
  _unwritable_lock
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  assert_output --partial "Cleat cannot write to the accounts directory"
  assert_output --partial "Check that $CLEAT_ACCOUNTS_DIR is writable."
  refute_output --partial "Another cleat command"
}

@test "account: a run-dir wipe names an unwritable accounts directory, not another command" {
  _mk_account work
  _box_account_write "$CN" work
  _mk_staged "$CN"
  _unwritable_lock
  run _account_wipe_run_dir "$CN"
  assert_success
  assert_output --partial "Cleat cannot write to the accounts directory"
  assert_output --partial "Check that $CLEAT_ACCOUNTS_DIR is writable."
  refute_output --partial "another cleat command"
  run test -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  assert_success
}

@test "account rm refuses while a pinned box is reopening a session" {
  # A box mid-handoff still has a ticket its own terminal will consume to reopen
  # the conversation on this account. Removing the account now would unpin it out
  # from under that reopen, so rm refuses and changes nothing.
  _mk_account work
  _box_account_write "$CN" work
  local sid="d7b73579-1111-2222-3333-444455556666"
  _handoff_ticket_write "$CN" "deadbeef1234cafe" requested "$sid" work
  run _account_do_remove work 1
  assert_failure
  assert_output --partial "is still reopening a session from an earlier switch"
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ] || fail "the account was removed while a box was reopening"
}

@test "account rm refuses while a pinned box has a cleat shell open" {
  # The unpin is a move from an account to the shared login, which the switch
  # refuses with a cleat shell open (a claude started there keeps the login the
  # shell opened with). rm unpinned the box anyway.
  _pass_gates
  _mk_account work
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN"
  printf 'kind=shell\n' > "$CLEAT_RUN_DIR/$CN/.attached.$$"
  run _account_do_remove work 1
  assert_failure
  assert_output --partial "has a cleat shell open in another terminal"
  [ -d "$CLEAT_ACCOUNTS_DIR/work" ] || fail "the account was removed with a shell open"
  run _box_account_read "$CN"
  assert_output "work"
  run test -e "$CLEAT_ACCOUNTS_DIR/.lock"
  assert_failure
  # Once the shell has gone, the remove goes through.
  rm -f "$CLEAT_RUN_DIR/$CN/.attached.$$"
  run _account_do_remove work 1
  assert_success
}

# ── the live switch routing (M4) ────────────────────────────────────────────

@test "account: a running mounted box with a live session routes the switch to the live handoff" {
  _mk_account work
  _box_account_write "$CN" old; _mk_account old
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _account_box_ready() { return 0; }
  # The handoff itself is exercised in handoff.bats; here we prove the router
  # reaches it, with the flags passed through.
  _account_handoff() { echo "ROUTED $1 $2 $5 $6"; return 0; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj" 1 1
  assert_success
  assert_output "ROUTED work main 1 1"
}

@test "account: a live box with no account mount is refused, never handed over" {
  _mk_account work
  _box_account_write "$CN" old; _mk_account old
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _account_box_ready() { return 1; }
  _account_handoff() { echo "SHOULD-NOT-ROUTE"; return 0; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj" 0 0
  assert_failure
  assert_output --partial "has a live Claude session"
  refute_output --partial "SHOULD-NOT-ROUTE"
  run _box_account_read "$CN"; assert_output "old"
}

@test "account: a running mounted box with no live session keeps the offline switch" {
  _mk_account work
  _box_account_write "$CN" old; _mk_account old
  mkdir -p "$CLEAT_PROJECTS_DIR/$(_derive_project_session_key "$TEST_TEMP/proj" main)"
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 1; }
  _account_box_ready() { return 0; }
  _account_handoff() { echo "SHOULD-NOT-ROUTE"; return 0; }
  run _account_do_switch work main "$CN" "$TEST_TEMP/proj"
  assert_success
  refute_output --partial "SHOULD-NOT-ROUTE"
  assert_output --partial "is now on account"
  run _box_account_read "$CN"; assert_output "work"
}

@test "account: default unpin of a running mounted box with a live session routes to the handoff" {
  _box_account_write "$CN" old; _mk_account old
  _daemon_up() { return 0; }
  container_exists() { return 0; }
  is_running() { return 0; }
  _box_has_live_agent() { return 0; }
  _account_box_ready() { return 0; }
  _account_handoff() { echo "ROUTED $1 $2"; return 0; }
  run _account_do_switch default main "$CN" "$TEST_TEMP/proj" 0 1
  assert_success
  assert_output "ROUTED default main"
}

@test "account: a refused harvest at session end says the login was not saved" {
  # Silence read as saved. On a Mac before the inode fix every harvest refused,
  # the account kept saying "signed out" and nothing ever said why.
  _mk_account work
  _mk_staged "$CN"
  _box_account_write "$CN" work

  run _maybe_report_account_harvest_refused 1 "$CN"
  assert_success
  assert_output --partial "was not saved to"
  assert_output --partial "work"
  assert_output --partial "cleat account list"

  # A harvest that took, one held as another account's and one the server could
  # not vouch for right now each have their own line or their own silence.
  for _rc in 0 2 3 "$_ACCOUNT_LOCK_BUSY"; do
    run _maybe_report_account_harvest_refused "$_rc" "$CN"
    assert_success
    assert_output ""
  done

  # An unpinned box has no account to save to, so it stays quiet.
  _box_account_write "$CN" "$_ACCOUNT_DEFAULT"
  run _maybe_report_account_harvest_refused 1 "$CN"
  assert_output ""

  # So does a pinned box with nothing staged to save.
  _box_account_write "$CN" work
  rm -f "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  run _maybe_report_account_harvest_refused 1 "$CN"
  assert_output ""
}

@test "account: an attach stamps the account as used" {
  # Only a switch stamped last_used, so an account a box ran on all day still
  # showed the hour of the last switch. A session that ended a minute ago read
  # "last used 22h ago" in the list.
  _mk_account work
  _box_account_write "$CN" work
  _account_meta_set work last_used 1000
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _account_box_ready() { return 0; }
  _account_sync_in() { return 0; }
  date() { printf '1789400000\n'; }

  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  run _account_meta_get work last_used
  assert_output "1789400000"

  # A staging that did not take leaves it alone: the box keeps the login it
  # already has, which may be another account's.
  _account_meta_set work last_used 1000
  _account_sync_in() { return 1; }
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  run _account_meta_get work last_used
  assert_output "1000"
  unset -f date
}

@test "account: an attach refuses a newer login that belongs to another account" {
  # "Newest wins" alone handed a pinned box to a stranger. A /login made inside
  # the box as someone else refreshes to an expiry hours past the store's, so
  # the attach kept it, said the pin had taken, and the session ran and billed
  # as the other account. Found on a real Mac, 2026-09-19.
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789999999000 stranger-token > "$staged"
  # The server says it is someone else.
  _account_meta_set work uuid 11111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa
  _account_cred_identity() { printf '22222222-bbbb-4bbb-8bbb-bbbbbbbbbbbb\tother@example.com\tOther Org\n'; }

  run _account_sync_in "$CN"
  assert_success
  # The box now runs on the account it is pinned to.
  run cat "$staged"
  assert_output --partial "work-token"
  refute_output --partial "stranger-token"
  # And the stranger's login is kept, not destroyed.
  run bash -c 'grep -rl "stranger-token" "$1"/.held 2>/dev/null | head -1' _ "$CLEAT_ACCOUNTS_DIR"
  assert_success
  assert_output --partial ".held"
}

@test "account: an attach keeps a newer login the server says is this account" {
  # The common case the expiry rule exists for: the box refreshed this
  # account's own login and rotated its refresh token, so the bytes no longer
  # match the store. The box keeps it, and the store is brought up to date.
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789999999000 rotated-token > "$staged"
  _account_meta_set work uuid 11111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa
  _account_cred_identity() { printf '11111111-aaaa-4aaa-8aaa-aaaaaaaaaaaa\tme@example.com\tMy Org\n'; }
  ln "$staged" "$TEST_TEMP/staged-keep.link"

  run _account_sync_in "$CN"
  assert_success
  run cat "$staged"
  assert_output --partial "rotated-token"
  # Same inode: the file a live session already has open is not rewritten
  # underneath it just to put back bytes it already holds.
  run test "$staged" -ef "$TEST_TEMP/staged-keep.link"
  assert_success
  # The store caught up, so a later attach has it too.
  run cat "$CLEAT_ACCOUNTS_DIR/work/.credentials.json"
  assert_output --partial "rotated-token"
}

@test "account: an attach that stages a different login flags the cached identity" {
  # Only the credential moved, so Claude kept showing the name it had cached in
  # the box's claude.json and kept sending that account's organisation. On a
  # real Mac /status named the account whose login had just been held while the
  # box ran on the pinned one. Found 2026-09-20.
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789000100000 other-token > "$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"
  local key f
  key="$(_derive_project_session_key "$_RESOLVED_PROJECT" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"someone@example.com"}}\n' > "$f"
  _account_box_ready() { return 0; }

  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  run test -e "${f}.identity-stale"
  assert_success

  # The same login staged again is not an identity change, so nothing is
  # flagged and no launch spends work clearing what is already right.
  rm -f "${f}.identity-stale"
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_success
  run test -e "${f}.identity-stale"
  assert_failure
}

@test "account: an attach the server cannot vouch for keeps the login the box has" {
  # Claude rotates the refresh token on nearly every refresh, so staging the
  # store's copy over a login this box refreshed rolls it back to a grant that
  # is already spent. With the identity check unable to answer (offline, a slow
  # reply past the 3s bound, a 401) that happened on EVERY attach.
  local staged="$CLEAT_RUN_DIR/$CN/auth/.credentials.json"
  _mk_account work 1789003600000 work-token
  _box_account_write "$CN" work
  mkdir -p "$CLEAT_RUN_DIR/$CN/auth"
  _cred_blob 1789999999000 rotated-token > "$staged"
  ln "$staged" "$TEST_TEMP/offline.link"
  # The server cannot say whose login this is.
  _account_cred_identity() { return 3; }

  run _account_sync_in "$CN"
  assert_success
  run cat "$staged"
  assert_output --partial "rotated-token"
  refute_output --partial "work-token"
  # Not rewritten either: a live session holds that file open.
  run test "$staged" -ef "$TEST_TEMP/offline.link"
  assert_success
  # And nothing was quarantined for a question the server never answered.
  run bash -c 'ls -A "$1"/.held 2>/dev/null | wc -l | tr -d " "' _ "$CLEAT_ACCOUNTS_DIR"
  assert_output "0"
}

@test "account: an attach says so when the account could not be staged" {
  # Silent before: the summary printed an Account row naming the pin while the
  # box ran the session on whatever login it already had.
  _mk_account work
  _box_account_write "$CN" work
  _account_box_ready() { return 0; }
  _account_sync_in() { return 1; }
  _ACCOUNT_STAGE_UNKEPT=0
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  assert_output --partial "starts with the login it already has"
  assert_output --partial "work"

  # The two failures that already had their own line keep it, and a staging
  # that took stays quiet.
  _account_sync_in() { return 0; }
  CLAUDE_ENV=()
  run _account_apply_exec_env "$CN"
  refute_output --partial "starts with the login it already has"
}

@test "account: a shell or a login flags the cached identity when it stages another login" {
  # Both verbs stage the pinned account into the box, so both can change which
  # login it holds. Neither set the resolved project, so the flag that tells
  # the next launch to drop Claude's cached identity was written nowhere and
  # the box kept naming the account it used to be on.
  _pass_gates
  is_running() { return 0; }
  container_exists() { return 0; }
  _mk_account work 1789003600000 work-token
  local proj="$TEST_TEMP/proj-shell"
  mkdir -p "$proj"
  local cn
  cn="$(container_name_for "$proj" main)"
  _box_account_write "$cn" work
  mkdir -p "$CLEAT_RUN_DIR/$cn/auth"
  _cred_blob 1789000100000 other-token > "$CLEAT_RUN_DIR/$cn/auth/.credentials.json"
  local key f
  key="$(_derive_project_session_key "$proj" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"old@example.com"}}\n' > "$f"
  _account_box_ready() { return 0; }
  docker() { return 0; }

  run cmd_shell "$proj"
  run test -e "${f}.identity-stale"
  assert_success
}

@test "account: an oversized but real login is kept, never treated as junk" {
  # The size check ran first, so a real login in a file the box had grown past
  # the cap answered "junk" and every deleter destroyed it with no held copy.
  local f="$TEST_TEMP/big.json"
  {
    printf '{"claudeAiOauth":{"accessToken":"a-token","refreshToken":"r-token","expiresAt":1789003600000},"junk":"'
    head -c 70000 /dev/zero | tr '\0' 'x'
    printf '"}\n'
  } > "$f"
  run _account_keepable_snapshot "$f"
  # 2, not 1: cannot copy it, so keep it where it is.
  assert_equal "$status" 2

  # Junk of any size is still junk.
  printf '{"not":"a login"}\n' > "$TEST_TEMP/junk.json"
  run _account_keepable_snapshot "$TEST_TEMP/junk.json"
  assert_equal "$status" 1
}

@test "account: a deferred identity drop leaves something for the next launch" {
  # A live Claude holds claude.json open, so the drop waits. cleat account rm
  # swallows that status, so with no flag the removed account's email stayed in
  # the box forever.
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/idproj" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"gone@example.com"}}\n' > "$f"
  _box_claude_live() { return 0; }

  run _account_invalidate_identity_key "$key" "$CN"
  assert_equal "$status" 3
  run test -e "${f}.identity-stale"
  assert_success

  # With no live session the drop happens and the flag is cleared.
  _box_claude_live() { return 1; }
  run _account_invalidate_identity_key "$key" "$CN"
  assert_success
  run test -e "${f}.identity-stale"
  assert_failure
}

@test "account: an oversized per-project file is flagged for the next launch and never written" {
  # The box writes that file, so the drop reads a bounded snapshot of it. One
  # past the cap is neither read nor rewritten, and the flag stays, so the
  # launch keeps saying the box carries another account's name.
  command -v jq >/dev/null 2>&1 || skip "needs jq"
  _CLAUDE_JSON_HEADROOM_BYTES=1024
  rm -f "$HOME/.claude.json"
  local key f
  key="$(_derive_project_session_key "$TEST_TEMP/idproj" main)"
  f="$CLEAT_PROJECTS_DIR/${key}/claude.json"
  mkdir -p "${f%/*}"
  printf '{"oauthAccount":{"emailAddress":"gone@example.com"},"pad":"%s"}\n' \
    "$(head -c 4000 /dev/zero | tr '\0' x)" > "$f"
  cp "$f" "$TEST_TEMP/f.orig"
  _box_claude_live() { return 1; }
  # jq never sees it at all, not even the host's own.
  jq() { : > "$TEST_TEMP/jq.ran"; command jq "$@"; }

  run _account_invalidate_identity_key "$key" "$CN"
  assert_success
  run test -e "${f}.identity-stale"
  assert_success
  run cmp "$f" "$TEST_TEMP/f.orig"
  assert_success
  run test -e "$TEST_TEMP/jq.ran"
  assert_failure
  run bash -c 'ls -A "$1"' _ "${f%/*}"
  assert_output "$(printf 'claude.json\nclaude.json.identity-stale')"
}

@test "account: the reset clock ignores a file named like the epoch" {
  # `date -r` is an epoch on BSD and a FILE on GNU, and the fallback only fires
  # when the first form printed nothing. In a directory holding a file whose
  # name is that epoch, GNU date printed that file's mtime and exited 0, so the
  # picker showed an arbitrary time as the reset instant. cleat is normally run
  # from the project root, which the box mounts read-write.
  local e=1789900000
  local truth
  truth="$(date -r "$e" +%H:%M 2>/dev/null || date -d "@$e" +%H:%M 2>/dev/null)"
  cd "$TEST_TEMP"
  touch -t 202001010101 "$e"

  run _account_clock "$e"
  assert_success
  assert_output "$truth"
  refute_output "01:01"
}

@test "account: the words for the shared login follow the host" {
  local want
  _acct_window 24 80
  pin_host_linux
  _accounts_load_rows default
  run _acct_text
  assert_output --partial "shared      your own ~/.claude login"
  run _account_say_shared main
  assert_output --partial "is back on your shared login"
  assert_output --partial "(~/.claude)"
  pin_host_mac
  _accounts_load_rows default
  run _acct_text
  assert_output --partial "shared      your boxes' shared login"
  refute_output --partial "~/.claude login"
  want="  ✔ main is back on your shared login"
  run _account_say_shared main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$want"
  run _handoff_say_result S1d main
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output "$want"
}

@test "account: with no account yet the note names the login the boxes of the host share" {
  _is_tty() { return 1; }
  pin_host_mac
  run _accounts_empty_note
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Until then every box uses the login your boxes share."
  refute_output --partial "~/.claude"
  pin_host_linux
  run _accounts_empty_note
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_output --partial "    Until then every box uses your shared login at ~/.claude."
}
