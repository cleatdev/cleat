#!/usr/bin/env python3
"""ptydrive.py: run a program in a real pseudo-terminal, send it keys and read
the screen a person would see.

Python 3 standard library only (3.9 and later, macOS and Linux). The screen is
resolved by the small terminal emulator in this file. It models exactly what
Cleat prints and stops with the offending bytes on anything else, so a new
escape sequence in bin/cleat is noticed here and never silently dropped.

USAGE
  ptydrive.py run [options] -- <command> [<arg>...] -- <step>...
  ptydrive.py get <result.json> frame <name>        the rows of a frame
  ptydrive.py get <result.json> row <name> <n>      one row, counted from 1
  ptydrive.py get <result.json> styles <name> [<n>] the styled runs of a frame
  ptydrive.py get <result.json> cursor <name>       "<row> <col> shown|hidden"
  ptydrive.py get <result.json> screen <name>       "main|alt <rows>x<cols>"
  ptydrive.py get <result.json> echo <name>         "on" or "off": whether the
                                                    terminal echoed typed keys
                                                    when the frame was kept
  ptydrive.py get <result.json> fits <name>         "fits", or the rows that reach
                                                    the window's last column
  ptydrive.py get <result.json> verdict             "exit 0, terminal sane"
  ptydrive.py get <result.json> field <field>       exit, sane, error, ...
  ptydrive.py get <result.json> names               the frames in the result
  ptydrive.py replay <tape.json> [--json]           emulate a recorded walk again

OPTIONS OF run
  --size ROWSxCOLS   the window (default 24x80)
  --cwd DIR          run the command in DIR
  --env K=V          one more variable for the command (repeatable)
  --deadline SECS    longest wait of any one step (default 20, or
                     $PTYDRIVE_DEADLINE). A walk never sleeps a fixed time.
  --json FILE        write the result as JSON to FILE (- is stdout). Without
                     it the frames are printed as text for a person.
  --frames           print the text frames even with --json
  --tape FILE        record every byte read and every resize, for replay
  --raw FILE         save the raw bytes the program wrote

STEPS (one argument each, run in order)
  frame          wait for a whole frame drawn after the last key. A screen
                 on Cleat's screen kit ends every frame with ESC[J, so this
                 is exact for a frame. The erase of a frame is an ESC[J too
                 (a close that erases, a frame that gives way to printed
                 lines): frame and press: are met by it as well. After a key
                 that makes the frame give way, wait for the text that
                 follows it.
  wait:TEXT      wait until TEXT is on a row of the screen
  gone:TEXT      wait until TEXT is on no row
  at:TEXT        wait until the cursor sits right after TEXT on its row, as it
                 does at a typed prompt once everything above it is printed.
                 After a key it first waits for the program to write something.
  asks           wait until the program has answered the last key and asks
                 for the next. For a screen redrawn in place with no ESC[J at
                 its end (cleat config), where frame has nothing to count.
                 Send one key, then asks: the cursor of such a screen is back
                 where it was only when the redraw is whole. After a key that
                 opens another screen the cursor waits somewhere else: there
                 wait: for the last text that screen draws comes first, then
                 asks, which is met once the program reads a key at a time.
  snap:NAME      keep the screen as it is now under NAME
  press:KEYS     send the keys one at a time and wait for a frame after each
  key:KEYS       send the keys and wait for nothing. A lone <ESC> is held
                 apart from the next key: bash only sees it after a second.
  raw:KEYS       send the bytes in one write, with no holding back
                 press: and key: send nothing until the program asks for a
                 key (see WHEN A KEY IS SENT below). raw: does not wait.
  file:PATH      read until the file PATH holds something. For a step that has
                 to come behind what a helper of the test wrote down.
  pause:MS       read for MS milliseconds. Only for a test whose subject is
                 the gap itself (an escape sequence split across reads).
  resize:RxC     resize the window (TIOCSWINSZ, then SIGWINCH)
  hangup         close the terminal under the program, as a closed window does
  exit           wait for the program to end and note its exit status

KEYS is text with named keys in angle brackets:
  <UP> <DOWN> <LEFT> <RIGHT>       ESC [ A, B, C, D
  <SS3-UP> <SS3-DOWN> <SS3-LEFT> <SS3-RIGHT>   ESC O A, B, C, D
  <ENTER> <ESC> <SPACE> <TAB> <BS> <DEL> <HOME> <END> <PGUP> <PGDN>
  <CTRL-C> <CTRL-D> <CTRL-U> <LT> (a literal <)

WHEN A KEY IS SENT
  A person presses a key a long moment after the screen has settled, when the
  program sits in its read. A driver is faster than that. Two things differ
  in the instant between the last byte of a frame and the read:
    - Ctrl-C raises the signal at once, bash notes it and then starts a read
      that nothing interrupts. The trap only runs after the next key.
    - a program that reads one key at a time (bash read -n1) leaves the
      terminal in line mode between two reads. There the terminal itself
      acts on Ctrl-D, Ctrl-U and Backspace and the program never sees them.
  So press: and key: wait until the terminal shows the program asking: it is
  in key-at-a-time mode (ICANON off), or it echoes what is typed, which is a
  typed line prompt. Line mode with echo off is a screen between two keys.
  There the driver waits. Where /proc tells (Linux) the program must
  also be asleep, which is what blocked in a read looks like. A program that
  never asks within the deadline fails the step with those words.
  bash leaves line mode a moment before its read begins and a Ctrl-C in that
  moment waits for the next key too. Nothing outside the program shows that
  moment, so a key that raises a signal (Ctrl-C, Ctrl-Z, Ctrl-backslash) also waits
  until the program has asked a tenth of a second with nothing written.
  Every terminal echoes before the program in it has started. Nothing tells
  a driver on macOS (or one run with PTYDRIVE_BLIND=1) that the program is
  still busy. On Linux a program that waits for a child reads as asleep. So
  a key is never sent to a program that has written nothing yet,
  unless it is inside a read of one key: the driver waits for its first
  byte and a moment of quiet after it, for five seconds at most (the
  deadline where that is shorter). Then the key goes out to a program that
  reads a typed line without a word. raw: waits for none of this.

RESULT
  frames: name, step, screen (main or alt), rows, cols, lines (one string per
  row, right-stripped), widths (columns in use per row), cursor [row, col]
  from 0, cursor_hidden, styles. A frame kept by snap: also has echo:
  whether the terminal echoed typed keys at that moment (null when it could
  not be asked).
  A last frame named "end" is always taken.
  exit: the exit status, 128 + n after signal n, null when it never ended.
  sane: true when the program ended with the terminal as it found it: off the
  alternate screen, cursor shown, no mouse or paste mode left on and the
  pty's termios equal to what it was before the program started. null after
  a hangup, where there is no terminal left to look at.

EXIT STATUS of run
  0 the walk ran to its end, 1 a step failed (the reason and the screen are
  printed), 2 usage, 3 the program wrote something the emulator does not model.
"""
import base64
import codecs
import errno
import fcntl
import json
import os
import re
import select
import signal
import struct
import sys
import termios
import time
import unicodedata

