# Writes the fixture of 2 MiB of rows into the directory named by argv[1]:
# tcp of about 2 MiB, mostly connections that do not listen and listeners
# on addresses a forward cannot reach, among them the same three listeners
# again and again (127.0.0.1:5173, 0.0.0.0:8000 and 127.0.0.1:65535). Its
# expect file is what the listing must show. Made by the test, not kept in
# the repo, so the tree stays small.
import os
import sys

d = sys.argv[1]
os.makedirs(d, exist_ok=True)
head = "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode\n"
row = "%6d: %s:%s 0100007F:%04X %s 00000000:00000000 00:00000000 00000000  1000        0 %d 1 0000000000000000 100 0 0 10 0\n"
out = [head]
size = len(head)
i = 0
while size < 2 * 1024 * 1024:
    k = i % 7
    if k == 0:
        line = row % (i, "0100007F", "1435", 40000 + i % 1000, "0A", i)
    elif k == 1:
        line = row % (i, "00000000", "1F40", 40000 + i % 1000, "0A", i)
    elif k == 2:
        line = row % (i, "0100007F", "FFFF", 40000 + i % 1000, "0A", i)
    elif k == 3:
        line = row % (i, "0200A8C0", "%04X" % (1024 + i % 60000), 40000, "0A", i)
    else:
        line = row % (i, "0100007F", "%04X" % (1024 + i % 60000), 40000 + i % 1000, "01", i)
    out.append(line)
    size += len(line)
    i += 1
with open(os.path.join(d, "tcp"), "w") as f:
    f.write("".join(out))
with open(os.path.join(d, "expect"), "w") as f:
    f.write("5173 8000 65535\n")
