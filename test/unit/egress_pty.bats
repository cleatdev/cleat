#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# THE EGRESS EDITOR IN A REAL TERMINAL
#
# Every test here runs bin/cleat as a program (never sourced) inside a pty,
# sends it real key bytes and asserts on the screen a person would see, then
# on the bytes of the file it saved. The sourced tests in egress_ui.bats call
# the editor's functions with canned keys. They cannot see the terminal:
# where a frame is drawn and what it leaves in the scrollback, echo, the
# cursor, a resize signal, an escape sequence that arrives in two reads, what
# is left behind after Ctrl-C.
#
# The editor is drawn in place under the command line: one blank line, then
# its frame, redrawn from its own first line on every key. A walk starts on
# the window's first row, so row 1 is that blank line and the title is row 2.
#
# test/pty/ptydrive.py drives the pty and resolves the output into a screen
# grid. A walk waits for a whole frame or for a text, never for a fixed time.
# test/pty/pty.bash holds the helpers and test/pty/README.md the how-to.
#
# The docker stub answers no engine probe, so on every host the editor shows
# its amber engine line and its smallest window is 23 rows. One test uses a
# copy with the engine check passing to walk the true 22 row minimum.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"

setup() {
  _common_setup
  _pty_setup
}

teardown() {
  _common_teardown
}

# ── The front screen, every box ─────────────────────────────────────────────

@test "egress pty: the front screen opens on No limits with every row, its pane and the On save line" {
  run pty_walk 24x80 egress -- frame snap:front key:q exit
  assert_success
  # On the shell's own screen, under one blank line.
  run pty_screen front
  assert_output "main 24x80"
  run pty_cursor front
  assert_output --partial "hidden"
  run pty_row front 1
  assert_output ""
  run pty_row front 2
  assert_output "  Cleat egress (what every box may reach)"
  run pty_frame front
  assert_line --index 0 "  Cleat egress (what every box may reach)"
  assert_line --index 1 "  Claude Code's own 5 hosts are always allowed."
  assert_line --index 2 --partial "  ! A caged box will not start on this engine:"
  assert_line --index 3 "  ▸ ● No limits           any site, nothing blocked                       now"
  assert_line --index 4 "    ○ Development tools   GitHub, npm, PyPI, apt and the usual registries"
  assert_line --index 5 "    ○ Claude only         nothing but Claude Code itself"
  assert_line --index 6 "    ○ Custom              pick services and sites yourself"
  assert_line --index 7 "    Boxes reach any site on any port, as before."
  assert_line --index 8 "    Nothing is blocked and nothing is logged."
  assert_line --index 9 "  On save: no control for new boxes"
  assert_line --index 10 "  ↑/↓ move  ⏎ save  q cancel"
  # The chosen row's mark is green, the mark of what is saved is dim and the
  # engine line is amber.
  run pty_styles front 6
  assert_line "r6 c5-5 [fg=green] ●"
  assert_line "r6 c75-77 [dim] now"
  run pty_styles front 4
  assert_output --partial "[fg=214] ! A caged box"
  # After q the frame stays in the scrollback, as cleat config's does: its
  # sixteen lines, one blank line, the closing line and the cursor under it.
  run pty_frame end
  assert_line --index 0 "  Cleat egress (what every box may reach)"
  assert_line --index 10 "  ↑/↓ move  ⏎ save  q cancel"
  assert_line --index 11 "  ▸ Cancelled."
  run pty_row end 17
  assert_output "  ↑/↓ move  ⏎ save  q cancel"
  run pty_row end 18
  assert_output ""
  run pty_row end 19
  assert_output "  ▸ Cancelled."
  run pty_cursor end
  assert_output "20 1 shown"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: each row of the front screen shows its own pane, legend and On save line" {
  run pty_walk 24x80 egress -- frame "press:<DOWN>" snap:dev "press:<DOWN>" snap:claude "press:<DOWN>" snap:custom "press:<DOWN>" snap:bottom key:q exit
  assert_success
  run pty_frame dev
  assert_line "    ○ No limits           any site, nothing blocked                       now"
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  assert_line "    Boxes reach GitHub, GitLab, npm, PyPI, apt and the"
  assert_line "    other everyday tools over HTTPS. Nothing else."
  assert_line "    ! Not a wall for data: a token in the box can still"
  assert_line "      push through them."
  assert_line "  On save: 49 hosts allowed, was no control"
  assert_line "  ↑/↓ move  → open  ⏎ save  q cancel"
  run pty_frame claude
  assert_line "  ▸ ● Claude only         nothing but Claude Code itself"
  assert_line "    Boxes reach Claude Code's own service and nothing"
  assert_line "    else. No git push, no npm install, no downloads."
  assert_line "    Web search still works. It runs on Anthropic's side."
  assert_line "  On save: 5 hosts allowed, was no control"
  assert_line "  ↑/↓ move  → open  ⏎ save  q cancel"
  run pty_frame custom
  assert_line "  ▸ ● Custom              pick services and sites yourself"
  assert_line "    Pick services by group and add sites of your own."
  assert_line "    Nothing picked yet."
  assert_line "  On save: 5 hosts allowed, was no control"
  assert_line "  ↑/↓ move  ⏎ open  q cancel"
  # The last row is the end: one more down moves nothing. The mark of what
  # is saved never left No limits.
  run pty_row bottom 9
  assert_output "  ▸ ● Custom              pick services and sites yourself"
  run pty_row bottom 6
  assert_output "    ○ No limits           any site, nothing blocked                       now"
}

@test "egress pty: enter on Development tools saves the file the screen promised and status agrees" {
  run pty_walk 24x80 egress -- frame "press:<DOWN>" snap:dev "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame dev
  assert_line "  On save: 49 hosts allowed, was no control"
  run pty_frame review
  assert_line "  Save what every box may reach?"
  assert_line "    Choice    Development tools"
  assert_line "    Mode      strict, only the hosts ticked"
  assert_line "    Added     17 services and 6 hosts (the Development tools set)"
  assert_line "    Allowed   49 hosts, HTTPS only. Was no control."
  assert_line "    Save? [Y/n]"
  # The review took the frame's place: its own blank line is the one the
  # editor opened with and nothing of the frame is left under the question.
  run pty_row review 1
  assert_output ""
  run pty_row review 2
  assert_output "  Save what every box may reach?"
  refute_line --partial "Cleat egress"
  refute_line --partial "On save:"
  # The question is typed at, so the cursor is back and sits after it.
  run pty_cursor review
  assert_output "15 17 shown"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # The saved lines stand directly under the answer and the review stays
  # above them in the scrollback.
  run pty_frame end
  assert_line --index 0 "  Save what every box may reach?"
  # The Enter took the default: the kit wrote it after the bracket.
  run pty_row end 15
  assert_output "    Save? [Y/n] yes"
  run pty_row end 16
  # The path with ~ for the home directory under every bash. Until
  # 2026-11-15 bash 3.2 printed it so and later shells printed it whole.
  assert_output "  ✔ Saved to ~/.config/cleat/config"
  run pty_frame end
  # The stub's engine is one cleat has not validated, so the save says what
  # that means, folded so that an 80 column window wraps nothing.
  assert_line "    Saved. Boxes on this machine will refuse to start until you switch engine"
  assert_line --regexp '^    or run cleat egress off\. Validated: .*\.$'
  run pty_fits end
  assert_output "fits"
  run cat "$GLOBAL"
  assert_output "$(pty_dev_lines)"
  run pty_cleat egress status
  assert_success
  assert_line --partial "Mode:      strict"
  assert_line "  Allowed:   49 hosts, port 443 only"
}

@test "egress pty: enter on Claude only saves a bare strict policy and status agrees" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN>" snap:claude "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:y<ENTER>" exit
  assert_success
  run pty_frame claude
  assert_line "  On save: 5 hosts allowed, was no control"
  run pty_frame review
  assert_line "    Choice    Claude only"
  assert_line "    Allowed   5 hosts, HTTPS only. Was no control."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '[egress]\nmode = strict')"
  run pty_cleat egress status
  assert_line "  Allowed:   5 hosts, port 443 only"
}

@test "egress pty: enter on No limits with no policy on disk writes no file" {
  local before
  before="$(pty_home_sum)"
  run pty_walk 24x80 egress -- frame "key:<ENTER>" exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_frame end
  assert_line --index 0 "  Cleat egress (what every box may reach)"
  assert_line --index 11 "  ▸ Nothing to save."
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: No limits over a strict policy is never one enter from saved" {
  local PTY_SHAPE=linux
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # Enter on the row, enter at the page break, enter at the question: the
  # question is a default no, so three enters write nothing.
  run pty_walk 24x80 egress -- frame "press:<UP><UP><UP>" snap:nolimits "key:<ENTER>" "wait:More below: any key goes on, q goes back." snap:page "key:<ENTER>" "wait:Turn egress control off for every new box? [y/N]" "key:<ENTER>" frame snap:back key:q exit
  assert_success
  run pty_frame nolimits
  assert_line "  ▸ ● No limits           any site, nothing blocked"
  assert_line "    ○ Custom              pick services and sites yourself                now"
  # No limits is not what is saved here, so its pane does not say as before.
  assert_line "    Boxes reach any site on any port."
  assert_line "  On save: no control for new boxes"
  run pty_frame page
  assert_line "    Choice    No limits"
  assert_line "  ! Nothing is limited with the mode off."
  assert_line "    The 2 services and 1 site ticked are not enforced."
  run pty_frame back
  assert_line "  Not saved. Your changes are still here."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  # A typed yes is what turns it off. The lists stay in the file.
  run pty_walk 40x120 egress -- frame "press:<UP><UP><UP>" "key:<ENTER>" "wait:Turn egress control off for every new box? [y/N]" "key:y<ENTER>" exit
  assert_success
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = off" "pack = github" "pack = npm" "allow = docs.rs")"
  run pty_cleat egress status
  assert_line --partial "Egress control is off for this box"
}

@test "egress pty: the editor opens on the row the saved file amounts to" {
  pty_dev_lines > "$GLOBAL"
  run pty_walk 24x80 egress -- frame snap:open key:q exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries now"
  assert_line "  On save: 49 hosts allowed"
  pty_policy "$GLOBAL" "mode = strict"
  run pty_walk 24x80 egress -- frame snap:open key:q exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Claude only         nothing but Claude Code itself                  now"
  assert_line "  On save: 5 hosts allowed"
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  run pty_walk 24x80 egress -- frame snap:open key:q exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  assert_line "    Holds: 2 services and 1 site."
  assert_line "  On save: 11 hosts allowed"
}

@test "egress pty: on a mode = open file enter on its own row keeps it, Custom is a list in force and saving it ends open" {
  local before
  pty_policy "$GLOBAL" "mode = open" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # The editor opens on the row for what is saved. Enter there has nothing
  # to save and the file keeps its bytes.
  run pty_walk 24x80 egress -- frame snap:front "key:<ENTER>" exit
  assert_success
  # Decided while the frame still stands: it stays, with one blank line and
  # the closing line under it, as after a cancel. No review took its place.
  run pty_frame end
  assert_line --index 0 "  Cleat egress (what every box may reach)"
  assert_line "  ▸ ● Any site, logged    set by cleat egress open --always               now"
  refute_line --partial "Save what every box may reach?"
  run pty_row end 18
  assert_output "  ↑/↓ move  ⏎ save  q cancel"
  run pty_row end 19
  assert_output ""
  run pty_row end 20
  assert_output "  ▸ Nothing to save."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame snap:open "press:<DOWN><DOWN><DOWN>" snap:custom "press:<ENTER>" snap:list "press:<SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Any site, logged    set by cleat egress open --always               now"
  assert_line "    Saving keeps it. Saving another row ends it."
  assert_line "  On save: keeps open, any host for every box"
  run pty_frame custom
  assert_line "  ▸ ● Custom              pick services and sites yourself"
  assert_line "  On save: 7 hosts allowed, was any host"
  run pty_row list 6
  assert_output "    Mode    strict     (only the hosts ticked below)"
  run pty_frame review
  assert_line "    Choice    Custom"
  assert_line "    Mode      strict, only the hosts ticked"
  assert_line "    Allowed   20 hosts, HTTPS only. Was any host, each one logged."
  run cat "$GLOBAL"
  assert_line --index 1 "mode = strict"
  run pty_cleat egress status
  assert_line "  Allowed:   20 hosts, port 443 only"
}

# ── The front screen, one box ───────────────────────────────────────────────

@test "egress pty: a box opens on Same as every box with two rows and their panes, or on Custom when its own file says off" {
  run pty_walk 24x80 egress main -- frame snap:same "press:<DOWN>" snap:custom "press:<DOWN>" snap:bottom key:q exit
  assert_success
  run pty_frame same
  assert_line --index 0 "  Cleat egress (what box main may reach)"
  assert_line --index 3 "  ▸ ● Same as every box   follow what every box may reach                 now"
  assert_line --index 4 "    ○ Custom              pick services and sites yourself"
  assert_line --index 5 "    This box follows what every box may reach."
  assert_line --index 6 "    Today that is: No limits."
  assert_line --index 7 "  On save: no control, every box is off"
  assert_line --index 8 "  ↑/↓ move  ⏎ save  q cancel"
  run pty_frame custom
  assert_line "  ▸ ● Custom              pick services and sites yourself"
  assert_line "    Nothing picked yet."
  assert_line "    A list here limits this box alone."
  assert_line "    Every other box stays unlimited."
  assert_line "  ↑/↓ move  ⏎ open  q cancel"
  run pty_row bottom 7
  assert_output "  ▸ ● Custom              pick services and sites yourself"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # A box whose own file turns the control off is neither a list nor what
  # every box has. The mark of what is saved sits on Custom and the pane
  # says the box has no limits.
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  pty_policy "$BOX_FILE" "mode = off"
  run pty_walk 24x80 egress main -- frame snap:off key:q exit
  assert_success
  run pty_frame off
  assert_line "    ○ Same as every box   follow what every box may reach"
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  assert_line "    This box has no limits today: its mode is off."
  assert_line "  On save: no control, any host"
}

@test "egress pty: Custom for a box under no limits saves a list in force for that box alone" {
  run pty_walk 24x80 egress main -- frame "press:<DOWN><ENTER>" snap:list "press:<SPACE>" snap:ticked "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_row list 6
  assert_output "    Mode    strict     (only the hosts ticked below)"
  run pty_frame ticked
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "  On save: 18 hosts allowed, was no control"
  run pty_frame review
  assert_line "  Save what box main may reach?"
  assert_line "    Mode      strict, only the hosts ticked"
  assert_line "    Allowed   18 hosts, HTTPS only. Was no control."
  assert_line "  ! This box will be limited to its own list."
  assert_line "    Every other box stays unlimited."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$BOX_FILE"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "pack = atlassian" "pack = azure-devops" "pack = github" "pack = github-raw" "pack = gitlab")"
  run test -e "$GLOBAL"
  assert_failure
  run pty_cleat egress status main
  assert_line --partial "Mode:      strict"
  assert_line "  Allowed:   18 hosts, port 443 only"
}

