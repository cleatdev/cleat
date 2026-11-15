#!/usr/bin/env python3
"""ptycheck.py: judge a recorded walk the way a person watching it would.

A tape (ptydrive.py run --tape, or test/pty/walk.sh -t) holds every byte the
program wrote in the reads it arrived in, every key the driver sent, every
resize and how the walk ended. This file plays a tape again and says what a
person looking at the screen would have had to say. Python 3.9 standard
library only. tmux is needed by the tmux command alone.

USAGE
  ptycheck.py frames  [--max-wraps N] [--line-wraps] [--full-screen] [--grammar] [--known RULE,...] <tape>...
      Every screen the program stopped on (it asked for a key, or it ended)
      against the rules below. Exit 1 when one is broken. --line-wraps lets
      lines typed at on the shell's own screen reach the edge and wrap.
      --full-screen is for a program that takes the whole screen on purpose:
      it turns the rule screen off. No screen of cleat does and no walk of
      cleat may pass it. The tests of this instrument run small programs
      that do.
      --grammar adds the five rules of a screen's grammar (margin, title,
      mark, warning, foot). pty_walk passes it for every walk of anything
      but a small program run by bash. A screen that is not made of the
      screen kit's builders yet names the rules it breaks with --known,
      until the step that moves it.
      --known names rules these walks are known to break today. Each walk
      must break every one of them: it is reported and not counted. A named
      rule that a walk keeps is counted, so a name cannot outlive its fault.
  ptycheck.py flicker [--detail] [--expect erases=N,scrolls=N,cells=N] <tape>...
      What each redraw showed on its way from one stopped screen to the next:
      a whole-screen erase, a scroll, a cell that went blank and came back.
      Prints one line per redraw that showed something and one summary line.
      Exit 0, or 1 when a count named by --expect is not the count found.
      Those three counts depend on the bytes alone. How many of the cells
      were split across two reads and for how long depends on the host.
  ptycheck.py glyphs  <tape>...
      Every character outside ASCII that reached a stopped screen, with its
      East Asian width class. Exit 1 on a wide, combining or broken one.
  ptycheck.py keys    <tape>...
      Every item of the key hints of every screen redrawn in place, one a
      line, sorted, then how many there are. test/pty/golden/keys.list is
      this list for the scenes: a new item is a decision. Always exit 0.
  ptycheck.py wide    <tape>...
      The same bytes in a terminal that draws ambiguous-width characters two
      columns wide (a setting of Terminal.app and iTerm2). One summary line
      with the screens that break. Always exit 0.
  ptycheck.py tmux    <tape>...
      The same bytes through tmux, a second emulator that shares no code with
      ptydrive.py, compared at every stop: rows, cursor, screen, attributes.
      Exit 1 on a difference, 2 when tmux is not on this host.
  ptycheck.py opens   [--typed] <title> <tape>...
      Whether each walk opened on the screen it names: at its first stop the
      hidden cursor waits on a row that starts with <title> in column 3.
      With --typed the walk is one of the typed form: the cursor shows and a
      row above it starts with <title>. Exit 1 with the walk and what it
      opened on when one does not.
  ptycheck.py stops   <tape>
      The stops of a tape, one line each: where the cursor is, what wrapped
      and scrolled on the way, whether the screen was switched or the cursor
      shown on the way. For a person reading a failure.

THE RULES OF frames
  screen    no full screen: the program never enters the alternate screen
            (ESC[?1049h), never puts the cursor at an address (ESC[H,
            ESC[<row>;<col>H) and never erases the whole screen (ESC[2J). A
            screen of cleat is drawn in place under the command line and
            stays in the scrollback
  edge      no row reaches the window's last column
  wrap      no line ran past the last column and wrapped
  scroll    the full screen never scrolls. A screen redrawn in place
            scrolls by exactly the rows its frame lacks below it and by no
            other number: max(0, the row its cursor waited on + the height
            of the frame now - the rows of the window), rows from 0
  outside   no cursor address beyond the window
  cursor    a cursor that shows sits after the last thing printed: nothing to
            its right, nothing below it
  empty     the program never waits for a key on an empty full screen
  origin    the hidden cursor of a screen redrawn in place waits in column 1
            of a line that is not empty, the first line of its frame. From
            there to the last row in use is at most the window's rows minus
            one, so a row of what was above always stays
  moved     a screen redrawn in place is drawn from the row its cursor
            waited on: the cursor's row now is its row before minus the rows
            scrolled
  broken    no U+FFFD on the screen: a character cut in half
  keys      the key hints of a screen redrawn in place start with
            "↑/↓ move" and end with "q cancel" or "q close": one word for
            a key on every screen. The key hints are the last row of the
            frame when all of it is dim. Its items are two spaces apart
  With --grammar, for a screen redrawn in place and for the frame that
  stands above an open typed field, read off its cells:
  margin    columns 1 and 2 are blank on every row of the frame
  title     the row the cursor waits on, the frame's first, holds a bold
            run from column 3, then nothing or one space and one dim run in
            a parenthesis
  mark      at most one ▸ in the frame. It is cyan and in column 3. ✔ and ●
            are green wherever they stand, · inside a box and ○ are dim, ✖
            is red
  warning   from a "! " to the end of its row everything is amber. Where the
            "! " starts its row, each row right under it that starts two
            columns further right is amber from its first character to its
            last: a warning is one colour on every line of it. The same for
            "✖ " and red
  foot      the last row of the frame is dim from column 3 to its end (the
            key hints), or it holds a bold run from column 3 that ends in
            " >" (a typed field). The row above it is empty, or it is a
            status line that starts in column 3 with an empty row above it
  The last stop of a walk that ended, as well:
  ended     the program ended by itself
  restored  off the alternate screen, cursor showing, no mouse or paste mode
            left on, the terminal's settings as they were
  colour    no colour or attribute left on for the shell's prompt
  column    the cursor at the start of a line
  below     nothing printed below the cursor

A SCREEN REDRAWN IN PLACE
  A stop on the shell's own screen with the cursor hidden. Its frame is the
  rows from the cursor's row down to the last one in use. scroll and moved
  compare it with the stop before when that was one too, the window kept its
  size and the cursor was not shown in between. A cursor shown since the
  stop before means the program printed lines or asked a question and began
  a new frame under them, which may scroll as it opens. origin holds at
  every such stop that does not follow a resize.

A TYPED FIELD
  A stop with the cursor shown on a row that starts with a bold label ending
  in ">" in column 3, when the stop before was the same screen redrawn in
  place or a field of it and the window kept its size. The frame is the rows
  from the row the hidden cursor waited on, less what the terminal scrolled
  since, down to the field's row. The grammar holds it as it holds any other
  frame: the pane above an open field is where a refusal stands. What was
  typed into the field is no mark of the screen's and is not read as one. A
  walk whose very first stop is an open field has no stop before to tell
  where the frame begins, so that one stop is not judged.

A STOP
  The screen at the moment the driver sent a key the program had asked for,
  and the screen at the end. Between two stops is one redraw. Keys sent with
  raw: are not stops: the program had not asked.
"""
import base64
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ptydrive  # noqa: E402

