#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# test/e2e/host-facts.sh: the facts of this machine that go into the egress
# validation record, read by a script so nobody opens Docker Desktop's
# Settings window to copy them down.
#
#   ./test/e2e/host-facts.sh [--tsv <file>] [--no-docker] [--measure <image>]
#
# It prints the host OS, the Docker Desktop version, the virtual machine
# manager, the file sharing implementation and how many folders are shared.
# It reads and never writes. --no-docker asks the daemon nothing, so the
# app's version is all it knows of the engine. With --measure it also starts
# one container of the named image for a second, with no network, to read
# what the VM itself says about a shared folder. Without it nothing is
# started.
#
# Where each fact comes from is printed beside it. A fact that could not be
# read is the word unknown and is never guessed: the record must not carry a
# value that no file and no engine gave. A missing file is never an error.
#
# WHAT IT NEVER PRINTS. The record is kept and may be published, so nothing
# of this machine goes into it that could name a person, a client or a
# computer: no folder, no path, no user name, no host name. Every value is
# one of three kinds:
#   - a word this script wrote itself (Apple Virtualization framework,
#     VirtioFS, unknown and their like)
#   - a count
#   - a version, only when it has the form of one. A text of any other
#     form is replaced by a fixed phrase and is not printed
# The shared folders are a count and whether they are Docker's default
# five. A settings key is named only when this script knows it and its value
# is one of four words: true, false, a-number, a-string. The others are
# counted and never named, with no switch: a name is text out of Docker
# Desktop's file and this script cannot know what it holds. Where there are
# such keys it prints the one command that shows their names, for you to run
# and read on your own terminal.
#
# UNVERIFIED ON macOS. It ran there once, in the quick check of 2026-11-22
# with the daemon not asked, on Docker Desktop 4.97.0. The version of the
# app was read from the app bundle. The file settings-store.json was there.
# In it this script found none of the four keys read below, no list of shared
# folders under the name looked for and no key that RELATED_KEYS matches. It
# finds a key by a plain value: true or false for the four, a text or a
# number as well for the others. So that run read
# neither the VM manager nor the file sharing kind and settled none of the
# guesses below: it did not show under which names that version keeps the
# two and no name is guessed here. What each reading rests on:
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
#               `defaults read`, which gave a version and its build number
#               in that one run
# So the row "vm manager" may be WRONG on a Mac, not only unknown: if
# UseLibkrun is not the key of Docker VMM, such a Mac reads as the Apple
# Virtualization framework. The row "related keys" prints the keys this
# script knows as they are written and counts the others that name a VM
# manager (the command it prints then names them). --measure reads the file sharing kind
# from the VM itself. Trust those two over the rows above them until a Mac
# run has compared this output with Settings once (General for the virtual
# machine manager and the file sharing choice, Resources for the shared
# folders).
#
# Written for bash 3.2 and BSD coreutils. No jq, no python.
# ─────────────────────────────────────────────────────────────────────────────
set -u
# Every range of a pattern here reads ASCII in every locale, as in bin/cleat:
# a LC_ALL that names a locale gives its value to LANG and the other
# categories. The collation is C.
case "${LC_ALL-}" in "" | C | POSIX) ;; *) { LANG="$LC_ALL"; LC_CTYPE="$LC_ALL"; LC_NUMERIC="$LC_ALL"; LC_TIME="$LC_ALL"; LC_MONETARY="$LC_ALL"; LC_MESSAGES="$LC_ALL"; export LANG LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES; unset LC_ALL; } 2>/dev/null ;; esac
{ LC_COLLATE=C; export LC_COLLATE; } 2>/dev/null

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

