#!/usr/bin/env python3
"""exitreplay.py: the end of a session replayed on a terminal like xterm.

  exitreplay.py <rows> <cols> [--reclaim <file>] <file>...

Feeds the files in order to the emulator of ptydrive.py and prints the main
screen, one row a line, as <row>|<text>. The emulator gains only what Claude
Code writes when it ends: ESC 7 and ESC 8, an OSC, ESC ( B, SI and SO, CSI
sequences with > < or =, private modes it does not know (kept, never shown),
CSI r without margins and SGR 22. One more thing is the model of the
terminal: CSI ? 1049 l restores the saved cursor even when the main screen
is already in use, as xterm does.

--reclaim puts the bytes in <file>, as cleat writes them, in place of the
reclaim the last file recorded (ESC[A ESC[2K CR CR LF ESC[2K). A terminal
turns each LF that cleat writes into CR LF, so the bytes are taken that way.

Exit status: 0 the screen is printed, 2 usage, 3 bytes the emulator does
not model or a reclaim that is not in the last file once.
"""
import re
import sys

import ptydrive as P

TOKEN = re.compile(
    rb"\x1b\[[0-9;?<>=]*[ -/]*[@-~]"
    rb"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    rb"|\x1b\([0-9A-Za-z]|\x1b[78]|[\x0e\x0f]")
CSI = re.compile(rb"\x1b\[([0-9;?<>=]*)([ -/]*)([@-~])")
RECLAIM = b"\x1b[A\x1b[2K\r\r\n\x1b[2K"


class XtermEnd(P.Emulator):
    def __init__(self, rows, cols):
        P.Emulator.__init__(self, rows, cols)
        self.slot = {}

    def _save(self):
        g = self.grid
        self.slot[self.on_alt] = (g.r, g.c, g.wrap)

    def _restore(self):
        g = self.grid
        g.r, g.c, g.wrap = self.slot.get(self.on_alt, (0, 0, False))

    def feed(self, data):
        at = 0
        for m in TOKEN.finditer(data):
            if m.start() > at:
                P.Emulator.feed(self, data[at:m.start()])
            at = m.end()
            self._token(m.group(0))
        if at < len(data):
            P.Emulator.feed(self, data[at:])

    def _token(self, tok):
        if tok == b"\x1b7":
            self._save()
            return
        if tok == b"\x1b8":
            self._restore()
            return
        if not tok.startswith(b"\x1b["):
            return                       # OSC, a character set, SI, SO
        params, inter, final = CSI.match(tok).groups()
        if inter or params[:1] in (b">", b"<", b"="):
            return                       # keyboard modes and queries
        if params.startswith(b"?") and final in (b"h", b"l"):
            on = final == b"h"
            for p in params[1:].split(b";"):
                n = int(p)
                if n == 1049:
                    self._alternate(on)
                elif n in P.MODES:
                    P.Emulator.feed(self, b"\x1b[?%d" % n + final)
                else:
                    self.modes[n] = on
            return
        if final == b"r":
            if params.strip(b";"):
                raise P.Unmodelled(tok.decode(), "a scroll region with margins")
            g = self.grid
            g.r, g.c, g.wrap = 0, 0, False
            return
        if final == b"m" and params == b"22":
            fg, _, _, underline = self.style
            self.style = (fg, False, False, underline)
            return
        P.Emulator.feed(self, tok)

    def _alternate(self, on):
        if on:
            if not self.on_alt:
                self._save()
                P.Emulator.feed(self, b"\x1b[?1049h")
            return
        if self.on_alt:
            P.Emulator.feed(self, b"\x1b[?1049l")
        self._restore()                  # on the main screen too, as xterm


def main(argv):
    reclaim = None
    if "--reclaim" in argv:
        i = argv.index("--reclaim")
        if i + 1 >= len(argv):
            return 2
        with open(argv[i + 1], "rb") as h:
            reclaim = h.read().replace(b"\n", b"\r\n")
        argv = argv[:i] + argv[i + 2:]
    if len(argv) < 3:
        sys.stderr.write(__doc__)
        return 2
    rows, cols = int(argv[0]), int(argv[1])
    data = []
    for name in argv[2:]:
        with open(name, "rb") as h:
            data.append(h.read())
    if reclaim is not None:
        if data[-1].count(RECLAIM) != 1:
            sys.stderr.write("the last file does not hold the reclaim once\n")
            return 3
        data[-1] = data[-1].replace(RECLAIM, reclaim)
    e = XtermEnd(rows, cols)
    try:
        for d in data:
            e.feed(d)
    except P.Unmodelled as err:
        sys.stderr.write("unmodelled: %s\n" % err)
        return 3
    for k, line in enumerate(e.main.lines()):
        sys.stdout.write("%d|%s\n" % (k + 1, line))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
