#!/usr/bin/env bats
load "../setup"

setup() {
  _common_setup

  # Create a fake cleat repo in TEST_TEMP
  FAKE_REPO="$TEST_TEMP/fake-cleat"
  mkdir -p "$FAKE_REPO/bin"
  cat > "$FAKE_REPO/bin/cleat" << 'CLIEOF'
#!/usr/bin/env bash
VERSION="0.5.0"
echo "cleat v$VERSION"
CLIEOF
  chmod +x "$FAKE_REPO/bin/cleat"

  # Copy installer into fake repo (it uses BASH_SOURCE to find bin/cleat)
  cp "$PROJECT_ROOT/install.sh" "$FAKE_REPO/install.sh"
  # The scan for other installs reads the two Homebrew prefixes whatever PATH
  # says. A keg of the developer's own there (/opt/homebrew/bin on a Mac with
  # Apple Silicon) refused every install of these tests. The copy scans PATH,
  # /usr/local/bin and the test's own ~/.local/bin. That mends a keg that is
  # not on PATH only. A cleat on a PATH directory other than /usr/local/bin,
  # a keg on PATH among them, still fails twelve tests of this file.
  sed -i.bak -e '/^\/opt\/homebrew\/bin$/d' -e '/^\/home\/linuxbrew\/\.linuxbrew\/bin$/d' "$FAKE_REPO/install.sh" && rm -f "$FAKE_REPO/install.sh.bak"

  # Override BIN_DIR to a writable temp location (avoid needing sudo)
  FAKE_BIN="$TEST_TEMP/bin"
  mkdir -p "$FAKE_BIN"
}

# Patch installer to use test-local paths (writable BIN_DIR + custom INSTALL_DIR)
_patch_installer() {
  local install_dir="${1:-$TEST_TEMP/dot-cleat}"
  local patched="$FAKE_REPO/install.sh"
  sed -i.bak "s|BIN_DIR=\"/usr/local/bin\"|BIN_DIR=\"$FAKE_BIN\"|" "$patched" && rm -f "$patched.bak"
  sed -i.bak "s|INSTALL_DIR=\"\$HOME/.cleat\"|INSTALL_DIR=\"$install_dir\"|" "$patched" && rm -f "$patched.bak"
}

# Create a fake git repo at a path with a tagged bin/cleat
_create_fake_install() {
  local dir="$1" tag="${2:-v0.5.0}"
  mkdir -p "$dir/bin"
  cp "$FAKE_REPO/bin/cleat" "$dir/bin/cleat"
  chmod +x "$dir/bin/cleat"
  git -C "$dir" init --quiet
  git -C "$dir" add -A
  git -C "$dir" commit -m "init" --quiet
  git -C "$dir" tag "$tag"
}

teardown() { _common_teardown; }

# ── --help ────────────────────────────────────────────────────────────────

@test "installer: --help shows usage" {
  run bash "$FAKE_REPO/install.sh" --help
  assert_success
  assert_output --partial "Usage:"
  assert_output --partial "--local"
}

# ── unknown flag ──────────────────────────────────────────────────────────

@test "installer: unknown flag exits 1" {
  run bash "$FAKE_REPO/install.sh" --bogus
  assert_failure
  assert_output --partial "Unknown option"
}

# ── --local: happy path ──────────────────────────────────────────────────

@test "installer --local: creates symlink to local bin/cleat" {
  # Patch the installer to use our writable BIN_DIR
  local patched="$TEST_TEMP/install_patched.sh"
  sed 's|BIN_DIR="/usr/local/bin"|BIN_DIR="'"$FAKE_BIN"'"|' "$FAKE_REPO/install.sh" > "$patched"
  cp "$patched" "$FAKE_REPO/install.sh"

  run bash "$FAKE_REPO/install.sh" --local
  assert_success
  assert_output --partial "Using local source"
  assert_output --partial "v0.5.0"
  assert_output --partial "Linked"

  # Verify symlink exists and points to the right place
  assert [ -L "$FAKE_BIN/cleat" ]
  local target
  target="$(readlink "$FAKE_BIN/cleat")"
  [[ "$target" == "$FAKE_REPO/bin/cleat" ]]
}

