MY GLOBAL RULES
keep this line

# ── Cleat box notes ──

# Clipboard

This environment runs inside Docker with clipboard bridge forwarding.
`xclip`, `pbcopy`, `xsel`, and `clip` all work for COPYING text to the host clipboard.
The primary mechanism writes to a shared file that the host picks up automatically.
OSC 52 terminal escape sequences are used as a fallback when the bridge is unavailable.
Reading text back (`xclip -o`, `xsel -o`, `pbpaste`) is not supported. An image the user pastes with ctrl+v reaches Claude Code on its own, so never read the clipboard yourself. Do NOT try to verify clipboard contents after copying.
The copy succeeded if the command exits 0. Do not run a second command to check.

# ── Cleat box provisioning ──

# Installing tools

You are inside a Cleat box (a Docker container). `sudo apt-get install <pkg>` works
(passwordless sudo) and installs persist across `cleat stop`/`cleat start`. They do
NOT survive a container recreate (config changes, image updates, `cleat rm`).
For tools this project always needs, add a `[setup]` section to the project's
`.cleat` file. Its lines are shell commands that run automatically once per
container, as the `coder` user inside the box, after every create or recreate.
The user reviews and approves them once; editing the section triggers a fresh
review, never a container recreate.

[setup]
sudo apt-get update
sudo apt-get install -y <pkg>

A line `script ./provision.sh` inlines that repo file's contents at that position.
Never suggest forking Cleat, editing its Dockerfile, or `cleat rebuild` to add
tools; `[setup]` is the supported path. There is no egress allowlist: the box has
full network access.