# ── The emulator ────────────────────────────────────────────────────────────
# What Cleat writes, counted from bin/cleat and from recorded sessions:
#   CR LF BS TAB BEL
#   CSI H, CSI <row>;<col> H        cursor home and position
#   CSI <n> A, CSI <n> B            cursor up and down
#   CSI J, CSI 2 J                  erase below, erase the screen
#   CSI K, CSI 2 K                  erase to the end of the line, the line
#   CSI ... m                       0 1 2 4, 30 to 37, 38;5;<n>
#   CSI ? ... h and l               25 cursor, 1049 alternate screen, 12 blink
#                                   (tput cnorm), 1000 1002 1003 1006 mouse,
#                                   2004 bracketed paste
#   OSC 8 with a url opens a link, OSC 8 with none ends it. ST ends both
#                                   (ESC \ or BEL).
#                                   Drawn as its text. The url of each
#                                   link opened is kept in Emulator.links.
# Anything else raises Unmodelled.

MODES = {
    12: "cursor blink",
    25: "cursor shown",
    1000: "mouse clicks",
    1002: "mouse drags",
    1003: "mouse moves",
    1006: "mouse sgr",
    1049: "alternate screen",
    2004: "bracketed paste",
}
# Modes a program must not leave on behind it.
STRAY_MODES = (1000, 1002, 1003, 1006, 2004)
FG = {30: "black", 31: "red", 32: "green", 33: "yellow", 34: "blue",
      35: "magenta", 36: "cyan", 37: "white"}
PLAIN = ("", False, False, False)          # fg, bold, dim, underline
BLANK = (" ", PLAIN)
GROUND, ESC, CSI, OSC, OSC_ESC = 0, 1, 2, 3, 4
OSC_MAX = 4096                      # the longest OSC taken, in characters


class Unmodelled(Exception):
    """The program wrote bytes this emulator has no model for."""

    def __init__(self, seq, why):
        Exception.__init__(self, "%s: %r" % (why, seq.encode("utf-8", "replace")))
        self.seq = seq
        self.why = why


def char_width(ch, ambiguous=1):
    """Columns a character takes: 0 for a combining mark, 2 for a wide one.
    `ambiguous` is what a character of East Asian width class A takes: 1 as
    xterm, Terminal.app and iTerm2 ship, 2 with their wide setting turned on."""
    if unicodedata.combining(ch):
        return 0
    if unicodedata.category(ch) in ("Mn", "Me", "Cf"):
        return 0
    eaw = unicodedata.east_asian_width(ch)
    if eaw in ("W", "F"):
        return 2
    if eaw == "A":
        return ambiguous
    return 1


