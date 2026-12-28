#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# THE SCREENS WITHOUT EYES
#
# The egress editor, its typed form, the screen kit's demo screen, cleat
# config and cleat kit with their typed forms, cleat session and cleat
# account with their plain lists, each
# walked in a real terminal (test/pty/ptydrive.py) through the states a person
# can reach, at several window sizes. What the walks show is judged these
# ways:
#
#   golden frames   every kept screen as text with its colours, compared byte
#                   for byte with the files in test/pty/golden. A change of a
#                   word, a column or a colour fails here with a diff.
#                   test/pty/golden.sh update accepts it, review shows it.
#   the rules       every screen a walk stopped on, by ptycheck.py frames:
#                   never the whole screen (no alternate screen, no cursor
#                   address, no whole-screen erase), inside the window, no
#                   wrap, no scroll but the rows a frame redrawn in place
#                   lacks, the terminal given back as it was. Then the
#                   grammar every screen keeps, read off its cells: the
#                   margin, the title, the marks, a warning in one colour
#                   on every line of it, the foot.
#                   pty_walk applies them to every walk. Nothing a scene
#                   can say lets it off one: the last screen that broke a
#                   rule moved onto the screen kit and the way to name a
#                   rule a walk breaks went with it.
#   on the way      what each redraw showed between two settled screens, by
#                   ptycheck.py flicker: a whole-screen erase, a scroll, a
#                   cell that went blank and came back.
#   the characters  every character outside ASCII and what a terminal that
#                   draws ambiguous ones wide makes of the screens, then the
#                   same bytes through tmux, a second terminal emulator.
#   the key hints   every item of the last line of every screen, against the
#                   list in test/pty/golden/keys.list: one word for a key on
#                   every screen, so a new item is a decision.
#   the screens     every screen the kit lists (_UI_SCREENS) has scenes of
#                   its own name: its states, one walk that ends in Ctrl-C
#                   and one in a window too small. Each scene opens on the
#                   title the list holds for the name it gives.
#
# The scenes are in test/pty/scenes.bash. A scene is walked once per run of
# this file, whichever tests read it. See test/pty/README.md.
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"
load "../pty/pty"
load "../pty/scenes"

setup() {
  _common_setup
  _pty_setup
}

teardown() {
  _common_teardown
}

# Every window of the scenes: the walk met its steps and kept the rules, and
# its frames are the golden file.
screens_match() {
  local scene size
  pty_gold_need "$@"
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      run pty_gold_walked "$scene" "$size"
      assert_success
      run pty_gold_same "$scene" "$size"
      assert_success
    done
  done
}

# Every window of the scenes was walked to its end and kept the rules. What
# a walk that stopped half way showed says nothing about the screens.
screens_walked() {
  local scene size
  pty_gold_need "$@"
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      run pty_gold_walked "$scene" "$size"
      assert_success
    done
  done
}

# The scenes of the egress editor in two groups. Those walked by keys alone,
# where every redraw is one frame. Then those that open a prompt or a review.
EGRESS_KEY_SCENES="egress-front egress-custom egress-long egress-ctrl-c"
EGRESS_ASK_SCENES="egress-find egress-find-enter egress-add egress-review egress-off-over-strict egress-box egress-validated egress-mac egress-typed-host egress-hosts-cut"
# The walk of egress-mac again under NO_COLOR (round N of v1.7.0): its frames
# are held, its redraws are egress-mac's and are not counted twice.
EGRESS_NO_COLOUR_SCENES="egress-mac-no-colour"
EGRESS_SCENES="$EGRESS_KEY_SCENES $EGRESS_ASK_SCENES $EGRESS_NO_COLOUR_SCENES"
TYPED_SCENES="typed-choices typed-list"
# The screen kit's demo screen, test/pty/demo-screen.bash. Those walked by
# keys alone first, then the typed field, the two resizes (one to a window
# that still holds the screen and on to one too short, one to a window too
# narrow) and the typed form.
DEMO_KEY_SCENES="demo-trust demo-window demo-project demo-ctrl-c"
DEMO_SCENES="$DEMO_KEY_SCENES demo-field demo-resize demo-narrow demo-small"
# cleat config. Those walked by keys alone first, where every redraw is one
# frame. Then those that save, where printed lines and a question follow the
# frame. Then its typed form.
CONFIG_KEY_SCENES="config-global config-note config-short config-ctrl-c"
CONFIG_SAVE_SCENES="config-save config-project config-pending"
CONFIG_SCENES="$CONFIG_KEY_SCENES $CONFIG_SAVE_SCENES config-small"
# cleat config handing over to the egress editor: two screens in one walk.
HANDOFF_SCENES="config-egress-off"
# cleat kit. Those walked by keys alone first: the list, the models in its
# place and back, the shortest and the narrowest window. Then those that end
# in printed lines under the frame: a kit enabled, a kit turned off. Then its
# typed form.
KIT_KEY_SCENES="kit-list kit-models kit-short kit-ctrl-c"
KIT_SAVE_SCENES="kit-enabled kit-off"
KIT_SCENES="$KIT_KEY_SCENES $KIT_SAVE_SCENES kit-small"
# cleat session. Those walked by keys alone first: the list, the menu in its
# place and back, the trash, the shortest and the narrowest window. Then
# those where printed lines take the frame's place and the list comes back
# under them: a rename, a delete, a restore and the trash a list with no
# session left shows. Then its plain list.
SESSION_KEY_SCENES="session-list session-menu session-trash session-short session-narrow session-ctrl-c"
SESSION_ASK_SCENES="session-rename session-delete session-restore session-emptied"
SESSION_SCENES="$SESSION_KEY_SCENES $SESSION_ASK_SCENES session-small"
# cleat account. Those walked by keys alone first: the list, the menu in its
# place and back, the trash, the shortest and the narrowest window. Then
# those where printed lines take the frame's place and the list comes back
# under them: a switch, a rename, a remove, a restore and the trash a list
# with no account left opens on. Then its plain list and the note of a list
# with nothing to pick, under the head of the screen.
ACCOUNT_KEY_SCENES="account-list account-menu account-trash account-short account-narrow account-ctrl-c"
ACCOUNT_ASK_SCENES="account-use account-rename account-remove account-restore account-emptied"
ACCOUNT_SCENES="$ACCOUNT_KEY_SCENES $ACCOUNT_ASK_SCENES account-small account-none"
# The questions a launch asks before any screen: the recreate of a box made
# from an older image, Ctrl-C at its bracket, in a window of 80 columns and
# of 40. Its yes, its no and Enter, each into the session it leads to under
# the stand-in of docker exec, which ends with the terminal as it was found.
QUESTION_SCENES="image-box-ctrl-c image-box-narrow image-box-yes image-box-no image-box-enter"
# The question of a running box an older Cleat made on a Mac.
OLD_BOX_SCENES="old-box-ctrl-c old-box-yes old-box-no old-box-narrow"
# The one question of a project config: first seen, changed, declined and
# then cleat trust, 40 columns, Ctrl-C at the bracket, more than 15 payload
# lines, two boxes, a project's [browser] in its states (round B of v1.7.1).
CLEAT_QUESTION_SCENES="cleat-first cleat-changed cleat-declined cleat-trust cleat-narrow cleat-ctrl-c cleat-long cleat-boxes cleat-small cleat-dropped cleat-browser-yes cleat-browser-list cleat-browser-safe"

