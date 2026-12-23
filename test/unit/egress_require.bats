#!/usr/bin/env bats
# The egress gate (EGRESS-SPEC.md 5.5 to 5.7): _egress_require, the create-time
# hash, the live-policy check, the box and gateway assertions and the
# capability interlocks. Enforcement ships on. This file still sets
# _EGRESS_ENFORCING=1 after source_cli, so every assertion runs live here
# whatever the shipped value, which regressions.bats pins on its own.
load "../setup"
load "../lib/egress_fixtures"

setup() {
  _common_setup
  use_docker_stub
  source_cli
  _EGRESS_ENFORCING=1
  _daemon_up() { return 0; }
  _egress_engine_kind() { printf 'desktop-macos'; }
  _host_clip_cmd() { echo ""; }
  CN="cleat-demo-3f2a9104"
  _BOX=main
  ACTIVE_CAPS=()
  mkdir -p "$(dirname "$CLEAT_GLOBAL_CONFIG")"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  BH="$(_egress_box_hash "$CN")"
  GW="cleat-gw-$BH"
  VOL="cleat-gw-$BH-sock"
  use_gw_admin_stub
}
teardown() { _common_teardown; }


# ── Stage two, the daemon and the off path ──────────────────────────────────

@test "egress require: no policy and no label passes silently" {
  rm -f "$CLEAT_GLOBAL_CONFIG"
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run count_calls "$T_NETMODE"
  assert_output "0"
}

@test "egress require: a removed policy on a policy box refuses" {
  rm -f "$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$(_egress_policy_dir "$CN")"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=v1:0123456789abcdef"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "Egress refused box"
  assert_output --partial "created under an egress policy that no longer resolves"
  assert_output --partial "cleat egress off"
}

@test "egress require: a box with egress mode off and the label refuses like a removed policy" {
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$(_egress_policy_dir "$CN")"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=v1:0123456789abcdef"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "no longer resolves"
}

@test "egress require: with no policy a box this config directory never caged is passed unread" {
  # No rendered policy here: the label is not even asked for, whatever it is.
  rm -f "$CLEAT_GLOBAL_CONFIG"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=v1:0123456789abcdef"
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run count_calls "$T_HASH"
  assert_output "0"
}

@test "egress require: a reply that is not a label answer never reads as a label" {
  rm -f "$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$(_egress_policy_dir "$CN")"
  mock_docker_inspect "true"
  run _egress_require "$CN" start
  assert_success
  assert_output ""
}

@test "egress require: a daemon that does not answer under a policy refuses, and nothing else is probed" {
  _daemon_up() { return 1; }
  _egress_engine_kind() { echo "engine probed" >> "$TEST_TEMP/probed"; printf 'vm-backend'; }
  caged_box
  : > "$DOCKER_CALLS"
  run _egress_require "$CN" login
  assert_failure
  assert_output --partial "Egress refused box"
  assert_output --partial "Docker did not answer, so cleat cannot prove the box is caged."
  assert_output --partial "check that Docker is running, then re-run cleat"
  run count_calls "docker inspect"
  assert_output "0"
  run test -e "$TEST_TEMP/probed"
  assert_failure
}

# ── A healthy caged box ─────────────────────────────────────────────────────

@test "egress require: a caged box that passes every assertion is allowed" {
  caged_box
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run count_calls "gw-admin reload"
  assert_output "0"
}

@test "egress require: the mounts reads are the range predicates" {
  caged_box
  run _egress_require "$CN" start
  assert_success
  run count_calls "$T_SOCK"
  assert_output "1"
  run count_calls "$T_DSOCK"
  assert_output "1"
  run count_calls "$T_DESTS"
  assert_output "1"
  run count_calls "$T_NAMES"
  assert_output "1"
}

# ── One test per assertion ──────────────────────────────────────────────────

@test "egress require: a network mode other than none refuses" {
  F_NETMODE=bridge caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "network mode is not none"
}

@test "egress require: NetworkMode none with a second network in Networks refuses" {
  F_NETS="none bridge " caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "attached to a network other than none"
}

@test "egress require: a non-empty CapAdd refuses" {
  F_CAPADD='["NET_RAW"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "added capabilities"
}

@test "egress require: a missing CAP_NET_RAW refuses" {
  F_CAPDROP='["CAP_CHOWN"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "does not drop NET_RAW"
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_CAPDROP=null caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "does not drop NET_RAW"
}

@test "egress require: a capability whose name only contains ALL does not pass as ALL" {
  F_CAPDROP='["CAP_SYSLOG_ALLX"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "does not drop NET_RAW"
}

@test "egress require: the literal ALL passes" {
  F_CAPDROP='["ALL"]' caged_box
  run _egress_require "$CN" start
  assert_success
}

@test "egress require: a non-empty ExtraHosts refuses" {
  F_EXTRA='["host.docker.internal:host-gateway"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "extra host entries"
}

@test "egress require: IpcMode private passes and IpcMode host refuses" {
  F_NS='||shareable' caged_box
  run _egress_require "$CN" start
  assert_success
  local ns
  for ns in '||host' 'host||private' '|host|private'; do
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    F_NS="$ns" caged_box
    run _egress_require "$CN" start
    assert_failure
    assert_output --partial "shares a host namespace"
  done
}

@test "egress require: a mapped host device refuses" {
  F_DEV='[{"PathOnHost":"/dev/net/tun"}]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "host devices"
}

@test "egress require: seccomp unconfined refuses" {
  F_SEC='["seccomp=unconfined","label=disable"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "unconfined"
}

@test "egress require: an unreadable security profile refuses" {
  caged_box
  sed -i.bak "/HostConfig.SecurityOpt/d" "$DOCKER_MOCK_DIR/inspect/$CN" && rm -f "$DOCKER_MOCK_DIR/inspect/$CN.bak"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "unconfined"
}

@test "egress require: a privileged box refuses" {
  F_PRIV=true caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "privileged"
}

@test "egress require: an unlabelled auto-created socket volume refuses" {
  F_VOL=" " caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "socket volume is not the one cleat labelled"
  assert_output --partial "This is not a policy denial."
  # egress restart never creates a volume, so naming it would loop. Only a
  # recreate makes the labelled one.
  assert_output --partial "cleat rm && cleat"
  refute_output --partial "egress restart"
}

@test "egress require: a socket volume labelled for another box refuses" {
  F_VOL="egress-sock 000000000000" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "socket volume is not the one cleat labelled"
}

@test "egress require: a read-write socket mount refuses" {
  F_SOCK="volume $VOL true" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "egress socket is not the read-only volume"
}

@test "egress require: a socket mount of another volume name refuses" {
  F_SOCK="volume cleat-gw-000000000000-sock false" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "egress socket is not the read-only volume"
}

@test "egress require: a docker socket mount refuses" {
  F_DSOCK=FOUND caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "Docker socket is mounted"
}

@test "egress require: no box mount lands on the gateway policy directory" {
  local d
  for d in '/workspace\n/run/cleat-egress\n/etc/cleat-egress' '/workspace\n/run/cleat-egress\n/etc/cleat-egress/policy.json'; do
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    F_DESTS="$d" caged_box
    run _egress_require "$CN" start
    assert_failure
    assert_output --partial "reaches the gateway's policy"
  done
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_NAMES="\n$VOL\ncleat-gw-$BH-policy" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "reaches the gateway's policy"
  # A destination that only shares the prefix is not under the directory.
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_DESTS='/workspace\n/run/cleat-egress\n/etc/cleat-egress-notes' caged_box
  run _egress_require "$CN" start
  assert_success
}

@test "egress require: a box created on another engine refuses" {
  F_ENGINE="LABEL=engine-linux" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "created on another Docker engine"
}

# ── The create-time hash (5.5, 5.6 check one) ───────────────────────────────

@test "egress require: a box that predates its policy refuses" {
  F_HASH="" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "created before its egress policy"
  assert_output --partial "cleat rm && cleat"
}

@test "egress require: a hash in another format version refuses" {
  F_HASH="LABEL=v9:0123456789abcdef" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "in another format"
}

@test "egress require: a changed create-time fact refuses" {
  F_HASH="LABEL=v1:0123456789abcdef" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "a create-time fact changed"
  refute_output --partial "CLEAT_EGRESS_ALLOW_HOOKS"
}

@test "egress require: the drift refusal is identical on a non-TTY" {
  F_HASH="" caged_box
  run _egress_require "$CN" start
  local plain="$output" plain_rc="$status"
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_HASH="" caged_box
  _is_tty() { return 0; }
  _is_interactive() { return 0; }
  run _egress_require "$CN" start
  [ "$status" -eq "$plain_rc" ]
  [ "$status" -eq 1 ]
  [ "$output" = "$plain" ]
}

