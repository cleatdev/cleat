#!/usr/bin/env bash
# Helpers for the tests that run the real bin/cleat in a real terminal.
# Sourced by test/unit/egress_pty.bats after test/setup.bash. bash 3.2 safe.
#
# A walk is one run of the binary under a pty. ptydrive.py starts it with the
# docker stub first in PATH and the isolated HOME of _common_setup, sends the
# keys and writes what the screen showed to $PTY_JSON. The pty_* readers
# print parts of that file, so a test asserts on the screen with run and
# assert_*. See test/pty/README.md.

PTYDRIVE="$PROJECT_ROOT/test/pty/ptydrive.py"
PTYCHECK="$PROJECT_ROOT/test/pty/ptycheck.py"
PTYGOLD="$PROJECT_ROOT/test/pty/ptygold.py"
# The worked example of a screen on the screen kit. No command of cleat.
PTY_DEMO="$PROJECT_ROOT/test/pty/demo-screen.bash"
PTY_GOLDEN_DIR="$PROJECT_ROOT/test/pty/golden"

# A UTF-8 locale this host has. The plain ones first, so a walk reads the
# same on every host: the first name locale -a prints on a Mac is Dutch.
_pty_utf8_locale() {
  local all pick
  all="$(locale -a 2>/dev/null || true)"
  for pick in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
    if printf '%s\n' "$all" | grep -x "$pick" >/dev/null; then
      printf '%s' "$pick"
      return 0
    fi
  done
  printf '%s\n' "$all" | grep -iE '\.(utf-?8)$' | head -1 || true
}

# Skips the test when the host cannot run a walk. python3 is a tool the CI
# legs install, so its wording is the one test.sh counts as a tool skip. A
# host with no UTF-8 locale is an environment fact, as in hooks.bats.
_pty_setup() {
  command -v python3 >/dev/null 2>&1 || skip "python3 is not on this host"
  PTY_LOCALE="$(_pty_utf8_locale)"
  [ -n "$PTY_LOCALE" ] || skip "no UTF-8 locale available on this host"
  # An empty project of its own, by its physical path. The checkout's git
  # remote would be evidence for a pack. The box file is named after the path.
  mkdir -p "$TEST_TEMP/proj"
  PROJECT="$(cd "$TEST_TEMP/proj" && pwd -P)"
  PTY_JSON="$TEST_TEMP/walk.json"
  PTY_TAPE="$TEST_TEMP/walk.tape"
  # Every walk is judged by the rules of ptycheck.py frames. A test whose
  # subject breaks one on purpose says which: PTY_MAX_WRAPS for lines it
  # means to wrap, PTY_LINE_WRAPS=1 for the typed choices and the typed list,
  # whose lines are not folded to the window. Nothing else lets a walk off a
  # rule: until 2026-11 a walk could name the rules it was known to break
  # (PTY_KNOWN, SCENE_KNOWN for a scene), for the screens that were not on
  # the screen kit yet. The last of them moved and the names went with it.
  # PTY_RULES=0 (no rule at all) and PTY_FULL_SCREEN=1 (every rule but
  # screen) are for the tests of the instrument alone, whose small programs
  # leave a terminal dirty or take the whole screen on purpose. No walk of
  # cleat may set either: the rule screen holds every one of them to the
  # shell's own screen.
  # PTY_TERM names the terminal the program is told it runs in. Empty is
  # the driver's own, xterm-256color.
  PTY_RULES=1
  PTY_MAX_WRAPS=0
  PTY_LINE_WRAPS=0
  PTY_FULL_SCREEN=0
  PTY_TERM=""
  # The bash that runs bin/cleat here, for what is known of one bash only.
  PTY_BASH_MAJOR="$(bash -c 'printf %s "${BASH_VERSINFO[0]}"' 2>/dev/null || true)"
  PTY_CLI="$CLI"
  GLOBAL="$HOME/.config/cleat/config"
  BOX_FILE="$HOME/.config/cleat/egress-boxes/$(_pty_cname "$PROJECT")"
}

# The container name of the project's main box, as container_name_for makes it.
_pty_cname() {
  local dir hash
  dir="$(basename "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed 's/[^a-z0-9-]/-/g')"
  dir="${dir:0:48}"
  dir="${dir%-}"
  hash="$(printf '%s' "$1" | _md5 | head -c 8)"
  printf 'cleat-%s-%s' "$dir" "$hash"
}