KEY_NAMES = dict((v, k) for k, v in ptydrive.NAMED.items() if k != "<LT>")
ALT_SPLIT = re.compile(rb"(\x1b\[\?1049[hl])")


def key_words(data):
    """The bytes of a key as a person names them."""
    if data in KEY_NAMES:
        return KEY_NAMES[data]
    out = ""
    i = 0
    while i < len(data):
        for n in (4, 3, 2, 1):
            if data[i:i + n] in KEY_NAMES and (n > 1 or data[i] < 0x21 or data[i] == 0x7f):
                out += KEY_NAMES[data[i:i + n]]
                i += n
                break
        else:
            out += data[i:i + 1].decode("latin-1")
            i += 1
    return out


def visible(cell):
    """What a cell shows: None for a blank, whatever its colour."""
    text, style = cell
    if text in (" ", "") and not style[3]:
        return None
    return cell


class Stop:
    def __init__(self, n, why, kind, emu, ms):
        g = emu.grid
        self.n = n
        self.why = why                  # "<DOWN>", "end"
        self.kind = kind                # "key" or "end"
        self.ms = ms
        self.screen = "alt" if emu.on_alt else "main"
        self.rows, self.cols = emu.rows, emu.cols
        self.lines = g.lines()
        self.widths = g.widths()
        self.cursor = (g.r, g.c)
        self.cursor_hidden = emu.cursor_hidden
        self.styles = emu.styles()
        self.style = emu.style
        self.modes = emu.stray_modes()
        self.cells = [list(row) for row in g.cells]
        # What happened on the way here, filled in by Replay.
        self.wraps = 0
        self.scrolls = 0
        self.outside = 0
        self.clears = 0
        self.addressed = 0
        self.entered = 0
        self.switched = False
        self.resized = False
        self.reopened = False           # the cursor was shown on the way here
        self.flicker = None

    def name(self):
        return "stop %d (%s, %s %dx%d)" % (self.n, self.why, self.screen, self.rows, self.cols)


class Replay:
    """A tape through the emulator. One Stop for every key the program asked
    for and one for the end, each with what its redraw did on the way."""

    def __init__(self, path, ambiguous=1, journal=False):
        with open(path) as f:
            self.tape = json.load(f)
        self.path = path
        rows, cols = self.tape["size"]
        self.emu = ptydrive.Emulator(rows, cols, ambiguous)
        self.journal = [] if journal else None
        self.stops = []
        self.chunks = 0
        self._mark()
        self._run()

    def _mark(self):
        emu = self.emu
        self.m_wraps = emu.main.wraps + emu.alt.wraps
        self.m_scrolls = emu.main.scrolls + emu.alt.scrolls
        self.m_outside = emu.outside
        self.m_clears = emu.clears
        self.m_addressed = emu.addressed
        self.m_alt = emu.on_alt
        self.m_entered = emu.alt_entered
        self.m_shows = emu.shows
        self.switched = False
        self.resized = False
        self.track = {}                # (r, c) -> [(value, chunk, ms), ...]
        self.found = []                # cells that showed something on the way
        self.scrolled = 0
        if self.journal is not None:
            del self.journal[:]
            emu.grid.journal = self.journal

    def _feed(self, data, ms):
        emu = self.emu
        for part in ALT_SPLIT.split(data):
            if not part:
                continue
            was = emu.grid
            emu.feed(part)
            if emu.grid is not was:
                # The other screen: nothing on the way to it is a flicker.
                self.switched = True
                self.track = {}
                self.found = []
                if self.journal is not None:
                    was.journal = None
                    del self.journal[:]
                    emu.grid.journal = self.journal
                continue
            if self.journal:
                self._take(ms)

    def _take(self, ms):
        """The cell changes of one read into the track of each cell."""
        for entry in self.journal:
            if entry is None:
                # A scroll moved every row: what was tracked is settled.
                self._settle()
                self.scrolled += 1
                continue
            r, c, old, new = entry
            seq = self.track.get((r, c))
            if seq is None:
                seq = self.track[(r, c)] = [(visible(old), -1, ms)]
            v = visible(new)
            if seq[-1][0] != v:
                seq.append((v, self.chunks, ms))
        del self.journal[:]

    def _settle(self):
        for (r, c), seq in self.track.items():
            if len(seq) > 2:
                self.found.append((r, c, seq))
        self.track = {}

    def _stop(self, why, kind, ms):
        emu = self.emu
        st = Stop(len(self.stops) + 1, why, kind, emu, ms)
        st.wraps = emu.main.wraps + emu.alt.wraps - self.m_wraps
        st.scrolls = emu.main.scrolls + emu.alt.scrolls - self.m_scrolls
        st.outside = emu.outside - self.m_outside
        st.clears = emu.clears - self.m_clears
        st.addressed = emu.addressed - self.m_addressed
        st.entered = emu.alt_entered - self.m_entered
        st.switched = self.switched or emu.on_alt != self.m_alt or emu.alt_entered != self.m_entered
        st.resized = self.resized
        st.reopened = emu.shows != self.m_shows
        if self.journal is not None:
            self._settle()
            st.flicker = self.found
        self.stops.append(st)
        self._mark()

    def _run(self):
        last_ms = 0
        for ev in self.tape["events"]:
            ms = ev.get("ms", last_ms)
            last_ms = ms
            if ev["t"] == "out":
                self.chunks += 1
                self._feed(base64.b64decode(ev["b64"]), ms)
            elif ev["t"] == "resize":
                self.emu.resize(ev["rows"], ev["cols"])
                self.resized = True
                self.track = {}
                self.found = []
            elif ev["t"] == "key":
                if ev.get("asked", True):
                    self._stop(key_words(base64.b64decode(ev["b64"])), "key", ms)
        self._stop("end", "end", last_ms)