@test "egress pty: a box under a strict policy adds to what every box has and Same as every box gives up what it turned off" {
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  run pty_walk 24x80 egress main -- frame snap:same "press:<DOWN><ENTER>" snap:list "press:<DOWN><SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame same
  assert_line "  ▸ ● Same as every box   follow what every box may reach                 now"
  assert_line "    Today that is: a list of 11 hosts."
  assert_line "  On save: 11 hosts allowed"
  run pty_frame list
  assert_line "    Mode    inherit    (same as every box: strict)"
  assert_line "  ▸ [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    1 of 5"
  run pty_frame review
  assert_line "    Mode      inherit, same as every box: strict"
  assert_line "    Added     pypi, go, rust, ruby, maven, dotnet and astral"
  assert_line "    Allowed   28 hosts, HTTPS only. Was 11."
  run cat "$BOX_FILE"
  assert_output "$(printf '%s\n' "[egress]" "pack = astral" "pack = dotnet" "pack = go" "pack = maven" "pack = pypi" "pack = ruby" "pack = rust")"
  run pty_cleat egress status main
  assert_line "  Allowed:   28 hosts, port 443 only"
  # A box that had turned npm off (the block of its one host) and blocked a
  # host of its own: Same as every box turns npm back on and keeps the block.
  pty_policy "$BOX_FILE" "deny = registry.npmjs.org" "deny = x.example.com"
  run pty_walk 24x80 egress main -- frame snap:open "press:<UP>" snap:same "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  assert_line "    1 host you blocked stays blocked."
  assert_line "  On save: 10 hosts allowed"
  run pty_frame same
  assert_line "  ▸ ● Same as every box   follow what every box may reach"
  assert_line "  On save: 11 hosts allowed, was 10"
  run pty_frame review
  assert_line "    Choice    Same as every box"
  assert_line "    Added     npm, back on for this box"
  run cat "$BOX_FILE"
  assert_output "$(printf '%s\n' "[egress]" "deny = x.example.com")"
  run pty_cleat egress status main
  assert_line "  Allowed:   11 hosts, port 443 only"
}

# ── Custom: groups, services, hosts ─────────────────────────────────────────

@test "egress pty: the Custom list opens on its first group and the left arrow goes back without turning the mode" {
  # The review's high finding: right then left on Development tools used to
  # land on the Mode row and turn it to off, one default yes from saved.
  run pty_walk 24x80 egress -- frame "press:<DOWN><RIGHT>" snap:list "press:<LEFT>" snap:back "press:<RIGHT><UP><UP>" snap:moderow "press:<LEFT>" snap:back2 "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame list
  assert_line "    Mode    strict     (only the hosts ticked below)"
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "  ↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"
  run pty_frame back
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  assert_line "  On save: 49 hosts allowed, was no control"
  # On the Mode row itself the left arrow still goes back and the ring has
  # not moved: only the right arrow turns it.
  run pty_frame moderow
  assert_line "  ▸ Mode    strict ›   (only the hosts ticked below)"
  assert_line "  ↑/↓ move  → change  ⏎ save  esc back  q cancel"
  run pty_frame back2
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  assert_line "  On save: 49 hosts allowed, was no control"
  run pty_frame review
  assert_line "    Choice    Development tools"
  assert_line "    Mode      strict, only the hosts ticked"
  run cat "$GLOBAL"
  assert_output "$(pty_dev_lines)"
}

@test "egress pty: space ticks a whole group on and off" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER>" snap:empty "press:<SPACE>" snap:on "press:<SPACE>" snap:off "press:<DOWN><SPACE>" snap:packages key:q exit
  assert_success
  run pty_frame empty
  assert_line "  ▸ [·] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "    0 of 5 on. → picks them one by one."
  assert_line "  On save: 5 hosts allowed, was no control"
  run pty_frame on
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "    5 of 5 on. → picks them one by one."
  assert_line "    ! Anyone can publish there. A token in the box"
  assert_line "  On save: 18 hosts allowed, was no control"
  run pty_frame off
  assert_line "  ▸ [·] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "  On save: 5 hosts allowed, was no control"
  run pty_frame packages
  assert_line "    [·] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "  ▸ [✔] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     8 of 8"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: a group opens by the arrow, one service unticked leaves it partly on and Esc comes back to it" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><DOWN><SPACE><RIGHT>" snap:inside "press:<DOWN><DOWN><SPACE>" snap:unticked "press:<ESC>" snap:groups "press:<ESC>" snap:front "key:<ENTER>" frame "key:<ENTER>" "wait:Save? [Y/n]" "key:<ENTER>" exit
  assert_success
  run pty_frame inside
  assert_line "  Package registries (space toggles)                                  1-5 of 8"
  assert_line "  ▸ [✔] npm               npm, pnpm and yarn"
  assert_line "  ↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"
  run pty_frame unticked
  assert_line "    [✔] npm               npm, pnpm and yarn"
  assert_line "  ▸ [·] go                go get and go mod"
  assert_line "  On save: 20 hosts allowed, was no control"
  # Esc steps out one level at a time: to the groups with the cursor on the
  # group it left, then to the front screen with Custom holding the edit.
  run pty_frame groups
  assert_line "  ▸ [-] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     7 of 8"
  assert_line "    7 of 8 on. → picks them one by one."
  run pty_frame front
  assert_line "  ▸ ● Custom              pick services and sites yourself"
  assert_line "    Holds: 7 services. Not saved yet."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "pack = astral" "pack = dotnet" "pack = maven" "pack = npm" "pack = pypi" "pack = ruby" "pack = rust")"
}

@test "egress pty: unticking a group takes its own sites with it and status no longer lists them" {
  # Development tools allows three GitHub download hosts by name. They belong
  # to Code hosting, so they go when the group goes.
  run pty_walk 34x80 egress -- frame "press:<DOWN><RIGHT>" snap:dev "press:<SPACE>" snap:off "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame dev
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "    5 of 5 on and 3 sites. → picks them one by one."
  assert_line "    [✔] objects.githubusercontent.com                   ! anyone can upload"
  run pty_frame off
  assert_line "  ▸ [·] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "    0 of 5 on. → picks them one by one."
  assert_line "  On save: 33 hosts allowed, was no control"
  refute_line --partial "[✔] objects.githubusercontent.com"
  run pty_frame review
  assert_line "    Allowed   33 hosts, HTTPS only. Was no control."
  run cat "$GLOBAL"
  refute_output --partial "githubusercontent.com"
  assert_line "allow = nodejs.org"
  run pty_cleat egress status
  assert_line "  Allowed:   33 hosts, port 443 only"
  refute_output --partial "objects.githubusercontent.com"
}

@test "egress pty: one site of a group ticked on its own shows the group partly on and is saved as an allow line" {
  run pty_walk 34x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><RIGHT><DOWN>" snap:service "press:<RIGHT>" snap:hosts "press:<SPACE>" snap:ticked "press:<LEFT>" snap:back "press:<ESC>" snap:groups "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame service
  assert_line "  ▸ [·] github-objects    LFS and release downloads     ! anyone can upload"
  assert_line "    No host is on until you pick one: right arrow."
  assert_line "  ↑/↓ move  → open  ⏎ save  esc back  q cancel"
  run pty_frame hosts
  assert_line "  github-objects (LFS and release downloads)"
  assert_line "  ▸ [·] objects.githubusercontent.com           ! anyone can upload"
  assert_line "    ! Anyone can upload here. Data can leave through it."
  assert_line "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  run pty_frame ticked
  assert_line "  ▸ [✔] objects.githubusercontent.com           ! anyone can upload"
  assert_line "    [·] release-assets.githubusercontent.com    ! anyone can upload"
  assert_line "  On save: 6 hosts allowed, was no control"
  # The left arrow comes back to the service. The service and its group both
  # read partly on with not one whole service ticked.
  run pty_frame back
  assert_line "  ▸ [-] github-objects    LFS and release downloads     ! anyone can upload"
  assert_line "    1 of 3 hosts on: right arrow."
  run pty_frame groups
  assert_line "  ▸ [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    0 of 5"
  assert_line "    0 of 5 on and 1 site. → picks them one by one."
  run pty_frame review
  assert_line "    Added     objects.githubusercontent.com"
  assert_line "  ! Anyone can upload to objects.githubusercontent.com."
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "allow = objects.githubusercontent.com")"
  run pty_cleat egress status
  assert_line "  Allowed:   6 hosts, port 443 only"
}

@test "egress pty: find narrows the list to matching services and Esc brings the groups back" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" snap:row "key:<SPACE>" "wait:Find a service >" "key:git" "wait:Find a service > git" snap:typing "key:<ENTER>" frame snap:found "press:<SPACE>" snap:ticked "press:<ESC>" snap:groups key:q exit
  assert_success
  run pty_frame row
  assert_line "  ▸ [/] Find a service"
  assert_line "  ↑/↓ move  space find a service  ⏎ save  esc back  q cancel"
  # What is typed shows on the last line of the frame, with the cursor after it.
  run pty_frame typing
  assert_line "    An empty line shows the groups again. Esc goes back."
  assert_line "  Find a service > git"
  # The frame is 23 lines under the blank line, so its last line is row 24.
  run pty_cursor typing
  assert_output "24 23 shown"
  run pty_frame found
  assert_line "  Services matching \"git\" (space toggles)                              4 of 26"
  assert_line "  ▸ [·] github            git, gh and tarballs"
  assert_line "    [·] gitlab            git and the GitLab API"
  refute_line --partial "Package registries"
  run pty_frame ticked
  assert_line "  ▸ [✔] github            git, gh and tarballs"
  assert_line "  On save: 9 hosts allowed, was no control"
  run pty_frame groups
  assert_line "  Services (space toggles, → opens)"
  assert_line "    [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    1 of 5"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: Backspace and Ctrl-U take typed text off the field's row and leave nothing of it behind" {
  # After a key only the field's row is written again, erased first. Without
  # the erase a line that got shorter kept its old end on the screen: github
  # less three characters still read github with the cursor after git.
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" "key:<SPACE>" "at:Find a service >" "key:github" "at:Find a service > github" "key:<BS><BS><BS>" "at:Find a service > git" asks snap:shorter "key:<CTRL-U>" "at:Find a service >" asks snap:cleared "key:lab" "at:Find a service > lab" "key:<ENTER>" frame snap:found "press:<ESC>" key:q exit
  assert_success
  run pty_frame shorter
  assert_line "  Find a service > git"
  run pty_cursor shorter
  assert_output "24 23 shown"
  run pty_frame cleared
  assert_line "  Find a service >"
  run pty_cursor cleared
  assert_output "24 20 shown"
  # What is taken is what the row showed: lab with nothing of github.
  run pty_frame found
  assert_line "  Services matching \"lab\" (space toggles)                              1 of 26"
  assert_line "  ▸ [·] gitlab            git and the GitLab API"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: add a host refuses a bad name, takes a good one and saves it" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:row "key:<SPACE>" "wait:Add a host >" "key:not a host<ENTER>" "wait:✖" snap:refused "key:<CTRL-U>docs.rs" "wait:Add a host > docs.rs" "key:<ENTER>" frame snap:added "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_frame row
  assert_line "  ▸ [+] Add a host"
  assert_line "  ↑/↓ move  space add a host  ⏎ save  esc back  q cancel"
  run pty_frame refused
  assert_line "    ✖ Letters, digits, dots and dashes only. No spaces."
  run pty_frame added
  assert_line "  ▸ [✔] docs.rs                                         ! not checked"
  assert_line "  Added docs.rs. A name on a private address is always blocked."
  run pty_frame review
  assert_line "    Added     docs.rs"
  assert_line "  ! Cleat has not checked docs.rs."
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "allow = docs.rs")"
  run pty_cleat egress status
  assert_line "  Allowed:   6 hosts, port 443 only"
}

@test "egress pty: a look at Development tools leaves the Custom row and its now mark alone" {
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  run pty_walk 24x80 egress -- frame "press:<UP><UP><RIGHT>" snap:look "press:<ESC><DOWN><DOWN>" snap:custom "press:<ENTER>" snap:list "key:<ENTER>" exit
  assert_success
  run pty_frame look
  assert_line "  On save: 49 hosts allowed, was 11"
  run pty_frame custom
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  assert_line "    Holds: 2 services and 1 site."
  assert_line "  On save: 11 hosts allowed"
  run pty_frame list
  assert_line "  ▸ [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    1 of 5"
  assert_line "    [✔] docs.rs                                         ! not checked"
  # The list is 23 lines in a window of 24, so the two lines printed under
  # it scroll its top away: its last line, a blank line, the closing line.
  run pty_row end 21
  assert_output "  ↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"
  run pty_row end 22
  assert_output ""
  run pty_row end 23
  assert_output "  ▸ Nothing to save."
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: under Development tools no pane says Cleat never ticks what the choice ticked" {
  run pty_walk 34x80 egress -- frame "press:<DOWN><RIGHT><RIGHT><DOWN>" snap:objects "press:<DOWN>" snap:raw "press:<UP><RIGHT>" snap:hosts "key:<ESC>" frame key:q exit
  assert_success
  run pty_frame objects
  assert_line "  ▸ [-] github-objects    LFS and release downloads     ! anyone can upload"
  assert_line "    3 of 3 hosts on: right arrow."
  refute_line --partial "No host is on until you pick one"
  refute_line --partial "Cleat never ticks this for you"
  run pty_frame raw
  assert_line "  ▸ [✔] github-raw        raw files from any repo       ! anyone can upload"
  refute_line --partial "Cleat never ticks this for you"
  run pty_frame hosts
  assert_line "  ▸ [✔] objects.githubusercontent.com           ! anyone can upload"
  assert_line "    [✔] release-assets.githubusercontent.com    ! anyone can upload"
  assert_line "    [✔] github-releases.githubusercontent.com   ! anyone can upload"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

# ── The review ──────────────────────────────────────────────────────────────

@test "egress pty: a no at the review comes back with the changes and a yes then saves them" {
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" key:n "wait:Save? [Y/n] n" snap:typed "key:<ENTER>" frame snap:back "key:<ENTER>" "wait:Save? [Y/n]" "key:y<ENTER>" exit
  assert_success
  # The answer is echoed as it is typed: the question runs with echo on.
  run pty_frame typed
  assert_line "    Save? [Y/n] n"
  run pty_frame back
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "  Not saved. Your changes are still here."
  run pty_cursor back
  assert_output --partial "hidden"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "pack = atlassian" "pack = azure-devops" "pack = github" "pack = github-raw" "pack = gitlab")"
}

@test "egress pty: a save that leaves ticked services unenforced asks default no" {
  local before
  before="$(pty_home_sum)"
  # No policy on disk, the Development tools set ticked, the mode turned to
  # off: saving that used to be a plain default yes.
  run pty_walk 30x80 egress -- frame "press:<DOWN><RIGHT><UP><UP><RIGHT><RIGHT>" snap:off "key:<ENTER>" "wait:Save anyway? [y/N]" snap:review "key:<ENTER>" frame snap:back key:q exit
  assert_success
  run pty_frame off
  assert_line "  ▸ Mode    off ›      (no control for new boxes)"
  assert_line "  On save: no control for new boxes"
  run pty_frame review
  assert_line "    Choice    No limits"
  assert_line "  ! Nothing is limited with the mode off."
  assert_line "    The 17 services and 6 sites ticked are not enforced."
  assert_line "    Save anyway? [y/N]"
  refute_line --partial "Save? [Y/n]"
  run pty_frame back
  assert_line "  Not saved. Your changes are still here."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: the review folds at word boundaries inside the window and counts the Development tools set only where it is the set" {
  run pty_walk 24x80 egress -- frame "press:<DOWN>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_fits review
  assert_output "fits"
  run pty_frame review
  assert_line "  ! Anyone can upload to github-raw, objects.githubusercontent.com,"
  assert_line "    release-assets.githubusercontent.com and"
  assert_line "    github-releases.githubusercontent.com."
  run pty_walk 24x60 egress -- frame "press:<DOWN>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_fits review
  assert_output "fits"
  run pty_frame review
  assert_line "    Added     17 services and 6 hosts (the Development"
  assert_line "              tools set)"
  assert_line "  ! pypi, rust, ruby and apt-debian also reach other sites"
  assert_line "    on the same server."
  # Claude only over the saved Development tools set removes the whole set,
  # and says so in one counted line.
  pty_dev_lines > "$GLOBAL"
  run pty_walk 24x80 egress -- frame "press:<DOWN>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_fits review
  assert_output "fits"
  run pty_frame review
  assert_line "    Choice    Claude only"
  assert_line --partial "    Removed   17 services and 6 hosts"
  # The set short of one service: the review names that service and does not
  # count a set. Short of all but one host: it says the rest of the set.
  pty_dev_lines | grep -v "pack = playwright" > "$GLOBAL"
  run pty_walk 24x80 egress -- frame snap:open "press:<UP><UP>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_frame open
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  run pty_frame review
  assert_line "    Choice    Development tools"
  assert_line "    Added     playwright"
  assert_line "    Allowed   49 hosts, HTTPS only. Was 47."
  pty_policy "$GLOBAL" "mode = strict" "allow = nodejs.org"
  run pty_walk 30x80 egress -- frame "press:<UP><UP>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_frame review
  assert_line "    Added     17 services and 5 hosts (the rest of the Development tools set)"
  run pty_fits review
  assert_output "fits"
}

