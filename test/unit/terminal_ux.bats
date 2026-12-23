#!/usr/bin/env bats

load "../setup"
load "../pty/pty"

setup() {
  _common_setup
  use_docker_stub
  source_cli

  # Override config paths to use test temp directory
  CLEAT_CONFIG_DIR="$TEST_TEMP/cleat-config"
  CLEAT_GLOBAL_CONFIG="$CLEAT_CONFIG_DIR/config"
  CLEAT_GLOBAL_ENV="$CLEAT_CONFIG_DIR/env"
  _first_run_tip_file="$CLEAT_CONFIG_DIR/.tip-shown"
  mkdir -p "$CLEAT_CONFIG_DIR"

  # Disable clipboard and update check for cmd_ tests
  _host_clip_cmd() { echo ""; }
  check_for_update() { true; }
  check_drift() { true; }
  _resolve_config_drift() { true; }
  show_first_run_tip() { true; }
}

teardown() { _common_teardown; }

# ── Bash compatibility (rule 12) ──────────────────────────────────────────

@test "source: no associative arrays (local -A / declare -A)" {
  # local -A and declare -A require bash 4.0+; macOS ships bash 3.2
  run grep -n 'local -A\|declare -A' "$CLI"
  assert_failure  # grep returns 1 = no matches
}

@test "source: no readarray or mapfile" {
  run grep -n 'readarray\|mapfile' "$CLI"
  assert_failure
}

@test "source: no pipe stderr (|&)" {
  run grep -n '|&' "$CLI"
  assert_failure
}

@test "source: all docker commands in spin contexts use || rc protection" {
  # Regression guard: docker start/run/build followed by > /dev/null must
  # use || rc=$? to prevent set -e from orphaning the spinner.
  # Without this, a failed docker command kills the script and the disowned
  # spinner keeps writing to the terminal forever.
  local unsafe
  unsafe=$(grep -n 'docker \(start\|run -d\|build\) ' "$CLI" \
    | grep '/dev/null' \
    | grep -v '|| ' \
    | grep -v '^ *#' || true)
  if [[ -n "$unsafe" ]]; then
    echo "Docker commands missing || rc=\$? protection (spinner orphan risk):" >&2
    echo "$unsafe" >&2
    return 1
  fi
}

# ── Strict mode (rule 13) ─────────────────────────────────────────────────
# These run the actual binary, not sourced, to catch set -euo pipefail issues.

@test "strict mode: docker start failure exits cleanly under set -e" {
  # Runs the ACTUAL binary (not sourced) to verify set -euo pipefail
  # does not orphan the spinner when docker start fails.
  mkdir -p "$TEST_TEMP/strict-project" "$TEST_TEMP/strict-bin" "$TEST_TEMP/strict-config"

  # Compute the exact container name the CLI will generate
  local project_path="$TEST_TEMP/strict-project"
  local dir_name
  dir_name="$(basename "$project_path" | tr '[:upper:]' '[:lower:]')"
  local hash
  hash="$(printf '%s' "$project_path" | _md5 2>/dev/null | head -c 8)"
  local expected_cname="cleat-${dir_name}-${hash}"

  # Create settings overlay dir so stale-mount check doesn't trigger
  mkdir -p "$CLEAT_RUN_DIR/${expected_cname}/settings"
  echo '{}' > "$CLEAT_RUN_DIR/${expected_cname}/settings/settings.json"

  # Mock docker: image exists, container exists (stopped), start fails, run fails
  # Both start and run fail so the test verifies failure handling regardless
  # of whether the CLI takes the interactive recovery path (macOS TTY) or not.
  cat > "$TEST_TEMP/strict-bin/docker" << MOCK
#!/bin/bash
echo "docker \$*" >> "$TEST_TEMP/strict-docker-calls"
# Match \`-a\` as a separate flag, not a substring. The previous \`*-a*\` glob
# matched container names with hex hashes starting with 'a' (e.g. \`-a8c2...\`),
# making \`docker ps\` (without \`-a\`) appear to find the container and the
# cleat happy-path success-flow run instead of the start-failure recovery
# we're trying to test. Resulted in ~1/16 macOS CI flakes.
case "\$1" in
  images) echo "cleat" ;;
  ps)
    case " \$* " in
      *" -a "*|*" --all "*) echo "$expected_cname" ;;
      *) ;;
    esac
    ;;
  start) exit 1 ;;
  # A start on a Mac reads what the box mounts before anything else.
  inspect) case "\$*" in *"{{range .Mounts}}{{.Destination}}"*) echo /workspace ;; esac ;;
  run) exit 125 ;;
  info) echo "Server Version: 24.0.0" ;;
  *) ;;
esac
MOCK
  chmod +x "$TEST_TEMP/strict-bin/docker"

  # Run actual binary: set -euo pipefail is active.
  # Redirect stdin from /dev/null to ensure non-interactive mode
  # (macOS CI runners may report TTY=true, triggering interactive recovery).
  cd "$TEST_TEMP/strict-project"
  run env PATH="$TEST_TEMP/strict-bin:$PATH" \
    HOME="$TEST_TEMP" \
    XDG_CONFIG_HOME="$TEST_TEMP/strict-config" \
    bash "$CLI" start < /dev/null

  # Must fail with proper message (spin_stop was reached, not set -e abort)
  assert_failure
  assert_output --partial "Container failed to start"
  rm -rf "$CLEAT_RUN_DIR/${expected_cname}/settings"
}

@test "strict mode: cleat --help runs without error" {
  run bash "$CLI" --help
  assert_success
}

@test "strict mode: cleat --version runs without error" {
  run bash "$CLI" --version
  assert_success
}

@test "strict mode: cleat with no args shows help or starts (exits cleanly)" {
  # Without docker, this will fail at the docker check, but it should
  # get past argument parsing and global flag handling without set -u errors.
  # We check that it does NOT die with "unbound variable".
  run bash "$CLI" 2>&1
  refute_output --partial "unbound variable"
}

@test "strict mode: cleat start with no args does not hit unbound variable" {
  run bash "$CLI" start 2>&1
  refute_output --partial "unbound variable"
}

# ── _has_unicode ──────────────────────────────────────────────────────────

@test "_has_unicode: true when LANG contains UTF-8" {
  LANG="en_US.UTF-8" LC_ALL="" LC_CTYPE=""
  run _has_unicode
  assert_success
}

@test "_has_unicode: true when LC_ALL contains utf8" {
  LANG="" LC_ALL="C.utf8" LC_CTYPE=""
  run _has_unicode
  assert_success
}

@test "_has_unicode: true when LC_CTYPE contains UTF-8" {
  LANG="" LC_ALL="" LC_CTYPE="en_US.UTF-8"
  run _has_unicode
  assert_success
}

@test "_has_unicode: false when no locale has UTF-8" {
  LANG="C" LC_ALL="" LC_CTYPE=""
  run _has_unicode
  assert_failure
}

@test "_has_unicode: false when all locale vars empty" {
  LANG="" LC_ALL="" LC_CTYPE=""
  run _has_unicode
  assert_failure
}

# ── spin/spin_stop non-TTY fallback ─────────────────────────────────────

@test "spin: non-TTY falls back to info line" {
  # Tests run in a pipe (non-TTY), so spin should fall back to info
  run spin "Building image..."
  assert_success
  assert_output --partial "Building image..."
}

@test "spin_stop: non-TTY success prints checkmark" {
  _SPIN_PID=""
  run spin_stop 0 "Image ready"
  assert_success
  assert_output --partial "Image ready"
}

@test "spin_stop: non-TTY failure prints error" {
  _SPIN_PID=""
  run spin_stop 1 "Image ready" "Build failed"
  assert_success
  assert_output --partial "Build failed"
}

@test "spin_stop: custom fail message differs from ok message" {
  _SPIN_PID=""
  run spin_stop 1 "All good" "Something broke"
  assert_output --partial "Something broke"
  refute_output --partial "All good"
}

@test "spin_stop: fail message defaults to ok message" {
  _SPIN_PID=""
  run spin_stop 1 "Operation"
  assert_output --partial "Operation"
}

# ── _cleanup_spin ─────────────────────────────────────────────────────────

@test "_cleanup_spin: safe when no spinner running" {
  _SPIN_PID=""
  run _cleanup_spin
  assert_success
}

# ── _print_summary_block ─────────────────────────────────────────────────

@test "summary block: shows container name" {
  ACTIVE_CAPS=()
  run _print_summary_block "cleat-myapp-12345678" ""
  assert_output --partial "Container:"
  assert_output --partial "cleat-myapp-12345678"
}

@test "summary block: shows project path with ~ substitution" {
  ACTIVE_CAPS=()
  run _print_summary_block "cleat-test-12345678" "$HOME/my-project"
  assert_output --partial "Project:"
  assert_output --partial "~/my-project"
  assert_output --partial "/workspace"
}

@test "summary block: without docker cap, project maps to /workspace" {
  ACTIVE_CAPS=(git)
  run _print_summary_block "cleat-test-12345678" "$HOME/my-project"
  assert_output --partial "~/my-project"
  assert_output --partial "/workspace"
  refute_output --partial "same path"
}

@test "summary block: with docker cap, project shows host path (not /workspace)" {
  # The docker cap mounts the project at its host path and sets workdir there,
  # so the container's cwd IS the host path: /workspace would be a lie.
  ACTIVE_CAPS=(docker)
  run _print_summary_block "cleat-test-12345678" "$HOME/my-project"
  assert_output --partial "~/my-project"
  assert_output --partial "(same path, sandboxed)"
  refute_output --partial "→${RESET} /workspace"
  refute_output --partial " /workspace"
}

