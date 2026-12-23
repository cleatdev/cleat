#!/usr/bin/env bash
# The scenes of the golden frames: every screen and state of the egress
# editor, of its typed form, of the screen kit's demo screen, of cleat config
# and of cleat kit with their typed forms, of cleat session and of cleat
# account with their plain lists, each as one walk.
# Sourced by test/unit/pty_screens.bats after test/pty/pty.bash. bash 3.2 safe.
#
# A scene is a function named scene_<name with _ for ->. It sets:
#   SCENE_ABOUT   one line for a person, shown in the golden file and the gallery
#   SCENE_SIZES   the windows it is walked in, as ROWSxCOLS
#   SCENE_CMD     the cleat arguments
#   SCENE_STEPS   the steps of the walk. Every snap: is a golden frame. The
#                 screen after the program ended is always kept too, as "end"
#   SCENE_GLOBAL  optional: the lines of a global policy on disk first
#   SCENE_BOX     optional: the lines of the policy file of the box main
#   SCENE_CLI     optional: "validated" walks the copy of the binary whose
#                 engine check passes, which is what a Mac with Docker Desktop
#                 shows. Without it the amber engine line takes a row
#   SCENE_LINE_WRAPS  optional: 1 lets typed lines wrap (the typed form)
#   SCENE_SEED    optional: the name of a seed of test/pty/pty.bash, planted in
#                 the scratch home before the walk (sessions, accounts,
#                 accounts_trash, accounts_gone, kit), or an answer of the
#                 docker stub for this walk (vm8)
#   SCENE_NO_COLOUR  optional: 1 walks the screen with NO_COLOR=1 (round N of
#                 v1.7.0): its frames hold bold and dim and no colour
#   SCENE_SHAPE      optional: linux walks a copy of the binary that makes the box
#                    of a Linux host, on every host. For a screen whose words follow
#                    the box: the login the boxes share and the note about a
#                    shared folder. Everything else of the host is its own
#   SCENE_CONFIG  optional: "home" has the config directory under the scratch
#                 home, ~/.config/cleat, where cleat has it by default. For a
#                 screen that shows its paths through the screen kit's
#                 _ui_path, which draws ~ the same on every bash. Without it
#                 the directory sits beside the home and no path shows a ~
#   SCENE_SCREEN  the name its screen has in _UI_SCREENS of bin/cleat (egress,
#                 config, kit, session, account), or in the list the demo adds
#                 its own to (trust). The first screen the walk stops on shows
#                 the title that list holds for the name. Never empty: every
#                 screen is on the screen kit
#   SCENE_FORM    optional: "question" for a walk of a question a launch asks
#                 before any screen (the check of a box's own image). It names
#                 no screen (SCENE_SCREEN empty). Its walk ends at the
#                 question (Ctrl-C) or goes on into the session its answer
#                 leads to, under the stand-in of docker exec: the session's
#                 end puts the terminal's modes back as it found them.
#                 "typed" for a walk in a window too small for the
#                 drawn screen, which gets its typed form or its plain list.
#                 Every screen has one such scene and one that ends in Ctrl-C.
#                 "note" for a walk that waits for no key under a frame: a
#                 list with nothing to pick, whose title stands above its
#                 note. Its window is no window too small, so it does not
#                 count as the scene of one
#   SCENE_CLI     also "demo": the walk runs test/pty/demo-screen.bash, the
#                 worked example of a screen on the kit. It runs no command of cleat
# A new scene goes in PTY_SCENES and gets its files from
# test/pty/golden.sh update.
#
# Every screen is on the screen kit, whose every frame ends in ESC[J, so the
# steps of a walk use press: and frame. A frame is kept only once the screen
# has settled: before a snap: of a prompt or a question comes at:, which
# waits for the cursor to sit after its text. A wait: is met as soon as the
# text is there, with the cursor still on its way.
#
# Every variable set here is read by test/pty/pty.bash and by the bats file.
# shellcheck disable=SC2034

PTY_SCENES="egress-front egress-custom egress-find egress-find-enter egress-add egress-review egress-off-over-strict egress-long egress-box egress-validated egress-mac egress-mac-no-colour egress-ctrl-c egress-typed-host egress-hosts-cut typed-choices typed-list demo-trust demo-window demo-project demo-field demo-resize demo-narrow demo-ctrl-c demo-small config-global config-note config-short config-save config-project config-pending config-ctrl-c config-small config-egress-off kit-list kit-models kit-enabled kit-off kit-short kit-ctrl-c kit-small session-list session-menu session-trash session-rename session-delete session-restore session-short session-narrow session-ctrl-c session-small session-emptied account-list account-menu account-trash account-use account-rename account-remove account-restore account-emptied account-short account-narrow account-ctrl-c account-small account-none image-box-ctrl-c image-box-narrow image-box-yes image-box-no image-box-enter old-box-ctrl-c old-box-yes old-box-no old-box-narrow cleat-first cleat-changed cleat-declined cleat-trust cleat-narrow cleat-ctrl-c cleat-long cleat-boxes cleat-small cleat-dropped cleat-browser-yes cleat-browser-list cleat-browser-safe"

_scene_reset() {
  SCENE_ABOUT=""
  SCENE_SIZES=""
  SCENE_CMD=()
  SCENE_STEPS=()
  SCENE_GLOBAL=()
  SCENE_BOX=()
  SCENE_CLI=""
  SCENE_LINE_WRAPS=0
  SCENE_SEED=""
  SCENE_SCREEN=""
  SCENE_FORM=""
  SCENE_CONFIG=""
  SCENE_NO_COLOUR=0
  SCENE_SHAPE=""
}

scene_egress_front() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="The front screen with no policy on disk, then each of its four choices with its pane, legend and On save line."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame snap:no-limits "press:<DOWN>" snap:development-tools "press:<DOWN>" snap:claude-only
    "press:<DOWN>" snap:custom key:q exit)
}

