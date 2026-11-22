#!/usr/bin/env python3
"""fakemodel.py: a scripted stand-in for the model, for tests with nobody
signed in.

It speaks just enough of the Messages API for Claude Code to run a turn against
it. It runs INSIDE the test box on 127.0.0.1, where Claude Code is pointed at
it with ANTHROPIC_BASE_URL. Loopback is in the NO_PROXY a caged session sets,
so the stand-in needs no hole in the cage: the box keeps having no network but
the relay. It makes no decision of its own: it answers turn N of a
conversation with step N of a script file, so the real Claude Code runs real
tools (Bash, WebFetch) in the real cage and the test knows beforehand which
ones.

What it is for: everything between "the model asked for a tool" and "the tool
ran in the box" is Claude Code's own code and Cleat's own environment. It can
never say what a real model would have asked for. Nor can it say whether
Claude Code's own traffic to its API passes the cage: with a stand-in that
traffic never leaves the box.

Python 3 standard library only. It runs in the box image, which has python3.

USAGE
  fakemodel.py <port> <script.json> <requests.jsonl> [<dump dir>]
  fakemodel.py report <requests.jsonl>

THE PORT
  With port 0 the kernel hands the stand-in a free one, which no other
  process can take in between. Any other number is bound as given, for a
  caller that told Claude Code the address beforehand. Either way the first
  line the stand-in prints names the port it listens on:
    fakemodel listening on 127.0.0.1:<port>
  It asks no resolver for a name of that address (see Server), so the line
  comes at once on a host whose name service is slow or away.

THE SCRIPT
  A JSON list, read again for every request. Step N answers the request that
  carries N earlier assistant messages. A request past the end of the script
  gets the text "done".
    {"tool": "Bash", "input": {"command": "ls"}}     ask for one tool call
    {"text": "ok"}                                   answer in words

  A request that is not a turn of the conversation (Claude Code asks a small
  model to read a fetched page, to run a web search, to name the session) is
  answered with the first 300 characters of what it sent, after the words
  "stand-in read:". So the text of a fetched page comes back as the result of
  the WebFetch that fetched it.

THE RECORD
  One JSON object per request, appended to requests.jsonl: the path, whether
  it is a turn of the conversation, the names of the tools Claude Code sent,
  the names it holds back until asked, the server tools among them and the
  text of every tool result in the last message. Never a header, so never a
  key. With a dump directory every request body is written there too.

THE REPORT
  The record as plain lines for a shell test to read:
    turn <N> answer=<tool or text> result=<the tool results, on one line>
    tools: <names>
    held_back: <names>
    side model=<model> server_tools=<types> read=<what it sent, on one line>
    server_tool_requests=<how many requests carried a server tool>
    named <N>: <the host names in the tool results turn N carried>
  A named line comes only for a turn whose results name a host. It is how a
  test reads "the page that was fetched names these hosts" with no model to
  list them.
"""
import json
import re
import socketserver
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REPORT = len(sys.argv) == 3 and sys.argv[1] == "report"
if not REPORT and len(sys.argv) not in (4, 5):
    sys.stderr.write("usage: fakemodel.py <port> <script.json> <requests.jsonl> [<dump dir>]\n"
                     "       fakemodel.py report <requests.jsonl>\n")
    sys.exit(2)
PORT = 0 if REPORT else int(sys.argv[1])
SCRIPT = "" if REPORT else sys.argv[2]
RECORD = sys.argv[2] if REPORT else sys.argv[3]
DUMP = sys.argv[4] if len(sys.argv) > 4 else ""
LOCK = threading.Lock()
DUMPED = [0]


def script_step(n):
    try:
        with open(SCRIPT, encoding="utf-8") as f:
            steps = json.load(f)
    except (OSError, ValueError):
        steps = []
    if n < len(steps) and isinstance(steps[n], dict):
        return steps[n]
    return {"text": "done"}


def result_texts(message):
    out = []
    content = message.get("content")
    if not isinstance(content, list):
        return out
    for block in content:
        if not isinstance(block, dict) or block.get("type") != "tool_result":
            continue
        c = block.get("content")
        if isinstance(c, str):
            out.append(c)
        elif isinstance(c, list):
            out.append("".join(p.get("text", "") for p in c if isinstance(p, dict)))
    return out


