# The real-terminal layer

`test/unit/egress_pty.bats` runs `bin/cleat` as a program inside a pseudo-terminal, sends it real key bytes and
asserts on the screen a person would see. The sourced tests call the editor's functions with canned keys. This
layer is the only one that sees the terminal itself: the alternate screen, echo, the cursor, a resize signal, an
escape sequence that arrives in two reads and what is left behind after Ctrl-C.

| File | What it is |
|---|---|
| `ptydrive.py` | The driver and its terminal emulator. Python 3.9 standard library only, macOS and Linux |
| `pty.bash` | The bats helpers: `pty_walk`, the `pty_*` readers, policy fixtures |
| `walk.sh` | One walk by hand, with the docker stub and a scratch HOME set up for you |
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

## Mutation entries

The entries named `vnext_egress_pty_*` in `test/mutation_regressions.sh` break one terminal behaviour each in
`bin/cleat` and expect a test of this file to fail: the restore on each exit path, the alternate screen, the
escape reader's one second, the resize signal, the bytes of the arrows. Run one by its name:

```bash
test/mutation_regressions.sh vnext_egress_pty_alt_screen_enter
```
