# The real-terminal layer

`test/unit/egress_pty.bats` runs `bin/cleat` as a program inside a pseudo-terminal, sends it real key bytes and
asserts on the screen a person would see. The sourced tests call the editor's functions with canned keys. This
layer is the only one that sees the terminal itself: the alternate screen, echo, the cursor, a resize signal, an
escape sequence that arrives in two reads and what is left behind after Ctrl-C.

`test/unit/pty_screens.bats` is its neighbour, the screens without eyes. It walks the egress editor, its typed
form and `cleat config` through every state a person can reach at several window sizes and judges what the walks
show four ways: golden frames, rules on every stopped screen, what each redraw showed on its way and the
characters. See Golden frames and the sections after it.

Both files read an emulator and a docker stand-in, never a real terminal and never a real engine. What that
leaves to a person is said at the end, under What these tests cannot see.

| File | What it is |
|---|---|
| `ptydrive.py` | The driver and its terminal emulator. Python 3.9 standard library only, macOS and Linux |
| `pty.bash` | The bats helpers: `pty_walk`, the `pty_*` readers, policy fixtures, the golden helpers |
| `walk.sh` | One walk by hand, with the docker stub and a scratch HOME set up for you |
| `ptycheck.py` | Plays a recorded walk again and judges it: `frames` (the rules on every stopped screen), `flicker` (what each redraw showed on its way), `glyphs`, `wide`, `tmux` (the same bytes through tmux), `stops` |
| `ptygold.py` | A walk as golden text, the gallery page, the review page |
| `scenes.bash` | The scenes of the golden frames. A new screen or state is a new `snap:` there |
| `golden.sh` | `check`, `update`, `review`, `gallery` |
| `golden/` | The golden frames, `glyphs.list` and `gallery.html`. Written by `golden.sh update`, never by hand |
| `keysweep.py` | Presses every key byte once, each right after a resize. Counts the ones a key reader took for Enter. For the bash 3.2 trap bug told in its header |
| `pyte_compare.py` | Optional. Checks the emulator against pyte on recorded walks. Never run by the suite |

## Run one walk by hand

```bash
test/pty/walk.sh 24x80 egress -- frame 'press:<DOWN><RIGHT>' 'press:<SPACE>' key:q exit
```

Every step prints the screen it left, between pipes so blank edges show:

```
===== after press:<DOWN> (step 2) [alt screen 24x80, cursor hidden] =====
|  Cleat egress (what every box may reach)
|  Claude Code's own 5 hosts are always allowed.
...
===== end: exited, exit 0, terminal sane =====
```

`walk.sh` puts the docker stub first in `PATH`, points `HOME` at a fresh scratch directory and runs the command in
an empty project. Use it for every hand run. Running `ptydrive.py` on `bin/cleat` without it reaches the real Docker
daemon, where a saved global policy is pushed into every running caged box.

```bash
test/pty/walk.sh -g 'mode = strict' -g 'pack = npm' 24x80 egress main -- frame key:q exit   # a policy on disk, box scope
test/pty/walk.sh -g 'mode = strict' -b 'pack = go' 24x80 egress main -- frame key:q exit     # the box's own file too
test/pty/walk.sh -k 24x80 egress -- frame 'press:<DOWN>' 'key:<ENTER>' 'wait:Save?' 'key:y<ENTER>' exit   # keep the saved file
CLEAT_BIN=/path/to/other/cleat test/pty/walk.sh 24x80 egress -- frame key:q exit            # another binary
PATH="$HOME/.local/opt/bash32-path:$PATH" test/pty/walk.sh 24x80 egress -- frame key:q exit # under bash 3.2
```

## The steps

A walk is a list of steps, one argument each. None of them sleeps a fixed time. Each waiting step has a deadline
(20 seconds, `--deadline` or `PTYDRIVE_DEADLINE`) and fails with the reason and the screen when it passes.