scene_egress_custom() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="Custom: the groups, a group ticked, a group opened, a service ticked, a service's hosts and the three modes."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER>" snap:groups "press:<SPACE>" snap:group-ticked
    "press:<DOWN><DOWN><RIGHT>" snap:group-open "press:<DOWN><DOWN><SPACE>" snap:service-ticked
    "press:<RIGHT>" snap:service-hosts "press:<LEFT><LEFT>" snap:group-partly
    "press:<UP><UP><UP><UP><RIGHT>" snap:mode-second "press:<RIGHT>" snap:mode-third key:q exit)
}

scene_egress_find() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="Find a service: its row, the prompt with text typed, the matches and one of them ticked."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" snap:find-row "key:<SPACE>" "at:Find a service >"
    snap:prompt "key:git" "at:Find a service > git" snap:typed "key:<ENTER>" frame snap:matches
    "press:<SPACE>" snap:match-ticked key:q exit)
}

scene_egress_find_enter() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="A strict policy on disk and a search in its list: the matches, then Enter with nothing to save, which keeps the editor and says how a row is ticked on the status line for one frame, then the next key."
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs")
  SCENE_STEPS=(frame "press:<RIGHT>" "press:<UP>" "key:<SPACE>" "at:Find a service >" "key:git"
    "at:Find a service > git" "key:<ENTER>" frame snap:matches "press:<ENTER>" snap:nothing-yet
    "press:<DOWN>" snap:next-key key:q exit)
}

scene_egress_add() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="Add a host: its row, the prompt, a name refused, a name taken, the review of it and the saved line."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:add-row "key:<SPACE>"
    "at:Add a host >" snap:prompt "key:not a host<ENTER>" "wait:✖" "at:Add a host >" snap:refused "key:<CTRL-U>docs.rs"
    "at:Add a host > docs.rs" "key:<ENTER>" frame snap:added "key:<ENTER>" "at:Save? [Y/n]" snap:review
    "key:<ENTER>" exit)
}

scene_egress_review() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="The review of Development tools, a no that comes back with the changes, the review of Claude only and the saved lines."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN>" "key:<ENTER>" "at:Save? [Y/n]" snap:review-development-tools "key:n<ENTER>"
    frame snap:not-saved "press:<DOWN>" "key:<ENTER>" "at:Save? [Y/n]" snap:review-claude-only "key:<ENTER>" exit)
}

scene_egress_off_over_strict() {
  SCENE_SHAPE=linux
  SCENE_SCREEN=egress
  SCENE_ABOUT="A strict policy on disk: the row it amounts to, its list, then No limits over it with the pause of a long review and the default no."
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs")
  SCENE_STEPS=(frame snap:opens "press:<RIGHT>" snap:list "press:<LEFT><UP><UP><UP>" snap:no-limits "key:<ENTER>"
    "wait:More below: any key goes on, q goes back." snap:review-first-page "key:<ENTER>"
    "at:Turn egress control off for every new box? [y/N]" snap:review-question "key:<ENTER>" frame snap:back
    key:q exit)
}

scene_egress_long() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="A long policy: eight sites and a host name of 71 characters. The windows of both lists as the cursor goes down, the name cut in its row and shown in the pane."
  SCENE_SIZES="24x80 23x60"
  SCENE_CMD=(egress)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs" "allow = crates.io"
    "allow = static.crates.io" "allow = index.crates.io"
    "allow = artifacts.build-cache.eu-central-1.internal.registry.example-company.com"
    "allow = pkg.example.org" "allow = cdn.example.org" "allow = mirror.example.net")
  SCENE_STEPS=(frame snap:opens "press:<RIGHT>" snap:list "press:<DOWN><DOWN><DOWN><DOWN><DOWN>" snap:first-site
    "press:<DOWN><DOWN><DOWN><DOWN>" snap:long-name "press:<SPACE>" snap:long-name-unticked
    "press:<SPACE><DOWN><DOWN><DOWN>" snap:last-site "press:<DOWN>" snap:add-row key:q exit)
}

scene_egress_box() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="One box under a strict policy: its two choices, its list in the inherit mode, a group ticked and the review."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress main)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs")
  SCENE_BOX=("pack = go")
  SCENE_STEPS=(frame snap:opens "press:<UP>" snap:same-as-every-box "press:<DOWN><RIGHT>" snap:list
    "press:<DOWN><DOWN><SPACE>" snap:group-ticked "key:<ENTER>" "at:Save? [Y/n]" snap:review "key:<ENTER>" exit)
}

scene_egress_validated() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="On an engine cleat has validated, as on a Mac with Docker Desktop: no engine line, down to the 22 row minimum."
  SCENE_SIZES="24x80 22x60"
  SCENE_CMD=(egress)
  SCENE_CLI=validated
  SCENE_STEPS=(frame snap:front "press:<DOWN><RIGHT>" snap:list "key:<ENTER>" "at:Save? [Y/n]" snap:review
    "key:<ENTER>" exit)
}

scene_egress_mac() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="The editor as a Mac with Docker Desktop shows it in a window of 24 rows, screen by screen as the mockups of the screen kit have it: the front screen, Custom, the Mode row, a group, a service ticked and its hosts, the tick taken off again, find with text typed, the matches, a host refused, a host added, the review, a no with the frame again and the save."
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_CLI=validated
  SCENE_STEPS=(frame "press:<DOWN>" snap:front "press:<DOWN><DOWN><ENTER>" snap:custom "press:<UP><UP>" snap:mode-row
    "press:<DOWN><DOWN><DOWN><DOWN><RIGHT>" snap:group "press:<DOWN><DOWN><SPACE><RIGHT>" snap:service-hosts
    "press:<SPACE><LEFT><LEFT><UP><UP><UP>" "key:<SPACE>" "at:Find a service >" "key:git" "at:Find a service > git"
    snap:find-typed "key:<ENTER>" frame snap:matches "press:<UP>" "key:<SPACE>" "at:Find a service >" "key:<ENTER>"
    frame "press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN>" "key:<SPACE>" "at:Add a host >"
    "key:not a host<ENTER>" "wait:✖" "at:Add a host >" snap:refused "key:<CTRL-U>docs.rs" "at:Add a host > docs.rs"
    "key:<ENTER>" frame snap:added "key:<ENTER>" "at:Save? [Y/n]" snap:review "key:n<ENTER>" frame snap:declined
    "key:<ENTER>" "at:Save? [Y/n]" "key:y<ENTER>" exit)
}

