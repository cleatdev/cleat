#!/usr/bin/env bats
# ─────────────────────────────────────────────────────────────────────────────
# Native ctrl+v image paste: the in-box shim.
#
# The shim runs INSIDE the box, not in the CLI, so per rule 7 these tests
# execute the emitted script directly with its three absolute paths rewritten
# into $TEST_TEMP. The original is never modified.
#
# The contract it must satisfy is Claude Code's, extracted verbatim from the
# 2.1.227 bundle:
#   checkImage: xclip -selection clipboard -t TARGETS -o | grep -E "image/(png|jpeg|jpg|gif|webp|bmp)"
#   saveImage:  xclip -selection clipboard -t image/png -o > FILE
# ─────────────────────────────────────────────────────────────────────────────

load "../setup"

setup() {
  _common_setup
  source_cli

  CLIPDIR="$TEST_TEMP/cleat-clip"
  BOXDIR="$HOME/.cleat-clipimg"
  REALXC="$TEST_TEMP/real-xclip"
  mkdir -p "$CLIPDIR"

  # A stand-in for the copy shim, so delegation is observable.
  cat > "$REALXC" << EOF
#!/bin/sh
echo "DELEGATED:\$*" >> "$TEST_TEMP/delegated"
exit 0
EOF
  chmod +x "$REALXC"

  SHIM="$TEST_TEMP/xclip"
  _clipimg_emit "$SHIM"
  # Rewrite the three absolute paths. HOME is already sandboxed by _common_setup,
  # so $D lands inside the test dir on its own.
  sed -i.bak \
    -e "s@^REQ=.*@REQ=$CLIPDIR/.image-req@" \
    -e "s@^LOCK=.*@LOCK=$CLIPDIR/.image-lock@" \
    -e "s@^REAL=.*@REAL=$REALXC@" \
    "$SHIM"
  rm -f "$SHIM.bak"
  chmod +x "$SHIM"
}

teardown() { _common_teardown; }

# A host that answers one request: consume the marker, deliver, signal done.
_fake_host() {
  local payload="$1"
  (
    local i=0
    while [ ! -e "$CLIPDIR/.image-req" ]; do
      i=$((i + 1)); [ "$i" -gt 60 ] && exit 0
      sleep 0.05
    done
    rm -f "$CLIPDIR/.image-req"
    mkdir -p "$BOXDIR"
    if [ -n "$payload" ]; then printf '%s' "$payload" > "$BOXDIR/in.png"; else : > "$BOXDIR/in.png"; fi
    : > "$BOXDIR/in.done"
  ) &
}

# ── delegation: everything that is not an image read behaves as before ──────

@test "clipimg shim: copy mode delegates to the real shim" {
  echo hi | "$SHIM" -selection clipboard
  run cat "$TEST_TEMP/delegated"
  assert_output --partial "DELEGATED:-selection clipboard"
}

@test "clipimg shim: a bare -o text read delegates, it never asks the host" {
  run "$SHIM" -o
  assert_success
  [ -s "$TEST_TEMP/delegated" ] || { echo "text read did not delegate"; return 1; }
  [ ! -e "$CLIPDIR/.image-req" ] || { echo "a text read raised an image request"; return 1; }
}

@test "clipimg shim: an explicit text target delegates and asks nothing" {
  run "$SHIM" -selection clipboard -t text/plain -o
  assert_success
  [ ! -e "$CLIPDIR/.image-req" ] || { echo "text/plain raised an image request"; return 1; }
}

# ── the check leg ───────────────────────────────────────────────────────────

@test "clipimg shim: with no host listening it gives up instead of hanging" {
  # The single most important property: a shim that blocks forever hangs the
  # paste for the life of the session. Nothing consumes the marker here.
  local start end
  start="$(date +%s)"
  run "$SHIM" -selection clipboard -t TARGETS -o
  end="$(date +%s)"
  assert_failure
  assert_output ""
  [ $((end - start)) -le 4 ] || { echo "took $((end - start))s, should give up in ~1.2s"; return 1; }
  # And it tidies up, so the next press is not blocked by its own lock.
  [ ! -e "$CLIPDIR/.image-req" ]  || { echo "left its request behind"; return 1; }
  [ ! -e "$CLIPDIR/.image-lock" ] || { echo "left its lock behind"; return 1; }
}

@test "clipimg shim: a served image makes the check leg report image/png" {
  _fake_host "PNGBYTES"
  run "$SHIM" -selection clipboard -t TARGETS -o
  assert_success
  # Claude Code greps this output for image/(png|jpeg|...), so the exact token
  # matters more than anything else the shim prints.
  assert_output "image/png"
  run bash -c "printf '%s' \"\$(cat '$BOXDIR/cache.png' 2>/dev/null)\""
  assert_output "PNGBYTES"
}

@test "clipimg shim: the host's empty answer is a miss, not an empty attachment" {
  _fake_host ""
  run "$SHIM" -selection clipboard -t TARGETS -o
  assert_failure
  assert_output ""
}

# ── the save leg ────────────────────────────────────────────────────────────

@test "clipimg shim: the save leg emits the cached bytes and consumes them" {
  mkdir -p "$BOXDIR"
  printf 'REALPNGDATA' > "$BOXDIR/cache.png"
  run "$SHIM" -selection clipboard -t image/png -o
  assert_success
  assert_output "REALPNGDATA"
  # Consume-on-read: a second save must not re-attach the same image.
  [ ! -e "$BOXDIR/cache.png" ] || { echo "cache survived the save leg"; return 1; }
  run "$SHIM" -selection clipboard -t image/png -o
  assert_failure
  assert_output ""
}

