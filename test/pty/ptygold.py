#!/usr/bin/env python3
"""ptygold.py: the screens of a walk as a text file a person can diff. Also a
page that shows every such file in colour.

A golden file holds every frame one walk kept (ptydrive.py run --json): the
rows as text, then the colour and weight of every run of characters. Two runs
of the same walk give the same file byte for byte, so "look at the screens"
is reading a diff. Python 3.9 standard library only.

USAGE
  ptygold.py render --scene NAME --about TEXT [--setup TEXT] [--known WORDS] [--root DIR] [--cksum HEX] [--program WORDS] <walk.json>
      The golden text of one walk on stdout. --root is the scratch directory
      the walk ran in. Its path is printed as /tmp/cleatgold.XXXXXXXX, so it
      must be as long as that (23 characters) or a row that holds it would
      fold somewhere else. The name of a box's container ends in a checksum
      of the path. --cksum names it and it is printed as zeros. --known is
      the scene's SCENE_KNOWN (below:7 restored@bash3:7): the rules of
      ptycheck.py frames the walk breaks today and the step that ends each.
      --program is what the line command names in place of cleat, for a walk
      of a program that is no command of cleat (the screen kit's demo).
  ptygold.py gallery <golden dir>
      One self-contained HTML page with every frame of every golden file, in
      colour, on stdout.
  ptygold.py review <old dir> <new dir>
      One HTML page with only the frames that differ between two directories
      of golden files, the old one beside the new one, on stdout. Exit 0 when
      a frame differs, 1 when none does.
  ptygold.py frames <golden dir>
      One line per golden file: its scene, its window and its frames.

THE FILE
  scene, about, command, window, setup, steps, ended: one line each. A walk
  that is known to break a rule has the line known after setup. When that
  rule is restored the line ended holds the exit status alone: how the
  terminal was left is then what differs from one bash to the next. One
  file has to hold for both.
  === NAME: <main|alt> screen, cursor hidden|cursor at row R col C
  then every row down to the last one in use as "  N|text"
  --- colour
  then every styled run as "  ROW FROM-TO TAGS: text", columns from 1.
"""
import html
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ptydrive  # noqa: E402

ROOT_WORDS = "/tmp/cleatgold.XXXXXXXX"
CNAME_RE = re.compile(r"\b(cleat-[a-z0-9-]+?)-[0-9a-f]{8}\b")
HEAD = "# Golden frames of one walk. Written by test/pty/golden.sh update, never by hand.\n"


class Bad(Exception):
    pass


def plain_words(text, root, cksum=""):
    """A row with what differs from run to run taken out."""
    if root:
        text = text.replace(root, ROOT_WORDS)
    if cksum:
        # By itself too: a long path wraps and can leave it alone on a row.
        text = text.replace(cksum, "0" * len(cksum))
    return CNAME_RE.sub(lambda m: m.group(1) + "-00000000", text)


KNOWN_RE = re.compile(r"^([a-z]+)(?:@bash(\d+))?:(\d+)$")


def known_words(spec):
    """SCENE_KNOWN as a line for a person. Then whether it names restored."""
    parts = []
    restored = False
    for word in spec.split():
        m = KNOWN_RE.match(word)
        if not m:
            raise Bad("SCENE_KNOWN holds %r, which is not <rule>:<step> or <rule>@bash<major>:<step>" % word)
        rule, bash, step = m.groups()
        restored = restored or rule == "restored"
        parts.append("%s%s until step %s" % (rule, " under bash %s only" % bash if bash else "", step))
    return ", ".join(parts), restored


