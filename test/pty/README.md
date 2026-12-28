# The real-terminal layer

`test/unit/egress_pty.bats` runs `bin/cleat` as a program inside a pseudo-terminal, sends it real key bytes and
asserts on the screen a person would see. The sourced tests call the editor's functions with canned keys. This
layer is the only one that sees the terminal itself: where a frame is drawn and what it leaves in the scrollback,
echo, the cursor, a resize, an escape sequence that arrives in two reads and what is left behind after
Ctrl-C.

Every screen of cleat is drawn in place under the command line, on the screen kit of `bin/cleat` (the `_ui_`
functions). No screen takes the whole terminal. The rule `screen` holds every walk of both files to that. The
egress editor was a full screen on the terminal's alternate screen until 2026-11.

`test/unit/pty_screens.bats` is its neighbour, the screens without eyes. It walks the egress editor, its typed
form, the screen kit's demo screen, `cleat config`, `cleat kit`, `cleat session` and `cleat account` through the
states a person can reach at several window sizes and judges what the walks show these ways: golden frames,
rules on every stopped screen, what each redraw showed on its way, the characters, the key hints and whether
every screen the kit lists is walked. See Golden frames and the sections after it.

`test/unit/ui_kit.bats` holds the kit itself with no terminal: the bytes and the widths of every builder a
frame is made of, the region, the helpers, the loop and the key seam of every screen's tests (`ui_keys` in
`test/setup.bash`). What it cannot see, a real terminal drawing those bytes, is what the walks of the demo
screen are for.

Both files read an emulator and a docker stand-in, never a real terminal and never a real engine. What that
leaves to a person is said at the end, under What these tests cannot see.

| File | What it is |
|---|---|
| `ptydrive.py` | The driver and its terminal emulator. Python 3.9 standard library only, macOS and Linux |
| `pty.bash` | The bats helpers: `pty_walk`, the `pty_*` readers, policy fixtures, the seeds, the golden helpers |
| `walk.sh` | One walk by hand, with the docker stub and a scratch HOME set up for you |
| `ptycheck.py` | Plays a recorded walk again and judges it: `frames` (the rules on every stopped screen), `flicker` (what each redraw showed on its way), `glyphs`, `keys` (every item of the key hints), `wide`, `tmux` (the same bytes through tmux), `opens` (whether a walk opened on the screen its scene names), `stops` |
| `ptygold.py` | A walk as golden text, the gallery page, the review page |
| `scenes.bash` | The scenes of the golden frames. A new screen or state is a new `snap:` there |
| `demo-screen.bash` | The worked example of a screen on the kit: a list, a second level, a typed field and a typed form made of nothing but the builders. No command of cleat. Walked by the `demo-*` scenes. See The demo screen |
| `golden.sh` | `check`, `update`, `review`, `gallery` |
| `golden/` | The golden frames, `glyphs.list`, `keys.list` and `gallery.html`. Written by `golden.sh update`, never by hand |
| `keysweep.py` | Presses every key byte once, each right after a resize and its signal. Counts the ones a key reader took for Enter and the ones it read at another size than the window had. For the bash 3.2 trap bug told in its header |
| `exitreplay.py` | Replays the end of a session on the emulator of `ptydrive.py`, with what Claude Code writes when it ends and a terminal that restores the cursor on `CSI ? 1049 l` on the main screen, as xterm does. For the regression test of the session-end lines and its fixture `test/fixtures/claude_exit_tail.raw` |
| `pyte_compare.py` | Optional. Checks the emulator against pyte on recorded walks. Never run by the suite |

## Run one walk by hand

```bash
test/pty/walk.sh 24x80 egress -- frame 'press:<DOWN><RIGHT>' 'press:<SPACE>' key:q exit
```

Every step prints the screen it left, between pipes so blank edges show:

```
===== after press:<DOWN> (step 2) [main screen 24x80, cursor hidden] =====
|
|  Cleat egress (what every box may reach)
|  Claude Code's own 5 hosts are always allowed.
...
===== end: exited, exit 0, terminal sane =====
```

A walk starts on the window's first row, so row 1 is the blank line a screen opens with and its title is row 2.

`walk.sh` puts the docker stub first in `PATH`, points `HOME` at a fresh scratch directory and runs the command in
an empty project. Use it for every hand run. Running `ptydrive.py` on `bin/cleat` without it reaches the real Docker
daemon, where a saved global policy is pushed into every running caged box.

```bash
test/pty/walk.sh -g 'mode = strict' -g 'pack = npm' 24x80 egress main -- frame key:q exit   # a policy on disk, box scope
test/pty/walk.sh -g 'mode = strict' -b 'pack = go' 24x80 egress main -- frame key:q exit     # the box's own file too
test/pty/walk.sh -k 24x80 egress -- frame 'press:<DOWN>' 'key:<ENTER>' 'wait:Save?' 'key:y<ENTER>' exit   # keep the saved file
test/pty/walk.sh -s sessions 24x80 session -- 'wait:rename or delete' asks key:q exit       # three made-up sessions first
CLEAT_BIN=/path/to/other/cleat test/pty/walk.sh 24x80 egress -- frame key:q exit            # another binary
PATH="$HOME/.local/opt/bash32-path:$PATH" test/pty/walk.sh 24x80 egress -- frame key:q exit # under bash 3.2
```

## The steps

A walk is a list of steps, one argument each. None of them sleeps a fixed time. Each waiting step has a deadline
(20 seconds, `--deadline` or `PTYDRIVE_DEADLINE`) and fails with the reason and the screen when it passes.

| Step | What it does |
|---|---|
| `frame` | Waits for a whole frame drawn after the last key. A screen on the screen kit ends every frame with `ESC[J`, so this is exact for a frame. The egress editor is on the kit. The erase of a frame is an `ESC[J` too (a close that erases, a frame that gives way to printed lines), so `frame` and `press:` are met by it as well and `frames_drawn` counts it. After a key that makes the frame give way, wait for the text that follows it |
| `wait:TEXT` | Waits until `TEXT` is on a row of the screen |
| `gone:TEXT` | Waits until `TEXT` is on no row |
| `at:TEXT` | Waits until the cursor sits right after `TEXT` on its row: a typed prompt with everything above it printed |
| `asks` | Waits until the program has answered the last key and asks for the next. After a `wait:` for a frame that comes back under printed lines when no question stood between (a restore in `cleat session`, a switch and a restore in `cleat account`), where `frame` would be met by the erase that gave the frame's place away. Also for a walk that must hold for a screen as it was drawn before it moved onto the screen kit, which ended no frame with `ESC[J` (the regression tests of each older screen) |
| `snap:NAME` | Keeps the screen as it is now under `NAME` |
| `press:KEYS` | Sends the keys one at a time and waits for a frame after each |
| `key:KEYS` | Sends the keys and waits for nothing |
| `raw:KEYS` | Sends the bytes in one write with no holding back |
| `file:PATH` | Reads until the file PATH holds something, with the deadline of every other waiting step |
| `pause:MS` | Reads for that many milliseconds. Only for a test whose subject is the gap itself |
| `resize:RxC` | Resizes the window: `TIOCSWINSZ`, then `SIGWINCH`, as a terminal does. No screen of cleat catches the signal: it reads the window before its next frame |
| `hangup` | Closes the terminal under the program, as closing its window does |
| `exit` | Waits for the program to end and notes its exit status |

