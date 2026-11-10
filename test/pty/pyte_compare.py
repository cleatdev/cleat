#!/usr/bin/env python3
"""pyte_compare.py: check ptydrive's emulator against pyte on recorded walks.

Not part of the suite and never run by it. pyte is not shipped with Cleat.
Install it somewhere of your own and point at it:

    pip install --target /some/dir pyte
    ptydrive.py run --tape walk.json ... -- <command> -- <steps>
    pyte_compare.py --pyte /some/dir walk.json [more.json ...]

A tape holds every byte the program wrote, every resize and the place of
every snap. The same bytes go through both emulators, so there is no timing
in the comparison. At each snap the rows, the cursor, the screen in use and
the styled runs are compared. Exit status 0 when every frame is the same.

Known and deliberate differences (reported, each with its reason):
  - pyte drops rows off the top when the window gets shorter. ptydrive cuts
    below the cursor first, as xterm does. Seen only when a walk shrinks the
    window while rows of the screen in use are filled.
  - A character written over the right half of a wide one: pyte keeps the
    wide character and shows both. ptydrive blanks the half that is left, as
    xterm does. Cleat's screens print no wide character, so only a tape made
    by hand shows it.
"""
import base64
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ptydrive  # noqa: E402

ALT_RE = re.compile(rb"\x1b\[\?(1049|1047|47)([hl])")
SGR_RE = re.compile(rb"\x1b\[([0-9;]*)m")
CUT_RE = re.compile(rb"\x1b(\[[0-9;?]*)?$")


def _dim_to_blink(m):
    """pyte 0.8 drops dim (SGR 2). It keeps blink, so dim rides on blink."""
    ps = m.group(1).split(b";") if m.group(1) else [b"0"]
    out, i = [], 0
    while i < len(ps):
        p = ps[i]
        if p in (b"38", b"48") and i + 1 < len(ps):
            n = 3 if ps[i + 1] == b"5" else 5 if ps[i + 1] == b"2" else 1
            out.extend(ps[i:i + n])
            i += n
            continue
        out.append(b"5" if p == b"2" else p)
        i += 1
    return b"\x1b[" + b";".join(out) + b"m"


class PyteTerm:
    """Two pyte screens and the switch between them, as the prototype had."""

    def __init__(self, pyte, rows, cols):
        self.rows, self.cols = rows, cols
        self.main = pyte.Screen(cols, rows)
        self.alt = pyte.Screen(cols, rows)
        self.smain = pyte.ByteStream(self.main)
        self.salt = pyte.ByteStream(self.alt)
        self.on_alt = False
        self.pending = b""

    def _feed(self, data):
        if data:
            data = SGR_RE.sub(_dim_to_blink, data)
            (self.salt if self.on_alt else self.smain).feed(data)

    def feed(self, data):
        data = self.pending + data
        self.pending = b""
        m = CUT_RE.search(data)
        if m and len(data) - m.start() < 32:
            self.pending = data[m.start():]
            data = data[:m.start()]
        pos = 0
        for m in ALT_RE.finditer(data):
            self._feed(data[pos:m.start()])
            pos = m.end()
            if m.group(2) == b"h":
                if not self.on_alt:
                    self.alt.reset()
                    self.on_alt = True
            else:
                self.on_alt = False
        self._feed(data[pos:])

    def resize(self, rows, cols):
        self.rows, self.cols = rows, cols
        self.main.resize(rows, cols)
        self.alt.resize(rows, cols)

    def frame(self):
        s = self.alt if self.on_alt else self.main
        return {
            "screen": "alt" if self.on_alt else "main",
            "lines": [line.rstrip() for line in s.display],
            "cursor": [s.cursor.y, min(s.cursor.x, self.cols - 1)],
            "cursor_hidden": bool(s.cursor.hidden),
            "styles": self.styles(s),
        }

    @staticmethod
    def styles(s):
        out = []
        for y in range(s.lines):
            row = s.buffer[y]
            run = None
            for x in range(s.columns):
                ch = row[x]
                tags = []
                if ch.fg != "default":
                    tags.append("fg=" + ch.fg)
                if ch.bold:
                    tags.append("bold")
                if ch.blink:
                    tags.append("dim")
                if ch.underscore:
                    tags.append("underline")
                key = " ".join(tags)
                blank = not ch.data.strip() and "underline" not in key
                if blank:
                    if run and run[3] == key and key:
                        run[4] += ch.data or " "
                    else:
                        if run and run[3]:
                            out.append(run)
                        run = None
                    continue
                if run and run[3] == key and key:
                    run[4] += ch.data
                else:
                    if run and run[3]:
                        out.append(run)
                    run = [y, x, x, key, ch.data]
            if run and run[3]:
                out.append(run)
        for r in out:
            r[4] = r[4].rstrip()
            r[2] = r[1] + len(r[4]) - 1
        return out