# ── frames ──────────────────────────────────────────────────────────────────

KEYS_FIRST = "↑/↓ move"
KEYS_LAST = ("q cancel", "q close")


def key_hints(st):
    """The items of the key hints of a screen redrawn in place, or None when
    this stop shows none. The key hints are the last row in use at or below
    the row the cursor waits on, when every character of it is dim and
    nothing else. A typed field has a bold label there and a question is no
    screen redrawn in place, so neither is read as key hints."""
    if st.screen != "main" or not st.cursor_hidden or st.resized:
        return None
    used = [n for n in range(st.rows) if st.widths[n]]
    if not used or used[-1] < st.cursor[0]:
        return None
    row = st.cells[used[-1]]
    shown = [cell for cell in row if visible(cell) is not None and cell[0] != " "]
    if not shown:
        return None
    for _, style in shown:
        fg, bold, dim, underline = style
        if not dim or bold or underline or fg:
            return None
    return [item for item in re.split(r" {2,}", st.lines[used[-1]].strip()) if item]


AMBER = "214"


def row_cells(st, n):
    """The cells of row n that show a character, as (column, text, style),
    columns from 0."""
    return [(c, cell[0], cell[1]) for c, cell in enumerate(st.cells[n])
            if cell[0] not in (" ", "") and visible(cell) is not None]


def field_row(st, n):
    """Whether row n is a typed field: a bold label from column 3 that ends
    in ">", then at most the typed text in the default colour."""
    cells = row_cells(st, n)
    label = [x for x in cells if x[2][1]]
    return bool(label) and cells[:len(label)] == label and label[0][0] == 2 and label[-1][1] == ">"


def grammar_rules(st, top, last):
    """The broken rules of a screen's grammar at one stop, as (rule, words).
    The frame is the rows top to last, from 0. They are statements about
    cells and their colours, so a screen nobody wrote an assertion for is
    held to them."""
    bad = []
    rows = [row_cells(st, n) for n in range(top, last + 1)]
    # A typed field on the last row: what a person typed after its label is
    # their own text and no mark of the screen's.
    field = field_row(st, last)

    def words(i):
        return st.lines[top + i].strip()

    # margin: nothing in the first two columns.
    for i, cells in enumerate(rows):
        if cells and cells[0][0] < 2:
            bad.append(("margin", "row %d has text in column %d, where columns 1 and 2 are blank: %s" % (
                top + i + 1, cells[0][0] + 1, st.lines[top + i])))
    # title: bold from column 3, then nothing or a dim parenthesis.
    cells = rows[0]
    bold = [c for c in cells if c[2][1] and not c[2][2] and not c[2][0]]
    rest = cells[len(bold):]
    if not bold or cells[:len(bold)] != bold or bold[0][0] != 2:
        bad.append(("title", "the first row of the frame does not start with a bold run in column 3: %s" % words(0)))
    elif rest:
        text = "".join(c[1] for c in rest)
        dim = all(c[2][2] and not c[2][1] and not c[2][0] for c in rest)
        if not dim or not text.startswith("(") or text[-1] not in ")…" or rest[0][0] != bold[-1][0] + 2:
            bad.append(("title", "after its bold name the first row of the frame holds something other than one space and one dim run in a parenthesis: %s" % words(0)))
    # mark: one cursor. Every mark in its colour.
    cursors = 0
    for i, cells in enumerate(rows):
        line = st.cells[top + i]
        for c, text, style in cells:
            fg, isbold, isdim = style[0], style[1], style[2]
            where = "row %d column %d" % (top + i + 1, c + 1)
            if text == "▸":
                cursors += 1
                if c != 2 or fg != "cyan":
                    bad.append(("mark", "the ▸ at %s is not cyan in column 3: %s" % (where, words(i))))
            elif text in ("✔", "●") and fg != "green":
                bad.append(("mark", "the %s at %s is not green: %s" % (text, where, words(i))))
            elif text == "✖" and fg != "red":
                bad.append(("mark", "the ✖ at %s is not red: %s" % (where, words(i))))
            elif text == "○" and (not isdim or fg):
                bad.append(("mark", "the ○ at %s is not dim: %s" % (where, words(i))))
            elif text == "·" and 0 < c < len(line) - 1 and line[c - 1][0] == "[" and line[c + 1][0] == "]" and (not isdim or fg):
                bad.append(("mark", "the · in the box at %s is not dim: %s" % (where, words(i))))
    if cursors > 1:
        bad.append(("mark", "the frame holds %d ▸, where one row at most is under the cursor" % cursors))
    # warning: one colour from the mark to the end and on every line of it.
    for i, cells in enumerate(rows):
        line = st.cells[top + i]
        if field and i == len(rows) - 1:
            continue
        for k, (c, text, style) in enumerate(cells):
            if text not in ("!", "✖"):
                continue
            if c + 2 >= len(line) or line[c + 1][0] != " " or line[c + 2][0] in (" ", ""):
                continue
            if c > 0 and line[c - 1][0] not in (" ", ""):
                continue
            want, name = (AMBER, "amber") if text == "!" else ("red", "red")
            off = [x for x in cells[k:] if x[2][0] != want]
            if off:
                bad.append(("warning", "row %d holds \"%s \" and is not %s from there to its end (column %d is not): %s" % (
                    top + i + 1, text, name, off[0][0] + 1, words(i))))
            if k != 0:
                continue
            j = i + 1
            while j < len(rows) and rows[j] and rows[j][0][0] == c + 2:
                off = [x for x in rows[j] if x[2][0] != want]
                if off:
                    bad.append(("warning", "row %d goes on with the \"%s \" of row %d and is not %s on all of it (column %d is not): %s" % (
                        top + j + 1, text, top + i + 1, name, off[0][0] + 1, words(j))))
                j += 1
    # foot: the key hints or a typed field, under a blank or a status line.
    cells = rows[-1]
    hints = all(x[2][2] and not x[2][1] and not x[2][0] for x in cells) and cells[0][0] == 2
    if not hints and not field:
        bad.append(("foot", "the last row of the frame is neither dim from column 3 to its end nor a typed field (a bold label that ends in \" >\"): %s" % words(len(rows) - 1)))
    if len(rows) >= 2 and rows[-2]:
        if rows[-2][0][0] != 2 or (len(rows) >= 3 and rows[-3]):
            bad.append(("foot", "the row above the last row of the frame is neither empty nor a status line in column 3 with an empty row above it: %s" % words(len(rows) - 2)))
    return bad