# ── Row three's recreate offer (5.6) ────────────────────────────────────────
# Called directly, never under run: the offer is never made in a subshell,
# and run is one. Each call's output goes to a file.

# A box that predates its policy, on a terminal over an image of the CLI's own
# spec (it carries the relay) and the gateway image here, whose recreate lands a
# caged box that passes every later check.
offer_box() {
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_HASH="" caged_box
  mock_docker_image_cached "$_GATEWAY_IMAGE"
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$TEST_TEMP/project"
  _egress_on_terminal() { return 0; }
  _image_spec_version() { printf '%s' "$_IMAGE_SPEC_VERSION"; }
  cmd_run() {
    echo "run $1" >> "$TEST_TEMP/recreated"
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    caged_box
  }
  : > "$DOCKER_CALLS"
}

@test "egress require: a box that predates its policy offers a recreate on a terminal and recreates it caged on yes" {
  offer_box
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 0
  assert_equal "$_EG_CAGED" 1
  run cat "$TEST_TEMP/out"
  # The refusal first, the same words as off a terminal, then the offer.
  assert_output --partial "it was created before its egress policy, so it has no cage."
  assert_output --partial "under the policy now? It discards what was installed in it. [Y/n]"
  run cat "$TEST_TEMP/recreated"
  assert_output "run $TEST_TEMP/project"
  run grep -c "^docker rm -f $CN\$" "$DOCKER_CALLS"
  assert_output "1"
  # An empty answer is the default, yes.
  offer_box
  rm -f "$TEST_TEMP/recreated"
  rc=0
  _egress_require "$CN" resume <<< "" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 0
  run cat "$TEST_TEMP/recreated"
  assert_output "run $TEST_TEMP/project"
  # The end of input is not: it is a no and the box stays as it is.
  offer_box
  rm -f "$TEST_TEMP/recreated"
  : > "$DOCKER_CALLS"
  rc=0
  _egress_require "$CN" resume < /dev/null > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  run test -e "$TEST_TEMP/recreated"
  assert_failure
  run grep -c "^docker rm" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress require: declining the recreate offer exits 1 and removes nothing" {
  offer_box
  local rc=0
  _egress_require "$CN" start <<< "n" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  assert_equal "$_EG_CAGED" 0
  [ ! -f "$TEST_TEMP/recreated" ]
  run grep -c "^docker rm" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress require: the recreate offer is made from start and resume alone" {
  local verb rc
  for verb in claude shell login setup run restart; do
    offer_box
    rc=0
    _egress_require "$CN" "$verb" <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
    assert_equal "$verb:$rc" "$verb:1"
    run cat "$TEST_TEMP/out"
    refute_output --partial "[Y/n]"
    [ ! -f "$TEST_TEMP/recreated" ]
  done
}

@test "egress require: the recreate offer is never made in a subshell or off a terminal" {
  offer_box
  # The relaunch gate's shape.
  local rc=0
  ( _egress_require "$CN" start ) <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  [ ! -f "$TEST_TEMP/recreated" ]
  # Off a terminal, with an answer waiting on stdin that must not be read.
  _egress_on_terminal() { [ -t 0 ] && [ -t 1 ]; }
  rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  run cat "$TEST_TEMP/out"
  refute_output --partial "[Y/n]"
  [ ! -f "$TEST_TEMP/recreated" ]
}

@test "egress require: a declined recreate prompt is not asked again by the gate" {
  offer_box
  _CONFIG_DRIFT_DECLINED=1
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  run cat "$TEST_TEMP/out"
  refute_output --partial "[Y/n]"
  [ ! -f "$TEST_TEMP/recreated" ]
}

@test "egress require: declining the config recreate prompt is remembered for the gate" {
  container_exists() { return 0; }
  mock_docker_image_cached "$_GATEWAY_IMAGE"
  _container_config_hash() { echo "v${_CONFIG_FP_VERSION}:old"; }
  _is_tty() { return 0; }
  _CONFIG_DRIFT_DECLINED=0
  _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "n" > "$TEST_TEMP/out" 2>&1
  assert_equal "$_CONFIG_DRIFT_DECLINED" 1
  # A yes is no decline.
  _CONFIG_DRIFT_DECLINED=0
  _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "y" > "$TEST_TEMP/out" 2>&1
  assert_equal "$_CONFIG_DRIFT_DECLINED" 0
}

@test "egress require: a fork is never offered the recreate" {
  offer_box
  _box_is_fork() { return 0; }
  _fork_dir() { printf '%s\n' "$TEST_TEMP/project"; }
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  [ ! -f "$TEST_TEMP/recreated" ]
}

@test "egress require: a box with its own egress file is never told to cleat rm" {
  F_HASH="" caged_box
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nallow = own.example\n' > "$_EGRESS_BOXES_DIR/$CN"
  run _egress_require "$CN" start
  assert_failure
  run _plain "$output"
  assert_output --partial "cleat start on a terminal, then accept the recreate"
  refute_output --partial "cleat rm"
  rm -f "$_EGRESS_BOXES_DIR/$CN"
  run _egress_require "$CN" start
  run _plain "$output"
  assert_output --partial "cleat rm && cleat recreates it under the policy"
}

@test "egress require: every recreate remedy names this box and never cleat rm for one with its own file" {
  local row
  # A named box: a bare cleat rm would remove main.
  _BOX=api
  for row in hash netmode; do
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    case "$row" in
      hash) F_HASH="LABEL=v1:0000000000000000" caged_box ;;
      netmode) F_NETMODE=bridge F_NETS="bridge " caged_box ;;
    esac
    run _egress_require "$CN" shell
    assert_failure
    run _plain "$output"
    assert_output --partial "cleat rm api && cleat start api"
    refute_output --partial "cleat rm && cleat"
  done
  # A box with its own egress file: cleat rm would delete it.
  _BOX=main
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = strict\n' > "$_EGRESS_BOXES_DIR/$CN"
  for row in hash netmode hooks; do
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    case "$row" in
      hash) F_HASH="LABEL=v1:0000000000000000" caged_box ;;
      netmode) F_NETMODE=bridge F_NETS="bridge " caged_box ;;
      hooks) F_HOOKS=1 caged_box ;;
    esac
    run _egress_require "$CN" shell
    assert_failure
    run _plain "$output"
    assert_output --partial "cleat start on a terminal, then accept the recreate"
    refute_output --partial "cleat rm"
  done
}

@test "egress require: a box whose shape is wrong is offered the recreate from start on a terminal" {
  offer_box
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  F_NETMODE=bridge F_NETS="bridge " caged_box
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 0
  run cat "$TEST_TEMP/out"
  assert_output --partial "its network mode is not none."
  assert_output --partial "[Y/n]"
  run cat "$TEST_TEMP/recreated"
  assert_output "run $TEST_TEMP/project"
}

@test "egress require: the cage-on drift prompt names the policy and its decline keeps the box's own file" {
  container_exists() { return 0; }
  _container_config_hash() { echo "v${_CONFIG_FP_VERSION}:old"; }
  _is_tty() { return 0; }
  F_HASH="" caged_box
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "n"
  assert_output --partial "it has no egress cage, and your egress policy needs one"
  run _plain "$output"
  assert_output --partial "Run cleat rm && cleat when ready."
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\ndeny = example.com\n' > "$_EGRESS_BOXES_DIR/$CN"
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "n"
  run _plain "$output"
  assert_output --partial "Recreate when ready: cleat start on a terminal, then accept the recreate"
  refute_output --partial "cleat rm"
  # Off a terminal, the same remedy.
  _is_tty() { return 1; }
  run _resolve_config_drift "$CN" "$TEST_TEMP/project"
  run _plain "$output"
  assert_output --partial "Recreate to apply: cleat start on a terminal, then accept the recreate"
}