@test "egress pty: the Development tools review does not blame a project file for npm" {
  : > "$PROJECT/package.json"
  run pty_walk 30x80 egress -- frame snap:front "press:<DOWN>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review key:n "key:<ENTER>" frame key:q exit
  assert_success
  run pty_frame review
  assert_line "    Choice    Development tools"
  refute_output --partial "ticked from files in this project"
}

# ── Every way out: nothing written, the terminal given back ─────────────────
# A policy is on disk and an edit is pending each time, so a way out that
# saved would change the checksums. A hangup closes the terminal under the
# program: there is no terminal left to judge, so it must end and write
# nothing.

@test "egress pty: q, Esc, Ctrl-C and a hangup leave the front screen with nothing written" {
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  run pty_walk 24x80 egress -- frame "press:<UP>" key:q exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame "press:<UP>" "key:<ESC>" exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_row end 17
  assert_output "  ↑/↓ move  → open  ⏎ save  q cancel"
  run pty_row end 18
  assert_output ""
  run pty_row end 19
  assert_output "  ▸ Cancelled."
  run pty_home_sum
  assert_output "$before"
  # Ctrl-C leaves the frame where it stood and the cursor under it, one blank
  # line between, with nothing printed: the shell's prompt comes next.
  run pty_walk 24x80 egress -- frame "press:<UP>" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_row end 2
  assert_output "  Cleat egress (what every box may reach)"
  run pty_row end 17
  assert_output "  ↑/↓ move  → open  ⏎ save  q cancel"
  run pty_row end 18
  assert_output ""
  run pty_cursor end
  assert_output "19 1 shown"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame "press:<UP>" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: q, Ctrl-C and a hangup leave the Custom list, a group and a service's hosts with nothing written" {
  local before way
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # The list with a group ticked, a group with a service unticked.
  for way in "<ENTER><SPACE>" "<ENTER><RIGHT><SPACE>"; do
    run pty_walk 24x80 egress -- frame "press:$way" key:q exit
    assert_success
    run pty_verdict
    assert_output "exit 0, terminal sane"
    # 23 lines in a window of 24: the lines printed under the frame scroll
    # its top away. Its last line, a blank line, the closing line.
    run pty_row end 21
    assert_output --partial "  ↑/↓ move  space toggle  "
    run pty_row end 22
    assert_output ""
    run pty_row end 23
    assert_output "  ▸ Cancelled."
    run pty_home_sum
    assert_output "$before"
  done
  # Ctrl-C and a hangup on each of the three screens. The third is the hosts
  # of github with its tick taken off.
  for way in "<ENTER><SPACE>" "<ENTER><RIGHT><SPACE>" "<ENTER><RIGHT><RIGHT><SPACE>"; do
    run pty_walk 24x80 egress -- frame "press:$way" "key:<CTRL-C>" exit
    assert_success
    run pty_verdict
    assert_output "exit 130, terminal sane"
    run pty_home_sum
    assert_output "$before"
    run pty_walk 24x80 egress -- frame "press:$way" hangup exit
    assert_success
    run pty_field ended
    assert_output "exited after the hangup"
    run pty_home_sum
    assert_output "$before"
  done
}

@test "egress pty: Esc steps out of a service's hosts one screen at a time and q leaves the whole editor from there" {
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  run pty_walk 24x80 egress -- frame "press:<ENTER><RIGHT><RIGHT>" snap:hosts "press:<ESC>" snap:group "press:<RIGHT><LEFT>" snap:group2 "press:<ESC>" snap:groups "press:<ESC>" snap:front "key:<ESC>" exit
  assert_success
  run pty_frame hosts
  assert_line "  github (git, gh and tarballs)"
  assert_line "  ▸ [✔] github.com                              comes with the service"
  assert_line "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  # Esc on a service's hosts goes back to the group and so does the left
  # arrow. Neither leaves the editor.
  run pty_frame group
  assert_line "  Code hosting (space toggles)                                        1-4 of 6"
  assert_line "  ▸ [✔] github            git, gh and tarballs"
  run pty_frame group2
  assert_line "  ▸ [✔] github            git, gh and tarballs"
  run pty_frame groups
  assert_line "  ▸ [-] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    1 of 5"
  run pty_frame front
  assert_line "  ▸ ● Custom              pick services and sites yourself                now"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  # q on a service's hosts leaves the whole editor, as it does from every
  # other depth: one meaning for the key on every screen. It went one screen
  # back until 2026-11. The frame of the hosts stays, with its tick taken
  # off, then a blank line and the closing line. Nothing is written.
  run pty_walk 24x80 egress -- frame "press:<ENTER><RIGHT><RIGHT><SPACE>" snap:hosts key:q exit
  assert_success
  run pty_frame hosts
  assert_line "  ▸ [·] github.com                              comes with the service"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_frame end
  assert_line "  github (git, gh and tarballs)"
  assert_line "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  assert_line "  ▸ Cancelled."
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: Esc, Ctrl-D, Ctrl-C and a hangup leave the find and add prompts with nothing written" {
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # Find: Esc drops what was typed and goes back to the groups.
  run pty_walk 24x80 egress -- frame "press:<ENTER><UP>" "key:<SPACE>" "wait:Find a service >" key:git "wait:Find a service > git" "key:<ESC>" frame snap:back key:q exit
  assert_success
  run pty_frame back
  assert_line "  ▸ [/] Find a service"
  assert_line "  Services (space toggles, → opens)                                   1-4 of 5"
  run pty_cursor back
  assert_output --partial "hidden"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # Add: Esc with a good name typed adds nothing. Ctrl-D on an empty line
  # goes back as well.
  run pty_walk 24x80 egress -- frame "press:<ENTER><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:row "key:<SPACE>" "wait:Add a host >" key:x.example.com "wait:Add a host > x.example.com" "key:<ESC>" frame snap:back "key:<SPACE>" "wait:Add a host >" "key:<CTRL-D>" frame snap:back2 "key:<ENTER>" exit
  assert_success
  run pty_frame row
  assert_line "  ▸ [+] Add a host"
  run pty_frame back
  refute_output --partial "x.example.com"
  run pty_frame back2
  assert_line "  ▸ [+] Add a host"
  run pty_row end 22
  assert_output ""
  run pty_row end 23
  assert_output "  ▸ Nothing to save."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  # Ctrl-C with a line half typed: the cursor is showing on the frame's last
  # line and echo is off at that moment. Both are put right and the cursor
  # ends under the frame with one blank line between, the typed text still
  # on the line it was typed on.
  run pty_walk 24x80 egress -- frame "press:<ENTER><UP>" "key:<SPACE>" "wait:Find a service >" key:git "wait:Find a service > git" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_row end 22
  assert_output "  Find a service > git"
  run pty_row end 23
  assert_output ""
  run pty_cursor end
  assert_output "24 1 shown"
  run pty_walk 24x80 egress -- frame "press:<ENTER><UP>" "key:<SPACE>" "wait:Find a service >" key:git "wait:Find a service > git" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: no, Ctrl-D, Ctrl-C and a hangup leave the review question with nothing written" {
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # End of input at the question is a no, never the default yes.
  run pty_walk 24x80 egress -- frame "press:<ENTER><DOWN><SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<CTRL-D>" frame snap:back key:q exit
  assert_success
  run pty_frame review
  assert_line "    Allowed   28 hosts, HTTPS only. Was 11."
  run pty_frame back
  assert_line "  ▸ [✔] Package registries  npm, PyPI, Go, Rust, Ruby, Maven, .NET     8 of 8"
  assert_line "  Not saved. Your changes are still here."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  # Ctrl-C at the question, where echo is on and the cursor shows.
  run pty_walk 24x80 egress -- frame "press:<ENTER><DOWN><SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame "press:<ENTER><DOWN><SPACE>" "key:<ENTER>" "wait:Save? [Y/n]" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: q and a hangup leave the pause of a long review and the pause after a refused save with nothing written" {
  local PTY_SHAPE=linux
  # Ctrl-C at the two pauses is a regression test of its own: on bash 3.2 it
  # left the terminal out of line mode. Here the other ways out of a line
  # that waits for one key under printed lines.
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  # q at the pause of a long review is a no: the frame comes back with the
  # change still on it and the question is never asked.
  run pty_walk 24x80 egress -- frame "press:<UP><UP><UP>" "key:<ENTER>" "at:More below: any key goes on, q goes back." asks key:q "wait:Not saved. Your changes are still here." asks snap:back key:q exit
  assert_success
  run pty_frame back
  assert_line "  ▸ ● No limits           any site, nothing blocked"
  refute_output --partial "Turn egress control off for every new box?"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame "press:<UP><UP><UP>" "key:<ENTER>" "at:More below: any key goes on, q goes back." asks hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
  # A save the docker capability refuses. Any key at its pause brings the
  # frame back under the reason, q as much as another.
  printf '%s\n' "[egress]" "mode = off" "[caps]" "docker" > "$GLOBAL"
  before="$(pty_home_sum)"
  run pty_walk 24x80 egress -- frame "press:<DOWN>" "key:<ENTER>" "at:Press any key to go back." asks key:q "gone:Press any key to go back." "wait:q cancel" asks snap:back key:q exit
  assert_success
  run pty_frame back
  assert_line --partial "Egress control cannot be saved while the docker capability is on."
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  run pty_walk 24x80 egress -- frame "press:<DOWN>" "key:<ENTER>" "at:Press any key to go back." asks hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
}

@test "egress pty: q, Ctrl-D, Ctrl-C and a hangup leave the typed choices and the typed list with nothing written" {
  # The typed choices and the typed list print lines that are not folded to
  # the window, so in these narrow windows some wrap. Known, see T4 finding 3.
  PTY_LINE_WRAPS=1
  local before
  pty_policy "$GLOBAL" "mode = strict" "pack = github" "pack = npm" "allow = docs.rs"
  before="$(pty_home_sum)"
  run pty_walk 10x40 egress -- "wait:or q to cancel:" snap:typed "key:q<ENTER>" exit
  assert_success
  run pty_screen typed
  assert_output "main 10x40"
  run pty_frame end
  assert_line "  ▸ Cancelled."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_walk 10x40 egress -- "wait:or q to cancel:" "key:<CTRL-D>" exit
  assert_success
  run pty_frame end
  assert_line "  ▸ Cancelled."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_walk 10x40 egress -- "wait:or q to cancel:" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_walk 10x40 egress -- "wait:or q to cancel:" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  # A no at the typed review asks the choices again. q then leaves.
  run pty_walk 20x70 egress -- "wait:or q to cancel:" "key:3<ENTER>" "wait:Save? [Y/n]" "key:n<ENTER>" "wait:Not saved." "at:or q to cancel:" "key:q<ENTER>" exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_home_sum
  assert_output "$before"
  # The typed list behind choice 4 with one more service ticked: q, Ctrl-C
  # and a hangup leave it the same way.
  run pty_walk 20x70 egress -- "wait:or q to cancel:" "key:4<ENTER>" "wait:done saves. q leaves." "at:>" "key:pypi<ENTER>" "wait:[✔] pypi" "at:>" snap:list "key:q<ENTER>" exit
  assert_success
  run pty_screen list
  assert_output "main 20x70"
  run pty_frame end
  assert_line "  ▸ Cancelled."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_walk 20x70 egress -- "wait:or q to cancel:" "key:4<ENTER>" "wait:done saves. q leaves." "at:>" "key:pypi<ENTER>" "wait:[✔] pypi" "at:>" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_walk 20x70 egress -- "wait:or q to cancel:" "key:4<ENTER>" "wait:done saves. q leaves." "at:>" "key:pypi<ENTER>" "wait:[✔] pypi" "at:>" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_home_sum
  assert_output "$before"
}

# ── The window ──────────────────────────────────────────────────────────────

@test "egress pty: every screen stays inside the window at 80x24, 78x24, 60x23 and 120x40" {
  local size snap
  for size in 24x80 24x78 23x60 40x120; do
    run pty_walk "$size" egress -- frame snap:front "press:<DOWN><RIGHT>" snap:list "press:<RIGHT>" snap:group "press:<RIGHT>" snap:hosts "press:<LEFT><LEFT><LEFT>" snap:back "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:n<ENTER>" frame key:q exit
    assert_success
    for snap in front list group hosts back review; do
      run pty_fits "$snap"
      assert_output "fits"
    done
    run pty_screen list
    assert_output "main $size"
    run pty_verdict
    assert_output "exit 0, terminal sane"
  done
  # The last walk was 120 columns: nothing is cut. The tall window shows
  # every group and three hosts.
  run pty_frame list
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not identify"
  assert_line "    [-] More tools          Docker Hub, Hugging Face, Playwright, docs 1 of 4"
  assert_line "    [✔] github-releases.githubusercontent.com           ! anyone can upload"
  # 79 columns is the narrowest that keeps the descriptions: the widest row
  # is 77 columns, its dot may be drawn two columns wide and the last column
  # of a window is never written.
  run pty_walk 24x79 egress -- frame snap:front "press:<DOWN><RIGHT>" snap:list key:q exit
  assert_success
  run pty_frame front
  assert_line "    ○ Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_frame list
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  # At 60 they are dropped, the long host is cut and a row fewer is shown.
  run pty_walk 23x60 egress -- frame snap:front "press:<DOWN><RIGHT>" snap:list key:q exit
  assert_success
  run pty_frame front
  assert_line "  ! A caged box will not start on this engine: an engine …"
  assert_line "  ▸ ● No limits            now"
  assert_line "    ○ Development tools"
  run pty_frame list
  assert_line "  Services (space toggles, → opens)               1-3 of 5"
  assert_line "  ▸ [✔] Code hosting        5 of 5"
  assert_line "    [✔] objects.githubu…  ! anyone can upload"
  # The key hints of a group are one item too long for esc back at 60
  # columns, so it is not named there. Esc goes back all the same.
  assert_line "  ↑/↓ move  space toggle  → open  ⏎ save  q cancel"
}

@test "egress pty: at 60x22 on a validated engine the editor is drawn with no engine line and saves" {
  pty_validated_cli
  run pty_walk 22x60 egress -- frame snap:front "press:<DOWN><RIGHT>" snap:list "press:<RIGHT>" snap:group "press:<LEFT><LEFT>" "key:<ENTER>" "wait:Save? [Y/n]" snap:review "key:<ENTER>" exit
  assert_success
  run pty_screen front
  assert_output "main 22x60"
  run pty_frame front
  refute_output --partial "A caged box will not start"
  run pty_row front 4
  assert_output ""
  run pty_row front 5
  assert_output "  ▸ ● No limits            now"
  run pty_row front 16
  assert_output "  ↑/↓ move  ⏎ save  q cancel"
  run pty_frame group
  assert_line "  Code hosting (space toggles)                    1-3 of 6"
  assert_line "  ↑/↓ move  space toggle  → open  ⏎ save  q cancel"
  run pty_fits list
  assert_output "fits"
  run pty_fits group
  assert_output "fits"
  run pty_fits review
  assert_output "fits"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run pty_frame end
  assert_line "    Applies to the next box you start."
  run cat "$GLOBAL"
  assert_output "$(pty_dev_lines)"
}

@test "egress pty: a resize redraws the front screen, the list, a group, a service's hosts and a prompt at the new size" {
  # The window is measured again after the resize signal, when the next key
  # comes. Every assertion below is a row that only exists at the new size.
  run pty_walk 24x80 egress -- frame snap:before resize:23x60 "press:<DOWN>" snap:narrow resize:40x120 "press:<RIGHT>" snap:tall resize:30x100 "press:<RIGHT>" snap:group resize:24x80 "press:<RIGHT>" snap:hosts resize:23x60 "press:<DOWN>" snap:hosts60 "key:<ESC>" frame key:q exit
  assert_success
  run pty_frame before
  assert_line "  ▸ ● No limits           any site, nothing blocked                       now"
  run pty_frame narrow
  assert_line "  ! A caged box will not start on this engine: an engine …"
  assert_line "    ○ No limits            now"
  assert_line "  ▸ ● Development tools"
  run pty_fits narrow
  assert_output "fits"
  run pty_frame tall
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not identify"
  assert_line "  Services (space toggles, → opens)"
  assert_line "    [-] More tools          Docker Hub, Hugging Face, Playwright, docs 1 of 4"
  run pty_screen group
  assert_output "main 30x100"
  run pty_frame group
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not identify"
  assert_line "  Hosts (space toggles)                                                                   1-3 of 6"
  run pty_fits group
  assert_output "fits"
  run pty_frame hosts
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not iden…"
  assert_line "  ▸ [✔] github.com                              comes with the service"
  run pty_frame hosts60
  assert_line "  ! A caged box will not start on this engine: an engine …"
  assert_line "  ▸ [✔] api.github.com            comes with the service"
  # The key hints of a service's hosts name Esc and q at 60 columns too.
  assert_line "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  run pty_fits hosts60
  assert_output "fits"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # Inside a prompt the next key typed redraws the frame with what was typed
  # still on the line. A resize while the review waits shows when it ends.
  run pty_walk 24x80 egress -- frame "press:<DOWN><RIGHT><UP>" "key:<SPACE>" "wait:Find a service >" key:gi "wait:Find a service > gi" resize:23x60 key:t "wait:Find a service > git" snap:prompt "key:<ENTER>" frame "key:<ENTER>" "wait:Save? [Y/n]" resize:30x100 "key:n<ENTER>" frame snap:after key:q exit
  assert_success
  run pty_frame prompt
  assert_line "  ! A caged box will not start on this engine: an engine …"
  assert_line "    [✔] Code hosting        5 of 5"
  assert_line "  Find a service > git"
  run pty_fits prompt
  assert_output "fits"
  run pty_frame after
  assert_line "  ! A caged box will not start on this engine: an engine cleat could not identify"
  assert_line "  Services matching \"git\" (space toggles)                                                  4 of 26"
  assert_line "  Not saved. Your changes are still here."
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: a shrink below the minimum drops to the typed choices, which save the same bytes and repair a file with no mode" {
  # The typed choices and the typed list print lines that are not folded to
  # the window, so in these narrow windows some wrap. Known, see T4 finding 3.
  PTY_LINE_WRAPS=1
  # The drawn editor first, for the bytes to compare with.
  run pty_walk 24x80 egress -- frame "press:<DOWN>" "key:<ENTER>" "wait:Save? [Y/n]" "key:<ENTER>" exit
  assert_success
  cp "$GLOBAL" "$TEST_TEMP/drawn"
  rm "$GLOBAL"
  run pty_walk 24x80 egress -- frame "press:<DOWN>" snap:drawn resize:10x40 "key:<DOWN>" "at:or q to cancel:" snap:typed "key:2<ENTER>" "wait:Save? [Y/n]" "key:<ENTER>" exit
  assert_success
  # A frame stood before the shrink: its title under the blank line and the
  # cursor hidden.
  run pty_row drawn 2
  assert_output "  Cleat egress (what every box may reach)"
  run pty_cursor drawn
  assert_output --partial "hidden"
  # The typed choices come with the cursor showing. The frame was erased
  # first: nothing of it stands above the choices or under the question.
  run pty_screen typed
  assert_output "main 10x40"
  run pty_cursor typed
  assert_output --partial "shown"
  run pty_frame typed
  assert_line "    1  No limits"
  assert_line "    2  Development tools"
  assert_line "    3  Claude only"
  assert_line "    4  Custom"
  assert_line "  Choose 1 to 4, or q to cancel:"
  refute_line --partial "On save:"
  refute_line --partial "↑/↓ move"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cmp "$GLOBAL" "$TEST_TEMP/drawn"
  assert_success
  run cat "$GLOBAL"
  assert_output "$(pty_dev_lines)"
  # Claude only typed in a window too small from the start writes what its
  # row in the drawn editor writes.
  rm "$GLOBAL"
  run pty_walk 10x40 egress -- "wait:or q to cancel:" "key:3<ENTER>" "wait:Save? [Y/n]" "key:<ENTER>" exit
  assert_success
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '[egress]\nmode = strict')"
  # Lists with no mode line are a file every launch refuses. No limits typed
  # over it is a change to save: asked default no. A yes writes the mode.
  pty_policy "$GLOBAL" "pack = npm"
  run pty_walk 10x60 egress -- "wait:or q to cancel:" "key:1<ENTER>" "wait:Save anyway? [y/N]" snap:ask "key:y<ENTER>" exit
  assert_success
  run pty_frame ask
  assert_line "    The 1 service ticked is not enforced."
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = off" "pack = npm")"
}