@test "clipimg shim: the save leg fails when nothing was cached" {
  run "$SHIM" -selection clipboard -t image/png -o
  assert_failure
  assert_output ""
}

@test "clipimg shim: a stale cache cannot survive into the next check" {
  # Every check leg clears the cache first, so an abandoned delivery from an
  # earlier press can never be attached later.
  mkdir -p "$BOXDIR"
  printf 'STALE' > "$BOXDIR/cache.png"
  run "$SHIM" -selection clipboard -t TARGETS -o
  assert_failure
  [ ! -e "$BOXDIR/cache.png" ] || { echo "stale cache survived a failed check"; return 1; }
}

# ── argument spellings ──────────────────────────────────────────────────────

@test "clipimg shim: every output spelling reaches the image path" {
  # xclip accepts -o, -out, -output and the double-dash forms. Missing one
  # would send that spelling to the real shim and silently break the paste.
  local spelling
  for spelling in -o -out -output --out --output; do
    rm -f "$CLIPDIR/.image-req" "$BOXDIR/cache.png"
    rm -rf "$CLIPDIR/.image-lock"
    mkdir -p "$BOXDIR"
    printf 'X' > "$BOXDIR/cache.png"
    run "$SHIM" -selection clipboard -t image/png "$spelling"
    assert_success
    assert_output "X"
  done
}

@test "clipimg shim: the joined -timage/png spelling is understood" {
  mkdir -p "$BOXDIR"
  printf 'JOINED' > "$BOXDIR/cache.png"
  run "$SHIM" -selection clipboard -timage/png -o
  assert_success
  assert_output "JOINED"
}

@test "clipimg shim: -target is a target flag, not an output flag" {
  mkdir -p "$BOXDIR"
  printf 'Y' > "$BOXDIR/cache.png"
  run "$SHIM" -selection clipboard -target image/png -o
  assert_success
  assert_output "Y"
}

# ── the host side: serve and watcher ────────────────────────────────────────
#
# A capturing docker fake, so the tests can inspect the exact bytes that would
# reach the box. The real docker stub only records argv, and serve deletes its
# staging file, so neither alone can prove what was delivered.
_use_capturing_docker() {
  mkdir -p "$TEST_TEMP/bin" "$TEST_TEMP/captured"
  cat > "$TEST_TEMP/bin/docker" << EOF
#!/bin/sh
echo "\$@" >> "$TEST_TEMP/docker-argv"
if [ "\$1" = "cp" ]; then
  dest="\$3"; name="\${dest##*/}"
  cp "\$2" "$TEST_TEMP/captured/\$name" 2>/dev/null
fi
# The exec that takes a picture in: exec -i -u coder BOX /bin/sh -c TEXT sh DIR
# BYTES. The real text runs, on the folder of the test in place of the box's.
if [ "\$1 \$2" = "exec -i" ]; then
  shift 7
  exec /bin/sh -c "\$1" sh "$TEST_TEMP/captured" "\$4"
fi
exit 0
EOF
  chmod +x "$TEST_TEMP/bin/docker"
  export PATH="$TEST_TEMP/bin:$PATH"
}

@test "clipimg serve: a valid image is delivered as in.png then in.done" {
  _use_capturing_docker
  _host_clip_read_image() { printf '\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDRpix' > "$1"; return 0; }
  _clipimg_serve "abox" "$TEST_TEMP/stage"

  run bash -c "printf '%s' \"\$(cat '$TEST_TEMP/captured/in.png')\""
  assert_output --partial "IHDRpix"
  [ -e "$TEST_TEMP/captured/in.done" ] || { echo "no in.done delivered"; return 1; }
  # One call of the engine, as the box's own user, with the folder of the box
  # and the 19 bytes that were sent. No copy.
  run grep -cE '^(exec|cp) ' "$TEST_TEMP/docker-argv"
  assert_output "1"
  run grep -c '^exec -i -u coder abox /bin/sh -c ' "$TEST_TEMP/docker-argv"
  assert_output "1"
  run tail -n 1 "$TEST_TEMP/docker-argv"
  assert_output --regexp ' sh /home/coder/[.]cleat-clipimg 19$'
}

@test "clipimg serve: no image still answers, with an EMPTY in.png" {
  # The always-answer property. Without it the shim waits out its full timeout
  # on every text paste. The box reads an empty in.png as a miss.
  _use_capturing_docker
  _host_clip_read_image() { return 1; }
  _clipimg_serve "abox" "$TEST_TEMP/stage"

  [ -e "$TEST_TEMP/captured/in.png" ]  || { echo "serve did not answer at all"; return 1; }
  [ -e "$TEST_TEMP/captured/in.done" ] || { echo "no in.done on the miss path"; return 1; }
  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "miss delivered non-empty bytes"; return 1; }
}

@test "clipimg serve: a non-image payload is refused as a miss" {
  # The reader returned 0 but produced junk. The magic-byte gate must collapse
  # it to empty, exactly as cleat paste does, so text-shaped bytes can never
  # reach Claude Code as an image.
  _use_capturing_docker
  _host_clip_read_image() { printf 'this is not an image' > "$1"; return 0; }
  _clipimg_serve "abox" "$TEST_TEMP/stage"

  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "a non-image was delivered"; return 1; }
}

@test "clipimg serve: an over-cap image is refused as a miss" {
  _use_capturing_docker
  _host_clip_read_image() {
    { printf '\x89PNG\r\n\x1a\n'; dd if=/dev/zero bs=1024 count=11000 2>/dev/null; } > "$1"
    return 0
  }
  _clipimg_serve "abox" "$TEST_TEMP/stage"
  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "an over-cap image was delivered"; return 1; }
}

