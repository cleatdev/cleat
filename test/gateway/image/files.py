"""Every file and link of an image, so two images can be compared.

  files.py walk    prints one line per file or link of /: kind, path, value
                   (F and the sha256 of a file, L and the target of a link)
  files.py same    reads such lines on stdin and checks each against this
                   image. Prints the ones that differ, at most 20, then a count

Run by test/e2e/gateway-image.sh on the interpreter of each image, never on a
host. The test image of the corpus lays tools under the gateway image, so every
file the gateway image holds must read the same in it. Python 3.9 standard
library only.
"""
import hashlib
import os
import sys

SKIP = ("/proc", "/sys", "/dev", "/tmp", "/run")
# The engine writes these three into every container it starts.
PER_CONTAINER = ("/etc/hostname", "/etc/hosts", "/etc/resolv.conf")


def value(p):
    if os.path.islink(p):
        return "L", os.readlink(p)
    if not os.path.isfile(p):
        return "-", "missing" if not os.path.lexists(p) else "not a file"
    h = hashlib.sha256()
    try:
        with open(p, "rb") as f:
            while True:
                b = f.read(1 << 20)
                if not b:
                    break
                h.update(b)
    except OSError:
        return "-", "unreadable"
    return "F", h.hexdigest()


def walk():
    n = 0
    for root, dirs, files in os.walk("/"):
        keep = []
        for d in sorted(dirs):
            p = os.path.join(root, d)
            if p in SKIP:
                continue
            if os.path.islink(p):
                files.append(d)
            else:
                keep.append(d)
        dirs[:] = keep
        for name in sorted(files):
            p = os.path.join(root, name)
            if p in PER_CONTAINER:
                continue
            kind, val = value(p)
            sys.stdout.write("%s\t%s\t%s\n" % (kind, p, val))
            n += 1
    return 0 if n else 1


def same():
    total = 0
    bad = 0
    for line in sys.stdin:
        kind, p, val = line.rstrip("\n").split("\t", 2)
        total += 1
        k2, v2 = value(p)
        if (k2, v2) != (kind, val):
            bad += 1
            if bad <= 20:
                sys.stdout.write("differs: %s (%s %s, here %s %s)\n" % (p, kind, val[:16], k2, v2[:16]))
    sys.stdout.write("files: %d of %d the same\n" % (total - bad, total))
    return 0 if total and not bad else 1


if __name__ == "__main__":
    verb = sys.argv[1] if len(sys.argv) > 1 else ""
    if verb == "walk":
        sys.exit(walk())
    if verb == "same":
        sys.exit(same())
    sys.stderr.write("usage: files.py walk|same\n")
    sys.exit(2)