@test "egress pty: the typed list carries the ticks of a shrunk Custom list and takes names typed from a small start" {
  # The typed choices and the typed list print lines that are not folded to
  # the window, so in these narrow windows some wrap. Known, see T4 finding 3.
  PTY_LINE_WRAPS=1
  run pty_walk 24x80 egress -- frame "press:<DOWN><DOWN><DOWN><ENTER><SPACE>" resize:12x50 "key:<DOWN>" "wait:done saves. q leaves." "at:>" snap:typed "key:docs.rs<ENTER>" "wait:[✔] docs.rs" "at:>" "key:done<ENTER>" exit
  assert_success
  run pty_screen typed
  assert_output "main 12x50"
  run pty_frame typed
  assert_line "  Mode strict (only the hosts ticked below)"
  assert_line "    [✔] github           git, gh and tarballs"
  assert_line "    [✔] gitlab           git and the GitLab API"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "pack = atlassian" "pack = azure-devops" "pack = github" "pack = github-raw" "pack = gitlab" "allow = docs.rs")"
  # A window too small from the start: the choices typed, Custom going on to
  # the typed list, one service named and saved.
  rm "$GLOBAL"
  run pty_walk 15x70 egress -- "wait:or q to cancel:" snap:choices "key:4<ENTER>" "wait:done saves. q leaves." "at:>" "key:npm<ENTER>" "wait:[✔] npm" "at:>" snap:list "key:done<ENTER>" exit
  assert_success
  run pty_screen choices
  assert_output "main 15x70"
  # No frame was ever drawn and the cursor was never hidden.
  run pty_field frames_drawn
  assert_output 0
  run pty_cursor choices
  assert_output --partial "shown"
  run pty_frame choices
  assert_line "    4  Custom"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  run cat "$GLOBAL"
  assert_output "$(printf '%s\n' "[egress]" "mode = strict" "pack = npm")"
  run pty_cleat egress status
  assert_line "  Allowed:   6 hosts, port 443 only"
}

# ── Real key bytes ──────────────────────────────────────────────────────────

@test "egress pty: an arrow split across two reads still moves the cursor" {
  # A slow link delivers ESC, then the rest a moment later. bash waits a
  # second for the rest before it takes ESC as the Esc key, which cancels.
  run pty_walk 24x80 egress -- frame "raw:<ESC>" pause:50 "raw:[B" frame snap:one "raw:<ESC>[" pause:50 raw:B frame snap:two key:q exit
  assert_success
  run pty_frame one
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_frame two
  assert_line "  ▸ ● Claude only         nothing but Claude Code itself"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: a key pressed right after a resize is read as the key it is, whatever byte it sends" {
  # bash 3.2 runs a trap inside the signal handler while read waits. With a
  # plain assignment as the resize trap it dropped the IFS= in front of the
  # read it interrupted. The key was then split on freed memory: about six
  # byte values in every process came back empty, which is Enter. Which six
  # moves with the heap, so every byte is pressed once, each after a resize.
  # The kit catches no resize now (a caught one cost a Mac its key mode), so
  # the signal still comes and the window still changes: the editor's own
  # key reader and its reading of the window run in a loop, with any trap
  # line _ui_open would set on WINCH. Each key must come back as itself
  # at the size the window was given before it.
  local probe="$TEST_TEMP/keys.sh"
  {
    printf '%s\n' 'set -euo pipefail'
    awk '/^_read_esc_rest\(\)/,/^}$/' "$CLI"
    awk '/^_ui_key\(\)/,/^}$/' "$CLI"
    # The drain before the key read, which starts nothing off a Mac.
    grep -E '^_UI_SETTLE(_TOOL)?=' "$CLI"
    awk '/^_ui_settle\(\)/,/^}$/' "$CLI"
    awk '/^_term_size\(\)/,/^}$/' "$CLI"
    awk '/^_term_rows\(\)/,/^}$/' "$CLI"
    awk '/^_term_cols\(\)/,/^}$/' "$CLI"
    awk '/^_ui_measure\(\)/,/^}$/' "$CLI"
    sed -n '/^_ui_open()/,/^}$/{/ WINCH$/p;}' "$CLI"
    printf '%s\n' 'stty -echo' 'echo READY' 'while :; do _ui_key; _ui_measure; echo "$_UI_KEY $_UI_COLS"; done'
  } > "$probe"
  run python3 "$PROJECT_ROOT/test/pty/keysweep.py" "$probe"
  assert_success
  assert_output "223 keys after a resize each, 0 read as Enter, 0 read at the wrong size"
}