def pyte_colour(tags):
    """ptydrive's colour words as pyte spells them."""
    def one(m):
        name = m.group(1)
        if name == "yellow":
            return "fg=brown"
        if name.isdigit():
            n = int(name)
            if 16 <= n <= 231:
                n -= 16
                lv = [0, 95, 135, 175, 215, 255]
                return "fg=%02x%02x%02x" % (lv[n // 36], lv[n // 6 % 6], lv[n % 6])
        return m.group(0)
    return re.sub(r"fg=(\w+)", one, tags)


def compare(pyte, path):
    with open(path) as f:
        tape = json.load(f)
    rows, cols = tape["size"]
    mine = ptydrive.Emulator(rows, cols)
    theirs = PyteTerm(pyte, rows, cols)
    frames = diffs = 0
    for ev in tape["events"]:
        if ev["t"] == "out":
            data = base64.b64decode(ev["b64"])
            mine.feed(data)
            theirs.feed(data)
        elif ev["t"] == "resize":
            mine.resize(ev["rows"], ev["cols"])
            theirs.resize(ev["rows"], ev["cols"])
        elif ev["t"] == "snap":
            frames += 1
            a = mine.frame(ev["name"], 0)
            b = theirs.frame()
            a["styles"] = [[y, x0, x1, pyte_colour(tags), text] for y, x0, x1, tags, text in a["styles"]]
            for field in ("screen", "lines", "cursor", "cursor_hidden", "styles"):
                if a[field] == b[field]:
                    continue
                diffs += 1
                print("%s: frame %s: %s differs" % (os.path.basename(path), ev["name"], field))
                if field in ("lines", "styles"):
                    n = max(len(a[field]), len(b[field]))
                    for i in range(n):
                        x = a[field][i] if i < len(a[field]) else None
                        y = b[field][i] if i < len(b[field]) else None
                        if x != y:
                            print("   %3d ptydrive %r" % (i + 1, x))
                            print("       pyte     %r" % (y,))
                else:
                    print("    ptydrive %r, pyte %r" % (a[field], b[field]))
    return frames, diffs


def main(argv):
    a = argv[1:]
    where = os.environ.get("PYTE_PATH", "")
    if a[:1] == ["--pyte"] and len(a) > 1:
        where = a[1]
        a = a[2:]
    if not a or a[0] in ("-h", "--help"):
        sys.stdout.write(__doc__)
        return 2
    if where:
        sys.path.append(where)
    try:
        import pyte
    except ImportError:
        sys.stderr.write("pyte_compare: pyte not found. pip install --target <dir> pyte, then --pyte <dir>\n")
        return 2
    total = bad = 0
    for path in a:
        frames, diffs = compare(pyte, path)
        total += frames
        bad += diffs
        print("%s: %d frames, %d differences" % (os.path.basename(path), frames, diffs))
    print("total: %d tapes, %d frames, %d differences" % (len(a), total, bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