@test "summary block: shows capabilities when active" {
  ACTIVE_CAPS=(git ssh)
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "Caps:"
  assert_output --partial "git, ssh"
}

# ── Warning color: amber (256-color 214), not plain yellow ───────────────────

@test "warn: the ! marker renders in amber (xterm-256 color 214)" {
  run warn "caution: something happened"
  assert_output --partial "38;5;214"
  assert_output --partial "caution: something happened"
}

# Round L (B-56): a warning is amber from its mark to its end.
_tx_colours() { AMBER='\033[38;5;214m'; RESET='\033[0m'; BOLD='\033[1m'; DIM='\033[2m'; }

@test "warn: the mark and the whole text are amber, a reset inside the text turns amber on again" {
  _tx_colours
  run warn "Run ${BOLD}cleat rm${RESET} first ${DIM}(it keeps the sessions)${RESET}"
  assert_output $'  \033[38;5;214m! Run \033[1mcleat rm\033[0m\033[38;5;214m first \033[2m(it keeps the sessions)\033[0m\033[38;5;214m\033[0m'
  # With the colours empty no escape at all.
  AMBER=''; RESET=''; BOLD=''; DIM=''
  run warn "Run ${BOLD}cleat rm${RESET} first"
  assert_output "  ! Run cleat rm first"
  run warn ""
  assert_output "  ! "
}

# T15 of round T (side b F10): a warning that is a row at four spaces is
# amber from its mark to its end, as warn is at two.
@test "warn: warn_row is warn at four spaces, amber from its mark to its end" {
  _tx_colours
  run warn_row "Run ${BOLD}cleat rm${RESET} first ${DIM}(it keeps the sessions)${RESET}"
  assert_output $'    \033[38;5;214m! Run \033[1mcleat rm\033[0m\033[38;5;214m first \033[2m(it keeps the sessions)\033[0m\033[38;5;214m\033[0m'
  local a
  a="$(warn "x ${DIM}y${RESET} z")"
  run warn_row "x ${DIM}y${RESET} z"
  assert_output "  $a"
}

@test "warn: warn_sandbox writes the same bytes as warn" {
  _tx_colours
  local a
  a="$(warn "Docker socket mounted. ${DIM}(full host control)${RESET}")"
  run warn_sandbox "Docker socket mounted. ${DIM}(full host control)${RESET}"
  assert_output "$a"
}

@test "warn: text of the box made safe cannot switch the colour of a warning" {
  _tx_colours
  local t
  t="$(_sanitize_repo_str $'x\\033[0my')"
  run warn "Section [${t}] in .cleat is ignored ${DIM}(aside)${RESET}"
  # Two amber escapes: the mark and the one after the reset of the aside. None
  # where the section name spells a reset as text.
  run grep -o $'\033\\[38;5;214m' <<< "$output"
  assert_equal "${#lines[@]}" 2
  run warn "Section [${t}] in .cleat is ignored"
  assert_output --partial 'x\033[0my'
}

@test "warn_sandbox: the whole line is amber, matching the sandbox cap" {
  # A sandbox-break warning must read as loud as the docker cap: the message
  # text (not just the `!`) is amber. The substring asserts the amber code is
  # immediately followed by the marker AND message with no reset between them
  # (the bug: warn-style output resets the color right after `!`).
  run warn_sandbox "Docker socket mounted. Container can create host-level processes"
  assert_output --partial "214m! Docker socket mounted"
}

@test "caps: the sandbox row renders in amber, matching the warning color" {
  ACTIVE_CAPS=(git docker)   # two categories → labeled block with a sandbox row
  run _print_caps "  " "Caps:" "       "
  assert_output --partial "sandbox:"
  assert_output --partial "38;5;214"
  assert_output --partial "(breaks isolation)"
}

@test "caps: the mount row is NOT amber (stays green)" {
  ACTIVE_CAPS=(git ssh)   # mount-only → single green row
  run _print_caps "  " "Caps:" "       "
  refute_output --partial "38;5;214"
}

@test "caps: a sandbox-only (single-category) row is also amber" {
  ACTIVE_CAPS=(docker)   # sandbox-only → single-line collapsed form
  run _print_caps "  " "Caps:" "       "
  assert_output --partial "38;5;214"
  assert_output --partial "docker"
}

# ── The yes or no question (the screen kit's _ui_ask) ───────────────────────
# Its bytes and its one rule for yes are held in ui_kit.bats. Here: where it
# stands under a headline and what an answer, an empty line and the end of
# input come to.

@test "question: it is indented under the headline text, not at the margin" {
  run _ui_ask y "Rebuild the image now?" <<< "y"
  # Four spaces put the question under the text of an info or warn headline.
  # The kit writes the bracket of the default and one space after it.
  assert_success
  assert_output "    Rebuild the image now? [Y/n] "
}

@test "question: a typed n is a no and a typed y is a yes, whatever the default" {
  run _ui_ask y "Proceed?" <<< "n"
  assert_failure
  run _ui_ask n "Proceed?" <<< "y"
  assert_success
}

@test "question: a real Enter (empty line) is the default the bracket names" {
  run _ui_ask y "Proceed?" <<< ""
  assert_success
  assert_output "    Proceed? [Y/n] "
  run _ui_ask n "Proceed?" <<< ""
  assert_failure
  assert_output "    Proceed? [y/N] "
}

@test "question: EOF / redirected stdin yields decline (n), never empty default-yes" {
  # cleat start </dev/null, wrappers, tmux respawn: stdout may be a TTY while
  # stdin is EOF. The read fails and the answer must be a no, NOT the default
  # (which is yes here and would silently run a destructive action).
  run _ui_ask y "Proceed?" </dev/null
  assert_failure
  # Half a line with no Enter after it is no answer either.
  run _ui_ask y "Proceed?" < <(printf 'y')
  assert_failure
}

@test "summary block: omits Caps line when no capabilities" {
  ACTIVE_CAPS=()
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Caps:"
}

@test "summary block: names the browser bridge when always turns the destination check off" {
  # The mode was visible only through `cleat browser origins`, so a bypass set in
  # a shell profile months ago launched every session with the gate off and
  # nothing on screen saying so.
  ACTIVE_CAPS=()
  CLEAT_BROWSER_BRIDGE=always run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "Browser:"
  assert_output --partial "always"
  assert_output --partial "(any origin the box picks, destination check off)"
}

@test "summary block: names the browser bridge when it is off" {
  ACTIVE_CAPS=()
  CLEAT_BROWSER_BRIDGE=off run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "Browser:"
  assert_output --partial "(nothing auto-opens, callback proxy still runs for an allowlisted origin)"
}

@test "summary block: the default bridge mode adds no row" {
  # concept/21: the default launch stays quiet. A typo falls back to auto and is
  # quiet with it, because auto is the mode actually in force.
  ACTIVE_CAPS=()
  unset CLEAT_BROWSER_BRIDGE
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Browser:"
  CLEAT_BROWSER_BRIDGE=alwayz run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Browser:"
}