@test "egress pty: both byte forms of every arrow work and an unknown key sequence changes nothing" {
  # ESC O A to D is what a terminal in application cursor mode sends.
  run pty_walk 24x80 egress -- frame "press:<SS3-DOWN>" snap:down "press:<SS3-RIGHT>" snap:right "press:<SS3-LEFT>" snap:left "press:<SS3-UP>" snap:up "press:<DOWN><DOWN><UP>" snap:csi "press:<PGDN>" snap:pgdn "press:<DEL>" snap:del key:q exit
  assert_success
  run pty_frame down
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_frame right
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  run pty_frame left
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_frame up
  assert_line "  ▸ ● No limits           any site, nothing blocked                       now"
  run pty_frame csi
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  # Page Down and Delete are sequences with a parameter. Neither is a key
  # here. Neither is taken for Esc.
  run pty_frame pgdn
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_frame del
  assert_line "  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: the editor is drawn under the shell's lines, which stay above it, then stays in the scrollback when it closes" {
  cat > "$TEST_TEMP/shell-then-cleat" <<SH
#!/usr/bin/env bash
printf 'the shell line one\nthe shell line two\n'
exec "$CLI" "\$@"
SH
  chmod +x "$TEST_TEMP/shell-then-cleat"
  PTY_CLI="$TEST_TEMP/shell-then-cleat"
  # A window of 40 rows, so the list has room under the two lines.
  run pty_walk 40x80 egress -- frame snap:editor "press:<DOWN><RIGHT>" snap:list key:q exit
  assert_success
  # The shell's own screen, the two lines, one blank line, the title.
  run pty_screen editor
  assert_output "main 40x80"
  run pty_row editor 1
  assert_output "the shell line one"
  run pty_row editor 2
  assert_output "the shell line two"
  run pty_row editor 3
  assert_output ""
  run pty_row editor 4
  assert_output "  Cleat egress (what every box may reach)"
  # The list is taller than the front screen and is drawn from the same row.
  run pty_screen list
  assert_output "main 40x80"
  run pty_row list 2
  assert_output "the shell line two"
  run pty_row list 4
  assert_output "  Cleat egress (what every box may reach)"
  run pty_row list 8
  assert_output "    Mode    strict     (only the hosts ticked below)"
  # The alternate screen was never entered, which the rule screen holds for
  # every walk of this file as well.
  run pty_field alt_entered
  assert_output 0
  # After q everything is still there: the shell's lines, the last frame, a
  # blank line and the closing line.
  run pty_frame end
  assert_line --index 0 "the shell line one"
  assert_line --index 1 "the shell line two"
  assert_line --index 2 "  Cleat egress (what every box may reach)"
  assert_line "  ▸ [✔] Code hosting        GitHub, GitLab, Bitbucket, Azure DevOps    5 of 5"
  assert_line "  ▸ Cancelled."
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: started on the window's last row the editor scrolls the terminal by the rows each taller frame lacks and by no other number" {
  # The shell's lines fill the window, so the editor opens on its last row.
  # On a validated engine the front screen is 15 lines, the Custom list 22
  # and the hosts of a service with seven of them 19.
  pty_validated_cli
  local real="$PTY_CLI" i
  {
    printf '%s\n' '#!/usr/bin/env bash'
    printf '%s\n' 'i=1; while [ "$i" -le 23 ]; do printf "the shell line %d\n" "$i"; i=$((i + 1)); done'
    printf 'exec "%s" "$@"\n' "$real"
  } > "$TEST_TEMP/low-cleat"
  chmod +x "$TEST_TEMP/low-cleat"
  PTY_CLI="$TEST_TEMP/low-cleat"
  run pty_walk 24x80 egress -- frame snap:front "press:<DOWN>" snap:dev "press:<DOWN><DOWN><ENTER>" snap:list \
    "press:<DOWN>" snap:list-again "press:<DOWN><DOWN><DOWN><RIGHT><RIGHT>" snap:hosts "press:<ESC><ESC>" snap:back key:q exit
  assert_success
  # The front screen: 15 lines and the blank line above them take the last
  # 16 rows, so 8 of the shell's lines stay above it.
  run pty_row front 8
  assert_output "the shell line 23"
  run pty_row front 9
  assert_output ""
  run pty_row front 10
  assert_output "  Cleat egress (what every box may reach)"
  run pty_row front 24
  assert_output "  ↑/↓ move  ⏎ save  q cancel"
  # A key that does not change the height scrolls nothing.
  run pty_row dev 10
  assert_output "  Cleat egress (what every box may reach)"
  # Custom is 7 lines taller: the terminal scrolls by those 7 rows, once.
  run pty_row list 1
  assert_output "the shell line 23"
  run pty_row list 2
  assert_output ""
  run pty_row list 3
  assert_output "  Cleat egress (what every box may reach)"
  run pty_row list 24
  assert_output "  ↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"
  run pty_row list-again 3
  assert_output "  Cleat egress (what every box may reach)"
  # A shorter frame is drawn from the same row and clears what the taller
  # one left below it. Nothing scrolls back.
  run pty_row hosts 3
  assert_output "  Cleat egress (what every box may reach)"
  run pty_row hosts 21
  assert_output "  ↑/↓ move  space toggle  ⏎ save  esc back  q cancel"
  run pty_row hosts 22
  assert_output ""
  run pty_row hosts 24
  assert_output ""
  # Back to the list: it fits where it stood, so no row scrolls.
  run pty_row back 3
  assert_output "  Cleat egress (what every box may reach)"
  # The rows scrolled by all the redraws of the walk: the 7 of the list.
  run pty_check flicker
  assert_line --partial "scrolled 7 rows"
  assert_line --regexp "^flicker: 1 of [0-9]+ redraws showed something on the way: 0 whole-screen erases, 7 scrolled rows, 0 cells drawn more than once"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: the kit's drain drops what was typed at the terminal and leaves it there when the program's input is no terminal" {
  # A program whose input is a pipe gets its answers from the pipe. What
  # waits in the terminal's queue then belongs to whoever reads the terminal
  # next and the drain must not touch it. With its input at the terminal
  # the same call drops what was typed before. A small program on the kit:
  # each half reads one key, so the rest of that write waits in the queue,
  # then drains and reads a line.
  _pty_setup
  cat > "$TEST_TEMP/kit-drain" <<SH
source "$CLI"
printf 'one> '
IFS= read -rsn1 k
printf '\n'
_ui_drain < /dev/null
IFS= read -r a
printf 'kept:%s\n' "\$a"
printf 'two> '
IFS= read -rsn1 k
printf '\n'
_ui_drain
printf 'ask> '
IFS= read -r b
printf 'answer:%s\n' "\$b"
SH
  PTY_CLI=bash
  run pty_walk 24x80 "$TEST_TEMP/kit-drain" -- "at:one>" asks "raw:xab<ENTER>" "wait:kept:ab" \
    "at:two>" asks "raw:xcd<ENTER>" "at:ask>" asks snap:ask "key:ef<ENTER>" "wait:answer:ef" exit
  assert_success
  # The second half waited for an answer of its own: cd was dropped.
  run pty_frame ask
  assert_line "kept:ab"
  refute_line --partial "answer:"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: every question drains what was typed before it is drawn, also with no screen before it" {
  # P3 of round Q. An Enter typed during a long launch waited in the queue
  # and answered the next question unread, its default word written on a
  # wrong row. No screen gave way here, so nothing marked a drain: the
  # question drains on its own. A small program on the kit reads one key so
  # the rest of that write waits in the queue, then asks.
  _pty_setup
  cat > "$TEST_TEMP/kit-ask-drain" <<SH
source "$CLI"
printf 'one> '
IFS= read -rsn1 k
printf '\n'
_UI_DRAIN=0
if _ui_ask n "Go on?"; then printf 'ANSWER-yes\n'; else printf 'ANSWER-no\n'; fi
SH
  PTY_CLI=bash
  run pty_walk 24x80 "$TEST_TEMP/kit-ask-drain" -- "at:one>" asks "raw:x<ENTER>" "at:Go on? [y/N]" asks snap:ask "key:y<ENTER>" "wait:ANSWER-yes" exit
  assert_success
  # The queued Enter wrote no default word: the question waited.
  run pty_frame ask
  refute_line --partial "ANSWER-"
  refute_line --partial "[y/N] no"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "egress pty: the drain of typed-ahead keys asks for echo off in the change to key mode, before it reads the queue" {
  # A BSD terminal driver that goes from key mode to line mode with input
  # waiting marks it to be put through the line discipline again (PENDIN).
  # stty writes the modes back with the mark and the drain's read then ran a
  # word typed before a question through once more with echo on: it stood on
  # its own line above the question on the macOS leg of CI. Linux has no
  # PENDIN, so no test here can see the echo. What is held is the order of
  # the calls: the saved modes, then echo off and key mode in one change,
  # then the read, then the saved modes back. stty and dd are recorded on
  # their way to the real ones. The process's one read of the terminal's
  # modes (_restore_terminal save), which the first drain would take, is
  # taken before the record starts.
  _pty_setup
  local bin="$TEST_TEMP/drain-bin" log="$TEST_TEMP/drain.log" real
  mkdir -p "$bin"
  for real in stty dd; do
    printf '#!/bin/sh\nprintf "%%s %%s\\n" "%s" "$*" >> "%s"\nexec "%s" "$@"\n' "$real" "$log" "$(command -v "$real")" > "$bin/$real"
    chmod +x "$bin/$real"
  done
  cat > "$TEST_TEMP/kit-drain-modes" <<SH
PATH="$bin:\$PATH"
source "$CLI"
printf 'one> '
IFS= read -rsn1 k
printf '\n'
_restore_terminal save
: > "$log"
_ui_drain
printf 'ask> '
IFS= read -r b
printf 'answer:%s\n' "\$b"
SH
  PTY_CLI=bash
  run pty_walk 24x80 "$TEST_TEMP/kit-drain-modes" -- "at:one>" asks "raw:xcd<ENTER>" "at:ask>" asks "key:ef<ENTER>" "wait:answer:ef" exit
  assert_success
  run cat "$log"
  assert_line --index 0 "stty -g"
  assert_line --index 1 "stty -icanon -echo min 0 time 0"
  assert_line --index 2 --partial "dd bs=4096"
  assert_line --index 3 --regexp '^stty [^-]'
  assert_equal "${#lines[@]}" 4
}

# ── The driver itself ───────────────────────────────────────────────────────
# Tests of the instrument, so a green run above means something: it sees a
# terminal left dirty, it names what it cannot model, it says what it waited
# for and it sends no key to a program that asks for none. The rules every
# walk is judged by each refuse a small program that breaks them. No walk of
# cleat may take the whole screen: the rule screen refuses the alternate
# screen, a cursor address and a whole-screen erase. Only a small program
# of these tests can ask to be let off it. A screen redrawn in place may grow
# by the rows it lacks and by no other number. No walk can name a rule it is
# let off. The flicker check sees what a redraw showed on its way.

@test "egress pty: the driver reports a terminal left on the alternate screen, without a cursor or without echo" {
  # The subject is a terminal left dirty, which the rules exist to refuse.
  PTY_RULES=0
  PTY_CLI=bash
  run pty_walk 24x80 -c 'printf "\033[?1049h\033[?25lstuck"; stty -echo' -- wait:stuck exit
  assert_success
  run pty_verdict
  assert_output "exit 0, TERMINAL NOT SANE (still on the alternate screen, cursor hidden, termios changed: lflag (ECHO off))"
  run pty_walk 24x80 -c 'printf "\033[?1049h\033[?25lfine\033[?25h\033[?1049l"; stty -echo; stty echo; exit 7' -- exit
  assert_success
  run pty_verdict
  assert_output "exit 7, terminal sane"
}

@test "egress pty: the driver names the bytes of an escape it does not model, the text a wait never saw and a program that asks for no key" {
  PTY_CLI=bash
  run pty_walk 24x80 -c 'printf "before\033[6nafter"; sleep 30' -- wait:after
  assert_failure 3
  assert_line "ptydrive: the program wrote a CSI sequence: b'\\x1b[6n'"
  run pty_walk 24x80 -c 'printf "before\033(Bafter"; sleep 30' -- wait:after
  assert_failure 3
  assert_line "ptydrive: the program wrote an escape that is not a CSI sequence: b'\\x1b('"
  # A wait that is never met ends at the deadline with the screen it had.
  PTYDRIVE_DEADLINE=1 run pty_walk 24x80 -c 'echo only this; sleep 30' -- "wait:something else"
  assert_failure 1
  assert_line "ptydrive: no 'something else' on the screen within 1 seconds"
  assert_line "|only this"
  run pty_field exit
  assert_output null
  # A key is only sent to a program that asks for one. Line mode with echo
  # off is a screen between two keys, so this one never asks.
  PTYDRIVE_DEADLINE=1 run pty_walk 24x80 -c 'stty -echo; echo ready; sleep 30' -- wait:ready key:x
  assert_failure 1
  assert_line "ptydrive: the program did not ask for a key within 1 seconds: the terminal stayed in line mode with echo off"
}

# The milliseconds from the start of the last walk to its first key.
pty_first_key_ms() {
  python3 -c 'import json, sys
print(next(e["ms"] for e in json.load(open(sys.argv[1]))["events"] if e["t"] == "key"))' "$PTY_TAPE"
}

@test "egress pty: the driver sends the first key of a walk only once the program has written, with nothing to tell it that the program sleeps too" {
  # On a Mac nothing tells the driver whether a program runs or sleeps. A
  # terminal that echoes was all it saw, which is how every terminal stands
  # before its program has started. So a key that was the first step of a
  # walk went out before the program's first byte: the terminal echoed it
  # onto the screen and the stop kept for it was the empty screen from
  # before the program. On the first run on a Mac the walk that must break
  # the rule empty passed for that reason. PTYDRIVE_BLIND=1 makes the driver
  # as blind on Linux. The program here starts slowly, which is what any
  # program does on a busy host.
  PTY_CLI=bash
  export PTYDRIVE_BLIND=1
  run pty_walk 24x80 -c 'sleep 1; printf "ready> "; read -rsn1 k; printf "\\r\\ngot %s\\r\\n" "$k"' -- key:x "wait:got x" exit
  assert_success
  # The stop of the key is the screen with the prompt, the cursor after it.
  run pty_check stops
  assert_line --index 0 --partial "stop 1 (x, main 24x80), cursor at row 1 col 8,"
  # Nothing was typed at a terminal that still echoed.
  run pty_row end 1
  assert_output "ready>"
  run pty_row end 2
  assert_output "got x"
  # The walk of the first run on a Mac, with a slow start: the rule sees the
  # empty full screen the program stopped on.
  PTY_FULL_SCREEN=1
  run pty_walk 24x80 -c 'sleep 1; printf "\\033[?1049h\\033[?25l"; read -rsn1 k; printf "\\033[?25h\\033[?1049lback\\r\\n"' -- key:x wait:back exit
  assert_failure 4
  assert_output --partial "stop 1 (x, alt 24x80): empty: the program waits for a key on an empty full screen"
  PTY_FULL_SCREEN=0
  # With /proc to ask the same held on Linux only by luck: a program that
  # begins by waiting for a child is asleep to /proc. On a Mac this walk is
  # the first one again.
  unset PTYDRIVE_BLIND
  run pty_walk 24x80 -c 'sleep 1; printf "ready> "; read -rsn1 k; printf "\\r\\ngot %s\\r\\n" "$k"' -- key:x "wait:got x" exit
  assert_success
  run pty_check stops
  assert_line --index 0 --partial "stop 1 (x, main 24x80), cursor at row 1 col 8,"
  run pty_row end 1
  assert_output "ready>"
}

@test "egress pty: a program that reads a typed line without a word gets its first key after five seconds, one inside a read of one key at once" {
  # The wait for a program's first word has an end: a program that reads a
  # typed line and never wrote looks to the driver like one that has not
  # started. After five seconds the key goes out as it always did. What
  # bounds this test: the key may not go out before those five seconds and
  # the walk has ten to be done, where a step alone has twenty. A program
  # inside a read of one key has taken the terminal out of line mode, which
  # nothing else does: it gets its key without that wait. There the bound is
  # that bash starts and reaches its read in under five seconds.
  PTY_CLI=bash
  export PTYDRIVE_BLIND=1
  run pty_walk 24x80 -c 'read -r line; printf "got %s\\r\\n" "$line"' -- "key:abc<ENTER>" "wait:got abc" exit
  assert_success
  run pty_first_key_ms
  assert_success
  local ms="$output"
  run test "$ms" -ge 5000
  assert_success
  run test "$ms" -lt 10000
  assert_success
  run pty_row end 2
  assert_output "got abc"
  # The deadline of a step ends the wait where it is the shorter one.
  PTYDRIVE_DEADLINE=2 run pty_walk 24x80 -c 'read -r line; printf "got %s\\r\\n" "$line"' -- "key:abc<ENTER>" "wait:got abc" exit
  assert_success
  run pty_first_key_ms
  ms="$output"
  run test "$ms" -ge 2000
  assert_success
  run test "$ms" -lt 5000
  assert_success
  # One key at a time and no word: no wait for a word that never comes.
  run pty_walk 24x80 -c 'read -rsn1 k; printf "got %s\\r\\n" "$k"' -- key:x "wait:got x" exit
  assert_success
  run pty_first_key_ms
  ms="$output"
  run test "$ms" -lt 5000
  assert_success
  run pty_row end 1
  assert_output "got x"
}

# The milliseconds from the first byte the program of the last walk wrote to
# its first key.
pty_quiet_ms() {
  python3 -c 'import json, sys
events = json.load(open(sys.argv[1]))["events"]
wrote = next(e["ms"] for e in events if e["t"] == "out")
key = next(e["ms"] for e in events if e["t"] == "key")
print(key - wrote)' "$PTY_TAPE"
}

@test "egress pty: after a program's first byte its first key waits for the screen to be still, a tenth of a second where the driver is blind" {
  # A program that asks for a typed line leaves the terminal in line mode
  # with echo on. Nothing but a screen that stays still tells a blind driver
  # that such a prompt is whole, so the first key waits for the moment of
  # quiet the asks step waits for too: a tenth of a second blind, three
  # hundredths where /proc shows the program asleep. What bounds this test:
  # the key may not come sooner than that after the program's first byte. A
  # busy host makes the wait longer and never shorter, so there is no upper
  # bound here to miss.
  PTY_CLI=bash
  export PTYDRIVE_BLIND=1
  run pty_walk 24x80 -c 'printf "name: "; read -r line; printf "got %s\\r\\n" "$line"' -- "key:abc<ENTER>" "wait:got abc" exit
  assert_success
  run pty_quiet_ms
  assert_success
  run test "$output" -ge 100
  assert_success
  run pty_row end 2
  assert_output "got abc"
  # As the host is. A Mac is blind here too and waits its tenth.
  unset PTYDRIVE_BLIND
  run pty_walk 24x80 -c 'printf "name: "; read -r line; printf "got %s\\r\\n" "$line"' -- "key:abc<ENTER>" "wait:got abc" exit
  assert_success
  run pty_quiet_ms
  assert_success
  run test "$output" -ge 30
  assert_success
}

# The milliseconds from the first key of the last walk to its last key.
pty_keys_span_ms() {
  python3 -c 'import json, sys
keys = [e["ms"] for e in json.load(open(sys.argv[1]))["events"] if e["t"] == "key"]
print(keys[-1] - keys[0])' "$PTY_TAPE"
}

@test "egress pty: once a program has written, no later key of a walk waits for a moment of quiet again: thirty keys of a typed line go out in a fraction of the three seconds that would take" {
  # The wait for a program's first word is for the first key of a walk and
  # for nothing after it. Were every key held for the moment of quiet, each
  # key of a typed line would cost a blind driver a tenth of a second more
  # and the walks of the screens would run longer on a Mac with every test
  # green. What bounds this test: thirty keys after the first, each a step
  # of its own. Held for a moment of quiet each they took 3.7 seconds when
  # that was tried. As the driver is they go out in one burst, a thousandth
  # of a second or two on an idle host, so the bound of a second and a half
  # is far from both.
  PTY_CLI=bash
  export PTYDRIVE_BLIND=1
  local steps=() typed="" i=0
  while [ "$i" -lt 31 ]; do
    steps+=("key:a")
    typed="${typed}a"
    i=$((i + 1))
  done
  run pty_walk 24x80 -c 'printf "name: "; read -r line; printf "got %s\\r\\n" "$line"' -- "${steps[@]}" "key:<ENTER>" "wait:got $typed" exit
  assert_success
  run pty_row end 2
  assert_output "got $typed"
  run pty_keys_span_ms
  assert_success
  run test "$output" -lt 1500
  assert_success
}

@test "egress pty: PTYDRIVE_BLIND=1 does blind the driver: its key goes to a program still at work, which a driver that reads /proc holds until the program reads" {
  # Every run of these files under PTYDRIVE_BLIND=1 stands for a run on a
  # Mac. Were the variable read by nothing, such a run would be one with
  # /proc that reads as proof of a host without it. So one walk here ends
  # differently blind and seeing. Its program writes a byte, then works for
  # two seconds and more with the terminal as it found it, echo on. Only
  # then does it read one key. A blind driver takes the terminal that
  # echoes for a program that asks once the screen was still for a tenth of
  # a second: the key goes out while the program works and the terminal
  # echoes it. A driver that reads /proc sees the program run and holds the
  # key until the read, which echoes nothing. What bounds the blind half:
  # the program works twenty times as long as the blind driver waits.
  PTY_CLI=bash
  # The subject is a key the terminal echoed onto the screen, which the
  # rules exist to refuse.
  PTY_RULES=0
  local work='printf "a"; end=$((SECONDS + 3)); while [ "$SECONDS" -lt "$end" ]; do :; done; read -rsn1 k; printf "\\r\\ngot %s\\r\\n" "$k"'
  export PTYDRIVE_BLIND=1
  run pty_walk 24x80 -c "$work" -- key:x "wait:got x" exit
  assert_success
  run pty_row end 1
  assert_output "ax"
  run pty_row end 2
  assert_output "got x"
  # With /proc to read, which a Mac has not: there this half would be the
  # first one again and is left out.
  unset PTYDRIVE_BLIND
  if [ -r "/proc/$$/stat" ]; then
    run pty_walk 24x80 -c "$work" -- key:x "wait:got x" exit
    assert_success
    run pty_row end 1
    assert_output "a"
    run pty_row end 2
    assert_output "got x"
  fi
}

@test "egress pty: a Ctrl-C waits until the program has asked a tenth of a second, so it never lands between the change of the terminal's modes and the read" {
  # bash takes the terminal out of line mode as its read begins and reaches
  # the read itself a moment later. A trapped INT in that moment is only
  # noted and the read waits for the next key, so the screen stands as if
  # Ctrl-C had never come. A blind driver sent its Ctrl-C the instant the
  # terminal left line mode: the walk session-ctrl-c of a macOS runner stood
  # that way for twenty seconds. So the driver holds such a key until the
  # program has asked for a tenth of a second.
  #
  # The program here measures that hold. It notes the time, leaves line mode,
  # writes its word and reads. The walk waits for the word, so the driver
  # first sees the program ask after the noted time and its hold ends a tenth
  # of a second later at the earliest, on the same clock. A Ctrl-C that comes
  # sooner ends the program with 3, one that comes after the hold with 130.
  # Nothing here is a race: a machine that stands still makes the time
  # longer, never shorter.
  #
  # The first form of this test was one. Its program slept 30 milliseconds
  # between the change of modes and the read and a Ctrl-C in that moment made
  # it wait for a key for good. The driver's 100 milliseconds left 70 to
  # spare. On the day of v1.6.0 a macOS runner stood still for longer and the
  # walk read "the program was still running 3 seconds on".
  PTY_CLI=bash
  cat > "$TEST_TEMP/read_hold.py" << 'PY'
import os, signal, sys, termios, time
fd = 0
old = termios.tcgetattr(fd)
st = {"t0": None}
def on_int(sig, frame):
    if st["t0"] is None:
        raise SystemExit(5)
    raise SystemExit(130 if time.monotonic() - st["t0"] >= 0.09 else 3)
signal.signal(signal.SIGINT, on_int)
new = termios.tcgetattr(fd)
new[3] &= ~(termios.ICANON | termios.ECHO)
new[6][termios.VMIN] = 1
new[6][termios.VTIME] = 0
st["t0"] = time.monotonic()
try:
    termios.tcsetattr(fd, termios.TCSADRAIN, new)
    os.write(1, b"ready> ")
    os.read(fd, 1)
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    os.write(1, b"\r\n")
sys.exit(4)
PY
  export PTYDRIVE_BLIND=1
  run pty_walk 10x40 -c 'exec python3 "$0"' "$TEST_TEMP/read_hold.py" -- "wait:ready" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  # With /proc to ask the hold is the same: a program that sleeps is in its
  # read nearly always, never beyond doubt.
  unset PTYDRIVE_BLIND
  run pty_walk 10x40 -c 'exec python3 "$0"' "$TEST_TEMP/read_hold.py" -- "wait:ready" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
}

@test "egress pty: the rules refuse the alternate screen, a cursor address and a whole-screen erase in every walk and let only a small program of the instrument off" {
  PTY_CLI=bash
  # Each small program breaks the rule screen and no other.
  run pty_walk 24x80 -c 'printf "\\033[?1049h\\033[?25lfull"; read -rsn1 k; printf "\\033[?25h\\033[?1049l"' -- wait:full key:x exit
  assert_failure 4
  assert_line "walk.tape: stop 1 (x, alt 24x80): screen: the program entered the alternate screen (ESC[?1049h). A screen is drawn in place under the command line"
  assert_line "frames: 2 stops in 1 walk, 1 broken rule"
  run pty_walk 24x80 -c 'printf "\\033[Hhome\\r\\n> "; read -rsn1 k; printf "\\r\\n"' -- "at:>" key:x exit
  assert_failure 4
  assert_line "walk.tape: stop 1 (x, main 24x80): screen: the program put the cursor at an address 1 time (ESC[H or ESC[<row>;<col>H). A screen is drawn from the row its cursor waits on"
  assert_line "frames: 2 stops in 1 walk, 1 broken rule"
  run pty_walk 24x80 -c 'printf "one\\r\\n\\033[2;1Htwo\\r\\n\\033[3;1H> "; read -rsn1 k; printf "\\r\\n"' -- "at:>" key:x exit
  assert_failure 4
  assert_line --partial "screen: the program put the cursor at an address 2 times"
  assert_line "frames: 2 stops in 1 walk, 1 broken rule"
  run pty_walk 24x80 -c 'printf "\\033[2Jwiped\\r\\n> "; read -rsn1 k; printf "\\r\\n"' -- "at:>" key:x exit
  assert_failure 4
  assert_line "walk.tape: stop 1 (x, main 24x80): screen: the program erased the whole screen 1 time (ESC[2J). A screen erases its own rows and no other"
  assert_line "frames: 2 stops in 1 walk, 1 broken rule"
  # After the last key as well: what a program writes on its way out counts.
  run pty_walk 24x80 -c 'printf "> "; read -rsn1 k; printf "\\033[2J\\033[Hbye\\r\\n"' -- "at:>" key:x exit
  assert_failure 4
  assert_line --partial "stop 2 (end, main 24x80): screen: the program erased the whole screen 1 time"
  assert_line --partial "stop 2 (end, main 24x80): screen: the program put the cursor at an address 1 time"
  # The tests of the instrument run small programs that take the whole
  # screen on purpose. They say so and are let off this one rule.
  PTY_FULL_SCREEN=1
  run pty_walk 24x80 -c 'printf "\\033[?1049h\\033[?25l\\033[H\\033[2Jfull"; read -rsn1 k; printf "\\033[?25h\\033[?1049l"' -- wait:full key:x exit
  assert_success
  # Only a program run by bash is let off. A walk of cleat, or of a script
  # that runs cleat, is refused before it starts.
  PTY_CLI="$CLI"
  run pty_walk 24x80 egress -- frame key:q exit
  assert_failure 5
  assert_output --partial "PTY_FULL_SCREEN is for the small programs of the instrument's own tests"
  # The other way off the rule is shut to a walk of cleat as well: every
  # rule turned off.
  PTY_FULL_SCREEN=0
  PTY_RULES=0
  run pty_walk 24x80 egress -- frame key:q exit
  assert_failure 5
  assert_output --partial "PTY_RULES=0 is for the small programs of the instrument's own tests"
  # With neither asked for the same walk runs and keeps the rule.
  PTY_RULES=1
  run pty_walk 24x80 egress -- frame key:q exit
  assert_success
}

@test "egress pty: the rules refuse a row at the edge, a wrapped line, a scrolled full screen, an address outside the window, text after the cursor and an empty full screen" {
  PTY_CLI=bash
  # Three of these small programs take the whole screen or put the cursor at
  # an address on purpose. Their subject is another rule.
  PTY_FULL_SCREEN=1
  # Clean first: a program that keeps every rule passes.
  run pty_walk 24x80 -c 'printf "one\\r\\ntwo\\r\\n> "; read -rsn1 k; printf "\\r\\ndone\\r\\n"' -- "at:>" key:x exit
  assert_success
  run pty_walk 24x80 -c 'printf "%080d" 0; read -rsn1 k; printf "\\r\\n"' -- wait:0000 key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): edge: row 1 reaches column 80 of 80"
  run pty_walk 24x80 -c 'printf "%081d" 0; read -rsn1 k; printf "\\r\\n"' -- wait:0000 key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): wrap: 1 line ran past the last column"
  # The first stop on the full screen may follow lines printed as it opened.
  # A scroll between two stops there is a frame taller than the window.
  run pty_walk 24x80 -c 'printf "\\033[?1049h\\033[?25l\\033[Hfirst"; read -rsn1 k; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26; do printf "\\r\\nrow $i"; done; read -rsn1 k; printf "\\033[?25h\\033[?1049l"' -- wait:first key:x "wait:row 26" key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, alt 24x80): scroll: the full screen scrolled 3 rows"
  run pty_walk 24x80 -c 'printf "\\033[30;1Hlow"; read -rsn1 k; printf "\\r\\n"' -- wait:low key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): outside: 1 cursor address beyond the window"
  run pty_walk 24x80 -c 'printf "name: old\\r"; read -rsn1 k; printf "\\r\\n"' -- "wait:name: old" key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): cursor: the cursor shows at row 1 column 1 with text to its right: name: old"
  run pty_walk 24x80 -c 'printf "\\033[?1049h\\033[?25l"; read -rsn1 k; printf "\\033[?25h\\033[?1049lback\\r\\n"' -- key:x wait:back exit
  assert_failure 4
  assert_output --partial "stop 1 (x, alt 24x80): empty: the program waits for a key on an empty full screen"
}