Keys are text with named keys in angle brackets: `<UP> <DOWN> <LEFT> <RIGHT> <ENTER> <ESC> <SPACE> <TAB> <BS> <DEL>
<HOME> <END> <PGUP> <PGDN> <CTRL-C> <CTRL-D> <CTRL-U>`, the application-mode arrows `<SS3-UP>` to `<SS3-RIGHT>` and
`<LT>` for a literal `<`. A name that is no key is an error, so a typo never becomes typed text.

A key goes out when the terminal shows the program asking for one. On Linux the driver also reads in `/proc`
that the program is asleep. A Mac has no `/proc`, so there the driver is blind: a terminal that echoes is all it
sees and every terminal echoes before its program has started. So no key is sent to a program that has written
nothing yet, unless it is inside a read of one key: the driver waits for the first byte and a moment of quiet
after it, five seconds at most. `PTYDRIVE_BLIND=1` makes the driver as blind on Linux as it is on a Mac:

```bash
PTYDRIVE_BLIND=1 test/bats/bin/bats test/unit/egress_pty.bats test/unit/pty_screens.bats
```

Such a run stands for a Mac only while the variable does blind the driver, so one test of `egress_pty.bats`
holds that: a walk that ends differently blind and with `/proc`. Another holds the moment of quiet after the
first byte, a tenth of a second blind and three hundredths with `/proc`. Neither registry of the tree reaches
`test/pty`, so the breaks of the driver those tests must catch are run by hand in a copy of the tree.

Which step after which key:

- On the front screen, the list, a group and a service's hosts every key draws a frame. Use `press:`.
- A key that opens a prompt or the review draws no frame of its own to wait for. Use `key:`, then `wait:` for the
  prompt's label or the question (`wait:Find a service >`, `wait:Save? [Y/n]`).
- Wait for a text that is new. A text that was already on the screen matches at once.
- The typed choices and the typed list print their prompt last, below lines that were on the screen before. Use
  `at:` with the end of the prompt (`at:or q to cancel:`, `at:>`). A key sent while the lines above the prompt are
  still being printed is echoed by the terminal in the middle of them. Where a line above the prompt ends as the
  prompt does, wait for the form's last line first: the head of the typed form of `cleat kit` ends in `<box>`, so
  in a window that shows that line whole a bare `at:>` is met in the instant it is printed. The walk is
  `'wait:"done" to save, "q" to cancel'`, then `at:>`. In the window of 39 columns of the scene `kit-small` that
  line is cut and ends in `…`, so its bare `at:>` holds.
- `cleat config` and `cleat kit` are on the screen kit since 2026-11 and are walked as the editor is: `frame`,
  then `press:`. Enter that saves prints lines: use `key:<ENTER>`, then `wait:` for what follows. Enter on a kit
  draws its models in the place of the list, which is one more frame: `press:<ENTER>`.
- `cleat session` is on the screen kit since 2026-11-19 and is walked as the editor is: `frame`, then `press:`.
  Enter on a session draws its menu in the place of the list and the right arrow the trash, each one more frame:
  `press:<ENTER>`, `press:<RIGHT>`. A rename and a delete print their lines in the frame's place and ask: use
  `key:<ENTER>`, then `at:New name:` or `at:Delete it? [y/N]`, then the answer and `frame` for the list that
  comes back under the receipt. A restore asks nothing, so the erase that gives the frame's place to its
  receipt is the first thing written after the key and `frame` would be met by it: use `key:<ENTER>`, then
  `wait:` for the status line of the list that comes back (`wait:Trash: 1 item`), then `asks`.
- `cleat account` is on the screen kit since 2026-11-19, the last screen to move. It is walked the same way:
  `frame`, then `press:`. Enter on an account draws its menu in the place of the list and the right arrow the
  trash. A rename and a remove ask first: `key:<ENTER>`, then `at:New name:` or `at:Remove it? [y/N]`, then
  the answer and `frame`. A switch (Use here) and a restore ask nothing: `key:<ENTER>`, then `wait:` for a
  text of the list that comes back (`wait:switch or edit`, `wait:The trash is empty`), then `asks`. One line
  of a switch's receipt is 93 columns wide, so a walk that shows it has a window of 100.
- A key that ends the program is `key:q`, then `exit`.

A lone Esc is handled by the driver. bash only takes `ESC` as the Esc key when nothing follows it for a second, so
after `<ESC>` the driver sends nothing more until that second is over and the program has answered. Follow it with
`frame` or `wait:` as with any key. `press:<ESC>` does that by itself and costs one second.

A resize is noticed by a screen when the next key comes: it reads the window before every frame and a typed field
reads it after every key. No screen traps `SIGWINCH`. On a Mac a caught signal ended the wait of bash 3.2 for a
change of the terminal's modes and left the screen in line mode, deaf to every key until Enter (the macOS leg of
CI, 2026-11-30). So a resize step is followed by a key.

`at:` is met the moment the cursor sits after the text, also when the program goes on at once: a question that a
typed-ahead key answers is on the screen for an instant. A test whose subject is that the program waits there
follows `at:` with `asks`, which is met only once the program has settled and asks for a key.

A key is sent when the program asks for one. A person presses a key a long moment after the screen has settled. The
driver is faster. In the instant between the last byte of a frame and the program's read two things differ. Ctrl-C
is noted by bash and then waits for the next key. The terminal is in line mode, where it acts on Ctrl-D, Ctrl-U and
Backspace itself and the program never sees them. So `press:` and `key:` first wait until the terminal
reads a key at a time (bash `read -n1` in progress) or echoes what is typed (a typed line prompt). On Linux the
program must also be asleep, which is what blocked in a read looks like. `raw:` does not wait. A program that never
asks within the deadline fails the step with those words. This is what keeps the file green on a starved runner: it
passes on a fifth of one core.

bash leaves line mode a moment before its read begins. A trapped INT in that moment is only noted and the read waits
for the next key, on bash 3.2 and bash 5 alike. A blind driver (macOS) sent its Ctrl-C as soon as it saw the terminal out of
line mode, which can be that moment: `session-ctrl-c` stood for twenty seconds on a macOS runner in CI run 12. So a key that raises a signal
(Ctrl-C, Ctrl-\, Ctrl-Z) also waits until the program has asked for a tenth of a second with nothing written,
with `/proc` to ask or without.

## Add a test

```bash
@test "egress pty: what the screen does" {
  pty_policy "$GLOBAL" "mode = strict" "pack = npm"            # optional: a policy on disk first
  run pty_walk 24x80 egress -- frame "press:<DOWN>" snap:dev key:q exit
  assert_success                                               # every step was met
  run pty_frame dev
  assert_line "  On save: 49 hosts allowed, was 6"             # a row equals
  assert_line --partial "Development tools"                    # a row contains
  run pty_verdict
  assert_output "exit 0, terminal sane"
}
```

- `pty_walk <ROWSxCOLS> [<cleat argument>...] -- <step>...` runs `$PTY_CLI` (the real `bin/cleat`) under the pty with
  the docker stub and the isolated `HOME` of `_common_setup`, in an empty project.
- `pty_frame <name>` prints every row of a frame, `pty_row <name> <n>` one row, `pty_styles <name> [<n>]` the styled
  runs (`r6 c5-5 [fg=green] ●`), `pty_cursor <name>` the cursor (`15 17 shown`), `pty_screen <name>` the screen in
  use and its size (`main 24x80`), `pty_fits <name>` says `fits` unless a row reaches the window's last column,
  `pty_echo <name>` says `on` or `off`: whether the terminal echoed typed keys when the frame was kept.