NAME_LINE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{2,60}$")
# How much of one tool result the record keeps. A fetched page of documentation
# names its hosts well past its first screen.
RESULT_CAP = 60000
# A host name as a page of documentation writes one: labels and one of a few
# endings. Narrow on purpose, so that settings.json or llms.txt is no host.
HOST_NAME = re.compile(
    r"(?<![A-Za-z0-9._@-])((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+(?:com|ai|org|net|io|dev))(?![A-Za-z0-9_-])")


def named_lines(messages):
    """Every line of the messages that is one bare name. Claude Code lists the
    tools it holds back until asked for (WebFetch and WebSearch among them)
    one name to a line."""
    found = set()
    for m in messages:
        if not isinstance(m, dict):
            continue
        content = m.get("content")
        parts = [content] if isinstance(content, str) else [
            p.get("text", "") for p in content or [] if isinstance(p, dict) and p.get("type") == "text"]
        for text in parts:
            for line in text.split("\n"):
                line = line.strip()
                if NAME_LINE.match(line):
                    found.add(line)
    return sorted(found)


def user_text(message):
    content = message.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "".join(p.get("text", "") for p in content if isinstance(p, dict) and p.get("type") == "text")
    return ""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def record(self, row):
        with LOCK:
            with open(RECORD, "a", encoding="utf-8") as f:
                f.write(json.dumps(row) + "\n")

    def send_json(self, status, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.send_header("request-id", "req_fakemodel")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.record({"path": self.path, "method": "GET", "turn": False})
        self.send_json(404, {"type": "error", "error": {"type": "not_found_error", "message": "fakemodel"}})

    do_HEAD = do_GET

    def do_POST(self):
        n = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            body = json.loads(raw.decode("utf-8"))
        except ValueError:
            body = {}
        path = self.path.split("?")[0]
        if path.endswith("/count_tokens"):
            self.record({"path": path, "method": "POST", "turn": False})
            self.send_json(200, {"input_tokens": 100})
            return
        if not path.endswith("/v1/messages"):
            self.record({"path": path, "method": "POST", "turn": False})
            self.send_json(404, {"type": "error", "error": {"type": "not_found_error", "message": "fakemodel"}})
            return
        if DUMP:
            with LOCK:
                DUMPED[0] += 1
                with open("%s/request-%03d.json" % (DUMP, DUMPED[0]), "wb") as f:
                    f.write(raw)
        tools = body.get("tools") if isinstance(body.get("tools"), list) else []
        names = [t.get("name", "") for t in tools if isinstance(t, dict)]
        server = [t.get("type", "") for t in tools if isinstance(t, dict) and t.get("type") not in (None, "", "custom")]
        messages = body.get("messages") if isinstance(body.get("messages"), list) else []
        # A turn of the conversation offers the model the Bash tool. The small
        # requests Claude Code makes beside it (a title, a summary of a fetched
        # page) offer none.
        turn = "Bash" in names
        asked = sum(1 for m in messages if isinstance(m, dict) and m.get("role") == "assistant")
        last = messages[-1] if messages and isinstance(messages[-1], dict) else {}
        read = user_text(last)[:300]
        step = script_step(asked) if turn else {"text": "stand-in read: " + read}
        self.record({
            "path": path, "method": "POST", "turn": turn, "asked": asked,
            "model": body.get("model", ""), "stream": bool(body.get("stream")),
            "tools": names, "server_tools": server,
            "held_back": named_lines(messages) if turn else [],
            "read": "" if turn else read,
            "results": [t[:RESULT_CAP] for t in result_texts(last)],
            "answer": step.get("tool") or "text",
        })
        if "tool" in step:
            block = {"type": "tool_use", "id": "toolu_fake%04d" % asked, "name": step["tool"], "input": step.get("input", {})}
            stop = "tool_use"
        else:
            block = {"type": "text", "text": str(step.get("text", "done"))}
            stop = "end_turn"
        model = body.get("model", "fakemodel")
        usage = {"input_tokens": 10, "output_tokens": 5, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0}
        if not body.get("stream"):
            self.send_json(200, {"id": "msg_fake%04d" % asked, "type": "message", "role": "assistant", "model": model,
                                 "content": [block], "stop_reason": stop, "stop_sequence": None, "usage": usage})
            return
        events = [("message_start", {"type": "message_start", "message": {
            "id": "msg_fake%04d" % asked, "type": "message", "role": "assistant", "model": model,
            "content": [], "stop_reason": None, "stop_sequence": None, "usage": usage}})]
        if block["type"] == "tool_use":
            events.append(("content_block_start", {"type": "content_block_start", "index": 0, "content_block": {
                "type": "tool_use", "id": block["id"], "name": block["name"], "input": {}}}))
            events.append(("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": {
                "type": "input_json_delta", "partial_json": json.dumps(block["input"])}}))
        else:
            events.append(("content_block_start", {"type": "content_block_start", "index": 0,
                                                   "content_block": {"type": "text", "text": ""}}))
            events.append(("content_block_delta", {"type": "content_block_delta", "index": 0,
                                                   "delta": {"type": "text_delta", "text": block["text"]}}))
        events.append(("content_block_stop", {"type": "content_block_stop", "index": 0}))
        events.append(("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None},
                                         "usage": {"output_tokens": 5}}))
        events.append(("message_stop", {"type": "message_stop"}))
        payload = "".join("event: %s\ndata: %s\n\n" % (name, json.dumps(data)) for name, data in events).encode("utf-8")
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("cache-control", "no-cache")
        self.send_header("content-length", str(len(payload)))
        self.send_header("request-id", "req_fakemodel")
        self.end_headers()
        self.wfile.write(payload)