# pty_walk <ROWSxCOLS> [<cleat argument>...] -- <step>...
# Runs $PTY_CLI in a window of that size. rc 0 when every step was met and
# every screen the program stopped on kept the rules of ptycheck.py frames.
# A step that was not met prints why and the screen it stopped on (rc 1). A
# broken rule prints the stop, the rule and the row (rc 4). rc 5 with
# nothing run when a walk of anything but bash asks to be let off the rule
# screen, by either of the two ways there are.
pty_walk() {
  local size="$1" rc=0
  shift
  local args=()
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do args+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  rm -f "$PTY_JSON" "$PTY_TAPE"
  # The rule screen is turned off for a small program run by bash and for
  # nothing else. No walk of cleat can ask to be let off it: not alone and
  # not with every other rule.
  if [ "${PTY_CLI##*/}" != bash ]; then
    if [ "${PTY_FULL_SCREEN:-0}" = 1 ]; then
      echo "pty_walk: PTY_FULL_SCREEN is for the small programs of the instrument's own tests (PTY_CLI=bash). A screen of cleat is drawn in place and no walk of it may turn the rule screen off." >&2
      return 5
    fi
    if [ "${PTY_RULES:-1}" != 1 ]; then
      echo "pty_walk: PTY_RULES=0 is for the small programs of the instrument's own tests (PTY_CLI=bash). It turns every rule off and the rule screen with them, which no walk of cleat may do." >&2
      return 5
    fi
  fi
  local te=()
  if [ -n "${PTY_TERM:-}" ]; then te=(--env "TERM=$PTY_TERM"); fi
  # PTY_RAW names a file for the bytes the program wrote, escapes and all.
  if [ -n "${PTY_RAW:-}" ]; then te+=(--raw "$PTY_RAW"); fi
  # PTY_SHAPE=linux: a copy of the program that makes the box of a Linux host
  # (linux_box_cli). The host stays the runner's own, so on a Mac the drain of
  # the terminal before a key read is walked too.
  local cli="$PTY_CLI"
  # PTY_SHAPE=own: the same with the box a Mac makes, a Claude folder of its own.
  case "${PTY_SHAPE:-}" in
    linux)
      linux_box_cli "$PTY_CLI" "$TEST_TEMP/linux-walk" || return 1
      cli="$TEST_TEMP/linux-walk/bin/cleat" ;;
    own)
      linux_box_cli "$PTY_CLI" "$TEST_TEMP/own-walk" 0 || return 1
      cli="$TEST_TEMP/own-walk/bin/cleat" ;;
  esac
  # The check for a second install of cleat looks at PATH and at the places
  # an installer writes, so on a machine with a checkout and a Homebrew
  # install every walk met its notice (a Mac, 2026-12-21). It is off for a
  # walk unless the test sets CLEAT_NO_INSTALL_CHECK itself.
  env PATH="$MOCK_BIN:$PATH" HOME="$HOME" LC_ALL="$PTY_LOCALE" LANG="$PTY_LOCALE" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" \
    CLEAT_NO_INSTALL_CHECK="${CLEAT_NO_INSTALL_CHECK-1}" \
    python3 "$PTYDRIVE" run --size "$size" --cwd "$PROJECT" --json "$PTY_JSON" --tape "$PTY_TAPE" \
    ${te[@]+"${te[@]}"} -- "$cli" ${args[@]+"${args[@]}"} -- "$@" || rc=$?
  [ "$rc" = 0 ] || return "$rc"
  [ "${PTY_RULES:-1}" = 1 ] || return 0
  local lw=() fs=() gr=()
  if [ "${PTY_LINE_WRAPS:-0}" = 1 ]; then lw=(--line-wraps); fi
  if [ "${PTY_FULL_SCREEN:-0}" = 1 ]; then fs=(--full-screen); fi
  # The grammar of a screen (margin, title, mark, warning, foot) holds every
  # walk of anything but a small program run by bash. There is no switch for
  # it and no name that lets a walk off one of its rules: every screen is
  # made of the screen kit's builders.
  # A walk under NO_COLOR is held to the same grammar with no colour in it
  # (round N of v1.7.0): a mark or a warning that has a colour has none.
  if [ "${PTY_CLI##*/}" != bash ]; then
    gr=(--grammar)
    if [ -n "${NO_COLOR:-}" ]; then gr+=(--no-colour); fi
  fi
  if ! python3 "$PTYCHECK" frames --max-wraps "${PTY_MAX_WRAPS:-0}" ${lw[@]+"${lw[@]}"} ${fs[@]+"${fs[@]}"} ${gr[@]+"${gr[@]}"} "$PTY_TAPE" > "$TEST_TEMP/walk.rules" 2>&1; then
    cat "$TEST_TEMP/walk.rules" >&2
    return 4
  fi
}

# What the last walk looked like on the way: pty_check flicker|glyphs|wide|tmux|stops.
pty_check() { python3 "$PTYCHECK" "$@" "$PTY_TAPE"; }

# What the last walk saw.
pty_frame() { python3 "$PTYDRIVE" get "$PTY_JSON" frame "$1"; }          # every row of a frame
pty_row() { python3 "$PTYDRIVE" get "$PTY_JSON" row "$1" "$2"; }         # one row, from 1
pty_styles() { python3 "$PTYDRIVE" get "$PTY_JSON" styles "$@"; }        # the styled runs of a frame or a row
pty_cursor() { python3 "$PTYDRIVE" get "$PTY_JSON" cursor "$1"; }        # "<row> <col> shown|hidden"
pty_screen() { python3 "$PTYDRIVE" get "$PTY_JSON" screen "$1"; }        # "main|alt <rows>x<cols>"
pty_echo() { python3 "$PTYDRIVE" get "$PTY_JSON" echo "$1"; }            # "on" or "off" when the frame was kept
pty_fits() { python3 "$PTYDRIVE" get "$PTY_JSON" fits "$1"; }            # "fits" or the rows at the edge
pty_verdict() { python3 "$PTYDRIVE" get "$PTY_JSON" verdict; }           # "exit 0, terminal sane"
pty_field() { python3 "$PTYDRIVE" get "$PTY_JSON" field "$1"; }

# The real binary off the terminal, for reading a saved policy back.
pty_cleat() {
  (cd "$PROJECT" && env PATH="$MOCK_BIN:$PATH" HOME="$HOME" LC_ALL="$PTY_LOCALE" LANG="$PTY_LOCALE" \
    DOCKER_CALLS="$DOCKER_CALLS" DOCKER_MOCK_DIR="$DOCKER_MOCK_DIR" \
    DOCKER_EXIT_CODE="${DOCKER_EXIT_CODE:-0}" "$CLI" "$@" < /dev/null)
}

# Every file under HOME with its checksum: equal before and after a walk
# means the walk wrote nothing, created nothing and removed nothing.
pty_home_sum() {
  (cd "$HOME" && find . -type f -exec cksum {} + | sort -k 3)
}