# The screen with the most states, under NO_COLOR: every state of it is told
# by a glyph or by bold and dim (round N of v1.7.0).
scene_egress_mac_no_colour() {
  scene_egress_mac
  SCENE_ABOUT="The walk of egress-mac under NO_COLOR: each state is told by its mark, the row under the cursor by bold and an aside by dim. No colour."
  SCENE_NO_COLOUR=1
}

scene_egress_ctrl_c() {
  SCENE_SCREEN=egress
  SCENE_ABOUT="The editor left with Ctrl-C from the Custom list: the frame stays, one blank line under it and no closing line."
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER>" "key:<CTRL-C>" exit)
}

scene_typed_choices() {
  SCENE_SCREEN=egress
  SCENE_FORM=typed
  SCENE_ABOUT="A window too small for the drawn editor: the line that says so, the typed choices, the review of one, a no and q."
  SCENE_SIZES="20x70 12x50"
  SCENE_CMD=(egress)
  SCENE_LINE_WRAPS=1
  SCENE_STEPS=("at:or q to cancel:" snap:choices "key:2<ENTER>" "at:Save? [Y/n]" snap:review
    "key:n<ENTER>" "wait:Not saved." "at:or q to cancel:" snap:not-saved "key:q<ENTER>" exit)
}

scene_typed_list() {
  SCENE_SCREEN=egress
  SCENE_FORM=typed
  SCENE_ABOUT="The typed list behind choice 4: a service ticked by name, a name refused, then done with its review and saved lines."
  SCENE_SIZES="20x70"
  SCENE_CMD=(egress)
  SCENE_LINE_WRAPS=1
  SCENE_STEPS=("at:or q to cancel:" "key:4<ENTER>" "wait:done saves. q leaves." "at:>" snap:list
    "key:github<ENTER>" "wait:[✔] github" "at:>" snap:ticked "key:not a host<ENTER>" "wait:✖" "at:>" snap:refused
    "key:done<ENTER>" exit)
}

scene_egress_typed_host() {
  SCENE_ABOUT="A service with a host that has a part to type: found by its name, its hosts, the cursor on that host with the key hint that says so, the prompt for the part and the host a typed name makes."
  SCENE_SCREEN=egress
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" "key:<SPACE>" "at:Find a service >" "key:atlas<ENTER>" frame
    "press:<RIGHT>" snap:its-hosts "press:<DOWN><DOWN><DOWN><DOWN>" snap:typed-host "key:<SPACE>" "at:{site} >"
    snap:prompt "key:acme<ENTER>" frame snap:added key:q exit)
}

# A row whose tag is cut beside an empty tick box, at 80 columns. Until the
# editor's rows were made by the screen kit's builders this row was 79
# characters, which is 81 columns where a terminal draws the dot of the tick
# box and the ellipsis two columns wide: it wrapped. No other scene walks a
# row that is both.
scene_egress_hosts_cut() {
  SCENE_ABOUT="A service's hosts with a host whose purpose is cut beside an empty tick box: the row that wrapped at 80 columns where ambiguous-width characters are drawn wide."
  SCENE_SCREEN=egress
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" "key:<SPACE>" "at:Find a service >" "key:azure-dev<ENTER>" frame
    "press:<RIGHT>" snap:its-hosts "press:<DOWN><DOWN><DOWN>" snap:cut-row key:q exit)
}

# ── The demo screen of the screen kit ───────────────────────────────────────
# test/pty/demo-screen.bash is a screen made of nothing but the kit's
# builders: the worked example a new screen copies. It is no command of
# cleat, reads no file and saves nothing. Its golden files are what each
# builder draws in a real terminal and its walks are the three kinds every
# screen has: every state, one that ends in Ctrl-C and one in a window too
# small. A screen on the kit ends every frame with ESC[J, so its steps are
# press: and frame.

scene_demo_trust() {
  SCENE_ABOUT="The screen kit's demo, no command of cleat: a list as it opens, a tick taken off, the row whose .cleat changed with its amber pane, the row that is gone with its red pane, the row that adds one, then enter. Then the same in the smallest window that holds it, where the list gets a window and its texts are cut."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80 16x54"
  SCENE_STEPS=(frame snap:opens "press:<SPACE>" snap:unticked "press:<DOWN><DOWN>" snap:changed "press:<DOWN>" snap:gone
    "press:<DOWN><DOWN>" snap:add-row "key:<ENTER>" exit)
}

scene_demo_window() {
  SCENE_ABOUT="The demo with nine projects in a window of 20 rows: six are shown with a counter at the right edge, the window follows the cursor down to the last row and stays put on the way back up."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="20x80"
  SCENE_CMD=(9)
  SCENE_STEPS=(frame snap:top "press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:follows "press:<DOWN><DOWN><DOWN>" snap:last-row
    "press:<UP><UP><UP>" snap:stays-put key:q exit)
}

scene_demo_project() {
  SCENE_ABOUT="The demo's second level, opened with the right arrow: a project's own screen under its name, the memory turned up to 8g with its amber note and no arrow left to turn, the cpus row, a setup line under the cursor, then esc back to the list."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80"
  SCENE_STEPS=(frame "press:<RIGHT>" snap:project "press:<RIGHT>" snap:memory-4g "press:<RIGHT>" snap:memory-8g "press:<DOWN>" snap:cpus
    "press:<DOWN>" snap:setup-line "press:<ESC>" snap:list-again key:q exit)
}

scene_demo_field() {
  SCENE_ABOUT="The demo's typed field: the prompt in place of the key hints, a path refused in red on both of its lines, a path taken and its row added with a note for one frame."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80"
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><DOWN><DOWN>" "key:<SPACE>" "at:Project path >" snap:prompt "key:site<ENTER>" "wait:✖"
    "at:Project path >" snap:refused "key:~/work/site" "at:Project path > ~/work/site" snap:typed "key:<ENTER>" frame snap:added
    key:q exit)
}