# A box made before its policy, on a terminal, over a local image older than
# the relay: what an upgrade from v1.5.4 meets when the policy is saved first.
# The image is spec 4 unless $TEST_TEMP/spec names another. A refresh changes
# nothing. The gateway image is here.
pre_relay_box() {
  mock_docker_image_cached "$_GATEWAY_IMAGE"
  container_exists() { [ "$1" = "$CN" ] && ! grep -qx "docker rm -f $CN" "$DOCKER_CALLS"; }
  _container_config_hash() { echo "v${_CONFIG_FP_VERSION}:old"; }
  _is_tty() { return 0; }
  is_running() { return 1; }
  image_exists() { return 0; }
  _image_spec_version() { if [ -f "$TEST_TEMP/spec" ]; then cat "$TEST_TEMP/spec"; else printf 4; fi; }
  _do_pull() { echo "pull $1" >> "$TEST_TEMP/acquired"; }
  _do_build() { echo build >> "$TEST_TEMP/acquired"; }
  F_HASH="" caged_box
  : > "$DOCKER_CALLS"
}
# The two prompts cmd_start and cmd_resume ask, in their order.
drift_then_image() {
  _resolve_config_drift "$CN" "$TEST_TEMP/project"
  _maybe_prompt_image_rebuild "$CN"
}
prompt_count() { _plain "$1" | grep -o '\[Y/n\]' | wc -l | tr -d ' '; }

@test "egress require: the line about an image older than the relay is folded above its question for a person at a window of 80 columns" {
  # 135 columns. Until 2026-11 a window of 80 broke it at its edge.
  pre_relay_box
  _term_size() { printf '24 80'; }
  run drift_then_image <<< $'n\ny'
  run _plain "$output"
  assert_line "  ▸ The cleat image predates the egress relay, so the recreate refreshes it"
  assert_line "    first (downloads the prebuilt v${VERSION}, or builds it locally)"
  assert_line --partial "    Refresh the image and recreate $CN now? [Y/n] "
}

@test "egress require: a declined cage-on recreate over an image older than the relay asks nothing more" {
  pre_relay_box
  run drift_then_image <<< $'n\ny'
  run _plain "$output"
  assert_output --partial "Refresh the image and recreate $CN now? [Y/n]"
  refute_output --partial "Refresh the image now?"
  run prompt_count "$output"
  assert_output "1"
  run test -e "$TEST_TEMP/acquired"
  assert_failure
  run grep -c "^docker rm -f $CN\$" "$DOCKER_CALLS"
  assert_output "0"
  # The end of input is a no as well, though the bracket says yes.
  pre_relay_box
  run drift_then_image < /dev/null
  run test -e "$TEST_TEMP/acquired"
  assert_failure
  run grep -c "^docker rm -f $CN\$" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress require: a refresh that leaves the image older than the relay keeps the box" {
  pre_relay_box
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "y"
  assert_failure
  run _plain "$output"
  assert_output --partial "the cleat image predates the relay a caged box reaches its gateway through."
  run cat "$TEST_TEMP/acquired"
  assert_output "pull $VERSION"
  run grep -c "^docker rm -f $CN\$" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress require: a cage-on recreate over an image with the relay asks the plain question" {
  pre_relay_box
  printf '%s' "$_IMAGE_SPEC_VERSION" > "$TEST_TEMP/spec"
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "y"
  assert_success
  run _plain "$output"
  assert_output --partial "Recreate $CN now? [Y/n]"
  refute_output --partial "Refresh the image"
  run test -e "$TEST_TEMP/acquired"
  assert_failure
}

@test "egress require: a launch that drops the hooks escape a box was created with names the flag" {
  ACTIVE_CAPS=(hooks)
  F_HOOKS=1 CLEAT_EGRESS_ALLOW_HOOKS=1 caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "the hooks capability runs host commands"
  # With the flag on this launch too, the box passes.
  export CLEAT_EGRESS_ALLOW_HOOKS=1
  run _egress_require "$CN" start
  assert_success
  # A box created without the escape, launched with it, names the flag.
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect" "$DOCKER_MOCK_DIR/gwadmin"/*
  unset CLEAT_EGRESS_ALLOW_HOOKS
  F_HOOKS=0 caged_box
  export CLEAT_EGRESS_ALLOW_HOOKS=1
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "created without CLEAT_EGRESS_ALLOW_HOOKS=1"
}

@test "egress require: the hooks flag in the environment does not move the hash of a box without the hooks capability" {
  local a b
  ACTIVE_CAPS=(git)
  a="$(_egress_create_digest "$CN" none CAP_NET_RAW "$(_egress_hooks_fact)")"
  b="$(CLEAT_EGRESS_ALLOW_HOOKS=1 _egress_create_digest "$CN" none CAP_NET_RAW "$(CLEAT_EGRESS_ALLOW_HOOKS=1 _egress_hooks_fact)")"
  [ "$a" = "$b" ]
  run env CLEAT_EGRESS_ALLOW_HOOKS=1 bash -c 'true'
  ACTIVE_CAPS=(hooks)
  CLEAT_EGRESS_ALLOW_HOOKS=1
  run _egress_hooks_fact
  assert_output "1"
  unset CLEAT_EGRESS_ALLOW_HOOKS
  run _egress_hooks_fact
  assert_output "0"
}

@test "egress require: a box created with the flag but without the hooks capability is not claim void" {
  ACTIVE_CAPS=()
  local cd digest
  cd="$(_egress_capdrop_canon "$_EGRESS_BOX_CAPDROP")"
  digest="$(CLEAT_EGRESS_ALLOW_HOOKS=1 _egress_create_digest "$CN" none "$cd" "$(CLEAT_EGRESS_ALLOW_HOOKS=1 _egress_hooks_fact)")"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=$digest"
  run _egress_claim_void "$CN"
  assert_output "clear"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=$(_egress_create_digest "$CN" none "$cd" 1)"
  run _egress_claim_void "$CN"
  assert_output "void"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$CN" "$T_HASH" "LABEL=v1:ffffffffffffffff"
  run _egress_claim_void "$CN"
  assert_output "unknown"
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  run _egress_claim_void "$CN"
  assert_output "clear"
}

@test "egress require: the sha256 helper prefers sha256sum, then shasum, then md5" {
  # A Mac without coreutils has shasum. One that installs coreutils later gets
  # sha256sum, which prints the same hex, so no caged box's hash moves.
  mkdir -p "$TEST_TEMP/shabin"
  printf '#!/usr/bin/env bash\necho "gnu-hex  -"\n' > "$TEST_TEMP/shabin/sha256sum"
  printf '#!/usr/bin/env bash\n[ "$1 $2" = "-a 256" ] || exit 2\necho "bsd-hex  -"\n' > "$TEST_TEMP/shabin/shasum"
  chmod +x "$TEST_TEMP/shabin/sha256sum" "$TEST_TEMP/shabin/shasum"
  PATH="$TEST_TEMP/shabin:$PATH"
  run _sha256 <<< "x"
  assert_output "gnu-hex  -"
  command() { if [ "$1 $2" = "-v sha256sum" ]; then return 1; fi; builtin command "$@"; }
  run _sha256 <<< "x"
  assert_output "bsd-hex  -"
  command() { case "$1 $2" in "-v sha256sum"|"-v shasum") return 1 ;; esac; builtin command "$@"; }
  run _sha256 <<< "x"
  assert_output "$(printf 'x\n' | _md5)"
  unset -f command
}

@test "egress require: cap-drop spelling does not change the hash" {
  local want s
  want="$(_egress_create_digest "$CN" none "$(_egress_capdrop_canon NET_RAW)" 0)"
  for s in net_raw CAP_NET_RAW cap_net_raw NeT_rAw; do
    [ "$(_egress_create_digest "$CN" none "$(_egress_capdrop_canon "$s")" 0)" = "$want" ]
  done
  run _egress_capdrop_canon all net_raw NET_RAW
  assert_output "ALL,CAP_NET_RAW"
}

@test "egress require: bumping the catalogue rev alone does not change the hash" {
  local a
  a="$(_egress_create_digest "$CN" none CAP_NET_RAW 0)"
  _EGRESS_CATALOGUE_REV=99
  [ "$(_egress_create_digest "$CN" none CAP_NET_RAW 0)" = "$a" ]
}

@test "egress fingerprint: the gateway digest is not in the create-time hash and the gateway spec version is" {
  local a
  a="$(_egress_create_digest "$CN" none CAP_NET_RAW 0)"
  # A rebuild for a base advisory moves the digest and must recreate no box.
  _GATEWAY_IMAGE="ghcr.io/cleatdev/cleat-gw@sha256:$(printf '%064d' 7)"
  [ "$(_egress_create_digest "$CN" none CAP_NET_RAW 0)" = "$a" ]
  _GATEWAY_SPEC_VERSION=$(( _GATEWAY_SPEC_VERSION + 1 ))
  [ "$(_egress_create_digest "$CN" none CAP_NET_RAW 0)" != "$a" ]
}