def frame_rules(rp, max_wraps=0, line_wraps=False, full_screen=False, grammar=False):
    """The broken rules of one tape, as (stop, rule, words)."""
    bad = []
    tape = rp.tape
    before = None                       # the stop before, when it was redrawn in place
    top = None                          # the first row of the frame that stands, from 0
    for st in rp.stops:
        last = st.kind == "end"
        # No full screen, whatever the stop: what the program wrote on its
        # way here is in the tape.
        if not full_screen:
            if st.entered:
                bad.append((st, "screen", "the program entered the alternate screen (ESC[?1049h). A screen is drawn in place under the command line"))
            if st.addressed:
                bad.append((st, "screen", "the program put the cursor at an address %d time%s (ESC[H or ESC[<row>;<col>H). A screen is drawn from the row its cursor waits on" % (
                    st.addressed, "" if st.addressed == 1 else "s")))
            if st.clears:
                bad.append((st, "screen", "the program erased the whole screen %d time%s (ESC[2J). A screen erases its own rows and no other" % (
                    st.clears, "" if st.clears == 1 else "s")))
        ended = last and tape.get("ended") == "exited" and not tape.get("error")
        in_place = st.screen == "main" and st.cursor_hidden
        # Lines typed at on the shell's own screen: the typed choices and the
        # typed list. A caller may let those wrap.
        plain = st.screen == "main" and not st.cursor_hidden
        # After a resize the screen is the old frame as the terminal cut it.
        # The editor draws again when the next key comes.
        stale = st.resized
        if not last and not stale:
            if not (plain and line_wraps):
                for n, w in enumerate(st.widths, 1):
                    if w >= st.cols:
                        bad.append((st, "edge", "row %d reaches column %d of %d: %s" % (n, w, st.cols, st.lines[n - 1])))
                if st.wraps > max_wraps:
                    bad.append((st, "wrap", "%d line%s ran past the last column" % (st.wraps, "" if st.wraps == 1 else "s")))
        if not last:
            if st.scrolls and st.screen == "alt" and not st.switched:
                bad.append((st, "scroll", "the full screen scrolled %d row%s" % (st.scrolls, "" if st.scrolls == 1 else "s")))
            if in_place and not st.resized:
                r, c = st.cursor
                used = [n for n in range(st.rows) if st.widths[n]]
                height = used[-1] - r + 1 if used and used[-1] >= r else 0
                if c != 0:
                    bad.append((st, "origin", "the hidden cursor of a screen redrawn in place waits at row %d column %d, not in column 1: %s" % (
                        r + 1, c + 1, st.lines[r])))
                elif not st.widths[r]:
                    bad.append((st, "origin", "the hidden cursor of a screen redrawn in place waits on row %d, which is empty, not on the first line of its frame" % (r + 1)))
                if height > st.rows - 1:
                    bad.append((st, "origin", "a screen redrawn in place is %d rows tall in a window of %d, where %d is the most that leaves a row of what was above" % (
                        height, st.rows, st.rows - 1)))
                # A frame may grow. Drawn from the row its cursor waited on,
                # it scrolls by the rows it lacks below and by no other
                # number. Its first line is then that many rows higher.
                if before is not None and before.rows == st.rows and not st.reopened:
                    need = max(0, before.cursor[0] + height - st.rows)
                    if st.scrolls != need:
                        bad.append((st, "scroll", "a screen redrawn in place scrolled %d row%s where its height asks for %d" % (
                            st.scrolls, "" if st.scrolls == 1 else "s", need)))
                    k = r - (before.cursor[0] - st.scrolls)
                    if k:
                        bad.append((st, "moved", "a screen redrawn in place moved %d row%s %s" % (
                            abs(k), "" if abs(k) == 1 else "s", "down" if k > 0 else "up")))
                # One word for a key on every screen: the hints start with
                # the keys that move and end with the key that leaves.
                hints = key_hints(st)
                if hints is not None:
                    if hints[0] != KEYS_FIRST:
                        bad.append((st, "keys", "the key hints start with \"%s\", not with \"%s\": %s" % (
                            hints[0], KEYS_FIRST, "  ".join(hints))))
                    if hints[-1] not in KEYS_LAST:
                        bad.append((st, "keys", "the key hints end with \"%s\", not with \"%s\": %s" % (
                            hints[-1], "\" or \"".join(KEYS_LAST), "  ".join(hints))))
                # The grammar of a screen made of the kit's builders.
                if grammar and height:
                    for rule, said in grammar_rules(st, r, used[-1]):
                        bad.append((st, rule, said))
            # A typed field: the frame stands with the cursor shown on its
            # last line, after the field's label. Its first line is the row
            # the hidden cursor waited on at the stop before, less the rows
            # the terminal scrolled since. The frame above the field is held
            # to the same grammar: the pane above an open field is where a
            # refusal stands.
            fielded = False
            if grammar and plain and not st.resized and top is not None:
                first = top - st.scrolls
                if 0 <= first < st.cursor[0] and field_row(st, st.cursor[0]):
                    fielded = True
                    top = first
                    for rule, said in grammar_rules(st, first, st.cursor[0]):
                        bad.append((st, rule, said))
            if st.outside:
                bad.append((st, "outside", "%d cursor address%s beyond the window" % (st.outside, "" if st.outside == 1 else "es")))
            if not st.cursor_hidden and not stale:
                r, c = st.cursor
                if c < st.widths[r]:
                    bad.append((st, "cursor", "the cursor shows at row %d column %d with text to its right: %s" % (r + 1, c + 1, st.lines[r])))
                below = [n for n in range(r + 1, st.rows) if st.widths[n]]
                if below:
                    bad.append((st, "cursor", "the cursor shows at row %d with text below it on row %d: %s" % (r + 1, below[0] + 1, st.lines[below[0]])))
            if st.screen == "alt" and not any(st.widths):
                bad.append((st, "empty", "the program waits for a key on an empty full screen"))
            before = st if in_place else None
            if in_place and not st.resized:
                top = st.cursor[0]
            elif not fielded:
                top = None
        for n, line in enumerate(st.lines, 1):
            if "�" in line:
                bad.append((st, "broken", "row %d holds a character cut in half: %s" % (n, line)))
        if last and tape.get("ended") and not tape.get("error"):
            if tape["ended"] != "exited" and "hangup" not in tape["ended"]:
                bad.append((st, "ended", "the program was %s" % tape["ended"]))
        if ended:
            if tape.get("sane") is False:
                bad.append((st, "restored", tape.get("verdict", "terminal not sane")))
            if st.style != ptydrive.PLAIN:
                bad.append((st, "colour", "left on for the shell: %s" % ptydrive.style_tags(st.style)))
            r, c = st.cursor
            # A program ended by a signal it did not catch stops where it
            # was. The shell starts its prompt on a new line after that.
            if c != 0 and not tape.get("signal"):
                bad.append((st, "column", "the cursor ends at column %d, so the shell's prompt starts mid line: %s" % (c + 1, st.lines[r])))
            below = [n for n in range(r + 1, st.rows) if st.widths[n]]
            if below:
                bad.append((st, "below", "text is left below the cursor on row %d: %s" % (below[0] + 1, st.lines[below[0]])))
    return bad