class Server(ThreadingHTTPServer):
    """The HTTP server of the standard library without its one question to a
    resolver. HTTPServer.server_bind calls socket.getfqdn on the address it
    bound to keep a server name, which sends 127.0.0.1 to the name service of
    the host for a reverse name. On a host whose resolver is slow at that
    moment the start then hangs for seconds before the first line is printed
    and a test that waits for that line fails for no fault of its own.
    Nothing here reads the name, so it is the address itself.

    A port that another socket listens on is refused, whatever the Python:
    some versions let two servers share a port, which would hand half of the
    requests to a stand-in with another script."""
    daemon_threads = True
    allow_reuse_port = False

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


def one_line(text, cap):
    return " ".join(str(text).split())[:cap]


def report():
    rows = []
    try:
        with open(RECORD, encoding="utf-8") as f:
            for line in f:
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    pass
    except OSError as e:
        sys.stderr.write("fakemodel: cannot read %s: %s\n" % (RECORD, e))
        return 1
    tools, held, server_n, named = [], [], 0, []
    for r in rows:
        if r.get("server_tools"):
            server_n += 1
        if r.get("turn"):
            tools = tools or r.get("tools", [])
            held = held or r.get("held_back", [])
            print("turn %s answer=%s result=%s" % (
                r.get("asked"), r.get("answer"), one_line(" | ".join(r.get("results", [])), 600)))
            hosts = sorted(set(HOST_NAME.findall(" ".join(r.get("results", [])))))
            if hosts:
                named.append("named %s: %s" % (r.get("asked"), " ".join(hosts)))
        elif r.get("method") == "POST" and r.get("path", "").endswith("/v1/messages"):
            print("side model=%s server_tools=%s read=%s" % (
                r.get("model", ""), ",".join(r.get("server_tools", [])), one_line(r.get("read", ""), 300)))
        else:
            print("other %s %s" % (r.get("method", ""), r.get("path", "")))
    print("tools: %s" % " ".join(sorted(tools)))
    print("held_back: %s" % " ".join(held))
    print("server_tool_requests=%d" % server_n)
    for line in named:
        print(line)
    return 0


def main():
    if REPORT:
        return report()
    server = Server(("127.0.0.1", PORT), Handler)
    # The port the socket really has: with port 0 the kernel chose it.
    sys.stdout.write("fakemodel listening on 127.0.0.1:%d\n" % server.server_address[1])
    sys.stdout.flush()
    server.serve_forever()


if __name__ == "__main__":
    sys.exit(main())