@test "clipimg watcher: consumes the request marker and serves once" {
  _use_capturing_docker
  _host_clip_read_image() { printf '\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDRz' > "$1"; return 0; }

  _clipimg_watcher "$CLIPDIR" "abox" &
  local wpid=$!
  # The box's shim writes a contentless request into the shared dir.
  : > "$CLIPDIR/.image-req"
  # Give the 250 ms poll a couple of ticks plus the serve.
  local i=0
  while [ ! -e "$TEST_TEMP/captured/in.done" ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i+1)); done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true

  [ ! -e "$CLIPDIR/.image-req" ] || { echo "watcher never consumed the request"; return 1; }
  run bash -c "printf '%s' \"\$(cat '$TEST_TEMP/captured/in.png')\""
  assert_output --partial "IHDRz"
}

@test "clipimg watcher: never reads the request file's content" {
  # The request is a signal, not a message. If the watcher ever read it, a box
  # could smuggle a target or a path through it. Plant hostile content and prove
  # the served image comes only from the host reader, never from the request.
  _use_capturing_docker
  _host_clip_read_image() { printf '\x89PNG\r\n\x1a\nFROMHOST' > "$1"; return 0; }

  _clipimg_watcher "$CLIPDIR" "abox" &
  local wpid=$!
  printf 'text/plain\n/etc/passwd\n' > "$CLIPDIR/.image-req"
  local i=0
  while [ ! -e "$TEST_TEMP/captured/in.done" ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i+1)); done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true

  run bash -c "cat '$TEST_TEMP/captured/in.png'"
  assert_output --partial "FROMHOST"
  refute_output --partial "passwd"
}

# ── the shim drop ───────────────────────────────────────────────────────────

@test "clipimg drop: copies the shim to .local/bin ahead of the real xclip" {
  _use_capturing_docker
  _clipimg_drop_shim "abox"
  run cat "$TEST_TEMP/docker-argv"
  assert_output --partial "cp"
  assert_output --partial "abox:/home/coder/.local/bin/xclip"
  # What landed is really our shim.
  run cat "$TEST_TEMP/captured/xclip"
  assert_output --partial "cleat-shim v1"
}

@test "clipimg remove: only deletes a file carrying our marker" {
  # The removal must never delete a user's own xclip at that path. It is guarded
  # by the marker, run inside the box, so here we just prove the guard is in the
  # command rather than an unconditional rm.
  mkdir -p "$TEST_TEMP/bin"
  cat > "$TEST_TEMP/bin/docker" << EOF
#!/bin/sh
echo "\$@" >> "$TEST_TEMP/docker-argv"
exit 0
EOF
  chmod +x "$TEST_TEMP/bin/docker"
  export PATH="$TEST_TEMP/bin:$PATH"

  _clipimg_remove_shim "abox"
  run cat "$TEST_TEMP/docker-argv"
  assert_output --partial "cleat-shim v1"
  refute_output --regexp 'rm -f "?/home/coder/.local/bin/xclip"?$'
}

# ── the lock wedge (2.1): trap + host sweep ─────────────────────────────────

@test "clipimg shim: a signal mid-paste releases the lock, the next paste works" {
  # No fake host, so the check leg blocks in its poll loops holding the lock.
  # Without the trap, a kill here strands the lock DIRECTORY and every later
  # paste fails the mkdir forever. The wedge is the same class as .host-ready.
  "$SHIM" -selection clipboard -t TARGETS -o >/dev/null 2>&1 &
  local spid=$!
  local i=0
  while [ ! -e "$CLIPDIR/.image-lock" ] && [ "$i" -lt 60 ]; do sleep 0.05; i=$((i+1)); done
  [ -e "$CLIPDIR/.image-lock" ] || { echo "shim never took the lock"; return 1; }
  kill -TERM "$spid"
  wait "$spid" 2>/dev/null || true
  [ ! -e "$CLIPDIR/.image-lock" ] || { echo "TERM stranded the lock, paste is now wedged"; return 1; }
  # Not wedged: a fresh paste still works.
  _fake_host "AFTERKILL"
  run "$SHIM" -selection clipboard -t TARGETS -o
  assert_success
  assert_output "image/png"
}

@test "clipimg watcher: sweeps a stale lock a killed shim left across sessions" {
  # SIGKILL cannot be trapped, so a lock can outlive its shim and persist on the
  # shared mount. The watcher must clear an aged one before the first paste.
  mkdir "$CLIPDIR/.image-lock"
  touch -t 202001010000 "$CLIPDIR/.image-lock"
  _clipimg_watcher "$CLIPDIR" "abox" >/dev/null 2>&1 &
  local wpid=$!
  local i=0
  while [ -d "$CLIPDIR/.image-lock" ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i+1)); done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ ! -d "$CLIPDIR/.image-lock" ] || { echo "stale lock not swept, paste stays wedged"; return 1; }
}

@test "clipimg watcher: never sweeps a fresh (live) lock" {
  # A live shim holds the lock for up to ~4s. Sweeping a fresh one would yank it
  # from a running paste. Only an aged lock is orphaned.
  mkdir "$CLIPDIR/.image-lock"
  _clipimg_watcher "$CLIPDIR" "abox" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ -d "$CLIPDIR/.image-lock" ] || { echo "swept a live lock"; return 1; }
  rmdir "$CLIPDIR/.image-lock" 2>/dev/null || true
}