def render(result, scene, about, setup, root, cksum="", known="", program=""):
    if root and len(root) != len(ROOT_WORDS):
        raise Bad("the scratch root %s is %d characters long, a golden walk needs %d" % (
            root, len(root), len(ROOT_WORDS)))
    known_line, restored_known = known_words(known)
    rows, cols = result["size"]
    cmd = [program or "cleat"] + [plain_words(a, root) for a in result["command"][1:]]
    out = [HEAD]
    out.append("scene    %s\n" % scene)
    out.append("about    %s\n" % about)
    out.append("command  %s\n" % " ".join(cmd))
    out.append("window   %dx%d (rows x columns)\n" % (rows, cols))
    out.append("setup    %s\n" % (setup or "no policy on disk"))
    if known_line:
        out.append("known    breaks %s\n" % known_line)
    out.append("steps    %s\n" % " ".join(result.get("steps", [])))
    if restored_known and not result.get("error"):
        out.append("ended    exit %s, the terminal as known says\n" % json.dumps(result.get("exit")))
    else:
        out.append("ended    %s\n" % verdict(result))
    for fr in result["frames"]:
        if fr["cursor_hidden"]:
            cur = "cursor hidden"
        else:
            cur = "cursor at row %d col %d" % (fr["cursor"][0] + 1, fr["cursor"][1] + 1)
        out.append("\n=== %s: %s screen, %s\n" % (fr["name"], fr["screen"], cur))
        lines = [plain_words(line, root, cksum) for line in fr["lines"]]
        while lines and not lines[-1]:
            lines.pop()
        for n, line in enumerate(lines, 1):
            out.append(("%3d|%s" % (n, line)).rstrip(" ") + "\n")
        if not lines:
            out.append("  (every row is blank)\n")
        runs = fr["styles"]
        if runs:
            out.append("--- colour\n")
            for y, x0, x1, tags, text in runs:
                out.append("%3d %d-%d %s: %s\n" % (y + 1, x0 + 1, x1 + 1, tags, plain_words(text, root, cksum)))
    return "".join(out)


def verdict(result):
    """The same words as ptydrive.py get verdict."""
    if result.get("error"):
        return "the walk failed: %s" % result["error"]
    return ptydrive.verdict_words(result)


# ── Reading a golden file back ──────────────────────────────────────────────

FRAME_RE = re.compile(r"^=== (.+?): (main|alt) screen, (cursor hidden|cursor at row (\d+) col (\d+))$")
ROW_RE = re.compile(r"^ *(\d+)\|(.*)$")
RUN_RE = re.compile(r"^ *(\d+) (\d+)-(\d+) ([a-z0-9= ]+): (.*)$")


def parse(path):
    """A golden file as {"scene", "about", ..., "frames": [...]}."""
    doc = {"file": os.path.basename(path), "frames": []}
    fr = None
    colour = False
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if fr is None and not line.startswith("==="):
                m = re.match(r"^([a-z]+) +(.*)$", line)
                if m:
                    doc[m.group(1)] = m.group(2)
                continue
            m = FRAME_RE.match(line)
            if m:
                fr = {"name": m.group(1), "screen": m.group(2), "cursor": None, "rows": {}, "runs": [], "text": []}
                if m.group(4):
                    fr["cursor"] = (int(m.group(4)), int(m.group(5)))
                doc["frames"].append(fr)
                colour = False
                continue
            if fr is None:
                continue
            if line:
                fr["text"].append(line)
            if line == "--- colour":
                colour = True
                continue
            if colour:
                m = RUN_RE.match(line)
                if m:
                    fr["runs"].append((int(m.group(1)), int(m.group(2)), int(m.group(3)), m.group(4)))
                continue
            m = ROW_RE.match(line)
            if m:
                fr["rows"][int(m.group(1))] = m.group(2)
    size = re.match(r"(\d+)x(\d+)", doc.get("window", ""))
    if not size or "scene" not in doc:
        raise Bad("%s is not a golden file" % path)
    doc["size"] = (int(size.group(1)), int(size.group(2)))
    return doc


def golden_files(d):
    return sorted(os.path.join(d, n) for n in os.listdir(d) if n.endswith(".txt"))


def size_key(doc):
    return (-doc["size"][1], -doc["size"][0])


# ── The page ────────────────────────────────────────────────────────────────