RULES = ("screen", "edge", "wrap", "scroll", "outside", "cursor", "empty", "origin", "moved", "broken",
         "keys", "margin", "title", "mark", "warning", "foot", "ended", "restored", "colour", "column", "below")


def cmd_frames(argv):
    max_wraps = 0
    line_wraps = False
    full_screen = False
    grammar = False
    known = []
    while argv[:1] in (["--max-wraps"], ["--line-wraps"], ["--full-screen"], ["--grammar"], ["--known"]):
        if argv[0] == "--line-wraps":
            line_wraps = True
            argv = argv[1:]
        elif argv[0] == "--full-screen":
            full_screen = True
            argv = argv[1:]
        elif argv[0] == "--grammar":
            grammar = True
            argv = argv[1:]
        elif argv[0] == "--known":
            known = [k for k in argv[1].split(",") if k]
            for k in known:
                if k not in RULES:
                    sys.stderr.write("ptycheck: --known takes rules of frames (%s), not %s\n" % (", ".join(RULES), k))
                    return 2
            argv = argv[2:]
        else:
            max_wraps = int(argv[1])
            argv = argv[2:]
    total = bad_total = known_total = 0
    for path in argv:
        rp = Replay(path)
        bad = frame_rules(rp, max_wraps, line_wraps, full_screen, grammar)
        total += len(rp.stops)
        for st, rule, words in bad:
            if rule in known:
                known_total += 1
                print("%s: %s: known: %s: %s" % (os.path.basename(path), st.name(), rule, words))
            else:
                bad_total += 1
                print("%s: %s: %s: %s" % (os.path.basename(path), st.name(), rule, words))
        # A rule named as known that this walk keeps: the fault is gone and
        # the name must go with it.
        broke = set(rule for _, rule, _ in bad)
        for k in known:
            if k not in broke:
                bad_total += 1
                print("%s: known: %s is named as known and no stop of this walk breaks it. Take the name out." % (
                    os.path.basename(path), k))
    print("frames: %d stops in %d walk%s, %d broken rule%s%s" % (
        total, len(argv), "" if len(argv) == 1 else "s", bad_total, "" if bad_total == 1 else "s",
        ", %d known" % known_total if known else ""))
    return 1 if bad_total else 0


# ── flicker ─────────────────────────────────────────────────────────────────

def flicker_of(st):
    """What one redraw showed on its way, as a dict of counts."""
    out = {"clears": 0, "scrolls": 0, "blanked": 0, "flashed": 0, "rewritten": 0, "across": 0, "ms": 0}
    if st.switched:
        return out                      # to or from the full screen: all of it changed
    out["clears"] = st.clears
    if st.screen == "alt" or st.cursor_hidden:
        out["scrolls"] = st.scrolls
    for r, c, seq in st.flicker or []:
        first, final = seq[0][0], seq[-1][0]
        middle = [v for v, _, _ in seq[1:-1]]
        if first == final:
            out["flashed"] += 1
        elif None in middle:
            out["blanked"] += 1
        else:
            out["rewritten"] += 1
        # Seen by a terminal only when the wrong value and its repair came in
        # two reads. The longest such gap is how long it stood.
        # Several keys sent in one write are several redraws with no stop
        # between them, so a value that stood between two blanks may have
        # been a screen the program meant. Only a blank between two drawn
        # values, or a value between two equal drawn ones, is surely wrong.
        split = False
        for i in range(1, len(seq) - 1):
            before, here, after = seq[i - 1][0], seq[i][0], seq[i + 1][0]
            if before is None or after is None:
                continue
            if here is not None and before != after:
                continue
            if seq[i][1] != seq[i + 1][1]:
                split = True
                out["ms"] = max(out["ms"], seq[i + 1][2] - seq[i][2])
        if split:
            out["across"] += 1
    return out