# ── bounded host read (2.2) ─────────────────────────────────────────────────

@test "clipimg serve: a slow host read is bounded and answered as a miss" {
  # An unbounded read can outlive the requesting shim's window, and its late
  # delivery would then be attached by the NEXT paste as a stale wrong image.
  _use_capturing_docker
  _host_clip_read_image() { sleep 6; printf 'LATEBYTES' > "$1"; return 0; }
  local start end
  start="$(date +%s)"
  _clipimg_serve "abox" "$TEST_TEMP/stage"
  end="$(date +%s)"
  # Bounded ~1.6s. Unbounded would wait the full 6s, so 4 separates them cleanly.
  [ $((end - start)) -le 4 ] || { echo "serve took $((end-start))s, the read was not bounded"; return 1; }
  # Killed mid-read means an empty (miss) delivery, never the late bytes.
  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "delivered late bytes instead of a miss"; return 1; }
}

# ── clear-after-lock (2.3) ──────────────────────────────────────────────────

@test "clipimg shim: a press that loses the lock does not delete the winner's in.png" {
  # Winner state: lock held, in.png delivered, in.done not yet. A losing second
  # press must fail the mkdir lock and exit WITHOUT clearing the slot. With the
  # clear above the lock (the old order), the loser wiped the winner's in.png.
  mkdir "$CLIPDIR/.image-lock"
  mkdir -p "$BOXDIR"
  printf 'WINNER' > "$BOXDIR/in.png"
  run "$SHIM" -selection clipboard -t TARGETS -o
  assert_failure
  run cat "$BOXDIR/in.png"
  assert_output "WINNER"
  rmdir "$CLIPDIR/.image-lock" 2>/dev/null || true
}

# ── atomic claim (2.4) ──────────────────────────────────────────────────────

@test "clipimg watcher: claims the request by rename and leaves no residue" {
  # The consume is an atomic mv, not test-then-rm, so two watchers on one box
  # cannot both serve one request. This proves the claim path consumes the
  # request and cleans up its .claimed rename.
  _use_capturing_docker
  _host_clip_read_image() { printf '\x89PNG\r\n\x1a\nB' > "$1"; return 0; }
  : > "$CLIPDIR/.image-req"
  _clipimg_watcher "$CLIPDIR" "abox" >/dev/null 2>&1 &
  local wpid=$!
  local i=0
  while [ ! -e "$TEST_TEMP/captured/in.done" ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i+1)); done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  [ ! -e "$CLIPDIR/.image-req" ]         || { echo "request not consumed"; return 1; }
  [ ! -e "$CLIPDIR/.image-req.claimed" ] || { echo "claim residue left behind"; return 1; }
  # The claim is made in the host-only claim dir and removed there too.
  run find "$(dirname "$CLIPDIR")/clipclaim" -name '.image-req.*'
  assert_output ""
}

# ── Host-side image watcher ─────────────────────────────────────────────────
# This loop polls four times a second for the life of every session, so an
# unguarded claim forked `mv` on every idle tick. The symlink guards below
# protect paths the box can plant into, since the clip dir is mounted rw.

@test "clipimg watcher: an idle tick never forks an mv" {
  local dir="$TEST_TEMP/cw"; mkdir -p "$dir"
  local calls="$TEST_TEMP/mv-calls"
  mv() { echo call >> "$calls"; command mv "$@"; }
  _clipimg_serve() { :; }
  _clipimg_watcher "$dir" "mybox" >/dev/null 2>&1 &
  local wpid=$!
  sleep 1.5                                   # several idle ticks
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ ! -s "$calls" ] || {
    echo "an idle watcher forked mv $(wc -l < "$calls") times"; return 1; }
}

@test "clipimg watcher: a present request is still claimed" {
  local dir="$TEST_TEMP/cw2"; mkdir -p "$dir"
  _clipimg_serve() { touch "$TEST_TEMP/served"; }
  _clipimg_watcher "$dir" "mybox" >/dev/null 2>&1 &
  local wpid=$!
  sleep 0.5
  touch "$dir/.image-req"
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -f "$TEST_TEMP/served" ] && break
    sleep 0.3
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ -f "$TEST_TEMP/served" ] || { echo "the guard swallowed a real request"; return 1; }
  [ ! -e "$dir/.image-req" ] || { echo "the request was not consumed"; return 1; }
}

@test "clipimg watcher: a symlinked image lock is dropped, not followed" {
  # `[ -d ]` DEREFERENCES, so a link to a directory aimed the rmdir at that
  # directory, and a link to anything else latched image paste off forever
  # because every later mkdir kept failing.
  local dir="$TEST_TEMP/cw3"; mkdir -p "$dir"
  mkdir -p "$TEST_TEMP/precious-dir"
  ln -s "$TEST_TEMP/precious-dir" "$dir/.image-lock"
  _clipimg_serve() { :; }
  _clipimg_watcher "$dir" "mybox" >/dev/null 2>&1 &
  local wpid=$!
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ ! -L "$dir/.image-lock" ] && break
    sleep 0.3
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ ! -L "$dir/.image-lock" ] || { echo "the planted symlink survived"; return 1; }
  [ -d "$TEST_TEMP/precious-dir" ] || { echo "the rmdir followed the link"; return 1; }
}