# ── Golden frames ───────────────────────────────────────────────────────────

@test "screens: the egress editor draws its golden frames in every window" {
  screens_match $EGRESS_SCENES
}

@test "screens: the typed form of the egress editor draws its golden frames" {
  screens_match $TYPED_SCENES
}

@test "screens: the screen kit's demo screen draws its golden frames in every window" {
  # What each builder of the kit draws in a real terminal, on a screen made
  # of nothing else: the title, a context line, a warning in the head, a
  # label with its counter, rows with four of the eight marks a row can
  # have ([✔], [·], [✖] and [+]), tags, value rows, table rows, the pane
  # with a warning and a refusal on two lines each, the status line, the key
  # hints and a typed field. The other four marks ([-], [/] and the two
  # radio dots) are drawn through the same builder in the golden files of
  # the egress editor. Both radio dots are in those of cleat kit too.
  screens_match $DEMO_SCENES
}

@test "screens: cleat config draws its golden frames in every window" {
  screens_match $CONFIG_SCENES $HANDOFF_SCENES
}

@test "screens: cleat kit draws its golden frames in every window" {
  # The list with the green dot on the row under the cursor and the word
  # now on the kit the box has, the models in the list's place, the lines a
  # save prints, the shortest and the narrowest window and the typed form.
  screens_match $KIT_SCENES
}

@test "screens: cleat session draws its golden frames in every window" {
  # The list with the title of the session under the cursor in bold and the
  # rest of every row dim, the menu and the trash in the list's place, the
  # lines of a rename, a delete and a restore with the list again under
  # each, the shortest and the narrowest window and the plain list. The
  # sessions are planted by a seed of test/pty/pty.bash.
  screens_match $SESSION_SCENES
}

@test "screens: cleat account draws its golden frames in every window" {
  # The list with the name of the account under the cursor in bold, the rest
  # of every other row dim and the word now on the account the box uses, the
  # menu and the trash in the list's place, the lines of a switch, a rename,
  # a remove and a restore with the list again under each, the trash a list
  # with no account left opens on, the shortest and the narrowest window and
  # the plain list. The accounts are planted by seeds of test/pty/pty.bash.
  screens_match $ACCOUNT_SCENES
}

@test "screens: the question of a box made from an older image draws its golden frames in every window" {
  # The blank line, the headline that names the box, the rows at four
  # spaces, the question with its default yes and Ctrl-C at its bracket,
  # which ends cleat with 130. At 40 columns every row is folded at four
  # spaces and the bracket stands clear of the edge. Then y, n and Enter,
  # each with its receipt and the session after it.
  screens_match $QUESTION_SCENES
}

@test "screens: the question of a running box of an older Cleat draws its golden frames in every window" {
  # An amber headline with its amber rows and the question with its default
  # yes. Ctrl-C at the bracket stops nothing. Then Enter and n, each with its
  # receipt and the session after it. At 40 columns every row is folded.
  screens_match $OLD_BOX_SCENES
}

@test "screens: the one question of a project config draws its golden frames in every window" {
  # The frame in the maintainer's words (decision 11): the blank line, the
  # headline, the rows at four spaces with their labels in a column of 16,
  # the consequence, the question with its default no, the receipt. First
  # seen, changed, a no remembered and then cleat trust, 40 columns, Ctrl-C
  # at the bracket, more than 15 setup commands and two boxes.
  screens_match $CLEAT_QUESTION_SCENES
}

@test "screens: a scene that names a seed nobody wrote fails with the reason and one that breaks a rule fails its walk, whatever it says it is known to break" {
  # Scenes of this test alone. The first stops before its walk.
  scene_seedless() {
    SCENE_ABOUT="A scene whose seed does not exist."
    SCENE_SIZES="24x80"
    SCENE_CMD=(--version)
    SCENE_SEED=nobody
    SCENE_STEPS=(exit)
  }
  _pty_gold_out
  pty_gold_walk seedless 24x80
  run pty_gold_walked seedless 24x80
  assert_failure
  assert_line "scene seedless at 24x80: the walk ended with status 6"
  assert_line "scene seedless names the seed nobody and test/pty/pty.bash has no pty_seed_nobody"
  # The second breaks a rule: the typed choices of the egress editor are not
  # folded to a window of 40 columns and the scene does not say that typed
  # lines may wrap (SCENE_LINE_WRAPS). Until 2026-11 a scene could name the
  # rules its walk broke (SCENE_KNOWN, or PTY_KNOWN for a walk) and was
  # then let off each. Nothing reads either any more, so the walk fails on
  # the rule with status 4.
  scene_let_off() {
    SCENE_ABOUT="A scene that asks to be let off the rules its walk breaks."
    SCENE_SCREEN=egress
    SCENE_FORM=typed
    SCENE_SIZES="20x40"
    SCENE_CMD=(egress)
    SCENE_KNOWN="wrap:13 edge:13"
    SCENE_STEPS=("at:or q to cancel:" "key:q<ENTER>" exit)
  }
  PTY_KNOWN=wrap,edge
  pty_gold_walk let-off 20x40
  run pty_gold_walked let-off 20x40
  assert_failure
  assert_line "scene let-off at 20x40: the walk ended with status 4"
  assert_line --regexp '^walk\.tape: stop 1 \(q<ENTER>, main 20x40\): (wrap|edge): '
  refute_output --partial "known"
  # The golden text of a walk has no line for it either.
  run grep -c '^known' "$PTY_GOLD_OUT/let-off.20x40.txt"
  assert_output 0
}

@test "screens: every scene has its golden files, no file is left over and the gallery shows what they hold" {
  # No walk here: the files against the list of scenes. A scene taken out of
  # test/pty/scenes.bash must take its files with it and a new one needs
  # them, both by test/pty/golden.sh update.
  local scene size want=""
  # A scene in no group would be walked and never compared.
  run bash -c 'printf "%s\n" $1 | LC_ALL=C sort | tr "\n" " "' _ "$EGRESS_SCENES $TYPED_SCENES $DEMO_SCENES $CONFIG_SCENES $HANDOFF_SCENES $KIT_SCENES $SESSION_SCENES $ACCOUNT_SCENES $QUESTION_SCENES $OLD_BOX_SCENES $CLEAT_QUESTION_SCENES"
  assert_success
  assert_output "$(printf '%s\n' $PTY_SCENES | LC_ALL=C sort | tr '\n' ' ')"
  for scene in $PTY_SCENES; do
    for size in $(pty_gold_sizes "$scene"); do
      want="$want$scene.$size.txt"$'\n'
    done
  done
  run bash -c 'cd "$1" && ls *.txt | LC_ALL=C sort' _ "$PTY_GOLDEN_DIR"
  assert_success
  assert_output "$(printf '%s' "$want" | LC_ALL=C sort)"
  # The gallery is built from those files and from nothing else.
  python3 "$PTYGOLD" gallery "$PTY_GOLDEN_DIR" > "$TEST_TEMP/gallery.html"
  run cmp "$TEST_TEMP/gallery.html" "$PTY_GOLDEN_DIR/gallery.html"
  assert_success
}