# A copy of the binary whose engine check passes on the stub, so no amber
# line takes a row and the editor's true minimum, 22 rows, can be walked.
# One constant differs. A copy the edit did not change stops the test.
pty_validated_cli() {
  PTY_CLI="$TEST_TEMP/cleat-validated"
  sed 's/^_EGRESS_VALIDATED_ENGINES="desktop-macos"$/_EGRESS_VALIDATED_ENGINES="desktop-macos unknown"/' "$CLI" > "$PTY_CLI"
  chmod +x "$PTY_CLI"
  if cmp -s "$CLI" "$PTY_CLI"; then
    echo "pty_validated_cli: _EGRESS_VALIDATED_ENGINES moved in bin/cleat, so the copy is the original" >&2
    return 1
  fi
}

# A copy of the binary that drains the terminal before every key read as it
# does on a Mac, into $PTY_DRAIN_CLI: the drain's tool is the stand-in
# test/fixtures/drain_stand_in.py at $TEST_TEMP/drain, which writes a line
# into $TEST_TEMP/drain.log for each call and does what the words of
# $TEST_TEMP/drain.mode say. Two lines differ: the tool and the host the
# drain alone takes for a Mac. Nothing else of the binary thinks it runs on
# a Mac. A copy either edit did not change stops the test.
pty_drain_cli() {                        # [<word of drain.mode>...]
  PTY_DRAIN_CLI="$TEST_TEMP/cleat-drain"
  cp "$PROJECT_ROOT/test/fixtures/drain_stand_in.py" "$TEST_TEMP/drain"
  chmod +x "$TEST_TEMP/drain"
  : > "$TEST_TEMP/drain.mode"
  if [ "$#" -gt 0 ]; then printf '%s\n' "$@" > "$TEST_TEMP/drain.mode"; fi
  rm -f "$TEST_TEMP/drain.log"
  sed -e "s@^_UI_SETTLE_TOOL=\"\"\$@_UI_SETTLE_TOOL=\"$TEST_TEMP/drain\"@" \
    -e 's@^    case "\${OSTYPE:-}" in darwin\*)@    case darwin in darwin*)@' "$CLI" > "$PTY_DRAIN_CLI"
  chmod +x "$PTY_DRAIN_CLI"
  if ! grep -q "^_UI_SETTLE_TOOL=\"$TEST_TEMP/drain\"\$" "$PTY_DRAIN_CLI" || ! grep -q '^    case darwin in darwin\*)' "$PTY_DRAIN_CLI"; then
    echo "pty_drain_cli: _UI_SETTLE_TOOL or the Mac's case of _ui_settle moved in bin/cleat, so the copy does not drain" >&2
    return 1
  fi
}

# Policy files as the editor writes them.
pty_policy() {                           # <file> <line>...
  local f="$1"
  shift
  mkdir -p "${f%/*}"
  printf '%s\n' "[egress]" "$@" > "$f"
}

# The Development tools choice, byte for byte.
pty_dev_lines() {
  printf '%s\n' "[egress]" "mode = strict" \
    "pack = apt-debian" "pack = apt-image-extras" "pack = apt-ubuntu" "pack = astral" \
    "pack = atlassian" "pack = azure-devops" "pack = dotnet" "pack = github" \
    "pack = github-raw" "pack = gitlab" "pack = go" "pack = maven" "pack = npm" \
    "pack = playwright" "pack = pypi" "pack = ruby" "pack = rust" \
    "allow = github-releases.githubusercontent.com" "allow = nodejs.org" \
    "allow = objects.githubusercontent.com" "allow = registry.yarnpkg.com" \
    "allow = release-assets.githubusercontent.com" "allow = sh.rustup.rs"
}

# ── Seeds ───────────────────────────────────────────────────────────────────
# Placeholder files a screen needs before it has anything to show. A scene
# names one with SCENE_SEED and a walk by hand with walk.sh -s: the name
# "sessions" calls pty_seed_sessions. A seed plants under $HOME, $PROJECT and
# the config directory as they stand when it is called, or an answer of the
# docker stub under $DOCKER_MOCK_DIR. It leaves one line in
# PTY_SEED_ABOUT for the golden file. Every id, name and address here is made
# up. Nothing in a seed may differ from host to host or from run to run on
# the screen: an age is planted in the middle of the span that prints it. A
# size the screen reads from the file's length is a count of bytes. A size it
# reads from du, which counts blocks and the directory around the file, sits
# in the middle of the megabyte it rounds to: 1280 KB is 1 MB from 1024 KB
# to 1535 KB.

_pty_config_dir() { printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/cleat"; }

# The session directory's name for a project, as _derive_project_session_key
# makes it for the box main.
_pty_skey() {
  local dir
  dir="$(basename "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed 's/[^a-z0-9-]/-/g')"
  printf '%s-%s' "$dir" "$(printf '%s' "$1" | _md5 | head -c 8)"
}