@test "clipimg watcher: a regular file planted as the image lock is swept" {
  # The lock's only legitimate shape is a directory the shim mkdirs. A file
  # there makes every later mkdir fail and latches image paste off.
  local dir="$TEST_TEMP/cw4"; mkdir -p "$dir"
  : > "$dir/.image-lock"
  _clipimg_serve() { :; }
  _clipimg_watcher "$dir" "mybox" >/dev/null 2>&1 &
  local wpid=$!
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ ! -e "$dir/.image-lock" ] && break
    sleep 0.3
  done
  kill "$wpid" 2>/dev/null || true; wait "$wpid" 2>/dev/null || true
  [ ! -e "$dir/.image-lock" ] || { echo "a planted file at the lock path survived"; return 1; }
}

# ── The request rate cap ────────────────────────────────────────────────────
# Every request is a host pasteboard read, and the watcher polls four times a
# second, so a box looping on requests drove that read at will. A per-minute
# ledger outside the bind mount bounds it.

# Send one request and wait for its answer. Prints nothing, returns once
# in.done arrived.
_imgreq_once() {
  rm -f "$TEST_TEMP/captured/in.done" "$TEST_TEMP/captured/in.png"
  : > "$CLIPDIR/.image-req"
  local i=0
  while [ ! -e "$TEST_TEMP/captured/in.done" ] && [ "$i" -lt 40 ]; do sleep 0.1; i=$((i+1)); done
}

@test "clipimg read: osascript gets the locale of the user for the picture and for the TIFF behind it" {
  utf8_type
  local how
  _is_macos() { return 0; }
  for how in LANG LC_ALL; do
    # It leaves the picture empty, so the read asks for the TIFF too.
    locale_teller "$TEST_TEMP/$how/bin/osascript" "$TEST_TEMP/$how/told" "exit 0"
    run eval 'PATH="$TEST_TEMP/$how/bin:$PATH"; user_locale_start "$how"; _host_clip_read_image "$TEST_TEMP/$how/picture"'
    assert_failure
    run cat "$TEST_TEMP/$how/told"
    assert_output "$how=$UTF8_TYPE
---
$how=$UTF8_TYPE
---"
  done
}

@test "image request: the thirteenth request in a minute is refused" {
  _use_capturing_docker
  _host_clip_read_image() { echo read >> "$TEST_TEMP/reads"; printf '\x89PNG\r\n\x1a\nIMG' > "$1"; return 0; }
  _clipimg_watcher "$CLIPDIR" "abox" > "$TEST_TEMP/wlog" 2>&1 &
  local wpid=$! n
  for n in 1 2 3 4 5 6 7 8 9 10 11 12 13; do _imgreq_once; done
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  # Twelve reads of the pasteboard and no thirteenth, or the cap would count
  # while the read still happened.
  run grep -c read "$TEST_TEMP/reads"
  assert_output "12"
  # The thirteenth was still answered, as a miss, so the shim never hangs.
  [ -e "$TEST_TEMP/captured/in.done" ] || { echo "the refused request got no answer"; return 1; }
  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "the refused request got an image"; return 1; }
  run _maybe_report_capped_images "$TEST_TEMP/wlog" 0
  assert_output --regexp 'Did not paste .*1.* image into the box'
  assert_output --partial "12 a minute"
}

@test "image request: the ledger lives outside the bind mount" {
  _use_capturing_docker
  _host_clip_read_image() { printf '\x89PNG\r\n\x1a\nIMG' > "$1"; return 0; }
  _clipimg_watcher "$CLIPDIR" "abox" >/dev/null 2>&1 &
  local wpid=$!
  _imgreq_once
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  run grep -c . "$(dirname "$CLIPDIR")/clipclaim/.imgreq"
  assert_output "1"
  run find "$CLIPDIR" -name '.imgreq*'
  assert_output ""
}

@test "image request: a missing claim dir refuses the channel rather than running uncapped" {
  _use_capturing_docker
  _host_clip_read_image() { echo read >> "$TEST_TEMP/reads"; printf '\x89PNG\r\n\x1a\nIMG' > "$1"; return 0; }
  # A file where the claim dir goes, so it cannot be made outside the mount.
  : > "$(dirname "$CLIPDIR")/clipclaim"
  _clipimg_watcher "$CLIPDIR" "abox" >/dev/null 2>&1 &
  local wpid=$!
  _imgreq_once
  kill "$wpid" 2>/dev/null || true
  wait "$wpid" 2>/dev/null || true
  run test -e "$TEST_TEMP/reads"
  assert_failure
  [ -e "$TEST_TEMP/captured/in.done" ] || { echo "the request got no answer"; return 1; }
  [ ! -s "$TEST_TEMP/captured/in.png" ] || { echo "a refused channel delivered an image"; return 1; }
  run find "$CLIPDIR" -name '.imgreq*'
  assert_output ""
}

@test "image request: a refusal logged before this session is not reported" {
  printf '[clipimg-watcher 12:00:00] IMAGE-RATE-CAPPED limit=12/min\n' > "$TEST_TEMP/wlog"
  local off; off="$(wc -c < "$TEST_TEMP/wlog" | tr -d '[:space:]')"
  run _maybe_report_capped_images "$TEST_TEMP/wlog" "$off"
  assert_success
  assert_output ""
}

# ── The delivery by one exec ────────────────────────────────────────────────
#
# The program Cleat runs in the box runs here for real, by /bin/sh, on a folder
# of the test.
_put() { /bin/sh -c "$_CLIPIMG_PUT_SH" sh "$TEST_TEMP/box" "$1"; }

# The same in a box whose disk is full: a file can be made and holds nothing.
_put_disk_full() {
  (
    trap '' XFSZ
    ulimit -f 0 || exit 99
    _put "$1"
  )
}