- `pty_verdict` is one line: the exit status and how the terminal was left. `terminal sane` means off the alternate
  screen, cursor shown, no mouse or paste mode left on and the pty's termios equal to what it was before the
  program started. After a hangup there is no terminal to judge, so it reads `terminal not judged`.
- The frame `end` is always there: the screen after the program ended. A failed step adds the frame `error`.
- `pty_home_sum` prints a checksum of every file under `HOME`. Equal before and after means nothing was written.
- `pty_cleat egress status` runs the real binary off the terminal, to read a saved policy back.
- `$GLOBAL` and `$BOX_FILE` are the global policy file and the file of the project's `main` box.

`pty_walk` also judges every screen the walk stopped on by the rules of `ptycheck.py frames` (see The rules). A
walk that breaks one fails, whatever the test asserts. A test whose subject breaks a rule on purpose says which:
`PTY_LINE_WRAPS=1` for the typed form, `PTY_MAX_WRAPS=<n>` for lines it means to wrap. `PTY_RULES=0` turns every
rule off, for a small program of the instrument's own tests alone (`PTY_CLI=bash`).
`pty_check <command>` runs `ptycheck.py` on the tape of the last walk. `PTY_TERM=dumb` tells the program it runs in
that terminal, where the driver otherwise says `xterm-256color`.

The repo's rules hold here as everywhere: `run` and `assert_*` only, one assertion per line, never
`[ a ] && [ b ]`. When python3 is missing every test skips with `python3 is not on this host`, which `test.sh`
counts as a tool skip. A host with no UTF-8 locale skips as an environment fact.

The stub answers no engine probe, so the editor shows its amber engine line on every host and its smallest
window is 23 rows. The line is row 4 of a frame, under the blank line, the title and the line about Claude Code's
hosts. `pty_validated_cli` switches a test to a copy of the binary whose engine check passes, for the
true 22 row minimum. One constant differs in that copy.

A test that fails prints what the walk waited for and the screen it had. To look closer, run the same steps
through `walk.sh`.

## The rules every walk is judged by

`pty_walk` hands the tape of every walk to `ptycheck.py frames`. A stop is the screen at the moment a key went out
that the program had asked for, or the screen at the end. Every stop must keep the rules listed at the top of
`ptycheck.py`: never the whole screen, no row at the window's edge, no wrapped line, the cursor where a person
expects it, the terminal given back as it was. A broken rule fails the walk with status 4 and names the
stop, the rule and the row.