@test "egress pty: the rules refuse a screen redrawn a row lower, half a character, colour left on, a prompt left mid line, text left below it and a hidden cursor" {
  PTY_CLI=bash
  # Eight rows redrawn in place, the second time one row lower.
  run pty_walk 24x80 -c 'printf "\\033[?25l"; for i in 1 2 3 4 5 6 7 8; do printf "row $i\\r\\n"; done; read -rsn1 k; printf "\\033[7A\\033[2K\\r"; for i in 1 2 3 4 5 6 7 8; do printf "row $i\\033[K\\r\\n"; done; printf "again"; read -rsn1 k; printf "\\r\\n\\033[?25h"' -- "wait:row 8" key:x wait:again key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, main 24x80): moved: a screen redrawn in place moved 1 row down"
  run pty_walk 24x80 -c 'printf "cut \\342\\226 here"; read -rsn1 k; printf "\\r\\n"' -- wait:here key:x exit
  assert_failure 4
  assert_output --partial "broken: row 1 holds a character cut in half"
  run pty_walk 24x80 -c 'printf "\\033[0;31mred\\r\\n"' -- wait:red exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): colour: left on for the shell: fg=red"
  run pty_walk 24x80 -c 'printf "no newline"' -- "wait:no newline" exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): column: the cursor ends at column 11, so the shell's prompt starts mid line: no newline"
  run pty_walk 24x80 -c 'printf "one\\r\\ntwo\\r\\nthree\\033[2A\\r"' -- wait:three exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): below: text is left below the cursor on row 2: two"
  run pty_walk 24x80 -c 'printf "\\033[?25lgone\\r\\n"' -- wait:gone exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): restored: exit 0, TERMINAL NOT SANE (cursor hidden)"
}

# A small screen redrawn in place, for the rules of such a screen. The
# functions a test's own line of program calls, then that line, as
# $TEST_TEMP/small.prog. Run by: pty_walk <size> "$TEST_TEMP/small.prog".
#   paint <n>        a frame of n lines from the cursor's row, as the screen
#                    kit paints one: each line with ESC[K after its text, a
#                    newline between two lines and none after the last,
#                    ESC[J, then the cursor back on the first line, column 1
#   paint <n> nl     with a newline after the last line too, so the frame
#                    takes one row more than it has lines
#   paint <n> short  with the way back up one row short, so the cursor waits
#                    on the second line
#   leave <n>        from the first line of a frame of n lines to the line
#                    under it, the cursor shown again
#   hints <text> [bold|plain]
#                    a frame of three lines whose last is <text>: dim, as the
#                    key hints of a screen are, or bold, or in no colour
small_screen() {                         # <program>
  cat > "$TEST_TEMP/small.prog" <<'SH'
paint() {
  local n="$1" how="${2:-}" i=1 up out=""
  while [ "$i" -le "$n" ]; do
    out="${out}line $i of $n"$'\033[K'
    if [ "$i" -lt "$n" ] || [ "$how" = nl ]; then out="${out}"$'\r\n'; fi
    i=$(( i + 1 ))
  done
  out="${out}"$'\033[J\r'
  up=$(( n - 1 ))
  if [ "$how" = nl ]; then up="$n"; fi
  if [ "$how" = short ]; then up=$(( n - 2 )); fi
  if [ "$up" -gt 0 ]; then out="${out}"$'\033['"${up}A"; fi
  printf '%s' "$out"
}
shell_lines() { local i=1; while [ "$i" -le "$1" ]; do printf 'shell line %d\r\n' "$i"; i=$(( i + 1 )); done; }
hide() { printf '\033[?25l'; }
key() { IFS= read -rsn1 _; }
leave() { if [ "$1" -gt 1 ]; then printf '\033[%dB' "$(( $1 - 1 ))"; fi; printf '\r\n\033[?25h'; }
hints() {
  local sgr=$'\033[2m'
  if [ "${2:-}" = bold ]; then sgr=$'\033[1m'; fi
  if [ "${2:-}" = plain ]; then sgr=""; fi
  printf '  A screen\033[K\r\n\033[K\r\n  %s%s\033[0m\033[K\033[J\r\033[2A' "$sgr" "$1"
}
SH
  printf '%s\n' "$1" >> "$TEST_TEMP/small.prog"
}

@test "egress pty: the rules let a screen redrawn in place fill all but one row, grow by exactly the rows it lacks and begin again under printed lines" {
  PTY_CLI=bash
  # Nine lines under one line of the shell in a window of ten rows, drawn
  # twice where they stand, then four: nothing scrolls and nothing moves.
  small_screen 'shell_lines 1; hide; paint 9; key; paint 9; key; paint 4; key; leave 4'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x frame key:x exit
  assert_success
  run pty_check stops
  assert_line --regexp '^stop 2 \(x, main 10x40\), cursor hidden, at [0-9]+ ms, 0 wraps, 0 scrolls$'
  # Three lines from row 7, then six from the same row. Rows 7 to 12 do not
  # exist in a window of ten, so the terminal scrolls by the two that are
  # missing and the frame stands two rows higher. Drawn again it scrolls no
  # more. A shorter frame after it leaves what is above alone.
  small_screen 'shell_lines 6; hide; paint 3; key; paint 6; key; paint 6; key; paint 2; key; leave 2'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x frame key:x frame key:x exit
  assert_success
  run pty_check stops
  assert_line --regexp '^stop 2 \(x, main 10x40\), cursor hidden, at [0-9]+ ms, 0 wraps, 2 scrolls$'
  assert_line --regexp '^stop 3 \(x, main 10x40\), cursor hidden, at [0-9]+ ms, 0 wraps, 0 scrolls$'
  assert_line --regexp '^stop 4 \(x, main 10x40\), cursor hidden, at [0-9]+ ms, 0 wraps, 0 scrolls$'
  # The frame is left with its cursor shown, lines are printed under it and a
  # new frame begins under those. It may scroll as it opens: it is no redraw
  # of the frame above.
  small_screen 'shell_lines 6; hide; paint 3; key; leave 3; printf "a receipt\r\nand its second line\r\n\r\n"; hide; paint 3; key; leave 3'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_success
  run pty_check stops
  assert_line --regexp '^stop 2 \(x, main 10x40\), cursor hidden, at [0-9]+ ms, 0 wraps, 5 scrolls, cursor shown on the way$'
}

