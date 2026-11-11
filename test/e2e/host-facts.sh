#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/host-facts.sh: the facts of this machine that go into the egress
# validation record, read by a script so nobody opens Docker Desktop's
# Settings window to copy them down.
#
#   ./test/e2e/host-facts.sh [--tsv <file>] [--no-docker] [--measure <image>]
#
# It prints the host OS, the Docker Desktop version, the virtual machine
# manager, the file sharing implementation and the shared directories. It
# reads and never writes. --no-docker asks the daemon nothing, so the app's
# version is all it knows of the engine. With --measure it also starts one
# container of the named image for a second, with no network, to read what
# the VM itself says about a shared folder. Without it nothing is started.
#
# Where each fact comes from is printed beside it. A fact that could not be
# read is the word unknown and is never guessed: the record must not carry a
# value that no file and no engine gave. A missing file is never an error.
#
# UNVERIFIED: NEVER RUN ON macOS. What each reading rests on:
#   the file    ~/Library/Group Containers/group.com.docker/settings-store.json
#               is named by Docker's settings page and read by bin/cleat
#               (_docker_desktop_settings_file). settings.json beside it is
#               the older name: bin/cleat says so, no Docker page read for
#               this script does. The older file spells its keys with a small
#               first letter, so every key is matched in any case
#   documented  UseVirtualizationFrameworkVirtioFS and UseGrpcfuse are in
#               Docker's settings reference, which also says VirtioFS wins
#               when both are true. Docker's settings page says VirtioFS
#               needs the Apple Virtualization framework or Docker VMM
#   GUESSED     UseVirtualizationFramework (on neither page, taken from the
#               two keys that carry it as a prefix), UseLibkrun as the key of
#               Docker VMM (no source at all) and FilesharingDirectories (no
#               source. The reference names filesharingAllowedDirectories,
#               which may be another list). The words for a Mac with neither
#               framework key (QEMU, HyperKit, osxfs) are guesses too
#   version     /Applications/Docker.app/Contents/Info.plist through
#               `defaults read`, never checked on a Mac
# So the row "vm manager" may be WRONG on a Mac, not only unknown: if
# UseLibkrun is not the key of Docker VMM, such a Mac reads as the Apple
# Virtualization framework. The row "related keys" prints every key that
# names a VM manager as it is written, and --measure reads the file sharing
# kind from the VM itself. Trust those two over the rows above them until a
# Mac run has compared this output with Settings once (General for the
# virtual machine manager and the file sharing choice, Resources for the
# shared folders).
#
# Written for bash 3.2 and BSD coreutils. No jq, no python.
# ─────────────────────────────────────────────────────────────────────────────
set -u

say() { printf '%s\n' "$*"; }
die() { printf 'host-facts: %s\n' "$*" >&2; exit 2; }

OPT_TSV="" OPT_MEASURE="" OPT_NO_DOCKER=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tsv) [ $# -ge 2 ] || die "--tsv needs a file"; OPT_TSV="$2"; shift ;;
    --measure) [ $# -ge 2 ] || die "--measure needs an image name"; OPT_MEASURE="$2"; shift ;;
    --no-docker) OPT_NO_DOCKER=1 ;;
    --help|-h) awk 'NR >= 2 { print } NR > 2 && /^# ──/ { exit }' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

# Docker Desktop's own settings directory. The override is for the tests.
DD_DIR="${CLEAT_FACTS_DD_DIR:-${HOME:-}/Library/Group Containers/group.com.docker}"
DD_APP="${CLEAT_FACTS_DD_APP:-/Applications/Docker.app}"

# A path under HOME with HOME written as a tilde, so the record names no user.
# Spelled with a case and a prefix strip: bash 3.2 cannot parse a default
# value with a slash inside a pattern substitution.
FACTS_HOME="${HOME:-/nonexistent}"
tilde() {                                # <path>
  case "$1" in
    "$FACTS_HOME"|"$FACTS_HOME"/*) printf '~%s' "${1#"$FACTS_HOME"}" ;;
    *) printf '%s' "$1" ;;
  esac
}

FACTS=""
fact() {                                 # <name> <value> <where it was read>
  printf '  %-16s %s\n' "$1" "$2"
  printf '  %-16s   read from: %s\n' "" "$3"
  FACTS="$FACTS$1	$2	$3
"
}

# The value of one true or false key, whatever its capitals. The newer
# settings-store.json writes its keys with a capital first letter and the
# older settings.json with a small one. bin/cleat reads both the same way.
# Empty when the key is not there.
dd_bool() {                              # <file> <key in lower case>
  LC_ALL=C grep -iEo "\"$2\"[[:space:]]*:[[:space:]]*(true|false)" "$1" 2>/dev/null \
    | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sed 's/.*:[[:space:]]*//' | tail -n 1
}

