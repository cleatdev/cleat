#!/usr/bin/env bash
# The scenes of the golden frames: every screen and state of the egress
# editor, of its typed form and of cleat config, each as one walk.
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
# A new scene goes in PTY_SCENES and gets its files from
# test/pty/golden.sh update.
#
# Steps on a full screen use press: and frame. cleat config is redrawn in
# place, so there every key is one key: step followed by asks. A frame is
# kept only once the screen has settled: before a snap: of a prompt or a
# question comes at:, which waits for the cursor to sit after its text. A
# wait: is met as soon as the text is there, with the cursor still on its way.
#
# Every variable set here is read by test/pty/pty.bash and by the bats file.
# shellcheck disable=SC2034

PTY_SCENES="egress-front egress-custom egress-find egress-add egress-review egress-off-over-strict egress-long egress-box egress-validated typed-choices typed-list config-global config-save config-project"

_scene_reset() {
  SCENE_ABOUT=""
  SCENE_SIZES=""
  SCENE_CMD=()
  SCENE_STEPS=()
  SCENE_GLOBAL=()
  SCENE_BOX=()
  SCENE_CLI=""
  SCENE_LINE_WRAPS=0
}

scene_egress_front() {
  SCENE_ABOUT="The front screen with no policy on disk, then each of its four choices with its pane, legend and On save line."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame snap:no-limits "press:<DOWN>" snap:development-tools "press:<DOWN>" snap:claude-only
    "press:<DOWN>" snap:custom key:q exit)
}

scene_egress_custom() {
  SCENE_ABOUT="Custom: the groups, a group ticked, a group opened, a service ticked, a service's hosts and the three modes."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER>" snap:groups "press:<SPACE>" snap:group-ticked
    "press:<DOWN><DOWN><RIGHT>" snap:group-open "press:<DOWN><DOWN><SPACE>" snap:service-ticked
    "press:<RIGHT>" snap:service-hosts "press:<LEFT><LEFT>" snap:group-partly
    "press:<UP><UP><UP><UP><RIGHT>" snap:mode-second "press:<RIGHT>" snap:mode-third key:q exit)
}

scene_egress_find() {
  SCENE_ABOUT="Find a service: its row, the prompt with text typed, the matches and one of them ticked."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><UP>" snap:find-row "key:<SPACE>" "at:Find a service >"
    snap:prompt "key:git" "at:Find a service > git" snap:typed "key:<ENTER>" frame snap:matches
    "press:<SPACE>" snap:match-ticked key:q exit)
}

scene_egress_add() {
  SCENE_ABOUT="Add a host: its row, the prompt, a name refused, a name taken, the review of it and the saved line."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN><DOWN><DOWN><ENTER><DOWN><DOWN><DOWN><DOWN><DOWN>" snap:add-row "key:<SPACE>"
    "at:Add a host >" snap:prompt "key:not a host<ENTER>" "wait:✘" "at:Add a host >" snap:refused "key:<CTRL-U>docs.rs"
    "at:Add a host > docs.rs" "key:<ENTER>" frame snap:added "key:<ENTER>" "at:Save? [Y/n]" snap:review
    "key:<ENTER>" exit)
}

scene_egress_review() {
  SCENE_ABOUT="The review of Development tools, a no that comes back with the changes, the review of Claude only and the saved lines."
  SCENE_SIZES="24x80 40x120 23x60"
  SCENE_CMD=(egress)
  SCENE_STEPS=(frame "press:<DOWN>" "key:<ENTER>" "at:Save? [Y/n]" snap:review-development-tools "key:n<ENTER>"
    frame snap:not-saved "press:<DOWN>" "key:<ENTER>" "at:Save? [Y/n]" snap:review-claude-only "key:<ENTER>" exit)
}

scene_egress_off_over_strict() {
  SCENE_ABOUT="A strict policy on disk: the row it amounts to, its list, then No limits over it with the page break and the default no."
  SCENE_SIZES="24x80"
  SCENE_CMD=(egress)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs")
  SCENE_STEPS=(frame snap:opens "press:<RIGHT>" snap:list "press:<LEFT><UP><UP><UP>" snap:no-limits "key:<ENTER>"
    "wait:More below: any key goes on, q goes back." snap:review-first-page "key:<ENTER>"
    "at:Turn egress control off for every new box? [y/N]" snap:review-question "key:<ENTER>" frame snap:back
    key:q exit)
}