@test "egress require: the create-time facts are one fixed list and the hash is v1 hex" {
  # Whether the spec version moves the hash is the fingerprint test above.
  _GATEWAY_SPEC_VERSION=2
  run _egress_create_facts "$CN" none CAP_NET_RAW 0
  assert_output "egress:netmode=none
egress:capdrop=CAP_NET_RAW
egress:volume=$VOL
egress:gateway=2
egress:hooks=0"
  run _egress_create_digest "$CN" none CAP_NET_RAW 0
  assert_output --regexp '^v1:[0-9a-f]{16}$'
}

@test "egress require: a changed allowlist neither refuses nor asks for a recreate" {
  caged_box
  run _egress_require "$CN" start
  assert_success
  local before after
  before="$(current_digest)"
  printf '[egress]\nmode = strict\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  after="$(current_digest)"
  [ "$before" != "$after" ]
  printf 'ok policy-digest %s\nok policy-digest %s\n' "$before" "$after" > "$DOCKER_MOCK_DIR/gwadmin/policy-digest"
  rm -f "$DOCKER_MOCK_DIR/gwadmin/policy-digest.seq"
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run count_calls "gw-admin reload"
  assert_output "1"
}

# ── The live policy (5.6 check two, assertion 13) ───────────────────────────

@test "egress require: a live-digest mismatch reloads and proceeds" {
  local want
  want="$(current_digest)"
  F_DIGEST_SEQ="v1:0000000000000000 $want" caged_box
  run _egress_require "$CN" start
  assert_success
  run count_calls "gw-admin reload"
  assert_output "1"
  run count_calls "docker cp"
  assert_output "0"
  run count_calls "docker kill"
  assert_output "0"
  run grep -F "\"digest\": \"$want\"" "$(_egress_policy_dir "$CN")/policy.json"
  assert_success
}

@test "egress require: a live digest that survives one reload refuses" {
  F_DIGEST_SEQ="v1:0000000000000000" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "enforcing a different policy"
  assert_output --partial "This is not a policy denial."
  run count_calls "gw-admin reload"
  assert_output "1"
}

@test "egress require: a gateway enforcing a stale policy names reload and never names rm" {
  F_DIGEST_SEQ="v1:0000000000000000" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "cleat egress reload"
  refute_output --partial "cleat rm"
}

@test "egress require: a gateway enforcing open does not match a strict resolution over the same hosts" {
  _egress_resolve "$CN"
  local open_digest
  open_digest="$(_egress_policy_digest open "$_EG_HOSTS")"
  [ "$open_digest" != "$(_egress_policy_digest strict "$_EG_HOSTS")" ]
  F_DIGEST_SEQ="$open_digest" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "enforcing a different policy"
}

@test "egress require: a reload the gateway refuses leaves the launch refused" {
  caged_box
  echo "v1:0000000000000000" | sed 's/^/ok policy-digest /' > "$DOCKER_MOCK_DIR/gwadmin/policy-digest"
  echo "err reload parse" > "$DOCKER_MOCK_DIR/gwadmin/reload"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "enforcing a different policy"
}

@test "egress require: the in-loop gate re-resolves and never restores an earlier policy" {
  printf '[egress]\nmode = strict\nallow = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  local p1 p2
  p1="$(current_digest)"
  caged_box
  run _egress_require "$CN" start
  assert_success
  printf '[egress]\nmode = strict\nallow = docs.rs\ndeny = docs.rs\n' > "$CLEAT_GLOBAL_CONFIG"
  p2="$(current_digest)"
  [ "$p1" != "$p2" ]
  # The gateway already enforces P2: no reload.
  echo "ok policy-digest $p2" > "$DOCKER_MOCK_DIR/gwadmin/policy-digest"
  rm -f "$DOCKER_MOCK_DIR/gwadmin/policy-digest.seq"
  local reloads
  reloads="$(count_calls "gw-admin reload")"
  run _egress_require "$CN" claude
  assert_success
  run count_calls "gw-admin reload"
  assert_output "$reloads"
  # The gateway still enforces P1: exactly one reload, rendered from P2.
  printf 'ok policy-digest %s\nok policy-digest %s\n' "$p1" "$p2" > "$DOCKER_MOCK_DIR/gwadmin/policy-digest"
  rm -f "$DOCKER_MOCK_DIR/gwadmin/policy-digest.seq"
  run _egress_require "$CN" claude
  assert_success
  run count_calls "gw-admin reload"
  assert_output "$((reloads + 1))"
  run grep -F "\"digest\": \"$p2\"" "$(_egress_policy_dir "$CN")/policy.json"
  assert_success
  run grep -F "docs.rs" "$(_egress_policy_dir "$CN")/policy.json"
  assert_failure
}

# ── The gateway (assertion 15) ──────────────────────────────────────────────

@test "egress require: the gateway label is matched by box hash, not container name" {
  F_GW="true|gateway|$CN" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "gateway is missing, stopped or not this box's"
  assert_output --partial "cleat egress restart"
  run count_calls "docker inspect --format $T_GW $GW"
  assert_output "1"
}

@test "egress require: a missing gateway refuses and names restart" {
  caged_box
  rm -f "$DOCKER_MOCK_DIR/inspect/$GW"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "cleat egress restart"
  assert_output --partial "This is not a policy denial."
}

@test "egress require: a stopped gateway refuses" {
  F_GW="false|gateway|$BH" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "missing, stopped"
}

@test "egress require: a gateway still starting inside the create window is waited for" {
  F_HEALTH_SEQ="starting starting healthy" caged_box
  mkdir -p "$CLEAT_RUN_DIR/$CN/egress"
  : > "$CLEAT_RUN_DIR/$CN/egress/creating"
  run _egress_require "$CN" run
  assert_success
  run count_calls "$T_HEALTH"
  assert_output "3"
}

@test "egress require: a gateway still starting outside the create window refuses" {
  F_HEALTH_SEQ="starting healthy" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "gateway is not healthy"
  run count_calls "$T_HEALTH"
  assert_output "1"
}

@test "egress require: a stale create marker is outside the window" {
  F_HEALTH_SEQ="starting healthy" caged_box
  mkdir -p "$CLEAT_RUN_DIR/$CN/egress"
  : > "$CLEAT_RUN_DIR/$CN/egress/creating"
  _path_mtime() { echo $(( $(date +%s) - _EGRESS_CREATE_GRACE_SECS - 1 )); }
  run _egress_require "$CN" run
  assert_failure
  run count_calls "$T_HEALTH"
  assert_output "1"
}

@test "egress require: an unhealthy gateway breaks the wait early" {
  F_HEALTH_SEQ="starting unhealthy" caged_box
  mkdir -p "$CLEAT_RUN_DIR/$CN/egress"
  : > "$CLEAT_RUN_DIR/$CN/egress/creating"
  run _egress_require "$CN" run
  assert_failure
  assert_output --partial "gateway is not healthy"
  run count_calls "$T_HEALTH"
  assert_output "2"
}

@test "egress require: the health wait is bounded" {
  _EGRESS_HEALTH_WAIT_SECS=1
  F_HEALTH_SEQ="starting" caged_box
  mkdir -p "$CLEAT_RUN_DIR/$CN/egress"
  : > "$CLEAT_RUN_DIR/$CN/egress/creating"
  run _egress_require "$CN" run
  assert_failure
  run count_calls "$T_HEALTH"
  assert_output "6"
}

@test "egress require: a gateway that does not hold its socket path refuses" {
  F_PATHOK="ok path_ok false" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "does not hold the socket"
}

@test "egress require: a failing selftest refuses" {
  F_SELFTEST="err selftest not-ready" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "did not answer the box's own connection"
}

@test "egress require: the selftest runs as the box's own uid and gid" {
  caged_box
  run _egress_require "$CN" start
  assert_success
  run count_calls "docker exec -u 501:20 $GW /usr/local/bin/gw-admin selftest"
  assert_output "1"
}

@test "egress require: a box with no HOST_UID refuses the selftest" {
  F_ENV="HOME=/home/coder" caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "did not answer the box's own connection"
  run count_calls "gw-admin selftest"
  assert_output "0"
}

@test "egress require: admin verbs go to the gateway and never to the box" {
  caged_box
  run _egress_require "$CN" start
  assert_success
  run grep -F "docker exec $CN" "$DOCKER_CALLS"
  assert_failure
  run count_calls "docker exec $GW /usr/local/bin/gw-admin path_ok"
  assert_output "1"
}

# ── The capability interlocks (assertion 16) ────────────────────────────────

@test "egress require: an active policy refuses a box with the ssh capability" {
  ACTIVE_CAPS=(ssh)
  caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "the ssh capability"
  assert_output --partial "cleat egress off"
}