# A docker that does what the lines in $1 say.
_use_docker_that() {
  mkdir -p "$TEST_TEMP/bin"
  printf '#!/bin/sh\n%s\n' "$1" > "$TEST_TEMP/bin/docker"
  chmod +x "$TEST_TEMP/bin/docker"
  export PATH="$TEST_TEMP/bin:$PATH"
}

# Wait for a command to say yes, for $1 tenths of a second at the most.
_ci_until() {
  local n="$1"
  shift
  while ! "$@"; do
    n=$((n - 1))
    [ "$n" -gt 0 ] || return 1
    sleep 0.1
  done
}

# End a process of this test by its id. Asks again, since a signal can be lost.
_ci_gone() { kill "$1" 2>/dev/null || return 0; return 1; }
_ci_end() {
  _ci_until 50 _ci_gone "$1" || kill -9 "$1" 2>/dev/null || true
  wait "$1" 2>/dev/null || true
}

_ci_png() { printf '\x89PNG\r\n\x1a\nIMG' > "$1"; }

# Bytes of a picture on their way lie in the box.
_put_bytes_there() {
  local f
  for f in "$TEST_TEMP/box/.in."* "$TEST_TEMP/box/in.png"; do
    if [ -s "$f" ]; then return 0; fi
  done
  return 1
}

@test "clipimg put: a picture whose sender was cut off is never answered" {
  mkdir "$TEST_TEMP/box"
  printf 'only a part' > "$TEST_TEMP/sent"
  run _put 100 < "$TEST_TEMP/sent"
  assert_failure 4
  run ls -A "$TEST_TEMP/box"
  assert_output ""
}

@test "clipimg put: the done mark comes behind a whole picture" {
  local pid rc=0 looked=no early
  mkdir "$TEST_TEMP/box"
  {
    printf 'first half '
    _ci_until 100 test -e "$TEST_TEMP/go" || true
    printf 'second half'
  } | ( umask 077; _put 22 ) &
  pid=$!
  # A look before the first bytes lie there proves nothing: the program may not
  # have started.
  if _ci_until 50 _put_bytes_there; then looked=yes; fi
  early="$(ls "$TEST_TEMP/box")"
  : > "$TEST_TEMP/go"
  wait "$pid" || rc=$?
  assert_equal "$looked" yes
  # Neither in.png nor in.done stood there while half of it was still to come.
  assert_equal "$early" ""
  assert_equal "$rc" 0
  run cat "$TEST_TEMP/box/in.png"
  assert_output "first half second half"
  run ls -A "$TEST_TEMP/box"
  assert_output "$(printf 'in.done\nin.png')"
  # The mode is the program's own and not that of the umask it was started under.
  run find "$TEST_TEMP/box/in.png" -perm 644
  assert_output "$TEST_TEMP/box/in.png"
}

@test "clipimg put: the picture is in place before the done mark is made" {
  local pid rpid rc=0 there=no
  mkdir "$TEST_TEMP/box"
  # A FIFO where the mark goes: the program stands there until somebody reads
  # it. By then the picture has to lie under its name, else the shim of a box
  # could see the mark and find no picture behind it.
  mkfifo "$TEST_TEMP/box/in.done"
  printf 'a whole picture' | _put 15 &
  pid=$!
  if _ci_until 50 test -s "$TEST_TEMP/box/in.png"; then there=yes; fi
  # One reader lets the program go on, whatever order it took. It is ended by
  # its id where the program never came to the mark.
  cat "$TEST_TEMP/box/in.done" > /dev/null &
  rpid=$!
  wait "$pid" || rc=$?
  _ci_end "$rpid"
  assert_equal "$there" yes
  assert_equal "$rc" 0
  run cat "$TEST_TEMP/box/in.png"
  assert_output "a whole picture"
}

@test "clipimg put: a picture the box could not keep is answered as a miss" {
  mkdir "$TEST_TEMP/box"
  printf 'an older paste' > "$TEST_TEMP/box/in.png"
  printf 'a picture' > "$TEST_TEMP/sent"
  run _put_disk_full 9 < "$TEST_TEMP/sent"
  assert_failure 3
  run ls -A "$TEST_TEMP/box"
  assert_output "in.done"
}

@test "clipimg watcher: a delivery that fails is logged and the watcher goes on" {
  local wpid n
  _use_docker_that 'exit 1'
  _host_clip_read_image() { _ci_png "$1"; }
  : > "$TEST_TEMP/wlog"
  _ci_failed_lines() { [ "$(grep -c 'why=' "$TEST_TEMP/wlog")" -ge "$1" ]; }
  ( set -euo pipefail; _clipimg_watcher "$CLIPDIR" "abox" ) > "$TEST_TEMP/wlog" 2>&1 &
  wpid=$!
  for n in 1 2; do
    : > "$CLIPDIR/.image-req"
    _ci_until 40 _ci_failed_lines "$n" || true
  done
  _ci_end "$wpid"
  run grep -cE '^\[clipimg-watcher [0-9]{2}:[0-9]{2}:[0-9]{2}\] paste missed why=exec-failed secs=[0-9]+$' "$TEST_TEMP/wlog"
  assert_output "2"
  run grep -cE 'paste (missed|slow)' "$TEST_TEMP/wlog"
  assert_output "2"
}

@test "clipimg serve: a box that holds the delivery is left after its bound" {
  local began="$SECONDS" took
  _use_docker_that 'exec sleep 20'
  _host_clip_read_image() { _ci_png "$1"; }
  run _clipimg_serve "abox" "$TEST_TEMP/stage"
  took=$((SECONDS - began))
  assert_success
  assert_output --partial "paste missed why=exec-timeout"
  run test "$took" -lt 10
  assert_success
}