@test "installer --local: symlink is absolute path" {
  local patched="$TEST_TEMP/install_patched.sh"
  sed 's|BIN_DIR="/usr/local/bin"|BIN_DIR="'"$FAKE_BIN"'"|' "$FAKE_REPO/install.sh" > "$patched"
  cp "$patched" "$FAKE_REPO/install.sh"

  bash "$FAKE_REPO/install.sh" --local >/dev/null 2>&1
  local target
  target="$(readlink "$FAKE_BIN/cleat")"
  # Must be absolute (starts with /)
  [[ "$target" == /* ]]
}

@test "installer --local: shows dev install message" {
  local patched="$TEST_TEMP/install_patched.sh"
  sed 's|BIN_DIR="/usr/local/bin"|BIN_DIR="'"$FAKE_BIN"'"|' "$FAKE_REPO/install.sh" > "$patched"
  cp "$patched" "$FAKE_REPO/install.sh"

  run bash "$FAKE_REPO/install.sh" --local
  assert_output --partial "Local dev install"
  assert_output --partial "take effect immediately"
  assert_output --partial "without --local"
}

# ── --local: error case ──────────────────────────────────────────────────

@test "installer --local: fails when bin/cleat missing" {
  rm "$FAKE_REPO/bin/cleat"
  run bash "$FAKE_REPO/install.sh" --local
  assert_failure
  assert_output --partial "bin/cleat not found"
}

# ── --local: overwrite existing symlink ──────────────────────────────────

@test "installer --local: overwrites existing symlink" {
  local patched="$TEST_TEMP/install_patched.sh"
  sed 's|BIN_DIR="/usr/local/bin"|BIN_DIR="'"$FAKE_BIN"'"|' "$FAKE_REPO/install.sh" > "$patched"
  cp "$patched" "$FAKE_REPO/install.sh"

  # Create an existing symlink pointing somewhere else
  ln -sf "/tmp/old-cleat" "$FAKE_BIN/cleat"

  run bash "$FAKE_REPO/install.sh" --local
  assert_success

  local target
  target="$(readlink "$FAKE_BIN/cleat")"
  [[ "$target" == "$FAKE_REPO/bin/cleat" ]]
}

# ── Remote mode: update existing installation ────────────────────────────

@test "installer remote: update shows success when checkout works" {
  local install_dir="$TEST_TEMP/dot-cleat"
  _create_fake_install "$install_dir" "v0.5.0"
  _patch_installer "$install_dir"

  run bash "$FAKE_REPO/install.sh"
  assert_success
  assert_output --partial "Updated to v0.5.0"
  assert_output --partial "Ready!"
}

@test "installer remote: update with no tags shows warning" {
  local install_dir="$TEST_TEMP/dot-cleat"
  mkdir -p "$install_dir/bin"
  cp "$FAKE_REPO/bin/cleat" "$install_dir/bin/cleat"
  chmod +x "$install_dir/bin/cleat"
  git -C "$install_dir" init --quiet
  git -C "$install_dir" add -A
  git -C "$install_dir" commit -m "init" --quiet
  # No tags, latest_tag_local returns empty
  _patch_installer "$install_dir"

  run bash "$FAKE_REPO/install.sh"
  assert_success
  assert_output --partial "No tags found"
}

@test "installer remote: update with failed checkout shows error" {
  local install_dir="$TEST_TEMP/dot-cleat"
  _create_fake_install "$install_dir" "v0.5.0"
  _patch_installer "$install_dir"

  # Break checkout by making git checkout always fail
  local fake_git="$TEST_TEMP/fake-git-bin"
  mkdir -p "$fake_git"
  cat > "$fake_git/git" << 'GITEOF'
#!/usr/bin/env bash
# Pass through everything except checkout
for arg in "$@"; do
  if [[ "$arg" == "checkout" ]]; then
    exit 1
  fi
done
exec /usr/bin/git "$@"
GITEOF
  chmod +x "$fake_git/git"

  run env PATH="$fake_git:$PATH" bash "$FAKE_REPO/install.sh"
  assert_failure
  assert_output --partial "Failed to checkout"
}

@test "installer remote: non-git directory shows error" {
  local install_dir="$TEST_TEMP/dot-cleat"
  mkdir -p "$install_dir/bin"
  # Directory exists but no .git
  _patch_installer "$install_dir"

  run bash "$FAKE_REPO/install.sh"
  assert_failure
  assert_output --partial "not a git repository"
}

@test "installer remote: spinner never orphaned on update failure" {
  local install_dir="$TEST_TEMP/dot-cleat"
  _create_fake_install "$install_dir" "v0.5.0"
  _patch_installer "$install_dir"

  # Make checkout fail
  local fake_git="$TEST_TEMP/fake-git-bin"
  mkdir -p "$fake_git"
  cat > "$fake_git/git" << 'GITEOF'
#!/usr/bin/env bash
for arg in "$@"; do
  if [[ "$arg" == "checkout" ]]; then
    exit 1
  fi
done
exec /usr/bin/git "$@"
GITEOF
  chmod +x "$fake_git/git"

  run env PATH="$fake_git:$PATH" bash "$FAKE_REPO/install.sh"
  # Must show a proper error message, not end mid-spinner
  assert_output --partial "Failed to checkout"
  # No raw spinner frames in final output (spinner was cleaned up)
  refute_output --partial "⠋"
  refute_output --partial "⠼"
}

# ── One install per machine ─────────────────────────────────────────────────
# A second cleat at another bin path means PATH order decides which one runs.
# Every test here calls _patch_installer (BIN_DIR and INSTALL_DIR into TEST_TEMP)
# AND puts ln/rm/sudo stubs ahead of PATH. Not belt and braces: without them a
# guard that fails to fire runs the real installer, and install.sh sudo-symlinks
# into the developer's actual /usr/local/bin. That happened once while writing
# these, which is why the stubs assert rather than assume.

# Recording stubs for the commands that touch the filesystem. Echoes the dir.
_fs_stubs() {
  local d="$TEST_TEMP/fsstubs" c
  mkdir -p "$d"
  for c in ln rm sudo; do
    cat > "$d/$c" << STUB
#!/usr/bin/env bash
echo "STUB-$c \$*"
STUB
    chmod +x "$d/$c"
  done
  printf '%s\n' "$d"
}

# A Homebrew keg reachable at a bin path this installer does not own. Executable
# on purpose: the scan only counts a cleat that would actually run, the same way
# PATH resolution does.
_plant_keg() {
  mkdir -p "$HOME/hb/Cellar/cleat/9.9.9/libexec/bin" "$HOME/.local/bin"
  printf '#!/usr/bin/env bash\necho keg\n' > "$HOME/hb/Cellar/cleat/9.9.9/libexec/bin/cleat"
  chmod +x "$HOME/hb/Cellar/cleat/9.9.9/libexec/bin/cleat"
  # Relative, exactly the shape brew writes into its prefix.
  ln -s "../../hb/Cellar/cleat/9.9.9/libexec/bin/cleat" "$HOME/.local/bin/cleat"
}

_plant_git_install() {
  mkdir -p "$HOME/.local/bin" "$TEST_TEMP/other/bin"
  printf '#!/usr/bin/env bash\necho other\n' > "$TEST_TEMP/other/bin/cleat"
  chmod +x "$TEST_TEMP/other/bin/cleat"
  ln -s "$TEST_TEMP/other/bin/cleat" "$HOME/.local/bin/cleat"
}

@test "installer: refuses when Homebrew owns a cleat elsewhere" {
  _patch_installer
  _plant_keg
  local stubs; stubs="$(_fs_stubs)"

  run env PATH="$stubs:$PATH" bash "$FAKE_REPO/install.sh" --local
  assert_failure
  assert_output --partial "already installed by Homebrew"
  assert_output --partial "brew uninstall cleatdev/tap/cleat"
  refute_output --partial "Linked"
  refute_output --partial "STUB-ln"
}

@test "installer: --force never overrides a Homebrew keg" {
  # Orphaning a keg is the hazard the whole guard exists to prevent, so this is
  # the one conflict --force must not resolve.
  _patch_installer
  _plant_keg
  local stubs; stubs="$(_fs_stubs)"

  run env PATH="$stubs:$PATH" bash "$FAKE_REPO/install.sh" --local --force
  assert_failure
  assert_output --partial "already installed by Homebrew"
  refute_output --partial "STUB-ln"
  refute_output --partial "STUB-rm"
  # The keg's symlink is untouched.
  [ -L "$HOME/.local/bin/cleat" ]
}

@test "installer: refuses a second install at another path" {
  _patch_installer
  _plant_git_install
  local stubs; stubs="$(_fs_stubs)"

  run env PATH="$stubs:$PATH" bash "$FAKE_REPO/install.sh" --local
  assert_failure
  assert_output --partial "already installed elsewhere"
  assert_output --partial "--force"
  # A plain second install is not a Homebrew problem, so it must not say so.
  refute_output --partial "Homebrew"
  refute_output --partial "STUB-ln"
}

@test "installer --force: replaces a second install at another path" {
  _patch_installer
  _plant_git_install
  local stubs; stubs="$(_fs_stubs)"

  run env PATH="$stubs:$PATH" bash "$FAKE_REPO/install.sh" --local --force
  assert_success
  assert_output --partial "Replacing the install at"
  assert_output --partial "$HOME/.local/bin/cleat"
  assert_output --partial "Linked"
}

# ── The python3 hint ─────────────────────────────────────────────────────────
# cleat finishes a browser sign-in through python3 and falls back to socat
# without it, where the answer of the box goes to the browser. The installer
# suggests python3 where it is missing. A note, never an error.

# A PATH that holds every program of this one but python3, or with a stand-in
# python3 when $2 is given. Never cleat: an installed one would be a second
# install to the installer under test, which then stops before its end.
_nopy_path() {                           # <dir> [with-python3]
  local farm="$1" d f IFS=:
  mkdir -p "$farm"
  for d in $PATH; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      [ -x "$f" ] || continue
      [ "${f##*/}" != cleat ] || continue
      [ -e "$farm/${f##*/}" ] || ln -s "$f" "$farm/${f##*/}"
    done
  done
  rm -f "$farm/python3"
  if [ -n "${2:-}" ]; then
    printf '#!/bin/sh\nexit 0\n' > "$farm/python3"
    chmod +x "$farm/python3"
  fi
}

@test "installer: suggests python3 once where it is missing, as a note and never an error" {
  _patch_installer
  _nopy_path "$TEST_TEMP/nopy"
  run env PATH="$TEST_TEMP/nopy" bash "$FAKE_REPO/install.sh" --local
  assert_success
  assert_output --partial "python3 is not installed. cleat finishes a browser sign-in through it."
  assert_output --partial "With python3 cleat answers the browser with a page of its own. Without it"
  assert_output --partial "cleat falls back to socat, where the answer of the box goes to the"
  assert_output --partial "browser, or to pasting the code. Install python3 with the package manager"
  assert_output --partial "of this machine."
  assert_output --partial "Linked"
  run grep -c "python3 is not installed" <<< "$output"
  assert_output "1"
}

@test "installer: no line of the python3 hint is wider than 78 columns" {
  _patch_installer
  _nopy_path "$TEST_TEMP/nopy"
  run env PATH="$TEST_TEMP/nopy" bash "$FAKE_REPO/install.sh" --local
  assert_success
  assert_output --partial "python3 is not installed"
  run bash -c 'printf "%s\n" "$1" | sed "s/$(printf "\033")\[[0-9;]*m//g" | LC_ALL=C awk "/python3 is not installed/ { on = 1 } on { m++; if (length > 78) n++ } /of this machine[.]/ { on = 0 } END { print m + 0, n + 0 }"' _ "$output"
  # Its four lines and the warn line above them, none wider.
  assert_output "5 0"
}

@test "installer: says nothing of python3 where it is on PATH" {
  _patch_installer
  _nopy_path "$TEST_TEMP/withpy" with-python3
  run env PATH="$TEST_TEMP/withpy" bash "$FAKE_REPO/install.sh" --local
  assert_success
  refute_output --partial "python3"
  assert_output --partial "Linked"
}

@test "installer: the python3 hint changes no exit status, on success or on failure" {
  _patch_installer
  _nopy_path "$TEST_TEMP/nopy"
  _nopy_path "$TEST_TEMP/withpy" with-python3
  rm "$FAKE_REPO/bin/cleat"
  run env PATH="$TEST_TEMP/nopy" bash "$FAKE_REPO/install.sh" --local
  assert_equal "$status" 1
  assert_output --partial "python3 is not installed"
  run env PATH="$TEST_TEMP/withpy" bash "$FAKE_REPO/install.sh" --local
  assert_equal "$status" 1
  refute_output --partial "python3"
}

# ── The tags of a fresh install are read outside the working directory ──────
# git ls-remote reads the config of a repository it finds in the working
# directory. Run from a project a box writes, that config could say what git
# runs or where it asks. Here it sends the question to another repository.
@test "installer: the tags of a fresh install are not read through the config of the repository the installer was run in" {
  eval "$(sed -n '/^latest_tag_from_remote() {/,/^}$/p' "$PROJECT_ROOT/install.sh")"
  _create_fake_install "$TEST_TEMP/real-remote" v0.5.0
  _create_fake_install "$TEST_TEMP/other-remote" v9.9.9
  local proj="$TEST_TEMP/box-project"
  mkdir -p "$proj"
  git -C "$proj" init --quiet
  git -C "$proj" config "url.$TEST_TEMP/other-remote.insteadOf" "$TEST_TEMP/real-remote"
  cd "$proj"
  run latest_tag_from_remote "$TEST_TEMP/real-remote"
  cd "$TEST_TEMP"
  assert_output "0.5.0"
}

# ── The installer stands in / for everything it starts ──────────────────────
# Run in a project a box writes, the installer started git and every other
# tool there, so a host tool that reads files of its working directory read
# the box's files. It finds its own folder first and then changes to /.
@test "installer: no tool it starts stands in the folder it was run in" {
  _create_fake_install "$TEST_TEMP/real-remote" v0.5.0
  _patch_installer "$TEST_TEMP/dot-cleat"
  sed -i.bak "s|^REPO=.*|REPO=\"$TEST_TEMP/real-remote\"|" "$FAKE_REPO/install.sh" && rm -f "$FAKE_REPO/install.sh.bak"
  local proj="$TEST_TEMP/box-project"
  mkdir -p "$proj"
  standin_setup git sed grep cut ln mkdir rm chmod readlink dirname uname id head tr sort ls cat
  standin_plant "$proj"
  cd "$proj"
  run env PATH="$STANDIN_BIN:$PATH" bash "$FAKE_REPO/install.sh"
  cd "$TEST_TEMP"
  assert_success
  run test -x "$TEST_TEMP/dot-cleat/bin/cleat"
  assert_success
  run grep -E '^git	' "$STANDIN_LOG"
  assert_success
  run standin_none_in "$proj"
  assert_success
}

@test "installer --local: a relative name still finds its own folder" {
  local patched="$TEST_TEMP/install_patched.sh"
  sed 's|BIN_DIR="/usr/local/bin"|BIN_DIR="'"$FAKE_BIN"'"|' "$FAKE_REPO/install.sh" > "$patched"
  cp "$patched" "$FAKE_REPO/install.sh"
  cd "$FAKE_REPO"
  run bash install.sh --local
  cd "$TEST_TEMP"
  assert_success
  run readlink "$FAKE_BIN/cleat"
  assert_output "$FAKE_REPO/bin/cleat"
}

# The last three rows of $output, every escape taken out. The exit trap of the
# installer gives the cursor back behind the last row, so its two escapes with
# a question mark stand there too.
_plain_tail() {
  printf '%s\n' "$output" | LC_ALL=C sed $'s/\033\\[[0-9;?]*[A-Za-z]//g' | awk '
    { sub(/[ \r]+$/, ""); row[NR] = $0; if ($0 != "") last = NR }
    END { for (i = last - 2; i <= last; i++) print "[" row[i] "]" }'
}

_tail_names_the_repository() {
  run _plain_tail
  assert_output "[  First run builds the Docker image (~2 min), then you're in.]
[]
[  Code and issues: github.com/cleatdev/cleat]"
}

@test "installer: an install from a clone and an update of one end with the row that names the repository" {
  _create_fake_install "$TEST_TEMP/real-remote" v0.5.0
  _patch_installer "$TEST_TEMP/dot-cleat"
  sed -i.bak "s|^REPO=.*|REPO=\"$TEST_TEMP/real-remote\"|" "$FAKE_REPO/install.sh" && rm -f "$FAKE_REPO/install.sh.bak"
  run bash "$FAKE_REPO/install.sh"
  assert_success
  assert_output --partial "Downloaded to"
  _tail_names_the_repository
  run bash "$FAKE_REPO/install.sh"
  assert_success
  assert_output --partial "Updated to v0.5.0"
  _tail_names_the_repository
}

@test "installer: --local and a failed update do not name the repository" {
  _patch_installer "$TEST_TEMP/dot-cleat"
  run bash "$FAKE_REPO/install.sh" --local
  assert_success
  assert_output --partial "Switch to official release"
  refute_output --partial "Code and issues"
  rm -f "$FAKE_BIN/cleat"
  _create_fake_install "$TEST_TEMP/dot-cleat" v0.5.0
  # A git whose checkout always fails.
  mkdir -p "$TEST_TEMP/no-checkout"
  cat > "$TEST_TEMP/no-checkout/git" << GITEOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "checkout" ]]; then exit 1; fi
done
exec "$(command -v git)" "\$@"
GITEOF
  chmod +x "$TEST_TEMP/no-checkout/git"
  run env PATH="$TEST_TEMP/no-checkout:$PATH" bash "$FAKE_REPO/install.sh"
  assert_failure
  assert_output --partial "Failed to checkout"
  refute_output --partial "Code and issues"
}