@test "egress require: no policy leaves the ssh capability alone" {
  ACTIVE_CAPS=(ssh docker hooks)
  rm -f "$CLEAT_GLOBAL_CONFIG"
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run _egress_ssh_conflict off
  assert_failure
  run _egress_ssh_conflict ""
  assert_failure
  run _egress_ssh_conflict strict
  assert_success
  run _egress_ssh_conflict open
  assert_success
}

@test "egress require: egress off leaves the ssh capability alone" {
  ACTIVE_CAPS=(ssh)
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  run _egress_require "$CN" start
  assert_success
  assert_output ""
}

@test "egress require: an active policy refuses a box with the docker capability" {
  ACTIVE_CAPS=(docker)
  caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "the docker capability"
  run _egress_docker_conflict off
  assert_failure
}

@test "egress require: an active policy refuses the hooks capability unless the escape is set" {
  ACTIVE_CAPS=(hooks)
  caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "the hooks capability"
  run _egress_hooks_conflict off
  assert_failure
  CLEAT_EGRESS_ALLOW_HOOKS=1
  run _egress_hooks_conflict strict
  assert_failure
  CLEAT_EGRESS_ALLOW_HOOKS=0
  run _egress_hooks_conflict strict
  assert_success
}

@test "egress require: open mode meets the interlocks as strict does" {
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  ACTIVE_CAPS=(ssh)
  caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "the ssh capability"
}

@test "egress require: gh and even-more-dangerous do not interlock" {
  ACTIVE_CAPS=(gh even-more-dangerous git)
  caged_box
  run _egress_require "$CN" start
  assert_success
}

# A caged box on a terminal under a strict policy, its fingerprint taken
# before the capabilities named were added. The launch verbs resolve the caps
# from the global config themselves. RUNNING= makes the box a stopped one.
drifted_caged_box() {
  mkdir -p "$TEST_TEMP/project"
  CN="$(container_name_for "$TEST_TEMP/project")"
  egress_box_names
  printf '[caps]\n%s\n\n[egress]\nmode = strict\n' "$1" > "$CLEAT_GLOBAL_CONFIG"
  mock_docker_images "cleat"
  mock_docker_ps "${RUNNING-$CN}"
  mock_docker_ps_a "$CN"
  mock_docker_image_cached "$_GATEWAY_IMAGE"
  _image_spec_version() { printf '%s' "$_IMAGE_SPEC_VERSION"; }
  check_for_update() { true; }
  caged_box
  _container_config_hash() { printf 'v%s:before-the-capability' "$_CONFIG_FP_VERSION"; }
  _is_tty() { return 0; }
  exec_claude() { true; }
  : > "$DOCKER_CALLS"
}

@test "egress require: a refused capability on a terminal refuses before the recreate prompt and removes nothing" {
  # Adding the capability drifts the fingerprint. The drift prompt defaults
  # to yes. Answered with Enter, it removed the caged box and only then did
  # the create behind it refuse. A no met the same refusal at the gate.
  local v
  for v in "cmd_start docker" "cmd_resume ssh" "cmd_claude hooks"; do
    drifted_caged_box "${v#* }"
    run "${v% *}" "$TEST_TEMP/project" <<< ""
    assert_failure
    assert_output --partial "the ${v#* } capability"
    refute_output --partial "Recreate"
    run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
    assert_failure
  done
  # A stopped box is neither removed nor started.
  RUNNING="" drifted_caged_box ssh
  run cmd_start "$TEST_TEMP/project" <<< ""
  assert_failure
  assert_output --partial "the ssh capability"
  run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: the hooks escape still reaches the recreate prompt" {
  # The check before the prompt refuses only what the create would refuse.
  drifted_caged_box hooks
  ACTIVE_CAPS=(hooks)
  CLEAT_EGRESS_ALLOW_HOOKS=1
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< "n"
  assert_success
  assert_output --partial "Recreate"
  refute_output --partial "Egress refused"
}

@test "egress require: an unvalidated engine on a terminal refuses before the recreate that would cage a box" {
  # A box made before the policy meets the drift prompt that cages it. On an
  # engine that cannot enforce, a yes removed it and the create then refused.
  drifted_caged_box git
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  _egress_engine_kind() { printf 'vm-backend'; }
  run cmd_start "$TEST_TEMP/project" <<< ""
  assert_failure
  assert_output --partial "Egress control is not available on this Docker engine"
  refute_output --partial "Recreate"
  run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: the check before a recreate prompt reads the workspace the create mounts" {
  # A fork mounts its own copy, so a policy under the project is no
  # collision for it. The create checks the copy and so does this check.
  drifted_caged_box git
  _RESOLVED_PROJECT="$HOME"
  run _egress_refuse_before_recreate "$CN"
  assert_failure
  assert_output --partial "inside a folder a box can write"
  _FORK_REQUESTED=true
  run _egress_refuse_before_recreate "$CN"
  assert_success
}