# _ci_deliver STATUS WORD AGO: one delivery whose exec ends with STATUS, WORD
# from the host, the serve begun AGO seconds before. The clock stands still.
_ci_deliver() {
  _use_docker_that "exit $1"
  _ci_png "$TEST_TEMP/staged"
  unset SECONDS
  SECONDS=100
  _clipimg_deliver "abox" "$TEST_TEMP/staged" "$2" "$((100 - $3))"
}

# A serve whose read of the clipboard takes two seconds of the clock or more.
_ci_serve_late_read() {
  _use_docker_that 'exit 0'
  _host_clip_read_image() { _ci_png "$1"; exec sleep 0.5; }
  unset SECONDS
  SECONDS=100
  sleep() { SECONDS=$((SECONDS + 2)); command sleep "$@"; }
  _clipimg_serve "abox" "$TEST_TEMP/stage"
}

@test "clipimg deliver: the status of the exec picks the word in the log" {
  local head='^\[clipimg-watcher [0-9]{2}:[0-9]{2}:[0-9]{2}\] paste' row host
  for row in "3 box-refused" "4 exec-failed" "124 exec-timeout" "142 exec-timeout" "1 exec-failed"; do
    for host in "" no-image; do
      run _ci_deliver "${row%% *}" "$host" 1
      assert_success
      assert_output --regexp "$head missed why=${row#* } secs=1\$"
    done
  done
  run _ci_deliver 0 too-large 2
  assert_output --regexp "$head missed why=too-large secs=2\$"
  # Whole and on its way for two seconds: it may have come too late.
  run _ci_deliver 0 "" 2
  assert_output --regexp "$head slow why=slow secs=2\$"
  run _ci_deliver 0 "" 1
  assert_success
  assert_output ""
  # The time counts from the start of the serve and not from the exec.
  run _ci_serve_late_read
  assert_output --regexp "$head slow why=slow secs=[0-9]+\$"
  # A request over the cap has its own line and gets no second one.
  _use_docker_that 'exit 1'
  run _clipimg_deliver_miss "abox" "$TEST_TEMP/stage"
  assert_success
  assert_output ""
}

# ── What the host refuses and the lines that ended the watcher ──────────────

# _ci_strict FUNCTION...: a call under the options of the real binary, with what
# it says in $TEST_TEMP/slog. Never by run, which switches errexit off for all
# it calls. "came back" is the line behind the call.
_ci_strict() {
  local pid
  ( set -euo pipefail; "$@"; echo "came back" ) > "$TEST_TEMP/slog" 2>&1 &
  pid=$!
  wait "$pid" || true
}

# The lines of the log on a paste that missed or came late, without the clock.
_ci_pastes() { sed -nE 's/^\[clipimg-watcher [0-9:]{8}\] (paste (missed|slow) .*) secs=[0-9]+$/\1/p' "$TEST_TEMP/slog"; }

@test "clipimg serve: each refusal of the host says its cause in the log" {
  local cause
  _use_capturing_docker
  _CLIPIMG_MAX_BYTES=10
  _host_clip_read_image() {
    case "$cause" in
      too-large)    _ci_png "$1" ;;
      no-image)     return 1 ;;
      not-an-image) printf 'words' > "$1" ;;
      # Killed at the bound. The kill says that nobody was there.
      read-timeout) exec sleep 10 ;;
    esac
  }
  _ci_serve_kill_fails() {
    kill() { builtin kill "$@" || return 1; [ "$1" = "-0" ]; }
    _clipimg_serve "abox" "$TEST_TEMP/stage"
  }
  for cause in too-large no-image not-an-image read-timeout; do
    rm -f "$TEST_TEMP/captured/in.png" "$TEST_TEMP/captured/in.done"
    _ci_strict _ci_serve_kill_fails
    run _ci_pastes
    assert_output "paste missed why=$cause"
    run tail -n 1 "$TEST_TEMP/slog"
    assert_output "came back"
    # Answered, with an empty picture.
    run ls "$TEST_TEMP/captured"
    assert_output "$(printf 'in.done\nin.png')"
    run cat "$TEST_TEMP/captured/in.png"
    assert_output ""
  done
  # No folder to stage in: one line and no answer.
  rm -f "$TEST_TEMP/docker-argv"
  : > "$TEST_TEMP/no-folder"
  for cause in _clipimg_serve _clipimg_deliver_miss; do
    _ci_strict "$cause" "abox" "$TEST_TEMP/no-folder"
    run _ci_pastes
    assert_output "paste missed why=stage-failed"
  done
  run test -e "$TEST_TEMP/docker-argv"
  assert_failure
}

@test "clipimg serve: bytes that are no picture and cannot be emptied are never sent" {
  [ "$(id -u)" -ne 0 ] || skip "root writes anywhere"
  _use_capturing_docker
  _host_clip_read_image() { printf 'words' > "$1"; chmod 444 "$1"; }
  _ci_strict _clipimg_serve "abox" "$TEST_TEMP/stage"
  run test -e "$TEST_TEMP/docker-argv"
  assert_failure
  run ls -A "$TEST_TEMP/stage"
  assert_output ""
  run _ci_pastes
  assert_output "paste missed why=stage-failed"
  # The folder takes no change either, so the file cannot be removed.
  _host_clip_read_image() { printf 'words' > "$1"; chmod 444 "$1"; chmod 500 "${1%/*}"; }
  _ci_strict _clipimg_serve "abox" "$TEST_TEMP/stage"
  chmod 700 "$TEST_TEMP/stage"
  run test -e "$TEST_TEMP/docker-argv"
  assert_failure
  run _ci_pastes
  assert_output "paste missed why=stage-failed"
  run tail -n 1 "$TEST_TEMP/slog"
  assert_output "came back"
}