| Step | What it does |
|---|---|
| `frame` | Waits for a whole full-screen frame drawn after the last key. Cleat's editors end every frame with `ESC[J`, so this is exact |
| `wait:TEXT` | Waits until `TEXT` is on a row of the screen |
| `gone:TEXT` | Waits until `TEXT` is on no row |
| `at:TEXT` | Waits until the cursor sits right after `TEXT` on its row: a typed prompt with everything above it printed |
| `asks` | Waits until the program has answered the last key and asks for the next. For a screen redrawn in place with no `ESC[J` at its end (`cleat config`), where `frame` has nothing to count |
| `snap:NAME` | Keeps the screen as it is now under `NAME` |
| `press:KEYS` | Sends the keys one at a time and waits for a frame after each |
| `key:KEYS` | Sends the keys and waits for nothing |
| `raw:KEYS` | Sends the bytes in one write with no holding back |
| `pause:MS` | Reads for that many milliseconds. Only for a test whose subject is the gap itself |
| `resize:RxC` | Resizes the window: `TIOCSWINSZ`, then `SIGWINCH` |
| `hangup` | Closes the terminal under the program, as closing its window does |
| `exit` | Waits for the program to end and notes its exit status |

Keys are text with named keys in angle brackets: `<UP> <DOWN> <LEFT> <RIGHT> <ENTER> <ESC> <SPACE> <TAB> <BS> <DEL>
<HOME> <END> <PGUP> <PGDN> <CTRL-C> <CTRL-D> <CTRL-U>`, the application-mode arrows `<SS3-UP>` to `<SS3-RIGHT>` and
`<LT>` for a literal `<`. A name that is no key is an error, so a typo never becomes typed text.

Which step after which key:

- On the front screen, the list, a group and a service's hosts every key draws a frame. Use `press:`.
- A key that opens a prompt or the review draws no frame of its own to wait for. Use `key:`, then `wait:` for the
  prompt's label or the question (`wait:Find a service >`, `wait:Save? [Y/n]`).
- Wait for a text that is new. A text that was already on the screen matches at once.
- The typed choices and the typed list print their prompt last, below lines that were on the screen before. Use
  `at:` with the end of the prompt (`at:or q to cancel:`, `at:>`). A key sent while the lines above the prompt are
  still being printed is echoed by the terminal in the middle of them.
- A key that ends the program is `key:q`, then `exit`.

A lone Esc is handled by the driver. bash only takes `ESC` as the Esc key when nothing follows it for a second, so
after `<ESC>` the driver sends nothing more until that second is over and the program has answered. Follow it with
`frame` or `wait:` as with any key. `press:<ESC>` does that by itself and costs one second.

A resize is noticed by the editor when the next key comes, so a resize step is followed by a key.

A key is sent when the program asks for one. A person presses a key a long moment after the screen has settled. The
driver is faster. In the instant between the last byte of a frame and the program's read two things differ. Ctrl-C
is noted by bash and then waits for the next key. The terminal is in line mode, where it acts on Ctrl-D, Ctrl-U and
Backspace itself and the program never sees them. So `press:` and `key:` first wait until the terminal
reads a key at a time (bash `read -n1` in progress) or echoes what is typed (a typed line prompt). On Linux the
program must also be asleep, which is what blocked in a read looks like. `raw:` does not wait. A program that never
asks within the deadline fails the step with those words. This is what keeps the file green on a starved runner: it
passes on a fifth of one core.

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
  runs (`r5 c5-5 [fg=green] ●`), `pty_cursor <name>` the cursor (`15 17 shown`), `pty_screen <name>` the screen in
  use and its size (`alt 24x80`), `pty_fits <name>` says `fits` unless a row reaches the window's last column.
- `pty_verdict` is one line: the exit status and how the terminal was left. `terminal sane` means off the alternate
  screen, cursor shown, no mouse or paste mode left on and the pty's termios equal to what it was before the
  program started. After a hangup there is no terminal to judge, so it reads `terminal not judged`.
- The frame `end` is always there: the screen after the program ended. A failed step adds the frame `error`.
- `pty_home_sum` prints a checksum of every file under `HOME`. Equal before and after means nothing was written.
- `pty_cleat egress status` runs the real binary off the terminal, to read a saved policy back.
- `$GLOBAL` and `$BOX_FILE` are the global policy file and the file of the project's `main` box.