scene_egress_long() {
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
  SCENE_ABOUT="One box under a strict policy: its two choices, its list in the inherit mode, a group ticked and the review."
  SCENE_SIZES="24x80 40x120"
  SCENE_CMD=(egress main)
  SCENE_GLOBAL=("mode = strict" "pack = github" "pack = npm" "allow = docs.rs")
  SCENE_BOX=("pack = go")
  SCENE_STEPS=(frame snap:opens "press:<UP>" snap:same-as-every-box "press:<DOWN><RIGHT>" snap:list
    "press:<DOWN><DOWN><SPACE>" snap:group-ticked "key:<ENTER>" "at:Save? [Y/n]" snap:review "key:<ENTER>" exit)
}

scene_egress_validated() {
  SCENE_ABOUT="On an engine cleat has validated, as on a Mac with Docker Desktop: no engine line, down to the 22 row minimum."
  SCENE_SIZES="24x80 22x60"
  SCENE_CMD=(egress)
  SCENE_CLI=validated
  SCENE_STEPS=(frame snap:front "press:<DOWN><RIGHT>" snap:list "key:<ENTER>" "at:Save? [Y/n]" snap:review
    "key:<ENTER>" exit)
}

scene_typed_choices() {
  SCENE_ABOUT="A window too small for the full screen: the typed choices, the review of one, a no and q."
  SCENE_SIZES="20x70 12x50"
  SCENE_CMD=(egress)
  SCENE_LINE_WRAPS=1
  SCENE_STEPS=("at:or q to cancel:" snap:choices "key:2<ENTER>" "at:Save? [Y/n]" snap:review
    "key:n<ENTER>" "wait:Not saved." "at:or q to cancel:" snap:not-saved "key:q<ENTER>" exit)
}

scene_typed_list() {
  SCENE_ABOUT="The typed list behind choice 4: a service ticked by name, a name refused, then done with its review and saved lines."
  SCENE_SIZES="20x70"
  SCENE_CMD=(egress)
  SCENE_LINE_WRAPS=1
  SCENE_STEPS=("at:or q to cancel:" "key:4<ENTER>" "wait:done saves. q leaves." "at:>" snap:list
    "key:github<ENTER>" "wait:[✔] github" "at:>" snap:ticked "key:not a host<ENTER>" "wait:✘" "at:>" snap:refused
    "key:done<ENTER>" exit)
}

scene_config_global() {
  SCENE_ABOUT="cleat config: as it opens, a capability ticked, the cursor moved, memory and cpus changed, the Egress row and the last row ticked, then Esc."
  SCENE_SIZES="24x80 30x100 24x70"
  SCENE_CMD=(config)
  SCENE_STEPS=("wait:↑/↓ move" asks snap:opens "key:<SPACE>" asks snap:git-ticked "key:<DOWN>" asks snap:on-ssh
    "key:<UP>" asks snap:back-on-git
    "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks
    snap:on-unsafe-rm "key:<DOWN>" asks "key:<RIGHT>" asks snap:memory-changed "key:<LEFT>" asks "key:<LEFT>" asks
    snap:memory-left "key:<DOWN>" asks "key:<RIGHT>" asks snap:cpus-changed "key:<DOWN>" asks "key:<SPACE>" asks
    snap:egress-ticked "key:<DOWN>" asks "key:<SPACE>" asks snap:last-row-ticked "key:<ESC>" exit)
}

scene_config_save() {
  SCENE_ABOUT="cleat config saved with enter: the saved line, the question before ./.cleat is written and a no."
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config)
  SCENE_STEPS=("wait:↑/↓ move" asks "key:<SPACE>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks
    "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<DOWN>" asks "key:<RIGHT>" asks "key:<DOWN>" asks
    "key:<DOWN>" asks "key:<DOWN>" asks "key:<SPACE>" asks snap:before-enter "key:<ENTER>"
    "wait:Write this .cleat? [y/N]" "at:Write this .cleat? [y/N]" snap:asks-to-write "key:n<ENTER>" exit)
}

scene_config_project() {
  SCENE_ABOUT="cleat config --project: the project scope with its memory note, env ticked, saved and the question about .cleat.env."
  SCENE_SIZES="24x80 30x100"
  SCENE_CMD=(config --project)
  SCENE_STEPS=("wait:↑/↓ move" asks snap:opens "key:<DOWN>" asks "key:<DOWN>" asks "key:<SPACE>" asks
    snap:env-ticked "key:<ENTER>" "wait:Create .cleat.env in" "at:? [Y/n]" snap:asks-for-env-file "key:n<ENTER>" exit)
}