def flicker_words(f):
    parts = []
    if f["clears"]:
        parts.append("whole screen erased" if f["clears"] == 1 else "whole screen erased %d times" % f["clears"])
    if f["scrolls"]:
        parts.append("scrolled %d row%s" % (f["scrolls"], "" if f["scrolls"] == 1 else "s"))
    for key, one, many in (("blanked", "went blank and was drawn again", "went blank and were drawn again"),
                           ("flashed", "changed and came back", "changed and came back"),
                           ("rewritten", "was drawn twice", "were drawn twice")):
        if f[key]:
            parts.append("%d cell%s %s" % (f[key], "" if f[key] == 1 else "s", one if f[key] == 1 else many))
    if f["across"]:
        parts.append("%d of them across two reads, the longest %d ms" % (f["across"], f["ms"]))
    return ", ".join(parts)


def cmd_flicker(argv):
    detail = False
    expect = {}
    while argv[:1] in (["--detail"], ["--expect"]):
        if argv[0] == "--detail":
            detail = True
            argv = argv[1:]
        else:
            for pair in argv[1].split(","):
                k, _, v = pair.partition("=")
                if k not in ("erases", "scrolls", "cells") or not v.isdigit():
                    sys.stderr.write("ptycheck: --expect takes erases=N, scrolls=N and cells=N\n")
                    return 2
                expect[k] = int(v)
            argv = argv[2:]
    redraws = dirty = clears = scrolls = cells = across = 0
    longest = 0
    for path in argv:
        rp = Replay(path, journal=True)
        prev = "start"
        for st in rp.stops:
            f = flicker_of(st)
            if st.n == 1 and st.screen == "main":
                f["scrolls"] = 0        # a screen drawn on the shell's own screen scrolls as it opens
            n = f["blanked"] + f["flashed"] + f["rewritten"]
            redraws += 1
            if f["clears"] or f["scrolls"] or n:
                dirty += 1
                clears += f["clears"]
                scrolls += f["scrolls"]
                cells += n
                across += f["across"]
                longest = max(longest, f["ms"])
                print("%s: after %s, to %s: %s" % (os.path.basename(path), prev, st.name(), flicker_words(f)))
                if detail:
                    rows = {}
                    for r, c, seq in st.flicker or []:
                        rows.setdefault(r, []).append(c)
                    for r in sorted(rows):
                        print("    row %d columns %d to %d: %s" % (r + 1, min(rows[r]) + 1, max(rows[r]) + 1, st.lines[r]))
            prev = st.why
    print("flicker: %d of %d redraws showed something on the way: %d whole-screen erase%s, %d scrolled row%s, "
          "%d cell%s drawn more than once, %d of them across two reads, the longest %d ms" % (
              dirty, redraws, clears, "" if clears == 1 else "s", scrolls, "" if scrolls == 1 else "s",
              cells, "" if cells == 1 else "s", across, longest))
    found = {"erases": clears, "scrolls": scrolls, "cells": cells}
    off = ["%s: expected %d, found %d" % (k, expect[k], found[k]) for k in sorted(expect) if expect[k] != found[k]]
    for line in off:
        print("flicker: " + line)
    return 1 if off else 0


# ── glyphs ──────────────────────────────────────────────────────────────────

EAW_WORDS = {"A": "ambiguous", "W": "wide", "F": "wide", "H": "narrow", "Na": "narrow", "N": "neutral"}


def glyph_table(paths):
    seen = {}
    for path in paths:
        rp = Replay(path)
        for st in rp.stops:
            for line in st.lines:
                for ch in line:
                    if ord(ch) > 0x7e:
                        seen.setdefault(ch, set()).add((path, st.n))
    return seen


def glyph_bad(ch):
    cat = unicodedata.category(ch)
    if ch == "�":
        return "a character cut in half"
    if unicodedata.east_asian_width(ch) in ("W", "F"):
        return "two columns wide"
    if unicodedata.combining(ch) or cat in ("Mn", "Me", "Cf"):
        return "takes no column"
    if cat in ("Co", "Cn", "Cs", "Cc"):
        return "not a character a font is sure to have"
    if ord(ch) > 0xffff:
        return "outside the basic plane, where fonts differ most"
    return ""


def cmd_glyphs(argv):
    seen = glyph_table(argv)
    rc = 0
    for ch in sorted(seen):
        eaw = unicodedata.east_asian_width(ch)
        bad = glyph_bad(ch)
        if bad:
            rc = 1
        print("U+%04X  %s  %-9s  %s%s" % (ord(ch), ch, EAW_WORDS.get(eaw, eaw),
                                          unicodedata.name(ch, "NO NAME").lower(), "  REFUSED: " + bad if bad else ""))
    amb = [ch for ch in seen if unicodedata.east_asian_width(ch) == "A"]
    print("glyphs: %d outside ASCII, %d of ambiguous width, %d refused" % (
        len(seen), len(amb), len([ch for ch in seen if glyph_bad(ch)])))
    return rc


# ── keys ────────────────────────────────────────────────────────────────────

def cmd_keys(argv):
    seen = set()
    for path in argv:
        rp = Replay(path)
        for st in rp.stops:
            if st.kind == "end":
                continue
            for item in key_hints(st) or []:
                seen.add(item)
    for item in sorted(seen):
        print(item)
    print("keys: %d item%s in the key hints of %d walk%s" % (
        len(seen), "" if len(seen) == 1 else "s", len(argv), "" if len(argv) == 1 else "s"))
    return 0


# ── wide ────────────────────────────────────────────────────────────────────

def cmd_wide(argv):
    stops = broken = 0
    worst = {}
    for path in argv:
        rp = Replay(path, ambiguous=2)
        for st in rp.stops:
            if st.kind == "end":
                continue
            stops += 1
            why = []
            if st.wraps:
                why.append("%d line%s wrapped" % (st.wraps, "" if st.wraps == 1 else "s"))
            if st.scrolls and st.screen == "alt" and not st.switched:
                why.append("scrolled %d" % st.scrolls)
            if why:
                broken += 1
                key = "%dx%d" % (st.rows, st.cols)
                worst[key] = worst.get(key, 0) + 1
                print("%s: %s: %s" % (os.path.basename(path), st.name(), ", ".join(why)))
    sizes = ", ".join("%s at %s" % (worst[k], k) for k in sorted(worst))
    print("wide: %d of %d screens break when ambiguous characters take two columns%s" % (
        broken, stops, " (" + sizes + ")" if sizes else ""))
    return 0