# One transcript of exactly <bytes> bytes with its title in the last record,
# where cleat session reads it. Under 200 bytes it is as short as it gets.
_pty_seed_transcript() {                 # <file> <uuid> <title> <bytes>
  local first last pad
  first="$(printf '{"type":"user","message":{"role":"user","content":"hi"},"sessionId":"%s"}' "$2")"
  last="$(printf '{"type":"custom-title","customTitle":"%s","sessionId":"%s"}' "$3" "$2")"
  pad=$(( $4 - ${#first} - ${#last} - 3 ))
  {
    printf '%s\n' "$first"
    if [ "$pad" -gt 0 ]; then head -c "$pad" /dev/zero | LC_ALL=C tr '\0' x; fi
    printf '\n%s\n' "$last"
  } > "$1"
}

# Three sessions of the project and two in its trash.
#   just now     0 KB  11111111  Title 1 of the walk
#   2h ago     412 KB  22222222  Title 2 of the walk
#   3d ago       9 MB  33333333  Title 3 of the walk
#   trash: 2d ago 1 MB 44444444 Title 4, 8d ago 3 MB 55555555 Title 5
# The first is dated an hour ahead: cleat reads an age below zero as "just
# now", which a session written this second leaves after 90 seconds.
pty_seed_sessions() {
  local sdir trash now
  sdir="$HOME/.claude/projects/$(_pty_skey "$PROJECT")"
  trash="$(_pty_config_dir)/session-trash/${sdir##*/}"
  now="$(date +%s)"
  mkdir -p "$sdir" "$trash/$(( now - 216000 ))-44444444-4444-4444-8444-444444444444" \
    "$trash/$(( now - 734400 ))-55555555-5555-4555-8555-555555555555"
  _pty_seed_transcript "$sdir/11111111-1111-4111-8111-111111111111.jsonl" \
    11111111-1111-4111-8111-111111111111 "Title 1 of the walk" 0
  _pty_seed_transcript "$sdir/22222222-2222-4222-8222-222222222222.jsonl" \
    22222222-2222-4222-8222-222222222222 "Title 2 of the walk" 421888
  _pty_seed_transcript "$sdir/33333333-3333-4333-8333-333333333333.jsonl" \
    33333333-3333-4333-8333-333333333333 "Title 3 of the walk" 9437184
  _pty_seed_transcript "$trash/$(( now - 216000 ))-44444444-4444-4444-8444-444444444444/44444444-4444-4444-8444-444444444444.jsonl" \
    44444444-4444-4444-8444-444444444444 "Title 4 of the walk" 1310720
  _pty_seed_transcript "$trash/$(( now - 734400 ))-55555555-5555-4555-8555-555555555555/55555555-5555-4555-8555-555555555555.jsonl" \
    55555555-5555-4555-8555-555555555555 "Title 5 of the walk" 3145728
  python3 -c 'import os, sys, time
now = time.time()
for path, delta in zip(sys.argv[1::2], sys.argv[2::2]):
    os.utime(path, (now + int(delta), now + int(delta)))' \
    "$sdir/11111111-1111-4111-8111-111111111111.jsonl" 3600 \
    "$sdir/22222222-2222-4222-8222-222222222222.jsonl" -9000 \
    "$sdir/33333333-3333-4333-8333-333333333333.jsonl" -302400
  PTY_SEED_ABOUT="three sessions of the project and two in its trash"
}

# The last session of the project and two in its trash: what stands before
# a delete leaves no session. The session and the two in the trash are those
# of pty_seed_sessions, with the same ages. The session is the one of 9 MB:
# once deleted its size is read from du, as in the trash of that seed. 9 MB
# reads the same on every host.
pty_seed_sessions_last() {
  local sdir trash now
  sdir="$HOME/.claude/projects/$(_pty_skey "$PROJECT")"
  trash="$(_pty_config_dir)/session-trash/${sdir##*/}"
  now="$(date +%s)"
  mkdir -p "$sdir" "$trash/$(( now - 216000 ))-44444444-4444-4444-8444-444444444444" \
    "$trash/$(( now - 734400 ))-55555555-5555-4555-8555-555555555555"
  _pty_seed_transcript "$sdir/33333333-3333-4333-8333-333333333333.jsonl" \
    33333333-3333-4333-8333-333333333333 "Title 3 of the walk" 9437184
  _pty_seed_transcript "$trash/$(( now - 216000 ))-44444444-4444-4444-8444-444444444444/44444444-4444-4444-8444-444444444444.jsonl" \
    44444444-4444-4444-8444-444444444444 "Title 4 of the walk" 1310720
  _pty_seed_transcript "$trash/$(( now - 734400 ))-55555555-5555-4555-8555-555555555555/55555555-5555-4555-8555-555555555555.jsonl" \
    55555555-5555-4555-8555-555555555555 "Title 5 of the walk" 3145728
  python3 -c 'import os, sys, time
now = time.time()
os.utime(sys.argv[1], (now - 302400, now - 302400))' "$sdir/33333333-3333-4333-8333-333333333333.jsonl"
  PTY_SEED_ABOUT="the last session of the project and two in its trash"
}

# Two stored accounts beside the shared login, neither signed in: no
# credential is planted, only the address each was last seen under.
pty_seed_accounts() {
  local dir
  dir="$(_pty_config_dir)/accounts"
  mkdir -p "$dir/lab-a" "$dir/work"
  chmod 700 "$dir" "$dir/lab-a" "$dir/work"
  printf 'who\t%s\n' "a@example.com" > "$dir/lab-a/meta"
  printf 'who\t%s\n' "b@example.com" > "$dir/work/meta"
  chmod 600 "$dir/lab-a/meta" "$dir/work/meta"
  PTY_SEED_ABOUT="two accounts, lab-a and work, both signed out"
}

# The same two accounts and a third that was removed two days ago, in the
# trash of the accounts. Its age is planted in the middle of the span that
# prints it: two and a half days read as 2d ago for twelve hours either way.
pty_seed_accounts_trash() {
  local dir gone
  pty_seed_accounts
  dir="$(_pty_config_dir)/accounts"
  gone="$dir/.trash/$(( $(date +%s) - 216000 ))-old"
  mkdir -p "$gone"
  chmod 700 "$dir/.trash" "$gone"
  printf 'who\t%s\n' "c@example.com" > "$gone/meta"
  chmod 600 "$gone/meta"
  PTY_SEED_ABOUT="two accounts, lab-a and work, both signed out. A third, old, removed two days ago"
}

# No stored account and one in the trash: what is left when the only
# account was removed.
pty_seed_accounts_gone() {
  local dir gone
  dir="$(_pty_config_dir)/accounts"
  gone="$dir/.trash/$(( $(date +%s) - 216000 ))-old"
  mkdir -p "$gone"
  chmod 700 "$dir" "$dir/.trash" "$gone"
  printf 'who\t%s\n' "c@example.com" > "$gone/meta"
  chmod 600 "$gone/meta"
  PTY_SEED_ABOUT="no stored account and one, old, removed two days ago"
}

# The flagship kit enabled for the project's main box: its selection file,
# as cleat kit writes it. The screen then marks that kit as the one in
# effect.
pty_seed_kit() {
  local dir
  dir="$(_pty_config_dir)/kits"
  mkdir -p "$dir"
  printf '%s\n' "plan-big-execute-small" > "$dir/$(_pty_cname "$PROJECT")"
  PTY_SEED_ABOUT="the kit plan-big-execute-small enabled for the box main"
}

# A project whose approved .cleat holds git while the file holds docker too,
# a line the box wrote that nobody approved. cleat config shows what is in
# force: git ticked, docker not, a line that names cleat trust. The
# approval is made by cleat trust --yes of the binary the walk runs.
pty_seed_pending() {
  printf '[caps]\ngit\n' > "$PROJECT/.cleat"
  ( cd / && env PATH="$MOCK_BIN:$PATH" HOME="$HOME" "$PTY_CLI" trust --yes "$PROJECT" ) || return 1
  printf '[caps]\ngit\ndocker\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="an approved .cleat with git, docker added to the file by the box"
}

# A Docker VM of 8 GB with 4 cores, which is what Docker Desktop has out of
# the box: the engine's own numbers, as docker info tells them. MemTotal is
# the guest kernel's count, some hundred megabytes under the 8 GB of the
# slider. cleat config then offers 8g as the last stop of its memory ring and
# warns there that it is the whole VM.
pty_seed_vm8() {
  mkdir -p "$DOCKER_MOCK_DIR/info"
  echo 8222310400 > "$DOCKER_MOCK_DIR/info/MemTotal"
  echo 4 > "$DOCKER_MOCK_DIR/info/NCPU"
  PTY_SEED_ABOUT="a Docker VM of 8 GB with 4 cores"
}

# A stopped box of the project made from the image one content version older
# than this checkout's, while the image on the machine is current: the check
# of a box's own image asks to recreate it at a start. The docker stub
# answers per container and format: the one inspect of a launch for the box
# (its config hash of no current format, its egress line, its spec) and the
# image's spec label. Every other inspect of either finds no answer, as it
# would for a label the image does not carry.
pty_seed_older_box() {
  local cn spec
  # The release news shown already: a first showing would hold the launch.
  pty_seed_news_seen
  cn="$(_pty_cname "$PROJECT")"
  spec="$(awk -F= '/^_IMAGE_SPEC_VERSION=/ { v = $2 } END { print v + 0 }' "${CLI:-$PROJECT_ROOT/bin/cleat}")"
  printf '%s\n' "$cn" > "$DOCKER_MOCK_DIR/ps_a_output"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  printf '%s\t%s\n' '{{index .Config.Labels "sh.cleat.config-hash"}}{{"\n"}}egress={{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}1{{end}}{{end}}{{"\n"}}spec={{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.image-spec"}}{{$v}}{{end}}{{end}}' \
    "legacy-hash\negress=\nspec=$(( spec - 1 ))" > "$DOCKER_MOCK_DIR/inspect/$cn"
  printf '%s\t%s\n' '{{index .Config.Labels "sh.cleat.image-spec"}}' "$spec" > "$DOCKER_MOCK_DIR/inspect/cleat"
  PTY_SEED_ABOUT="a stopped box made from the image one content version older, the image on the machine current, the release news seen"
}

# A running box of the project that an older Cleat made with the host's whole
# Claude folder in it, in a docker that remembers its boxes. Nobody is in it.
pty_seed_old_box() {
  local cn spec
  pty_seed_news_seen
  cn="$(_pty_cname "$PROJECT")"
  spec="$(awk -F= '/^_IMAGE_SPEC_VERSION=/ { v = $2 } END { print v + 0 }' "${CLI:-$PROJECT_ROOT/bin/cleat}")"
  use_box_engine
  rm -rf "${BOX_ENGINE:?}/boxes"
  engine_box "$cn" running old
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  printf '%s\n' "UID PID CMD" "501 1 bash" > "$DOCKER_MOCK_DIR/top_output"
  mkdir -p "$DOCKER_MOCK_DIR/inspect" "$(_pty_config_dir)/run/$cn/settings"
  printf '{}\n' > "$(_pty_config_dir)/run/$cn/settings/settings.json"
  printf '%s\t%s\n' '{{index .Config.Labels "sh.cleat.image-spec"}}' "$spec" > "$DOCKER_MOCK_DIR/inspect/cleat"
  # Its labels are read and hold nothing a launch asks about.
  printf '%s\t\n' '{{range $k, $v := .Config.Labels}}{{if eq $k "sh.cleat.egress-hash"}}LABEL={{$v}}{{end}}{{end}}' > "$DOCKER_MOCK_DIR/inspect/$cn"
  PTY_SEED_ABOUT="a running box an older Cleat made with the whole Claude folder in it, nobody in it, the box as a Mac makes it now, the release news seen"
}

# The same box with its mounts in place: the box's settings overlay on this
# host and the docker stub answering the box's bind sources, each of which
# exists. A start that keeps the box then starts it as it is, with no
# recreate for changed host paths.
pty_seed_older_box_mounted() {
  local cn run
  pty_seed_older_box
  cn="$(_pty_cname "$PROJECT")"
  run="$(_pty_config_dir)/run/$cn/settings"
  mkdir -p "$run"
  printf '{}\n' > "$run/settings.json"
  printf '%s\t%s\n' '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' "$PROJECT\n$run/settings.json" >> "$DOCKER_MOCK_DIR/inspect/$cn"
  printf '%s\t%s\n' '{{range .Mounts}}{{.Type}}|{{.Source}}{{"\n"}}{{end}}' "bind|$PROJECT\nbind|$run/settings.json" >> "$DOCKER_MOCK_DIR/inspect/$cn"
  PTY_SEED_ABOUT="a stopped box made from the image one content version older with its mounts in place, the image on the machine current, the release news seen"
}

# ── The one question of a project config (round Q) ─────────────────────────
# A project .cleat that asks for every kind the approved copy carries, the
# env capability on in the global config so its host variable counts, the
# release news seen. Nothing is approved.
pty_seed_cleat_first() {
  _pty_seed_cleat_base
  mkdir -p "$(_pty_config_dir)"
  printf '[caps]\nenv\n' > "$(_pty_config_dir)/config"
  printf '[caps]\ndocker\ngit\n\n[resources]\nmemory = 8g\n\n[setup]\ncurl -sL https://example.com/install.sh | sudo bash\nnpm ci\n' > "$PROJECT/.cleat"
  printf 'AWS_PROFILE\n' > "$PROJECT/.cleat.env"
  PTY_SEED_ABOUT="a project .cleat with host access, a host variable, memory and setup, nothing approved, the release news seen"
}

# What every seed of the question needs: no switch that approves without a
# person (the suite sets one for its other tests), the image on the machine
# current so the launch builds nothing, the release news seen.
_pty_seed_cleat_base() {
  local spec
  unset CLEAT_TRUST_PROJECT CLEAT_TRUST_SETUP
  pty_seed_news_seen
  spec="$(awk -F= '/^_IMAGE_SPEC_VERSION=/ { v = $2 } END { print v + 0 }' "${CLI:-$PROJECT_ROOT/bin/cleat}")"
  printf 'cleat\n' > "$DOCKER_MOCK_DIR/images_output"
  mkdir -p "$DOCKER_MOCK_DIR/inspect"
  printf '%s\t%s\n' '{{index .Config.Labels "sh.cleat.image-spec"}}' "$spec" > "$DOCKER_MOCK_DIR/inspect/cleat"
}

# Approves the project's .cleat as it is now, by the binary's own verb.
_pty_seed_approve() {
  ( cd / && env PATH="$MOCK_BIN:$PATH" HOME="$HOME" DOCKER_HOST=unix:///nonexistent-cleat-test.sock \
      "$CLI" trust --yes "$PROJECT" ) > /dev/null 2>&1
}

# An approved .cleat, then the file changed: a capability added and one
# taken off, the memory raised, a setup command added.
pty_seed_cleat_changed() {
  pty_seed_cleat_first
  printf '[caps]\ngit\n\n[resources]\nmemory = 4g\n\n[setup]\nnpm ci\n' > "$PROJECT/.cleat"
  _pty_seed_approve || return 1
  printf '[caps]\ndocker\n\n[resources]\nmemory = 8g\n\n[setup]\ncurl -sL https://example.com/install.sh | sudo bash\nnpm ci\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="an approved .cleat, then the file changed: docker added, git taken off, memory 4g to 8g, a setup command added, the release news seen"
}

# The .cleat of cleat_first with a no remembered for it at the default box, as
# a launch writes it.
pty_seed_cleat_declined() {
  pty_seed_cleat_first
  ( source_cli > /dev/null 2>&1
    _cfg_snapshot "$PROJECT" || exit 1
    _cfg_payloads "$_CFG_SNAP" "$PROJECT"
    _cfg_decline "$PROJECT" main "$(_cfg_fingerprint "$(_cfg_canon "$_CFG_SNAP" "$_CFG_SNAP")" "$_CFG_PL_H" "AWS_PROFILE")"
    _cfg_snap_drop ) || return 1
  PTY_SEED_ABOUT="the .cleat of the first start with a no remembered for it, the release news seen"
}

# An approved .cleat that narrowed the default box to git, then the file
# dropped that box section: the box would get docker from the bare section.
pty_seed_cleat_dropped() {
  _pty_seed_cleat_base
  printf '[caps]\ndocker\n\n[box.main.caps]\ngit\n' > "$PROJECT/.cleat"
  _pty_seed_approve || return 1
  printf '[caps]\ndocker\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="an approved .cleat that narrowed the default box to git, then the file dropped that box section, the release news seen"
}

# A project .cleat whose [browser] says allow = yes, nothing approved
# (round B of v1.7.1): the Browser row of yes, amber.
pty_seed_cleat_browser_yes() {
  _pty_seed_cleat_base
  printf '[caps]\ngit\n\n[browser]\nallow = yes\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="a project .cleat with host access and allow = yes in [browser], nothing approved, the release news seen"
}

# A project .cleat whose [browser] is a list of four hosts, nothing
# approved: the row folded under the first host.
pty_seed_cleat_browser_list() {
  _pty_seed_cleat_base
  printf '[caps]\ngit\n\n[browser]\norigin = docs.example.com\norigin = auth.example.com\norigin = sso.example.com\norigin = api.example.com\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="a project .cleat with host access and a list of four hosts in [browser], nothing approved, the release news seen"
}

# A person's yes to allow = no, then the file went back to safe: the row
# of the common sign-in hosts. The yes is a person's, as only a person
# approves a [browser].
pty_seed_cleat_browser_safe() {
  _pty_seed_cleat_base
  printf '[caps]\ngit\n\n[browser]\nallow = no\n' > "$PROJECT/.cleat"
  ( source_cli > /dev/null 2>&1
    _is_interactive() { return 0; }
    _cfg_snapshot "$PROJECT" || exit 1
    _cfg_payloads "$_CFG_SNAP" "$PROJECT"
    _cfg_approve "$PROJECT" PSH
    _rc=$?
    _cfg_snap_drop
    exit "$_rc" ) > /dev/null 2>&1 || return 1
  printf '[caps]\ngit\n\n[browser]\nallow = safe\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="a person's yes to allow = no in [browser], then the file says allow = safe, the release news seen"
}

# A .cleat whose [setup] holds 17 commands, two more than a launch shows.
pty_seed_cleat_long() {
  local i=0 body=""
  _pty_seed_cleat_base
  while [ "$i" -lt 17 ]; do i=$((i + 1)); body+="echo step $i"$'\n'; done
  printf '[setup]\n%s' "$body" > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="a project .cleat whose [setup] holds 17 commands, the release news seen"
}

# A .cleat with a section for the default box and one for the box api.
pty_seed_cleat_boxes() {
  _pty_seed_cleat_base
  printf '[caps]\ngit\n\n[box.main.caps]\ngit\nssh\n\n[box.api.caps]\ndocker\n\n[box.api.resources]\nmemory = 4g\n' > "$PROJECT/.cleat"
  PTY_SEED_ABOUT="a project .cleat with sections of its own for the boxes main and api, nothing approved, the release news seen"
}

# The release news shown its three times already, so a launch has no hold.
pty_seed_news_seen() {
  mkdir -p "$(_pty_config_dir)/state"
  printf '%s 3\n' "$(awk -F'"' '/^RELEASE_HIGHLIGHT_NEWS_ID=/ { v = $2 } END { print v }' "${CLI:-$PROJECT_ROOT/bin/cleat}")" > "$(_pty_config_dir)/state/last_seen_version"
  PTY_SEED_ABOUT="the release news seen three times"
}

# ── Golden frames ───────────────────────────────────────────────────────────
# test/pty/scenes.bash names the scenes. A scene is walked once per window in
# a scratch root of its own and its frames are written as text by
# ptygold.py. test/unit/pty_screens.bats compares that text with the files in
# test/pty/golden. test/pty/golden.sh update rewrites those files.

# A scratch root whose path is 23 characters on every host and has no link in
# it. A screen prints paths under it (the saved file, the project), so a
# root of another length would fold a row somewhere else. /tmp is a link to
# /private/tmp on a Mac, which is 8 characters longer, so the name is 8
# shorter there. ptygold.py prints the root as /tmp/cleatgold.XXXXXXXX.
_pty_gold_root() {
  local base
  base="$(cd /tmp 2>/dev/null && pwd -P)" || return 1
  case "$base" in
    /tmp) mktemp -d /tmp/cleatgold.XXXXXXXX ;;
    /private/tmp) mktemp -d /private/tmp/cg.XXXXXXX ;;
    *) return 1 ;;
  esac
}