@test "egress require: the image and reaper recreate prompts refuse first under a refused capability" {
  drifted_caged_box docker
  ACTIVE_CAPS=(docker)
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  _image_spec_version() { printf 1; }
  run _maybe_prompt_image_rebuild "$CN" <<< ""
  assert_failure
  assert_output --partial "the docker capability"
  refute_output --partial "Refresh the image now?"
  mock_docker_inspect_field "$CN" '{{json .HostConfig}}' '{"Init":false}'
  run _maybe_prompt_init_recreate "$CN" <<< ""
  assert_failure
  assert_output --partial "the docker capability"
  refute_output --partial "Recreate it now?"
  run grep -E "^docker (stop|rm|pull|build)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: off a terminal a host-paths recreate meets a refused capability before its teardown" {
  # Off a terminal the drift is only advised. A stopped box whose bind
  # sources moved then went to its teardown. The create behind it refused
  # the capability with the box already gone.
  RUNNING="" drifted_caged_box ssh
  _container_bind_sources_present() { return 1; }
  _is_tty() { return 1; }
  run cmd_start "$TEST_TEMP/project" < /dev/null
  assert_failure
  assert_output --partial "the ssh capability"
  refute_output --partial "host paths changed"
  run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: a declined Claude Code upgrade recreate keeps the box and refuses nothing" {
  # Only a yes removes the box, so only a yes asks the check. A no ends the
  # upgrade as before, even under a capability the create would refuse.
  drifted_caged_box docker
  ACTIVE_CAPS=()
  _upgrade_claude_image() { return 0; }
  cd "$TEST_TEMP/project"
  run cmd_upgrade_claude latest <<< "n"
  assert_success
  assert_output --partial "to use the new Claude Code"
  refute_output --partial "Egress refused"
}

@test "egress require: the check before a recreate resolves the caps it is handed only under a live policy" {
  # cleat run and the upgrade recreate hand it their project because their
  # caps are not resolved yet. An off machine must resolve nothing new.
  resolve_caps() { echo "caps resolved for $1"; }
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_refuse_before_recreate "$CN" "$TEST_TEMP/project"
  assert_success
  assert_output ""
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_refuse_before_recreate "$CN" "$TEST_TEMP/project"
  assert_output --partial "caps resolved for $TEST_TEMP/project"
}

# A stopped caged box under a strict policy over a local image older than the
# relay (spec 4), the gateway image here. A refresh changes nothing.
old_image_box() {
  rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
  RUNNING="" drifted_caged_box git
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  _image_spec_version() { printf 4; }
  _do_pull() { echo "pull $1" >> "$TEST_TEMP/acquired"; }
  _do_build() { echo build >> "$TEST_TEMP/acquired"; }
}

@test "egress require: a teardown that refreshes no image refuses an image older than the relay first" {
  # Nothing behind these offers the image refresh. Each removed the box, then
  # the caged create refused the image with the box already gone.
  local v
  # Host paths moved, off a terminal, where no image prompt is asked.
  for v in cmd_start cmd_resume; do
    old_image_box
    _container_bind_sources_present() { return 1; }
    _is_tty() { return 1; }
    run "$v" "$TEST_TEMP/project" < /dev/null
    assert_failure
    assert_output --partial "the cleat image predates the relay"
    refute_output --partial "host paths changed"
    run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
    assert_failure
  done
  # cleat run on the stopped box: its image prompt comes after the removal.
  old_image_box
  run cmd_run "$TEST_TEMP/project" <<< "n"
  assert_failure
  assert_output --partial "the cleat image predates the relay"
  refute_output --partial "Refresh the image now?"
  run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
  assert_failure
  # The Claude Code upgrade recreate, answered yes.
  old_image_box
  _upgrade_claude_image() { return 0; }
  cd "$TEST_TEMP/project"
  run cmd_upgrade_claude latest <<< "y"
  assert_failure
  assert_output --partial "the cleat image predates the relay"
  refute_output --partial "Removed"
  run grep -E "^docker (stop|rm|run|start)" "$DOCKER_CALLS"
  assert_failure
  # The reaper prompt refuses before it asks.
  old_image_box
  mock_docker_inspect_field "$CN" '{{json .HostConfig}}' '{"Init":false}'
  run _maybe_prompt_init_recreate "$CN" <<< ""
  assert_failure
  assert_output --partial "the cleat image predates the relay"
  refute_output --partial "Recreate it now?"
  run grep -E "^docker (stop|rm)" "$DOCKER_CALLS"
  assert_failure
  run test -e "$TEST_TEMP/acquired"
  assert_failure
}

@test "egress require: the image refresh prompt still offers its refresh over an image older than the relay" {
  # The refresh is what fixes the image, so the prompt that makes it never
  # refuses the image it would replace.
  old_image_box
  run _maybe_prompt_image_rebuild "$CN" <<< "n"
  assert_success
  assert_output --partial "Refresh the image now?"
  refute_output --partial "predates the relay"
}

@test "egress require: a recreate that cannot pull the gateway image refuses before its teardown" {
  # The caged create pulls the gateway image the first time. A pull that
  # failed refused only once the box was gone.
  RUNNING="" drifted_caged_box git
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  rm -f "$DOCKER_MOCK_DIR/cached_images"
  # The drift question, answered with Enter.
  run _resolve_config_drift "$CN" "$TEST_TEMP/project" <<< ""
  assert_failure
  assert_output --partial "the egress gateway image could not be pulled"
  refute_output --partial "Removed"
  run grep -E "^docker (stop|rm)" "$DOCKER_CALLS"
  assert_failure
  # The image refresh prompt, answered yes: the refresh lands, the box stays.
  : > "$DOCKER_CALLS"
  _image_spec_version() { printf 4; }
  _do_pull() { echo "pull $1" >> "$TEST_TEMP/acquired"; }
  run _maybe_prompt_image_rebuild "$CN" <<< "y"
  assert_failure
  assert_output --partial "the egress gateway image could not be pulled"
  run grep -E "^docker (stop|rm)" "$DOCKER_CALLS"
  assert_failure
  # Host paths moved, off a terminal.
  _image_spec_version() { printf '%s' "$_IMAGE_SPEC_VERSION"; }
  _container_bind_sources_present() { return 1; }
  _is_tty() { return 1; }
  : > "$DOCKER_CALLS"
  run cmd_start "$TEST_TEMP/project" < /dev/null
  assert_failure
  assert_output --partial "the egress gateway image could not be pulled"
  refute_output --partial "host paths changed"
  run grep -E "^docker (stop|rm|run)" "$DOCKER_CALLS"
  assert_failure
  # The gate's own recreate offer, answered yes.
  offer_box
  rm -f "$DOCKER_MOCK_DIR/cached_images"
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 1
  run cat "$TEST_TEMP/out"
  assert_output --partial "the egress gateway image could not be pulled"
  run test -e "$TEST_TEMP/recreated"
  assert_failure
  run grep -E "^docker (stop|rm)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: a box created under a policy that no longer resolves refuses before a recreate" {
  # The gate refuses such a box. A recreate brought it back with a normal
  # network and no label, which the gate then passed.
  RUNNING="" drifted_caged_box git
  _RESOLVED_PROJECT="$TEST_TEMP/project"
  mkdir -p "$(_egress_policy_dir "$CN")"
  : > "$CLEAT_GLOBAL_CONFIG"
  run _egress_refuse_before_recreate "$CN"
  assert_failure
  assert_output --partial "it was created under an egress policy that no longer resolves."
  # Host paths moved, off a terminal.
  _container_bind_sources_present() { return 1; }
  _is_tty() { return 1; }
  : > "$DOCKER_CALLS"
  run cmd_start "$TEST_TEMP/project" < /dev/null
  assert_failure
  assert_output --partial "no longer resolves"
  refute_output --partial "host paths changed"
  run grep -E "^docker (stop|rm|run)" "$DOCKER_CALLS"
  assert_failure
  # The image refresh prompt refuses before it asks.
  _is_tty() { return 0; }
  _image_spec_version() { printf 4; }
  run _maybe_prompt_image_rebuild "$CN" <<< "y"
  assert_failure
  assert_output --partial "no longer resolves"
  refute_output --partial "Refresh the image now?"
  # A box without the label has nothing to refuse.
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$CN" "$T_HASH" ""
  run _egress_refuse_before_recreate "$CN"
  assert_success
  assert_output ""
}

@test "egress require: the offer to start a failed box fresh refuses first what its create would refuse" {
  # The box has the mounts of a Linux host. On a Mac it would be an old one,
  # which is refused before it is started.
  pin_box_linux
  RUNNING="" drifted_caged_box git
  mkdir -p "$(_egress_policy_dir "$CN")"
  : > "$CLEAT_GLOBAL_CONFIG"
  _container_bind_sources_present() { return 0; }
  _settings_overlay_intact() { return 0; }
  _history_bind_in_session_dir() { return 1; }
  docker() { if [ "$1" = start ]; then return 1; fi; command docker "$@"; }
  run cmd_start "$TEST_TEMP/project" <<< "y"
  assert_failure
  assert_output --partial "Container failed to start"
  assert_output --partial "no longer resolves"
  refute_output --partial "start fresh"
  run grep -E "^docker (rm|run)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: the fork heal refuses before its teardown what the create would refuse" {
  # --fork with the copy gone drops the box so the create rebuilds both. The
  # create then refused the docker capability with the box already gone.
  RUNNING="" drifted_caged_box docker
  _fork_mark "$CN"
  _FORK_REQUESTED=true
  _is_tty() { return 1; }
  run cmd_start "$TEST_TEMP/project" < /dev/null
  assert_failure
  assert_output --partial "the docker capability"
  refute_output --partial "Fork workspace is missing"
  run grep -E "^docker (stop|rm|run)" "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: the recreate offer over a missing image goes on to the create" {
  # No image predates anything. cmd_run acquires this release's image.
  offer_box
  image_exists() { return 1; }
  _image_spec_version() { printf ''; }
  local rc=0
  _egress_require "$CN" start <<< "y" > "$TEST_TEMP/out" 2>&1 || rc=$?
  assert_equal "$rc" 0
  run cat "$TEST_TEMP/out"
  refute_output --partial "predates the relay"
  run cat "$TEST_TEMP/recreated"
  assert_output "run $TEST_TEMP/project"
}

@test "egress require: the kit rebuild refuses before its question what the next create would refuse" {
  # A yes removed the box and promised the next cleat would rebuild it. That
  # create refused the docker capability, so the box was simply gone.
  drifted_caged_box docker
  CN="$(container_name_for "$TEST_TEMP/project" feat)"
  container_exists() { [ "$1" = "$CN" ]; }
  _container_has_kit_mounts() { return 1; }
  cd "$TEST_TEMP/project"
  run _kit_prekit_offer plan-big feat "$CN" <<< "y"
  assert_failure
  assert_output --partial "the docker capability"
  refute_output --partial "Rebuild now?"
  run _plain "$output"
  assert_output --partial "Egress refused box feat:"
  run grep -E "^docker (stop|rm)" "$DOCKER_CALLS"
  assert_failure
  run _box_kit_read "$CN"
  assert_output ""
}

# ── The engine and the digest tool ──────────────────────────────────────────

@test "egress require: an unvalidated engine refuses before reading the box" {
  _egress_engine_kind() { printf 'desktop-windows'; }
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "not validated on this Docker engine yet"
  assert_output --partial "https://github.com/cleatdev/cleat/blob/main/docs/egress-validation.md"
  run count_calls "$T_NETMODE"
  assert_output "0"
}

@test "egress require: a refused engine refuses and names cleat egress off" {
  _egress_engine_kind() { printf 'vm-backend'; }
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "not available on this Docker engine"
  assert_output --partial "cleat egress off"
  refute_output --partial "cleat egress open"
}

@test "egress require: open mode on a refused engine refuses" {
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_engine_kind() { printf 'rootless'; }
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "not available on this Docker engine"
}

@test "egress require: a host whose md5 is the cksum fallback refuses a policy" {
  _egress_md5_ok() { return 1; }
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "no md5sum or md5"
}

@test "egress require: a config directory inside the box's workspace refuses" {
  caged_box
  _RESOLVED_PROJECT="$(dirname "$CLEAT_CONFIG_DIR")"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "inside a folder a box can write"
  _RESOLVED_PROJECT="$TEST_TEMP/elsewhere"
  mkdir -p "$_RESOLVED_PROJECT"
  run _egress_require "$CN" start
  assert_success
}

@test "egress require: a global config linked into the workspace refuses at the gate" {
  mkdir -p "$TEST_TEMP/dotfiles/cleat"
  printf '[egress]\nmode = strict\n' > "$TEST_TEMP/dotfiles/cleat/config"
  rm -f "$CLEAT_GLOBAL_CONFIG"
  ln -s "$TEST_TEMP/dotfiles/cleat/config" "$CLEAT_GLOBAL_CONFIG"
  caged_box
  _RESOLVED_PROJECT="$TEST_TEMP/dotfiles"
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "An egress policy file lives inside a folder a box can write"
}

@test "egress require: a box that still has the ssh mounts refuses whatever the launch caps" {
  ACTIVE_CAPS=()
  local d
  for d in '/workspace\n/run/cleat-egress\n/home/coder/.ssh' '/workspace\n/run/cleat-egress\n/tmp/ssh-agent.sock'; do
    rm -rf "$DOCKER_MOCK_DIR/inspect" "$DOCKER_MOCK_DIR/volume_inspect"
    F_DESTS="$d" caged_box
    run _egress_require "$CN" shell
    assert_failure
    assert_output --partial "ssh keys or agent mounted"
  done
}

@test "egress require: a docker socket at /run refuses like one at /var/run" {
  F_DESTS='/workspace\n/run/cleat-egress\n/run/docker.sock' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "Docker socket is mounted"
}

@test "egress require: a colon separated unconfined profile refuses" {
  F_SEC='["seccomp:unconfined","label=disable"]' caged_box
  run _egress_require "$CN" start
  assert_failure
  assert_output --partial "unconfined"
}

# ── The rendered policy (8.2) ───────────────────────────────────────────────

@test "egress require: the rendered policy is the gateway's document, byte for byte" {
  run _egress_policy_json strict $'claude.ai\napi.anthropic.com\nclaude.ai\n'
  assert_success
  local d
  d="$(_egress_policy_digest strict $'api.anthropic.com\nclaude.ai')"
  assert_output "{
  \"v\": 1,
  \"digest\": \"$d\",
  \"mode\": \"strict\",
  \"port\": 443,
  \"hosts\": [
    \"api.anthropic.com\",
    \"claude.ai\"
  ],
  \"max_tunnels\": 256,
  \"handshake_timeout_s\": 20,
  \"denials_log_max_bytes\": 1048576,
  \"selftest_host\": \"cleat-gateway.invalid\"
}"
}

@test "egress require: the rendered policy is a 0644 file in a 0755 directory" {
  _egress_render_policy "$CN" strict $'claude.ai\napi.anthropic.com'
  local dir mode
  dir="$(_egress_policy_dir "$CN")"
  [ -f "$dir/policy.json" ]
  mode="$(stat -c %a "$dir" 2>/dev/null || stat -f %Lp "$dir")"
  [ "$mode" = 755 ]
  mode="$(stat -c %a "$dir/policy.json" 2>/dev/null || stat -f %Lp "$dir/policy.json")"
  [ "$mode" = 644 ]
  run ls -A "$dir"
  assert_output "policy.json"
  [[ "$dir" == "$CLEAT_CONFIG_DIR/egress-rendered/$BH" ]]
}

@test "egress require: the renderer refuses a directory, a link and a host it would have to escape" {
  local dir
  dir="$(_egress_policy_dir "$CN")"
  mkdir -p "$dir/policy.json"
  run _egress_render_policy "$CN" strict claude.ai
  assert_failure
  rm -rf "$dir"
  mkdir -p "$TEST_TEMP/elsewhere" "$(dirname "$dir")"
  ln -s "$TEST_TEMP/elsewhere" "$dir"
  run _egress_render_policy "$CN" strict claude.ai
  assert_failure
  [ ! -e "$TEST_TEMP/elsewhere/policy.json" ]
  rm -f "$dir"
  run _egress_render_policy "$CN" strict 'claude.ai"'
  assert_failure
  run _egress_render_policy "$CN" off claude.ai
  assert_failure
}

@test "egress require: the precreate check refuses what the gate refuses, reading no box" {
  # A caged create runs these before anything exists, so none may read the box.
  mkdir -p "$TEST_TEMP/ws"
  run _egress_precreate_check "$CN" "$TEST_TEMP/ws" strict
  assert_success
  _egress_engine_kind() { printf 'engine-linux'; }
  _egress_precreate_check "$CN" "$TEST_TEMP/ws" strict || true
  [ "$_EG_REFUSED" = engine ]
  _egress_engine_kind() { printf 'desktop-macos'; }
  _egress_md5_ok() { return 1; }
  _egress_precreate_check "$CN" "$TEST_TEMP/ws" strict || true
  [ "$_EG_REFUSED" = engine ]
  _egress_md5_ok() { return 0; }
  ACTIVE_CAPS=(docker)
  _egress_precreate_check "$CN" "$TEST_TEMP/ws" strict || true
  [ "$_EG_REFUSED" = interlock ]
  ACTIVE_CAPS=()
  _EG_REFUSED=""
  _egress_precreate_check "$CN" "$CLEAT_CONFIG_DIR" strict || true
  [ "$_EG_REFUSED" = policy ]
  run grep -c "^docker inspect" "$DOCKER_CALLS"
  assert_output "0"
}

@test "egress require: a cold cleat run passes the gate without a hand-placed marker" {
  mock_egress_caged_launch
  mkdir -p "$TEST_TEMP/project"
  CN="$(container_name_for "$TEST_TEMP/project")"
  egress_box_names
  mock_docker_images "cleat"
  F_HEALTH_SEQ="starting starting healthy" caged_box
  run cmd_run "$TEST_TEMP/project"
  assert_success
  # The gate read starting and waited, rather than refusing on it.
  run count_calls "docker inspect -f $T_HEALTH $GW"
  [ "$output" -ge 3 ]
}

@test "egress require: a stale shim warns, names restart --shim and never refuses" {
  caged_box
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  run _egress_require "$CN" shell
  assert_success
  assert_output --partial "Shim not listening"
  assert_output --partial "cleat egress restart --shim"
  assert_output --partial "If requests fail, they fail before they reach the policy."
  assert_output --partial "This is not a policy denial."
  refute_output --partial "Requests fail"
  # A box that was already running is named at once, never waited on.
  run count_calls "gw-admin last_shim_seen"
  assert_output "1"
}

@test "egress require: a shim never seen is waited for" {
  caged_box
  mock_gw_admin last_shim_seen "ok last_shim_seen -1" "ok last_shim_seen -1" "ok last_shim_seen 4"
  run _egress_require "$CN" start
  assert_success
  assert_output ""
  run count_calls "gw-admin last_shim_seen"
  assert_output "3"
  # A relay that never comes back is named once the wait is over.
  _EGRESS_HEALTH_WAIT_SECS=1
  mock_gw_admin last_shim_seen "ok last_shim_seen -1"
  : > "$DOCKER_CALLS"
  run _egress_require "$CN" start
  assert_success
  assert_output --partial "Shim not listening"
}

@test "egress status: a stale last shim seen renders shim not listening" {
  caged_box
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  run _egress_status_shim_row "$GW"
  run bash -c 'printf "%s" "$1" | sed $'"'"'s/\x1b\[[0-9;]*m//g'"'"'' _ "$output"
  assert_output --partial "! Shim not listening    last seen 5m00s ago, no heartbeat since"
  assert_output --partial "If requests fail, they fail before they reach policy."
  assert_output --partial "Not a policy denial."
  refute_output --partial "Requests fail"
  assert_output --partial "cleat egress restart --shim"
}

@test "egress status: a silent relay names restart --shim and under it restart for when that one refuses" {
  caged_box
  mock_gw_admin last_shim_seen "ok last_shim_seen 300"
  : > "$DOCKER_CALLS"
  run _egress_status_shim_row "$GW"
  local esc
  esc="$(printf '\033')"
  # The command bold, the words after it dim, at the column of the fix above.
  assert_line "          ${esc}[1mcleat egress restart${esc}[0m          ${esc}[2mif that one refuses${esc}[0m"
  run _plain "$output"
  assert_line --index 4 "    Fix:  cleat egress restart --shim"
  assert_line --index 5 "          cleat egress restart          if that one refuses"
  # The line costs no docker call of its own: the row asks the gateway once.
  run grep -c . "$DOCKER_CALLS"
  assert_output "1"
}

@test "egress status: the shim row never claims proof" {
  caged_box
  local a
  for a in "ok last_shim_seen 3" "ok last_shim_seen 300" "ok last_shim_seen -1" ""; do
    mock_gw_admin last_shim_seen "$a"
    run _egress_status_shim_row "$GW"
    assert_output --partial "health only, not proof"
  done
}

# ── Placement (5.7): before every exec, on every fatal verb ─────────────────

# A box that predates a strict policy: the gate refuses at its first read.
placement_box() {
  mkdir -p "$TEST_TEMP/project"
  CN="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_images "cleat"
  mock_docker_ps "$CN"
  mock_docker_ps_a "$CN"
  # A create under the policy is caged: it needs the gateway image and a box
  # image that carries the relay before it makes anything.
  mock_docker_image_cached "$_GATEWAY_IMAGE"
  _image_spec_version() { printf '%s' "$_IMAGE_SPEC_VERSION"; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
}

no_exec_recorded() {
  run grep -E '^docker exec' "$DOCKER_CALLS"
  assert_failure
}

@test "egress require: the gate runs before the first docker exec on every fatal verb" {
  placement_box
  local v
  for v in cmd_start cmd_resume cmd_claude cmd_shell cmd_login; do
    : > "$DOCKER_CALLS"
    run "$v" "$TEST_TEMP/project"
    assert_failure
    assert_output --partial "Egress refused box"
    no_exec_recorded
  done
  : > "$DOCKER_CALLS"
  _SETUP_DECLARED=1
  _SETUP_TRUSTED=1
  run _maybe_run_setup "$CN" "$TEST_TEMP/project" main 1
  assert_failure
  assert_output --partial "Egress refused box"
  no_exec_recorded
  : > "$DOCKER_CALLS"
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_failure
  assert_output --partial "Egress refused box"
  no_exec_recorded
}

@test "egress require: cleat run gates right after the box is created" {
  placement_box
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_run "$TEST_TEMP/project"
  assert_failure
  assert_output --partial "Egress refused box"
  run grep -E "^docker run .*--name $CN" "$DOCKER_CALLS"
  assert_success
  no_exec_recorded
}

@test "egress require: the refusal comes before the launch summary" {
  placement_box
  run cmd_start "$TEST_TEMP/project"
  assert_failure
  refute_output --partial "Claude launched"
}

@test "egress require: with no policy every fatal verb still runs" {
  placement_box
  rm -f "$CLEAT_GLOBAL_CONFIG"
  run cmd_claude "$TEST_TEMP/project"
  assert_success
  run grep -E '^docker exec -it' "$DOCKER_CALLS"
  assert_success
}

# ── The relaunch loop (5.7) ─────────────────────────────────────────────────

# An interactive relaunchable session whose first claude exec exits 143 and
# leaves a ready ticket, so the loop runs a second iteration. EXTRA runs in
# the exec script on the first claude exec, to change the world in between.
loop_setup() {
  SID="d7b73579-1111-2222-3333-444455556666"
  _RESOLVED_PROJECT="$TEST_TEMP/proj"; _BOX=main
  mkdir -p "$_RESOLVED_PROJECT"
  SDIR="$(_sessions_key_dir "$_RESOLVED_PROJECT" main)"; mkdir -p "$SDIR"
  printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$SDIR/$SID.jsonl"
  mkdir -p "$CLEAT_RUN_DIR/$CN"
  export LOOP_COUNT="$TEST_TEMP/lc" LOOP_RUN_DIR="$CLEAT_RUN_DIR/$CN" LOOP_SID="$SID" LOOP_BY="$$"
  export LOOP_GW_SCRIPT="$TEST_TEMP/gwexec.sh" LOOP_CFG="$CLEAT_GLOBAL_CONFIG"
  cat > "$TEST_TEMP/loop.sh" <<'SH'
#!/usr/bin/env bash
flat="$(printf '%s ' "$@" | tr '\n' ' ')"
case "$flat" in *clip-daemon*) : ;; *gw-admin*) exec "$LOOP_GW_SCRIPT" "$@" ;; *) exit 0 ;; esac
n=$(cat "$LOOP_COUNT" 2>/dev/null || echo 0); n=$((n+1)); printf '%s' "$n" > "$LOOP_COUNT"
[ "$n" -eq 1 ] || exit 0
id=""
for a in "$@"; do case "$a" in CLEAT_EXEC_ID=*) id="${a#CLEAT_EXEC_ID=}";; esac; done
{ printf 'v=1\nstate=ready\nby=%s\nat=%s\nsid=%s\nto=default\n' "$LOOP_BY" "$(date +%s)" "$LOOP_SID"; } > "$LOOP_RUN_DIR/.handoff.$id"
if [ -n "${LOOP_EXTRA:-}" ]; then eval "$LOOP_EXTRA"; fi
exit 143
SH
  chmod +x "$TEST_TEMP/loop.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/loop.sh"
  mock_docker_ps "$CN"
  _is_interactive() { return 0; }
  _account_sync_out() { return 0; }
}