# ── The manual release test reads the same frames ───────────────────────────
# test/manual/egress-release.d reads screens on a Mac by expressions that no
# test of the suite runs. When cleat config moved onto the screen kit its
# Egress row changed its column and three of those expressions matched
# nothing any more, which only a sitting on the Mac would have shown. A line
# there that ends in "golden: <file> <snapshot>" names the golden frame its
# expression reads: the text in its first pair of single quotes, applied to
# the rows of that snapshot the way the script applies it (LC_ALL=C grep -E).

# The rows of one snapshot of a golden file, as the screen showed them. While
# test/pty/golden.sh update rewrites the files (PTY_GOLDEN_WRITE) the ones it
# has just written are read. A change of a screen and the expression that
# reads it come in one commit. Against the files of the last commit the new
# expression would match nothing and the update would refuse itself.
manual_golden_rows() {                   # <file> <snapshot>
  local dir="${PTY_GOLDEN_WRITE:-$PTY_GOLDEN_DIR}"
  [ -f "$dir/$1.txt" ] || return 0
  awk -v head="=== $2:" '
    /^=== / { on = (index($0, head) == 1); next }
    /^--- colour/ { on = 0 }
    on && /^ *[0-9]+\|/ { sub(/^ *[0-9]+\|/, ""); print }
  ' "$dir/$1.txt"
}