# R4 of round B of v1.7.1: a project's [browser] in force, with the record
# of a person's yes, has a Browser row at every launch where the user's own
# row stands: amber for yes, naming the project's .cleat. Where the user's
# own always or off decides, one dim line says the section is not in force.
@test "summary block: a project's [browser] in force has a Browser row of its state" {
  ACTIVE_CAPS=()
  unset CLEAT_BROWSER_BRIDGE
  _CFG_BROWSER_STATE=yes
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "$(echo -e "  ${DIM}Browser:${RESET}    ${AMBER}${BOLD}yes${RESET} ${AMBER}(any page the box picks, from .cleat)${RESET}")"
  _CFG_BROWSER_STATE=no
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "$(echo -e "  ${DIM}Browser:${RESET}    ${BOLD}no${RESET} ${DIM}(nothing auto-opens, from .cleat)${RESET}")"
  _CFG_BROWSER_STATE=list
  _CFG_BROWSER_HOSTS="$(printf 'a.example.com\nb.example.com\nc.example.com\nd.example.com')"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  Browser:    only a.example.com, b.example.com and 2 more (and Anthropic's, from .cleat)"
  _CFG_BROWSER_HOSTS="a.example.com"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  Browser:    only a.example.com (and Anthropic's, from .cleat)"
  # The row stands where the user's own row stands: after Egress.
  local egress browser
  egress="$(_summary_line_of "Egress:")"
  browser="$(_summary_line_of "Browser:")"
  run test "$egress" -lt "$browser"
  assert_success
  # Safe, the default: no row.
  _CFG_BROWSER_STATE=safe
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "Browser:"
  refute_output --partial "[browser]"
  _CFG_BROWSER_STATE=safe
  _CFG_BROWSER_HOSTS=""
}

@test "summary block: the user's own mode over a project's [browser] says the section is not in force" {
  ACTIVE_CAPS=()
  _CFG_BROWSER_STATE=yes
  CLEAT_BROWSER_BRIDGE=off run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  The [browser] of .cleat is not in force:"
  assert_line "  CLEAT_BROWSER_BRIDGE=off decides."
  run grep -c "Browser:" <<< "$output"
  assert_output "1"
  CLEAT_BROWSER_BRIDGE=always run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  run sed $'s/\033\\[[0-9;]*m//g' <<< "$output"
  assert_line "  The [browser] of .cleat is not in force:"
  assert_line "  CLEAT_BROWSER_BRIDGE=always decides."
  # Off over no changes nothing: no line.
  _CFG_BROWSER_STATE=no
  CLEAT_BROWSER_BRIDGE=off run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "not in force"
  CLEAT_BROWSER_BRIDGE=always run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "not in force"
  _CFG_BROWSER_STATE=safe
  CLEAT_BROWSER_BRIDGE=off run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "not in force"
}

# The run output with its colour codes removed, so a row reads as the eye sees it.
_plain_output() { output="$(printf '%s' "$output" | sed $'s/\033\\[[0-9;]*m//g')"; }

# The line number of the first output line carrying the text, 0 when none.
_summary_line_of() { printf '%s\n' "$output" | grep -nF -- "$1" | head -n 1 | cut -d: -f1; }

@test "summary: the egress row prints between caps and browser" {
  ACTIVE_CAPS=(git)
  CLEAT_BROWSER_BRIDGE=always run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  local caps egress browser
  caps="$(_summary_line_of "Caps:")"
  egress="$(_summary_line_of "Egress:")"
  browser="$(_summary_line_of "Browser:")"
  [ -n "$caps" ]
  [ -n "$egress" ]
  [ -n "$browser" ]
  [ "$caps" -lt "$egress" ]
  [ "$egress" -lt "$browser" ]
}

@test "summary: the egress row prints when the browser row is silent" {
  ACTIVE_CAPS=()
  unset CLEAT_BROWSER_BRIDGE
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  _plain_output
  assert_output --partial "Egress:     off"
  assert_output --partial "full network egress"
  refute_output --partial "Browser:"
}

@test "summary: a saved policy reads saved and not enforced while enforcement has not shipped" {
  ACTIVE_CAPS=()
  # Its own setting, never the default: the flip moves the default.
  _EGRESS_ENFORCING=0
  printf '[egress]\nmode = strict\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  _plain_output
  local n
  _egress_resolve cleat-test-12345678
  n="$(printf '%s\n' "$_EG_HOSTS" | grep -c .)"
  assert_output --partial "Egress:     strict  ·  $n hosts, 2 packs   (saved, not enforced in this"
  assert_output --partial "release. Nothing is filtered today)"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  assert_output --partial "Egress:     open  ·  every TLS host allowed, every host logged   (saved, not enforced in this"
  _EGRESS_ENFORCING=1
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  assert_output --partial "Egress:     open  ·  every TLS host allowed, every host logged"
  refute_output --partial "saved, not enforced"
}

# A pin the user accepted at rev 1: the core and github packs, less one host.
_summary_old_pin() {
  local args=() h
  for h in $(_egress_pack_hosts claude all) $(_egress_pack_hosts github); do
    [ "$h" = uploads.github.com ] && continue
    args+=("$h $(_egress_pin_class_key "$h")")
  done
  _egress_write_pin "$_EGRESS_PINS_DIR/global" 1 2026-09-01 v1:0000000000000000 "${args[@]}"
}

@test "summary: a held-additions line names cleat egress review" {
  ACTIVE_CAPS=()
  _EGRESS_ENFORCING=1
  printf '[egress]\nmode = strict\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  _summary_old_pin
  _EGRESS_CATALOGUE_REV=2
  # What the gate does before the summary prints.
  _egress_resolve cleat-test-12345678
  _egress_pin_launch cleat-test-12345678
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  _plain_output
  # A lookup of the catalogue that left its writer still writing put
  # "printf: write error: Broken pipe" between the row and this line on a
  # loaded Mac, in about half the runs.
  refute_output --partial "write error"
  # A sub-line of the row at its 14-space indent. _plain_output rewrites
  # output and not lines, so the line is matched with its newline.
  assert_output --partial $'\n''              1 new host in pack "github" held. Run cleat egress review.'
  local egress held
  egress="$(_summary_line_of "Egress:")"
  held="$(_summary_line_of "held. Run cleat egress review.")"
  [ "$held" -eq $((egress + 1)) ]
  # Under open nothing is held back, so the row claims nothing is.
  printf '[egress]\nmode = open\npack = github\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_resolve cleat-test-12345678
  _egress_pin_launch cleat-test-12345678
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  refute_output --partial "held"
}

@test "summary: the first launch under a pin says the packs were pinned" {
  ACTIVE_CAPS=()
  _EGRESS_ENFORCING=1
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _egress_resolve cleat-test-12345678
  _egress_pin_launch cleat-test-12345678
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  assert_output --partial $'\n'"              Packs pinned at catalogue rev ${_EGRESS_CATALOGUE_REV}. Later additions wait for review."
  # The same launch's second gate keeps the note for its summary.
  _egress_resolve cleat-test-12345678
  _egress_pin_launch cleat-test-12345678
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  assert_output --partial "Packs pinned at catalogue rev"
  # The next launch, a new process, finds the pin and says nothing about it.
  _EG_PIN_NOTE_CN=""
  _egress_resolve cleat-test-12345678
  _egress_pin_launch cleat-test-12345678
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  refute_output --partial "Packs pinned"
  # Before enforcement ships no launch pins anything, and no line says so.
  _EGRESS_ENFORCING=0
  _EG_PIN_NOTE=first
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  _plain_output
  refute_output --partial "Packs pinned"
}

@test "summary block: omits Project line when project is empty" {
  ACTIVE_CAPS=()
  run _print_summary_block "cleat-test-12345678" ""
  assert_output --partial "Container:"
  refute_output --partial "Project:"
}

# ── _env_summary_inline ──────────────────────────────────────────────────

@test "env summary inline: shows count from global env file" {
  ACTIVE_CAPS=(env)
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
FOO=bar
BAZ=qux
EOF
  run _env_summary_inline ""
  assert_output --partial "Env:"
  assert_output --partial "2 from ~/.config/cleat/env"
}

@test "env summary inline: shows count from project env file" {
  ACTIVE_CAPS=(env)
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
MY_VAR=value
EOF
  run _env_summary_inline "$TEST_TEMP/project"
  assert_output --partial "Env:"
  assert_output --partial "1 from .cleat.env"
}

@test "env summary inline: shows both counts" {
  ACTIVE_CAPS=(env)
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
FOO=bar
EOF
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
MY_VAR=value
OTHER=val
EOF
  run _env_summary_inline "$TEST_TEMP/project"
  assert_output --partial "1 from ~/.config/cleat/env"
  assert_output --partial "2 from .cleat.env"
}

@test "env summary inline: silent when env cap not active" {
  ACTIVE_CAPS=()
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
FOO=bar
EOF
  run _env_summary_inline ""
  assert_output ""
}

@test "env summary inline: silent when no env files exist" {
  ACTIVE_CAPS=(env)
  run _env_summary_inline "$TEST_TEMP/nonexistent"
  assert_output ""
}

@test "env summary inline: shows line with 0 count when file exists but has only comments" {
  ACTIVE_CAPS=(env)
  mkdir -p "$TEST_TEMP/project"
  cat > "$TEST_TEMP/project/.cleat.env" << 'EOF'
# only comments
# GH_TOKEN
EOF
  run _env_summary_inline "$TEST_TEMP/project"
  assert_output --partial "Env:"
  assert_output --partial "0 from .cleat.env"
}

# ── Canonical startup messages ────────────────────────────────────────────

@test "start: outputs Auth shared message" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Auth shared"
}

@test "start: outputs Claude launched message" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Claude launched"
}

@test "start: prints docker-cap security warning when cap is active" {
  # The docker cap is the only one that can escape the sandbox, so startup
  # prints a loud warning line when it's on. Silent when off.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Docker socket mounted"
}

@test "start: does NOT print docker warning when cap is off" {
  # The baseline launch must stay quiet: no sandbox-break warning unless
  # the user has explicitly opted in to the docker cap.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"

  run cmd_start "$TEST_TEMP/project"
  assert_success
  refute_output --partial "Docker socket mounted"
}

@test "resume: prints docker-cap security warning when cap is active" {
  # cleat resume launches Claude attached to an existing container. If the
  # cap is active, the warning must print here too. Users should never
  # hit Claude with a host-socket-mounted container silently.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"

  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
docker
EOF

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Docker socket mounted"

  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "resume: does NOT print docker warning when cap is off" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"

  run cmd_resume "$TEST_TEMP/project"
  assert_success
  refute_output --partial "Docker socket mounted"

  rm -rf "$CLEAT_RUN_DIR/${cname}/settings"
}

@test "start: outputs summary block with container name" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Container:"
  assert_output --partial "$cname"
}

@test "start: outputs Image ready cached when image exists" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Image ready"
  assert_output --partial "(cached)"
}

@test "resume: outputs summary block with container name" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Container:"
  assert_output --partial "$cname"
}

@test "resume: outputs summary block with caps when active" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
git
ssh
EOF
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Caps:"
  assert_output --partial "git, ssh"
}

# ── cmd_stop canonical message ────────────────────────────────────────────

@test "stop: outputs canonical exit message" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  run cmd_stop "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Session ended"
  assert_output --partial "cleat resume"
}

# ── exec_claude clean exit ────────────────────────────────────────────────

@test "exec_claude: exit 0 shows session ended message" {
  _host_clip_cmd() { echo ""; }
  export DOCKER_EXIT_CODE=0
  # A clean end names the conversation by the host's id: plant its transcript.
  local sid="3f2a9c1e-0000-4000-8000-000000000002" dir
  _RESOLVED_PROJECT="$TEST_TEMP/proj"; _BOX=main
  mkdir -p "$_RESOLVED_PROJECT"
  dir="$(_sessions_key_dir "$_RESOLVED_PROJECT" main)"; mkdir -p "$dir"
  _session_new_id() { printf '%s' "$sid"; }
  printf '{"type":"user","message":{"role":"user"},"parentUuid":null}\n' > "$dir/$sid.jsonl"
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_output --partial "Session ended"
  assert_output --partial "Resume with: "
  assert_output --partial "cleat resume --id 3f2a9c1e"
}