NAMED = {"black": "#5a6170", "red": "#e06c75", "green": "#98c379", "yellow": "#e5c07b", "blue": "#61afef",
         "magenta": "#c678dd", "cyan": "#56b6c2", "white": "#e6e9ef"}
BASE16 = ["#000000", "#cd3131", "#0dbc79", "#e5e510", "#2472c8", "#bc3fbc", "#11a8cd", "#e5e5e5",
          "#666666", "#f14c4c", "#23d18b", "#f5f543", "#3b8eea", "#d670d6", "#29b8db", "#ffffff"]


def colour_of(fg):
    if fg in NAMED:
        return NAMED[fg]
    if fg.isdigit():
        n = int(fg)
        if n < 16:
            return BASE16[n]
        if n < 232:
            n -= 16
            steps = [0, 95, 135, 175, 215, 255]
            return "#%02x%02x%02x" % (steps[n // 36], steps[(n // 6) % 6], steps[n % 6])
        if n < 256:
            v = 8 + 10 * (n - 232)
            return "#%02x%02x%02x" % (v, v, v)
    return "#ff00ff"


def css_of(tags):
    rules = []
    for tag in tags.split():
        if tag.startswith("fg="):
            rules.append("color:%s" % colour_of(tag[3:]))
        elif tag == "bold":
            rules.append("font-weight:700")
        elif tag == "dim":
            rules.append("opacity:.55")
        elif tag == "underline":
            rules.append("text-decoration:underline")
    return ";".join(rules)


class Classes:
    """One short class name for every set of tags a page uses."""

    def __init__(self):
        self.names = {}

    def name(self, tags):
        if tags not in self.names:
            self.names[tags] = "s%d" % len(self.names)
        return self.names[tags]

    def css(self):
        return "".join(".%s{%s}\n" % (name, css_of(tags)) for tags, name in sorted(self.names.items(), key=lambda kv: kv[1]))


def frame_html(fr, size, classes):
    """One frame as a <pre> the size of its window."""
    rows, cols = size
    out = []
    by_row = {}
    for y, x0, x1, tags in fr["runs"]:
        by_row.setdefault(y, []).append((x0, x1, tags))
    for y in range(1, rows + 1):
        text = fr["rows"].get(y, "")
        cells = list(text) + [" "] * max(0, cols - len(text))
        marks = [""] * len(cells)
        for x0, x1, tags in by_row.get(y, []):
            for x in range(x0 - 1, min(x1, len(cells))):
                marks[x] = tags
        cur = fr["cursor"][1] - 1 if fr["cursor"] and fr["cursor"][0] == y else None
        line = []
        x = 0
        last = len(text)
        if cur is not None:
            last = max(last, cur + 1)
        while x < last:
            if x == cur:
                line.append('<b class="cur">%s</b>' % html.escape(cells[x]))
                x += 1
                continue
            end = x
            while end < last and marks[end] == marks[x] and end != cur:
                end += 1
            chunk = html.escape("".join(cells[x:end]))
            if marks[x]:
                line.append('<i class="%s">%s</i>' % (classes.name(marks[x]), chunk))
            else:
                line.append(chunk)
            x = end
        out.append("".join(line))
    cur_words = "cursor hidden" if not fr["cursor"] else "cursor at row %d col %d" % fr["cursor"]
    cap = "%s <span>%s screen, %s</span>" % (html.escape(fr["name"]), fr["screen"], cur_words)
    return '<figure><figcaption>%s</figcaption><pre style="width:%dch">%s</pre></figure>\n' % (
        cap, cols, "\n".join(out))


PAGE_CSS = """
body{background:#0d0f12;color:#c9ced8;font:14px/1.45 system-ui,sans-serif;margin:0 28px 60px}
h1{font-size:22px;margin:28px 0 4px}h2{font-size:18px;margin:44px 0 2px;color:#fff;border-top:1px solid #2a2f3a;padding-top:22px}
h3{font-size:13px;margin:20px 0 8px;color:#8b93a3;font-weight:600;letter-spacing:.04em;text-transform:uppercase}
p{margin:2px 0;max-width:110ch}code,.k{font:12px ui-monospace,Menlo,Consolas,monospace;color:#9fb1c9}
nav{columns:3 260px;margin:14px 0 0;font-size:13px}nav a{color:#7fb2e5;text-decoration:underline}
.row{display:flex;flex-wrap:wrap;gap:18px;align-items:flex-start}
figure{margin:0}figcaption{font:600 12px ui-monospace,Menlo,Consolas,monospace;color:#e6e9ef;margin:0 0 4px}
figcaption span{font-weight:400;color:#7d8696}
pre{margin:0;background:#16181d;color:#d7dae0;border:1px solid #343a46;box-sizing:content-box;
font:13px/1.25 Menlo,"DejaVu Sans Mono",Consolas,ui-monospace,monospace;white-space:pre;overflow:hidden}
pre i{font-style:normal}.cur{background:#d7dae0;color:#16181d;font-weight:400}
.was pre{border-color:#7a3b41}.now pre{border-color:#3d7a4b}.pair{display:flex;flex-wrap:wrap;gap:18px;margin:0 0 26px}
.diff{background:#16181d;border:1px solid #343a46;padding:8px 10px;margin:0 0 8px;font:12px/1.3 ui-monospace,Menlo,Consolas,monospace;white-space:pre;overflow:auto}
.diff .m{color:#e06c75}.diff .p{color:#98c379}
"""


def page(title, intro, body, classes):
    return ("<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">\n<title>%s</title>\n<style>%s%s</style></head>\n"
            "<body>\n<h1>%s</h1>\n%s\n%s</body></html>\n" % (
                html.escape(title), PAGE_CSS, classes.css(), html.escape(title), intro, body))


def cmd_gallery(argv):
    docs = [parse(p) for p in golden_files(argv[0])]
    scenes = {}
    for doc in docs:
        scenes.setdefault(doc["scene"], []).append(doc)
    classes = Classes()
    body = []
    nav = []
    frames = 0
    for scene in sorted(scenes):
        group = sorted(scenes[scene], key=size_key)
        first = group[0]
        nav.append('<a href="#%s">%s</a><br>' % (html.escape(scene), html.escape(scene)))
        body.append('<h2 id="%s">%s</h2>\n<p>%s</p>\n<p><span class="k">%s</span> &nbsp; setup: <span class="k">%s</span></p>\n' % (
            html.escape(scene), html.escape(scene), html.escape(first.get("about", "")),
            html.escape(first.get("command", "")), html.escape(first.get("setup", ""))))
        if first.get("known"):
            body.append('<p>known today: <span class="k">%s</span></p>\n' % html.escape(first["known"]))
        for doc in group:
            body.append('<h3>%d columns by %d rows &nbsp; <span class="k">%s</span></h3>\n<div class="row">\n' % (
                doc["size"][1], doc["size"][0], html.escape(doc.get("ended", ""))))
            for fr in doc["frames"]:
                body.append(frame_html(fr, doc["size"], classes))
                frames += 1
            body.append("</div>\n")
    intro = ("<p>Every golden frame of the egress editor, cleat config, cleat kit, cleat session and cleat account, "
             "as the tests hold them. "
             "%d frames of %d walks in %d scenes. The border of a frame is the edge of its window. "
             "Built from the files beside it by <code>test/pty/golden.sh update</code>. Do not edit.</p>\n"
             "<p>Colours here are a fixed palette. A terminal draws the same bytes in its own.</p>\n<nav>%s</nav>" % (
                 frames, len(docs), len(scenes), "\n".join(nav)))
    sys.stdout.write(page("Cleat screens: the golden frames", intro, "".join(body), classes))
    return 0


def line_diff(old, new):
    """The lines that differ, old first, as html."""
    import difflib
    out = []
    for line in difflib.unified_diff(old, new, lineterm="", n=0):
        if line.startswith(("---", "+++", "@@")):
            continue
        cls = "m" if line.startswith("-") else "p"
        out.append('<span class="%s">%s</span>' % (cls, html.escape(line)))
    return "\n".join(out)


def cmd_review(argv):
    old_dir, new_dir = argv[0], argv[1]
    old = dict((os.path.basename(p), parse(p)) for p in golden_files(old_dir)) if os.path.isdir(old_dir) else {}
    new = dict((os.path.basename(p), parse(p)) for p in golden_files(new_dir))
    classes = Classes()
    body = []
    changed = 0
    for name in sorted(set(old) | set(new)):
        a, b = old.get(name), new.get(name)
        doc = b or a
        a_frames = dict((fr["name"], fr) for fr in a["frames"]) if a else {}
        b_frames = dict((fr["name"], fr) for fr in b["frames"]) if b else {}
        order = [fr["name"] for fr in (b or a)["frames"]] + [n for n in a_frames if n not in b_frames]
        parts = []
        for fname in order:
            fa, fb = a_frames.get(fname), b_frames.get(fname)
            if fa and fb and fa["text"] == fb["text"] and fa["screen"] == fb["screen"] and fa["cursor"] == fb["cursor"]:
                continue
            changed += 1
            parts.append('<div class="diff">%s</div>\n<div class="pair">' % line_diff(
                fa["text"] if fa else [], fb["text"] if fb else []))
            if fa:
                parts.append('<div class="was">%s</div>' % frame_html(fa, a["size"], classes).replace(
                    "<figcaption>", "<figcaption>was: ", 1))
            if fb:
                parts.append('<div class="now">%s</div>' % frame_html(fb, b["size"], classes).replace(
                    "<figcaption>", "<figcaption>now: ", 1))
            parts.append("</div>\n")
        if parts:
            body.append('<h2>%s &nbsp; <span class="k">%dx%d</span></h2>\n<p>%s</p>\n%s' % (
                html.escape(doc["scene"]), doc["size"][0], doc["size"][1], html.escape(doc.get("about", "")), "".join(parts)))
    intro = ("<p>%d frame%s differ%s. The old frame has the red border, the new one the green. "
             "Above each pair are the lines of the golden file that changed.</p>" % (
                 changed, "" if changed == 1 else "s", "s" if changed == 1 else ""))
    sys.stdout.write(page("Cleat screens: what changed", intro, "".join(body), classes))
    return 0 if changed else 1


def cmd_frames(argv):
    for p in golden_files(argv[0]):
        doc = parse(p)
        sys.stdout.write("%s %dx%d: %s\n" % (doc["scene"], doc["size"][0], doc["size"][1],
                                             " ".join(fr["name"] for fr in doc["frames"])))
    return 0


def cmd_render(argv):
    opts = {"--scene": None, "--about": "", "--setup": "", "--known": "", "--root": "", "--cksum": "", "--program": ""}
    while argv and argv[0] in opts:
        if len(argv) < 2:
            raise Bad("%s needs a value" % argv[0])
        opts[argv[0]] = argv[1]
        argv = argv[2:]
    if len(argv) != 1 or not opts["--scene"]:
        raise Bad("render --scene NAME --about TEXT [--setup TEXT] [--known WORDS] [--root DIR] [--cksum HEX] [--program WORDS] <walk.json>")
    with open(argv[0], encoding="utf-8") as f:
        result = json.load(f)
    sys.stdout.write(render(result, opts["--scene"], opts["--about"], opts["--setup"], opts["--root"], opts["--cksum"],
                            opts["--known"], opts["--program"]))
    return 0


def main(argv):
    cmds = {"render": (cmd_render, 1), "gallery": (cmd_gallery, 1), "review": (cmd_review, 2), "frames": (cmd_frames, 1)}
    if len(argv) < 2 or argv[1] not in cmds or len(argv) - 2 < cmds[argv[1]][1]:
        sys.stdout.write(__doc__)
        return 0 if len(argv) > 1 and argv[1] in ("-h", "--help", "help") else 2
    try:
        return cmds[argv[1]][0](argv[2:])
    except Bad as e:
        sys.stderr.write("ptygold: %s\n" % e)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