# The gate for every text this machine hands over (a version from a tool,
# the engine's name from the daemon). It is printed only when the whole of
# it has the form this script expects. Anything else prints nothing and the
# caller writes a fixed phrase, so a text nobody foresaw never reaches the
# record. True when it was printed.
NL='
'
expected() {                             # <text> <the form, an extended regex for the whole of it>
  case "$1" in ""|*"$NL"*) return 1 ;; esac
  printf '%s\n' "$1" | LC_ALL=C grep -Eq -e "^($2)\$" || return 1
  printf '%s' "$1"
}
VERSION_FORM='[0-9]{1,4}(\.[0-9]{1,6}){0,3}'
BASH_FORM='[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{1,3}\([0-9]{1,3}\)-[a-z0-9]{1,12}'
ENGINE_FORM='Docker Desktop [0-9]{1,3}(\.[0-9]{1,4}){1,3} \([0-9]{1,9}\)|Docker Engine - (Community|Enterprise)'
# Where Docker Desktop keeps its settings, in words: the path itself holds
# the home directory and so a user name.
DD_WHERE="Docker Desktop's settings folder (Library/Group Containers/group.com.docker in the home directory)"
# The settings keys this script knows, in lower case.
KNOWN_KEYS="usevirtualizationframework usevirtualizationframeworkvirtiofs usevirtualizationframeworkrosetta uselibkrun usegrpcfuse"
# The folders Docker Desktop shares when nobody changed the list.
DEFAULT_SHARED="/Users /Volumes /private /tmp /var/folders"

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
# one a line as name=value. A name is letters only. A value is true or
# false. A string and a number are never carried: they read "a-string" and
# "a-number".
RELATED_KEYS='"[A-Za-z]*(virtual|vmm|krun|qemu|hyperkit|grpcfuse|virtiofs|rosetta)[A-Za-z]*"'
dd_related() {                           # <file>
  LC_ALL=C grep -iEo "$RELATED_KEYS"'[[:space:]]*:[[:space:]]*(true|false|"[^"]*"|[0-9]+)' "$1" 2>/dev/null \
    | LC_ALL=C sed -e 's/:[[:space:]]*".*$/:a-string/' -e 's/:[[:space:]]*[0-9][0-9]*$/:a-number/' -e 's/[[:space:]]*:[[:space:]]*/=/' | LC_ALL=C tr -d '"' | LC_ALL=C sort
}
is_known_key() {                         # <name>
  local low
  low="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
  case " $KNOWN_KEYS " in *" $low "*) return 0 ;; esac
  return 1
}

say "Host facts for the validation record"

# ── The host ─────────────────────────────────────────────────────────────────
os="$(uname -s 2>/dev/null || true)"
case "$os" in Darwin|Linux) ;; *) os="another system" ;; esac
arch="$(uname -m 2>/dev/null || true)"
case "$arch" in arm64|aarch64|x86_64|amd64|i386) ;; *) arch="another architecture" ;; esac
if [ "$os" = Darwin ] && command -v sw_vers >/dev/null 2>&1; then
  osv="$(expected "$(sw_vers -productVersion 2>/dev/null || true)" "$VERSION_FORM")" || osv="of a version that has no form this script expects"
  fact "host" "macOS $osv ($arch)" "sw_vers, uname -m"
else
  fact "host" "$os ($arch)" "uname"
fi
sh_bin="$(expected "$(/bin/bash -c 'printf %s "$BASH_VERSION"' 2>/dev/null || true)" "$BASH_FORM")" || sh_bin="unknown"
sh_path="$(expected "$(bash -c 'printf %s "$BASH_VERSION"' 2>/dev/null || true)" "$BASH_FORM")" || sh_path="unknown"
fact "bash" "$sh_bin at /bin/bash, $sh_path first on PATH" "the two shells themselves"

# ── Docker Desktop's version ─────────────────────────────────────────────────
engine="" engine_raw=""
if [ "$OPT_NO_DOCKER" = 0 ] && command -v docker >/dev/null 2>&1; then
  engine_raw="$(docker version --format '{{.Server.Platform.Name}}' 2>/dev/null || true)"
  # The daemon's own name for itself. Any text may stand there, so only the
  # forms a Docker Desktop or a Docker Engine writes are printed.
  engine="$(expected "$engine_raw" "$ENGINE_FORM")" || engine=""
fi
app=""
if [ -f "$DD_APP/Contents/Info.plist" ] && command -v defaults >/dev/null 2>&1; then
  app="$(expected "$(defaults read "$DD_APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || true)" "$VERSION_FORM")" || app=""
  build="$(expected "$(defaults read "$DD_APP/Contents/Info" CFBundleVersion 2>/dev/null || true)" '[0-9]{1,9}')" || build=""
  [ -n "$app" ] && [ -n "$build" ] && app="$app ($build)"
fi
if [ -n "$engine" ]; then
  fact "engine" "$engine" "docker version, the engine that is running"
elif [ -n "$engine_raw" ]; then
  fact "engine" "an engine whose name has no form this script expects (not printed)" "docker version, the engine that is running"
elif [ "$OPT_NO_DOCKER" = 1 ]; then
  fact "engine" "unknown" "the daemon was not asked (--no-docker)"
else
  fact "engine" "unknown" "docker did not answer"
fi
if [ -z "$app" ]; then
  fact "docker desktop" "unknown" "no Docker.app/Contents/Info.plist with a version that defaults can read"
else
  fact "docker desktop" "$app" "Docker.app/Contents/Info.plist, the app that is installed"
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
# The file is named by its own name, which is one of the two above, and
# never by its path.
shown="${settings##*/}"