@test "exec_claude: exit 130 (Ctrl-C) shows no message" {
  _host_clip_cmd() { echo ""; }
  export DOCKER_EXIT_CODE=130
  run exec_claude "test-ctr" --dangerously-skip-permissions
  refute_output --partial "Session ended"
  refute_output --partial "exited with code"
}

# ── _do_build output suppression ──────────────────────────────────────────

@test "build: docker output is not printed to user" {
  # The mock docker stub outputs "docker build ..." to DOCKER_CALLS file
  # but _do_build should capture stdout/stderr and not leak it
  run _do_build
  assert_success
  # Output should only contain our own messages, not docker build output
  assert_output --partial "Image ready"
  refute_output --partial "docker build"
}

@test "build: failure shows error message" {
  export DOCKER_EXIT_CODE=1
  run _do_build
  assert_failure
  assert_output --partial "Image build failed"
}

# ── cmd_run output suppression ────────────────────────────────────────────

@test "run: outputs Container started on success" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Container started"
}

@test "run: outputs Image ready when building" {
  mkdir -p "$TEST_TEMP/project"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Image ready"
}

@test "run: the cached Image-ready line opens the bring-up with no leading blank" {
  # The bring-up block must be one contiguous coloured group so a rebuild's
  # "Image rebuilt" flows straight into "Image ready (cached)". A stray leading
  # blank here would split that group (and double up with the release
  # highlight's own trailing blank). So Image-ready must be the FIRST line
  # cmd_run prints, not preceded by a blank. Re-adding `echo ""` pushes it to
  # line 2 and trips this test.
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  run cmd_run "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Image ready"
  local cls
  cls="$(printf '%s\n' "$output" | awk '
    /Image ready/ && /\(cached\)/ { print (NR==1 ? "FIRST" : "NOTFIRST"); f=1; exit }
    END { if (!f) print "NOTFOUND" }
  ')"
  run echo "$cls"
  assert_output "FIRST"
}

# ── rebuild output ───────────────────────────────────────────────────────

@test "rebuild: outputs Image rebuilt on success" {
  run cmd_rebuild
  assert_success
  assert_output --partial "Image rebuilt"
  refute_output --partial "docker build"
}

@test "rebuild: failure shows error message" {
  export DOCKER_EXIT_CODE=1
  run cmd_rebuild
  assert_failure
  assert_output --partial "Image build failed"
}

# ── header function ──────────────────────────────────────────────────────

@test "header: prints branded banner" {
  run header
  assert_output --partial "Cleat"
  assert_output --partial "Claude Code with permissions off."
  assert_output --partial "Your machine stays clean."
}

# ── info/success/warn/error prefix functions ─────────────────────────────

@test "info: prints with blue arrow prefix" {
  run info "test message"
  assert_output --partial "test message"
}

@test "success: prints with checkmark" {
  run success "done"
  assert_output --partial "done"
}

@test "warn: prints with exclamation" {
  run warn "caution"
  assert_output --partial "caution"
}

@test "error: prints with cross" {
  run error "failed"
  assert_output --partial "failed"
}

# ── exec_claude non-zero exit ────────────────────────────────────────────

@test "exec_claude: non-zero non-130 exit shows warning with code" {
  _host_clip_cmd() { echo ""; }
  export DOCKER_EXIT_CODE=1
  run exec_claude "test-ctr" --dangerously-skip-permissions
  assert_output --partial "exited with code 1"
}

# ── resume canonical messages ────────────────────────────────────────────

@test "resume: outputs Session resumed message" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  run cmd_resume "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Session resumed"
}

# ── start with env summary in full flow ──────────────────────────────────

@test "start: outputs Env summary when env cap active" {
  mock_docker_images "cleat"
  mkdir -p "$TEST_TEMP/project"
  cat > "$CLEAT_GLOBAL_CONFIG" << 'EOF'
[caps]
env
EOF
  cat > "$CLEAT_GLOBAL_ENV" << 'EOF'
FOO=bar
BAZ=qux
EOF
  run cmd_start "$TEST_TEMP/project"
  assert_success
  assert_output --partial "Env:"
  assert_output --partial "2 from ~/.config/cleat/env"
}

# ── docker output suppression: no docker noise leaks ─────────────────────

@test "start: no docker noise in output" {
  mkdir -p "$TEST_TEMP/project"
  run cmd_start "$TEST_TEMP/project"
  assert_success
  refute_output --partial "docker build"
  refute_output --partial "docker run"
  refute_output --partial "docker start"
}

@test "stop: docker stop output is suppressed" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  run cmd_stop "$TEST_TEMP/project"
  assert_success
  refute_output --partial "docker stop"
}

# ── terminal restore call sites ───────────────────────────────────────────
# exec_claude's restore is pinned by a regression test; shell and login run
# their own interactive `docker exec` and must restore independently: a
# crashed TUI in either leaves the same raw-mode/mouse-tracking garbage.

@test "shell: restores the terminal after the interactive exec" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  _wait_for_coder_remap() { true; }
  _ensure_docker_access() { true; }
  _restore_terminal() { [ "${1:-}" = save ] && return 0; echo "RESTORE_TERMINAL_CALLED"; }
  run cmd_shell "$TEST_TEMP/project"
  assert_success
  assert_output --partial "RESTORE_TERMINAL_CALLED"
}

@test "login: restores the terminal after the interactive exec" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  _wait_for_coder_remap() { true; }
  _ensure_docker_access() { true; }
  _host_open_cmd() { echo ""; }
  _restore_terminal() { [ "${1:-}" = save ] && return 0; echo "RESTORE_TERMINAL_CALLED"; }
  run cmd_login "$TEST_TEMP/project"
  assert_success
  assert_output --partial "RESTORE_TERMINAL_CALLED"
}

# ── spinner hardening (TTY mode) ──────────────────────────────────────────
# Bats is never a TTY, so these run a harness script that forces _is_tty.
# Two guards: a second spin() must reap the first frame loop (two \r loops
# interleave into garbage), and a loop whose parent died without spin_stop
# (SIGKILL, hard crash) must exit on its own instead of spamming the prompt.

@test "spin: a second spin stops the first frame loop before starting its own" {
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$TEST_TEMP/cli_stripped"
  cat > "$TEST_TEMP/spin_twice.sh" <<EOF
source "$TEST_TEMP/cli_stripped"
_is_tty() { return 0; }
spin "one" > /dev/null
first=\$_SPIN_PID
spin "two" > /dev/null
if kill -0 "\$first" 2>/dev/null; then
  echo "FIRST_LOOP_STILL_RUNNING"
  spin_stop 0 "x" > /dev/null
  exit 1
fi
spin_stop 0 "x" > /dev/null
echo "FIRST_LOOP_REAPED"
EOF
  run bash "$TEST_TEMP/spin_twice.sh"
  assert_success
  assert_output --partial "FIRST_LOOP_REAPED"
}

@test "spin: the frame loop exits on its own when its parent dies without spin_stop" {
  sed 's/^set -euo pipefail$/:/' "$CLI" > "$TEST_TEMP/cli_stripped"
  cat > "$TEST_TEMP/spin_orphan.sh" <<EOF
source "$TEST_TEMP/cli_stripped"
_is_tty() { return 0; }
spin "x" > /dev/null
echo "\$_SPIN_PID" > "$TEST_TEMP/spin_pid"
kill -9 \$\$
EOF
  bash "$TEST_TEMP/spin_orphan.sh" > /dev/null 2>&1 || true
  local spid dead=0
  spid="$(cat "$TEST_TEMP/spin_pid")"
  process_exited "$spid" && dead=1
  # Unconditional reap: a live straggler holds bats' fd and hangs the file.
  kill "$spid" 2>/dev/null || true
  [ "$dead" = 1 ] || { echo "spinner loop outlived its dead parent"; return 1; }
}

# ── Terminal hyperlinks (OSC 8) ───────────────────────────────────────────────
# Clickable links where the terminal supports OSC 8 (iTerm2, VS Code, WezTerm,
# Ghostty, kitty, GNOME/VTE), a bare clickable URL everywhere else. Conservative
# allow-list so an unknown terminal / multiplexer never gets escape garbage.

@test "osc8: detected for known terminals via TERM_PROGRAM" {
  _LINKS_OK=1   # the output of the process is a terminal (_links_decide)
  for prog in iTerm.app vscode WezTerm ghostty Hyper Tabby rio; do
    TERM_PROGRAM="$prog" run _supports_osc8
    assert_success
  done
}

@test "osc8: detected via kitty / wezterm / vte env when TERM_PROGRAM is unset" {
  _LINKS_OK=1   # the output of the process is a terminal (_links_decide)
  unset TERM_PROGRAM
  ( KITTY_WINDOW_ID=1 run _supports_osc8; assert_success )
  ( WEZTERM_PANE=0 run _supports_osc8; assert_success )
  ( VTE_VERSION=6003 run _supports_osc8; assert_success )
}

@test "osc8: NOT detected for Apple Terminal or an unknown terminal" {
  _LINKS_OK=1   # the output of the process is a terminal (_links_decide)
  unset KITTY_WINDOW_ID WEZTERM_PANE VTE_VERSION
  TERM_PROGRAM="Apple_Terminal" run _supports_osc8
  assert_failure
  TERM_PROGRAM="" run _supports_osc8
  assert_failure
}