@test "egress require: the relaunch loop re-checks before each exec" {
  caged_box
  loop_setup
  # A live switch flags Claude's cached identity stale, so the relaunch's
  # prepare step reaches into the box with docker top.
  export LOOP_EXTRA=': > "$LOOP_RUN_DIR/claude.json.identity-stale"'
  _exec_claude_prepare_account() { docker top "$1" >/dev/null 2>&1 || true; }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_success
  run cat "$LOOP_COUNT"
  assert_output "2"
  # After the first claude exec, the gate's own read comes before the next
  # docker top and before the second claude exec.
  local first_exec gate top second
  first_exec="$(grep -nE '^docker exec -it' "$DOCKER_CALLS" | sed -n 1p | cut -d: -f1)"
  second="$(grep -nE '^docker exec -it' "$DOCKER_CALLS" | sed -n 2p | cut -d: -f1)"
  gate="$(grep -nF "$T_NETMODE" "$DOCKER_CALLS" | awk -F: -v f="$first_exec" '$1 > f {print $1; exit}')"
  top="$(grep -nE '^docker top' "$DOCKER_CALLS" | awk -F: -v f="$first_exec" '$1 > f {print $1; exit}')"
  assert [ -n "$first_exec" ]
  assert [ -n "$second" ]
  assert [ -n "$gate" ]
  assert [ -n "$top" ]
  assert [ "$gate" -lt "$top" ]
  assert [ "$gate" -lt "$second" ]
}