# One line for every tagged expression that matches no row of its snapshot,
# then how many were read.
manual_golden_misses() {
  local dir="$PROJECT_ROOT/test/manual/egress-release.d" line tag file snap ere n=0
  while IFS= read -r line; do
    n=$((n + 1))
    tag="${line##*golden: }"
    file="${tag%% *}"
    snap="${tag#* }"
    ere="${line#*\'}"
    ere="${ere%%\'*}"
    if ! manual_golden_rows "$file" "$snap" | LC_ALL=C grep -E -e "$ere" >/dev/null; then
      echo "no row of $file $snap matches: $ere"
    fi
  done < <(grep -h -E 'golden: [a-z0-9.-]+ [a-z0-9-]+$' "$dir"/*.sh)
  echo "$n expressions read"
}

@test "screens: the manual release test reads the screens of cleat config as their golden frames draw them" {
  # The count is held too, so a tag cannot leave unseen. A new check of a
  # drawn frame in the manual test gets a tag and raises it. Five of them
  # read cleat kit since it moved onto the screen kit: its key hints, the
  # dot that follows the cursor, the title of the models, their key hints
  # and the list that comes back on Esc. Five more read cleat session: the
  # frame that stays when the list is closed, the first row of the menu,
  # its key hints, the cursor on Delete and the list that comes back on Esc.
  # Eight read cleat account: the row of the shared login, the cursor on an
  # account, the name its menu stands under, the first row of the menu, its
  # key hints, the cursor on Rename, the list that comes back on Esc and the
  # frame that stays when the list is closed. On such a line the text that
  # says what is checked holds no apostrophe: the expression is the text in
  # the line's first pair of single quotes.
  run manual_golden_misses
  assert_success
  assert_output "32 expressions read"
  # The reader itself: a snapshot's rows without their numbers, nothing for
  # a snapshot or a file that is not there.
  run manual_golden_rows config-global.24x80 opens
  assert_line "  Cleat config (capabilities + resources + egress)"
  assert_line "    [·] Egress     off      new boxes reach your whole network"
  refute_line --partial "Cancelled."
  run manual_golden_rows config-global.24x80 no-such-snapshot
  assert_output ""
  run manual_golden_rows no-such-file opens
  assert_output ""
  # While test/pty/golden.sh update rewrites the files it names the
  # directory it writes into. The rows are read from there: a frame and the
  # expression that reads it change in one commit. Read from the files of
  # the last commit, the new expression matched nothing and the update
  # refused itself.
  mkdir -p "$TEST_TEMP/fresh"
  printf '%s\n' "=== opens: main screen, cursor at row 2 col 1" "  1|" "  2|  A frame just written" "--- colours" "  2|  bold: A frame" \
    > "$TEST_TEMP/fresh/config-global.24x80.txt"
  PTY_GOLDEN_WRITE="$TEST_TEMP/fresh" run manual_golden_rows config-global.24x80 opens
  assert_output "
  A frame just written"
  # A file the update has not written is not read from the last commit.
  PTY_GOLDEN_WRITE="$TEST_TEMP/fresh" run manual_golden_rows config-short.19x40 opens
  assert_output ""
}

# ── Every screen is known and walked ────────────────────────────────────────
# A region opens only under a name the kit's list holds (_UI_SCREENS, bin/cleat)
# and this holds that every name on it is walked. The two lists are compared,
# never their text: the names bin/cleat has and the one the demo adds on one
# side, what the scenes say they walk on the other. Then each walk is asked
# what it really opened on, so a scene cannot name one screen and walk
# another.

# One line a scene: its name, the screen it names (- for none), its form
# (drawn, typed or note) and whether a step of it presses Ctrl-C.
scenes_table() {
  local scene
  for scene in $PTY_SCENES; do
    _scene_reset
    "scene_${scene//-/_}"
    case " ${SCENE_STEPS[*]} " in
      *"<CTRL-C>"*) printf '%s %s %s ctrl-c\n' "$scene" "${SCENE_SCREEN:--}" "${SCENE_FORM:-drawn}" ;;
      *) printf '%s %s %s keys\n' "$scene" "${SCENE_SCREEN:--}" "${SCENE_FORM:-drawn}" ;;
    esac
  done
}

# What is wrong between the kit's list of screens and the scenes, one line
# each. Nothing when they agree. <list> is name:Title lines, <table> the
# lines of scenes_table. No scene is let off: until 2026-11 a third list
# named the scenes of the screens that were not on the kit yet.
#
# A scene of the form note reads no key under a frame (a list with nothing
# to pick, whose head stands above its note). Its walk opens with the cursor
# shown, as a typed form does, but its window is no window too small: only
# a scene of the form typed counts as the walk in one. Until 2026-11 such a
# scene said typed and the one real scene of a screen in a window too small
# could be deleted with this check silent.
#
# Each grep reads its list from a here-string, which has no writer. Until
# 2026-11 a printf wrote the list into a pipe and the grep left at its first
# match: on bash 3.2 the printf that lost that race said so on stderr and the
# test that holds this check's whole output failed by chance.
screens_coverage() {                     # <list> <table>
  local list="$1" table="$2" line name scene screen form how
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    set -- $line
    scene="$1"; screen="$2"; form="$3"
    if [ "$form" = question ]; then
      # A question a launch asks stands before any screen.
      if [ "$screen" != - ]; then echo "$scene is a question and names the screen $screen. A question is on no screen."; fi
    elif [ "$screen" = - ]; then
      echo "$scene names no screen. Every scene says which screen it walks (SCENE_SCREEN)."
    elif ! grep -q "^$screen:." <<< "$list"; then
      echo "$scene names the screen $screen, which _UI_SCREENS does not hold."
    fi
    case "$form" in
      drawn|typed|note|question) ;;
      *) echo "$scene has the form $form. A scene is drawn, typed, note or question (SCENE_FORM)." ;;
    esac
  done <<< "$table"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    name="${line%%:*}"
    if ! grep -q "^[^ ]* $name drawn " <<< "$table"; then echo "The screen $name has no scene that walks it drawn."; fi
    if ! grep -q "^[^ ]* $name [a-z]* ctrl-c\$" <<< "$table"; then echo "The screen $name has no scene that ends in Ctrl-C."; fi
    if ! grep -q "^[^ ]* $name typed " <<< "$table"; then echo "The screen $name has no scene in a window too small for it (SCENE_FORM=typed)."; fi
  done <<< "$list"
}

@test "screens: the check of the scenes writes nothing but its own lines when a list is longer than a pipe holds" {
  # Each grep of the check leaves at its first match. Until 2026-11 a printf
  # wrote the list into it through a pipe. A printf that is still writing
  # when its reader has left gets a broken pipe. A bash 3.2 under a trap on
  # EXIT, which every bats test has, then says "write error: Broken pipe" on
  # stderr, run joins that into the output and the test above, which holds
  # the whole output, failed by chance: one run of twelve on an idle
  # machine. The lists here end in more empty lines than a pipe holds, so a
  # writer loses that race every time. Only a bash 3.2 says the line, so
  # only there this test fails on the old check. The source guard in
  # regressions.bats holds the shape on every bash.
  local list table pad i
  list="config:Cleat config"
  table="config-list config drawn keys"$'\n'"config-ctrl-c config drawn ctrl-c"$'\n'"config-small config typed keys"
  # A reader takes at most what a pipe holds before it leaves and the pipe
  # then holds as much again: 128 KB with the pipes of Linux and of macOS.
  # A quarter more than that is left to write.
  pad=$'\n'
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17; do pad="$pad$pad"; done
  pad="$pad${pad:0:32768}"
  assert_equal "${#pad}" 163840
  # The greps of the first half read the list, those of the second the table.
  run screens_coverage "$list$pad" "$table"$'\n'"status-list status drawn keys"
  assert_output "status-list names the screen status, which _UI_SCREENS does not hold."
  run screens_coverage "$list" "${table%config-small*}$pad"
  assert_output "The screen config has no scene in a window too small for it (SCENE_FORM=typed)."
  # With the scene of the small window in the table the grep for it leaves at
  # its match too. In the run above it found nothing and read to the end, so
  # that run could not show a writer behind it.
  run screens_coverage "$list" "$table$pad"
  assert_output ""
}

@test "screens: every screen the kit lists has scenes of its own name, one that ends in Ctrl-C and one in a window too small. Every scene opens on the screen it names" {
  local cli_list all_list table name title scene size form line
  # The kit's own list, then the list as the demo has it: the same lines and
  # the demo's own after them.
  run bash -c 'source "$1"; printf "%s\n" "$_UI_SCREENS"' _ "$CLI"
  assert_success
  cli_list="$output"
  assert_line --index 0 "config:Cleat config"
  assert_line --index 1 "egress:Cleat egress"
  assert_line --index 2 "kit:Cleat kits"
  assert_line --index 3 "session:Claude sessions"
  assert_line --index 4 "account:Claude accounts"
  assert_equal "${#lines[@]}" 5
  run bash -c 'source "$1"; printf "%s\n" "$_UI_SCREENS"' _ "$PTY_DEMO"
  assert_success
  all_list="$output"
  assert_equal "$all_list" "$cli_list"$'\n'"trust:Cleat trust"
  table="$(scenes_table)"
  run screens_coverage "$all_list" "$table"
  assert_output ""
  # The check itself: a screen with no scene, a scene that names a screen
  # nobody listed and a scene with no name. Nothing lets a scene off: a
  # third word handed to the check, where the list of scenes not on the kit
  # yet stood until 2026-11, changes nothing.
  run screens_coverage "$all_list"$'\n'"status:Cleat status" "$table"
  assert_line --index 0 "The screen status has no scene that walks it drawn."
  assert_line --index 1 "The screen status has no scene that ends in Ctrl-C."
  assert_line --index 2 "The screen status has no scene in a window too small for it (SCENE_FORM=typed)."
  assert_equal "${#lines[@]}" 3
  run screens_coverage "$cli_list" "$table"
  assert_line --index 0 "demo-trust names the screen trust, which _UI_SCREENS does not hold."
  run screens_coverage "$all_list" "$table"$'\n'"status-list - drawn keys"
  assert_output "status-list names no screen. Every scene says which screen it walks (SCENE_SCREEN)."
  run screens_coverage "$all_list" "$table"$'\n'"status-list - drawn keys" "status-list"
  assert_output "status-list names no screen. Every scene says which screen it walks (SCENE_SCREEN)."
  run screens_coverage "$all_list" "$(printf '%s\n' "$table" | grep -v '^demo-ctrl-c ' | grep -v '^demo-small ')"
  assert_line --index 0 "The screen trust has no scene that ends in Ctrl-C."
  assert_line --index 1 "The screen trust has no scene in a window too small for it (SCENE_FORM=typed)."
  # A scene that reads no key under a frame is no scene in a window too
  # small: with the plain list of cleat account taken out the screen has
  # none, though the note of an empty list is walked at 44 columns.
  run grep -c '^account-none account note keys$' <<< "$table"
  assert_output 1
  run screens_coverage "$all_list" "$(printf '%s\n' "$table" | grep -v '^account-small ')"
  assert_output "The screen account has no scene in a window too small for it (SCENE_FORM=typed)."
  # A form word nobody knows is named.
  run screens_coverage "$all_list" "$table"$'\n'"account-odd account tpyed keys"
  assert_output "account-odd has the form tpyed. A scene is drawn, typed, note or question (SCENE_FORM)."
  # A question names no screen. One that names a screen is told so.
  run grep -c '^image-box-ctrl-c - question ctrl-c$' <<< "$table"
  assert_output 1
  run screens_coverage "$all_list" "$table"$'\n'"image-odd config question keys"
  assert_output "image-odd is a question and names the screen config. A question is on no screen."
  # What each walk really opened on: the title the list holds for the name
  # its scene gives, on the row the hidden cursor waits on. A typed form
  # shows it on a row above its prompt.
  screens_walked $PTY_SCENES
  while IFS= read -r line; do
    set -- $line
    scene="$1"; name="$2"; form="$3"
    [ "$name" != - ] || continue
    title="$(printf '%s\n' "$all_list" | sed -n "s/^$name://p")"
    # A note stands under its head with the cursor shown, as a typed form
    # does, so its walk is read the same way.
    case "$form" in
      typed|note) run python3 "$PTYCHECK" opens --typed "$title" $(pty_gold_tapes "$scene") ;;
      *) run python3 "$PTYCHECK" opens "$title" $(pty_gold_tapes "$scene") ;;
    esac
    assert_success
  done <<< "$table"
  # A scene that names one screen and walks another is told so.
  run python3 "$PTYCHECK" opens "Cleat trust" $(pty_gold_tapes egress-front)
  assert_failure
  assert_line --partial 'opens on another screen than "Cleat trust". The cursor waits on: Cleat egress (what every box may reach)'
  run python3 "$PTYCHECK" opens --typed "Cleat egress" $(pty_gold_tapes egress-front)
  assert_failure
  assert_line --partial "opens on a drawn screen (the cursor is hidden), not on a typed form"
  run python3 "$PTYCHECK" opens "Cleat egress" $(pty_gold_tapes typed-choices)
  assert_failure
  assert_line --partial "opens with the cursor shown, so on no drawn screen"
}

# ── On the way from one screen to the next ──────────────────────────────────
# ptycheck.py flicker plays a walk's bytes again and says what each redraw
# showed between two settled screens. The three counts held here depend on
# the bytes alone, never on how fast the host is.

@test "screens: no key on the front screen, the list, a group or a service's hosts erases the screen, scrolls it or draws a cell twice" {
  # A frame drawn in place scrolls the terminal by the rows it lacks below
  # it and by no other number. The sum for these walks, written out: each
  # starts on the window's first row, so the blank line is row 1 and every
  # frame begins on row 2. The editor holds a frame to the window's rows
  # minus one (the front screen 17 lines, the list 23 at 24 rows and 22 at 23
  # rows, both less at 40 rows), so the tallest ends on the last row: 0 rows
  # lacking in each of the 9 walks, 0 in all. A frame that grows at the
  # bottom of a window is walked in egress_pty.bats, where the editor starts
  # on the last row. The rules scroll and moved hold every stop of every
  # walk to the same sum.
  screens_walked $EGRESS_KEY_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $EGRESS_KEY_SCENES)
  assert_success
  # More than a hundred redraws were looked at, so a 0 is not an empty walk.
  assert_line --regexp "^flicker: 0 of 1[0-9][0-9] redraws showed something on the way"
}

@test "screens: the prompts and the review of the egress editor never erase the whole screen" {
  # Until 2026-11 every review opened with an erase of the whole screen and
  # stayed blank until its text was folded: 14 of them in these walks. A
  # review now takes the place of the frame alone and a page of a long one
  # goes on under the page before it. The printed lines of a review and the
  # frame that comes back under one scroll the terminal as any printed text
  # does. The sum for these walks, written out: 52 rows in four places. A
  # frame that comes back under a declined review lacks 9 rows at 24x80 and
  # 13 at 23x60 (egress-review) and 13 in the walk of the mockups
  # (egress-mac). The frame after the paged confirmation of No limits lacks
  # 17 (egress-off-over-strict). Nothing else scrolls in these walks: each
  # review ends inside the window and no key inside a field moves a row. A
  # review that gains or loses a line moves this sum by the rows the frame
  # under it then lacks. The rules scroll and moved hold every frame of
  # these walks to the rows it lacks.
  screens_walked $EGRESS_ASK_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=52 $(pty_gold_tapes $EGRESS_ASK_SCENES)
  assert_success
  assert_line --regexp "^flicker: [0-9]+ of [1-9][0-9]+ redraws showed something on the way: 0 whole-screen erases"
}

@test "screens: no key in cleat config erases the screen, scrolls it or draws a cell twice" {
  # Until 2026-11 every key of cleat config erased each row of its block
  # before it wrote it again: 89 of the 107 redraws of its scenes blanked
  # cells on the way and a person saw the rows blink. On the screen kit a
  # frame is one write of lines that each end in an erase to the end of the
  # line. Each walk starts on the window's first row and the tallest frame
  # ends on the last (22 lines under the blank line at 24 rows, 23 with one
  # line of the memory note, 18 at 19 rows), so no frame lacks a row: 0 in
  # all.
  #
  # The walks that save are held to the same: the keys, then enter, the saved
  # line and a question under the frame. The terminal scrolls for those
  # lines with the cursor shown, which is no redraw of a frame and is not
  # counted. They were in this test before cleat config moved onto the kit
  # and had dropped out of it with the move.
  screens_walked $CONFIG_KEY_SCENES $CONFIG_SAVE_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $CONFIG_KEY_SCENES $CONFIG_SAVE_SCENES)
  assert_success
  # Many redraws were looked at, so a 0 is not an empty walk.
  assert_line --regexp "^flicker: 0 of [1-9][0-9]+ redraws showed something on the way"
}

@test "screens: no key in cleat kit erases the screen, scrolls it or draws a cell twice" {
  # Until 2026-11 every key of cleat kit erased each row of its block before
  # it wrote it again and its models were printed under the list, which
  # scrolled a window of 24 rows. On the screen kit a frame is one write of
  # lines that each end in an erase to the end of the line and the models
  # take the list's place: a shorter frame, whose paint erases what the
  # taller one left below it. Each walk starts on the window's first row and
  # the tallest frame ends inside the window (15 lines under the blank line
  # at 24 rows, 9 at 10 rows, where it ends on the last), so no frame lacks
  # a row: 0 in all. The walks that end in printed lines are held to the
  # same: the terminal may scroll for those lines with the cursor shown,
  # which is no redraw of a frame and is not counted.
  screens_walked $KIT_KEY_SCENES $KIT_SAVE_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $KIT_KEY_SCENES $KIT_SAVE_SCENES)
  assert_success
  # Many redraws were looked at, so a 0 is not an empty walk.
  assert_line --regexp "^flicker: 0 of [1-9][0-9]+ redraws showed something on the way"
}

@test "screens: no key in cleat session erases the screen, scrolls it or draws a cell twice" {
  # Until 2026-11 the list of cleat session was written a line a write, the
  # menu was printed under three lines of its own and a change of view
  # erased the frame before the other was drawn. On the screen kit a frame
  # is one write of lines that each end in an erase to the end of the line.
  # The menu and the trash take the list's place: a paint over what stood
  # there, whose last erase takes what a taller frame left below. Each walk
  # starts on the window's first row and the tallest frame ends inside the
  # window (9 lines under the blank line at 24 rows, 8 at 9 rows, where it
  # ends on the last), so no frame lacks a row: 0 in all.
  screens_walked $SESSION_KEY_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $SESSION_KEY_SCENES)
  assert_success
  # Many redraws were looked at, so a 0 is not an empty walk.
  assert_line --regexp "^flicker: 0 of [1-9][0-9]+ redraws showed something on the way"
}

@test "screens: a rename, a delete and a restore in cleat session never erase the whole screen and the list comes back without a scroll" {
  # The lines of an action take the place of the frame alone and stay in the
  # scrollback. The list is then drawn again under the receipt, one blank
  # line between. The sum for these walks, written out: each starts on the
  # window's first row. Under the four lines of a rename the list of three
  # sessions (9 lines) ends on row 14 of 24. Under the ten of a delete the
  # list of two ends on row 19 and the trash of three, in its place, on row
  # 20. Under the two of a restore the trash of one ends on row 10 and the
  # list of four on row 13. No frame lacks a row: 0 in all. A receipt that
  # gains a line moves a sum only once the frame under it passes row 24.
  screens_walked $SESSION_ASK_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0 $(pty_gold_tapes $SESSION_ASK_SCENES)
  assert_success
  assert_line --regexp "^flicker: [0-9]+ of [1-9][0-9]* redraws showed something on the way: 0 whole-screen erases"
}

@test "screens: no key in cleat account erases the screen, scrolls it or draws a cell twice" {
  # Until 2026-11 the menu of cleat account was printed under three lines of
  # its own, a change of view erased the frame before the other was drawn
  # and the frame came back up by a counted number of lines. On the screen
  # kit a frame is one write of lines that each end in an erase to the end of
  # the line. The menu and the trash take the list's place: a paint over what
  # stood there, whose last erase takes what a taller frame left below. Each
  # walk starts on the window's first row and the tallest frame ends inside
  # the window (12 lines under the blank line at 24 rows, 10 at 11 rows,
  # where it ends on the last), so no frame lacks a row: 0 in all.
  screens_walked $ACCOUNT_KEY_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $ACCOUNT_KEY_SCENES)
  assert_success
  # Many redraws were looked at, so a 0 is not an empty walk.
  assert_line --regexp "^flicker: 0 of [1-9][0-9]+ redraws showed something on the way"
}

@test "screens: a switch, a rename, a remove and a restore in cleat account never erase the whole screen and the list comes back without a scroll" {
  # The lines of an action take the place of the frame alone and stay in the
  # scrollback. The list is then drawn again under the receipt, one blank
  # line between. The sum for these walks, written out: each starts on the
  # window's first row. Under the five lines of a switch the list of three
  # (11 lines) ends on row 18 of 24. Under the three of a rename it ends on
  # row 16. Under the six of a remove the list of two with its status line
  # ends on row 19 and the trash of one, in its place, on row 18. Under the
  # two of a restore the empty trash ends on row 9 and the list of four on
  # row 16. Under the line that says no named account is left the trash of
  # one ends on row 13. No frame lacks a row: 0 in all. A receipt that gains
  # a line moves a sum only once the frame under it passes row 24.
  screens_walked $ACCOUNT_ASK_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0 $(pty_gold_tapes $ACCOUNT_ASK_SCENES)
  assert_success
  assert_line --regexp "^flicker: [0-9]+ of [1-9][0-9]* redraws showed something on the way: 0 whole-screen erases"
}

@test "screens: no key on the screen kit's demo screen erases the screen, scrolls it or draws a cell twice" {
  # A screen made of the builders alone: every frame is one write of lines
  # that each end in an erase to the end of the line, so no row is ever
  # blank on its way. Each walk starts on the window's first row and the
  # tallest frame ends on the last (15 lines under the blank line at 16
  # rows, 19 at 20 rows), so no frame lacks a row: 0 in all.
  screens_walked $DEMO_KEY_SCENES
  run python3 "$PTYCHECK" flicker --expect erases=0,scrolls=0,cells=0 $(pty_gold_tapes $DEMO_KEY_SCENES)
  assert_success
  assert_line --regexp "^flicker: 0 of [1-9][0-9] redraws showed something on the way"
}

@test "screens: the screen kit's demo screen leaves at a hangup with status 130 and at Ctrl-C from its second level and from its typed field, with nothing written" {
  # A window closed under a screen ends it as Ctrl-C does: the region's trap
  # exits with 130 and its exit trap gives the terminal back. After a hangup
  # there is no terminal left to judge.
  PTY_CLI="$PTY_DEMO"
  local before
  before="$(pty_home_sum)"
  run pty_walk 24x80 -- frame "press:<SPACE><DOWN>" hangup exit
  assert_success
  run pty_field ended
  assert_output "exited after the hangup"
  run pty_verdict
  assert_output "exit 130, terminal not judged"
  run pty_walk 24x80 -- frame "press:<RIGHT><DOWN>" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_walk 24x80 -- frame "press:<DOWN><DOWN><DOWN><DOWN><DOWN>" "key:<SPACE>" "at:Project path >" "key:~/wo" \
    "at:Project path > ~/wo" "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  # The frame stays above the shell's prompt, one blank line between, and
  # no closing line is printed.
  run pty_frame end
  assert_line "  Project path > ~/wo"
  refute_output --partial "Cancelled."
  run pty_home_sum
  assert_output "$before"
}

# ── The characters ──────────────────────────────────────────────────────────

# The table of ptycheck.py glyphs over every walk, then how many screens
# break in a terminal that draws ambiguous-width characters two columns wide.
screens_glyphs() {
  local tapes rc=0
  tapes="$(pty_gold_tapes $PTY_SCENES)"
  python3 "$PTYCHECK" glyphs $tapes || rc=$?
  python3 "$PTYCHECK" wide $tapes | tail -1
  return "$rc"
}

@test "screens: the characters outside ASCII are the listed ones, none is wide and the screens that break where ambiguous ones are drawn wide are counted" {
  screens_walked $PTY_SCENES
  screens_glyphs > "$TEST_TEMP/glyphs.list" || true
  run screens_glyphs
  assert_success
  refute_output --partial "REFUSED"
  if [ -n "${PTY_GOLDEN_WRITE:-}" ]; then
    cp "$TEST_TEMP/glyphs.list" "$PTY_GOLDEN_WRITE/glyphs.list"
    return 0
  fi
  # A new character is a decision: does Terminal.app's font have it, is it
  # one column everywhere. test/pty/golden.sh update accepts the new list.
  run diff -u "$PTY_GOLDEN_DIR/glyphs.list" "$TEST_TEMP/glyphs.list"
  assert_success
}

@test "screens: no screen of the screen kit's demo breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # The builders budget every such character two columns (the dot of an
  # empty tick box, an arrow in a label or a key hint, the ellipsis of a
  # cut), so a screen made of them wraps no row where a Terminal.app or an
  # iTerm2 is set to draw them wide.
  screens_walked $DEMO_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $DEMO_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

@test "screens: no screen of the egress editor breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # The editor's rows are made of the builders since 2026-11-15. Until then
  # each was cut by a count of its characters: among a service's hosts a row
  # with an empty tick box and a cut purpose was 79 characters at 80
  # columns, 81 columns where both are drawn wide, so it wrapped and the
  # frame walked down the window. egress-hosts-cut stops on that row. The
  # typed form is no frame: its lines are printed and may wrap, as the last
  # line of glyphs.list counts.
  screens_walked $EGRESS_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $EGRESS_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

@test "screens: the golden files of the demo and of the egress editor draw between them every mark a row can have" {
  # test/pty/README.md says which marks each of the two draws through the
  # builders, in a real terminal with the rules of a screen's grammar on.
  # The demo: a ticked box, an empty one, a blocked one and an action row
  # that adds. The editor the other four: some of it on, the action row that
  # finds and both radio dots. So every mark the kit's row builder knows is
  # in a golden frame. Read from the rows of the files, never their colour
  # lines. A scene that stops drawing its mark fails here.
  local m
  cat "$PTY_GOLDEN_DIR"/demo-*.txt | grep -E '^ *[0-9]+\|' > "$TEST_TEMP/demo.rows"
  cat "$PTY_GOLDEN_DIR"/egress-*.txt | grep -E '^ *[0-9]+\|' > "$TEST_TEMP/egress.rows"
  for m in '[✔] ' '[·] ' '[✖] ' '[+] '; do
    run grep -cF -- "$m" "$TEST_TEMP/demo.rows"
    assert_success
  done
  for m in '[-] ' '[/] ' '● ' '○ '; do
    run grep -cF -- "$m" "$TEST_TEMP/egress.rows"
    assert_success
    # The demo draws none of these four, which is why the guide names them
    # as the editor's.
    run grep -cF -- "$m" "$TEST_TEMP/demo.rows"
    assert_failure
  done
}

@test "screens: no screen of cleat config breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # cleat config is made of the builders too, down to 40 columns. Until
  # 2026-11 every one of its screens at 70 columns broke there: 20 of the 21
  # that glyphs.list counted. Its typed form and the lines a save prints are
  # no frames and are held here as they are walked, at 80 and 100 columns.
  screens_walked $CONFIG_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $CONFIG_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

@test "screens: no screen of cleat kit breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # cleat kit is made of the builders too, down to 40 columns. Its rows
  # hold a radio dot each, its Box line a middle dot and its key hints two
  # arrows, all drawn two columns wide under that setting. Until 2026-11 its
  # pane was folded at 60 columns from column 5 whatever the window was. Its
  # typed form is held here too: at 39 columns every line of it is cut or
  # folded to the window by the same budget.
  screens_walked $KIT_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $KIT_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

@test "screens: no screen of cleat session breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # cleat session is made of the builders too, down to 40 columns. Until
  # 2026-11 it cut a row to the window's full width by a count of
  # characters, so a cut title put its ellipsis in the last column and the
  # key hints of the list, with their two arrows, were 41 columns wide in a
  # window of 40 under that setting. Its plain list is no frame and its
  # rows are not cut to the window: the walk in a window of 39 columns is
  # left out here.
  screens_walked $SESSION_KEY_SCENES $SESSION_ASK_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $SESSION_KEY_SCENES $SESSION_ASK_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

@test "screens: no screen of cleat account breaks in a terminal that draws ambiguous-width characters two columns wide" {
  # cleat account is made of the builders too, down to 44 columns. Until
  # 2026-11 it cut a row to the window's full width by a count of characters,
  # so a cut login put its ellipsis in the last column and the status line
  # with its arrow and the key hints with theirs were wider than the window
  # under that setting. Its plain list is no frame and its rows are not cut
  # to the window: the walk in a window of 43 columns is left out here.
  screens_walked $ACCOUNT_KEY_SCENES $ACCOUNT_ASK_SCENES
  run python3 "$PTYCHECK" wide $(pty_gold_tapes $ACCOUNT_KEY_SCENES $ACCOUNT_ASK_SCENES)
  assert_success
  assert_output --regexp "^wide: 0 of [1-9][0-9]+ screens break when ambiguous characters take two columns$"
}

# ── The key hints ───────────────────────────────────────────────────────────

# Every item of the key hints of every walk, by ptycheck.py keys.
screens_keys() {
  python3 "$PTYCHECK" keys $(pty_gold_tapes $PTY_SCENES)
}

@test "screens: the key hints of every screen hold the listed items and no other" {
  # The rule keys of ptycheck.py frames holds the first and the last item of
  # every screen redrawn in place. This holds the ones between them: a key
  # has one word on every screen (move, toggle, change, open, save, back,
  # cancel, close) or says what its row asks for.
  screens_walked $PTY_SCENES
  screens_keys > "$TEST_TEMP/keys.list"
  run screens_keys
  assert_success
  assert_line --regexp "^keys: [1-9][0-9]* items in the key hints of [1-9][0-9]* walks$"
  if [ -n "${PTY_GOLDEN_WRITE:-}" ]; then
    cp "$TEST_TEMP/keys.list" "$PTY_GOLDEN_WRITE/keys.list"
    return 0
  fi
  # A new item is a decision: is there a word for that key already.
  # test/pty/golden.sh update accepts the new list.
  run diff -u "$PTY_GOLDEN_DIR/keys.list" "$TEST_TEMP/keys.list"
  assert_success
}

@test "screens: tmux draws every stopped screen of every walk as the driver's own emulator does" {
  # The walks first: a walk that stops on a sequence the driver cannot read
  # fails here on a host with no tmux too.
  screens_walked $PTY_SCENES
  command -v tmux >/dev/null 2>&1 || skip "needs tmux"
  # Every scene but the two that resize their window: after a resize of the
  # shell's own screen tmux folds the lines again where xterm and the
  # driver cut them, so what was drawn before it is no screen of cleat's to
  # answer for and those stops are not compared.
  local scene rest=""
  for scene in $PTY_SCENES; do
    case "$scene" in
      demo-resize|demo-narrow) ;;
      *) rest="$rest $scene" ;;
    esac
  done
  run env LC_ALL="$PTY_LOCALE" python3 "$PTYCHECK" tmux $(pty_gold_tapes $rest)
  assert_success
  assert_line --regexp "^tmux: [1-9][0-9]+ stops compared in [0-9]+ walks, 0 not compared, 0 differences$"
  # The resize scenes: every stop of theirs comes after the first resize,
  # four in the one and three in the other.
  run env LC_ALL="$PTY_LOCALE" python3 "$PTYCHECK" tmux $(pty_gold_tapes demo-resize demo-narrow)
  assert_success
  assert_output "tmux: 0 stops compared in 2 walks, 7 not compared, 0 differences"
}

# ── The release news at a launch (2026-12-09) ────────────────────────────────
# Not a screen of the kit's list: printed lines and the kit's one-key pause
# under them. The first showing of a piece of news holds a launch for one key,
# so the news is read before Claude Code takes the screen. The second showing
# passes. The update check is turned off: it would ask the network.

@test "screens: the first showing of the release news holds a launch for one key, then the launch goes on as with no hold" {
  export CLEAT_NO_UPDATE_CHECK=1
  run pty_walk 30x80 run -- "at:Press any key to go on." asks snap:hold "key:x" "wait:Container started" snap:after exit
  assert_success
  run pty_row hold 2
  assert_output "  ▸ New in v1.7.0. cleat open."
  run pty_row hold 3
  assert_output "    See the app a box built: cleat open 3000 puts it in your browser."
  run pty_row hold 4
  assert_output "    Since v1.6.0: egress control, the hosts a box may reach: cleat egress"
  run pty_row hold 5
  assert_output "    Changelog: https://cleat.sh/changelog#v1.7.0"
  run pty_row hold 8
  assert_output "    Press any key to go on."
  run pty_cursor hold
  assert_output "8 28 shown"
  # After the key the line of the hold is gone and the launch prints where it
  # would with no hold: one blank under the news, then its own lines.
  run pty_frame after
  refute_output --partial "Press any key"
  run pty_row after 6
  assert_output ""
  run pty_row after 7
  assert_output --partial "!"
  run pty_verdict
  assert_output "exit 0, terminal sane"
  # The second launch shows the news without a hold.
  run pty_walk 30x80 run -- "wait:New in v1.7.0" "wait:Container started" snap:second exit
  assert_success
  run pty_frame second
  refute_output --partial "Press any key"
  run pty_verdict
  assert_output "exit 0, terminal sane"
}

@test "screens: Ctrl-C at the hold of the release news ends cleat with 130 and a sane terminal, the showing counted" {
  export CLEAT_NO_UPDATE_CHECK=1
  run pty_walk 30x80 run -- "at:Press any key to go on." asks "key:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run pty_cursor end
  assert_output "9 1 shown"
  run grep -c " run -d" "$DOCKER_CALLS"
  assert_output "0"
  # Counted before it was printed: the next launch is the second showing.
  run find "$TEST_TEMP" -name last_seen_version -exec cat {} +
  assert_output "1.7.0 1"
}

# ── The drain before a key read (2026-12-10) ─────────────────────────────────
# On a Mac the kit drains the terminal in a child before every key read, so
# a Ctrl-C in the wait for the terminal to read a frame ends the child and
# bash runs the screen's trap (_ui_settle, concept/48 3.6). Here a copy of the
# binary drains as on a Mac, through a stand-in of the tool
# (test/fixtures/drain_stand_in.py) that logs each call (pty_drain_cli). A
# Linux pty never waits for a drain, so the stand-in is made to wait.

# Milliseconds from the Ctrl-C of the last walk to the last bytes the program
# wrote, which its way out writes as it ends.
_drain_ctrl_c_to_end() {
  python3 -c 'import json, sys
ev = [e for e in json.load(open(sys.argv[1]))["events"] if "ms" in e]
key = [e["ms"] for e in ev if e["t"] == "key" and e["b64"] == "Aw=="]
out = [e["ms"] for e in ev if e["t"] == "out"]
print(int(out[-1] - key[-1]))' "$PTY_TAPE"
}

@test "screens: Ctrl-C while the drain before a key read waits ends the screen with 130 as the drain ends, with a sane terminal" {
  # The stand-in waits half a second where perl waits for the terminal to
  # read the frame. The Ctrl-C comes a sixth of a second into that wait,
  # before any key read began. The walk waits for the log of the stand-in
  # first: how long a python takes to start is a matter of the machine.
  pty_drain_cli "sleep 0.5"
  PTY_CLI="$PTY_DEMO"
  export CLEAT_DEMO_CLI="$PTY_DRAIN_CLI"
  run pty_walk 24x80 -- "wait:Cleat trust" "file:$TEST_TEMP/drain.log" "pause:160" "raw:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  # One drain began, the Ctrl-C ended it and no read followed. Its
  # descriptor 1 was the terminal.
  run grep -c "^at " "$TEST_TEMP/drain.log"
  assert_output 1
  run grep -c "^slept" "$TEST_TEMP/drain.log"
  assert_output 0
  run grep -c "^at none out tty " "$TEST_TEMP/drain.log"
  assert_output 1
  # At once: well inside the half second the stand-in had left.
  run _drain_ctrl_c_to_end
  assert_success
  run test "$output" -lt 300
  assert_success
  # A tool that does not die of the Ctrl-C: the screen still ends with 130,
  # as soon as the tool ends and with no key.
  pty_drain_cli "ignore-int" "sleep 0.5"
  run pty_walk 24x80 -- "wait:Cleat trust" "file:$TEST_TEMP/drain.log" "pause:160" "raw:<CTRL-C>" exit
  assert_success
  run pty_verdict
  assert_output "exit 130, terminal sane"
  run grep -c "^at " "$TEST_TEMP/drain.log"
  assert_output 1
  run grep -c "^slept" "$TEST_TEMP/drain.log"
  assert_output 1
  run _drain_ctrl_c_to_end
  assert_success
  local ms="$output"
  run test "$ms" -ge 200
  assert_success
  run test "$ms" -lt 1500
  assert_success
}

@test "screens: with a drain before every key read, as on a Mac, every screen draws its golden frames and drains before each key" {
  # One walk a screen, its typed field, its printed lines and its question
  # among them, each against the golden frames of the binary that does not
  # drain. Nothing of the drain may show on the screen.
  local scene keep_cli="$CLI" PTY_GOLDEN_WRITE=""
  pty_drain_cli
  CLI="$PTY_DRAIN_CLI"
  export CLEAT_DEMO_CLI="$PTY_DRAIN_CLI"
  PTY_GOLD_OUT="$TEST_TEMP/gold-drain"
  mkdir -p "$PTY_GOLD_OUT"
  for scene in egress-find egress-review egress-ctrl-c demo-field config-save kit-models session-rename account-rename; do
    pty_gold_walk "$scene" 24x80
    run pty_gold_walked "$scene" 24x80
    assert_success
    run pty_gold_same "$scene" 24x80
    assert_success
  done
  CLI="$keep_cli"
  # Every call drained the terminal, with PERL5OPT and PERL5LIB empty.
  run grep -c "^at " "$TEST_TEMP/drain.log"
  assert_success
  run test "$output" -ge 40
  assert_success
  run grep -vc "^at [0-9a-z]* out tty PERL5OPT \[\] PERL5LIB \[\] args -mPOSIX -e POSIX::tcdrain(1) or exit 1$" "$TEST_TEMP/drain.log"
  assert_output 0
}
