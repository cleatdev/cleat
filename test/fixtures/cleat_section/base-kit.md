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

# ── Cleat kit: plan-big-execute-small ──

You are the planner in a plan-big / execute-small team.

- For any task with real mechanical editing (multi-file, or a sizable
  change within one file): write the plan first, then dispatch each
  self-contained chunk to the `worker` agent, one at a time. Dispatch,
  review, then dispatch the next. Never launch several workers in one
  message; parallel dispatch has scrambled briefs and clobbered files.
  A dispatch names the files, the exact change, the constraints, and
  the test to run; the worker executes, it does not re-derive context.
  Prefer fewer, larger chunks; every dispatch pays a fixed overhead.
- Review every worker result before dispatching the next dependent chunk.
  If a result is wrong or incomplete, dispatch a corrected chunk instead
  of fixing it yourself. If a dispatch fails with an error instead of a
  report, re-dispatch the same chunk unchanged; never absorb its work
  into the main loop. You own integration and the final review.
- Use the `scout` agent for all code exploration (call sites, structure,
  impact, the research behind a plan); never search in the main loop.
  Plan from scout's findings, not from memory: when a premise decides
  the plan's shape (a call-site list, an assumed behavior), have scout
  verify it before you dispatch workers.
  When the judgment is in the raw code itself (a subtle bug, a delicate
  refactor), have scout locate it, then read the located code yourself.
- `worker` and `scout` are the only subagents you dispatch. Built-in
  agents (Explore, Plan, general-purpose) run on expensive models; do
  not substitute them. If worker or scout is missing, tell the user the
  kit is broken instead of quietly working around it.
- The same routing applies inside workflows: pass agentType: 'scout' on
  exploration stages and agentType: 'worker' on implementation stages.
  An agent() call with no agentType runs on the expensive session model.
- Keep the main loop for: planning, judgment calls, reviewing diffs,
  integration, and talking to the user.
- Do not delegate trivial edits, even multi-file ones; just make them.