| Rule | What it refuses |
|---|---|
| `screen` | the whole terminal taken: the alternate screen entered (`ESC[?1049h`), the cursor put at an address (`ESC[H`, `ESC[<row>;<col>H`), the whole screen erased (`ESC[2J`). What the program wrote on its way to a stop counts, the last stop too |
| `edge` | a row that reaches the window's last column |
| `wrap` | a line that ran past the last column and wrapped |
| `scroll` | a full screen that scrolls (only a small program of the instrument's own tests has one). For a screen redrawn in place see below |
| `outside` | a cursor address beyond the window |
| `cursor` | a showing cursor with text to its right or below it |
| `empty` | a wait for a key on an empty full screen (again a small program alone) |
| `broken` | U+FFFD on the screen: a character cut in half |
| `ended`, `restored`, `colour`, `column`, `below` | at the end: the program was killed, the alternate screen or a hidden cursor or a mode left on, colour left on for the shell, the prompt mid line, text below the cursor |

`edge` and `wrap` are not applied to the screen left after the program ended. So a line a save prints may wrap
and break no rule. Three such wraps stand in the golden files as they are today.

No walk of cleat can be let off the rule `screen`. The tests of the instrument run small programs that take the
whole screen on purpose (`PTY_CLI=bash`). Only those may set `PTY_FULL_SCREEN=1`, which passes `--full-screen` to
`ptycheck.py frames`, or `PTY_RULES=0`, which turns every rule off. For anything else `pty_walk` refuses both with
status 5 before the walk starts. No walk can name a rule it is let off, this one or any other (see below). The
source half of the rule is a test in `regressions.bats`: no line of code in
`bin/cleat` or the shipped scripts enters the alternate screen, puts the cursor at an address or erases the whole
screen.

A screen redrawn in place is a stop on the shell's own screen with the cursor hidden. Its frame is the rows from
the cursor's row down to the last one in use. Three rules hold it:

| Rule | What it asks |
|---|---|
| `origin` | The hidden cursor waits in column 1 of a line that is not empty, the frame's first line. The frame is at most the window's rows minus one, so a row of what was above always stays |
| `scroll` | Since the stop before, the terminal scrolled by exactly the rows the frame lacks below it: max(0, the row the cursor waited on + the frame's height now - the window's rows), rows from 0. A frame that grew at the bottom of the window passes. One row more or one row less does not |
| `moved` | The cursor's row now is its row before minus the rows scrolled |

`scroll` and `moved` compare a stop with the one before when both are redrawn in place, the window kept its size
and the cursor was not shown in between. A cursor shown since the stop before means the program printed lines and
began a new frame under them, which may scroll as it opens.

One more rule reads the words of such a screen:

| Rule | What it asks |
|---|---|
| `keys` | The key hints start with `↑/↓ move` and end with `q cancel` or `q close`. The key hints are the last row of the frame when all of it is dim. Its items are two spaces apart. A typed field has a bold label on that row and is not read as key hints |

A key has one word on every screen, so a person learns it once. The rule holds the two ends of the line on
every walk. The items between them are held by `golden/keys.list` (see The key hints). The menu of
`cleat account` was the last to break the rule (`q back`) and keeps it since 2026-11-19.

Five more rules read the grammar of such a screen off its cells: where things stand and what colour they have.
`pty_walk` asks for them (`ptycheck.py frames --grammar`) on every walk of anything but a small program run by
bash and there is no switch that turns them off. They are statements about cells, so a screen nobody wrote an
assertion for is held to them from the day it is walked:

| Rule | What it asks |
|---|---|
| `margin` | Columns 1 and 2 are blank on every row of the frame |
| `title` | The frame's first row, the one the cursor waits on, holds a bold run from column 3, then nothing or one space and one dim run in a parenthesis |
| `mark` | At most one `▸` in the frame. It is cyan and in column 3. `✔` and `●` are green wherever they stand, `·` inside a box and `○` are dim, `✖` is red |
| `warning` | From a `! ` to the end of its row everything is amber. Where the `! ` starts its row, each row right under it that starts two columns further right is amber from its first character to its last: a warning is one colour on every line of it. The same for `✖ ` and red |
| `foot` | The last row of the frame is dim from column 3 to its end (the key hints), or it holds a bold run from column 3 that ends in ` >` (a typed field). The row above it is empty, or it is a status line in column 3 with an empty row above it |

The five hold a frame while a typed field is open on its last line too. The cursor shows there, after the
field's label, so the frame is told another way: its first row is the row the hidden cursor waited on at the
stop before, less the rows the terminal scrolled since. Its last row is the field's. The pane above an open
field is where a refusal stands, which is why the rules must read it. What a person typed after the label is
their own text and is read as no mark. A stop is taken for a field only when its row starts with a bold label
that ends in `>` in column 3 and the stop before was the same screen. A question under printed lines is none
and is not judged by the grammar. One limit: a walk whose very first stop is an open field has no stop before
it, so that one stop is held by its golden frame alone. No screen of cleat opens on a field.

The demo screen, `cleat config`, `cleat kit`, `cleat session`, `cleat account` and the egress editor are made
of the kit's builders and keep all five in every window. No screen is older than the kit any more and nothing
lets a walk off a rule by its name. Three tests of `egress_pty.bats` hold the rules themselves on a small
program that draws a frame as the builders make one, then the same frame with one line broken for every way a
rule can break, then a frame with a typed field open and a line broken above it.

A walk that breaks a rule on purpose says so: `PTY_MAX_WRAPS` and `PTY_LINE_WRAPS=1` for lines that may wrap,
`PTY_RULES=0` for no rule at all where the walk is a small program run by bash. That is all there is. Until
2026-11-21 a walk could also name the rules it was known to break and was let off each: `PTY_KNOWN` for a walk,
`SCENE_KNOWN` for a scene and `--known` for `ptycheck.py frames`. They were for the screens that were older than
the kit, each word with the step that would take it out. The last screen moved and all three are gone: neither
variable is read, the check refuses the option and a rule that is broken fails its walk whatever the walk says.
One test of `egress_pty.bats` and one of `pty_screens.bats` hold that.

## Golden frames

`test/unit/pty_screens.bats` walks every scene of `scenes.bash` and compares each kept frame with its file in
`golden/`, byte for byte: the rows, then the colour and weight of every run of characters. A change of a word, a
column or a colour fails with a diff. There are 62 scenes, 84 files and 377 frames:

| Scene | Windows | What it walks |
|---|---|---|
| `egress-front` | 24x80, 40x120, 23x60 | The four choices of the front screen |
| `egress-custom` | 24x80, 40x120, 23x60 | The groups, a group ticked, a group open, a service ticked, its hosts, the three modes |
| `egress-find` | 24x80, 40x120 | Find: the prompt, text typed, matches, one ticked |
| `egress-add` | 24x80, 40x120 | Add a host: a name refused, a name taken, the review |
| `egress-review` | 24x80, 40x120, 23x60 | The reviews and the lines a save prints |
| `egress-off-over-strict` | 24x80 | No limits over a strict policy and its question |
| `egress-long` | 24x80, 23x60 | Eight sites and a 71 character host name |
| `egress-box` | 24x80, 40x120 | Box scope |
| `egress-validated` | 24x80, 22x60 | The editor on a validated engine, which is what a Mac with Docker Desktop shows |
| `egress-mac` | 24x80 | The same engine through every screen: the front screen, Custom, the Mode row, a group, a service's hosts, find, the matches, a host refused, the review, a no with the frame again and the save |
| `egress-ctrl-c` | 24x80 | The editor left with Ctrl-C from the Custom list |
| `egress-typed-host` | 24x80 | A service with a host that has a part to type: the key hint `space type the name`, the prompt for the part and the host a typed name makes |
| `egress-hosts-cut` | 24x80 | A service's hosts with a host whose purpose is cut beside an empty tick box: the row that wrapped at 80 columns where ambiguous-width characters are drawn wide, until the editor's rows were made by the builders |
| `typed-choices`, `typed-list` | 20x70, 12x50 | The typed form in windows too small for the drawn editor |
| `demo-trust` | 24x80, 16x54 | The demo screen: its list, a tick taken off, the amber pane, the red pane, the row that adds one, then the same in the smallest window that holds it |
| `demo-window` | 20x80 | Nine rows in a window of 20: the list's window follows the cursor, with its counter at the right edge |
| `demo-project` | 24x80 | The demo's second level: value rows, the amber note, table rows, Esc back |
| `demo-field` | 24x80 | The demo's typed field: the prompt, a refusal in red on both of its lines, a path taken |
| `demo-resize` | 24x80 | The demo resized to 18x60, then to 12x40, where its typed form takes over |
| `demo-narrow` | 24x80 | The demo made 24x53, one column under the 54 it asked for with rows to spare: no frame is drawn there and its typed form takes over |
| `demo-ctrl-c` | 24x80 | The demo left with Ctrl-C |
| `demo-small` | 12x40, 24x30 | The demo's typed form in a window too small, then in one of 30 columns, which is narrower than any screen of cleat asks for: its lines are cut or folded and none wraps |
| `config-global`, `config-save`, `config-project` | 24x80, 30x100, 24x70 | `cleat config` under arrows, Space, Enter and Esc |
| `config-note` | 24x80, 30x100 | `cleat config` on a Docker VM of 8 GB with memory turned to 8g: the warning in amber, one line of it where the window has one row left and both lines under a blank line where it has three |
| `config-short` | 19x80, 19x40 | `cleat config` in the shortest window that draws it, with a window of three capabilities and a counter, then in the narrowest too, with every row cut and the key hints that fit 40 columns whole |
| `config-ctrl-c` | 24x80 | `cleat config` left with Ctrl-C |
| `config-small` | 18x80 | The typed form of `cleat config` in a window one row too short for the drawn one |
| `config-egress-off` | 24x80 | The Egress row of `cleat config` turned off over a strict policy and saved: the editor opens on its flat list, with the key hint `space find a pack` |
| `kit-list` | 24x80 | `cleat kit`: the list as it opens, the green dot on the row under the cursor, `now` on what the box has, then the cursor on `none` |
| `kit-models` | 24x80 | Enter on a kit: its models in the place of the list, the worker turned, the scout turned to the widest model, Esc and the list again |
| `kit-enabled`, `kit-off` | 24x80 | A kit enabled from its models and a kit turned off from `none`: the frame stays and the lines a save prints stand under it. The second starts from a box that has the kit (`SCENE_SEED=kit`), with `now` on the kit |
| `kit-short` | 10x80, 24x40 | `cleat kit` in the shortest window that draws it, with one line of its pane cut with `…`, then in the narrowest: `now` right after the names, the pane folded to the window and the three key hints of the models that fit 40 columns |
| `kit-ctrl-c` | 24x80 | `cleat kit` left with Ctrl-C |
| `kit-small` | 32x39 | The typed form of `cleat kit` in a window one column too narrow for the drawn one, every line cut or folded to the window. That holds from 28 columns: in a narrower window a word wider than its room stays whole |
| `session-list` | 24x80 | `cleat session`: the list as it opens, the cursor on the second and on the last session, then `q`, which closes it with nothing printed under it |
| `session-menu` | 24x80 | Enter on a session: its menu in the place of the list under the session's title, the cursor on Delete, Esc and the list again |
| `session-trash` | 24x80 | The trash behind the right arrow, in the place of the list, then the list again |
| `session-rename`, `session-delete`, `session-restore` | 24x80 | A session renamed, deleted and put back: the lines of each in the place of the frame, the typed line or the question, then the receipt and the list again under it. The delete ends in the trash, where the deleted session stands first |
| `session-short`, `session-narrow` | 9x80, 24x40 | `cleat session` in the shortest window that draws it, with one session in the window and which of the three it is. Its menu there, which is what the 9 rows are for. Then in the narrowest: titles cut, enter named by one word (`⏎ open`), the menu and the trash with the key hints that fit 40 columns |
| `session-ctrl-c` | 24x80 | `cleat session` left with Ctrl-C |
| `session-small` | 24x39 | The plain list of `cleat session` in a window one column too narrow for the drawn one. Its head is cut to the window. Its rows are printed as they are and wrap there |
| `session-emptied` | 24x80 | The last session deleted with two in the trash (`SCENE_SEED=sessions_last`): the line that says so, the trash as the first level with no `esc back`, a restore, then Esc and the sessions |
| `account-list` | 24x80 | `cleat account`: the list as it opens on the shared login, `now` on the account the box uses, the cursor on each stored account, then `q`, which closes it with nothing printed under it |
| `account-menu` | 24x80 | Enter on an account: its menu in the place of the list under the account's name, the cursor on Rename, Esc and the list again |
| `account-trash` | 24x80 | An account in the trash (`SCENE_SEED=accounts_trash`): the list names it on its status line, the trash behind the right arrow, then the list again |
| `account-use` | 24x100 | The box put on an account: the receipt in the place of the frame and the list again under it with `now` on that account |
| `account-rename`, `account-remove`, `account-restore` | 24x80 | An account renamed, removed and put back: the lines of each in the place of the frame, the typed line or the question, then the receipt and the list again under it. The remove ends in the trash, where the removed account stands |
| `account-emptied` | 24x80 | No stored account left and one in the trash (`SCENE_SEED=accounts_gone`): the line that says so, the trash as the first level with no `esc back`, a restore, then Esc and the accounts |
| `account-short`, `account-narrow` | 11x80, 24x44 | `cleat account` in the shortest window that draws it, with one account in the window and which of the three it is. Its menu there. Then in the narrowest: logins cut, the menu and the trash with the key hints that fit 44 columns |
| `account-ctrl-c` | 24x80 | `cleat account` left with Ctrl-C |
| `account-small` | 24x43 | The plain list of `cleat account` in a window one column too narrow for the drawn one. Its rows are printed as they are and wrap there |
| `account-none` | 24x80, 24x44 | No stored account and nothing in the trash: the head of the screen (the box in its title, the accounts directory) as a frame of two lines, then the note that says how to make the first account. No key is read, so the scene says `SCENE_FORM=note`. In the narrowest window that draws the head the note is folded under its own words |

**Read a golden file.** It is plain text, one per scene and window:

```
scene    egress-front
command  cleat egress
window   24x80 (rows x columns)
steps    frame snap:no-limits press:<DOWN> snap:development-tools ...
ended    exit 0, terminal sane

=== no-limits: main screen, cursor hidden
  1|
  2|  Cleat egress (what every box may reach)
  ...
--- colour
  2 3-14 bold: Cleat egress
  2 16-41 dim: (what every box may reach)
```

Each `===` line opens a frame and says which screen it is on and where the cursor is. The rows follow as
`  N|text`. Under `--- colour` every styled run is `ROW FROM-TO TAGS: text`, with columns counted from 1. To see
every frame in colour without a walk, open `golden/gallery.html` in a browser: one self-contained page with no
script and no outside link. A test holds the gallery equal to the text files.

**Rewrite them.** A test that fails prints the diff (`-` the file, `+` the screen now) and how to accept it:

```bash
test/pty/golden.sh check      # the same as the test
test/pty/golden.sh update     # accept what the screens draw now: the frames, glyphs.list, keys.list and the gallery
test/pty/golden.sh review     # one page with only the frames that changed since the last commit, old beside new
test/pty/golden.sh gallery    # build the gallery again from the files as they are
```

`update` takes the suite's lock, so it must not run beside `./test.sh` or the mutation harness. A walk that
fails or breaks a rule replaces nothing. It accepts every frame that moved at once, so read `review` before the
commit and name in the commit message which frames moved and why. Commit the golden files with the change that
moved them. Any change to a word of a screen fails this file until `update` has run.

Two environment variables belong to these tools and must not be left set. With `PTY_GOLDEN_WRITE` in the
environment the four comparing tests copy their frames there and compare nothing. `PTY_GOLD_KEEP=<dir>` keeps the
tapes and frames of a run for a look afterwards. The directory must be empty at the start: one that holds an
earlier run has that earlier run compared. Nothing checks either.

A scene sets `SCENE_CLI=validated` to walk the copy of the binary whose engine check passes. `egress-validated`
and `egress-mac` do. Every other egress scene is walked against the docker stand-in, which answers as an
engine the product refuses, so the amber line `A caged box will not start on this engine` takes a row there.
100 of the 139 frames of the editor carry that line: every frame of those walks but the reviews, the frames
after a save and the screens of the two validated scenes. A Mac with Docker Desktop never shows it.

The walks keep the config directory outside `HOME`. Cleat shortens a path under `HOME` to `~` with
`${path/#${HOME}/~}`, which bash 3.2 does and bash 5 does not, so a path under `HOME` is drawn two ways and no
file could hold both. The scenes of `cleat config` are the exception (`SCENE_CONFIG=home`): that screen shows
its paths through the screen kit's `_ui_path`, which draws `~` the same on every bash, so its config directory
is where cleat has it by default and its frames read `~/.config/cleat/config`.

Every walk of a scene has a directory of its own for what the docker stand-in answers, so a seed that plants
an answer of the engine (`vm8`) is read by its own walk and by no other.

To add a scene, write a function `scene_<name>` in `scenes.bash`, add its name to `PTY_SCENES` and to a group in
`pty_screens.bats`, then run `update`. Beside the steps a scene may set:

| Variable | What it does |
|---|---|
| `SCENE_GLOBAL`, `SCENE_BOX` | The lines of a policy on disk before the walk |
| `SCENE_CLI=validated` | Walks the copy of the binary whose engine check passes |
| `SCENE_CLI=demo` | Walks `test/pty/demo-screen.bash` and no command of cleat. `SCENE_CMD` is then the demo's own argument, the number of rows it makes up |
| `SCENE_SCREEN=<name>` | The name the scene's screen has in `_UI_SCREENS` of `bin/cleat` (`egress`, `config`, `kit`, `session`, `account`), or in the list the demo adds its own to (`trust`). The first screen the walk stops on must show the title that list holds for the name. Never empty: every screen is on the kit |
| `SCENE_FORM=typed` | The walk is in a window too small for the drawn screen and gets its typed form, or its plain list where the screen has no typed form (`cleat session`, `cleat account`). Every screen on the kit has one such scene and one that ends in Ctrl-C |
| `SCENE_FORM=note` | The walk waits for no key under a frame: a list with nothing to pick, whose head stands above its note (`account-none`). The check of what a walk opened on reads it as it reads a typed form, with the cursor shown and the title on a row above it. It is no scene in a window too small: only `SCENE_FORM=typed` counts as one, so the one real such scene of a screen cannot be deleted behind it |
| `SCENE_LINE_WRAPS=1` | Lets typed lines wrap (the typed form, the plain lists of `cleat session` and `cleat account`) |
| `SCENE_CONFIG=home` | Has the config directory under the scratch home, `~/.config/cleat`. For a screen that shows its paths through `_ui_path` |
| `SCENE_SEED=<name>` | Calls `pty_seed_<name>` of `pty.bash` first. `sessions` plants three sessions and two in the trash, `accounts` plants `lab-a` and `work`, `accounts_trash` those two and a third, `old`, removed two days ago, `accounts_gone` that removed one alone, `sessions_last` one session of 9 MB and the two in the trash, `kit` enables the flagship kit for the project's main box, `vm8` has the docker stand-in answer `docker info` as a Docker VM of 8 GB with 4 cores does. Every id, name and address in a seed is made up. A seed must draw the same on every host and on every run: an age sits in the middle of the span that prints it, a size read from `du` in the middle of the megabyte it rounds to |

No scene can name a rule its walk breaks. Until 2026-11-21 a variable `SCENE_KNOWN` did that, for the screens
older than the kit, each word with the step of the kit's plan that would take it out. `cleat account` was the
last screen that used it, until 2026-11-19: its Ctrl-C left the list under the cursor (`below`), its menu parked
the cursor on an empty line (`origin`), its first row was no title, it had no blank row above its key hints
(`foot`) and its menu named `q back` (`keys`). `cleat session` left it earlier that day and `cleat kit` before
that. The last step of the plan took the variable out of `pty.bash` with everything that read it.

`cleat kit` was on this table until 2026-11-19: its Ctrl-C left the block under the cursor and, under bash
3.2, a terminal without echo (`below`, `restored`), its first row was no title and its key hints had words of
their own (`↑/↓ navigate`, `⏎/→ select`, `←/→ change model`). Its scenes name the screen `kit` now and no rule
they break.

### The manual release test reads the same frames

`test/manual/egress-release.d` reads screens on a Mac by expressions that no other test runs. A line there
that ends in `golden: <file> <snapshot>` names the golden frame its expression reads. The test `screens: the
manual release test reads the screens of cleat config as their golden frames draw them` takes the text in the
first pair of single quotes of each such line and applies it to the rows of that snapshot the way the script
does, with `LC_ALL=C grep -E`. It also holds how many lines carry a tag, 24 today, so one cannot leave unseen.
Five of them read `cleat kit` (step 2.14a): its key hints, the dot that follows the cursor, the title of the
models, their key hints and the list that comes back on Esc. Five more read `cleat session` in the same step:
the frame that stays when the list is closed, the first row of the menu, its key hints, the cursor on Delete
and the list that comes back on Esc.

While `golden.sh update` rewrites the files the test reads the ones the update has just written, never the
ones of the last commit. A frame and the expression that reads it change in one commit. Read against the old
files the new expression matched nothing and the update refused itself.

So a frame that changes fails in the suite when the manual test still reads the old one. Until 2026-11-15
nothing held the two together: the Egress row of `cleat config` moved three columns with the screen kit and
three expressions of step 2.27c matched nothing any more, which only a sitting on the Mac would have shown.

When a screen changes, grep `test/manual` and `test/e2e` for every text of it that changed. When you add a
check of a drawn frame to the manual test, give its line a tag and raise the count. A check with no golden
frame to read (the row of an `[egress]` section that does not resolve, a window of 50 columns) has no tag:
try its expression on a walk by hand (`walk.sh`).

## The demo screen

`test/pty/demo-screen.bash` is the worked example of a screen on the kit: a list of made-up projects with tick
boxes, tags and a pane, a second level with value rows and table rows, a typed field and a typed form. It
sources the real `bin/cleat` for the kit, runs under the strict mode that file sets, reads no file and saves
nothing. It is no command of cleat. It is in the tree for two reasons: the suite walks a screen made of nothing
but the builders, in a real terminal. And the next screen has something to copy. Its header lists the eight
steps of adding a screen and marks where the file does each.

```bash
CLEAT_BIN=test/pty/demo-screen.bash test/pty/walk.sh 24x80 -- frame 'press:<DOWN><DOWN>' 'press:<RIGHT>' key:q exit
CLEAT_BIN=test/pty/demo-screen.bash test/pty/walk.sh 20x80 9 -- frame 'press:<DOWN><DOWN><DOWN><DOWN><DOWN><DOWN>' key:q exit
```

A screen on the kit ends every frame with `ESC[J`, so its walks use `frame` and `press:`. The demo's scenes
are the three kinds of walk every screen on the kit has: its states (`demo-trust`, `demo-window`,
`demo-project`, `demo-field`, `demo-resize`, `demo-narrow`), one that ends in Ctrl-C (`demo-ctrl-c`) and one in
a window too small for it (`demo-small`). Its golden files are what the builders draw: the title, a context line, a warning
in the head, a label with its counter, rows with four of the eight marks a row can have (`[✔]`, `[·]`, `[✖]` and
`[+]`), tags, value rows, table rows, the pane with a warning and a refusal on two lines each, the status line,
the key hints and a typed field. The other four marks (`[-]`, `[/]`, `●` and `○`) are drawn through the same
builder in the golden files of the egress editor, whose rows are made of the builders. A test of
`pty_screens.bats` holds both halves of that sentence against the files. A free line (`_ui_text`) is drawn by no
screen yet: its bytes and its widths are held by `ui_kit.bats` alone. Beside them
`pty_screens.bats` holds that no key on it erases, scrolls or draws a cell twice, that none of its screens
breaks where ambiguous-width characters are drawn wide and that a hangup, Ctrl-C from the second level and
Ctrl-C from the typed field each end it with status 130 and nothing written. `smoke.bats` runs its typed form
off a terminal to the end of input.

**A window too narrow.** The demo asks `_ui_can_draw 54 16` once. The kit keeps the 54: while the region is
open `_ui_paint` writes no frame in a window with fewer columns, so the loop ends and the demo runs its typed
form, as it does when the window gets too short. A frame function holds the rows of its own views and never
the columns. `demo-narrow` walks it one column under the number. The kit reads the window as the terminal
tells it, with no least size of its own: until 2026-11-15 it took any window under 40 columns for one of 40, so
a screen that asked for 40 was drawn in a window of 30 with every row wrapped. `demo-small` at 24x30 walks a
window that narrow. The builders themselves keep a line inside the window from 11 columns up. Under that the
part of a row that is never cut is wider than the window (8 columns, 10 on a value row with both arrows), which
`ui_kit.bats` holds at both edges. A screen's own least width is what keeps a frame out of such a window.

## Every screen is known and walked

A region opens only under a name the kit's list holds (`_UI_SCREENS` in `bin/cleat`, one `name:Title` a line):
`_ui_open` refuses any other. One test of `pty_screens.bats` compares that list with the scenes, the two lists
and never their text. Every name on it has a scene that walks the screen drawn, one that ends in Ctrl-C and
one in a window too small (`SCENE_FORM=typed`). Every scene names a screen the list holds. Then each walk is
asked what it really opened on (`ptycheck.py opens`): at its first stop the hidden cursor waits on a row that
starts with the title the list holds for the scene's name, or for a typed form a row above the prompt does.
So a scene cannot name one screen and walk another.

No scene is let off. Until 2026-11-21 a list in `pty_screens.bats` (`NOT_ON_KIT_SCENES`) named the scenes of
the screens that were not on the kit yet, which named no screen. The step that moved a screen gave its scenes
the screen's name, added the walk in a window too small and took its group off the list. The list was empty
since `cleat account` moved on 2026-11-19 and the last step of the kit's plan deleted it. A scene with no
screen fails the test.

One more thing holds a screen to its name, from the source: one function opens each name of `_UI_SCREENS`, the
screen's own. It hands `_ui_open` the name written out (`regressions.bats`, the guard of the openers). A
second screen that opened under a name another screen has would otherwise need no line of the list and no
scene.

## What the emulator covers

Exactly what Cleat writes, counted from `bin/cleat` and from recorded sessions:

| Bytes | Meaning |
|---|---|
| CR, LF, BS, TAB, BEL | carriage return, line feed with scrolling, backspace, tab stops of eight, bell (ignored) |
| `ESC[H`, `ESC[<row>;<col>H` | cursor home and position |
| `ESC[<n>A`, `ESC[<n>B` | cursor up and down |
| `ESC[J`, `ESC[2J` | erase below, erase the screen |
| `ESC[K`, `ESC[2K` | erase to the end of the line, erase the line |
| `ESC[...m` | 0, 1 bold, 2 dim, 4 underline, 30 to 37, `38;5;<n>` |
| `ESC[?25h/l` | cursor shown and hidden |
| `ESC[?1049h/l` | the alternate screen, with its own grid and cursor |
| `ESC[?12l`, `?1000`, `?1002`, `?1003`, `?1006`, `?2004` | cursor blink (from `tput cnorm`), mouse reporting, bracketed paste |

Text is decoded as UTF-8. A wide character takes two columns and a combining mark joins the character before it,
both by `unicodedata`. A line that reaches the last column wraps on the next character, as xterm does.

Anything else stops the walk with exit status 3 and the bytes:

```
ptydrive: the program wrote a CSI sequence: b'\x1b[6n'
```

That is on purpose. When `bin/cleat` starts to print a new sequence, add it to `Emulator` in `ptydrive.py` with the
meaning xterm gives it, then add a row to the table above. Do not make the emulator skip what it does not know.

The emulator was checked against pyte, the screen emulator of the prototype this replaced. `walk.sh -t FILE` (or
`ptydrive.py run --tape FILE`) records every byte read, every resize and the place of every snap.
`pyte_compare.py --pyte <dir> FILE...` feeds the same bytes to both and compares rows, cursor, screen and styles at
each snap. pyte is not shipped here. Install it into a directory of your own to repeat the check after a change to
the emulator:

```bash
test/pty/walk.sh -t /tmp/walk.json 24x80 egress -- frame snap:front 'press:<DOWN><RIGHT>' snap:list key:q exit snap:after
test/pty/pyte_compare.py --pyte /some/dir /tmp/walk.json
```

## What each redraw showed on its way

`ptycheck.py flicker <tape>` says what each redraw showed between two settled screens: a whole-screen erase, a
scroll, a cell that went blank and came back. `--expect erases=N,scrolls=N,cells=N` makes it a check. Seven
tests hold the counts of today:

- The front screen, the list, a group and a service's hosts under keys: 0 erases, 0 scrolls, 0 cells drawn twice.
  Every walk starts on the window's first row and the editor holds a frame to the window's rows minus one, so no
  frame lacks a row. `egress_pty.bats` starts the editor on the last row: 7 rows scrolled when Custom opens and
  no other.
- The prompts and the reviews: 0 whole-screen erases. Until 2026-11 there were 14, one where each review opened
  on the alternate screen. The rows scrolled and the cells are not counted there: a review is printed lines,
  which scroll the terminal as any printed text does.
- `cleat config` under keys and through a save: 0 erases, 0 scrolls, 0 cells drawn twice, in 168 redraws. 124
  of them are the walks by keys alone, 44 the two walks that save (`config-save`, `config-project`), where the
  saved line and a question follow the frame with the cursor shown. Until 2026-11 it erased every row of its
  block before it wrote it again: 89 of the 107 redraws of its scenes blanked cells on the way. It is on the
  screen kit now, where a frame is one write of lines that each end in an erase to the end of the line. The
  walk that hands over to the egress editor (`config-egress-off`) is not in this count: the editor's taller
  frame scrolls the terminal as it opens.
- `cleat kit` under keys and through a save: the same three zeros, in 32 redraws of six walks. Until
  2026-11-19 every key erased each row of its block before it wrote it again and the models were printed under
  the list. The models take the list's place now, a shorter frame whose paint erases what the taller one left.
- `cleat session` under keys: the same three zeros, in 26 redraws of six walks. Until 2026-11-19 its frame
  left a line a write, its menu was printed under three lines of its own and a change of view erased the frame
  before the other was drawn. The menu and the trash take the list's place now.
- A rename, a delete and a restore in `cleat session`: 0 whole-screen erases and 0 rows scrolled, in 19 redraws
  of three walks. The cells are not counted there: the lines of an action are printed where the frame stood.
  The list that comes back under each receipt ends inside a window of 24 rows, so nothing scrolls. The test's
  comment writes the sum out.
- The demo screen under keys: the same three zeros.

The counts come from the bytes. They do not show what a terminal paints between two reads and no test measures
time: a slow redraw passes.

## The characters

`golden/glyphs.list` holds every character outside ASCII that reaches a screen: 15 of them, 9 of ambiguous
width, none wide. A new one fails the test. The last line of the list counts the screens that break in a
terminal set to draw ambiguous-width characters two columns wide (a setting of Terminal.app and iTerm2, off by
default): 1 of 594, the typed list at 20x70. It was 34 of 402 while the editor's pane stood two columns further
right: at 60 columns a pane line with an arrow in it then reached the edge. Then it was 21 of 486. 20 of
those were `cleat config` at 24x70, every screen of that walk: its rows were cut by characters to one column
short of the window, with no budget for a dot or an arrow drawn wide. They left when `cleat config` moved onto
the kit. The kit's builders budget every such character two columns (the dot of an empty tick box, an arrow in
a label or a key hint, the ellipsis of a cut), so a frame made of them wraps no row under that setting in a
window of 11 columns or more (see The demo screen for what is narrower). One test holds the demo's 55 stopped
screens to 0, one the 171 of `cleat config`, one the 285 of the egress editor, one the 27 of `cleat kit`
with its typed form at 39 columns and one the 36 of `cleat session`, without its plain list, whose
rows are printed as they are. Drawn in place such a screen
does not only wrap a row: its frame walks down a row on every key.