scene_demo_resize() {
  SCENE_ABOUT="The demo under a resize: the list in a window of 24 rows, the window made 18x60 and the next key draws the frame at that size with a window on its rows, then made 12x40, which is too small: the frame is erased, a line says so and the typed form goes on under it."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80"
  SCENE_STEPS=(frame snap:before "resize:18x60" "press:<DOWN>" snap:smaller "resize:12x40" "key:<DOWN>" "at:>" snap:typed-form
    "key:q<ENTER>" exit)
}

scene_demo_narrow() {
  SCENE_ABOUT="The demo in a window made too narrow for it with rows to spare: 24x80 made 24x53, one column under the 54 its key hints need. The next key draws no frame there: the frame is erased, a line says so and the typed form goes on under it."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80"
  SCENE_STEPS=(frame snap:before "resize:24x53" "key:<DOWN>" "at:>" snap:typed-form "key:q<ENTER>" exit)
}

scene_demo_ctrl_c() {
  SCENE_ABOUT="The demo left with Ctrl-C: the frame stays, one blank line under it and no closing line."
  SCENE_SCREEN=trust
  SCENE_CLI=demo
  SCENE_SIZES="24x80"
  SCENE_STEPS=(frame "press:<DOWN>" "key:<CTRL-C>" exit)
}

scene_demo_small() {
  SCENE_ABOUT="The demo in a window too small for it: the line that says so, then its typed form under the same title, a number that takes a tick off, then done. Then the same in a window of 30 columns, narrower than any screen of cleat asks for, where the typed form cuts and folds its lines and wraps none."
  SCENE_SCREEN=trust
  SCENE_FORM=typed
  SCENE_CLI=demo
  SCENE_SIZES="12x40 24x30"
  SCENE_STEPS=("at:>" snap:typed-form "key:1<ENTER>" "wait:[·] api-server" "at:>" snap:unticked "key:done<ENTER>" exit)
}

# ── cleat config ────────────────────────────────────────────────────────────
# On the screen kit since 2026-11: one frame a key, drawn in place from the
# title down, so its steps are press: and frame. Its config directory is
# under the scratch home, so the Scope line and the saved line show ~.

scene_config_global() {
  SCENE_ABOUT="cleat config: as it opens, a capability ticked, the cursor moved, memory and cpus changed, the Egress row and the last row ticked, then Esc."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="24x80 30x100 24x70"
  SCENE_CMD=(config)
  SCENE_STEPS=(frame snap:opens "press:<SPACE>" snap:git-ticked "press:<DOWN>" snap:on-ssh "press:<UP>" snap:back-on-git
    "press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:on-unsafe-rm "press:<DOWN><RIGHT>" snap:memory-changed
    "press:<LEFT><LEFT>" snap:memory-left "press:<DOWN><RIGHT>" snap:cpus-changed "press:<DOWN><SPACE>" snap:egress-ticked
    "press:<DOWN><SPACE>" snap:last-row-ticked "key:<ESC>" exit)
}

scene_config_note() {
  SCENE_ABOUT="cleat config on a Docker VM of 8 GB: memory turned up to 8g, which is the whole VM, with the warning that comes of it. In a window of 24 rows the frame has one row left for it, so its first line stands there alone. In a taller window it has both lines under a blank line. It stays while the cursor moves on and goes when memory is turned on to default."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SEED=vm8
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><RIGHT><RIGHT>" snap:memory-6g "press:<RIGHT>" snap:memory-8g-warns
    "press:<DOWN>" snap:cursor-moved-on "press:<UP><RIGHT>" snap:memory-default key:q exit)
}

scene_config_short() {
  SCENE_ABOUT="cleat config in the shortest window that draws it, 19 rows: three capabilities at a time with a counter on their label, the window following the cursor down the list, staying put on the way back and showing the list's end from the rows below it. Then the same in the narrowest window too, 40 columns: every row cut to the window and the key hints that fit it whole."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="19x80 19x40"
  SCENE_CMD=(config)
  SCENE_STEPS=(frame snap:opens "press:<DOWN><DOWN><DOWN>" snap:window-follows "press:<UP>" snap:stays-put
    "press:<DOWN><DOWN><DOWN><DOWN><DOWN>" snap:on-memory "press:<DOWN><DOWN><DOWN>" snap:last-row key:q exit)
}

scene_config_save() {
  SCENE_ABOUT="cleat config saved with enter: the saved line, the question before ./.cleat is written and a no."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config)
  SCENE_STEPS=(frame "press:<SPACE><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><RIGHT><DOWN><DOWN><DOWN><SPACE>" snap:before-enter "key:<ENTER>"
    "wait:Write this .cleat? [y/N]" "at:Write this .cleat? [y/N]" snap:asks-to-write "key:n<ENTER>" exit)
}

scene_config_project() {
  SCENE_ABOUT="cleat config --project: the project scope with its memory note, env ticked, saved and the question about .cleat.env."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config --project)
  SCENE_STEPS=(frame snap:opens "press:<DOWN><DOWN><SPACE>" snap:env-ticked "key:<ENTER>" "wait:Create .cleat.env in" "at:? [Y/n]"
    snap:asks-for-env-file "key:n<ENTER>" exit)
}

scene_config_pending() {
  SCENE_ABOUT="cleat config --project where .cleat holds docker, which the box wrote and nobody approved: the editor shows what is in force, git ticked and docker not, under a line that names cleat trust. ssh ticked and saved: docker stays in the file and waits."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SEED=pending
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config --project)
  SCENE_STEPS=(frame snap:opens "press:<DOWN><SPACE>" snap:ssh-ticked "key:<ENTER>" "wait:Saved to" exit)
}

scene_config_ctrl_c() {
  SCENE_ABOUT="cleat config left with Ctrl-C: the frame stays, one blank line under it and no closing line."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="24x80"
  SCENE_CMD=(config)
  SCENE_STEPS=(frame "press:<DOWN>" "key:<CTRL-C>" exit)
}