@test "clipimg serve: a stage folder that takes no file leaves the watcher alive" {
  [ "$(id -u)" -ne 0 ] || skip "root writes anywhere"
  local call
  _use_capturing_docker
  _host_clip_read_image() { return 1; }
  mkdir "$TEST_TEMP/stage"
  for call in _clipimg_serve _clipimg_deliver_miss; do
    chmod 500 "$TEST_TEMP/stage"
    _ci_strict "$call" "abox" "$TEST_TEMP/stage"
    chmod 700 "$TEST_TEMP/stage"
    run tail -n 1 "$TEST_TEMP/slog"
    assert_output "came back"
  done
}

# The watcher under the options of the real binary with its standard output
# closed, so no line of its log can be written. Leaves its id in _CI_WPID.
_ci_watch_no_log() {
  ( set -euo pipefail; _clipimg_watcher "$1" "abox" ) >&- 2>/dev/null &
  _CI_WPID=$!
}

# yes where the watcher still runs. Ends it.
_ci_alive_then_end() {
  _CI_ALIVE=no
  if kill -0 "$_CI_WPID" 2>/dev/null; then _CI_ALIVE=yes; fi
  _ci_end "$_CI_WPID"
}

@test "clipimg watcher: a log that cannot be written does not end it" {
  local i now
  _use_capturing_docker
  _host_clip_read_image() { _ci_png "$1"; }

  # The line on a claim folder that cannot be made.
  mkdir -p "$TEST_TEMP/one/clip"
  : > "$TEST_TEMP/one/clipclaim"
  _ci_watch_no_log "$TEST_TEMP/one/clip"
  : > "$TEST_TEMP/one/clip/.image-req"
  _ci_until 40 test -e "$TEST_TEMP/captured/in.done" || true
  _ci_alive_then_end
  assert_equal "$_CI_ALIVE" yes
  run ls "$TEST_TEMP/captured"
  assert_output "$(printf 'in.done\nin.png')"

  # The line on a request over the cap.
  rm -f "$TEST_TEMP/captured/in.png" "$TEST_TEMP/captured/in.done"
  mkdir -p "$TEST_TEMP/two/clip" "$TEST_TEMP/two/clipclaim"
  now="$(date +%s)"
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "$now"; done > "$TEST_TEMP/two/clipclaim/.imgreq"
  _ci_watch_no_log "$TEST_TEMP/two/clip"
  : > "$TEST_TEMP/two/clip/.image-req"
  _ci_until 40 test -e "$TEST_TEMP/captured/in.done" || true
  _ci_alive_then_end
  assert_equal "$_CI_ALIVE" yes
  run ls "$TEST_TEMP/captured"
  assert_output "$(printf 'in.done\nin.png')"

  # The line on a delivery that failed. The docker fails once and works then.
  rm -f "$TEST_TEMP/captured/in.png" "$TEST_TEMP/captured/in.done"
  mkdir -p "$TEST_TEMP/three/clip"
  mv "$TEST_TEMP/bin/docker" "$TEST_TEMP/bin/docker-works"
  _use_docker_that "[ -e '$TEST_TEMP/failed-once' ] || { : > '$TEST_TEMP/failed-once'; exit 1; }
exec '$TEST_TEMP/bin/docker-works' \"\$@\""
  _ci_watch_no_log "$TEST_TEMP/three/clip"
  : > "$TEST_TEMP/three/clip/.image-req"
  _ci_until 40 test -e "$TEST_TEMP/failed-once" || true
  : > "$TEST_TEMP/three/clip/.image-req"
  _ci_until 40 test -e "$TEST_TEMP/captured/in.done" || true
  _ci_alive_then_end
  assert_equal "$_CI_ALIVE" yes
  run cat "$TEST_TEMP/captured/in.png"
  assert_output --partial "IMG"
}

@test "clipimg watcher: each line of its log is written in a shell of its own" {
  # The bash of a Mac keeps the bytes of a write that failed, so a guard behind
  # the write is not enough there. No closed log shows that on Linux. So the
  # level of the shell that writes each line is held: one below its caller.
  local want=$((BASH_SUBSHELL + 2))
  echo() { builtin echo "$BASH_SUBSHELL" >> "$TEST_TEMP/levels"; builtin echo "$@"; }
  # Each watcher ends behind its one line: at the answer or at its first sleep.
  _clipimg_deliver_miss() { exit 0; }
  sleep() { exit 0; }
  _rate_ledger_take() { return 1; }
  mkdir -p "$TEST_TEMP/a/clip" "$TEST_TEMP/b/clip"
  # No claim folder can be made: the line of a session that is refused.
  : > "$TEST_TEMP/a/clipclaim"
  : > "$TEST_TEMP/a/clip/.image-req"
  ( _clipimg_watcher "$TEST_TEMP/a/clip" abox ) > /dev/null
  # A request over the cap: the capped line.
  : > "$TEST_TEMP/b/clip/.image-req"
  ( _clipimg_watcher "$TEST_TEMP/b/clip" abox ) > /dev/null
  # The line of a paste that missed.
  ( _clipimg_log missed exec-failed "$SECONDS" ) > /dev/null
  run cat "$TEST_TEMP/levels"
  assert_output "$(printf '%s\n' "$want" "$want" "$want")"
}