@test "egress pty: the rules refuse a screen redrawn in place that scrolls a row more or a row less than it lacks, is as tall as the window, is drawn a row lower, goes on under printed lines or parks its cursor off the start of its first line" {
  PTY_CLI=bash
  # A newline after the last line: six lines from row 7 lack two rows and
  # the terminal scrolled three.
  small_screen 'shell_lines 6; hide; paint 3 nl; key; paint 6 nl; key; leave 7'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, main 10x40): scroll: a screen redrawn in place scrolled 3 rows where its height asks for 2"
  # Drawn from the row above the one its cursor waited on: one row scrolled
  # where two are missing. The frame is not where it was either.
  small_screen 'shell_lines 6; hide; paint 3; key; printf "\033[1A"; paint 6; key; leave 6'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, main 10x40): scroll: a screen redrawn in place scrolled 1 row where its height asks for 2"
  assert_output --partial "stop 2 (x, main 10x40): moved: a screen redrawn in place moved 1 row up"
  # Ten lines in a window of ten rows. Nothing scrolls. Nothing of what was
  # above is left in view.
  small_screen 'hide; paint 10; key; leave 10'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 10x40): origin: a screen redrawn in place is 10 rows tall in a window of 10, where 9 is the most that leaves a row of what was above"
  # The way back up one row short. Three lines are too few for an eye that
  # compares rows: the cursor's row says it.
  small_screen 'shell_lines 1; hide; paint 3 short; key; paint 3 short; key; leave 2'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, main 10x40): moved: a screen redrawn in place moved 1 row down"
  # Lines printed under a frame and a second frame under those, the cursor
  # never shown in between: to a person the screen jumped.
  small_screen 'shell_lines 6; hide; paint 3; key; printf "\033[2B\r\na receipt\r\nand its second line\r\n\r\n"; paint 3; key; leave 3'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_failure 4
  assert_output --partial "stop 2 (x, main 10x40): scroll: a screen redrawn in place scrolled 5 rows where its height asks for 0"
  assert_output --partial "stop 2 (x, main 10x40): moved: a screen redrawn in place moved 6 rows down"
  # The cursor back on the first line and not in its first column.
  small_screen 'shell_lines 1; hide; printf "one\033[K\r\ntwo\033[K\033[J\033[1A"; key; printf "\r\033[1B\r\n\033[?25h"'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 10x40): origin: the hidden cursor of a screen redrawn in place waits at row 2 column 4, not in column 1: one"
  # The cursor on an empty line above the frame, where the menus of cleat
  # session and cleat account park it today.
  small_screen 'shell_lines 1; hide; printf "\033[K\r\none\033[K\r\ntwo\033[K\033[J\r\033[2A"; key; printf "\033[2B\r\n\033[?25h"'
  run pty_walk 10x40 "$TEST_TEMP/small.prog" -- frame key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 10x40): origin: the hidden cursor of a screen redrawn in place waits on row 2, which is empty, not on the first line of its frame"
}

@test "egress pty: the rules hold the key hints of a screen redrawn in place to the first and the last item every screen has and the keys command lists every item" {
  PTY_CLI=bash
  # The key hints of a screen that would save something, then those of a
  # list that only shows.
  small_screen 'hide; hints "↑/↓ move  space toggle  → open  ⏎ save  esc back  q cancel"; key; hints "↑/↓ move  ⏎ rename or delete  q close"; key; leave 3'
  run pty_walk 10x80 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_success
  run pty_check keys
  assert_output "esc back
q cancel
q close
space toggle
↑/↓ move
→ open
⏎ rename or delete
⏎ save
keys: 8 items in the key hints of 1 walk"
  # Another word for the keys that move.
  small_screen 'hide; hints "↑/↓ choose  ⏎ save  q cancel"; key; leave 3'
  run pty_walk 10x80 "$TEST_TEMP/small.prog" -- frame key:x exit
  assert_failure 4
  assert_output --partial 'stop 1 (x, main 10x80): keys: the key hints start with "↑/↓ choose", not with "↑/↓ move": ↑/↓ choose  ⏎ save  q cancel'
  # A second meaning for q.
  small_screen 'hide; hints "↑/↓ move  ⏎ choose  q back"; key; leave 3'
  run pty_walk 10x80 "$TEST_TEMP/small.prog" -- frame key:x exit
  assert_failure 4
  assert_output --partial 'stop 1 (x, main 10x80): keys: the key hints end with "q back", not with "q cancel" or "q close": ↑/↓ move  ⏎ choose  q back'
  # Another word for leaving, then key hints that name no way out at all.
  small_screen 'hide; hints "↑/↓ move  ⏎ save  q quit"; key; hints "↑/↓ move  space toggle  ⏎ save"; key; leave 3'
  run pty_walk 10x80 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_failure 4
  assert_output --partial 'stop 1 (x, main 10x80): keys: the key hints end with "q quit", not with "q cancel" or "q close"'
  assert_output --partial 'stop 2 (x, main 10x80): keys: the key hints end with "⏎ save", not with "q cancel" or "q close"'
  # The label of a typed field is bold and a line in no colour is no key
  # hint row: neither is read as key hints, so neither breaks the rule and
  # no item of theirs is listed.
  small_screen 'hide; hints "Find a service > git" bold; key; hints "any words  at all" plain; key; leave 3'
  run pty_walk 10x80 "$TEST_TEMP/small.prog" -- frame key:x frame key:x exit
  assert_success
  run pty_check keys
  assert_output "keys: 0 items in the key hints of 1 walk"
}