@test "osc8: an old VTE (<5000) is not treated as capable" {
  _LINKS_OK=1   # the output of the process is a terminal (_links_decide)
  unset TERM_PROGRAM KITTY_WINDOW_ID WEZTERM_PANE
  VTE_VERSION=4002 run _supports_osc8
  assert_failure
}

@test "osc8: never emitted to a non-TTY (no escapes into pipes)" {
  _LINKS_OK=0   # piped / redirected (_links_decide)
  TERM_PROGRAM="iTerm.app" run _supports_osc8
  assert_failure
}

@test "hyperlink: wraps text in an OSC 8 sequence when supported" {
  _supports_osc8() { return 0; }
  run _hyperlink "https://cleat.sh/x" "click me"
  assert_success
  # OSC 8 opener with the URL, the visible text, and the closer: real ESC bytes.
  assert_output --partial "$(printf '\033]8;;https://cleat.sh/x\033\\')"
  assert_output --partial "click me"
  assert_output --partial "$(printf '\033]8;;\033\\')"
}

@test "hyperlink: falls back to the bare URL (clickable via autodetect) when unsupported" {
  _supports_osc8() { return 1; }
  run _hyperlink "https://cleat.sh/x" "click me"
  assert_success
  assert_output "https://cleat.sh/x"          # the full URL, not the short text
  refute_output --partial "$(printf '\033]8;;')"   # no OSC 8 escapes
}

@test "egress notices: teardown removes the notices marker with the box" {
  # The once-per-box notices must reprint for the next box to take this name.
  mkdir -p "$TEST_TEMP/p1"
  local cn
  cn="$(container_name_for "$TEST_TEMP/p1")"
  mock_docker_ps ""
  mock_docker_ps_a "$cn"
  mkdir -p "$CLEAT_CONFIG_DIR/egress-notices"
  printf 'seen\n' > "$CLEAT_CONFIG_DIR/egress-notices/$cn"
  run cmd_rm "$TEST_TEMP/p1"
  assert_success
  [ ! -e "$CLEAT_CONFIG_DIR/egress-notices/$cn" ]
}

# ── The enforcing states of the Egress: row and the once-per-box notices ────
# (6.7, 3.8). All render only under live enforcement, strict or open.

# A project whose origin is <url>, written the way git writes it.
_summary_origin() {
  mkdir -p "$TEST_TEMP/project/.git"
  printf '[core]\n\trepositoryformatversion = 0\n[remote "origin"]\n\turl = %s\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n' "$1" > "$TEST_TEMP/project/.git/config"
}

_summary_enforcing() {
  ACTIVE_CAPS=()
  _EGRESS_ENFORCING=1
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  NMARK="$CLEAT_CONFIG_DIR/egress-notices/cleat-test-12345678"
}

@test "egress notices: the first launch under a policy names the ssh remote once" {
  _summary_enforcing
  _summary_origin "git@github.com:o/r.git"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  _plain_output
  assert_output --partial "Egress:     strict  ·  5 hosts, 1 pack
              host.docker.internal is not reachable from a box with a policy.
              An MCP server running on your host stops working here
              git over ssh cannot leave this box. Re-point the repo to https:
              git remote set-url origin https://github.com/<owner>/<repo>"
  run cat "$NMARK"
  assert_output "hostdocker
sshremote"
}

@test "egress notices: the second launch under the same policy prints neither notice" {
  _summary_enforcing
  _summary_origin "ssh://git@github.com/o/r.git"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "host.docker.internal"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  refute_output --partial "host.docker.internal"
  refute_output --partial "git over ssh"
}

@test "egress notices: an https origin gets the host.docker.internal notice and no ssh line" {
  _summary_enforcing
  _summary_origin "https://github.com/o/r.git"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "host.docker.internal is not reachable"
  refute_output --partial "git over ssh"
  run cat "$NMARK"
  assert_output "hostdocker"
  # A later move to ssh still gets its one notice.
  _summary_origin "git@github.com:o/r.git"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "host.docker.internal"
  assert_output --partial "git over ssh cannot leave this box"
  run cat "$NMARK"
  assert_output "hostdocker
sshremote"
}

@test "egress notices: an origin that cannot be told prints nothing and uses no token" {
  _summary_enforcing
  mkdir -p "$TEST_TEMP/project"
  # No repository at all.
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "git over ssh"
  run cat "$NMARK"
  assert_output "hostdocker"
  # A .git file (a worktree), then a config that is a link, then a FIFO, then
  # a repository with no origin: none can be read, none uses the token.
  printf 'gitdir: /elsewhere\n' > "$TEST_TEMP/project/.git"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 2
  rm -f "$TEST_TEMP/project/.git"
  mkdir -p "$TEST_TEMP/project/.git"
  printf '[remote "origin"]\n\turl = git@github.com:o/r.git\n' > "$TEST_TEMP/elsewhere"
  ln -s "$TEST_TEMP/elsewhere" "$TEST_TEMP/project/.git/config"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 2
  rm -f "$TEST_TEMP/project/.git/config"
  mkfifo "$TEST_TEMP/project/.git/config"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 2
  rm -f "$TEST_TEMP/project/.git/config"
  printf '[remote "upstream"]\n\turl = git@github.com:u/r.git\n' > "$TEST_TEMP/project/.git/config"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 2
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "git over ssh"
  run cat "$NMARK"
  assert_output "hostdocker"
}

@test "egress notices: the origin reader knows the ssh forms and nothing else" {
  local u
  for u in "git@github.com:o/r.git" "github.com:o/r" "ssh://git@host/o/r" "git+ssh://host/o/r" "ssh+git://host/o/r" '"git@github.com:o/r.git"'; do
    _summary_origin "$u"
    run _egress_origin_is_ssh "$TEST_TEMP/project"
    assert_equal "$u:$status" "$u:0"
  done
  for u in "https://github.com/o/r.git" "http://host/o/r" "file:///srv/r.git" "/srv/git/r.git" "../r" "git://host/o/r"; do
    _summary_origin "$u"
    run _egress_origin_is_ssh "$TEST_TEMP/project"
    assert_equal "$u:$status" "$u:1"
  done
  # Only origin counts, in either header form, with any case of its key.
  mkdir -p "$TEST_TEMP/project/.git"
  printf '[remote "upstream"]\n\turl = git@github.com:u/r.git\n[remote "origin"]\n\turl = https://github.com/o/r.git\n' > "$TEST_TEMP/project/.git/config"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 1
  printf '[remote.origin]\r\n\tURL = git@github.com:o/r.git\r\n' > "$TEST_TEMP/project/.git/config"
  run _egress_origin_is_ssh "$TEST_TEMP/project"
  assert_equal "$status" 0
}

@test "egress notices: a marker that is a link or a directory reads as shown" {
  _summary_enforcing
  _summary_origin "git@github.com:o/r.git"
  mkdir -p "$CLEAT_CONFIG_DIR/egress-notices" "$TEST_TEMP/victim"
  ln -s "$TEST_TEMP/victim" "$NMARK"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  refute_output --partial "host.docker.internal"
  run ls -A "$TEST_TEMP/victim"
  assert_output ""
  # The writer refuses the link on its own, whatever its caller decided.
  run _egress_notices_record cleat-test-12345678 hostdocker
  assert_success
  run ls -A "$TEST_TEMP/victim"
  assert_output ""
  rm -f "$NMARK"
  mkdir -p "$NMARK"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "host.docker.internal"
  run ls -A "$NMARK"
  assert_output ""
}

@test "egress notices: no notice and no marker before enforcement ships or under off" {
  _summary_enforcing
  _summary_origin "git@github.com:o/r.git"
  _EGRESS_ENFORCING=0
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "host.docker.internal"
  [ ! -e "$NMARK" ]
  _EGRESS_ENFORCING=1
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "host.docker.internal"
  [ ! -e "$NMARK" ]
}

@test "summary: with enforcement off the egress row is the stage-two row" {
  ACTIVE_CAPS=(gh)
  _EGRESS_ENFORCING=0
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  _summary_origin "git@github.com:o/r.git"
  run _egress_summary_row cleat-test-12345678 "$TEST_TEMP/project"
  _plain_output
  assert_output "  Egress:     strict  ·  5 hosts, 1 pack   (saved, not enforced in this
              release. Nothing is filtered today)"
}

@test "summary: the gh cap prints the host command line under the egress row" {
  _summary_enforcing
  ACTIVE_CAPS=(gh)
  CLEAT_BROWSER_BRIDGE=always run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_success
  _plain_output
  assert_output --partial $'\n''              ! gh lets the box set commands your host'"'"'s gh runs'
  local egress gh browser
  egress="$(_summary_line_of "Egress:")"
  gh="$(_summary_line_of "! gh lets the box")"
  browser="$(_summary_line_of "Browser:")"
  [ "$gh" -eq $((egress + 1)) ]
  [ "$gh" -lt "$browser" ]
  # An off row claims nothing, so it warns about nothing.
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  refute_output --partial "! gh"
}

@test "summary: the enforcing row runs no docker exec and open reads amber" {
  _summary_enforcing
  : > "$DOCKER_CALLS"
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  run grep -c "^docker exec" "$DOCKER_CALLS"
  assert_output "0"
  printf '[egress]\nmode = open\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row cleat-test-12345678
  assert_output --partial "$(printf '\033[38;5;214m·  every TLS host allowed, every host logged')"
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row cleat-test-12345678
  refute_output --partial "$(printf '\033[38;5;214m·')"
}