# ── tmux ────────────────────────────────────────────────────────────────────

SGR_RE = re.compile(r"\x1b\[([0-9;]*)m")


def tmux_cells(text, rows, cols):
    """tmux capture-pane -e output as rows of (char, style). tmux writes a
    colour only where it changes and carries it over the end of a line, so
    the second row of a wrapped coloured line starts with no sequence."""
    out = []
    fg, bold, dim, underline = ptydrive.PLAIN
    for line in text.split("\n")[:rows]:
        cells = []
        pos = 0
        for m in SGR_RE.finditer(line):
            for ch in line[pos:m.start()]:
                cells.append((ch, (fg, bold, dim, underline)))
            pos = m.end()
            nums = [int(p) if p else 0 for p in m.group(1).split(";")] if m.group(1) else [0]
            i = 0
            while i < len(nums):
                n = nums[i]
                if n == 0:
                    fg, bold, dim, underline = ptydrive.PLAIN
                elif n == 1:
                    bold = True
                elif n == 2:
                    dim = True
                elif n == 22:
                    bold = dim = False
                elif n == 4:
                    underline = True
                elif n == 24:
                    underline = False
                elif n in ptydrive.FG:
                    fg = ptydrive.FG[n]
                elif n == 39:
                    fg = ""
                elif n == 38 and i + 2 < len(nums) and nums[i + 1] == 5:
                    fg = str(nums[i + 2])
                    i += 2
                i += 1
        for ch in line[pos:]:
            cells.append((ch, (fg, bold, dim, underline)))
        out.append(cells)
    while len(out) < rows:
        out.append([])
    return out