if [ -z "$settings" ]; then
  fact "vm manager" "unknown" "no settings-store.json or settings.json in $DD_WHERE"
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

  # The folders are counted and compared with Docker's default five. Not
  # one is named: a folder is a project, a client, a volume called after a
  # person or another account's home.
  dirs="$(dd_list "$settings" filesharingdirectories | LC_ALL=C sort)"
  if [ -n "$dirs" ]; then
    n_dirs="$(printf '%s\n' "$dirs" | grep -c '')"
    if [ "$(printf '%s\n' "$dirs" | tr '\n' ' ')" = "$(printf '%s\n' "$DEFAULT_SHARED" | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' ')" ]; then
      fact "shared folders" "$n_dirs, Docker's default list" "$shown: FilesharingDirectories. The default is $DEFAULT_SHARED"
    else
      fact "shared folders" "$n_dirs, not Docker's default list (their names are not printed)" "$shown: FilesharingDirectories"
    fi
  else
    fact "shared folders" "unknown" "$shown has no FilesharingDirectories list. Docker's default is $DEFAULT_SHARED"
  fi

  # The keys this script knows, as they are written. The others that name a
  # VM manager or a file sharing kind are counted and never named.
  known="" n_other=0
  while IFS= read -r kv; do
    [ -n "$kv" ] || continue
    if is_known_key "${kv%%=*}"; then
      known="$known $kv"
    else
      n_other=$((n_other + 1))
    fi
  done <<EOF_RELATED
$related
EOF_RELATED
  if [ -n "$known" ] || [ "$n_other" -gt 0 ]; then
    if [ "$n_other" -gt 0 ]; then known="$known and $n_other this script does not know"; fi
    fact "related keys" "${known# }" "$shown, the keys that name a VM manager or a file sharing kind"
  fi
  if [ "$n_other" -gt 0 ]; then
    # A name out of the file is text this script did not write, so it prints
    # none. The command is its own words: the folder is spelled with a tilde
    # and the file by one of its two names.
    say "  ! $n_other of those keys are not known to this script and their names are not printed. To read them on your own terminal:"
    say "      grep -Eio '$RELATED_KEYS' ~/Library/Group\\ Containers/group.com.docker/$shown"
  fi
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
  docker image inspect "$OPT_MEASURE" >/dev/null 2>&1 || die "--measure: this daemon holds no image of that name. Nothing is pulled for this."
  src="${CLEAT_E2E_ROOT:-${HOME:-}/.cleat-e2e}"
  if [ ! -d "$src" ] || [ -L "$src" ]; then
    die "--measure: the harness's directory (~/.cleat-e2e, or CLEAT_E2E_ROOT) is not a plain directory. Run the harness once first."
  fi
  name="cleat-e2e-facts-$$"
  got="$(docker run --rm --name "$name" --network none --entrypoint sh \
    --mount "type=bind,source=$src,target=/facts-src,readonly" "$OPT_MEASURE" -c "$MEASURE_SH" 2>/dev/null)" || got=""
  docker rm -f "$name" >/dev/null 2>&1 || true
  fst="$(printf '%s\n' "$got" | sed -n 's/^bind_fstype=//p')"
  nfs="$(expected "$(printf '%s\n' "$got" | sed -n 's/^virtiofs_devices=//p')" '[0-9]{1,4}')" || nfs="an unknown number of"
  if [ -z "$fst" ]; then
    fact "measured" "unknown" "a container of the image named with --measure did not answer"
  else
    # The file system type is the kernel's word. It is printed when it is
    # one of these and never otherwise.
    case "$fst" in
      fakeowner|virtiofs) word="VirtioFS" ;;
      fuse.grpcfuse) word="gRPC FUSE" ;;
      fuse.osxfs|osxfs) word="osxfs" ;;
      ext4|xfs|btrfs|overlay|tmpfs|9p|fuse) word="not a Mac's share" ;;
      *) word="a kind this script does not know" fst="a type that is not printed" ;;
    esac
    fact "measured" "$word (the bind reads as $fst, $nfs virtio file system devices)" "the mount table of a container of the image named with --measure"
    case "${share:-}" in
      "unknown"|"") ;;
      "$word"*) ;;
      *) say "  ! the settings file says ${share} and the VM says $word. The record takes the VM's word. Restart Docker Desktop if the setting was just changed." ;;
    esac
  fi
fi

if [ -n "$OPT_TSV" ]; then
  # The shell's own complaint would carry the path, so it is sent away
  # before the file is opened: redirections are taken left to right.
  printf '%s' "$FACTS" 2>/dev/null > "$OPT_TSV" || die "cannot write the file named with --tsv"
fi
exit 0