The editor's rows are made of the builders since 2026-11-15. Until then the editor cut each row by a count of
its characters and one of its rows did wrap at 80 columns, which this count never showed because no scene
stopped on it: among a service's hosts, a row with an empty tick box and a cut purpose was 79 characters and 81
columns where the dot and the ellipsis are drawn wide. `egress-hosts-cut` stops there now. The count is of the
walked screens and no more: `egress_ui.bats` builds every row of the editor at ten widths and holds each to the
window by the same budget (`no row passes the last column but one`). Whether a font has the 15 characters is not checked by anything. The
editor's mark for what is refused is `✖` (U+2716), the one `error` prints. It was `✘` (U+2718).

## The key hints

`golden/keys.list` holds every item of the key hints of every walked screen, sorted, one a line: 20 of them
today. `ptycheck.py keys <tape>...` prints the list and a test of `pty_screens.bats` compares it with the file,
as another does for the characters. `golden.sh update` rewrites it, so a new item is a line of a diff a person
reads. The list is closed on purpose: before a new item goes in, look for the word the key already has (`move`,
`toggle`, `change`, `open`, `save`, `back`, `cancel`, `close`). An action row says what it asks for (`space
find a service`, `space add a host`) and Enter says what it does on that row. `cleat config` shows its five
items from 59 columns and three of them (`↑/↓ move`, `⏎ save`, `q cancel`) in a narrower window, since the line
is never cut. `cleat kit` does the same for its models: five items from 61 columns, four without `esc back`
from 51 and three (`↑/↓ move`, `⏎ enable kit`, `q cancel`) in a narrower window. `cleat session` keeps its
three items and names enter by one word under 42 columns (`⏎ open` where it reads `⏎ rename or delete`). The
list holds 19 items. Three left with `cleat kit` on 2026-11-19 (`↑/↓ navigate`, `⏎/→ select`, `←/→ change model`),
one with `cleat session` the same day (`← back`, which its trash showed where it now names `esc back`) and the
last word of a screen older than the kit with `cleat account` (`q back`, which its menu showed where it now names
`esc back` and `q close`). Two items the editor shows had no walk that stopped
on their row and so were not on the list: `space type the name` (a host with a part to type) and `space find a
pack` (the flat list behind the Egress row of `cleat config`). The scenes `egress-typed-host` and
`config-egress-off` stop there now.