class Tmux:
    """One tmux server of its own, one pane that shows what is written into a
    pipe. Nothing of the caller's tmux is touched: the socket is in a scratch
    directory and the server reads no config file."""

    def __init__(self, rows, cols):
        self.dir = tempfile.mkdtemp(prefix="ptycheck-tmux.")
        self.sock = os.path.join(self.dir, "s")
        self.fifo = os.path.join(self.dir, "in")
        os.mkfifo(self.fifo)
        conf = os.path.join(self.dir, "conf")
        with open(conf, "w") as f:
            # No window-size line: tmux 3.3a ends its server on a detached
            # new-session with a size when the config sets it to manual.
            # resize-window sets it for the window by itself.
            f.write("set -g status off\nset -sg escape-time 0\n"
                    "set -g default-terminal xterm-256color\nset -g remain-on-exit on\n")
        env = dict(os.environ)
        env.pop("TMUX", None)
        env["LC_ALL"] = env.get("LC_ALL") or "C.UTF-8"
        self.env = env
        self.w = -1
        self.n = 0
        try:
            self._t("-f", conf, "new-session", "-d", "-s", "w", "-x", str(cols), "-y", str(rows),
                    "stty raw -echo; exec cat '%s'" % self.fifo)
            self.w = self._open_pipe()
        except Exception:
            self.close()
            raise

    def _open_pipe(self):
        """The writing end of the pipe, once the pane reads it. A plain open
        would wait for ever on a pane that never started."""
        end = time.monotonic() + 10
        while True:
            try:
                fd = os.open(self.fifo, os.O_WRONLY | os.O_NONBLOCK)
            except OSError:
                if time.monotonic() >= end:
                    raise RuntimeError("the tmux pane did not open its pipe within 10 seconds")
                time.sleep(0.01)
                continue
            os.set_blocking(fd, True)
            return fd

    def _t(self, *args):
        return subprocess.run(["tmux", "-u", "-S", self.sock] + list(args), env=self.env, check=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout.decode("utf-8", "replace")

    def feed(self, data):
        while data:
            n = os.write(self.w, data)
            data = data[n:]

    def settle(self):
        """Waits until tmux has taken every byte fed so far: a pane title set
        after them comes back from tmux."""
        self.n += 1
        mark = "ptycheck-%d" % self.n
        self.feed(("\x1b]2;%s\x07" % mark).encode())
        end = time.monotonic() + 10
        while time.monotonic() < end:
            if self._t("display-message", "-p", "-t", "w", "#{pane_title}").strip() == mark:
                return
            time.sleep(0.01)
        raise RuntimeError("tmux did not take the bytes within 10 seconds")

    def resize(self, rows, cols):
        self.settle()
        self._t("resize-window", "-t", "w", "-x", str(cols), "-y", str(rows))

    def look(self, rows, cols):
        self.settle()
        facts = self._t("display-message", "-p", "-t", "w",
                        "#{cursor_x} #{cursor_y} #{cursor_flag} #{alternate_on} #{pane_width} #{pane_height}").split()
        text = self._t("capture-pane", "-p", "-e", "-t", "w")
        return {
            "cursor": (int(facts[1]), int(facts[0])),
            "cursor_hidden": facts[2] == "0",
            "screen": "alt" if facts[3] == "1" else "main",
            "size": (int(facts[5]), int(facts[4])),
            "cells": tmux_cells(text, rows, cols),
        }

    def close(self):
        try:
            os.close(self.w)
        except OSError:
            pass
        subprocess.run(["tmux", "-S", self.sock, "kill-server"], env=self.env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.rmtree(self.dir, ignore_errors=True)


def tmux_compare(path):
    """Stops compared and the differences, as lines of words."""
    rp = Replay(path)
    tape = rp.tape
    rows, cols = tape["size"]
    emu = ptydrive.Emulator(rows, cols)
    tm = Tmux(rows, cols)
    diffs = []
    compared = skipped = 0
    resized_main = False
    stop_n = 0
    try:
        events = list(tape["events"]) + [{"t": "end"}]
        for ev in events:
            if ev["t"] == "out":
                data = base64.b64decode(ev["b64"])
                emu.feed(data)
                tm.feed(data)
                continue
            if ev["t"] == "resize":
                emu.resize(ev["rows"], ev["cols"])
                tm.resize(ev["rows"], ev["cols"])
                resized_main = True
                continue
            if ev["t"] == "key" and not ev.get("asked", True):
                continue
            if ev["t"] not in ("key", "end"):
                continue
            stop_n += 1
            st = rp.stops[stop_n - 1]
            # Terminals differ on what a resize does to the shell's own screen
            # (tmux reflows it, xterm cuts it). What was drawn before the
            # resize there is not Cleat's to answer for.
            if resized_main and not emu.on_alt:
                skipped += 1
                continue
            seen = tm.look(emu.rows, emu.cols)
            compared += 1
            g = emu.grid
            if seen["size"] != (emu.rows, emu.cols):
                diffs.append("%s: size: ptydrive %dx%d, tmux %dx%d" % ((st.name(), emu.rows, emu.cols) + seen["size"]))
                continue
            if seen["screen"] != st.screen:
                diffs.append("%s: screen: ptydrive %s, tmux %s" % (st.name(), st.screen, seen["screen"]))
            if seen["cursor_hidden"] != st.cursor_hidden:
                diffs.append("%s: cursor: ptydrive %s, tmux %s" % (
                    st.name(), "hidden" if st.cursor_hidden else "shown", "hidden" if seen["cursor_hidden"] else "shown"))
            if not st.cursor_hidden and seen["cursor"] != (g.r, g.c):
                diffs.append("%s: cursor at: ptydrive row %d col %d, tmux row %d col %d" % (
                    st.name(), g.r + 1, g.c + 1, seen["cursor"][0] + 1, seen["cursor"][1] + 1))
            for r in range(emu.rows):
                mine = [(t, s) for t, s in g.cells[r] if t != ""]
                theirs = seen["cells"][r]
                a = "".join(t for t, _ in mine).rstrip()
                b = "".join(t for t, _ in theirs).rstrip()
                if a != b:
                    diffs.append("%s: row %d: ptydrive %r, tmux %r" % (st.name(), r + 1, a, b))
                    continue
                for c in range(len(a)):
                    if a[c] == " ":
                        continue
                    if mine[c][1] != theirs[c][1]:
                        diffs.append("%s: row %d column %d (%s): ptydrive [%s], tmux [%s]" % (
                            st.name(), r + 1, c + 1, a[c], ptydrive.style_tags(mine[c][1]),
                            ptydrive.style_tags(theirs[c][1])))
                        break
    finally:
        tm.close()
    return compared, skipped, diffs


def cmd_tmux(argv):
    if not shutil.which("tmux"):
        sys.stderr.write("ptycheck: tmux is not on this host\n")
        return 2
    total = skipped_total = bad = 0
    for path in argv:
        compared, skipped, diffs = tmux_compare(path)
        total += compared
        skipped_total += skipped
        bad += len(diffs)
        for d in diffs:
            print("%s: %s" % (os.path.basename(path), d))
    print("tmux: %d stops compared in %d walk%s, %d not compared, %d difference%s" % (
        total, len(argv), "" if len(argv) == 1 else "s", skipped_total, bad, "" if bad == 1 else "s"))
    return 1 if bad else 0


# ── opens ───────────────────────────────────────────────────────────────────

def cmd_opens(argv):
    typed = argv[:1] == ["--typed"]
    if typed:
        argv = argv[1:]
    if len(argv) < 2:
        sys.stderr.write("ptycheck: opens [--typed] <title> <tape>...\n")
        return 2
    title = "  " + argv[0]
    bad = 0
    for path in argv[1:]:
        st = Replay(path).stops[0]
        r = st.cursor[0]
        name = os.path.basename(path)
        if typed:
            if st.cursor_hidden:
                bad += 1
                print("%s: opens on a drawn screen (the cursor is hidden), not on a typed form: %s" % (name, st.lines[r].strip()))
            elif not any(line.startswith(title) for line in st.lines[:r + 1]):
                bad += 1
                print("%s: opens on a typed form with no row that starts with \"%s\"" % (name, argv[0]))
        elif not st.cursor_hidden:
            bad += 1
            print("%s: opens with the cursor shown, so on no drawn screen: %s" % (name, st.lines[r].strip()))
        elif not st.lines[r].startswith(title):
            bad += 1
            print("%s: opens on another screen than \"%s\". The cursor waits on: %s" % (name, argv[0], st.lines[r].strip()))
    print("opens: %d walk%s, %d that opened on another screen than \"%s\"%s" % (
        len(argv) - 1, "" if len(argv) == 2 else "s", bad, argv[0], " (typed form)" if typed else ""))
    return 1 if bad else 0


def cmd_stops(argv):
    rp = Replay(argv[0], journal=True)
    for st in rp.stops:
        cur = "cursor hidden" if st.cursor_hidden else "cursor at row %d col %d" % (st.cursor[0] + 1, st.cursor[1] + 1)
        print("%s, %s, at %d ms, %d wraps, %d scrolls%s%s" % (
            st.name(), cur, st.ms, st.wraps, st.scrolls, ", screen switched" if st.switched else "",
            ", cursor shown on the way" if st.reopened else ""))
    return 0


def main(argv):
    cmds = {"frames": cmd_frames, "flicker": cmd_flicker, "glyphs": cmd_glyphs, "keys": cmd_keys,
            "wide": cmd_wide, "tmux": cmd_tmux, "opens": cmd_opens, "stops": cmd_stops}
    if len(argv) < 3 or argv[1] not in cmds:
        sys.stdout.write(__doc__)
        return 0 if len(argv) > 1 and argv[1] in ("-h", "--help", "help") else 2
    try:
        return cmds[argv[1]](argv[2:])
    except ptydrive.Unmodelled as e:
        sys.stderr.write("ptycheck: the tape holds %s\n" % e)
        return 3
    except (RuntimeError, subprocess.CalledProcessError) as e:
        said = getattr(e, "stderr", None) or b""
        sys.stderr.write("ptycheck: tmux failed: %s\n%s" % (e, said.decode("utf-8", "replace")))
        return 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