@test "summary: a box turned off on a refused engine says why and names egress status" {
  ACTIVE_CAPS=()
  _EGRESS_ENFORCING=1
  printf '[egress]\nmode = strict\n' > "$CLEAT_GLOBAL_CONFIG"
  mkdir -p "$_EGRESS_BOXES_DIR"
  printf '[egress]\nmode = off\n' > "$_EGRESS_BOXES_DIR/cleat-test-12345678"
  _egress_engine_kind() { echo probe >> "$TEST_TEMP/probes"; printf 'vm-backend'; }
  run _egress_summary_row cleat-test-12345678
  _plain_output
  assert_output "  Egress:     off  ·  full network egress   (not supported on a VM engine like Colima)
              cleat egress status"
  _egress_engine_kind() { echo probe >> "$TEST_TEMP/probes"; printf 'engine-linux'; }
  run _egress_summary_row cleat-test-12345678
  _plain_output
  assert_output --partial "(not validated on Docker Engine on Linux)"
  # On the validated engine the box is off by choice, and says only off.
  _egress_engine_kind() { echo probe >> "$TEST_TEMP/probes"; printf 'desktop-macos'; }
  run _egress_summary_row cleat-test-12345678
  _plain_output
  assert_output "  Egress:     off  ·  full network egress"
  # With no machine policy, nothing asks the engine anything.
  rm -f "$TEST_TEMP/probes" "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row cleat-test-12345678
  _plain_output
  assert_output "  Egress:     off  ·  full network egress"
  [ ! -f "$TEST_TEMP/probes" ]
  # Nor on a box with no file of its own.
  rm -f "$_EGRESS_BOXES_DIR/cleat-test-12345678"
  printf '[egress]\nmode = off\n' > "$CLEAT_GLOBAL_CONFIG"
  run _egress_summary_row cleat-test-12345678
  [ ! -f "$TEST_TEMP/probes" ]
}

@test "egress notices: a fork's origin is its copy's, not the project's" {
  _summary_enforcing
  _summary_origin "https://github.com/o/r.git"
  mkdir -p "$TEST_TEMP/forkcopy/.git"
  printf '[remote "origin"]\n\turl = git@github.com:o/r.git\n' > "$TEST_TEMP/forkcopy/.git/config"
  _box_is_fork() { return 0; }
  _fork_dir() { printf '%s\n' "$TEST_TEMP/forkcopy"; }
  run _print_summary_block "cleat-test-12345678" "$TEST_TEMP/project"
  assert_output --partial "git over ssh cannot leave this box"
}

# ── The modes a session ends with ─────────────────────────────────────────
# The end of a session puts back the modes cleat read before it, never a
# `stty sane` of its own. A stand-in stty writes its arguments, one call a
# line. It answers -g with STTY_G (or fails as STTY_FAIL says). The terminal is
# a file of the test, so the bytes written to it are read back whole.
stty_standin() {                         # <modes for -g>
  STTY_G="$1"
  STTY_FAIL=""
  : > "$TEST_TEMP/stty"
  stty() {
    echo "$*" >> "$TEST_TEMP/stty"
    case "${1:-}" in
      -g) [ "$STTY_FAIL" != read ] || return 1; printf '%s\n' "$STTY_G" ;;
      sane) ;;
      *) [ "$STTY_FAIL" != put ] || return 1 ;;
    esac
    return 0
  }
  _TERM_DEV="$TEST_TEMP/tty"
  : > "$_TERM_DEV"
  _is_tty() { return 0; }
  _TERM_MODES=""
  _TERM_MODES_READ=0
}

RESET_BYTES=$'\033[?1049l\033[?2004l\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?25h\033[0m'

@test "terminal: the end of a session puts back the modes read before it and no stty sane" {
  stty_standin "500:5:bf:8a3b:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0"
  _restore_terminal save
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_line --index 0 "-g"
  assert_line --index 1 "500:5:bf:8a3b:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0"
  refute_output --partial "sane"
  # The escape sequences of the reset, byte for byte.
  run cat "$_TERM_DEV"
  assert_output "$RESET_BYTES"
  # The form of a BSD stty, put back as it was read.
  stty_standin "gfmt1:cflag=4b00:iflag=6b02:lflag=200005cb:oflag=3:discard=f:erase=7f:ispeed=9600:ospeed=9600"
  _restore_terminal save
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_line --index 1 "gfmt1:cflag=4b00:iflag=6b02:lflag=200005cb:oflag=3:discard=f:erase=7f:ispeed=9600:ospeed=9600"
  refute_output --partial "sane"
}

@test "terminal: with nothing read or nothing usable the end of a session runs stty sane" {
  stty_standin "500:5:bf"
  # Nothing read.
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_output "sane"
  run cat "$_TERM_DEV"
  assert_output "$RESET_BYTES"
  # A read that failed.
  stty_standin "500:5:bf"
  STTY_FAIL=read
  _restore_terminal save
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_line --index 1 "sane"
  # A read that gave what no stty writes.
  local junk
  for junk in "" "500:5 bf" "500;5" '$(id)' "500:5:bf"$'\n'"x"; do
    stty_standin "$junk"
    _restore_terminal save
    _restore_terminal
    run cat "$TEST_TEMP/stty"
    assert_line --index 1 "sane"
  done
  # Saved modes that stty refuses.
  stty_standin "500:5:bf"
  STTY_FAIL=put
  _restore_terminal save
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_line --index 1 "500:5:bf"
  assert_line --index 2 "sane"
}

@test "terminal: the modes are read once a process and never off a terminal" {
  stty_standin "500:5:bf"
  _restore_terminal save
  _restore_terminal save
  _restore_terminal save
  run grep -c -- "^-g$" "$TEST_TEMP/stty"
  assert_output "1"
  # Off a terminal nothing is read and nothing is put back.
  stty_standin "500:5:bf"
  _is_tty() { return 1; }
  _restore_terminal save
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_output ""
  run cat "$_TERM_DEV"
  assert_output ""
}

# A stand-in stty that keeps the terminal's state: -g answers it, -echo
# switches the echo off, echo and sane switch it on, a string of modes is put
# in place. One call a line in $TEST_TEMP/stty.
STTY_ON="500:5:bf:8a3b:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0"
STTY_OFF="500:5:bf:8a33:3:1c:7f:15:4:0:1:0:11:13:1a:0:12:f:17:16:0:0"
stty_modes_standin() {
  STTY_CUR="$STTY_ON"
  : > "$TEST_TEMP/stty"
  stty() {
    echo "$*" >> "$TEST_TEMP/stty"
    case "${1:-}" in
      -g) printf '%s\n' "$STTY_CUR" ;;
      -echo) STTY_CUR="$STTY_OFF" ;;
      echo|sane) STTY_CUR="$STTY_ON" ;;
      *) STTY_CUR="$1" ;;
    esac
    return 0
  }
  _TERM_DEV="$TEST_TEMP/tty"
  : > "$_TERM_DEV"
  _is_tty() { return 0; }
  _TERM_MODES=""
  _TERM_MODES_READ=0
  _UI_STTY=""
  _UI_ECHO_OFF=0
}

@test "terminal: a read of the modes while the kit has the echo off or a screen open reads nothing" {
  stty_modes_standin
  _ui_echo_off
  : > "$TEST_TEMP/stty"
  _restore_terminal save
  run cat "$TEST_TEMP/stty"
  assert_output ""
  assert_equal "$_TERM_MODES" ""
  # The refused read is not the one read of the process.
  assert_equal "$_TERM_MODES_READ" 0
  # With nothing read the end runs stty sane: a terminal that echoes.
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_output "sane"
  assert_equal "$STTY_CUR" "$STTY_ON"
  # The same under an open screen with the echo on.
  stty_modes_standin
  _UI_ON=1
  _restore_terminal save
  _UI_ON=0
  run cat "$TEST_TEMP/stty"
  assert_output ""
  assert_equal "$_TERM_MODES_READ" 0
}

@test "terminal: after a read refused under the kit's echo off a later read takes the modes" {
  stty_modes_standin
  _ui_echo_off
  _restore_terminal save
  _ui_echo_restore
  : > "$TEST_TEMP/stty"
  _restore_terminal save
  assert_equal "$_TERM_MODES" "$STTY_ON"
  assert_equal "$_TERM_MODES_READ" 1
  # The end puts back the modes with the echo on.
  _restore_terminal
  run cat "$TEST_TEMP/stty"
  assert_line --index 0 "-g"
  assert_line --index 1 "$STTY_ON"
  assert_equal "$STTY_CUR" "$STTY_ON"
}

@test "terminal: a screen whose questions read the modes under it leaves a terminal that echoes" {
  # A question or a drain under an open screen asks for the read. Whatever
  # the opener read, the end of the session never puts back the echo off.
  stty_modes_standin
  _ui_terminal() { return 0; }
  _ui_open egress > /dev/null
  _restore_terminal save
  _ui_close keep > /dev/null
  _restore_terminal
  assert_equal "$STTY_CUR" "$STTY_ON"
  run grep -c -- "^$STTY_OFF\$" "$TEST_TEMP/stty"
  assert_output "0"
}

@test "terminal: cleat status reads no modes of the terminal" {
  stty_standin "500:5:bf"
  mkdir -p "$TEST_TEMP/project"
  run cmd_status "$TEST_TEMP/project"
  assert_success
  run grep -c -- "^-g$" "$TEST_TEMP/stty"
  assert_output "0"
}