# The strings of one array key, one a line.
dd_list() {                              # <file> <key in lower case>
  LC_ALL=C awk -v want="\"$2\"" '
    { all = all $0 " " }
    END {
      low = tolower(all)
      at = index(low, want)
      if (at == 0) exit
      rest = substr(all, at + length(want))
      open = index(rest, "[")
      shut = index(rest, "]")
      if (open == 0 || shut == 0 || shut < open) exit
      body = substr(rest, open + 1, shut - open - 1)
      n = split(body, part, "\"")
      for (i = 2; i <= n; i += 2) print part[i]
    }' "$1" 2>/dev/null
}

# Every key of the file that could name a VM manager or a file sharing kind,
# with its value. Printed raw, so a key this script does not know still
# reaches the record.
dd_related() {                           # <file>
  LC_ALL=C grep -iEo '"[A-Za-z]*(virtual|vmm|krun|qemu|hyperkit|grpcfuse|virtiofs|rosetta)[A-Za-z]*"[[:space:]]*:[[:space:]]*(true|false|"[^"]*"|[0-9]+)' "$1" 2>/dev/null \
    | LC_ALL=C sed 's/[[:space:]]*:[[:space:]]*/=/' | LC_ALL=C tr -d '"' | LC_ALL=C sort | tr '\n' ' '
}

say "Host facts for the validation record"

# ── The host ─────────────────────────────────────────────────────────────────
os="$(uname -s 2>/dev/null || true)"
arch="$(uname -m 2>/dev/null || true)"
if [ "$os" = Darwin ] && command -v sw_vers >/dev/null 2>&1; then
  fact "host" "macOS $(sw_vers -productVersion 2>/dev/null) ($arch)" "sw_vers, uname -m"
else
  fact "host" "$os ($arch)" "uname"
fi
fact "bash" "$(/bin/bash -c 'printf %s "$BASH_VERSION"' 2>/dev/null || true) at /bin/bash, $(bash -c 'printf %s "$BASH_VERSION"' 2>/dev/null || true) first on PATH" "the two shells themselves"

# ── Docker Desktop's version ─────────────────────────────────────────────────
engine=""
if [ "$OPT_NO_DOCKER" = 0 ] && command -v docker >/dev/null 2>&1; then
  engine="$(docker version --format '{{.Server.Platform.Name}}' 2>/dev/null || true)"
fi
app=""
if [ -f "$DD_APP/Contents/Info.plist" ] && command -v defaults >/dev/null 2>&1; then
  app="$(defaults read "$DD_APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)"
  build="$(defaults read "$DD_APP/Contents/Info" CFBundleVersion 2>/dev/null || true)"
  [ -n "$app" ] && [ -n "$build" ] && app="$app ($build)"
fi
if [ -n "$engine" ]; then
  fact "engine" "$engine" "docker version, the engine that is running"
elif [ "$OPT_NO_DOCKER" = 1 ]; then
  fact "engine" "unknown" "the daemon was not asked (--no-docker)"
else
  fact "engine" "unknown" "docker did not answer"
fi
if [ -z "$app" ]; then
  fact "docker desktop" "unknown" "no $DD_APP/Contents/Info.plist that defaults can read"
else
  fact "docker desktop" "$app" "$DD_APP/Contents/Info.plist, the app that is installed"
  case "$engine" in
    *"$app"*|"") ;;
    *) say "  ! the installed app and the running engine name different versions. Docker Desktop was updated and not restarted, or another engine answers." ;;
  esac
fi

# ── Its settings file ────────────────────────────────────────────────────────
settings=""
for f in "$DD_DIR/settings-store.json" "$DD_DIR/settings.json"; do
  if [ -r "$f" ]; then settings="$f"; break; fi
done
shown="$(tilde "$settings")"

if [ -z "$settings" ]; then
  fact "vm manager" "unknown" "no settings-store.json or settings.json under $(tilde "$DD_DIR")"
  fact "file sharing" "unknown" "the same"