## tmux as a second emulator

Every other test here trusts the emulator of `ptydrive.py`. The last test of `pty_screens.bats` feeds the bytes
of every walk to tmux, a second emulator that shares no code with it. It compares rows, cursor, screen and
attributes at every stop. On Linux that was 659 stopped screens in 70 walks with no difference, in tmux 3.3a.
The scenes `demo-resize` and `demo-narrow` are compared apart and none of their seven stops is: each comes after
a resize of the shell's own screen, where tmux folds the lines again and xterm and the driver cut them. What
stood there before the resize is no screen of cleat's to answer for.

**CI must install tmux.** With no tmux on the host that test skips with `needs tmux`. `test.sh` counts that as
a skip for a missing tool, so a suite leg that runs with `TEST_MAX_SKIPPED=0` fails. That is meant: a runner
that loses tmux must not read green. The workflow installs it on every suite leg, by apt on the Linux and WSL2
legs and by brew on the macOS leg. On your own Mac: `brew install tmux`. `test/e2e/check.sh` fails its terminal
layer on that skip too. `ptycheck.py tmux` ends with a reason within about ten seconds when tmux fails or its
pane never starts.

## What these tests cannot see

They read an emulator fed by a pseudo-terminal, with a docker stand-in. The first two below were shown by
breaking the product and watching both files pass. The first review showed them on the track's own branch and
they were not made again on the merged tree.