@test "terminal: the shell and the login read the modes before their exec and put them back after" {
  mkdir -p "$TEST_TEMP/project"
  local cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  _wait_for_coder_remap() { true; }
  _ensure_docker_access() { true; }
  _host_open_cmd() { echo ""; }
  stty_standin "500:5:bf"
  # The exec writes into the same list, so the order is read.
  printf '#!/bin/sh\necho exec >> "%s"\nexit 0\n' "$TEST_TEMP/stty" > "$TEST_TEMP/exec.sh"
  chmod +x "$TEST_TEMP/exec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/exec.sh"
  run cmd_shell "$TEST_TEMP/project"
  assert_success
  run grep -vx "size" "$TEST_TEMP/stty"
  assert_output "$(printf -- '-g\nexec\n500:5:bf')"
  stty_standin "500:5:bf"
  run cmd_login "$TEST_TEMP/project"
  run grep -vx "size" "$TEST_TEMP/stty"
  assert_output "$(printf -- '-g\nexec\n500:5:bf')"
}

# The same in a real terminal: bin/cleat walked in a pseudo-terminal into a
# session through the docker stub. The walk judges the terminal at the end
# against the modes the pty had before the program started. The walk waits
# for the end by polling it. Its bound is 60 s, not the driver's 20: the
# whole walk takes about 1 s on the machine of the rounds, while a WSL2
# runner of the fourth CI run of v1.7.0 still ran it 20 s on, stopped right
# after the launch summary. A program that still runs at 60 s hangs.
@test "terminal pty: a session walked in a terminal ends with the terminal as it found it" {
  _pty_setup
  pty_seed_news_seen
  PTYDRIVE_DEADLINE=60 run pty_walk 24x80 start -- exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "terminal pty: modes a person set before a session are still set after it" {
  _pty_setup
  pty_seed_news_seen
  # bash sets flow control off and an erase character of its own, runs
  # cleat, says what it finds after and puts the pty back as it was.
  PTY_CLI=bash
  run pty_walk 24x80 -c 'o="$(stty -g)"; stty -ixon erase "^H"; a="$(stty -g)"; "$0" start; b="$(stty -g)"; if [ "$a" = "$b" ]; then echo "MODES KEPT"; else echo "MODES CHANGED"; fi; case " $(stty -a | tr ";" " ") " in *" -ixon "*) echo "FLOW CONTROL OFF" ;; *) echo "FLOW CONTROL ON" ;; esac; stty "$o"' "$CLI" -- 'wait:FLOW CONTROL' exit
  assert_success
  run pty_frame end
  assert_output --partial "MODES KEPT"
  assert_output --partial "FLOW CONTROL OFF"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

# The first start after an update holds the release news for one key before
# the session. The hold switches the echo off and drains typed-ahead keys
# with it off, so no read of the modes may happen there: the end would put
# the echo off back and leave the shell deaf. No seed of the news, so it
# holds.
#
# The hold leaves line mode and comes back to it. A BSD terminal driver then
# sets PENDIN in the local flags by itself and keeps it until the terminal is
# next read. No program can clear it and cleat never writes it, so the walk
# compares the modes a person can set without that bit, two ways. stty -a
# names every flag and control character a person sets, one word a line
# (a BSD stty folds its lines by their length, which pendin changes) with
# the words pendin and -pendin left out. stty -g carries every bit, also
# those stty names nowhere, with the PENDIN bit of the local flags cleared
# (0x20000000 in the gfmt1 form of a BSD, 0x4000 in the fourth field of GNU
# stty).
@test "terminal pty: modes a person set survive the hold of the release news and a session" {
  _pty_setup
  PTY_CLI=bash
  run pty_walk 24x80 -c 'g() { n=0; for f in $(stty -g | tr ":" " "); do n=$((n + 1)); case "$f" in lflag=*) f="lflag=$(printf "%x" $((0x${f#lflag=} & ~0x20000000)))" ;; esac; if [ "$n" = 4 ] && [ "$f" = "${f#*=}" ]; then f="$(printf "%x" $((0x$f & ~0x4000)))"; fi; echo "$f"; done; }; m() { stty -a | tr " ;\t" "\n\n\n" | grep -v -x -e pendin -e -pendin -e ""; g; }; o="$(stty -g)"; stty -ixon erase "^H"; a="$(m)"; "$0" start; b="$(m)"; if [ "$a" = "$b" ]; then echo "MODES KEPT"; else echo "MODES CHANGED"; diff <(echo "$a") <(echo "$b") | grep "^[<>]" | tr "\n" " "; echo; fi; case " $(stty -a | tr ";" " ") " in *" -echo "*) echo "ECHO OFF" ;; *) echo "ECHO ON" ;; esac; case " $(stty -a | tr ";" " ") " in *" -ixon "*) echo "FLOW CONTROL OFF" ;; *) echo "FLOW CONTROL ON" ;; esac; stty "$o"' "$CLI" -- 'wait:any key' 'key:x' 'wait:FLOW CONTROL' exit
  assert_success
  # The hold was met (its step waited for it) and took its line away again.
  run pty_frame end
  assert_output --partial "New in v"
  assert_output --partial "Session ended"
  assert_output --partial "MODES KEPT"
  assert_output --partial "ECHO ON"
  assert_output --partial "FLOW CONTROL OFF"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "terminal pty: a session that dies with the terminal raw is still healed" {
  _pty_setup
  pty_seed_news_seen
  # The session's exec sets raw modes without echo and dies by a signal it
  # cannot catch, as a crashed program in the box would leave the terminal.
  printf '#!/bin/sh\ncase "$*" in *clip-daemon*) stty raw -echo </dev/tty; echo crashed >> "%s"; kill -KILL $$ ;; esac\nexit 0\n' "$TEST_TEMP/crash" > "$TEST_TEMP/exec.sh"
  chmod +x "$TEST_TEMP/exec.sh"
  export DOCKER_STUB_EXEC_SCRIPT="$TEST_TEMP/exec.sh"
  run pty_walk 24x80 start -- exit
  assert_success
  run cat "$TEST_TEMP/crash"
  assert_output "crashed"
  run pty_verdict
  assert_output --partial "terminal sane"
}

# ── What a box with a Claude folder of its own does not hold, by its settings ──

# Settings that name files at the root of the user's Claude folder, by every
# spelling of it.
_hp_settings() {                         # <jq object>
  mkdir -p "$HOME/.claude" "$TEST_TEMP/project"
  printf '%s\n' "$1" > "$HOME/.claude/settings.json"
}

_hp_plain() { sed $'s/\033\\[[0-9;]*m//g' <<< "$1"; }

# Exactly what the launch wrote about them.
_hp_rows() {
  _hp_plain "$1" | awk '/Your Claude settings name/ { p = 1; print; next } p && /^    (~|and [0-9])/ { print; next } { p = 0 }'
}

@test "own home: a launch that makes a box names the files of the Claude settings the box does not have" {
  pin_host_mac
  _hp_settings '{"statusLine":{"command":"bash ~/.claude/line.sh; $HOME/.claude/two.sh \"'"$HOME"'/.claude/three.sh\""},
    "apiKeyHelper":"~/.claude/line.sh","awsAuthRefresh":"${HOME}/.claude/four.sh","awsCredentialExport":"~/.claude/five.sh",
    "otelHeadersHelper":"~/.claude/skills/a.sh ~/.claude/agents/b ~/.claude/commands/c ~/.claude/plugins/d",
    "hooks":{"Stop":[{"hooks":[{"type":"command","command":"~/.claude/hook.sh"}]}]}}'
  mock_docker_images "cleat"
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run _hp_rows "$output"
  assert_output "  ▸ Your Claude settings name a file this box does not have:
    ~/.claude/line.sh
    ~/.claude/two.sh
    ~/.claude/three.sh
    and 2 more"
}

@test "own home: the note about the settings leaves out the four folders the box has and names a path once" {
  pin_host_mac
  _SETTINGS_SEEN='{"statusLine":{"command":"~/.claude/skills/a.sh ~/.claude/agents ~/.claude/commands/c ~/.claude/plugins/d"}}'
  run _note_settings_home_paths
  assert_success
  assert_output ""
  _SETTINGS_SEEN='{"statusLine":{"command":"~/.claude/x.sh|~/.claude/x.sh"},"apiKeyHelper":"$HOME/.claude/x.sh"}'
  run _note_settings_home_paths
  run _hp_plain "$output"
  assert_output "  ▸ Your Claude settings name a file this box does not have:
    ~/.claude/x.sh"
  # The home folder in quotes of its own is the home folder too.
  _SETTINGS_SEEN='{"statusLine":{"command":"\"$HOME\"/.claude/q.sh && \"${HOME}\"/.claude/r.sh"}}'
  run _note_settings_home_paths
  run _hp_plain "$output"
  assert_output "  ▸ Your Claude settings name a file this box does not have:
    ~/.claude/q.sh
    ~/.claude/r.sh"
  # What Cleat puts into the folder of the box is there.
  local f names=""
  for f in settings.json CLAUDE.md history.jsonl $_CLAUDE_INSTR_FILES rules/a.sh output-styles/b.md; do names+="~/.claude/$f "; done
  _SETTINGS_SEEN="{\"statusLine\":{\"command\":\"cat $names\"}}"
  run _note_settings_home_paths
  assert_output ""
  # A name that only begins like one of them is not, nor is a folder the box
  # gets empty.
  _SETTINGS_SEEN='{"statusLine":{"command":"~/.claude/settings.json.bak ~/.claude/local/x ~/.claude/hooks/y"}}'
  run _note_settings_home_paths
  run _hp_plain "$output"
  assert_output "  ▸ Your Claude settings name a file this box does not have:
    ~/.claude/settings.json.bak
    ~/.claude/local/x
    ~/.claude/hooks/y"
  # Nothing at the folder itself and no other home's folder.
  _SETTINGS_SEEN='{"statusLine":{"command":"ls ~/.claude/ /opt/.claude/x.sh"}}'
  run _note_settings_home_paths
  assert_output ""
}

@test "own home: a path of the settings is made safe and cut to the line" {
  pin_host_mac
  local long
  long="$(printf '%070d' 7)"
  _SETTINGS_SEEN='{"statusLine":{"command":"~/.claude/a\u001b[31mb\\c.sh ~/.claude/'"$long"'"}}'
  run _note_settings_home_paths
  assert_success
  refute_output --partial $'\033[31m'
  run _hp_plain "$output"
  assert_line --index 1 '    ~/.claude/a[31mb\c.sh'
  assert_line --index 2 "    ~/.claude/${long:0:62}…"
  # A value of another kind and a text that is no settings say nothing.
  for _SETTINGS_SEEN in '{"statusLine":7,"apiKeyHelper":["~/.claude/x"]}' '[]' 'x' ''; do
    run _note_settings_home_paths
    assert_success
    assert_output ""
  done
}

@test "own home: on Linux nothing is said about the files the settings name" {
  pin_box_linux
  _hp_settings '{"statusLine":{"command":"~/.claude/line.sh"}}'
  mock_docker_images "cleat"
  mock_docker_ps ""
  mock_docker_ps_a ""
  run cmd_run "$TEST_TEMP/project"
  assert_success
  refute_output --partial "Your Claude settings name"
}

# What a launch writes and nothing a session does. The box of the project is
# there after it.
_hp_launch() {                           # <verb>
  exec_claude() { echo "SESSION"; }
  _print_summary_block() { true; }
  run "$1" "$TEST_TEMP/project"
}

@test "own home: the note about the settings comes with the launch that makes the box and with no later one" {
  pin_host_mac
  _hp_settings '{"statusLine":{"command":"~/.claude/line.sh"}}'
  mock_docker_images "cleat"
  local v cname
  cname="$(container_name_for "$TEST_TEMP/project")"
  # Each verb that ends in a create says it once.
  for v in cmd_run cmd_start; do
    mock_docker_ps ""
    mock_docker_ps_a ""
    _hp_launch "$v"
    run grep -c "Your Claude settings name" <<< "$output"
    assert_output "1"
  done
  # The box is there: a start, a resume and a second session say nothing.
  mock_docker_ps_a "$cname"
  mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' '/workspace\n/home/coder/.claude/settings.json'
  for v in cmd_start cmd_resume cmd_claude; do
    mock_docker_ps ""
    if [ "$v" = cmd_claude ]; then mock_docker_ps "$cname"; fi
    _hp_launch "$v"
    assert_output --partial "SESSION"
    refute_output --partial "Your Claude settings name"
  done
}

@test "own home: the note about the settings stands before the first line of [setup]" {
  pin_host_mac
  _hp_settings '{"statusLine":{"command":"~/.claude/line.sh"}}'
  mock_docker_images "cleat"
  mock_docker_ps ""
  mock_docker_ps_a ""
  _maybe_run_setup() { echo "SETUP"; }
  run cmd_run "$TEST_TEMP/project"
  assert_success
  run _hp_plain "$output"
  assert_output --partial "    ~/.claude/line.sh
SETUP"
}

# ── The words about the login, on each host ──

@test "own home: cleat status says which login a box uses" {
  local cname old='/workspace\n/home/coder/.claude' own='/workspace\n/home/coder/.claude/settings.json'
  local tok='{"claudeAiOauth":{"accessToken":"a","refreshToken":"r","expiresAt":1}}'
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude" "$CLEAT_LOGIN_DIR"
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  # A box of its own folder reads the login folder and nothing of the host's.
  pin_host_mac
  mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' "$own"
  printf '%s\n' "$tok" > "$HOME/.claude/.credentials.json"
  mkdir -p "$CLEAT_STATE_DIR"
  : > "$CLEAT_STATE_DIR/login-copied"
  run cmd_status "$TEST_TEMP/project"
  run _hp_plain "$output"
  refute_output --partial "logged in ("
  printf '%s\n' "$tok" > "$CLEAT_LOGIN_DIR/.credentials.json"
  run cmd_status "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  Auth:      ● logged in (the login your boxes share)"
  # An old box still uses the one in the Claude folder.
  _BOX_HOME_OF=""
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' "$old"
  rm -f "$CLEAT_LOGIN_DIR/.credentials.json"
  run cmd_status "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  Auth:      ● logged in (via ~/.claude)"
  # And so does every box on Linux.
  _BOX_HOME_OF=""
  pin_box_linux
  run cmd_status "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  Auth:      ● logged in (via ~/.claude)"
}

@test "own home: cleat login says whose login it saved" {
  local cname old='/workspace\n/home/coder/.claude' own='/workspace\n/home/coder/.claude/settings.json'
  mkdir -p "$TEST_TEMP/project" "$HOME/.claude"
  cname="$(container_name_for "$TEST_TEMP/project")"
  mock_docker_images "cleat"
  mock_docker_ps "$cname"
  mock_docker_ps_a "$cname"
  pin_host_mac
  mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' "$own"
  run cmd_login "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  ✔ Auth saved. Every box not pinned to an account shares this login."
  _BOX_HOME_OF=""
  rm -rf "$DOCKER_MOCK_DIR/inspect"
  mock_docker_inspect_field "$cname" '{{range .Mounts}}{{.Destination}}{{"\n"}}{{end}}' "$old"
  run cmd_login "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  ✔ Auth saved to ~/.claude, the shared login of every box not pinned to an account."
  _BOX_HOME_OF=""
  pin_box_linux
  run cmd_login "$TEST_TEMP/project"
  run _hp_plain "$output"
  assert_line "  ✔ Auth saved to ~/.claude, the shared login of every box not pinned to an account."
}

# ── The marks of a box of an older Cleat ────────────────────────────────────

# The box main of the project in <state>, made <old|own>, a box named side
# that is old and runs and one of another project that is old and stopped.
_mk_setup() {                            # <state> <old|own>
  pin_host_mac
  use_box_engine
  mkdir -p "$TEST_TEMP/project"
  main="$(container_name_for "$TEST_TEMP/project" main)"
  side="$(container_name_for "$TEST_TEMP/project" side)"
  rm -rf "${BOX_ENGINE:?}/boxes"
  engine_box "$main" "$1" "$2"
  engine_box "$side" running old
  echo side > "$BOX_ENGINE/boxes/$side/box"
  engine_box cleat-other-0a0a0a0a exited old
  printf '%s\n' "$TEST_TEMP/project" | tee "$BOX_ENGINE/boxes/$main/project" > "$BOX_ENGINE/boxes/$side/project"
  _BOX=main
  _OLD_BOXES_READ=""
  _BOX_HOME_OF=""
  _daemon_up() { return 0; }
  : > "$DOCKER_CALLS"
}

_mk_plain() { sed $'s/\033\\[[0-9;]*m//g' <<< "$output"; }

@test "old box marks: cleat status names the box and every row of the list" {
  local main side
  _mk_setup running old
  run cmd_status "$TEST_TEMP/project"
  assert_success
  assert_output --partial "$(printf '%b' "${AMBER}●${RESET} old: this box needs a recreate")"
  assert_output --partial "$(printf '%b' "${DIM}running${RESET} ${AMBER}needs a recreate${RESET}")"
  run _mk_plain
  assert_output --partial "  Mounts:    ● old: this box needs a recreate
             End its sessions and stop it. Its next start makes it again:
             cleat stop"
  assert_line "    ● main running needs a recreate"
  assert_line "    ● side running needs a recreate"
  # The command names a box that is not main.
  _BOX=side
  _BOX_HOME_OF=""
  run cmd_status "$TEST_TEMP/project"
  run _mk_plain
  assert_line "             cleat stop side"
  _mk_setup exited old
  run cmd_status "$TEST_TEMP/project"
  run _mk_plain
  assert_output --partial "  Mounts:    ● old: this box needs a recreate
             Its next start makes it again."
  refute_output --partial "End its sessions"
  assert_line "    ● main stopped needs a recreate"
  _mk_setup running own
  run cmd_status "$TEST_TEMP/project"
  run _mk_plain
  refute_output --partial "Mounts:"
  assert_line "    ● main running"
  assert_line "    ● side running needs a recreate"
}

@test "old box marks: cleat status says so when Docker does not say how the box was made" {
  local main side
  _mk_setup running old
  : > "$BOX_ENGINE/fail-inspect"
  run cmd_status "$TEST_TEMP/project"
  assert_success
  run _mk_plain
  assert_line "  Mounts:    ○ unknown: Docker did not answer"
  refute_output --partial "old: this box"
}

@test "old box marks: cleat ps says under each row what an old box needs" {
  local main side
  _mk_setup running own
  run cmd_ps
  assert_success
  run _mk_plain
  assert_output --partial "    ● $side  [box: side]
      Up 2 hours
      $TEST_TEMP/project
      needs a recreate: stop it and its next start makes it again"
  assert_output --partial "    ● cleat-other-0a0a0a0a
      Exited (0) 2 hours ago
      its next start makes it again"
  run grep -c "makes it again" <<< "$output"
  assert_output "2"
  run grep -c "volume=/home/coder/.claude" "$DOCKER_CALLS"
  assert_output "1"
}