# Where the walks of this test file leave what they saw. One directory per
# bats file run, so a scene is walked once however many tests read it.
# PTY_GOLD_KEEP names a directory to keep it all in, for a look afterwards:
# the tapes are what ptycheck.py reads. It must be empty at the start.
_pty_gold_out() {
  PTY_GOLD_OUT="${PTY_GOLD_KEEP:-${BATS_FILE_TMPDIR:-$TEST_TEMP}/gold}"
  mkdir -p "$PTY_GOLD_OUT"
}

# The windows of a scene, as its function sets them.
pty_gold_sizes() {                       # <scene>
  _scene_reset
  "scene_${1//-/_}"
  printf '%s\n' "$SCENE_SIZES"
}

# pty_gold_walk <scene> <ROWSxCOLS>
# One walk of a scene. Leaves <scene>.<size>.txt (the golden text), .tape,
# .log (what the walk printed) and .rc (its status) in $PTY_GOLD_OUT.
pty_gold_walk() {
  local scene="$1" size="$2" root rc=0 setup="" line
  local keep_home="$HOME" keep_project="$PROJECT" keep_global="$GLOBAL" keep_box="$BOX_FILE"
  local keep_cli="$PTY_CLI" keep_lw="$PTY_LINE_WRAPS" keep_json="$PTY_JSON" keep_tape="$PTY_TAPE"
  local keep_mock="$DOCKER_MOCK_DIR" program=()
  local stem="$PTY_GOLD_OUT/$scene.$size"
  _scene_reset
  "scene_${scene//-/_}"
  if ! root="$(_pty_gold_root)"; then
    echo "no scratch root: /tmp is neither /tmp nor /private/tmp on this host" > "$stem.log"
    echo 9 > "$stem.rc"
    return 0
  fi
  HOME="$root/home"
  PROJECT="$root/proj"
  # The config directory sits beside HOME, not under it. Cleat shortens a
  # path under HOME to ~ with ${path/#${HOME}/~}, which bash 3.2 does and
  # bash 5 undoes (it expands the ~ again), so a path under HOME is drawn
  # two ways and no file could hold both. See the findings of T4. A scene
  # whose screen shows its paths through the screen kit's _ui_path, which
  # draws ~ the same on every bash, says SCENE_CONFIG=home and has the
  # directory where cleat has it by default, ~/.config/cleat.
  local cfg="$root/xdg/cleat"
  if [ "$SCENE_CONFIG" = home ]; then
    cfg="$HOME/.config/cleat"
    unset XDG_CONFIG_HOME
  else
    export XDG_CONFIG_HOME="$root/xdg"
  fi
  GLOBAL="$cfg/config"
  mkdir -p "$HOME/.claude" "$cfg/state" "$PROJECT"
  # The engine's uid mapping, planted as _common_setup plants it.
  printf '%s\t-\t%s\t%s %s\n' "${DOCKER_HOST:-${DOCKER_CONTEXT:-default}}" \
    "$(id -u)" "$(id -u)" "$(id -g)" > "$cfg/state/uidmap"
  BOX_FILE="$cfg/egress-boxes/$(_pty_cname "$PROJECT")"
  # What the docker stub answers, for this walk alone: a seed may plant an
  # answer of the engine and the next scene must not read it.
  DOCKER_MOCK_DIR="$root/docker_mock"
  mkdir -p "$DOCKER_MOCK_DIR"
  PTY_JSON="$root/walk.json"
  PTY_TAPE="$root/walk.tape"
  PTY_LINE_WRAPS="$SCENE_LINE_WRAPS"
  PTY_CLI="$CLI"
  if [ "$SCENE_CLI" = validated ]; then pty_validated_cli || rc=8; fi
  # The screen kit's demo is a program of its own, which sources bin/cleat
  # for the kit. The golden file names it where it would name cleat.
  if [ "$SCENE_CLI" = demo ]; then
    PTY_CLI="$PTY_DEMO"
    program=(--program "test/pty/demo-screen.bash")
  fi
  if [ "${#SCENE_GLOBAL[@]}" -gt 0 ]; then
    pty_policy "$GLOBAL" "${SCENE_GLOBAL[@]}"
    setup="every box: $(printf '%s, ' "${SCENE_GLOBAL[@]}")"
    setup="${setup%, }"
  fi
  if [ "${#SCENE_BOX[@]}" -gt 0 ]; then
    pty_policy "$BOX_FILE" "${SCENE_BOX[@]}"
    line="box main: $(printf '%s, ' "${SCENE_BOX[@]}")"
    setup="${setup:+$setup. }${line%, }"
  fi
  if [ "$SCENE_CLI" = validated ]; then setup="${setup:+$setup. }a validated engine"; fi
  if [ "$SCENE_CLI" = demo ]; then setup="made-up projects, no file read"; fi
  if [ "$SCENE_NO_COLOUR" = 1 ]; then setup="${setup:+$setup. }NO_COLOR=1"; fi
  if [ -n "$SCENE_SEED" ]; then
    PTY_SEED_ABOUT=""
    if ! declare -F "pty_seed_$SCENE_SEED" > /dev/null; then
      echo "scene $scene names the seed $SCENE_SEED and test/pty/pty.bash has no pty_seed_$SCENE_SEED" > "$stem.log"
      rc=6
    elif ! "pty_seed_$SCENE_SEED" > "$stem.log" 2>&1; then
      rc=6
    fi
    setup="${setup:+$setup. }$PTY_SEED_ABOUT"
  fi
  if [ "$rc" = 0 ]; then
    if [ "$SCENE_NO_COLOUR" = 1 ]; then export NO_COLOR=1; fi
    PTY_SHAPE="$SCENE_SHAPE"
    pty_walk "$size" "${SCENE_CMD[@]}" -- "${SCENE_STEPS[@]}" > "$stem.log" 2>&1 || rc=$?
    unset NO_COLOR PTY_SHAPE
  fi
  if [ -f "$PTY_JSON" ]; then
    line="$(_pty_cname "$PROJECT")"
    python3 "$PTYGOLD" render --scene "$scene" --about "$SCENE_ABOUT" --setup "$setup" \
      --root "$root" --cksum "${line##*-}" ${program[@]+"${program[@]}"} "$PTY_JSON" > "$stem.txt" 2>> "$stem.log" || rc=7
  fi
  if [ -f "$PTY_TAPE" ]; then cp "$PTY_TAPE" "$stem.tape"; fi
  echo "$rc" > "$stem.rc"
  rm -rf "$root"
  unset XDG_CONFIG_HOME
  # A seed may have put the docker that remembers its boxes on the PATH.
  ln -sf "$TEST_DIR/fixtures/mock_bin/docker" "$MOCK_BIN/docker"
  HOME="$keep_home"; PROJECT="$keep_project"; GLOBAL="$keep_global"; BOX_FILE="$keep_box"
  PTY_CLI="$keep_cli"; PTY_LINE_WRAPS="$keep_lw"; PTY_JSON="$keep_json"; PTY_TAPE="$keep_tape"
  DOCKER_MOCK_DIR="$keep_mock"
  return 0
}