scene_config_small() {
  SCENE_ABOUT="cleat config in a window of 18 rows, one too few for the drawn editor: the line that says so, which the typed form pushes out of the window, then the typed form under the same title, a capability ticked by its name, then q."
  SCENE_SCREEN=config
  SCENE_FORM=typed
  SCENE_CONFIG=home
  SCENE_SIZES="18x80"
  SCENE_CMD=(config)
  SCENE_STEPS=("at:>" snap:typed-form "key:git<ENTER>" "wait:git enabled" "at:>" snap:git-enabled "key:q<ENTER>" exit)
}

scene_config_egress_off() {
  SCENE_ABOUT="cleat config with a strict policy on disk: the Egress row turned off and saved, which opens the egress editor on its flat list with the mode on off, then the find row with the key hint a list of packs has."
  SCENE_SCREEN=config
  SCENE_CONFIG=home
  SCENE_SIZES="24x80"
  SCENE_CMD=(config)
  SCENE_GLOBAL=("mode = strict" "pack = npm")
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><DOWN><SPACE>" snap:egress-row-off
    "key:<ENTER>" frame snap:editor-on-off "press:<DOWN>" snap:find-a-pack key:q exit)
}

# ── cleat kit ───────────────────────────────────────────────────────────────
# On the screen kit since 2026-11: the list of kits and, behind enter on a
# kit, the models of its agents in the list's place, one frame a key in one
# region. Its steps are press: and frame. It shows no path, so its config
# directory may sit anywhere.

scene_kit_list() {
  SCENE_ABOUT="cleat kit: the list as it opens, the green dot on the kit under the cursor, its description in the pane and the word now on none, which is what the box has. Then the cursor on none with what none is, then q."
  SCENE_SCREEN=kit
  SCENE_SIZES="24x80"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:on-none key:q exit)
}

scene_kit_models() {
  SCENE_ABOUT="cleat kit, enter on a kit: its models in the place of the list under the kit's name, the worker changed, the scout changed to the widest model of its ring, then esc and the list again."
  SCENE_SCREEN=kit
  SCENE_SIZES="24x80"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame "press:<ENTER>" snap:models "press:<RIGHT>" snap:worker-changed "press:<DOWN><LEFT>" snap:scout-changed
    "press:<ESC>" snap:list-again key:q exit)
}

scene_kit_enabled() {
  SCENE_ABOUT="cleat kit, a kit enabled: enter on the kit, its worker turned to haiku, enter. The frame of the models stays and the lines a save prints stand under it."
  SCENE_SCREEN=kit
  SCENE_SIZES="24x80"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame "press:<ENTER>" "press:<RIGHT>" snap:before-enter "key:<ENTER>" exit)
}

scene_kit_off() {
  SCENE_ABOUT="cleat kit for a box that has the kit: the word now on the kit. The cursor on none, where the green dot follows it, then enter, which turns the kit off."
  SCENE_SCREEN=kit
  SCENE_SEED=kit
  SCENE_SIZES="24x80"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:on-none "key:<ENTER>" exit)
}

scene_kit_short() {
  SCENE_ABOUT="cleat kit in the shortest window that draws it, 10 rows: one line of the pane cut with an ellipsis and the models in the same nine lines. Then in the narrowest, 40 columns: the title, the Box line and the pane cut or folded to the window, now right after the names and the key hints of the models that fit it whole."
  SCENE_SCREEN=kit
  SCENE_SIZES="10x80 24x40"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:on-none "press:<UP><ENTER>" snap:models "press:<ESC>" snap:list-again key:q exit)
}

scene_kit_ctrl_c() {
  SCENE_ABOUT="cleat kit left with Ctrl-C: the frame stays, one blank line under it and no closing line."
  SCENE_SCREEN=kit
  SCENE_SIZES="24x80"
  SCENE_CMD=(kit)
  SCENE_STEPS=(frame "press:<DOWN>" "key:<CTRL-C>" exit)
}

scene_kit_small() {
  SCENE_ABOUT="cleat kit in a window of 39 columns, one too few for the drawn screen: the line that says so, then its typed form under the same head, every line cut or folded to the window, which holds from 28 columns, a kit named, then q."
  SCENE_SCREEN=kit
  SCENE_FORM=typed
  SCENE_SIZES="32x39"
  SCENE_CMD=(kit)
  SCENE_STEPS=("at:>" snap:typed-form "key:plan-big-execute-small<ENTER>" "wait:selection: plan-big-execute-small" "at:>" snap:kit-named
    "key:q<ENTER>" exit)
}

# ── cleat session ───────────────────────────────────────────────────────────
# On the screen kit since 2026-11: the list of sessions, the trash behind the
# right arrow and, behind enter on a session, its menu in the list's place,
# one frame a key in one region. A rename and a delete print their lines in
# the frame's place and the list comes back under the receipt, so their
# steps wait for the typed line or the question with at: and for the frame
# that follows with frame. A restore asks nothing, so the erase that gives
# the frame's place to its receipt is the first thing written after the
# key. That erase ends as a paint does and frame would be met by it: the
# step waits for the status line of the list that comes back and for the
# next key to be asked for. The session directory is under the home
# directory wherever the config directory sits, so its path shows a ~.
#
# The sizes a walk shows are the seed's: a session in the trash is measured
# with du, so only one whose size sits in the middle of a megabyte is deleted
# or put back here.

scene_session_list() {
  SCENE_ABOUT="cleat session: the list as it opens, the cursor on the second and on the last session, then q, which closes it with nothing printed under it."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:second "press:<DOWN>" snap:last key:q exit)
}

scene_session_menu() {
  SCENE_ABOUT="cleat session, enter on a session: its menu in the place of the list under the session's title, the cursor on Delete, then esc and the list again."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<DOWN>" "press:<ENTER>" snap:menu "press:<DOWN>" snap:on-delete "press:<ESC>" snap:list-again
    key:q exit)
}

scene_session_trash() {
  SCENE_ABOUT="cleat session, the trash behind the right arrow: its two sessions, the cursor on the second, the left arrow and the list again."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<RIGHT>" snap:trash "press:<DOWN>" snap:second "press:<LEFT>" snap:list-again key:q exit)
}

