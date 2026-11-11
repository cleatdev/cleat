#!/usr/bin/env python3
"""fakemodel.py: a scripted stand-in for the model, for tests with nobody
signed in.

It speaks just enough of the Messages API for Claude Code to run a turn against
it. It runs INSIDE the test box on 127.0.0.1, where Claude Code is pointed at
it with ANTHROPIC_BASE_URL. It makes no decision of its own: it answers turn N
of a conversation with step N of a script file, so the real Claude Code runs
real tools (Bash, WebFetch) in the real cage and the test knows beforehand
which ones.

What it is for: everything between "the model asked for a tool" and "the tool
ran in the box" is Claude Code's own code and Cleat's own environment. What it
can never say: what a real model would have asked for.

Python 3 standard library only. It runs in the box image, which has python3.

USAGE
  fakemodel.py <port> <script.json> <requests.jsonl>

THE SCRIPT
  A JSON list. Step N answers the request that carries N earlier assistant
  messages. A request past the end of the script gets the text "done".
    {"tool": "Bash", "input": {"command": "ls"}}     ask for one tool call
    {"text": "ok"}                                   answer in words

THE RECORD
  One JSON object per request, appended to requests.jsonl: the path, whether
  it is a turn of the conversation, the names of the tools Claude Code offered
  the model, the server tools among them, and the text of every tool result in
  the last message. Never a header, so never a key.
"""
import json
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
SCRIPT = sys.argv[2]
RECORD = sys.argv[3]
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
        first = messages[0] if messages and isinstance(messages[0], dict) else {}
        step = script_step(asked) if turn else {"text": "ok"}
        self.record({
            "path": path, "method": "POST", "turn": turn, "asked": asked,
            "model": body.get("model", ""), "stream": bool(body.get("stream")),
            "tools": names, "server_tools": server,
            "held_back": named_lines(messages) if turn else [],
            "first_user": user_text(first)[-400:],
            "results": [t[:4000] for t in result_texts(last)],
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


def main():
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    server.daemon_threads = True
    sys.stdout.write("fakemodel listening on 127.0.0.1:%d\n" % PORT)
    sys.stdout.flush()
    server.serve_forever()


if __name__ == "__main__":
    main()