`pty_walk` also judges every screen the walk stopped on by the rules of `ptycheck.py frames` (see The rules). A
walk that breaks one fails, whatever the test asserts. A test whose subject breaks a rule on purpose says which:
`PTY_RULES=0` for none, `PTY_LINE_WRAPS=1` for the typed form, `PTY_MAX_WRAPS=<n>` for lines it means to wrap.
`pty_check <command>` runs `ptycheck.py` on the tape of the last walk.

The repo's rules hold here as everywhere: `run` and `assert_*` only, one assertion per line, never
`[ a ] && [ b ]`. When python3 is missing every test skips with `python3 is not on this host`, which `test.sh`
counts as a tool skip. A host with no UTF-8 locale skips as an environment fact.

The stub answers no engine probe, so the editor shows its amber engine line on every host and its smallest
window is 23 rows. `pty_validated_cli` switches a test to a copy of the binary whose engine check passes, for the
true 22 row minimum. One constant differs in that copy.

A test that fails prints what the walk waited for and the screen it had. To look closer, run the same steps
through `walk.sh`.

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

## Golden frames

`test/unit/pty_screens.bats` walks every scene of `scenes.bash` and compares each kept frame with its file in
`golden/`, byte for byte: the rows, then the colour and weight of every run of characters. A change of a word, a
column or a colour fails with a diff. There are 14 scenes, 30 files and 180 frames:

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
| `typed-choices`, `typed-list` | 20x70, 12x50 | The typed form in windows too small for the full screen |
| `config-global`, `config-save`, `config-project` | 24x80, 30x100, 24x70 | `cleat config` under arrows, Space, Enter and Esc |

**Read a golden file.** It is plain text, one per scene and window:

```
scene    egress-front
command  cleat egress
window   24x80 (rows x columns)
steps    frame snap:no-limits press:<DOWN> snap:development-tools ...
ended    exit 0, terminal sane

=== no-limits: alt screen, cursor hidden
  1|  Cleat egress (what every box may reach)
  ...
--- colour
  1 3-14 bold: Cleat egress
  1 16-41 dim: (what every box may reach)
```

Each `===` line opens a frame and says which screen it is on and where the cursor is. The rows follow as
`  N|text`. Under `--- colour` every styled run is `ROW FROM-TO TAGS: text`, with columns counted from 1. To see
every frame in colour without a walk, open `golden/gallery.html` in a browser: one self-contained page with no
script and no outside link. A test holds the gallery equal to the text files.

**Rewrite them.** A test that fails prints the diff (`-` the file, `+` the screen now) and how to accept it:

```bash
test/pty/golden.sh check      # the same as the test
test/pty/golden.sh update     # accept what the screens draw now: the frames, glyphs.list and the gallery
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

A scene sets `SCENE_CLI=validated` to walk the copy of the binary whose engine check passes. Only
`egress-validated` does. Every other egress scene is walked against the docker stand-in, which answers as an
engine the product refuses, so the amber line `A caged box will not start on this engine` takes a row there.
83 of the 121 frames of the full-screen editor carry that line: every frame of those walks but the reviews and
the end screens. A Mac with Docker Desktop never shows it.

The walks keep the config directory outside `HOME`. Cleat shortens a path under `HOME` to `~` with
`${path/#${HOME}/~}`, which bash 3.2 does and bash 5 does not, so a path under `HOME` is drawn two ways and no
file could hold both.

## The rules

`ptycheck.py frames <tape>` judges every screen the program stopped on: it asked for a key, or it ended.
`pty_walk` applies it to every walk of both files.

| Rule | What it refuses |
|---|---|
| `edge` | a row that reaches the window's last column |
| `wrap` | a line that ran past the last column and wrapped |
| `scroll` | a full screen that scrolls. A screen redrawn in place may scroll only while it opens |
| `outside` | a cursor address beyond the window |
| `cursor` | a showing cursor with text to its right or below it |
| `empty` | a wait for a key on an empty full screen |
| `moved` | a screen redrawn in place that draws its rows somewhere else |
| `broken` | U+FFFD on the screen: a character cut in half |
| `ended`, `restored`, `colour`, `column`, `below` | at the end: the program was killed, the alternate screen or a hidden cursor or a mode left on, colour left on for the shell, the prompt mid line, text below the cursor |

`edge` and `wrap` are not applied to the screen left after the program ended. So a line a save prints may wrap
and break no rule. Three such wraps stand in the golden files as they are today.

## What each redraw showed on its way

`ptycheck.py flicker <tape>` says what each redraw showed between two settled screens: a whole-screen erase, a
scroll, a cell that went blank and came back. `--expect erases=N,scrolls=N,cells=N` makes it a check. Three
tests hold the counts of today:

- The front screen, the list, a group and a service's hosts under keys: 0 erases, 0 scrolls, 0 cells drawn twice.
- The prompts and the reviews: 14 whole-screen erases, each where a review opens. 0 scrolls. The cells are not
  counted there.
- `cleat config`: 0 whole-screen erases and 0 scrolls. The cells are not counted there. It blanks every row it
  redraws on every key, which is a known finding.

The counts come from the bytes. They do not show what a terminal paints between two reads and no test measures
time: a slow redraw passes.

## The characters

`golden/glyphs.list` holds every character outside ASCII that reaches a screen: 14 of them, 8 of ambiguous
width, none wide. A new one fails the test. The last line of the list counts the screens that break in a
terminal set to draw ambiguous-width characters two columns wide (a setting of Terminal.app and iTerm2, off by
default): 34 of 320. Whether a font has the 14 characters is not checked by anything.

## tmux as a second emulator

Every other test here trusts the emulator of `ptydrive.py`. The last test of `pty_screens.bats` feeds the bytes
of every walk to tmux, a second emulator that shares no code with it. It compares rows, cursor, screen and
attributes at every stop. On Linux that was 350 stopped screens in 30 walks with no difference, in tmux 3.3a.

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
  whole suite passes. `cleat config` does echo a key that arrives while it draws. No test holds that.
- **Option chords.** No walk sends one. `NAMED` in `ptydrive.py` has no such key. Unit tests of the key reader
  and of the prompt hold that a chord closes nothing (`config.bats` "_read_keypress: arrows in either form, Esc
  alone or twice, chords and longer sequences", `egress_ui.bats` "egress picker: a prompt edits its line a key at
  a time").
- **`cleat config` at 50 columns** and in a window under 21 rows. The walks have 80, 70 and 100 columns.
- **The kit, sessions and accounts pickers.** They have no scene.
- **The look on the validated engine**, but for the eight frames of `egress-validated`.
- **What the machine reports.** The stand-in names no box, no VM size and no core count, so the two note rows
  of `cleat config` are blank in every golden file.
- **A window after a resize** as a golden frame. The resize is held by assertions in `egress_pty.bats` and by
  the rules.
- **A font, a colour scheme and macOS.** Neither file has run on a Mac. `/tmp` being a link there, the locale
  names and tmux from brew are handled in code that no Mac has run yet.

`test/e2e/COVERAGE.md`, item 5, lists the keys that stay with a person because of this.

## Mutation entries

The entries named `vnext_egress_pty_*` in `test/mutation_regressions.sh` break one terminal behaviour each in
`bin/cleat` and expect a test of `egress_pty.bats` to fail: the restore on each exit path, the alternate screen,
the escape reader's one second, the resize signal, the bytes of the arrows. `vnext_egress_pty_rule_frame_scrolls`
breaks a thing no assertion looks at and the rules must catch. The ten entries named `vnext_screens_*` break
one thing a test of `pty_screens.bats` must see: a colour, one column, a word, the window of a long list, a
whole-screen erase in each of three places, a new character and an escape sequence the emulator does not model.
Run one by its name:

```bash
test/mutation_regressions.sh vnext_egress_pty_alt_screen_enter
test/mutation_regressions.sh vnext_screens_egress_colour_only
```

A change to `_egress_frame_front`, `_egress_frame_build`, `_egress_frame_list`, `_egress_draw`,
`_egress_tui_enter`, `_config_picker_draw` or `_EGRESS_CHROME_LINES` can leave one of these entries with a sed
that matches nothing. Run them by name after such a change. The tools themselves (`ptycheck.py`, `ptygold.py`,
`ptydrive.py`) are not targets of the mutation harness. Three tests of `egress_pty.bats` hold that the rules and
the flicker check see what they claim to see, on small programs that break one thing each.