else
  vf="$(dd_bool "$settings" usevirtualizationframework)"
  krun="$(dd_bool "$settings" uselibkrun)"
  vfs="$(dd_bool "$settings" usevirtualizationframeworkvirtiofs)"
  grpc="$(dd_bool "$settings" usegrpcfuse)"
  related="$(dd_related "$settings")"

  if [ "$krun" = true ]; then vmm="Docker VMM"
  elif [ "$vf" = true ]; then vmm="Apple Virtualization framework"
  elif [ "$vf" = false ]; then vmm="not the Apple Virtualization framework (QEMU or HyperKit, by the age of the app)"
  else vmm="unknown"
  fi
  fact "vm manager" "$vmm" "$shown: UseVirtualizationFramework=${vf:-absent} UseLibkrun=${krun:-absent}"
  if [ "$vmm" != unknown ]; then
    say "  ! the VM manager is read from two keys that Docker's pages do not name. Check it once against Settings, General."
  fi

  # Docker's reference: when both are true VirtioFS wins. VirtioFS needs the
  # Apple Virtualization framework or Docker VMM under it.
  if [ "$vfs" = true ] && { [ "$vf" = true ] || [ "$krun" = true ]; }; then share="VirtioFS"
  elif [ "$grpc" = true ]; then share="gRPC FUSE"
  elif [ "$vfs" = false ] && [ "$grpc" = false ]; then share="osxfs (legacy)"
  else share="unknown"
  fi
  fact "file sharing" "$share" "$shown: UseVirtualizationFrameworkVirtioFS=${vfs:-absent} UseGrpcfuse=${grpc:-absent}"

  dirs="$(dd_list "$settings" filesharingdirectories | while IFS= read -r d; do tilde "$d"; printf ' '; done)"
  if [ -n "$dirs" ]; then
    fact "shared folders" "${dirs% }" "$shown: FilesharingDirectories"
  else
    fact "shared folders" "unknown" "$shown has no FilesharingDirectories list. Docker's default is /Users /Volumes /private /tmp /var/folders"
  fi
  [ -n "$related" ] && fact "related keys" "${related% }" "$shown, every key that names a VM manager or a file sharing kind"
fi

# ── What the VM itself says (optional, one container for a second) ───────────
# A settings file records what was asked for. The mount table of a container
# records what the VM does. A bind from the Mac reads as fakeowner (over
# virtiofs) or fuse.grpcfuse. A VM that shares by VirtioFS has virtio
# devices of type 26.
# The text runs in the container, so nothing in it is for this shell.
# shellcheck disable=SC2016
MEASURE_SH='
t="$(awk "\$5 == \"/facts-src\" { for (i = 1; i <= NF; i++) if (\$i == \"-\") { print \$(i + 1); exit } }" /proc/self/mountinfo)"
n=0
for d in /sys/bus/virtio/devices/*; do
  [ -r "$d/device" ] || continue
  [ "$(cat "$d/device")" = 0x001a ] && n=$((n + 1))
done
echo "bind_fstype=${t:-none}"
echo "virtiofs_devices=$n"
'
if [ -n "$OPT_MEASURE" ]; then
  [ "$OPT_NO_DOCKER" = 0 ] || die "--measure starts a container, so it cannot go with --no-docker"
  command -v docker >/dev/null 2>&1 || die "--measure needs docker"
  docker image inspect "$OPT_MEASURE" >/dev/null 2>&1 || die "--measure: no image named $OPT_MEASURE. Nothing is pulled for this."
  src="${CLEAT_E2E_ROOT:-${HOME:-}/.cleat-e2e}"
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    die "--measure: $src is not a plain directory. Run the harness once first, or set CLEAT_E2E_ROOT."
  fi
  name="cleat-e2e-facts-$$"
  got="$(docker run --rm --name "$name" --network none --entrypoint sh \
    --mount "type=bind,source=$src,target=/facts-src,readonly" "$OPT_MEASURE" -c "$MEASURE_SH" 2>/dev/null)" || got=""
  docker rm -f "$name" >/dev/null 2>&1 || true
  fst="$(printf '%s\n' "$got" | sed -n 's/^bind_fstype=//p')"
  nfs="$(printf '%s\n' "$got" | sed -n 's/^virtiofs_devices=//p')"
  if [ -z "$fst" ]; then
    fact "measured" "unknown" "a container of $OPT_MEASURE did not answer"
  else
    case "$fst" in
      fakeowner|virtiofs) word="VirtioFS" ;;
      fuse.grpcfuse) word="gRPC FUSE" ;;
      fuse.osxfs|osxfs) word="osxfs" ;;
      *) word="a kind this script does not know" ;;
    esac
    fact "measured" "$word (the bind reads as $fst, $nfs virtio file system devices)" "the mount table of a container of $OPT_MEASURE"
    case "${share:-}" in
      "unknown"|"") ;;
      "$word"*) ;;
      *) say "  ! the settings file says ${share} and the VM says $word. The record takes the VM's word. Restart Docker Desktop if the setting was just changed." ;;
    esac
  fi
fi

if [ -n "$OPT_TSV" ]; then
  printf '%s' "$FACTS" > "$OPT_TSV" || die "cannot write $OPT_TSV"
fi
exit 0