# A screen made of lines, for the rules of a screen's grammar. The program is
# one call of frame: every argument a line, drawn as the screen kit paints a
# frame, then one key and the way out. B D A E G C are bold, dim, amber, red,
# green and cyan and R resets, so a line reads as the builders write it.
# Into $TEST_TEMP/grammar.prog. Run by: pty_walk <size> "$TEST_TEMP/grammar.prog".
#
# It turns the echo off before its first frame, as a screen of the kit does
# (_ui_echo_off). A driver that cannot see the program sleep (a Mac) sends
# the key a moment after the frame stood still. Where the program had not
# reached its read by then, the terminal echoed the key into the title row
# of the frame and the rules read a frame nobody drew: on a loaded macOS
# runner test 60 failed that way on 2026-12-03.
grammar_screen() {                       # <line>...
  {
    cat <<'SH'
stty -echo 2>/dev/null
B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'; A=$'\033[38;5;214m'; E=$'\033[0;31m'; G=$'\033[0;32m'; C=$'\033[0;36m'
frame() {
  local out="" n=$# first=1 line
  for line in "$@"; do
    if [ "$first" = 0 ]; then out="${out}"$'\r\n'; fi
    first=0
    out="${out}${line}"$'\033[K'
  done
  out="${out}"$'\033[J\r'
  if [ "$n" -gt 1 ]; then out="${out}"$'\033['"$(( n - 1 ))A"; fi
  printf '\n\033[?25l%s' "$out"
  IFS= read -rsn1 _
  if [ "$n" -gt 1 ]; then printf '\033[%dB' "$(( n - 1 ))"; fi
  printf '\r\n\n\033[?25h'
}
SH
    printf 'frame'
    printf ' "%s"' "$@"
    printf '\nstty echo 2>/dev/null\n'
  } > "$TEST_TEMP/grammar.prog"
}

# The lines of a screen that keeps every rule: a title, a context line, a
# warning in the head, a label with a counter, a row of every mark, a tag
# after an exclamation mark, a pane with a warning and a refusal of two lines
# each, a status line and the key hints. A test changes one line of it.
grammar_lines() {
  GL=(
    '  ${B}Cleat trust${R} ${D}(projects whose .cleat you approved)${R}'
    '  ${D}File: ~/.config/cleat/trusted · every box${R}'
    '  ${A}! A demo of the screen kit.${R}'
    ''
    '  ${D}Projects (space toggles)                 1-4 of 9${R}'
    '  ${C}▸${R} [${G}✔${R}] ${B}api-server${R}  ~/work/api-server   ${A}! changed${R}'
    '    [${D}·${R}] web         ${D}~/work/web${R}'
    '    [${G}-${R}] docs        ${D}~/work/docs          now${R}'
    '    [${E}✖${R}] old-site    ${D}~/work/old-site${R}'
    '    ${G}●${R} Custom        ${D}pick them yourself${R}'
    '    ${D}○${R} Claude only'
    ''
    '    ${A}! Its .cleat changed since you approved it.${R}'
    '    ${A}  Cleat asks again at its next start.${R}'
    '    ${E}✖ That is no path.${R}'
    '    ${E}  It starts with neither / nor ~/.${R}'
    '    ${D}Sure! No warning in the middle of words.${R}'
    ''
    '  ${D}On save:${R} 3 trusted, 2 forgotten'
    '  ${D}↑/↓ move  space toggle  ⏎ save  q cancel${R}'
  )
}

@test "egress pty: the rules of a screen's grammar pass a frame made as the builders make one and hold every walk of anything but a small program to them" {
  PTY_CLI=bash
  grammar_lines
  grammar_screen "${GL[@]}"
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x exit
  assert_success
  run pty_check frames --grammar
  assert_success
  assert_output "frames: 2 stops in 1 walk, 0 broken rules"
  # A typed field in place of the key hints: a bold label that ends in " >".
  GL[19]='  ${B}Project path >${R} ~/work/si'
  grammar_screen "${GL[@]}"
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x exit
  assert_success
  run pty_check frames --grammar
  assert_success
  # A screen with no status line and no pane keeps them as well.
  grammar_screen '  ${B}Title 1 of the walk${R}' '  ${D}0 KB apparent${R}' '' '  ${C}▸${R} ${B}Rename${R}  Give it a name' '' '  ${D}↑/↓ move  ⏎ choose  esc back  q close${R}'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x exit
  assert_success
  run pty_check frames --grammar
  assert_success
  # The same broken frame is quiet without the option, which a walk of a
  # small program run by bash gets. Under any other name the walk is held
  # to the grammar with no switch to turn it off and no name that lets it
  # off one rule: until 2026-11 PTY_KNOWN=margin did.
  grammar_lines
  GL[1]=' ${D}File: one column too far left${R}'
  grammar_screen "${GL[@]}"
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x exit
  assert_success
  run pty_check frames
  assert_success
  printf '#!/usr/bin/env bash\nexec bash "%s"\n' "$TEST_TEMP/grammar.prog" > "$TEST_TEMP/a-screen"
  chmod +x "$TEST_TEMP/a-screen"
  PTY_CLI="$TEST_TEMP/a-screen"
  run pty_walk 24x80 -- frame key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): margin: row 3 has text in column 2, where columns 1 and 2 are blank:  File: one column too far left"
  PTY_KNOWN=margin
  run pty_walk 24x80 -- frame key:x exit
  assert_failure 4
  assert_output --partial "stop 1 (x, main 24x80): margin: row 3 has text in column 2"
  refute_output --partial "known"
}

@test "egress pty: the rules of a screen's grammar refuse text in the margin, a title that is no bold name with a dim parenthesis, a mark out of its colour or its column, a warning or a refusal that is not one colour on every line of it and a foot that is no key hints under a blank line" {
  PTY_CLI=bash
  # One line of the good screen changed, the walk, then what the rules say.
  _broken() {                            # <index> <line>
    grammar_lines
    GL[$1]="$2"
    grammar_screen "${GL[@]}"
    pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x exit || return 9
    python3 "$PTYCHECK" frames --grammar "$PTY_TAPE"
  }
  # margin: a character in column 1 or 2.
  run _broken 6 ' x  [${D}·${R}] web'
  assert_failure 1
  assert_line "walk.tape: stop 1 (x, main 24x80): margin: row 8 has text in column 2, where columns 1 and 2 are blank:  x  [·] web"
  assert_line "frames: 2 stops in 1 walk, 1 broken rule"
  # title: not bold, bold from another column, words after the name that
  # are no dim parenthesis, a parenthesis that is not dim.
  run _broken 0 '  Cleat trust ${D}(projects whose .cleat you approved)${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): title: the first row of the frame does not start with a bold run in column 3: Cleat trust (projects whose .cleat you approved)"
  run _broken 0 '    ${B}Cleat trust${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): title: the first row of the frame does not start with a bold run in column 3: Cleat trust"
  run _broken 0 '  ${B}Cleat trust${R} ${D}projects whose .cleat you approved${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): title: after its bold name the first row of the frame holds something other than one space and one dim run in a parenthesis: Cleat trust projects whose .cleat you approved"
  run _broken 0 '  ${B}Cleat trust${R} (projects whose .cleat you approved)'
  assert_line --partial "title: after its bold name the first row of the frame holds something other than one space and one dim run in a parenthesis"
  run _broken 0 '  ${B}Cleat trust${R}  ${D}(two spaces before it)${R}'
  assert_line --partial "title: after its bold name the first row of the frame holds something other than one space and one dim run in a parenthesis"
  # A parenthesis that was cut ends in the ellipsis and passes.
  run _broken 0 '  ${B}Cleat trust${R} ${D}(projects whose .cleat …${R}'
  assert_success
  # mark: a second cursor, a cursor out of its colour or its column, a tick
  # and a dot out of theirs.
  run _broken 7 '  ${C}▸${R} [${G}-${R}] docs'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the frame holds 2 ▸, where one row at most is under the cursor"
  run _broken 5 '  ▸ [${G}✔${R}] ${B}api-server${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ▸ at row 7 column 3 is not cyan in column 3: ▸ [✔] api-server"
  run _broken 5 '    ${C}▸${R} ${B}api-server${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ▸ at row 7 column 5 is not cyan in column 3: ▸ api-server"
  run _broken 5 '  ${C}▸${R} [✔] ${B}api-server${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ✔ at row 7 column 6 is not green: ▸ [✔] api-server"
  run _broken 6 '    [·] web'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the · in the box at row 8 column 6 is not dim: [·] web"
  run _broken 8 '    [✖] old-site'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ✖ at row 10 column 6 is not red: [✖] old-site"
  run _broken 9 '    ● Custom'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ● at row 11 column 5 is not green: ● Custom"
  run _broken 10 '    ○ Claude only'
  assert_line "walk.tape: stop 1 (x, main 24x80): mark: the ○ at row 12 column 5 is not dim: ○ Claude only"
  # A middle dot outside a box is a word like any other, as on the good
  # screen's second line.
  # warning: the text after the mark in another colour, the line that goes
  # on dim, the same for a refusal, a tag after an exclamation mark that is
  # not amber to the end of its row.
  run _broken 12 '    ${A}!${R} ${D}Its .cleat changed since you approved it.${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): warning: row 14 holds \"! \" and is not amber from there to its end (column 7 is not): ! Its .cleat changed since you approved it."
  run _broken 13 '    ${D}  Cleat asks again at its next start.${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): warning: row 15 goes on with the \"! \" of row 14 and is not amber on all of it (column 7 is not): Cleat asks again at its next start."
  run _broken 14 '    ${E}✖${R} That is no path.'
  assert_line "walk.tape: stop 1 (x, main 24x80): warning: row 16 holds \"✖ \" and is not red from there to its end (column 7 is not): ✖ That is no path."
  run _broken 15 '    ${D}  It starts with neither / nor ~/.${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): warning: row 17 goes on with the \"✖ \" of row 16 and is not red on all of it (column 7 is not): It starts with neither / nor ~/."
  run _broken 5 '  ${C}▸${R} [${G}✔${R}] ${B}api-server${R}  ~/work/api-server   ${D}! changed${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): warning: row 7 holds \"! \" and is not amber from there to its end (column 41 is not): ▸ [✔] api-server  ~/work/api-server   ! changed"
  run _broken 2 '  ${A}! A demo of the screen kit.${R} ${D}→ shows more.${R}'
  assert_line --partial "warning: row 4 holds \"! \" and is not amber from there to its end (column 31 is not)"
  # foot: a last row that is neither dim key hints nor a field, a row
  # right above the key hints that is no status line, a status line with no
  # blank line above it.
  run _broken 19 '  ↑/↓ move  space toggle  ⏎ save  q cancel'
  assert_line "walk.tape: stop 1 (x, main 24x80): foot: the last row of the frame is neither dim from column 3 to its end nor a typed field (a bold label that ends in \" >\"): ↑/↓ move  space toggle  ⏎ save  q cancel"
  run _broken 19 '    ${D}↑/↓ move  space toggle  ⏎ save  q cancel${R}'
  assert_line --partial "foot: the last row of the frame is neither dim from column 3 to its end nor a typed field"
  run _broken 19 '  ${B}Project path${R} ~/work/si'
  assert_line --partial "foot: the last row of the frame is neither dim from column 3 to its end nor a typed field"
  run _broken 18 '    ${D}On save:${R} 3 trusted, 2 forgotten'
  assert_line "walk.tape: stop 1 (x, main 24x80): foot: the row above the last row of the frame is neither empty nor a status line in column 3 with an empty row above it: On save: 3 trusted, 2 forgotten"
  run _broken 17 '    ${D}A pane line with no blank line under it.${R}'
  assert_line "walk.tape: stop 1 (x, main 24x80): foot: the row above the last row of the frame is neither empty nor a status line in column 3 with an empty row above it: On save: 3 trusted, 2 forgotten"
}

# The good screen, one key, then the same frame painted again with a typed
# field open on its last line, as the screen kit opens one: the frame from
# the row the cursor waits on, then the cursor down to the last line and
# shown after the label and what was typed. <index> <line> changes one line
# of the frame under the field. <typed> is what stands after the label.
# With GRAMMAR_FIELD_GROWS=1 three lines are printed above the region, so the
# first frame ends on the last row of a window of 24. The frame under the
# field is then one pane line taller: the terminal scrolls a row as it is
# painted and the frame's first line is one row higher than the row the
# hidden cursor waited on.
# With GRAMMAR_AGAIN_TYPED set the field takes one more key and the frame is
# painted again under the open field, as the kit paints one from a field: the
# cursor hidden and taken back to the frame's first line, the frame, then
# the field's row with that text typed after what stood there. So the walk
# stops twice inside one field. GRAMMAR_AGAIN_INDEX and GRAMMAR_AGAIN_LINE
# change one line of that second frame alone.
grammar_field_screen() {                 # <typed> [<index> <line>]
  local good i field lead=""
  grammar_lines
  good=("${GL[@]}")
  GL[19]='  ${B}Project path >${R} '"$1"
  if [ -n "${2:-}" ]; then GL[$2]="$3"; fi
  if [ "${GRAMMAR_FIELD_GROWS:-0}" = 1 ]; then
    lead='printf "one\\r\\ntwo\\r\\nthree\\r\\n"'
    GL=("${GL[@]:0:17}" '    ${D}One more line of the pane.${R}' "${GL[@]:17}")
  fi
  field="${GL[${#GL[@]}-1]}"
  {
    printf '%s\n' 'stty -echo 2>/dev/null' "$lead"
    cat <<'SH'
B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'; A=$'\033[38;5;214m'; E=$'\033[0;31m'; G=$'\033[0;32m'; C=$'\033[0;36m'
paint() {
  local out="" first=1 line
  for line in "$@"; do
    if [ "$first" = 0 ]; then out="${out}"$'\r\n'; fi
    first=0
    out="${out}${line}"$'\033[K'
  done
  printf '%s\033[J\r\033[%dA' "$out" "$(( $# - 1 ))"
}
printf '\n\033[?25l'
SH
    printf 'paint'
    printf ' "%s"' "${good[@]}"
    printf '\nIFS= read -rsn1 _\npaint'
    printf ' "%s"' "${GL[@]}"
    printf '\nprintf '"'"'\\033[%%dB\\r\\033[K%%s\\033[?25h'"'"' %d "%s"\n' "$(( ${#GL[@]} - 1 ))" "$field"
    printf 'IFS= read -rsn1 _\n'
    if [ -n "${GRAMMAR_AGAIN_TYPED:-}" ]; then
      if [ -n "${GRAMMAR_AGAIN_INDEX:-}" ]; then GL[$GRAMMAR_AGAIN_INDEX]="$GRAMMAR_AGAIN_LINE"; fi
      field="${field}${GRAMMAR_AGAIN_TYPED}"
      GL[${#GL[@]}-1]="$field"
      printf 'printf '"'"'\\033[?25l\\r\\033[%%dA'"'"' %d\npaint' "$(( ${#GL[@]} - 1 ))"
      printf ' "%s"' "${GL[@]}"
      printf '\nprintf '"'"'\\033[%%dB\\r\\033[K%%s\\033[?25h'"'"' %d "%s"\n' "$(( ${#GL[@]} - 1 ))" "$field"
      printf 'IFS= read -rsn1 _\n'
    fi
    printf 'printf '"'"'\\r\\n\\n'"'"'\nstty echo 2>/dev/null\n'
  } > "$TEST_TEMP/grammar.prog"
}

@test "egress pty: the rules of a screen's grammar hold the frame above an open typed field, where a refusal stands. Nothing typed into the field is taken for a mark" {
  PTY_CLI=bash
  # The frame under a field kept every rule: three stops, the frame, the
  # field and the end.
  grammar_field_screen '~/work/si'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_success
  assert_output "frames: 3 stops in 1 walk, 0 broken rules"
  # Until 2026-11 the rules ran only where the cursor was hidden, so this
  # frame was judged by nobody: text in the margin and a refusal that goes
  # on dim, both above the field.
  grammar_field_screen '~/work/si' 1 ' ${D}File: one column too far left${R}'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_failure 1
  assert_line "walk.tape: stop 2 (y, main 24x80): margin: row 3 has text in column 2, where columns 1 and 2 are blank:  File: one column too far left"
  assert_line "frames: 3 stops in 1 walk, 1 broken rule"
  grammar_field_screen '~/work/si' 15 '    ${D}  It starts with neither / nor ~/.${R}'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_failure 1
  assert_line "walk.tape: stop 2 (y, main 24x80): warning: row 17 goes on with the \"✖ \" of row 16 and is not red on all of it (column 7 is not): It starts with neither / nor ~/."
  # The title and the marks of that frame the same way.
  grammar_field_screen '~/work/si' 0 '  Cleat trust'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_failure 1
  assert_line "walk.tape: stop 2 (y, main 24x80): title: the first row of the frame does not start with a bold run in column 3: Cleat trust"
  # What a person typed is their own text: an exclamation mark and a space
  # in it start no warning.
  grammar_field_screen '! not a warning'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ! not a warning" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_success
  # A frame under a field that is taller than the frame before it, drawn
  # where the window ends: the terminal scrolls a row and the frame is read
  # from one row higher than the hidden cursor waited on. Read from that
  # row itself its second line would be taken for a title that is not bold.
  GRAMMAR_FIELD_GROWS=1 grammar_field_screen '~/work/si'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check stops
  assert_line --regexp "^stop 2 \\(y, main 24x80\\), cursor at row 24 col 27, at [0-9]+ ms, 0 wraps, 1 scrolls, cursor shown on the way$"
  run pty_check frames --grammar
  assert_success
  assert_output "frames: 3 stops in 1 walk, 0 broken rules"
  GRAMMAR_FIELD_GROWS=1 grammar_field_screen '~/work/si' 0 '  Cleat trust'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_failure 1
  assert_line "walk.tape: stop 2 (y, main 24x80): title: the first row of the frame does not start with a bold run in column 3: Cleat trust"
  # A frame painted again under the open field, as the kit paints one when a
  # refusal first shows: a second stop inside the same field. Clean, it
  # keeps every rule: four stops, the frame, the field twice and the end.
  GRAMMAR_AGAIN_TYPED=t grammar_field_screen '~/work/si'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:t "at:Project path > ~/work/sit" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_success
  assert_output "frames: 4 stops in 1 walk, 0 broken rules"
  # A refusal that goes on dim in that second frame alone. The first stop in
  # the field is clean, so it is reported only by an instrument that still
  # knows at the second where the frame begins. A refusal stands in a pane
  # only after a first entry was refused, so the stop that shows one always
  # follows another stop inside the same field. Until 2026-11-15 no test
  # stopped twice in one field: an instrument that forgot the frame's first
  # row after the first stop judged no refusal and passed every test.
  GRAMMAR_AGAIN_TYPED=t GRAMMAR_AGAIN_INDEX=15 GRAMMAR_AGAIN_LINE='    ${D}  It starts with neither / nor ~/.${R}' grammar_field_screen '~/work/si'
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path > ~/work/si" key:t "at:Project path > ~/work/sit" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_failure 1
  assert_line "walk.tape: stop 3 (y, main 24x80): warning: row 17 goes on with the \"✖ \" of row 16 and is not red on all of it (column 7 is not): It starts with neither / nor ~/."
  assert_line "frames: 4 stops in 1 walk, 1 broken rule"
  # A row under the frame that is no field (its label is not bold) is a
  # question on printed lines and is not read as a frame: nothing is judged
  # and nothing is refused.
  grammar_field_screen 'yes' 19 '  Project path > '
  run pty_walk 24x80 "$TEST_TEMP/grammar.prog" -- frame key:x "at:Project path >" key:y exit
  assert_success
  run pty_check frames --grammar
  assert_success
  assert_output "frames: 3 stops in 1 walk, 0 broken rules"
}

@test "egress pty: nothing lets a walk off a rule by its name: not a variable of the helpers and not an option of the check" {
  # Until 2026-11 a walk could name the rules it was known to break and was
  # let off each: PTY_KNOWN for a walk, SCENE_KNOWN for a scene and --known
  # for the check. They were for the screens that were not on the screen kit
  # yet, each word with the step that would take it out. The last screen
  # moved and all three went with it, so a rule that is broken fails its
  # walk whatever the walk says.
  PTY_CLI=bash
  # Text left below the cursor at the end.
  run pty_walk 24x80 -c 'printf "one\\r\\ntwo\\r\\nthree\\033[2A\\r"' -- wait:three exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): below: text is left below the cursor on row 2: two"
  PTY_KNOWN=below
  SCENE_KNOWN="below:13"
  run pty_walk 24x80 -c 'printf "one\\r\\ntwo\\r\\nthree\\033[2A\\r"' -- wait:three exit
  assert_failure 4
  assert_output --partial "stop 1 (end, main 24x80): below: text is left below the cursor on row 2: two"
  assert_output --partial "frames: 1 stops in 1 walk, 1 broken rule"
  refute_output --partial "known"
  # The check takes no such option: it is refused, the tape is not read and
  # nothing is counted.
  run pty_check frames --known below
  assert_failure 2
  assert_output "ptycheck: frames has no option --known. Its options: --max-wraps N, --line-wraps, --full-screen, --grammar, --no-colour. No walk is let off a rule by its name."
  # Without it the same tape is judged as ever.
  run pty_check frames
  assert_failure 1
  assert_output --partial "frames: 1 stops in 1 walk, 1 broken rule"
}

@test "egress pty: the flicker check sees a whole-screen erase, a scroll and a row that went blank between two frames and nothing in a redraw that only overwrites" {
  # The subjects break the rules on purpose. Only what the redraw showed counts here.
  PTY_RULES=0
  PTY_CLI=bash
  local open='printf "\\033[?1049h\\033[?25l\\033[Hname: one\\033[K\\r\\nstate: up\\033[K\\r\\n\\033[J"; read -rsn1 k;'
  local shut='read -rsn1 k; printf "\\033[?25h\\033[?1049l"'
  # Every row written over in place, each cleared after its text: nothing shows.
  run pty_walk 24x80 -c "$open"' printf "\\033[Hname: two\\033[K\\r\\nstate: up\\033[K\\r\\n\\033[J"; '"$shut" -- frame key:x frame key:x exit
  assert_success
  run pty_check flicker --expect erases=0,scrolls=0,cells=0
  assert_success
  assert_line "flicker: 0 of 3 redraws showed something on the way: 0 whole-screen erases, 0 scrolled rows, 0 cells drawn more than once, 0 of them across two reads, the longest 0 ms"
  # The same frame after an erase of the whole screen: the row that did not
  # change went blank on the way. So did the rest.
  run pty_walk 24x80 -c "$open"' printf "\\033[H\\033[2Jname: two\\033[K\\r\\nstate: up\\033[K\\r\\n\\033[J"; '"$shut" -- frame key:x frame key:x exit
  assert_success
  run pty_check flicker --expect erases=0,scrolls=0,cells=0
  assert_failure 1
  assert_line --partial "after x, to stop 2 (x, alt 24x80): whole screen erased, 3 cells went blank and were drawn again, 13 cells changed and came back"
  assert_line "flicker: erases: expected 0, found 1"
  assert_line "flicker: cells: expected 0, found 16"
  # A row erased first and drawn a moment later, in two writes: a terminal
  # may show the gap. No erase of the whole screen.
  run pty_walk 24x80 -c "$open"' printf "\\033[H\\033[2K"; sleep 0.2; printf "name: one\\r\\nstate: up\\033[K\\r\\n\\033[J"; '"$shut" -- frame key:x frame key:x exit
  assert_success
  run pty_check flicker --expect erases=0,scrolls=0
  assert_success
  assert_line --regexp "to stop 2 \\(x, alt 24x80\\): 8 cells changed and came back, 8 of them across two reads, the longest (1[0-9][0-9]|[2-9][0-9][0-9]) ms"
  # A frame one row taller than the window scrolls it.
  run pty_walk 5x40 -c "$open"' printf "\\033[Ha\\r\\nb\\r\\nc\\r\\nd\\r\\ne\\r\\n\\033[J"; '"$shut" -- frame key:x frame key:x exit
  assert_success
  run pty_check flicker --expect scrolls=0
  assert_failure 1
  assert_line "flicker: scrolls: expected 0, found 1"
}

# ── A question only a terminal reaches ───────────────────────────────

@test "egress pty: an audit of a name off a denial row asks a person to type it again, on a typed line with its label" {
  # A name copied off a denial row goes nowhere until a person types it
  # again. Only a terminal is a person, so only a walk reaches this typed
  # line. Its label was held by no test: Host: in its place passed every one.
  mkdir -p "$HOME/.config/cleat/run/cleat-seed-1234/egress"
  printf '2026-09-26T00:00:00.000Z code=policy sub=- origin=box host=k5rw.exfil.example port=443 trunc=0\n' \
    > "$HOME/.config/cleat/run/cleat-seed-1234/egress/denials.log"
  run pty_walk 24x80 egress audit k5rw.exfil.example -- "at:Host to audit:" asks snap:waits "key:<ENTER>" exit
  assert_success
  run pty_frame waits
  assert_line "  ! This hostname came from inside the box. Retype it to audit."
  assert_line "  Host to audit:"
  # Enter alone is no host name and the audit ends there.
  run pty_frame end
  assert_line --partial "✖ Not a host name:"
  refute_output --partial "Auditing"
  run pty_verdict
  assert_output "exit 1, terminal sane"
}

@test "egress pty: --inherit asks before it widens a box and before it drops a file that does not parse. Enter alone keeps the file" {
  # Dropping a box's own egress file can widen what the box reaches, so it
  # asks first. On a pipe it refuses and names --yes, so only a terminal
  # reaches the question and only a walk can answer it. Its default is no:
  # Enter alone keeps the file. It stands at four spaces as every question.
  mkdir -p "$(dirname "$GLOBAL")" "$(dirname "$BOX_FILE")"
  printf '[egress]\nmode = open\n' > "$GLOBAL"
  printf '[egress]\nmode = strict\n' > "$BOX_FILE"
  run pty_walk 24x80 egress main --inherit -- "at:Drop it? [y/N]" asks snap:waits "key:<ENTER>" exit
  assert_success
  run pty_frame waits
  assert_line "    mode strict becomes open"
  assert_line "    Drop it? [y/N]"
  run pty_frame end
  assert_line "  ▸ Kept."
  run test -e "$BOX_FILE"
  assert_success
  # A file that does not parse refuses every launch of the box. Dropping it
  # is the way out and is asked about as well.
  printf '[egress]\nmode = strict\nmode = open\n' > "$BOX_FILE"
  run pty_walk 24x80 egress main --inherit -- "at:Drop it? [y/N]" asks snap:waits "key:<ENTER>" exit
  assert_success
  run pty_frame waits
  assert_line --partial "own egress file does not parse."
  assert_line "    Drop it? [y/N]"
  run pty_frame end
  assert_line "  ▸ Kept."
  run test -e "$BOX_FILE"
  assert_success
  # A typed y drops it.
  run pty_walk 24x80 egress main --inherit -- "at:Drop it? [y/N]" asks "key:y<ENTER>" exit
  assert_success
  run pty_frame end
  assert_line --partial "now inherits the global egress policy."
  run test -e "$BOX_FILE"
  assert_failure
}