scene_session_rename() {
  SCENE_ABOUT="cleat session, a session renamed: enter on it, enter on Rename, the line it asks for in the place of the frame, a name typed, then the receipt and the list again under it with the new title."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<ENTER>" "key:<ENTER>" "at:New name:" snap:asks-for-the-name "key:A better name<ENTER>" frame
    snap:renamed key:q exit)
}

scene_session_delete() {
  SCENE_ABOUT="cleat session, a session deleted: the last session, down to Delete in its menu, enter, the warning and its question in the place of the frame, yes, then the receipt and the list again under it with the cursor on the session that is now last. Then the trash, where the deleted one stands first."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<DOWN><DOWN><ENTER>" "press:<DOWN>" "key:<ENTER>" "at:Delete it? [y/N]" snap:asks
    "key:y<ENTER>" frame snap:deleted "press:<RIGHT>" snap:trash key:q exit)
}

scene_session_restore() {
  SCENE_ABOUT="cleat session, a session put back: the trash, enter on its first session, the receipt and the trash again under it with the one that is left, then the sessions with the one that came back."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<RIGHT>" "key:<ENTER>" "wait:Trash: 1 item" asks snap:restored "press:<LEFT>"
    snap:sessions-again key:q exit)
}

scene_session_short() {
  SCENE_ABOUT="cleat session in the shortest window that draws it, 9 rows: one session in the window and which of the three it is, then the second and its menu, which fits there too."
  SCENE_SCREEN=session
  SCENE_SIZES="9x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:second "press:<ENTER>" snap:menu key:q exit)
}

scene_session_narrow() {
  SCENE_ABOUT="cleat session in the narrowest window that draws it, 40 columns: the title of every session cut to the window and enter named by one word. Its menu and its trash with the key hints that fit, the key that leaves among them."
  SCENE_SCREEN=session
  SCENE_SIZES="24x40"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame snap:opens "press:<ENTER>" snap:menu "press:<ESC>" "press:<RIGHT>" snap:trash key:q exit)
}

scene_session_ctrl_c() {
  SCENE_ABOUT="cleat session left with Ctrl-C: the frame stays, one blank line under it and no closing line."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(frame "press:<DOWN>" "key:<CTRL-C>" exit)
}

scene_session_emptied() {
  SCENE_ABOUT="cleat session with its last session deleted and two in the trash: it says so and shows the trash, which is the first level then, with no way back among its key hints. Enter puts the session back and esc then goes to the sessions."
  SCENE_SCREEN=session
  SCENE_SIZES="24x80"
  SCENE_CMD=(session)
  SCENE_SEED=sessions_last
  SCENE_STEPS=(frame "press:<ENTER>" "press:<DOWN>" "key:<ENTER>" "at:Delete it? [y/N]" "key:y<ENTER>"
    "wait:Showing the trash" "wait:⏎ restore" asks snap:opens-on-the-trash "key:<ENTER>" "wait:Trash: 2 items" asks
    snap:restored "press:<ESC>" snap:sessions key:q exit)
}

scene_session_small() {
  SCENE_ABOUT="cleat session in a window of 39 columns, one too few for the drawn screen: the line that says so, then the plain list under the same head with every row cut to the window, which names the verbs to use and reads no key."
  SCENE_SCREEN=session
  SCENE_FORM=typed
  SCENE_SIZES="24x39"
  SCENE_CMD=(session)
  SCENE_SEED=sessions
  SCENE_STEPS=(exit)
}

# ── cleat account ───────────────────────────────────────────────────────────
# On the screen kit since 2026-11, the last screen to move: the list of
# accounts, the trash behind the right arrow and, behind enter on an account,
# its menu in the list's place, one frame a key in one region. A switch, a
# rename, a remove and a restore print their lines in the frame's place and
# the list comes back under the receipt. A rename and a remove ask first, so
# their steps wait for the typed line or the question with at: and for the
# frame that follows with frame. A switch and a restore ask nothing, so the
# erase that gives the frame's place to the receipt is the first thing
# written after the key. That erase ends as a paint does and frame would be
# met by it: the step waits for a text of the list that comes back and for
# the next key to be asked for. The config directory is under the home
# directory in these walks, where cleat has it by default, so the accounts
# directory shows a ~ on every bash.
#
# A switch is walked at 100 columns: one line of its receipt is 93 columns
# wide and a printed line is not cut to the window.

scene_account_list() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account: the list as it opens on the shared login, which the box uses now, the cursor on each of the two stored accounts, then q, which closes it with nothing printed under it."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:lab-a "press:<DOWN>" snap:work key:q exit)
}

scene_account_menu() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account, enter on an account: its menu in the place of the list under the account's name, the cursor on Rename, then esc and the list again."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<DOWN>" "press:<ENTER>" snap:menu "press:<DOWN>" snap:on-rename "press:<ESC>" snap:list-again
    key:q exit)
}

scene_account_trash() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account with an account in the trash: the list names it on its status line, the trash behind the right arrow, the left arrow and the list again."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts_trash
  SCENE_CONFIG=home
  SCENE_STEPS=(frame snap:opens "press:<RIGHT>" snap:trash "press:<LEFT>" snap:list-again key:q exit)
}

scene_account_use() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account, the box put on an account: enter on lab-a, enter on Use here, the receipt in the place of the frame and the list again under it with the word now on lab-a."
  SCENE_SCREEN=account
  SCENE_SIZES="24x100"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<DOWN>" "press:<ENTER>" "key:<ENTER>" "wait:is now on account lab-a" "wait:switch or edit" asks
    snap:switched key:q exit)
}

scene_account_rename() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account, an account renamed: enter on lab-a, down to Rename, enter, the line it asks for in the place of the frame, a name typed, then the receipt and the list again under it with the new name."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<DOWN>" "press:<ENTER>" "press:<DOWN>" "key:<ENTER>" "at:New name:" snap:asks-for-the-name
    "key:lab-b<ENTER>" frame snap:renamed key:q exit)
}