@test "egress require: a refusal inside the relaunch loop breaks out and runs the session end once" {
  caged_box
  loop_setup
  # Between the two iterations the policy is removed from under the caged box.
  export LOOP_EXTRA='rm -f "$LOOP_CFG"'
  _maybe_report_hook_drops() { echo "reports" >> "$TEST_TEMP/reports"; }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_failure
  assert_output --partial "no longer resolves"
  refute_output --partial "Claude exited with code"
  run cat "$LOOP_COUNT"
  assert_output "1"
  run grep -c reports "$TEST_TEMP/reports"
  assert_output "1"
}

@test "egress require: a refusing reader inside the relaunch loop cannot exit past the session end" {
  caged_box
  loop_setup
  export LOOP_EXTRA='printf "[egress]\nallow = docs.rs\n" > "$LOOP_CFG"'
  _maybe_report_hook_drops() { echo "reports ran"; }
  run exec_claude "$CN" --dangerously-skip-permissions
  assert_failure
  assert_output --partial "lists hosts but no mode"
  assert_output --partial "reports ran"
  run cat "$LOOP_COUNT"
  assert_output "1"
}

@test "old box: an egress refusal comes before the box is made again and keeps it" {
  pin_host_mac
  use_box_engine
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname v
  cname="$(container_name_for "$TEST_TEMP/project" main)"
  _egress_precreate_check() { echo "REFUSED $1"; return 1; }
  _resolve_config_drift() { return 0; }
  exec_claude() { echo "SESSION"; }
  for v in start resume run; do
    engine_box "$cname" exited old
    : > "$DOCKER_CALLS"
    run "cmd_$v" "$TEST_TEMP/project"
    assert_failure 1
    assert_output --partial "REFUSED $cname"
    refute_output --partial "is made again"
    run grep -E '^docker (run|create|start|stop|rm) ' "$DOCKER_CALLS"
    assert_output ""
    run engine_state "$cname"
    assert_output "exited"
  done
}