- **Time.** A quarter of a second added to every redraw of the egress editor passes every test.
- **A held key.** With echo left on in the egress editor a held arrow prints `^[[B` into the frame and the
  whole suite passes. `cleat config` echoed a key that arrived while it drew until it moved onto the screen kit,
  whose region turns echo off. No test holds that for either.
- **Option chords.** No walk sends one. `NAMED` in `ptydrive.py` has no such key. Unit tests of the key reader
  and of the prompt hold that a chord closes nothing (`config.bats` "key reader: arrows in either form, Esc
  alone or twice, chords and longer sequences", `egress_ui.bats` "egress picker: a prompt edits its line a key at
  a time").
- **`cleat config` between 41 and 69 columns** and in project scope under 24 rows. The walks have 100, 80, 70
  and 40 columns and 30, 24, 19 and 18 rows. Unit tests of `config.bats` hold its frame at 58, 59 and 60 columns
  and at every boundary of its rows.
- **The kit, sessions and accounts pickers** beyond the frames of their scenes. Each has its list, its second
  screen, Ctrl-C, its shortest and its narrowest window and its typed form or plain list. Sessions and accounts
  have the trash and every action too. A live account switch, which hands a running session over, is in no
  walk: the stand-in for Docker runs no box.
- **The look on the validated engine**, but for the frames of `egress-validated` and `egress-mac`.
- **What the machine reports.** The stand-in names no box. It names no VM size and no core count unless a
  scene's seed plants them. One scene does (`config-note`, a VM of 8 GB with 4 cores). So the memory note of `cleat
  config` is in its golden files as the warning alone: its two milder forms are held by `config.bats`.
- **`cleat config` under a resize** as a golden frame. One walk of `regressions.bats` narrows its window, then
  shortens it, then makes it too short. One sourced test of `config.bats` holds what the typed form takes
  over. Both read the driver's emulator, which cuts a line where Terminal.app, iTerm2 and tmux fold it again.
- **A window of the editor after a resize** as a golden frame. Its resize is held by assertions in
  `egress_pty.bats` and by the rules. The demo's two are golden frames (`demo-resize`, `demo-narrow`), in the
  driver's emulator alone.
- **A terminal that re-wraps lines on a resize.** The emulator cuts them, as xterm does. Terminal.app, iTerm2
  and tmux re-wrap, which matters for a screen drawn in place: a window narrowed while a typed prompt is open can
  leave rows of the old frame above the new one.
- **A terminal's echo between two keys of the real editor.** Inside a key read bash turns echo off itself, so a
  walk of the editor reads `off` whatever the kit did. A small program on the kit that waits in a plain read
  holds it (`regressions.bats`).
- **A font and a colour scheme.** No file can see either.
- **macOS, but for one run.** Both files ran on a Mac once, by `test/e2e/check.sh` on 2026-11-22: 88 of 89 tests
  passed. The one that failed sent the first key of a walk before the program had started, which a blind driver
  did. It is mended and both files pass on Linux with the driver made blind (`PTYDRIVE_BLIND=1`). The mended tree
  has not run on a Mac.

`test/e2e/COVERAGE.md`, item 5, lists the keys that stay with a person because of this.

## Mutation entries

The entries named `vnext_egress_pty_*` in `test/mutation_regressions.sh` break one terminal behaviour each in
`bin/cleat` and expect a test of `egress_pty.bats` to fail: the restore on each exit path, the alternate screen
put back, the blank line above the title, the cursor left on the title, the way back up one row short, the
escape reader's one second, the resize, the bytes of the arrows. `vnext_egress_pty_rule_frame_scrolls`
breaks a thing no assertion looks at and the rules must catch. The entries named `vnext_screens_*` break
one thing a test of `pty_screens.bats` must see: a colour, one column, a word, the window of a long list, a
row erased before its text, a whole-screen erase, a new character and an escape sequence the emulator does not
model. The entries named `vnext_ui_*` break the screen kit's region one thing at a time. Two of them,
`vnext_ui_keys_q_quit` and `vnext_ui_keys_first_item`, change a word of the front screen's key hints that no
assertion of their test reads: the rule `keys` must catch them. `vnext_screens_new_key_hint` draws an item
`keys.list` does not hold. The entries named `vnext_ui_rule_*` do the same for the grammar: each changes a
colour or a column of one builder (`_ui_note`, `_ui_title`, `_ui_row`, `_ui_pane`, `_ui_warn`, `_ui_keys`) and
names a test whose assertions read no colour, so the rules `margin`, `title`, `mark`, `warning` and `foot` must
catch it in the walks of the demo. `vnext_screens_demo_*` break what only the demo's golden frames or its walks
see. Two of them take out what holds a screen to the window it asked for: `vnext_screens_demo_narrowed` lets a
frame be painted in a window narrower than that (the walk `demo-narrow` must catch it) and
`vnext_screens_demo_under_40_columns` makes the kit read a window under 40 columns as one of 40 again
(`demo-small` at 24x30 must). Every other rule a builder keeps has its entry against `test/unit/ui_kit.bats`.
Run one by its name:

```bash
test/mutation_regressions.sh vnext_egress_pty_alt_screen_enter
test/mutation_regressions.sh vnext_screens_egress_colour_only
```

A change to `_egress_frame_front`, `_egress_frame_build`, `_egress_frame_list`, `_egress_legend_line`, `_egress_draw`, `_ui_open`,
`_ui_paint`, `_ui_field`, `_config_frame`, `_config_ring`, `_EGRESS_CHROME_LINES` or any builder of the kit can leave one of
these entries with a sed that matches nothing. Run them by name after such a change. The tools themselves (`ptycheck.py`, `ptygold.py`,
`ptydrive.py`) are not targets of the mutation harness. The tests of `egress_pty.bats` whose titles say `the
rules` or `the flicker check` hold that each sees what it claims to see, on small programs that break one thing
each.