scene_account_remove() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account, an account removed: the last account, down to Remove in its menu, enter, the warning and its question in the place of the frame, yes, then the receipt and the list again under it, which now names the trash. Then the trash, where the removed one stands."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<DOWN><DOWN>" "press:<ENTER>" "press:<DOWN><DOWN>" "key:<ENTER>" "at:Remove it? [y/N]" snap:asks
    "key:y<ENTER>" frame snap:removed "press:<RIGHT>" snap:trash key:q exit)
}

scene_account_restore() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account, an account put back: the trash, enter on its one account, the receipt and the trash again under it, now empty, then esc and the accounts with the one that came back."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts_trash
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<RIGHT>" "key:<ENTER>" "wait:The trash is empty" asks snap:restored "press:<ESC>"
    snap:accounts-again key:q exit)
}

scene_account_emptied() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account with no stored account left and one in the trash: it says so and opens on the trash, which is the first level then, with no way back among its key hints. Enter puts the account back and esc then goes to the accounts."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts_gone
  SCENE_CONFIG=home
  SCENE_STEPS=("wait:⏎ restore" asks snap:opens-on-the-trash "key:<ENTER>" "wait:The trash is empty" asks snap:restored
    "press:<ESC>" snap:accounts key:q exit)
}

scene_account_none() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account with no stored account and nothing in the trash: the head of the screen, the box in its title and the accounts directory under it, then the note that says how to make the first account. No key is read. In the narrowest window that draws the head, 44 columns, the note is folded under its own words."
  SCENE_SCREEN=account
  SCENE_FORM=note
  SCENE_SIZES="24x80 24x44"
  SCENE_CMD=(account)
  SCENE_CONFIG=home
  SCENE_STEPS=(exit)
}

scene_account_short() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account in the shortest window that draws it, 11 rows: one account in the window and which of the three it is, then the second and its menu, which fits there too."
  SCENE_SCREEN=account
  SCENE_SIZES="11x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" snap:second "press:<ENTER>" snap:menu key:q exit)
}

scene_account_narrow() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account in the narrowest window that draws it, 44 columns: every login cut to the window, the status line and the key hints whole. Its menu and its trash with the key hints that fit, the key that leaves among them."
  SCENE_SCREEN=account
  SCENE_SIZES="24x44"
  SCENE_CMD=(account)
  SCENE_SEED=accounts_trash
  SCENE_CONFIG=home
  SCENE_STEPS=(frame snap:opens "press:<DOWN>" "press:<ENTER>" snap:menu "press:<ESC>" "press:<RIGHT>" snap:trash key:q exit)
}

scene_account_ctrl_c() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account left with Ctrl-C: the frame stays, one blank line under it and no closing line."
  SCENE_SCREEN=account
  SCENE_SIZES="24x80"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(frame "press:<DOWN>" "key:<CTRL-C>" exit)
}

scene_account_small() {
  SCENE_SHAPE=linux
  SCENE_ABOUT="cleat account in a window of 43 columns, one too few for the drawn screen: the line that says so, then the plain list under the same title with every row cut to the window, which names the verbs to use and reads no key."
  SCENE_SCREEN=account
  SCENE_FORM=typed
  SCENE_SIZES="24x43"
  SCENE_CMD=(account)
  SCENE_SEED=accounts
  SCENE_CONFIG=home
  SCENE_STEPS=(exit)
}

# ── The check of a box's own image ──────────────────────────────────────────
# The question a start asks of a box made from an older image while the
# image on the machine is current. It is no screen: a blank line, the
# headline, its rows at four spaces and the question.

scene_image_box_ctrl_c() {
  SCENE_ABOUT="cleat start of a box made from an older image: the blank line, the headline that names the box, the rows that say what stays and what goes, the question with its default yes, then Ctrl-C at the bracket, which ends cleat with 130 and removes nothing."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SEED=older_box
  SCENE_STEPS=("at:now? [Y/n]" snap:asks "key:<CTRL-C>" exit)
}

scene_image_box_yes() {
  SCENE_ABOUT="The same question answered y: the receipt that names the box and the current image, then the box made again and a session that ends, the terminal as it was found."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SEED=older_box_mounted
  SCENE_STEPS=("at:now? [Y/n]" "key:y<ENTER>" exit)
}

scene_image_box_no() {
  SCENE_ABOUT="The same question answered n: the receipt that keeps the box and names its recreate, then the start goes on into a session that ends with the terminal as it was found. The box of the seed reports its mounts, so the start keeps it as it is."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SEED=older_box_mounted
  SCENE_STEPS=("at:now? [Y/n]" "key:n<ENTER>" exit)
}

scene_image_box_enter() {
  SCENE_ABOUT="The same question answered with Enter alone, which is its default yes: the receipt of the recreate, the box made again and a session that ends, the terminal as it was found."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SEED=older_box_mounted
  SCENE_STEPS=("at:now? [Y/n]" "key:<ENTER>" exit)
}

scene_image_box_narrow() {
  SCENE_ABOUT="The same question in a window of 40 columns: the headline folded under its own words, each row folded at four spaces, the question folded with the bracket kept clear of the edge, then Ctrl-C at the bracket."
  SCENE_FORM=question
  SCENE_SIZES="24x40"
  SCENE_CMD=(start)
  SCENE_SEED=older_box
  SCENE_STEPS=("at:[Y/n]" snap:asks "key:<CTRL-C>" exit)
}

# ── A running box of an older Cleat ─────────────────────────────────────────
# The question a launch on a Mac asks of a box that still has the host's whole
# Claude folder. It is no screen: a blank line, an amber headline, its amber
# rows at four spaces and the question.

scene_old_box_ctrl_c() {
  SCENE_ABOUT="cleat start of a running box an older Cleat made: the blank line, the amber headline that names the box, the rows that say what stays and what goes, the question with its default yes, then Ctrl-C at the bracket, which ends cleat with 130 and stops nothing."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SHAPE=own
  SCENE_SEED=old_box
  SCENE_STEPS=("at:now? [Y/n]" snap:asks "key:<CTRL-C>" exit)
}

