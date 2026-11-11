#!/usr/bin/env bats
# The parts of test/e2e/egress-claude.sh that need no engine: its case list,
# its refusals, the table of its bite script and its two helpers, the stand-in
# for the model and the terminal driver. The suite runs this file on every
# leg, so the Mac legs prove them under bash 3.2 and the system's Python.
# What only a real engine can show is the case script's own business.
load "../setup"

setup() {
  _common_setup
  E2E="$PROJECT_ROOT/test/e2e"
  FAKEMODEL="$E2E/lib/fakemodel.py"
  TTYDRIVE="$E2E/lib/ttydrive.py"
  mkdir -p "$TEST_TEMP/stubbin"
  # A docker that records that it was asked and answers nothing.
  export DOCKER_ASKED="$TEST_TEMP/docker.asked"
  printf '#!/bin/sh\necho "$*" >> "$DOCKER_ASKED"\nexit 1\n' > "$TEST_TEMP/stubbin/docker"
  chmod +x "$TEST_TEMP/stubbin/docker"
  FM_PID=""
}

teardown() {
  if [ -n "$FM_PID" ]; then kill "$FM_PID" 2>/dev/null || true; fi
  _common_teardown 2>/dev/null || true
}

need_python() { command -v python3 >/dev/null 2>&1 || skip "python3 is not installed"; }

# The stand-in on a free port, its script and its record under TEST_TEMP.
fm_start() {                             # <script json>
  need_python
  FM_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  printf '%s\n' "$1" > "$TEST_TEMP/script.json"
  : > "$TEST_TEMP/requests.jsonl"
  python3 "$FAKEMODEL" "$FM_PORT" "$TEST_TEMP/script.json" "$TEST_TEMP/requests.jsonl" > "$TEST_TEMP/fm.out" 2>&1 &
  FM_PID=$!
  local i=0
  while ! grep -q 'listening' "$TEST_TEMP/fm.out" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -lt 100 ] || return 1
    sleep 0.1
  done
}
# One request to the stand-in. The body comes from a small Python program so
# that no test depends on curl.
fm_post() {                              # <python expression that builds the body>
  python3 - "$FM_PORT" "$1" <<'PY'
import json, sys, urllib.request
body = eval(sys.argv[2])
req = urllib.request.Request("http://127.0.0.1:%s/v1/messages?beta=true" % sys.argv[1],
                             data=json.dumps(body).encode(), headers={"content-type": "application/json", "x-api-key": "never-recorded"})
with urllib.request.urlopen(req, timeout=10) as r:
    sys.stdout.write(r.read().decode())
PY
}
TURN_TOOLS='[{"name": "Bash"}, {"name": "Read"}]'

@test "egress-claude: the case list needs no engine and names every case once" {
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --list
  assert_success
  assert_line --index 0 --partial "C01  "
  assert_output --partial "C07  a session that asks for nothing ends with no denial and no report  (known gap: T2-1)"
  assert_output --partial "C24  real key:"
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "egress-claude: every id of the list is a case function and no id comes twice" {
  run bash -c 'ids="$(bash "$1" --list | cut -d" " -f1)"; for i in $ids; do grep -q "^c_$i() {" "$1" || echo "no function for $i"; done; printf "%s\n" "$ids" | sort | uniq -d' _ "$E2E/egress-claude.sh"
  assert_success
  assert_output ""
}

@test "egress-claude: a key with a character no API key has is refused before docker is asked" {
  CLEAT_E2E_ANTHROPIC_API_KEY='abc def' PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --only C01
  assert_failure 2
  assert_output --partial "CLEAT_E2E_ANTHROPIC_API_KEY holds a character no API key has"
  refute_output --partial "abc def"
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "egress-claude: an unknown case id is refused by name" {
  PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/egress-claude.sh" --only C99
  assert_failure 2
  assert_output --partial "no such case: C99"
}

@test "prove-claude-bites: every break of the table is still exactly one line of the CLI" {
  CLEAT_E2E_CLAUDE_ROOT="$TEST_TEMP/root" PATH="$TEST_TEMP/stubbin:$PATH" run bash "$E2E/prove-claude-bites.sh" --check
  assert_success
  assert_output --partial "breaks relay-address-wrong "
  assert_output --partial "breaks hook-not-put-back "
  assert_line --index 8 "PASS: 8 breaks, each still one line of the CLI. Nothing was run."
  run cat "$DOCKER_ASKED"
  assert_failure
}

@test "prove-claude-bites: every case a break names is a case of the list" {
  run bash -c 'ids=" $(bash "$1" --list | cut -d" " -f1 | tr "\n" " ")"; for c in $(bash "$2" --list | awk "{ print \$2 }" | tr "," " "); do case "$ids" in *" $c "*) ;; *) echo "no case $c" ;; esac; done' _ "$E2E/egress-claude.sh" "$E2E/prove-claude-bites.sh"
  assert_success
  assert_output ""
}

@test "fakemodel: turn N of a conversation is answered with step N of the script" {
  fm_start '[{"tool": "Bash", "input": {"command": "echo one"}}, {"text": "all said"}]'
  run fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial 'event: content_block_start'
  assert_output --partial '"type": "tool_use"'
  assert_output --partial '"name": "Bash"'
  assert_output --partial 'echo one'
  assert_output --partial '"stop_reason": "tool_use"'
  run fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}, {"role": "assistant", "content": []}, {"role": "user", "content": [{"type": "tool_result", "content": "one"}]}]}'
  assert_success
  assert_output --partial '"text": "all said"'
  assert_output --partial '"stop_reason": "end_turn"'
}