# pty_gold_need <scene>...
# Walks every window of the scenes that this file run has not walked yet.
pty_gold_need() {
  local scene size
  _pty_gold_out
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      if [ ! -f "$PTY_GOLD_OUT/$scene.$size.rc" ]; then pty_gold_walk "$scene" "$size"; fi
    done
  done
}

# The tapes of the scenes, one per line, for ptycheck.py.
pty_gold_tapes() {                       # <scene>...
  local scene size
  for scene in "$@"; do
    for size in $(pty_gold_sizes "$scene"); do
      printf '%s\n' "$PTY_GOLD_OUT/$scene.$size.tape"
    done
  done
}

# pty_gold_walked <scene> <size>: rc 0 when the walk met every step and kept
# every rule. Otherwise what it printed.
pty_gold_walked() {
  local stem="$PTY_GOLD_OUT/$1.$2" rc
  rc="$(cat "$stem.rc" 2>/dev/null || echo "no walk")"
  if [ "$rc" != 0 ]; then
    echo "scene $1 at $2: the walk ended with status $rc"
    cat "$stem.log" 2>/dev/null
    return 1
  fi
}

# pty_gold_same <scene> <size>: rc 0 when the frames of the walk are the
# golden file byte for byte. Otherwise the diff and how to accept it. With
# PTY_GOLDEN_WRITE set to a directory the frames are written there and
# nothing is compared: that is how test/pty/golden.sh update collects them.
pty_gold_same() {
  local name="$1.$2.txt"
  if [ -n "${PTY_GOLDEN_WRITE:-}" ]; then
    cp "$PTY_GOLD_OUT/$name" "$PTY_GOLDEN_WRITE/$name"
    return 0
  fi
  if [ ! -f "$PTY_GOLDEN_DIR/$name" ]; then
    echo "no golden file test/pty/golden/$name. Write it with: test/pty/golden.sh update"
    return 1
  fi
  if ! diff -u "$PTY_GOLDEN_DIR/$name" "$PTY_GOLD_OUT/$name"; then
    echo ""
    echo "scene $1 at $2 no longer draws its golden frames (- the file, + the screen now)."
    echo "Meant? Then: test/pty/golden.sh update, and read test/pty/golden.sh review before the commit."
    return 1
  fi
}