class Grid:
    """One screen: rows of (text, style) cells and a cursor. A wide character
    is its text in one cell and an empty string in the next."""

    def __init__(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.cells = [[BLANK] * cols for _ in range(rows)]
        self.r = 0
        self.c = 0
        self.wrap = False              # the next character starts a new line
        self.wraps = 0                 # lines that ran past the last column
        self.scrolls = 0               # lines pushed off the top
        self.journal = None            # a list here gets every cell change

    def _set(self, r, c, cell):
        """Every change of a cell. ptycheck.py reads the journal to see what a
        cell showed between two frames."""
        if self.journal is not None and self.cells[r][c] != cell:
            self.journal.append((r, c, self.cells[r][c], cell))
        self.cells[r][c] = cell

    def linefeed(self):
        if self.r < self.rows - 1:
            self.r += 1
        else:
            del self.cells[0]
            self.cells.append([BLANK] * self.cols)
            self.scrolls += 1
            if self.journal is not None:
                self.journal.append(None)      # a scroll: every row moved

    def _split_wide(self, r, c):
        """Blank the other half of a wide character about to be overwritten."""
        row = self.cells[r]
        if row[c][0] == "" and c > 0:
            self._set(r, c - 1, BLANK)
        if c + 1 < self.cols and row[c + 1][0] == "" and row[c][0] != "":
            self._set(r, c + 1, BLANK)

    def put(self, ch, width, style):
        if width == 0:
            c = self.c if self.wrap else self.c - 1
            if c >= 0:
                if self.cells[self.r][c][0] == "" and c > 0:
                    c -= 1
                text, st = self.cells[self.r][c]
                self._set(self.r, c, (unicodedata.normalize("NFC", text + ch), st))
            return
        if self.wrap or (width == 2 and self.c == self.cols - 1):
            self.c = 0
            self.wrap = False
            self.wraps += 1
            self.linefeed()
        self._split_wide(self.r, self.c)
        self._set(self.r, self.c, (ch, style))
        if width == 2 and self.c + 1 < self.cols:
            self._split_wide(self.r, self.c + 1)
            self._set(self.r, self.c + 1, ("", style))
        if self.c + width >= self.cols:
            self.c = self.cols - 1
            self.wrap = True
        else:
            self.c += width

    def erase_line(self, r, start, end):
        for c in range(start, end):
            self._set(r, c, BLANK)

    def resize(self, rows, cols):
        """What xterm does without reflow: columns are cut or added on the
        right, rows are cut below the cursor first and then off the top, so
        the cursor's line stays on the screen. New rows come at the bottom."""
        if cols < self.cols:
            self.cells = [row[:cols] for row in self.cells]
        elif cols > self.cols:
            self.cells = [row + [BLANK] * (cols - self.cols) for row in self.cells]
        while len(self.cells) > rows:
            if len(self.cells) - 1 > self.r:
                self.cells.pop()
            else:
                del self.cells[0]
                self.r -= 1
        while len(self.cells) < rows:
            self.cells.append([BLANK] * cols)
        self.rows, self.cols = rows, cols
        self.r = max(0, min(self.r, rows - 1))
        self.c = max(0, min(self.c, cols - 1))
        self.wrap = False

    def lines(self):
        return ["".join(cell[0] for cell in row).rstrip() for row in self.cells]

    def widths(self):
        """Columns in use on each row: one past the last cell that is not blank."""
        out = []
        for row in self.cells:
            n = len(row)
            while n and row[n - 1][0] in (" ", ""):
                n -= 1
            out.append(n)
        return out


def style_tags(style):
    fg, bold, dim, underline = style
    tags = []
    if fg:
        tags.append("fg=" + fg)
    if bold:
        tags.append("bold")
    if dim:
        tags.append("dim")
    if underline:
        tags.append("underline")
    return " ".join(tags)


class Emulator:
    def __init__(self, rows, cols, ambiguous=1):
        self.rows, self.cols = rows, cols
        self.ambiguous = ambiguous     # columns of a class A character
        self.clears = 0                # CSI 2 J seen: the whole screen erased
        self.outside = 0               # cursor addresses past the window
        self.main = Grid(rows, cols)
        self.alt = Grid(rows, cols)
        self.grid = self.main
        self.on_alt = False
        self.cursor_hidden = False
        self.style = PLAIN
        self.saved_style = PLAIN
        self.modes = {}                # private modes other than 25 and 1049
        self.alt_entered = 0
        self.addressed = 0             # CSI H seen: the cursor put at an address
        self.shows = 0                 # CSI ? 25 h seen: the cursor shown
        self.frames = 0                # CSI J seen: whole frames drawn
        self.state = GROUND
        self.seq = ""
        self.links = []                # the url of every OSC 8 that opened a link
        self.decoder = codecs.getincrementaldecoder("utf-8")("replace")

    def idle(self):
        """True between sequences: nothing half read."""
        return self.state == GROUND

    def feed(self, data):
        for ch in self.decoder.decode(data):
            if self.state == GROUND:
                if ch == "\x1b":
                    self.state = ESC
                elif ch >= " " and ch != "\x7f" and not ("\x80" <= ch <= "\x9f"):
                    self.grid.put(ch, char_width(ch, self.ambiguous), self.style)
                else:
                    self._control(ch)
            elif self.state == ESC:
                if ch == "]":
                    self.state = OSC
                    self.seq = ""
                    continue
                if ch != "[":
                    self.state = GROUND
                    raise Unmodelled("\x1b" + ch, "an escape that is not a CSI sequence")
                self.state = CSI
                self.seq = ""
            elif self.state == OSC:
                if ch == "\x07":
                    self._osc(self.seq)
                elif ch == "\x1b":
                    self.state = OSC_ESC
                elif len(self.seq) < OSC_MAX:
                    self.seq += ch
                else:
                    self.state = GROUND
                    raise Unmodelled("\x1b]" + self.seq, "an OSC sequence longer than this emulator takes")
            elif self.state == OSC_ESC:
                if ch != "\\":
                    self.state = GROUND
                    raise Unmodelled("\x1b]" + self.seq + "\x1b" + ch, "an OSC sequence not ended by ST")
                self._osc(self.seq)
            else:
                if ch in "0123456789;?" and len(self.seq) < 32:
                    self.seq += ch
                elif "@" <= ch <= "~":
                    self.state = GROUND
                    self._csi(self.seq, ch)
                else:
                    self.state = GROUND
                    raise Unmodelled("\x1b[" + self.seq + ch, "a malformed or unmodelled CSI sequence")

    def _osc(self, seq):
        """OSC 8 opens a link (with a url) or ends one (with none). Its text
        is drawn as any text. Any other OSC is not modelled."""
        self.state = GROUND
        parts = seq.split(";", 2)
        if len(parts) != 3 or parts[0] != "8":
            raise Unmodelled("\x1b]" + seq, "an OSC sequence that is not a link")
        if parts[2]:
            self.links.append(parts[2])

    def _control(self, ch):
        g = self.grid
        if ch == "\r":
            g.c = 0
            g.wrap = False
        elif ch == "\n":
            g.linefeed()
        elif ch == "\b":
            g.wrap = False
            if g.c > 0:
                g.c -= 1
        elif ch == "\t":
            g.wrap = False
            g.c = min((g.c // 8 + 1) * 8, g.cols - 1)
        elif ch == "\a":
            pass
        else:
            raise Unmodelled(ch, "a control character")

    def _csi(self, params, final):
        seq = "\x1b[" + params + final
        private = params.startswith("?")
        body = params[1:] if private else params
        if "?" in body:
            raise Unmodelled(seq, "a malformed CSI sequence")
        nums = [int(p) if p else None for p in body.split(";")] if body else []
        g = self.grid
        if private:
            if final not in "hl" or not nums or any(n not in MODES for n in nums):
                raise Unmodelled(seq, "a private mode")
            for n in nums:
                self._mode(n, final == "h")
        elif final == "m":
            self._sgr(nums, seq)
        elif final == "H" and len(nums) <= 2:
            row = (nums[0] if nums else None) or 1
            col = (nums[1] if len(nums) > 1 else None) or 1
            if row > g.rows or col > g.cols:
                self.outside += 1
            self.addressed += 1
            g.r = max(0, min(row - 1, g.rows - 1))
            g.c = max(0, min(col - 1, g.cols - 1))
            g.wrap = False
        elif final in "AB" and len(nums) <= 1:
            n = (nums[0] if nums else None) or 1
            g.r = max(0, g.r - n) if final == "A" else min(g.rows - 1, g.r + n)
            g.wrap = False
        elif final == "J" and len(nums) <= 1:
            what = (nums[0] if nums else None) or 0
            if what == 0:
                g.erase_line(g.r, g.c, g.cols)
                for r in range(g.r + 1, g.rows):
                    g.erase_line(r, 0, g.cols)
                self.frames += 1
            elif what == 2:
                for r in range(g.rows):
                    g.erase_line(r, 0, g.cols)
                self.clears += 1
            else:
                raise Unmodelled(seq, "an erase in display")
            g.wrap = False
        elif final == "K" and len(nums) <= 1:
            what = (nums[0] if nums else None) or 0
            if what == 0:
                g.erase_line(g.r, g.c, g.cols)
            elif what == 2:
                g.erase_line(g.r, 0, g.cols)
            else:
                raise Unmodelled(seq, "an erase in line")
            g.wrap = False
        else:
            raise Unmodelled(seq, "a CSI sequence")

    def _mode(self, n, on):
        if n == 25:
            self.cursor_hidden = not on
            if on:
                # Counted so ptycheck.py can tell a frame drawn again where it
                # stood from a new one begun under printed lines: a program
                # shows the cursor before it prints lines or asks a question.
                self.shows += 1
        elif n == 1049:
            if on and not self.on_alt:
                # Saves the cursor and its style, as xterm does. The
                # alternate screen starts empty.
                self.saved_style = self.style
                self.alt = Grid(self.rows, self.cols)
                self.grid = self.alt
                self.on_alt = True
                self.alt_entered += 1
            elif not on and self.on_alt:
                self.grid = self.main
                self.on_alt = False
                self.style = self.saved_style
        else:
            self.modes[n] = on

    def _sgr(self, nums, seq):
        fg, bold, dim, underline = self.style
        i = 0
        nums = nums or [0]
        while i < len(nums):
            n = nums[i] or 0
            if n == 0:
                fg, bold, dim, underline = PLAIN
            elif n == 1:
                bold = True
            elif n == 2:
                dim = True
            elif n == 4:
                underline = True
            elif n in FG:
                fg = FG[n]
            elif n == 38 and i + 2 < len(nums) and nums[i + 1] == 5 and nums[i + 2] is not None:
                fg = str(nums[i + 2])
                i += 2
            else:
                raise Unmodelled(seq, "a colour or attribute")
            i += 1
        self.style = (fg, bold, dim, underline)

    def resize(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.main.resize(rows, cols)
        self.alt.resize(rows, cols)

    def lines(self):
        return self.grid.lines()

    def has(self, text):
        return any(text in line for line in self.grid.lines())

    def before_cursor(self):
        """The cursor's row up to the cursor, without the blanks at its end."""
        g = self.grid
        end = g.c + 1 if g.wrap else g.c
        return "".join(cell[0] for cell in g.cells[g.r][:end]).rstrip()

    def stray_modes(self):
        return [n for n in STRAY_MODES if self.modes.get(n)]

    def styles(self):
        """Styled runs as [row, col_from, col_to, tags, text], from 0. A blank
        inside a run joins its words, one at the end is dropped."""
        out = []
        g = self.grid
        for y in range(g.rows):
            run = None
            x = 0
            for text, style in g.cells[y]:
                key = style_tags(style)
                blank = not text.strip() and not style[3]
                if blank:
                    if run and run[3] == key and key:
                        run[4] += text or " "
                    else:
                        if run and run[3]:
                            out.append(run)
                        run = None
                elif run and run[3] == key and key:
                    run[4] += text
                else:
                    if run and run[3]:
                        out.append(run)
                    run = [y, x, x, key, text]
                x += 1
            if run and run[3]:
                out.append(run)
        for run in out:
            run[4] = run[4].rstrip()
            run[2] = run[1] + len(run[4]) - 1
        return out

    def frame(self, name, step):
        g = self.grid
        return {
            "name": name, "step": step,
            "screen": "alt" if self.on_alt else "main",
            "rows": self.rows, "cols": self.cols,
            "lines": g.lines(),
            "widths": g.widths(),
            "cursor": [g.r, g.c],
            "cursor_hidden": self.cursor_hidden,
            "styles": self.styles(),
        }


# ── The driver ──────────────────────────────────────────────────────────────

NAMED = {
    "<UP>": b"\x1b[A", "<DOWN>": b"\x1b[B", "<RIGHT>": b"\x1b[C", "<LEFT>": b"\x1b[D",
    "<SS3-UP>": b"\x1bOA", "<SS3-DOWN>": b"\x1bOB", "<SS3-RIGHT>": b"\x1bOC", "<SS3-LEFT>": b"\x1bOD",
    "<ENTER>": b"\r", "<ESC>": b"\x1b", "<SPACE>": b" ", "<TAB>": b"\t",
    "<BS>": b"\x7f", "<DEL>": b"\x1b[3~", "<HOME>": b"\x1b[H", "<END>": b"\x1b[F",
    "<PGUP>": b"\x1b[5~", "<PGDN>": b"\x1b[6~",
    "<CTRL-C>": b"\x03", "<CTRL-D>": b"\x04", "<CTRL-U>": b"\x15", "<LT>": b"<",
}
KEY_RE = re.compile(r"<[A-Z0-9-]+>")
ESC_WAIT = 1.0      # bash reads the byte after an ESC for one second
QUIET_SEEN = 0.03   # asks: how long the screen is still once /proc shows the program asleep
QUIET_BLIND = 0.1   # asks: the same where nothing shows it (macOS)
# How long the first key of a walk is held for a program that has written
# nothing yet and is not inside a read of one key (see _wait_first_word). A
# whole walk of a small program took a fifth of a second on the Mac that
# first met this, the start of python and of bash included, so five seconds
# is a start twenty-five times slower than that one. It is also a quarter of
# the default deadline of one step: a program that reads a typed line
# without a word still gets its key long before the walk would give up.
FIRST_WORD = 5.0
ESC_GIVE_UP = 3.0   # an ESC that draws nothing is taken as read after this
# A key the terminal turns into a signal (Ctrl-C, Ctrl-\, Ctrl-Z) waits until
# the program has asked for this long with nothing written (see
# _hold_signal_key). The moment it guards is a few microseconds long.
SIGNAL_KEYS = b"\x03\x1c\x1a"
SIGNAL_QUIET = 0.1
# PTYDRIVE_BLIND=1 makes the driver as blind as it is on a Mac: /proc is never
# asked, so nothing tells whether the program runs or sleeps. For the tests
# that hold on Linux what a walk does on a host with no /proc.
BLIND = os.environ.get("PTYDRIVE_BLIND") == "1"


class Usage(Exception):
    pass


class WalkError(Exception):
    pass


def key_tokens(spec):
    """'a<DOWN>' as [('a', b'a'), ('<DOWN>', b'\\x1b[B')]. A name in angle
    brackets that is no key is an error, so a typo never becomes typed text."""
    out = []
    i = 0
    while i < len(spec):
        m = KEY_RE.match(spec, i)
        if m:
            if m.group(0) not in NAMED:
                raise Usage("unknown key %s" % m.group(0))
            out.append((m.group(0), NAMED[m.group(0)]))
            i = m.end()
        else:
            out.append((spec[i], spec[i].encode("utf-8")))
            i += 1
    if not out:
        raise Usage("no keys in a key step")
    return out


def set_winsize(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def termios_diff(before, after):
    """Words for what differs between two tcgetattr results."""
    names = ["iflag", "oflag", "cflag", "lflag", "ispeed", "ospeed", "cc"]
    out = []
    for i, name in enumerate(names):
        if before[i] == after[i]:
            continue
        if name == "lflag":
            bits = []
            for flag in ("ECHO", "ICANON", "ISIG", "IEXTEN"):
                bit = getattr(termios, flag)
                if (before[i] ^ after[i]) & bit:
                    bits.append("%s %s" % (flag, "on" if after[i] & bit else "off"))
            out.append("lflag (%s)" % (", ".join(bits) or "other bits"))
        else:
            out.append(name)
    return ", ".join(out)


class Session:
    def __init__(self, cmd, rows, cols, env, cwd, deadline):
        self.cmd = cmd
        self.env = env
        self.cwd = cwd
        self.deadline = deadline
        self.emu = Emulator(rows, cols)
        self.master = None
        self.slave = None
        self.pid = None
        self.rc = None
        self.signal = None
        self.hung_up = False
        self.eof = False
        self.stopped = False
        self.before = None
        self.raw = bytearray()
        self.tape = []
        self.out_bytes = 0
        self.frames_at_send = 0
        self.out_at_send = None
        self.sent_len = 0
        self.cur_at_send = None
        self.esc_at = None
        self.esc_out = 0

    def _ms(self):
        """Milliseconds since the program started, for the tape."""
        return int((time.monotonic() - self.t0) * 1000)

    def spawn(self):
        self.t0 = time.monotonic()
        self.master, self.slave = os.openpty()
        set_winsize(self.slave, self.emu.rows, self.emu.cols)
        self.before = self._termios()
        pid = os.fork()
        if pid == 0:
            try:
                # A terminal starts a program with every signal at its default
                # and none blocked. bats ignores some. bash can never trap a
                # signal that was ignored when it started.
                for n in range(1, signal.NSIG):
                    try:
                        signal.signal(n, signal.SIG_DFL)
                    except (OSError, ValueError, RuntimeError):
                        pass
                signal.pthread_sigmask(signal.SIG_SETMASK, [])
                os.setsid()
                os.close(self.master)
                try:
                    fcntl.ioctl(self.slave, termios.TIOCSCTTY, 0)
                except OSError:
                    os.close(os.open(os.ttyname(self.slave), os.O_RDWR))
                for fd in (0, 1, 2):
                    os.dup2(self.slave, fd)
                # Nothing but the terminal: a descriptor of the caller's left
                # open here would keep its pipe open for as long as the
                # program runs.
                try:
                    extra = [int(n) for n in os.listdir("/dev/fd") if n.isdigit()]
                except OSError:
                    extra = list(range(3, 256))
                for fd in extra:
                    if fd > 2:
                        try:
                            os.close(fd)
                        except OSError:
                            pass
                if self.cwd:
                    os.chdir(self.cwd)
                os.execvpe(self.cmd[0], self.cmd, self.env)
            except BaseException as e:  # noqa: B902
                try:
                    os.write(2, ("ptydrive: cannot run %s: %s\r\n" % (self.cmd[0], e)).encode())
                except OSError:
                    pass
            os._exit(127)
        self.pid = pid

    # The parent keeps the slave open, so on Linux the pty outlives the
    # program and its last bytes stay readable. macOS revokes the slave when
    # the session leader exits, so the terminal's settings are read through
    # the master, which answers for the same terminal on both.
    def _termios(self):
        last = None
        for fd in (self.master, self.slave):
            if fd is None:
                continue
            try:
                return termios.tcgetattr(fd)
            except (termios.error, OSError) as e:
                last = e
        raise WalkError("the terminal's settings could not be read: %s" % last)

    def reap(self):
        if self.rc is not None or self.pid is None:
            return
        try:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
        except ChildProcessError:
            self.rc = -1
            return
        if pid != self.pid:
            return
        if os.WIFSIGNALED(status):
            self.signal = os.WTERMSIG(status)
            self.rc = 128 + self.signal
        else:
            self.rc = os.WEXITSTATUS(status)

    def pump(self, timeout):
        """Read once, for at most `timeout` seconds. True when bytes came."""
        got = False
        if self.master is not None and not self.eof:
            try:
                ready, _, _ = select.select([self.master], [], [], timeout)
            except InterruptedError:
                ready = []
            if ready:
                try:
                    data = os.read(self.master, 65536)
                except OSError as e:
                    if e.errno not in (errno.EIO, errno.EBADF):
                        raise
                    data = b""
                if not data:
                    self.eof = True
                else:
                    got = True
                    self.raw.extend(data)
                    self.out_bytes += len(data)
                    self.tape.append({"t": "out", "ms": self._ms(), "b64": base64.b64encode(data).decode("ascii")})
                    self.emu.feed(data)
        else:
            time.sleep(min(timeout, 0.02))
        self.reap()
        return got

    def drain(self):
        while self.pump(0.05):
            pass

    def wait_until(self, pred, what):
        end = time.monotonic() + self.deadline
        while True:
            if self.emu.idle() and pred():
                return
            if self.rc is not None:
                self.drain()
                if self.emu.idle() and pred():
                    return
                raise WalkError("the program ended with status %s while the walk waited for %s" % (self.rc, what))
            if time.monotonic() >= end:
                raise WalkError("no %s within %g seconds" % (what, self.deadline))
            self.pump(0.05)

    def _hold_after_esc(self):
        """bash takes an ESC as the Esc key only when nothing follows it for
        a second. So nothing is sent after a lone ESC until that second is
        over and the program has answered it."""
        if self.esc_at is None:
            return
        while self.rc is None:
            waited = time.monotonic() - self.esc_at
            if waited >= ESC_GIVE_UP:
                break
            if waited >= ESC_WAIT and self.out_bytes > self.esc_out:
                break
            self.pump(0.02)
        self.esc_at = None

    def _lflag(self):
        """The terminal's local modes while the program runs, or None."""
        for fd in (self.slave, self.master):
            try:
                return termios.tcgetattr(fd)[3]
            except (termios.error, OSError, TypeError):
                pass
        return None

    def _asleep(self):
        """False when /proc says the program is running. True when it sleeps
        and where nothing tells (macOS)."""
        if BLIND:
            return True
        try:
            with open("/proc/%d/stat" % self.pid) as f:
                return f.read().rsplit(")", 1)[1].split()[0] == "S"
        except (OSError, IndexError):
            return True

    def _asking(self):
        """True when the terminal shows the program waiting for a key: see
        WHEN A KEY IS SENT at the top of this file."""
        lflag = self._lflag()
        if lflag is None:
            return True
        if (lflag & termios.ICANON) and not (lflag & termios.ECHO):
            return False
        return self._asleep()

    def _reads_a_key(self):
        """True while the terminal is out of line mode: the program is inside
        a read of one key (bash read -n1)."""
        lflag = self._lflag()
        return lflag is not None and not (lflag & termios.ICANON)

    def _wait_asking(self):
        start = time.monotonic()
        end = start + self.deadline
        out0 = self.out_bytes
        seen = []
        while self.rc is None and not self._asking():
            # Every change of the terminal's modes while the driver waits, for
            # the words of a wait that is never met.
            lflag = self._lflag()
            if not seen or seen[-1][1] != lflag:
                seen.append((int((time.monotonic() - start) * 1000), lflag))
            if time.monotonic() >= end:
                lflag = self._lflag()
                if lflag is not None and (lflag & termios.ICANON) and not (lflag & termios.ECHO):
                    why = "the terminal stayed in line mode with echo off"
                else:
                    why = "it never stopped running"
                raise WalkError("the program did not ask for a key within %g seconds: %s\n%s"
                                % (self.deadline, why, self._stuck_words(seen, out0)))
            self.pump(0.005)
        # Where nothing shows that the program sleeps (macOS, PTYDRIVE_BLIND=1)
        # line mode with echo on is a typed line prompt or a shell on its way
        # to a read of one key that starts a child first (the drain of
        # _ui_settle on a Mac). A key sent there is echoed by the terminal.
        # So wait for the read of one key, or for a moment of quiet, which a
        # typed line prompt gives. A program that never goes quiet gets its
        # key at the deadline of the step, as before. Only after the program
        # wrote more than the echo of the last key can be: the keys of a
        # typed line go out one after the other at once, as before.
        wrote = self.out_bytes - (self.out_at_send or 0)
        if not self._proc_tells() and wrote > 2 * self.sent_len + 8:
            still = time.monotonic()
            while self.rc is None and not self._reads_a_key() and time.monotonic() < end:
                if self.pump(0.01):
                    still = time.monotonic()
                elif time.monotonic() - still >= QUIET_BLIND:
                    break

    def _stuck_words(self, seen, out0):
        """What the driver saw while it waited: the modes of the terminal as
        they changed, the bytes the program wrote and what the system says of
        the program: ps, which a Mac has, then /proc where there is one."""
        def mode(lflag):
            if lflag is None:
                return "unreadable"
            return "%s,%s" % ("line" if lflag & termios.ICANON else "keys",
                              "echo" if lflag & termios.ECHO else "no echo")
        lines = ["  modes while it waited: " + "; ".join(
            "+%dms %s" % (ms, mode(lf)) for ms, lf in seen[:20])]
        tail = bytes(self.raw[-160:])
        lines.append("  bytes written while it waited: %d, the last %d of all: %r"
                     % (self.out_bytes - out0, len(tail), tail))
        try:
            import subprocess
            ps = subprocess.run(["ps", "-o", "stat=,wchan=,command=", "-p", str(self.pid)],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=5)
            lines.append("  ps: " + ps.stdout.decode("utf-8", "replace").strip()[:200])
        except Exception as e:
            lines.append("  ps: %s" % e)
        try:
            with open("/proc/%d/wchan" % self.pid) as f:
                lines.append("  /proc wchan: %s" % f.read().strip())
        except OSError:
            pass
        return "\n".join(lines)

    def _wait_first_word(self):
        """Hold a key until the program has written something.

        A terminal that echoes reads as a program asking for a typed line
        (see _asking) and that is how every terminal stands before the
        program in it has started. So a key that was the first step of a
        walk went out before the program's first byte wherever nothing said
        that the program was still busy. That is always so where the driver
        is blind (macOS). On Linux it is so whenever the program began by
        waiting for a child, which /proc shows as asleep. A read that came
        later did take the key, but the terminal had echoed it onto the
        screen and the stop the walk kept for it was the empty screen from
        before the program, never the screen the program stopped on. No
        rule saw that one. Found on the first run on a Mac, where a walk
        that must break the rule empty passed.

        So no key goes to a program that has written nothing yet. The
        driver waits for the first byte and then for the screen to be still
        for the moment of quiet asks waits for too. A program inside a read
        of one key (the terminal is out of line mode) asks beyond doubt and
        gets its key at once, written or not. A program that reads a typed
        line without a word never writes and never leaves line mode: after
        FIRST_WORD seconds, or the deadline of a step where that is
        shorter, the key goes out as it always did. Once the program has
        written a byte this is no wait at all, so a key after a wait:, an
        at: or a frame is sent as before."""
        if self.out_bytes:
            return
        quiet = QUIET_SEEN if self._proc_tells() else QUIET_BLIND
        end = time.monotonic() + min(FIRST_WORD, self.deadline)
        still_since = None
        while self.rc is None and time.monotonic() < end:
            if self._reads_a_key():
                return
            if self.pump(0.01):
                still_since = None
            elif self.out_bytes:
                now = time.monotonic()
                if still_since is None:
                    still_since = now
                elif now - still_since >= quiet:
                    return

    def _hold_signal_key(self):
        """Hold a key that raises a signal until the program has asked, with
        nothing written, for SIGNAL_QUIET seconds.

        bash changes the terminal's modes as its read begins and only then
        reaches the read itself. A trapped INT that lands in between is only
        noted (bash 3.2 runs such a trap at once only from inside the read,
        bash 5 looks for it just before the read and not again). The read
        then waits for the next key and the screen stands as if Ctrl-C had
        never come. A blind driver sent its Ctrl-C as soon as it saw the
        terminal out of line mode (it looks every few milliseconds), which
        can be that very moment: a macOS runner of CI stood that way for
        twenty seconds. Where /proc tells, a program that
        sleeps is in its read nearly always, but a program that sleeps in
        that moment for another reason is not. So the hold is the same for
        both. A person presses Ctrl-C long after the read began, which is
        what this walk stands for."""
        end = time.monotonic() + self.deadline
        still_since = None
        while self.rc is None:
            if self.pump(0.005):
                still_since = None
            elif self.emu.idle() and self._asking():
                now = time.monotonic()
                if still_since is None:
                    still_since = now
                elif now - still_since >= SIGNAL_QUIET:
                    return
            else:
                still_since = None
            if time.monotonic() >= end:
                raise WalkError("the program did not ask in quiet for %g seconds within %g seconds, so a key that raises a signal was not sent"
                                % (SIGNAL_QUIET, self.deadline))

    def _write(self, data, at_once=False):
        if self.master is None:
            raise WalkError("a key was sent after the terminal was hung up")
        self._hold_after_esc()
        if not at_once:
            self._wait_first_word()
            self._wait_asking()
            # The program asks, so it has written all it had to say. What of
            # that is still unread belongs to the screen it stopped on: the
            # last bytes of a frame are the ones that put its cursor back.
            while self.pump(0):
                pass
            if any(b in SIGNAL_KEYS for b in data):
                self._hold_signal_key()
        if self.rc is not None:
            self.drain()
            raise WalkError("the program had ended with status %s before a key was sent" % self.rc)
        self.frames_at_send = self.emu.frames
        self.out_at_send = self.out_bytes
        self.sent_len = len(data)
        self.cur_at_send = (self.emu.on_alt, self.emu.grid.r, self.emu.grid.c)
        # The screen as it stands here is one the program stopped on: it asked
        # for a key. ptycheck.py judges every such screen.
        self.tape.append({"t": "key", "ms": self._ms(), "asked": not at_once,
                          "b64": base64.b64encode(data).decode("ascii")})
        while data:
            try:
                n = os.write(self.master, data)
            except OSError as e:
                raise WalkError("the terminal took no more keys: %s" % e)
            data = data[n:]

    def send_keys(self, tokens):
        """Each lone ESC goes out on its own. What follows it waits."""
        batch = b""
        for name, data in tokens:
            if name == "<ESC>":
                if batch:
                    self._write(batch)
                    batch = b""
                self._write(data)
                self.esc_at = time.monotonic()
                self.esc_out = self.out_bytes
            else:
                batch += data
        if batch:
            self._write(batch)

    def send_raw(self, tokens):
        self.esc_at = None
        self._write(b"".join(data for _, data in tokens), at_once=True)
        self.esc_at = None

    def wait_frame(self, why):
        mark = self.frames_at_send
        self.wait_until(lambda: self.emu.frames > mark, "whole frame %s" % why)

    def wait_prompt(self, text):
        """A typed prompt is the last thing a program prints before it reads.
        What the screen held when the last key went out is not an answer to
        that key, so bytes written since come first."""
        mark = self.out_at_send
        self.wait_until(
            lambda: (mark is None or self.out_bytes > mark) and self.emu.before_cursor().endswith(text),
            "%r right before the cursor" % text)

    def wait_asks(self):
        """The program has answered the last key and waits for the next: it
        wrote since the key went out, it asks (see _asking), a hidden cursor
        is back where it was when the key went out and nothing more is on its
        way. A screen redrawn in place parks its cursor at the same spot
        after every redraw and leaves it while it draws, so a redraw half
        done never passes. A key that opens another screen parks it
        somewhere else. That screen is whole once the program reads a key
        at a time again: bash leaves line mode only inside the read and
        writes nothing until the read ends. Where /proc shows the program
        asleep (Linux) the quiet moment after that is short. Where nothing
        shows it (macOS) it is QUIET_BLIND seconds."""
        mark = self.out_at_send
        quiet = QUIET_SEEN if self._proc_tells() else QUIET_BLIND
        end = time.monotonic() + self.deadline
        still_since = None
        while True:
            if self.rc is not None:
                self.drain()
                raise WalkError("the program ended with status %s while the walk waited for it to ask for a key" % self.rc)
            g = self.emu.grid
            parked = (mark is None or not self.emu.cursor_hidden
                      or (self.emu.on_alt, g.r, g.c) == self.cur_at_send or self._reads_a_key())
            if self.pump(0.01):
                still_since = None
            elif (mark is None or self.out_bytes > mark) and parked and self.emu.idle() and self._asking():
                now = time.monotonic()
                if still_since is None:
                    still_since = now
                elif now - still_since >= quiet:
                    return
            else:
                still_since = None
            if time.monotonic() >= end:
                raise WalkError("the program did not ask for a key within %g seconds of the last one" % self.deadline)

    def _proc_tells(self):
        if BLIND:
            return False
        try:
            with open("/proc/%d/stat" % self.pid):
                return True
        except OSError:
            return False

    def resize(self, rows, cols):
        if self.master is None:
            raise WalkError("a resize after the terminal was hung up")
        self._hold_after_esc()
        self.emu.resize(rows, cols)
        self.tape.append({"t": "resize", "ms": self._ms(), "rows": rows, "cols": cols})
        set_winsize(self.master, rows, cols)
        # The kernel signals the foreground process group on a change of
        # size. The explicit signal covers a size set to what it already was.
        try:
            os.kill(self.pid, signal.SIGWINCH)
        except OSError:
            pass

    def hangup(self):
        if self.master is None:
            return
        self._hold_after_esc()
        self.drain()
        os.close(self.master)
        os.close(self.slave)
        self.master = self.slave = None
        self.hung_up = True

    def wait_exit(self):
        end = time.monotonic() + self.deadline
        while self.rc is None:
            if time.monotonic() >= end:
                raise WalkError("the program was still running %g seconds on" % self.deadline)
            self.pump(0.05)
        self.drain()

    def stop(self):
        """End a program the walk left running."""
        if self.rc is not None or self.pid is None:
            return
        self.stopped = True
        for sig, patience in ((signal.SIGHUP, 2.0), (signal.SIGKILL, 2.0)):
            try:
                os.killpg(self.pid, sig)
            except OSError:
                try:
                    os.kill(self.pid, sig)
                except OSError:
                    pass
            end = time.monotonic() + patience
            while self.rc is None and time.monotonic() < end:
                try:
                    self.pump(0.05)
                except Unmodelled:
                    pass
            if self.rc is not None:
                return

    def verdict(self):
        """How the terminal was left."""
        out = {
            "exit": None if self.stopped else self.rc,
            "signal": None if self.stopped else self.signal,
            "ended": "exited",
            "left_alt_screen": not self.emu.on_alt,
            "cursor_shown": not self.emu.cursor_hidden,
            "stray_modes": [MODES[n] for n in self.emu.stray_modes()],
            "termios_same": None,
            "termios_diff": "",
            "alt_entered": self.emu.alt_entered,
            "frames_drawn": self.emu.frames,
            "sane": None,
        }
        if self.stopped:
            out["ended"] = "still running at the end of the walk, stopped"
            return out
        if self.hung_up:
            out["ended"] = "exited after the hangup"
            return out
        try:
            after = self._termios()
        except WalkError as e:
            out["termios_diff"] = str(e)
            return out
        out["termios_same"] = after == self.before
        out["termios_diff"] = termios_diff(self.before, after)
        out["sane"] = bool(out["left_alt_screen"] and out["cursor_shown"]
                           and out["termios_same"] and not out["stray_modes"])
        return out

    def close(self):
        for fd in (self.master, self.slave):
            if fd is not None:
                try:
                    os.close(fd)
                except OSError:
                    pass
        self.master = self.slave = None


def verdict_words(result):
    """One line a test can hold: the exit status and how the terminal was left."""
    if result.get("sane") is True:
        left = "terminal sane"
    elif result.get("sane") is None:
        left = "terminal not judged"
        if result.get("termios_diff"):
            left += " (%s)" % result["termios_diff"]
    else:
        why = []
        if not result["left_alt_screen"]:
            why.append("still on the alternate screen")
        if not result["cursor_shown"]:
            why.append("cursor hidden")
        if result["stray_modes"]:
            why.append("left on: " + ", ".join(result["stray_modes"]))
        if not result["termios_same"]:
            why.append("termios changed: " + result["termios_diff"])
        left = "TERMINAL NOT SANE (%s)" % ", ".join(why)
    return "exit %s, %s" % (json.dumps(result.get("exit")), left)


def frame_text(fr):
    cur = "cursor hidden" if fr["cursor_hidden"] else "cursor at row %d col %d" % (fr["cursor"][0] + 1, fr["cursor"][1] + 1)
    head = "===== %s (step %s) [%s screen %dx%d, %s] =====" % (
        fr["name"], fr["step"], fr["screen"], fr["rows"], fr["cols"], cur)
    lines = list(fr["lines"])
    while lines and not lines[-1]:
        lines.pop()
    return "\n".join([head] + ["|" + line for line in lines]) + "\n"


class Walk:
    """The steps of one run and the frames they kept."""

    def __init__(self, sess, show):
        self.sess = sess
        self.show = show                # frames as text, for a person
        self.frames = []
        self.said = None

    def snap(self, name, step, shown):
        if any(fr["name"] == name for fr in self.frames):
            raise Usage("two frames named %s" % name)
        fr = self.sess.emu.frame(name, step)
        # How the terminal stood for typed keys at this moment. Not on the
        # tape, which replays the screen alone.
        lflag = self.sess._lflag() if self.sess.rc is None else None
        fr["echo"] = None if lflag is None else bool(lflag & termios.ECHO)
        self.frames.append(fr)
        self.sess.tape.append({"t": "snap", "name": name, "step": step})
        if shown:
            self.say(fr, "kept as %s" % name)
        return fr

    def say(self, fr, note=""):
        """A frame as text, or one line when it is the frame just printed."""
        if fr["lines"] == self.said and note:
            sys.stdout.write("      (%s)\n\n" % note)
        elif fr["lines"] != self.said or not note:
            sys.stdout.write(frame_text(fr) + "\n")
        self.said = fr["lines"]
        sys.stdout.flush()

    def look(self, step, n):
        """For a person every step shows where it left the screen."""
        if self.show:
            self.say(self.sess.emu.frame("after " + step, n))

    def run(self, steps):
        sess = self.sess
        for n, step in enumerate(steps, 1):
            verb, _, arg = step.partition(":")
            if verb == "frame" and not arg:
                sess.wait_frame("after the last key")
                self.look(step, n)
            elif verb == "wait" and arg:
                sess.wait_until(lambda: sess.emu.has(arg), "%r on the screen" % arg)
                self.look(step, n)
            elif verb == "gone" and arg:
                sess.wait_until(lambda: not sess.emu.has(arg), "screen without %r" % arg)
                self.look(step, n)
            elif verb == "at" and arg:
                sess.wait_prompt(arg)
                self.look(step, n)
            elif verb == "asks" and not arg:
                sess.wait_asks()
                self.look(step, n)
            elif verb == "snap" and arg:
                self.snap(arg, n, self.show)
            elif verb == "press" and arg:
                for name, data in key_tokens(arg):
                    sess.send_keys([(name, data)])
                    sess.wait_frame("after %s" % name)
                    self.look("press:" + name, n)
            elif verb == "key" and arg:
                sess.send_keys(key_tokens(arg))
            elif verb == "file" and arg:
                sess.wait_until(lambda: os.path.isfile(arg) and os.path.getsize(arg) > 0,
                                "file %s with something in it" % arg)
            elif verb == "raw" and arg:
                sess.send_raw(key_tokens(arg))
            elif verb == "pause" and arg.isdigit():
                end = time.monotonic() + int(arg) / 1000.0
                while time.monotonic() < end:
                    sess.pump(min(0.02, max(0.0, end - time.monotonic())))
            elif verb == "resize" and re.fullmatch(r"\d+x\d+", arg):
                rows, cols = arg.split("x")
                sess.resize(int(rows), int(cols))
            elif verb == "hangup" and not arg:
                sess.hangup()
            elif verb == "exit" and not arg:
                sess.wait_exit()
                self.look(step, n)
            else:
                raise Usage("unknown step %r" % step)


STEP_RE = re.compile(r"(frame|asks|hangup|exit)$|(wait|gone|at|snap|press|key|raw|file):.|pause:\d+$|resize:\d+x\d+$", re.S)


def cmd_run(argv):
    opts = {"size": "24x80", "cwd": None, "env": [], "json": None, "frames": False,
            "tape": None, "raw": None,
            "deadline": float(os.environ.get("PTYDRIVE_DEADLINE") or 20)}
    a = list(argv)
    while a and a[0] != "--":
        o = a.pop(0)
        if o == "--frames":
            opts["frames"] = True
        elif o in ("--size", "--cwd", "--json", "--tape", "--raw", "--deadline", "--env") and a:
            v = a.pop(0)
            if o == "--env":
                opts["env"].append(v)
            elif o == "--deadline":
                opts["deadline"] = float(v)
            else:
                opts[o[2:]] = v
        else:
            raise Usage("unknown option %s" % o)
    if not a:
        raise Usage("no command: ptydrive.py run [options] -- <command> -- <step>...")
    a.pop(0)
    if "--" in a:
        cut = a.index("--")
        cmd, steps = a[:cut], a[cut + 1:]
    else:
        cmd, steps = a, []
    if not cmd:
        raise Usage("no command after --")
    if not re.fullmatch(r"\d+x\d+", opts["size"]):
        raise Usage("--size wants ROWSxCOLS, as in 24x80")
    rows, cols = [int(v) for v in opts["size"].split("x")]
    snaps = set()
    for step in steps:                      # a typo fails before anything runs
        if not STEP_RE.match(step):
            raise Usage("unknown step %r" % step)
        verb, _, arg = step.partition(":")
        if verb in ("press", "key", "raw"):
            key_tokens(arg)
        if verb == "snap":
            if arg in snaps or arg in ("end", "error"):
                raise Usage("two frames named %s" % arg)
            snaps.add(arg)

    env = dict(os.environ)
    env["TERM"] = "xterm-256color"
    env.pop("LINES", None)                  # the pty's own size is the truth
    env.pop("COLUMNS", None)
    for kv in opts["env"]:
        k, _, v = kv.partition("=")
        env[k] = v
    if opts["cwd"]:
        env["PWD"] = opts["cwd"]            # a shell trusts PWD when it names the directory

    show = opts["frames"] or opts["json"] is None
    sess = Session(cmd, rows, cols, env, opts["cwd"], opts["deadline"])
    walk = Walk(sess, show)
    result = {"command": cmd, "size": [rows, cols], "steps": steps, "error": None, "frames": walk.frames}
    rc = 0
    sess.spawn()
    try:
        try:
            walk.run(steps)
            if sess.rc is not None:
                sess.drain()
        except WalkError as e:
            rc, result["error"] = 1, str(e)
        except Unmodelled as e:
            rc, result["error"] = 3, "the program wrote %s" % e
        if rc:
            # The screen the walk stopped on, before the program is ended.
            walk.snap("error", "error", False)
        sess.stop()
        walk.snap("end", "end", False)
        result.update(sess.verdict())
    finally:
        sess.stop()
        sess.close()

    if opts["raw"]:
        with open(opts["raw"], "wb") as f:
            f.write(bytes(sess.raw))
    if opts["tape"]:
        with open(opts["tape"], "w") as f:
            json.dump({"size": [rows, cols], "command": cmd, "steps": steps, "error": result["error"],
                       "ended": result["ended"], "exit": result["exit"], "signal": result["signal"], "sane": result["sane"],
                       "verdict": verdict_words(result), "events": sess.tape}, f)
    if opts["json"] == "-":
        json.dump(result, sys.stdout, ensure_ascii=False, indent=1)
        sys.stdout.write("\n")
    elif opts["json"]:
        with open(opts["json"], "w", encoding="utf-8") as f:
            json.dump(result, f, ensure_ascii=False, indent=1)
    if rc:
        sys.stderr.write("ptydrive: %s\n" % result["error"])
        sys.stderr.write(frame_text(walk.frames[-2]))
    if show:
        walk.say(walk.frames[-1], "the screen at the end")
        sys.stdout.write("===== end: %s, %s =====\n" % (result["ended"], verdict_words(result)))
    return rc


def cmd_get(argv):
    if len(argv) < 2:
        raise Usage("get <result.json> frame|row|styles|cursor|screen|echo|fits|verdict|field|names ...")
    with open(argv[0], encoding="utf-8") as f:
        result = json.load(f)
    what, rest = argv[1], argv[2:]
    out = sys.stdout

    def frame(name):
        for fr in result["frames"]:
            if fr["name"] == name:
                return fr
        raise Usage("no frame named %s (there are: %s)" % (name, ", ".join(fr["name"] for fr in result["frames"])))

    if what == "names":
        out.write("".join(fr["name"] + "\n" for fr in result["frames"]))
    elif what == "frame" and len(rest) == 1:
        out.write("".join(line + "\n" for line in frame(rest[0])["lines"]))
    elif what == "row" and len(rest) == 2 and rest[1].isdigit():
        lines = frame(rest[0])["lines"]
        n = int(rest[1])
        if not 1 <= n <= len(lines):
            raise Usage("frame %s has rows 1 to %d" % (rest[0], len(lines)))
        out.write(lines[n - 1] + "\n")
    elif what == "styles" and len(rest) in (1, 2):
        only = int(rest[1]) - 1 if len(rest) == 2 else None
        for y, x0, x1, tags, text in frame(rest[0])["styles"]:
            if only is None or y == only:
                out.write("r%d c%d-%d [%s] %s\n" % (y + 1, x0 + 1, x1 + 1, tags, text))
    elif what == "cursor" and len(rest) == 1:
        fr = frame(rest[0])
        out.write("%d %d %s\n" % (fr["cursor"][0] + 1, fr["cursor"][1] + 1, "hidden" if fr["cursor_hidden"] else "shown"))
    elif what == "screen" and len(rest) == 1:
        fr = frame(rest[0])
        out.write("%s %dx%d\n" % (fr["screen"], fr["rows"], fr["cols"]))
    elif what == "echo" and len(rest) == 1:
        echo = frame(rest[0]).get("echo")
        out.write("%s\n" % ("unknown" if echo is None else "on" if echo else "off"))
    elif what == "fits" and len(rest) == 1:
        # Cleat cuts every line one column short of the window, so a row that
        # reaches the last column is a line that was not measured.
        fr = frame(rest[0])
        wide = [(n, w) for n, w in enumerate(fr["widths"], 1) if w >= fr["cols"]]
        for n, w in wide:
            out.write("row %d reaches column %d of %d: %s\n" % (n, w, fr["cols"], fr["lines"][n - 1]))
        if not wide:
            out.write("fits\n")
    elif what == "verdict" and not rest:
        out.write(verdict_words(result) + "\n")
    elif what == "field" and len(rest) == 1:
        if rest[0] not in result:
            raise Usage("no field %s (there are: %s)" % (rest[0], ", ".join(sorted(k for k in result if k != "frames"))))
        v = result[rest[0]]
        out.write((v if isinstance(v, str) else json.dumps(v, ensure_ascii=False)) + "\n")
    else:
        raise Usage("get <result.json> frame|row|styles|cursor|screen|echo|fits|verdict|field|names ...")
    return 0


def cmd_replay(argv):
    """Feeds a tape to a fresh emulator and prints the frames it held."""
    as_json = "--json" in argv
    files = [v for v in argv if v != "--json"]
    if len(files) != 1:
        raise Usage("replay <tape.json> [--json]")
    with open(files[0]) as f:
        tape = json.load(f)
    emu = Emulator(tape["size"][0], tape["size"][1])
    frames = []
    for n, ev in enumerate(tape["events"], 1):
        if ev["t"] == "out":
            emu.feed(base64.b64decode(ev["b64"]))
        elif ev["t"] == "resize":
            emu.resize(ev["rows"], ev["cols"])
        elif ev["t"] == "snap":
            frames.append(emu.frame(ev["name"], n))
    if as_json:
        json.dump({"frames": frames}, sys.stdout, ensure_ascii=False, indent=1)
        sys.stdout.write("\n")
    else:
        for fr in frames:
            sys.stdout.write(frame_text(fr) + "\n")
    return 0


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help", "help"):
        sys.stdout.write(__doc__)
        return 0 if len(argv) > 1 else 2
    try:
        if argv[1] == "run":
            return cmd_run(argv[2:])
        if argv[1] == "get":
            return cmd_get(argv[2:])
        if argv[1] == "replay":
            return cmd_replay(argv[2:])
        raise Usage("unknown command %s" % argv[1])
    except Usage as e:
        sys.stderr.write("ptydrive: %s\n" % e)
        return 2
    except Unmodelled as e:
        sys.stderr.write("ptydrive: the tape holds %s\n" % e)
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