@test "fakemodel: a request past the end of the script is answered done, and one without stream is one JSON message" {
  fm_start '[]'
  run fm_post '{"model": "m", "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}]}'
  assert_success
  assert_output --partial '"type": "message"'
  assert_output --partial '"text": "done"'
  refute_output --partial 'event:'
}

@test "fakemodel: a request that is no turn is answered with what it sent" {
  fm_start '[{"text": "never used"}]'
  run fm_post '{"model": "small", "messages": [{"role": "user", "content": "Web page content: Example Domain"}]}'
  assert_success
  assert_output --partial 'stand-in read: Web page content: Example Domain'
  refute_output --partial 'never used'
}

@test "fakemodel: the report names each turn's result, the tools, the names held back and the server tools, and never a header" {
  fm_start '[{"tool": "Bash", "input": {"command": "true"}}, {"text": "bye"}]'
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "The tools held back:\nWebFetch\nWebSearch\n\nnot a name line"}]}' >/dev/null
  fm_post '{"model": "m", "stream": True, "tools": '"$TURN_TOOLS"', "messages": [{"role": "user", "content": "go"}, {"role": "assistant", "content": []}, {"role": "user", "content": [{"type": "tool_result", "content": [{"type": "text", "text": "status\n200"}]}]}]}' >/dev/null
  fm_post '{"model": "m", "tools": [{"type": "web_search_20250305", "name": "web_search"}], "messages": [{"role": "user", "content": "Perform a web search"}]}' >/dev/null
  run python3 "$FAKEMODEL" report "$TEST_TEMP/requests.jsonl"
  assert_success
  assert_line --index 0 "turn 0 answer=Bash result="
  assert_line --index 1 "turn 1 answer=text result=status 200"
  assert_line --index 2 "side model=m server_tools=web_search_20250305 read=Perform a web search"
  assert_line --index 3 "tools: Bash Read"
  assert_line --index 4 "held_back: WebFetch WebSearch"
  assert_line --index 5 "server_tool_requests=1"
  run grep -c 'never-recorded' "$TEST_TEMP/requests.jsonl"
  assert_output 0
}

@test "fakemodel: called with nothing it says how it is called" {
  need_python
  run python3 "$FAKEMODEL"
  assert_failure 2
  assert_output --partial "usage: fakemodel.py <port> <script.json> <requests.jsonl>"
}

# A program that asks, the way a full-screen one does: with the cursor moved
# where a person sees a space.
asker() {
  cat > "$TEST_TEMP/asker.sh" <<'ASK'
#!/bin/sh
printf 'Ready\033[5Cnow\n'
if [ "${1:-}" = question ]; then
  printf 'Do you accept?\n'
  read -r a
  printf 'answered:%s\n' "$a"
fi
printf 'name> '
read -r line
printf 'got:%s the key is %s\n' "$line" "${SECRET:-none}"
ASK
  chmod +x "$TEST_TEMP/asker.sh"
}

@test "ttydrive: a wait matches words whatever white space the screen put between them, and a typed line is read" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 --text "$TEST_TEMP/words.txt" -- "$TEST_TEMP/asker.sh" -- "wait:Ready now" "wait:name>" "line:hello there" "wait:got:hello there" "exit"
  assert_success
  assert_line "ok wait:Ready now"
  assert_line "ok wait:got:hello there"
  assert_line "exit=0"
  run grep -c 'got:hello there' "$TEST_TEMP/words.txt"
  assert_output 1
}

@test "ttydrive: a question is answered when it comes and the run says so" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 --answer "Do you accept?=y<ENTER>" --answer "Never asked=n<ENTER>" -- "$TEST_TEMP/asker.sh" question -- "wait:answered:y" "line:x" "wait:got:x" "exit"
  assert_success
  assert_line "answered Do you accept?"
  refute_output --partial "answered Never asked"
}

@test "ttydrive: a hidden text reaches neither the words file, the raw file nor the output" {
  need_python
  asker
  SECRET="s3cret-value-123" run python3 "$TTYDRIVE" --deadline 20 --hide "s3cret-value-123" --text "$TEST_TEMP/words.txt" --raw "$TEST_TEMP/raw.bin" -- "$TEST_TEMP/asker.sh" -- "line:x" "wait:the key is" "exit"
  assert_success
  refute_output --partial "s3cret-value-123"
  run grep -c 's3cret-value-123' "$TEST_TEMP/words.txt" "$TEST_TEMP/raw.bin"
  assert_line "$TEST_TEMP/words.txt:0"
  assert_line "$TEST_TEMP/raw.bin:0"
  run grep -c 'the key is <hidden>' "$TEST_TEMP/words.txt"
  assert_output 1
}

@test "ttydrive: a step that runs out of time fails the run, names the step and shows the last words" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 1 -- "$TEST_TEMP/asker.sh" -- "wait:Ready now" "wait:words that never come" "exit"
  assert_failure 1
  assert_line "ok wait:Ready now"
  assert_output --partial "FAILED step 2 (wait:words that never come) ran out of time"
  assert_output --partial "--- the last words written"
}

@test "ttydrive: any reports which of its texts came" {
  need_python
  asker
  run python3 "$TTYDRIVE" --deadline 20 -- "$TEST_TEMP/asker.sh" -- "line:x" "any:no such words|got:x|the key" "exit"
  assert_success
  assert_line "ok any:no such words|got:x|the key any=got:x"
}