scene_old_box_yes() {
  SCENE_ABOUT="The same question answered with Enter alone, which is its default yes: the receipt, the box made again and a session that ends, the terminal as it was found."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SHAPE=own
  SCENE_SEED=old_box
  SCENE_STEPS=("at:now? [Y/n]" "key:<ENTER>" exit)
}

scene_old_box_no() {
  SCENE_ABOUT="The same question answered n: the receipt that keeps the box and says how it is made again by hand, then the start goes on into a session that ends with the terminal as it was found."
  SCENE_FORM=question
  SCENE_SIZES="24x80"
  SCENE_CMD=(start)
  SCENE_SHAPE=own
  SCENE_SEED=old_box
  SCENE_STEPS=("at:now? [Y/n]" "key:n<ENTER>" exit)
}

scene_old_box_narrow() {
  SCENE_ABOUT="The same question in a window of 40 columns: every line of the warning folded and amber, the bracket kept clear of the edge, then Ctrl-C at the bracket."
  SCENE_FORM=question
  SCENE_SIZES="24x40"
  SCENE_CMD=(start)
  SCENE_SHAPE=own
  SCENE_SEED=old_box
  SCENE_STEPS=("at:[Y/n]" snap:asks "key:<CTRL-C>" exit)
}

# ── The one question of a project config ────────────────────────────────────
# What a launch asks about a project's .cleat (the maintainer's decisions 8
# and 11). It is no screen: a blank line, the headline, its rows at four
# spaces, the consequence, the question, one receipt and a blank line.

scene_cleat_first() {
  SCENE_ABOUT="cleat run of a project whose .cleat asks for host access, a host variable, memory and setup, nothing approved: the frame in the maintainer's words, then n, the default word no is not written after a typed answer, the receipt, then the box starts without it."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_first
  SCENE_STEPS=("at:Apply it? [y/N]" snap:asks "key:n<ENTER>" exit)
}

scene_cleat_changed() {
  SCENE_ABOUT="cleat run after the approved .cleat changed: only what changed, Added and Removed, the memory old to new, the whole new setup, then Enter: the kit writes no after the bracket, the receipt keeps the approved copy."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_changed
  SCENE_STEPS=("at:Apply the changes? [y/N]" snap:asks "key:<ENTER>" exit)
}

scene_cleat_declined() {
  SCENE_ABOUT="cleat run of the same .cleat after a no: nothing is asked, one dim line says the changes wait and names cleat trust, the box starts without them."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_declined
  SCENE_STEPS=(exit)
}

scene_cleat_trust() {
  SCENE_ABOUT="cleat trust after that no: the same question in full, asked past the remembered no, then y and the receipt that names cleat untrust."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(trust)
  SCENE_SEED=cleat_declined
  SCENE_STEPS=("at:Apply it? [y/N]" snap:asks "key:y<ENTER>" exit)
}

scene_cleat_narrow() {
  SCENE_ABOUT="The first start in a window of 40 columns: the headline folded under its own words, each value folded at column 20, the setup commands under their first character, never cut, then Ctrl-C at the bracket, which ends cleat and approves nothing."
  SCENE_FORM=question
  SCENE_SIZES="40x40"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_first
  SCENE_STEPS=("at:[y/N]" snap:asks "key:<CTRL-C>" exit)
}

scene_cleat_ctrl_c() {
  SCENE_ABOUT="The first start, Ctrl-C at the bracket: cleat ends with 130, nothing is approved and no no is remembered."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_first
  SCENE_STEPS=("at:Apply it? [y/N]" "key:<CTRL-C>" exit)
}

scene_cleat_long() {
  SCENE_ABOUT="A .cleat whose setup holds 17 commands: 15 shown, one amber row names cleat trust --show for the other two, no question at the start, one line names cleat trust, the box starts without it."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_long
  SCENE_STEPS=(exit)
}

scene_cleat_boxes() {
  SCENE_ABOUT="A .cleat with sections of its own for two boxes: the bare rows, then each box under a dim line with its name, the default box first, the headline naming what a box section grants beyond the bare list, then n."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_boxes
  SCENE_STEPS=("at:Apply it? [y/N]" snap:asks "key:n<ENTER>" exit)
}

scene_cleat_small() {
  SCENE_ABOUT="The first start in a window too short for the frame: no frame and no question, one amber line names cleat trust, the box starts without it."
  SCENE_FORM=question
  SCENE_SIZES="10x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_first
  SCENE_STEPS=(exit)
}

scene_cleat_dropped() {
  SCENE_ABOUT="cleat run after the file dropped the section of the default box that narrowed it to git: under the dim line of the box what it would get from the bare section, docker added in amber with its words and git removed, then n and the receipt that keeps the approved copy."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_dropped
  SCENE_STEPS=("at:Apply the changes? [y/N]" snap:asks "key:n<ENTER>" exit)
}

# Round B of v1.7.1: a project's [browser] in its states, one row each.
scene_cleat_browser_yes() {
  SCENE_ABOUT="cleat run of a project whose .cleat says allow = yes in [browser], nothing approved: the Browser row of yes in amber as docker is, in a window of 80 columns and of 40 where the row folds, then n."
  SCENE_FORM=question
  SCENE_SIZES="30x80 40x40"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_browser_yes
  SCENE_STEPS=("at:Apply it? [y/N]" snap:asks "key:n<ENTER>" exit)
}

scene_cleat_browser_list() {
  SCENE_ABOUT="cleat run of a project whose .cleat lists four hosts in [browser], nothing approved: the Browser row with the word only, the hosts folded under the first, Anthropic's own not named, then n."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_browser_list
  SCENE_STEPS=("at:Apply it? [y/N]" snap:asks "key:n<ENTER>" exit)
}

scene_cleat_browser_safe() {
  SCENE_ABOUT="cleat run after a person said yes to allow = no and the file went back to allow = safe: the changed frame with the row of the common sign-in hosts, then Enter keeps the approved copy."
  SCENE_FORM=question
  SCENE_SIZES="30x80"
  SCENE_CMD=(run)
  SCENE_SEED=cleat_browser_safe
  SCENE_STEPS=("at:Apply the changes? [y/N]" snap:asks "key:<ENTER>" exit)
}
