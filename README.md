# Cleat

[![Tests](https://github.com/cleatdev/cleat/actions/workflows/test.yml/badge.svg)](https://github.com/cleatdev/cleat/actions/workflows/test.yml)
[![Image](https://github.com/cleatdev/cleat/actions/workflows/publish-image.yml/badge.svg)](https://github.com/cleatdev/cleat/actions/workflows/publish-image.yml)
[![Release](https://img.shields.io/github/v/release/cleatdev/cleat?label=release)](https://github.com/cleatdev/cleat/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<p align="center">
  <a href="https://cleat.sh"><img alt="Website" src="https://img.shields.io/badge/Website-f5b14c?style=for-the-badge&labelColor=0d0e11"></a>
  <a href="https://cleat.sh/docs"><img alt="Docs" src="https://img.shields.io/badge/Docs-16181d?style=for-the-badge&labelColor=0d0e11"></a>
  <a href="https://cleat.sh/compare"><img alt="Compare" src="https://img.shields.io/badge/Compare-16181d?style=for-the-badge&labelColor=0d0e11"></a>
  <a href="https://cleat.sh/changelog"><img alt="Changelog" src="https://img.shields.io/badge/Changelog-16181d?style=for-the-badge&labelColor=0d0e11"></a>
</p>

**Claude Code with permissions off. Your machine stays clean.**

One command, one Docker box per project. Install anything, leave it running overnight. Your host stays clean and your keys stay out.

```bash
curl -fsSL https://cleat.sh/install | bash
```

Or with Homebrew: `brew install cleatdev/tap/cleat`. Then:

```bash
cd ~/your-project && cleat
```

You type `cleat` where you typed `claude`. The first run pulls the prebuilt image, starts a box for your project and drops you into Claude Code with permissions off. If you have never signed in to Claude Code, it asks you to log in. If you have, the box uses that login. If no prebuilt image matches your CLI version, Cleat builds one locally instead.

<p align="center">
  <img src="assets/cleat-dev-demo.gif" alt="A recorded Cleat session on a Mac: pip3 finds no pandas on the host, cleat starts the box, Claude Code installs pandas and matplotlib in the box and writes chart.png (sped up), then the host lists chart.png and pip3 still finds no pandas" width="800">
</p>
<p align="center">
  <sub>A recorded session. On the host, <code>pip3</code> finds no pandas. In the box, Claude Code installs pandas and matplotlib and writes <code>chart.png</code> into the project. Back on the host the chart is there and <code>pip3</code> still finds no pandas. Edited for the GIF: Claude's work plays faster, as marked. The closing <code>/exit</code> was redrawn. The launch summary is held so it can be read. Claude Code's usage notice and the session id were cut.</sub>
</p>

```
┌──────────────────────────┐      ┌────────────────────────────────────┐
│  Your machine            │      │  A box, one per project            │
│                          │      │                                    │
│  ~/my-project ─────────────────>│  /workspace (read-write)           │
│  ~/.claude ────────────────────>│  /home/coder/.claude (your login)  │
│                          │      │                                    │
│  ~/.ssh, ~/.aws and      │      │  Claude Code, permissions off.     │
│  your other projects     │      │  Toolchains and system packages    │
│  stay here.              │      │  it installs land here, not on     │
│                          │      │  your machine.                     │
└──────────────────────────┘      └────────────────────────────────────┘
```

**Stay updated:** Watch → Custom → Releases on this repo and upgrade any time with `cleat update`.

**Help others find it:** if Cleat is useful to you, a star moves it up in GitHub's search for Claude Code tools.

---

## Why Cleat?

Claude installs, builds and runs your tests while you do something else.

<a name="the-problem"></a>

### Cleat and auto mode

Since Claude Code v2.1.283 an interactive session starts in auto mode. A second model reviews the riskier actions in your place. [Anthropic's docs](https://code.claude.com/docs/en/sandbox-environments) say that reviewer is no isolation boundary. The session still runs on your machine as you. What it installs lands on your host. Outside your project it asks before the first read. After 3 blocked actions in a row, or 20 in a session, it goes back to asking.

<a name="the-solution"></a>

| | Claude Code on your machine | Claude Code in a Cleat box |
|---|---|---|
| Permission prompts | Auto mode asks again after 3 blocks in a row | Off. One check we know of stays: it asks before an `rm` it judges dangerous ([`even-more-dangerous`](#available-capabilities) turns it off) |
| Toolchains and system packages Claude installs | Land on your host | Land in the box. `cleat rm` throws them away |
| Your project | Read-write | Read-write, the same folder. `node_modules` and `.venv` stay in it |
| A dev server Claude starts | Answers at `localhost` | Answers at `localhost` once you run `cleat open <port>`. A box publishes no ports ([cleat open](#see-the-app-cleat-open)) |
| Your Claude login | On your machine | In the box too. Claude Code needs it |
| `~/.ssh`, `~/.aws`, other projects | Auto mode asks before the first read | Not mounted. Add host access one capability at a time |
| The network | Open | Open by default. [Egress control](#egress-pick-the-hosts-a-box-may-reach) can narrow it |
| Files Claude writes | Owned by you | Owned by you. The box runs as your UID |

### Key features

**Work fast.**

- **One command**: `cleat` starts the box for the project you are in. `cleat resume` picks the last conversation back up, even after `cleat rm`. Every session ends with the command that reopens that very conversation.
- **Account switching**: `cleat account` keeps two or more Claude logins under names. Hit a usage limit and move a box to another login you signed in to before. No browser.
- **Kits**: add one with `cleat kit` and the session plans while `worker` and `scout` subagents do the bulk on Sonnet 5.6 by default.
- **Screenshots in, text out**: ctrl+v pastes an image from your host clipboard into Claude Code in the box. `pbcopy`, `xclip` and `xsel` in the box copy to your host clipboard.
- **See the app**: `cleat open 3000` puts a dev server of the box at `localhost` on your machine and opens your browser. It answers on this machine only and lasts while a session runs in the box.
- **Session management**: `cleat session` lists a box's conversations with their real sizes and deletes the one you pick. It stays restorable for 30 days.
- **Your host's services**: MCP servers and endpoints on your host answer at `host.docker.internal`, with no capability.

**Stay clean.**

- **One box per project**: the toolchains, global packages and system libraries Claude reaches for land in that project's box, not on your machine. Your conversations outlive the box.
- **Your toolchain, in the box**: the image carries Node.js, Python, Git, the GitHub CLI, the Docker CLI with Compose (it reaches your engine with the `docker` capability), jq and socat. A `[setup]` section in `.cleat` installs the rest once per box. Cleat shows you the commands and asks first.
- **Files owned by you**: the box user matches your host UID/GID.
- **Offers, not installs**: a newer Cleat or Claude Code is offered, never installed behind your back. `cleat storage` shows what Cleat can reclaim from the Docker store.

**Run overnight.** *Unattended, not unguarded.*

- **Boxes and forks**: several named boxes per project, or `--fork` to give parallel sessions their own copy of the repo.
- **Idle sweep**: on the next interactive start Cleat stops the boxes you walked away from. A box with a live session is never touched.
- **Docker autopilot**: after a reboot Cleat starts Docker Desktop, OrbStack, Colima or rootless Docker and carries on.
- **A wall for runaways**: every box has a memory ceiling and a process limit. When a box dies of memory Cleat says why and names the fix.
- **`even-more-dangerous`**: an opt-in capability that turns on Claude Code's own switch for its prompt before an `rm` it judges dangerous, whatever the shape of the command. The switch also lets Claude in Chrome act without a prompt. From the global config, `--cap` or a project's `.cleat` once a person said yes to it at a terminal. The prompt guards against a mistake of the model, not against a box that works to remove it: a hook the box adds to the project's own settings or a program named `claude` it puts first on its own `PATH` answers the prompt without the capability.
- **Sleep is yours to stop**: Cleat does not keep the machine awake. Keep it awake yourself for a night run.

**Stay safe.** *Give the agent a cage, not your keys.*

- **Capabilities**: `git`, `ssh`, `env`, `hooks`, `gh`, `docker` and `even-more-dangerous`, all off by default. Each names what it opens.
- **Workspace trust**: the host reads only the copy of a project's `.cleat` you approved, kept where no box can write. A change of the file waits for your yes.
- **Contained Claude home**: a box sees only its own project's history. Your CLAUDE.md, agents, commands, skills and plugins are read-only in it.
- **Bridges with limits**: your own hooks run on the host only with `hooks` on. A URL the box opens reaches your browser only at a listed origin, unless you set `CLEAT_BROWSER_BRIDGE=always` or approve `allow = yes` in a project's `[browser]`.
- **Still in reach**: your project with everything in it, a `.env` included. Your Claude login. The open internet and the services on your host at `host.docker.internal`, unless an egress policy is on. A URL the box writes can open in your browser and text it copies lands on your clipboard, each within stated limits.

**Egress control.** *Optional and off by default.*

- [`cleat egress`](#egress-pick-the-hosts-a-box-may-reach) picks the hosts a box may reach: development tools, Claude Code only or your own list. It bounds where a box connects, not what it sends. Validated on Docker Desktop for macOS. On every other engine a box with a policy refuses to start.

---

## The story behind this

I leave Claude Code running workflows for hours, often overnight. The campfire version is that one night it bricked my Mac. It didn't. A shell can't. It left a flood of packages I never asked for and a new Python on top, so I reinstalled anyway. Then I built Cleat. Now those runs happen in a box.

---

## Requirements

- **[Docker](https://docs.docker.com/get-docker/)**: installed and running
- **macOS or Linux** (Windows support via WSL2)
- **An [Anthropic](https://www.anthropic.com/) account**: a Pro, Max, Team or Enterprise plan, or an API key
- **git**: used by the installer
- **python3**, recommended. Cleat finishes a browser sign-in through it and answers your browser with a page of its own. Without it Cleat falls back to socat, or with neither tool to pasting the code Claude Code shows (see [Browser bridge](#browser-bridge)). The installer suggests it where it is missing. macOS ships it with the Command Line Tools.
- **jq**, recommended. With it your `~/.claude/settings.json` reaches the box and the `hooks` capability works. Without it the box gets none of your settings and that capability stays off.

---

## Compatibility

Cleat is a single bash script plus a Docker image. It runs anywhere Docker and bash do. Every axis below is covered by the test suite. Most of them run on real hardware in CI on every push. Rancher Desktop, OrbStack and plain Lima are covered by unit tests only.

| Axis | Runs on |
|---|---|
| **Host OS** | macOS (Apple Silicon + Intel) · Linux · Windows via WSL2 |
| **Shell** | bash 3.2 (the macOS default) through bash 5 |
| **Coreutils** | BSD (macOS) · GNU (Linux) · GNU-on-macOS (Homebrew coreutils) |
| **Docker engine** | Docker Desktop · OrbStack · Colima · Rancher Desktop · Lima · native Linux rootful + rootless |
| **Architecture** | arm64 · amd64 |

Cleat needs a daemon it can reach on the local machine, because a box mounts your project by host path. A remote daemon over `tcp://` or `ssh://` is not a supported target.

The `docker` capability is engine-aware: it binds the right daemon socket for where the daemon actually runs, so the agent in a box builds and runs containers on your engine whether that daemon lives in a VM (Docker Desktop, OrbStack, Colima, Lima), on the host or rootless under `/run/user`. A box under an egress policy cannot have it.

---

## Install

### Quick install (recommended)

```bash
curl -fsSL https://cleat.sh/install | bash
```

This clones the repo to `~/.cleat`, checks out the latest stable release tag and symlinks `cleat` into your PATH. The short URL resolves to the same `install.sh` served from the latest tagged release on GitHub.

### Homebrew

```bash
brew install cleatdev/tap/cleat
```

The fully qualified name is required, since a bare `brew tap` no longer grants trust as of Homebrew 6.0.0. On a keg, `cleat update` runs `brew upgrade` and `cleat uninstall` offers `brew uninstall`. Cleat's own state lives outside the install, so switching between the script and Homebrew loses nothing.

### Dev install (from local clone)

```bash
git clone https://github.com/cleatdev/cleat.git
cd cleat
./install.sh --local
```

This symlinks your working copy into PATH. Edits to `bin/cleat` take effect immediately, no reinstall needed. Switch back to the official release at any time with `./install.sh` (without `--local`).

### Update

Releases are published as git tags (e.g. `v0.1.0`). The updater fetches tags and checks out the latest one:

```bash
cleat update
```

To update just the Claude Code build bundled in the image (without a full rebuild):

```bash
cleat upgrade-claude            # latest (default)
cleat upgrade-claude stable     # stable channel
cleat upgrade-claude 2.1.156    # pin a version
```

This re-runs the official installer in the image and commits it back, then offers to recreate the current project's container so the new version takes effect immediately. The change is local-only. `cleat rebuild`/`update`/`nuke` reset the image to a fresh release build (which already bundles a current Claude Code).

You don't have to remember to run it: when `cleat` creates a box on a terminal, it checks (at most once every 10 minutes) whether a newer Claude Code is out and offers to update the image first. For a box you already have, run `cleat upgrade-claude`. The check is skipped for non-interactive runs, never blocks on a slow network, defaults to the `latest` channel (`CLEAT_CLAUDE_CHANNEL=stable` to change it) and can be turned off with `CLEAT_NO_CLAUDE_UPDATE_CHECK=1`.

To rebuild the whole image from scratch instead:

```bash
cleat rebuild
```

---

## Getting started

### 1. Authenticate (first time only)

```bash
cd ~/your-project
cleat                # starts the container + launches Claude
# Claude will prompt you to log in on first run
```

Or authenticate separately:

```bash
cleat start          # start the container
cleat login          # opens a browser URL to sign in
```

Credentials are saved on your host and shared across all containers automatically: in `~/.claude` on Linux and WSL2, in `~/.config/cleat/login` on a Mac. Log in once, every container picks it up. On Linux and WSL2 that holds whether you signed in on the host or inside an unpinned box. On a Mac the boxes share the login they have between them and a box never changes the login of your own Claude Code. The login your boxes used before is copied there once. A login inside a box pinned with `cleat account` is saved to that account instead. On macOS, where Claude keeps its login in the **Keychain** rather than a file, Cleat bridges that token into the box for you on launch.

### 2. Use it

```bash
cd ~/your-project
cleat
```

That's it. You're in Claude Code with permissions off, in this project's box.

Run Cleat from a project folder. It refuses to start a box of your home folder
or of a folder that holds it: there the box would write every file of your home
folder. It refuses Cleat's own config folder (`~/.config/cleat`, or `cleat`
under the `XDG_CONFIG_HOME` you set) and a folder that holds it for the same
reason: the box would write Cleat's own config. It refuses your Claude folder
(`~/.claude`), every folder inside it and every folder inside Cleat's config
folder too, but for the copy of a fork box. `cleat stop` and `cleat rm` still
work there.

---

## Usage

### Daily workflow

```bash
# Start a new session
cd ~/my-project
cleat

# Resume your last session
cleat resume

# Resume the conversation a session end named
cleat resume --id 3f2a9c1e

# Check what's running
cleat ps

# Stop when done (keeps container for resume)
cleat stop

# Remove the container when you want a fresh environment.
# Session history lives on the host at ~/.claude/projects/<key>/
# and is NOT touched by cleat rm. `cleat resume` after rm
# auto-creates a fresh container and picks up where you left off.
cleat rm
cleat resume
```

### Multiple projects at once

Each project gets its own isolated container:

```bash
# Terminal 1
cd ~/backend && cleat

# Terminal 2
cd ~/frontend && cleat

# See all running containers
cleat ps
```

```
  Cleat containers:

    ● cleat-backend-1a2b3c4d
      Up 12 minutes
      /Users/you/backend

    ● cleat-frontend-5e6f7a8b
      Up 3 minutes
      /Users/you/frontend

  Resume with: cd <project-dir> && cleat resume
```

### Boxes: multiple sandboxes per project

A **box** is a named, isolated container scoped to the current directory. By
default every box mounts the **same** live files (a fork box is the exception,
see below), but each has its own capabilities, writable
layer and Claude session, so a locked-down `dev` box can run beside a `ci` box
that has the Docker socket, over the same repo. The agent in `dev` can't reach
the Docker socket that `ci` holds.

```bash
cleat start                        # the default box (main)
cleat start ci --desc "docker box" # a separate ci sandbox
cleat config ci --enable docker    # give just the ci box the docker cap
cleat resume dev                  # resume the dev box's last session
cleat resume dev --id 3f2a9c1e    # resume one conversation of the dev box
cleat status                      # list this project's boxes
```

The token after a verb is a box name (lowercase letters, digits, `-`, `_`),
never a path. `cleat` always operates on the current directory. The default box
is byte-identical to the pre-boxes container, so existing projects keep working
unchanged. Per-box config lives in `[box.<name>.<kind>]` sections of the one
project `.cleat`. A declared section replaces the project default rather than
merging it, so a box can hold *fewer* caps than the project. See **Per-box
capabilities** below. One caveat: by default every box shares one Claude login
(see **Getting started**). A box isolates host capabilities and the writable layer. To give
a box a login of its own, pin it with `cleat account` (see **Accounts** below).

### Forked workspaces

A box normally shares your live project directory. `--fork` gives it its own
copy, so an agent can work without touching your tree.

```bash
cleat start feat-a --fork    # its own copy of the project
cleat start feat-b --fork    # another one, independent
```

Run it a few times and you have several Claude Code sessions on the same project, each in its
own container working on its own files. They still share what every box shares:
your Claude login (unless a box is pinned with `cleat account`) and the host
`~/.claude/plugins`.

A box's workspace is fixed when the container is created, so the flag only does
something at create time. Passing `--fork` to a box that already exists as a
plain box is refused rather than silently ignored, with `cleat rm <box>` as the
remedy. Forking a fork, or pointing the fork root inside the project so the copy
would contain itself, is refused too.

It is a copy rather than a git clone, so submodules, untracked sibling repos,
uncommitted work and `node_modules` all come along. A project with no git
works the same way. Symlinks are copied as symlinks and never followed, so a
project holding `sub/keys -> ~/.ssh` does not put real key bytes in the cage. On
macOS the copy is copy-on-write, so it is close to instant and costs almost no
disk until something changes. Exclude what you do not want with
`[fork] exclude = node_modules` in `.cleat` (`[box.<name>.fork]` to scope the
excludes to one box). An exclude that is an absolute
path, contains `..`, names the workspace root or resolves outside the copy
through a symlink is refused with a warning instead of being deleted.

The launch summary names the copy and how old it is, so a stale fork is never
silent:

```
  Fork:       ~/.config/cleat/forks/cleat-myproj-2f96c884-feat-a → /workspace (copied 3h ago)
```

Move the fork root with `[fork] dir` in your **global** config
(`~/.config/cleat/config`) if your projects live on another volume: copy-on-write
only works within a volume. It is read from the global config only and must be
an absolute path. A `[fork] dir` in a project's `.cleat` is ignored on purpose,
because `.cleat` arrives with a cloned repo and this value is a path Cleat
creates and deletes under.

`cleat rm <box>` frees the container and keeps the copy, since it may hold the
only version of the work. Because it is kept, starting the box again with
`--fork` **reuses** that copy rather than taking a fresh one, so a change to
`[fork] exclude` does not apply until you refresh it.

Worth knowing before you rely on it:

- The copy is a **point-in-time snapshot**. A fork taken an hour ago does not
  have work you did in the live tree since.
- Every running box that can write the project folder (the project's own boxes
  plus any box on a folder above or below it) is **paused while the copy runs**
  and resumed right after. Nothing can swap a folder for a link mid-copy. An
  attached session in one of those boxes freezes for the copy and one line names
  what was paused. If a box cannot be paused the fork is refused and nothing is
  copied.
- Without copy-on-write (Linux without reflink support, or a fork root on a
  different volume) the copy is real duplicated disk.
- `cleat storage` does not see fork copies. It measures the Docker store, while
  the copies live on your filesystem.
- Landing the work is yours. Cleat copies out, it does not merge back.

The copies outlive their boxes on purpose, so they get their own verb. `fork` is
a verb here while `--fork` stays a flag on `start` and `run`.

```bash
cleat fork start feat-a      # create a fork box and launch Claude (= start feat-a --fork)
cleat fork run feat-a        # create it without launching Claude
cleat fork                   # every copy: apparent size, age, is its box still there
cleat fork path feat-a       # bare path, so cd "$(cleat fork path feat-a)" works
cleat fork rm feat-a         # delete one copy and drop the box's fork marker
cleat fork prune             # delete copies whose container is gone, plus any stale marker
cleat fork refresh feat-a    # replace a copy with a fresh one from the project
```

```
  Fork workspaces in ~/.config/cleat/forks

    cleat-demo-ab8ed4e5-feat-a                       412 MB  3h ago     box exists
    cleat-demo-ab8ed4e5-feat-b                        12 MB  2d ago     no box

    2 copies, 424 MB apparent.
    Apparent, not reclaimable: a copy-on-write copy shares blocks with the project until something changes.
    Rows marked no box have no container left. cleat fork prune clears those.
```

Size is **apparent, not reclaimable**: `du` is not copy-on-write aware, so a
fresh copy reports its full size while sharing nearly every block with the
project. `rm` and `refresh` refuse while the box exists, because its container
has the copy mounted at `/workspace`. Both confirm, defaulting to no. Both say
plainly that uncommitted agent work in the copy will be lost.

### Kits: curated Claude pre-configurations, per box

A **kit** is a curated Claude Code setup (a CLAUDE.md policy plus custom
subagents) that you enable for one box with one command. The flagship kit,
`plan-big-execute-small`, adapts the coordinator pattern from
[Anthropic's cookbook](https://github.com/anthropics/claude-cookbooks/blob/main/managed_agents/CMA_plan_big_execute_small.ipynb)
(big models for planning, small models for execution):
run your session on Fable 5.2 (set once with `/model` inside the session) and
it plans and reviews while `worker` and `scout` subagents (Sonnet 5.6 by
default) execute and explore, each in its own context window so the main
session stays lean. Flagship judgment on the plan
and every review, the mechanical bulk billed at the worker model's rate.
For different economics, pin or swap the agent
models under a `[kits]` section in `~/.config/cleat/config`
(`worker_model = haiku`). The planner is always your session's model.

```bash
cleat kit                              # interactive picker: kit, then models
cleat kit list                         # plain library + this project's selections
cleat kit plan-big-execute-small       # or enable directly, for the main box
cleat kit off                          # back to your own config next session
cleat kit show plan-big-execute-small  # read every line it injects, first
```

A kit merges on top of your own config inside the box, so your global
CLAUDE.md and agents keep working: the kit section is appended and clearly
marked, after the section Cleat adds for Claude
([What Claude is told in a box](#what-claude-is-told-in-a-box)) and a
`Cleat box notes` section every box carries with the clipboard-bridge rules. Its content stays off the host: kits live in generated
mask files mounted into the box, nothing kit-related lands in your `~/.claude`
and native `claude` never sees them. Different boxes can run different kits on the
same repo. Kits contain instructions and subagents only, no hooks and no settings.
Whatever they steer the agent to do happens inside the cage.
What a box sees of the rest of your `~/.claude` is under
[What a box sees of `~/.claude`](#what-a-box-sees-of-claude).

### Accounts: two Claude logins, one command to switch

Each Claude account has its own usage limit. With two of them the only way to move between them is `/login`, in a browser, both directions, every time one runs out. `cleat account` gives each login a name and pins a box to one of them.

```bash
cleat account work2      # pin this box to a login called work2
# start the box and run /login once (or run cleat login). That login is remembered under the name

cleat account            # picker: switch, rename or remove, → for the trash
cleat account work1      # back to the first one, no browser
cleat account default    # unpin: back to your shared login
```

Only the login moves. Conversations, project history and settings are identical on both accounts, by construction rather than by copying: a switch relocates Claude Code's credential store for that box and nothing else. So you can hit a limit mid-conversation, switch, then carry on in the same conversation.

Switch a box that has a Claude session running and the command hands it over. Cleat first shows what the handover costs: anything typed there but not sent, any background agent or monitor the box runs and a first reply on the new account that rereads the whole conversation without a prompt cache. It asks `Hand over?`, stops the session, moves the login and lets that terminal reopen the same conversation on the new account. `--yes` skips the question. `--now` also restarts a session that is mid-turn or waiting for an answer. A reply in progress is lost and a pending question closes unanswered. The conversation reopens straight into the chat with no resume question in the way, so you type continue there. A box running the amd64 image under Rosetta on Apple Silicon is judged the same way as a native one. When the box runs a Claude Code version the handover has not been driven end to end against, Cleat names that version before it asks.

The pin is per box, because the limit is per account and you probably have several boxes open. One can move to the fresh account while the others keep draining the first. The picker's first row is always your shared login, so a pin is never a one-way door.

Removing a login is never an unlink: it goes to a trash kept for 30 days. `→` in the picker crosses to it and `←` comes back, the same two keys `cleat session` uses. Each row still says whose login it was and when it went. `⏎` puts it back. Remove your last account and the picker opens the trash rather than dropping you at a shell prompt, because that is the only place it can be got back from.

A login a box had that no account could save is kept too, not deleted. It goes to a held area for 30 days, on the same clock as the trash. Cleat holds one when it cannot prove a refreshed login belongs to its account, when a `/login` inside the box signed in as a different account or when a login is left behind in a box you removed. `cleat account held` lists them with where each came from and why. `cleat account adopt <id> <name>` saves one as an account. A new name creates that account. An existing name takes the login in and holds that account's previous login in its place.

A box created before this feature has no credential mount. Cleat says so and tells you to recreate it once with `cleat rm <box>`, rather than half working: without the mount, `/login` would write the store inside the container where `cleat rm` destroys it. Until you do, `cleat status` and the launch summary both call the pin not in effect rather than naming an account the box is not using. The recreate keeps your conversations, trust and env, which live on the host. It does not keep what you installed inside the box, so move that into a `[setup]` section first.

Upgrading to a build that has this feature does nothing by itself: no image rebuild, no container recreate. A box picks up its credential mount the next time it is recreated for its own reasons.

Claude Code refreshes its own token about every eight hours, inside the box. Every attach stages the stored login in and every detach takes the refreshed one back out, newest wins. `cleat rm`, every recreate and `cleat nuke` do that before they touch a run directory, so a refresh never sends you back to a browser. A `/login` run in a `cleat shell`, or `cleat login` itself, is saved to the pinned account the same way.

Logins live in `~/.config/cleat/accounts`, not in `~/.claude`, so no box can read the account store. Only the pinned account's login is staged into a pinned box. The shared login is still mounted into every box (`~/.claude` on Linux and WSL2, `~/.config/cleat/login` on a Mac), so a pinned box can also read that one when it exists.

The list shows usage when it can back it up: live while that account's own access token is alive, a timestamped snapshot when it is not. Once a reset time has passed it says the window reset rather than showing a stale percentage. It never refreshes a parked login to draw a bar, because the refresh can rotate the token.

One thing a mid-conversation switch costs: Claude Code ties a conversation to the account that started it. Resuming one on the other account keeps the local transcript and `--resume` as they were. What stops is that conversation's server-side history being backfilled from the switch point. Cleat says so every time.

### Sessions: list, rename and delete conversations

The Claude Code CLI can rename a conversation but not delete one. `claude project purge` takes a whole project at once. `claude rm` removes a background job and keeps its transcript. An automatic sweep deletes by age (30 days by default) with no off switch. Cleat already creates and owns the directory those transcripts live in, so it can work one at a time.

```bash
cleat session                    # list this project's conversations, with sizes
cleat session rm 3b9e41d7        # move one to the trash
cleat session trash              # see what is in the trash
cleat session restore 3b9e41d7   # change your mind, within 30 days
cleat session rename 3b9e41d7 --title "checkout flow"
```

```
  Claude sessions (shop)
  ~/.claude/projects/shop-4c2d9a7e

  ▸ 20h ago     1007 MB 3b9e41d7  checkout-flow
    3d ago        91 MB c05f2a18  flaky-tests
    4d ago       248 MB 7d6e0b93  api-cleanup
    27d ago       11 MB e1a4c7f2  docs-pass

  4 sessions  → trash (2)
  ↑/↓ move  ⏎ rename or delete  q close
```

On a terminal that list is a picker: `up`/`down` to move, `enter` to open Rename / Delete / Cancel, `right` to open the trash, `q` to leave. Piped or redirected it prints the rows and exits, so it doubles as the dry run for `rm`.

An action keeps you in the list. Rename one and it redraws with the new name on the row you were on. Delete one and it redraws without that row, with the cursor on whatever took its place, so clearing out a long history is one run rather than several. The receipt stays above the list.

The trash is the second view of the same list. `right` opens it and `left` comes back. It shows what you deleted, how long ago and how much it holds. `enter` puts one back. Delete the last conversation in a project and Cleat shows you the trash rather than dropping you at a prompt. `cleat session trash` prints the same list without a terminal.

The list fills the window, showing as many conversations as the terminal has room for or as many as you have, whichever is fewer. Resize the window and press any key and it reflows. On a pane too narrow to lay a row out, Cleat says so in one line and prints the plain list instead of a picker whose rows would wrap, each row cut to the window. A window made that small while the list stands does the same.

The size column is why the list is useful. A conversation is a transcript **plus** a sibling directory of subagent transcripts and tool results. That sidecar is usually several times bigger, so the sizes shown add both and a delete always takes both. They are apparent sizes, the same caveat `cleat fork` carries.

Deleting moves the conversation to a trash in `~/.config/cleat/session-trash/`, outside every folder a box can see. It prints how to undo it. It refuses while the box has a live Claude session. It also refuses when Docker cannot tell it whether the box is running, because a transcript removed while Claude is writing to it is lost silently. Without a terminal it shows what would go and deletes nothing unless you add `--yes`.

Restoring resolves the id against the trash, so the short id the delete printed is the one that works. It never overwrites a conversation that has come back under the same name.

Only a real session id is ever touched. That directory also holds this project's Claude memory. Nothing in `cleat session` can reach it.

Listing works with Docker down, which is usually when you want it.

### See the app: `cleat open`

Claude starts a dev server in the box. On your machine, in the same project:

```bash
cleat open 5173
```

```
  ✔ http://localhost:5173 → port 5173 in box "main"
    Opened in your browser.
    It closes when the last session in the box ends.
    End it sooner: cleat open --close 5173
```

- `cleat open` with no port lists what listens in the box: the forwards it has open first, then `cleat open <port>` for each port a server listens on, at most 20 and then how many more. With exactly one such port, a session in the box and you at the terminal, it asks whether to open it. Enter says yes. What it prints are numbers it read, never text from the box.
- A forward of a port nothing listens on yet still comes up and says so on one line. It connects once the server starts.
- The forward answers at `http://localhost:<port>` on this machine only. Cleat binds 127.0.0.1 and ::1 and nothing else. It answers on `127.0.0.1` too, but only `localhost` is supported: Next.js drops its reload socket on the other.
- A port taken on your machine moves up and the line says so: `Port 3000 is taken on this machine. Using 3001.` `cleat open 8080:3000` picks the port on your machine and refuses one that is taken. A box port under 1024 gets one from 8080 up.
- `--box <name>` names a box. A bare number is always a port. `--no-browser` prints the link and opens nothing. Off a terminal no browser opens and the URL stands alone on a line of its own, for a script.
- It needs a running box with a session in it (`cleat`, `cleat resume` or `cleat shell` in another terminal). The forward lives while one runs. It ends with the last one, on `cleat open --close <port>` or when the box stops. `cleat open` never starts or changes a box.
- When the last session of the box ends, its terminal says so after its own lines, one line a forward: `Closed http://localhost:5173 → port 5173 with the session.` A session that ends while another runs in the box leaves every forward up and says nothing. A dev server started in the session keeps running in the box (measured on Linux): a new session and `cleat open` reach it again.
- A forward that ends where no command could say so (the box stopped from outside, Docker went away, the last session was killed, its relay died) is told once by the next `cleat open`, `cleat status` or session of that box, before anything else: `Forward http://localhost:5173 of box "main" ended: the box stopped.`
- `cleat open --list` shows the live forwards of every box of the project, each with its URL, its box port and its box. `cleat open --close --all` ends every forward of the box (`--box <name>` for another). `cleat status` shows each live forward as a dim row under its box, a named box too when Docker is down. All three read this machine's own state, so they work with Docker down.
- A box with a live forward is never stopped as idle at the start of another session. The check reads this machine's own state and asks Docker nothing.
- `cleat stop` and `cleat rm` end the forwards of their box before they touch Docker. A `cleat open` of that box still coming up is waited for (at most 14 seconds), so its forward is closed and named too. `cleat stop-all`, `cleat clean` and `cleat nuke` end every forward on this machine. Each says what it closed, one line a forward. None waits more than 15 seconds for the forwards to end. They need no Docker for it.
- Bounds: 32 open connections per forward and 8 forwards on this machine, over every box and project. Past 32 a new connection is reset at once. Past 8 `cleat open` refuses and names `--close`.
- A new connection that Docker does not answer within 10 seconds (an engine that froze) is reset, so the browser does not hang on it. The forward stays and serves again once Docker does. No timer ends a connection that has been answered, however long it is idle or streams.
- A client that closes its sending side and then reads the answer (a scripted client, `nc -N`) gets it: the box side reads on for up to 5 seconds after the end of what the client sent, then ends.
- It needs `python3` on your machine and `/usr/bin/python3` in the box, which the image has. On a Mac without Apple's Command Line Tools it says so and names `xcode-select --install`.
- Exit status 0 when the forward is up, an open one was reused or the list was printed. 130 on Ctrl-C while it asks the box or waits for the forward. 1 for everything else.

What it opens. A forwarded port is as exposed as the same dev server run on your machine at `127.0.0.1`: other programs and other users of this machine can connect, nothing on the network can. The page belongs to the box and runs in your browser with your browser's network. For a box under an egress policy that is a way out of the cage. `cleat open` says so in amber every time. Browsers keep cookies by host, not by port: a page on `localhost:3000` gets the cookies of every other app you use on `localhost` and its script can read those not marked HttpOnly. A program on this machine that later listens on the same port with a wildcard address can lose its `localhost` clients to the box. The limits of the browser bridge do not apply to a page you opened.

`cleat open` is not egress open mode, which is `cleat egress open`.

### Egress: pick the hosts a box may reach

Off by default. A box reaches any host on any port, the same as every box on your machine today. When the work is sensitive, you can turn a box into a caged box: it keeps no network of its own and a small gateway in front of it proxies only the hosts you allow, on port 443 and nothing else. One policy covers every box. Until you turn it on, nothing about your boxes changes.

```bash
cleat egress                     # pick what every box may reach (a terminal editor)
cleat egress allow github npm    # or name packs on the command line: turns it on, mode strict
cleat egress status              # what is saved and what it does not cover
cleat egress off                 # give this box a normal network back (it recreates the box)
```

`cleat egress` with no arguments opens an editor under your prompt. The four choices are the whole decision for most people: no limits, a strict policy of development tools, Claude Code only or a custom pick:

```
  Cleat egress (what every box may reach)
  Claude Code's own 5 hosts are always allowed.

    ○ No limits           any site, nothing blocked                       now
  ▸ ● Development tools   GitHub, npm, PyPI, apt and the usual registries
    ○ Claude only         nothing but Claude Code itself
    ○ Custom              pick services and sites yourself

    Boxes reach GitHub, GitLab, npm, PyPI, apt and the
    other everyday tools over HTTPS. Nothing else.
    ! Not a wall for data: a token in the box can still
      push through them.

  On save: 49 hosts allowed, was no control
  ↑/↓ move  → open  ⏎ save  q cancel
```

Custom opens five groups (Code hosting, Package registries, System packages, Cloud and More tools) where you tick a service or type a host of your own. Off a terminal the editor cannot draw, so a pipe prints the status instead and changes nothing. There `cleat egress allow <pack|host>...` and `cleat egress deny <pack|host>...` do the same job from the command line. The first `allow` turns the policy on in strict mode.

**The five Claude Code hosts are always on.** `api.anthropic.com`, `claude.ai`, `claude.com`, `platform.claude.com` and `code.claude.com` make up a core pack that no mode removes and `cleat egress deny` refuses to touch. `cleat egress packs` prints every pack and every host it carries, each with a measured class word.

**Three modes and one word you never write.** `strict` allows only the hosts you listed, on port 443. `open` allows any TLS name on port 443 and logs every destination, which is a log and not a boundary. `off` is full network egress, the default. A per-box file that carries no `mode` line inherits the global mode. `inherit` names that state but is never a value you write: the policy reader accepts only `strict`, `open` or `off` and refuses any other word, so writing `mode = inherit` would stop the box from starting.

**The policy is global and a box cannot reach it.** It lives in `~/.config/cleat/config` under an `[egress]` section, host-side, where the status screen says plainly `host-side, the box cannot read or write it`. A project `.cleat` cannot hold it: egress is not a project capability. One box can differ from the rest with `cleat egress <box>` or `cleat egress allow --box <name>`, which writes a small per-box file under `~/.config/cleat/egress-boxes/`. `cleat egress <box> --inherit` drops that file and the box follows the global policy again.

**What a caged box is.** When a policy applies, Cleat creates the box with `--network none` and the `NET_RAW` capability dropped, mounts a read-only socket at `/run/cleat-egress` and runs a separate gateway container that holds the only route off the machine. The gateway allows the hosts in your policy on port 443 and refuses everything else. Port 80 carries no TLS handshake to check, so nothing on it is allowed in any mode. IP literals are refused, a name is always required. Any name that resolves to a private, loopback or link-local address is refused at connect, listed or not. A client in the box that is denied gets an HTTP 403 whose first line is `cleat egress: <host> is not on the allowlist`, so the agent sees a policy decision rather than a network outage.

The `docker`, `ssh` and `hooks` capabilities reach networks a policy cannot govern, so each is refused while a policy is on. `hooks` can be let through for a box with `CLEAT_EGRESS_ALLOW_HOOKS=1` set when the box is created, which the status screen then reports as a void claim for that box.

**At launch you always see where you stand.** The summary prints an `Egress:` row on every start, after the capabilities:

```
  Caps:       git
  Egress:     off  ·  full network egress
```

A caged box reads `Egress:     strict  ·  <n> hosts, <n> packs`, or `Egress:     open  ·  every TLS host allowed, every host logged` in amber. `cleat status` shows an `Egress:` row too.

**Engines.** Egress control is validated on Docker Desktop for macOS. What its validation has covered, step by step, is recorded in [docs/egress-validation.md](docs/egress-validation.md). On Docker Desktop for Windows or Docker Engine on Linux (rootful) the design is supported but not yet checked on that platform, so a box with a policy refuses to start rather than claim a cage Cleat has not tested: `Egress control is not validated on this Docker engine yet`, with `Run without it:  cleat egress off`. On every other engine (Docker Desktop on Linux, rootless Docker, a VM engine like Colima, Docker inside WSL, a remote endpoint) it reads `Egress control is not available on this Docker engine` and refuses the same way. Both refusals give the address of that record, `https://github.com/cleatdev/cleat/blob/main/docs/egress-validation.md`. On any engine, a box with no policy is unaffected.

**When something is denied.** The session end reports what the policy turned away. The hosts the tools call on their own (`downloads.claude.ai` and `raw.githubusercontent.com` at Claude Code's start, `cafe.github.com` for the GitHub CLI usage report) are named apart as no warning. Everything else is counted on an amber line. When a host no pack carries is on it, the report says where such a host often comes from: an MCP server of your Claude config, which the box copies and Claude Code calls at every start. `cleat egress allow <host>` lets it through. A refused TLS handshake is flagged in red as a security event, not a policy denial. To dig in: `cleat egress why <host>` names the reason and the fix, `cleat egress log` prints every decision with timestamps, `cleat egress test <host>` asks the running gateway whether a host is allowed and `cleat egress audit <host>` classifies a host by dialing it from your machine.

**What the policy does not cover.** The status screen is honest about the channels egress does not police, under a `Not covered by egress policy` heading: the browser bridge (in the state of the project's `[browser]` where a person approved one), the box's OAuth store (which holds a refresh token this policy cannot reach), Claude Code's web search (which runs on Anthropic's servers, so the proxy sees one allowed connection and not the search), the clipboard and the mounted working tree itself. As it says, `Anything you do allow can still carry data out.` `cleat account`'s own calls to `api.anthropic.com` run on the host, outside the policy, so they never show in the log.

**Opening up and turning it off.** `cleat egress open` allows every TLS name for one run of the box and logs each one, with no recreate. `cleat egress off` gives the box a real Docker network back, which it can only do by recreating the box: `Box <box> recreated with a normal network. Egress control stays off for it:  cleat egress <box> turns it back on.` Your workspace is untouched, but anything installed inside that box since it was created is gone, the same as `cleat rm` followed by `cleat`.

**Upgrading.** The release that ships egress control changes what is in the box image. After the on-start upgrade offer or a Homebrew upgrade, the next start on a terminal says `Cleat image is out of date` and asks whether to refresh it (`Refresh the image now?`, default yes). A yes recreates that project's box. A no keeps it and the question returns at the next start. `cleat update` on a git install fetches the new image itself, so after it nothing is asked unless that download failed. The box of every other project is asked once at its own next start, since it still runs the image it was made from (see **A box made from an older image** below). A box you put under a policy has to be made again to be caged: its next `cleat start` or `cleat resume` on a terminal offers that (`Recreate <box> under the policy now?`). Your workspace is untouched either way.

### Command reference

#### Quick start
| Command | Description |
|---|---|
| `cleat` | Build + run + launch Claude Code (all-in-one) |
| `cleat start [box]` | The same as `cleat`, for the default box or a named one |
| `cleat resume [box]` | Resume the most recent conversation not open in another terminal, keeping its 1M context when it had one (recreates the container if `cleat rm` was run since: sessions persist on the host) |
| `cleat resume [box] --id <id>` | Resume exactly the conversation the id names, the one a session end printed or `cleat session` lists. A conversation open in another terminal is refused with the name of that terminal |

#### Lifecycle
| Command | Description |
|---|---|
| `cleat run [box]` | Create and start the box without launching Claude Code |
| `cleat stop [box]` | Stop this project's container (keeps it for resume) |
| `cleat rm [box]` | Stop and remove container permanently (session history on the host is preserved) |
| `cleat stop-all` | Stop all Cleat containers |
| `cleat build` | Build the Docker image |
| `cleat rebuild` | Force rebuild the image from scratch |
| `cleat upgrade-claude [stable\|latest\|VERSION]` | Update the bundled Claude Code in place (default `latest`). Offers to recreate the current container |
| `cleat clean` | Stop everything and remove the image |
| `cleat prune` | Remove stale cleat images (boxes and other projects untouched) |
| `cleat prune --cache` | Also clear the shared Docker build cache (regenerable, all projects). Typed flag + default-No confirm |
| `cleat storage` | Read-only Docker disk breakdown: fill bar, cleat vs shared vs other projects |
| `cleat nuke` | Remove **all** Cleat containers and images, plus the shared build cache |

#### Capabilities
| Command | Description |
|---|---|
| `cleat config` | Open the `.cleat` editor: a keyboard screen for capabilities, resources and the egress switch |
| `cleat config --list` | List capabilities and resources (memory, cpus) and their status |
| `cleat config --enable <cap>` | Enable a capability (e.g. `git`, `ssh`, `env`) |
| `cleat config --disable <cap>` | Disable a capability |
| `cleat config --memory <val>` | Set the box memory ceiling (`default` clears it) |
| `cleat config --cpus <val>` | Set the box CPU limit (`all` clears it) |
| `cleat config --project --enable <cap>` | Project-level config (saved to `.cleat`) |
| `cleat config <box> --enable <cap>` | Per-box config (writes `[box.<box>.caps]` in `.cleat`, replacing the project set for that box) |
| `cleat config <box> --list` | Per-box view: names the box and marks each value declared or inherited |

In the global scope the editor's last row, **Also write these to this project's .cleat**, writes your current caps and resources into `./.cleat` so a per-project config never has to be hand-written. It preserves the rest of the file (an existing `[setup]`, any `[box.*]` sections). What it writes is your edit, so it is approved as written. Anything else in the file stays waiting for your approval.

For a project, `cleat config` shows what is in force: the approved copy. A project with no approval shows nothing ticked. When `.cleat` holds changes nobody approved, the editor and `--list` say so in one line that names `cleat trust`. A change you make through `cleat config` is yours: the rows you turn go into `.cleat` and into the approved copy, each on its own content. The file is never rewritten with the whole list on the screen, so a line a box wrote stays in the file and stays waiting. A save with nothing turned writes nothing. An edit that cannot reach the approved copy says so and ends with status 1: before any write when another cleat is moving approvals, when Cleat cannot write its store or when the store lies inside a folder a box writes, after the write with `The change is in .cleat, not in the approved copy. Review it: cleat trust`.

#### Workspace trust
| Command | Description |
|---|---|
| `cleat trust [path]` | Show everything the project's `.cleat` asks for, then ask once. Off a terminal it approves only with `--yes` |
| `cleat trust --show [path]` | Print what `cleat trust` would ask about in full (every box and every setup line) without asking, then the approved `.cleat`, what waits in the file and the approved `[setup]` as it runs |
| `cleat trust --revert [path]` | Write the version you approved back over `.cleat`. Asks first (default no), needs `--yes` off a terminal |
| `cleat trust --list` | List the projects with an approved `.cleat` (yellow = the file has changes that wait) |
| `cleat untrust [path]` | Remove the project's approved `.cleat` |

#### Kits
| Command | Description |
|---|---|
| `cleat kit` | Interactive picker: pick a kit, then its agent models (TUI, like `cleat config`) |
| `cleat kit list` | Plain kit library and this project's selections |
| `cleat kit <name> [box]` | Enable a kit for a box (merges on top of your config, next session) |
| `cleat kit off [box]` | Disable the box's kit (back to your own config) |
| `cleat kit show <name>` | Print everything a kit injects |

#### Setup
| Command | Description |
|---|---|
| `cleat setup [box]` | Run this project's `[setup]` provisioning now (the box must already be running) |
| `cleat setup [box] --show` | Preview the payload, trust state and marker state without running anything |

<a name="flags-apply-to-start-run-resume-claude-shell-login"></a>

#### Flags (apply to `start`, `run`, `resume`, `claude`)
| Flag | Description |
|---|---|
| `--cap <name>` | Enable a capability for this session only |
| `--env KEY=VALUE` | Pass environment variable to container |
| `--env KEY` | Inherit from host environment |
| `--env-file PATH` | Load env vars from file |
| `--trust-project` | Approve the capabilities, resources, fork excludes and env-file host variables of the project's `.cleat` without a question |
| `--trust-setup` | Approve the project's `[setup]` without a question |
| `--desc <text>` | Set the box's description at start (host-side, never recreates) |
| `--fork` | Give the box its own copy of the project instead of the live tree (create time only) |

#### Forks
| Command | Description |
|---|---|
| `cleat fork start [box]` | Create a fork box and launch Claude Code (the same as `start <box> --fork`) |
| `cleat fork run [box]` | Create it without launching Claude Code |
| `cleat fork` | List every workspace copy (size, age, whether its box is left). `cleat fork list` does the same |
| `cleat fork path [box]` | Print a copy's path (`cd "$(cleat fork path feat-a)"`) |
| `cleat fork rm [box]` | Delete a copy and drop the fork marker |
| `cleat fork prune` | Delete copies whose container is gone |
| `cleat fork refresh [box]` | Copy the live project again (after changing `[fork] exclude`) |

#### Browser
| Command | Description |
|---|---|
| `cleat browser origins` | List the origins a box may ask your host to open, including any you added and any entry ignored. It also says what the `[browser]` of this project's `.cleat` makes of them. `cleat browser` alone does the same |
| `cleat browser allow <host>` | Add one origin for every box. Stored under `[browser]` in `~/.config/cleat/config` |

#### Egress
| Command | Description |
|---|---|
| `cleat egress [box]` | The hosts a box may reach. Off until you turn it on. Opens the editor on a terminal, prints status on a pipe |
| `cleat egress [box] --list` | The effective policy, global or for one box |
| `cleat egress status [box]` | What is saved and what it does not cover |
| `cleat egress packs` | Every pack and its hosts, with their classes |
| `cleat egress allow <pack\|host>...` | Add to the policy (turns it on, mode strict) |
| `cleat egress deny <pack\|host>...` | Take out of the policy |
| `cleat egress <box> --inherit` | Drop a box's own additions (`--yes` on a pipe if it widens) |
| `cleat egress audit [host]` | Classify a host you type (dials it from this machine) |
| `cleat egress why <host\|pkg> [box]` | Why a host was denied, with its fix |
| `cleat egress test <host> [box]` | Ask the running gateway whether it allows a host |
| `cleat egress log [box] [--refused]` | Every decision, reason-coded (`--refused`: security codes) |
| `cleat egress reload [box]` | Push the saved policy to a running gateway |
| `cleat egress restart [box]` | Replace a box's gateway (`--shim`: the relay, `--pull`: fetch first) |
| `cleat egress review [box]` | Accept pack changes held by an upgrade (`--yes` on a pipe) |
| `cleat egress open [box]` | Allow every TLS name this session, logged (`--always`: every box) |
| `cleat egress off [box]` | Give the box a normal network back (it recreates the box) |

`--box <name>` targets a box whose name is also a subcommand, like `status`. The policy lives in `~/.config/cleat/config [egress]`, never in a project `.cleat`.

#### Interact
| Command | Description |
|---|---|
| `cleat claude [box]` | Attach Claude Code to a running container |
| `cleat shell [box]` | Open bash inside the container |
| `cleat login [box]` | Sign in to Anthropic by running `claude auth login`. A pinned box saves the login to its account |
| `cleat logs [box]` | Tail container logs |
| `cleat open <port>` | Forward a port of the box to `localhost` on your machine and open your browser. Also `<hostport>:<port>`, `--box <name>`, `--no-browser`, `--close <port>`, `--close --all` and `--list`. With no port it lists what listens in the box. See [cleat open](#see-the-app-cleat-open) |

#### Accounts
| Command | Description |
|---|---|
| `cleat account` | Picker for this project's default box: switch, rename or remove a login |
| `cleat account <name> [box]` | Pin a box to a named login, creating it if new. A live session in the box restarts on it (`--yes` skips the prompt, `--now` restarts mid-turn) |
| `cleat account default [box]` | Unpin a box, back to your shared login |
| `cleat account list [box]` | Plain list of stored logins, marking the pinned one |
| `cleat account rename <old> <new>` | Rename a stored login. Every box pinned to it follows |
| `cleat account rm <name>` | Move a login to the trash, with `--yes` to skip the prompt |
| `cleat account restore <name>` | Bring a removed login back (30 days) |
| `cleat account trash` | List removed logins. The picker reaches the same list with `→` |
| `cleat account held` | List logins kept aside instead of deleted (30 days) |
| `cleat account adopt <id> <name>` | Save a held login as an account (a new name creates it) |

#### Info
| Command | Description |
|---|---|
| `cleat status` | Show this project's boxes, image and auth status |
| `cleat describe [box] [text]` | Show or set a box's description (host-side, never recreates) |
| `cleat session [box]` | List this box's Claude conversations with the disk each one really costs, then rename or delete one |
| `cleat session rename <id> [box]` | Give a conversation a name, or `--title <text>` to skip the prompt |
| `cleat session rm <id> [box]` | Move a conversation and its subagent data to the trash, with `--yes` |
| `cleat session trash [box]` | List what has been deleted and not yet swept |
| `cleat session restore <id> [box]` | Bring a trashed conversation back (30 days) |
| `cleat ps` | List all Cleat containers (running and stopped, with a box column) |
| `cleat update` | Check for updates and install the latest version (a Homebrew install runs `brew upgrade` instead, or prints it when `brew` is off `PATH`) |
| `cleat version` | Show current version |
| `cleat install` | Symlink `cleat` to `/usr/local/bin` |
| `cleat uninstall` | Remove the symlinks |

All commands operate on the current working directory. The optional `[box]` is a
named sandbox for the project (default: `main`). See **Boxes** above.

Cleat keeps the folder you ran it in as the project and then works from `/`:
no host tool it starts and no helper a session leaves running stands in the
project. A relative path you type (`--env-file .env.local`, `cleat status ../web`,
`cleat trust ./web`) is still read against the folder you ran Cleat in. A
relative `HOME` is refused and a relative `XDG_CONFIG_HOME` is ignored, so the
config folder is never inside a project. A relative `SSH_AUTH_SOCK` is not
forwarded. Cleat refuses to make a box of `/`, of your home folder or of its own
config folder (see **Getting started**). A session opened by an earlier
Cleat keeps its old helpers until it ends: when one still runs for a box, a new
session of that box says so in one line. End it.

---

## How it works

### Architecture

```
┌──────────────────────────────────────────────────────────────┐
│  Your machine                                                │
│                                                              │
│   ~/.claude ──────────────┐  (login, settings, sessions)     │
│   ~/my-project ───────────┼──────────────────────┐           │
│                           │                      │           │
│  ┌────────────────────────┼──────────────────────┼───────┐   │
│  │  Docker container      │                      │       │   │
│  │                        v                      v       │   │
│  │  /home/coder/.claude        /workspace                │   │
│  │                                                       │   │
│  │  Claude Code (--dangerously-skip-permissions)         │   │
│  │                                                       │   │
│  │  Can: read/write project, install packages, run cmds  │   │
│  │  Cannot: reach the rest of your host or other         │   │
│  │  projects (unless a capability opens it)              │   │
│  └───────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────┘
```

### Components

| File | Purpose |
|---|---|
| `bin/cleat` | CLI script (symlinked as `cleat`) |
| `docker/Dockerfile` | Node.js bookworm-slim image with Claude Code (native installer) |
| `docker/entrypoint.sh` | Maps host UID/GID into the container so files are owned by you |
| `docker/clip` | Clipboard shim: writes to the file bridge (primary) or the OSC 52 daemon (fallback). Symlinked as `pbcopy`, `xclip` and `xsel` |
| `docker/clip-daemon` | Background daemon: relays clipboard data to the host terminal via OSC 52 (fallback for terminals that support it) |
| `docker/open-bridge` | Browser shim, installed as `open`, `xdg-open` and `sensible-browser`: hands a URL to the host watcher |
| `docker/cleat-egress-shim` | The relay of a box under an egress policy: carries each connection to the egress gateway and decides nothing |
| `docker/gateway/` | The egress gateway image that enforces a box's policy (only a box under an egress policy uses it) |
| `docker/CLAUDE.md` | User-level instructions for Claude Code (clipboard usage, paste limitations) |
| `install.sh` | One-line installer (`curl \| bash`) |

### What happens when you run `cleat`

1. **Pulls or builds the Docker image** (first run only): pulls the prebuilt multi-arch image, or builds it locally when none is published. The image holds Node.js, Python, Git, the GitHub CLI, the Docker CLI with Compose, jq, socat and Claude Code, with passwordless sudo so the agent can install anything
2. **Starts a container** named `cleat-<dirname>-<hash>` (hash derived from the full project path) with your project mounted at `/workspace`
3. **Maps your UID/GID** into the container so files created by Claude are owned by you on the host
4. **Mounts `~/.claude`** for your login and settings. On a Mac the box gets a Claude folder of its own, filled from yours (see [What a box sees of `~/.claude`](#what-a-box-sees-of-claude)). Your instruction files (CLAUDE.md, agents, commands, skills, plugins) are read-only in the box. Each project keeps its own conversations and its own `~/.claude.json`. A box pinned with `cleat account` reads its own login
5. **Starts the clipboard bridge**: a host-side watcher and a shared file mount so `pbcopy`/`xclip`/`xsel` relay to your host clipboard
6. **Launches Claude Code** with `--dangerously-skip-permissions` inside the box

### Security hardening

Containers run with these protections by default:

- `--pids-limit 4096`: a fork bomb stays inside the box
- A per-box memory ceiling (a quarter of your Docker VM's memory, clamped to 4–8 GB, or 2 GB when Docker does not report its VM size) with swap disabled. A runaway process OOMs inside its own box instead of swap-thrashing every session at once. Set it with `cleat config` (the arrow-key editor has a Resources group) or `cleat config --memory 4g --cpus 2`, or hand-write a `[resources]` section in `~/.config/cleat/config` or `<project>/.cleat` (`[box.<name>.resources]` to change one box). The editor's choices are built from your actual machine. Cpus come from the core count Docker reports. On a VM bigger than 8 GB the memory ring climbs in real stops to the VM's size, so a 24 GB VM can be asked for all 24 GB. Past 8 GB it annotates instead of blocking, with a note that gets blunter as the number climbs and the full reason at the whole-VM value (a box that grows into everything starves the daemon and the VM's own OOM killer starts firing). Repo-supplied values apply once you approve them and are capped (8g memory, your core count for cpus). CPU is unlimited unless you set it, since an idle core costs nothing. If a session is ever OOM-killed (often a test runner spawning one worker per host core), Cleat says so and how to fix it: raise `memory`, cap workers (`jest --maxWorkers=2`) or set `cpus`
- `--init`: a real PID 1 reaps orphaned processes, so long sessions can't wedge on zombie buildup and `cleat stop` is instant
- Numeric UID/GID validation in the entrypoint to prevent injection attacks
- Node.js bookworm-slim base image, pinned by digest, so it changes only in a release

Images are published multi-arch (amd64 + arm64): Apple Silicon runs natively, never under emulation. `cleat prune` clears cleat's own stale images (cleat also offers this automatically when they pile up). Boxes and other projects' images are never touched.

Closing a terminal ends the session but leaves the box running, still reserving its memory ceiling. On every interactive start, Cleat stops other idle boxes that are safe to stop (detached, no agent running, idle past a 30-minute grace) and tells you what it freed. A box working unattended (terminal left open, agent still running) is never touched. A stopped box comes right back with `cleat` in its project. On a Mac a box that an older Cleat made does not come right back: its next start makes it again. The line of the sweep says so. Disable with `CLEAT_NO_IDLE_SWEEP=1`. Tune the grace with `CLEAT_IDLE_GRACE_MINS`.

If your Docker VM memory is set too low, or swap is left at the default, Cleat **holds the launch** on a prominent amber banner and waits for you to press Enter, instead of letting the warning scroll past unread into Claude's TUI. It fires only on a genuine config problem (never the transient overload notice) and only on a real interactive terminal, so cron, pipes and CI never block. Press Enter to launch anyway, Ctrl-C to go fix Docker or set `CLEAT_NO_DOCKER_GATE=1` to keep the advisory but skip the hold.

Disk is watched the same way. Every box shares one Docker store, so a box that reads 100% full is really the whole store filling up. When it crosses about 85% full with little free space Cleat drops a one-line advisory naming what you can reclaim (`cleat storage` shows the full breakdown, `cleat prune --cache` clears the shared build cache). When it crosses 95% with under 10 GB free it **holds the launch** like the memory gate, with `CLEAT_NO_DISK_GATE=1` to skip the hold. Both need the free space to be low too (under 25 GB for the advisory, under 10 GB for the hold), so a large disk with plenty left is never held. The fix guidance is written for your engine (Docker Desktop, OrbStack, Colima, native Linux or WSL). If a store is too full for a box to start at all, Cleat catches the out-of-space error and prints the same guidance.

### What a box sees of `~/.claude`

**On a Mac a box has a Claude folder of its own.** Your folder is not mounted.
The box gets copies of your settings, your `CLAUDE.md` and the folders named
below, all read as described here. From your folder itself it gets `plugins`
(read-only) and this project's own sessions. Nothing else you keep at the root of `~/.claude` is in
the box and nothing the box writes there reaches your machine. So a script of a
status line at `~/.claude/statusline.sh` is not there: the launch that makes
the box names the files it finds in the status line and the key helpers of your
settings, three by name and the rest by their count. The plans Claude writes
are kept by Cleat for that box over a recreate and go with `cleat rm`,
`cleat clean` and `cleat nuke`. The login of your boxes is in
`~/.config/cleat/login`. This holds for a box made by this release. One made
earlier keeps the mounts it has until it is made again.

On Linux and WSL2 a box mounts `~/.claude` itself, writable, with the paths
below covered.

Your five user-level instruction surfaces
(`~/.claude/CLAUDE.md`, `agents`, `commands`, `skills` and `plugins`) are
mounted read-only in every box: the agent reads them but can't plant a
host-user-level command, agent or skill that your host `claude` would later
obey. `skills` matters most, because Claude Code loads whatever it finds there
on its own and can invoke it without you typing anything. Author those at
project level (`.claude/agents/`, `.claude/commands/`, `.claude/skills/`)
instead. Plugins you already have stay readable and usable in a box, but installing a
new one from inside a box fails, because that directory is read-only. Install
plugins on the host and every box sees them. Those read-only copies dereference
a symlink right inside one of the folders (a command linked from a dotfile repo
shows up as a real file in the box) but keep a symlink nested inside a skill as a
link, so a skill pointing at `~/.ssh` cannot pull real key bytes into the box. On
a Mac a `commands` folder that is itself a link shows up as real files too. On
Linux and WSL2 a launch refuses such a link, see below. Other projects stay invisible: `~/.claude/projects` holds a full transcript of
every project you have ever run Claude Code on, so a box gets a generated
directory containing only its own project's sessions. Its own session stays
writable, so `--continue` and `--resume` work normally. `file-history`,
`paste-cache`, `uploads`, `backups`, `shell-snapshots`, `session-env`, `daemon`,
`seed-admin`, `sessions`, `tasks`, `jobs` and `hooks` each become an empty
per-box directory, created without group or other write. `hooks` is the one
that matters most. It is also why these are generated empties rather than
read-only views. The `hooks` capability runs your hook commands on the **host**
and the usual way to write one names a script under `~/.claude/hooks/`, so a box
able to write there could rewrite what your host runs. What a box can still
reach is the project you mounted plus your Claude login, which it needs to
authenticate. Fifteen more instruction surfaces at the root of `~/.claude`
(`rules/`, `workflows/`, `output-styles/`, `themes/`, `keybindings.json`,
`loop.md`, `settings.local.json` and eight others) are read-only in a box too.
Six of them show your own content, copied fresh on every create, start and
resume. That copy is stricter: it takes directories and regular files only and
follows no symlink at all. On a Mac a dotfile-repo symlink at one of those names
is not seen in a box. The other nine are empty.

**On Linux and WSL2 a launch refuses a link at one of these names.** They are the
35 names of `~/.claude` a box is given something of its own at: the five
surfaces, the twelve per-box directories, the fifteen others, `settings.json`,
`history.jsonl` and `projects`. While one of them is itself a link, a launch of
any project stops before a box is made, started or removed:

```
  ✖ ~/.claude/settings.json is a link. A box could replace it.
    Not your link? Read what it leads to before anything else.
    Yours? Put a real file or folder in its place, then rerun.
```

A real folder with links inside it is not refused. A box that already runs is not
stopped: `cleat start`, `cleat resume` and `cleat claude` go on into it and two
amber lines name the link. A launch that owes that box a recreate question ends
with the refusal before it asks. Your link is never deleted. On a Mac a link that
leads nowhere stops a launch at `plugins` and at `projects`. One at the other
names does not.

A box created before these masks existed prints a recreate note on every start with the
command for that box: `cleat rm && cleat` for the default box,
`cleat rm <box> && cleat start <box>` for a named one.

Arrow-up prompt history is per project too. It lives in
`~/.config/cleat/history/<key>/`, outside every folder a box can see, so a box
can add lines to it but can never swap the file for a link to one of yours. A
history file an older release kept in the session folder is carried over once.
A box created before this move is recreated once, with no prompt, the next time
Cleat starts or resumes it: its old history mount cannot be changed any other
way. The recreate keeps conversations, logins and trust, then runs `[setup]`
again. Anything you installed inside the box outside `[setup]` is gone.

**A box an older Cleat made on a Mac** still has your whole Claude folder, since a mount is
fixed when a box is made. When it is stopped its next start makes it again, once, with one line and
no question. When it runs and nobody is in it, a start on a terminal asks:

```
  ! Box main needs a recreate: its mounts are old.
    The project, the login and the conversations stay.
    What was installed in the box goes.
    Recreate box main now? [Y/n]
```

With a session in the box, or off a terminal, it is named and nothing is stopped. `cleat ps` and
`cleat status` mark every such box and a launch says how many others still run.

When `~/.claude/CLAUDE.md` or `~/.claude/settings.json` is a link, a box gets the text of the file
it leads to. That holds on a Mac, where a launch that makes a box names that file. On Linux and
WSL2 a launch refuses such a link.

On Linux and WSL2 creating a box seeds inert placeholders in your `~/.claude`
when missing: an empty `CLAUDE.md`, empty directories for every masked or per-box path,
an empty `loop.md`, `{"bindings":[]}` for `keybindings.json` and `{}` for the other
masked JSON files. Mount targets, not content. On a Mac Cleat makes nothing there but the folder of
this project's sessions and an empty `plugins` when you have none.

A session folder under `~/.claude/projects` that is a link stops a launch on a
Mac with one line and the path, before anything is made or removed. Make it a
real folder again, then start.

### What Claude is told in a box

The `CLAUDE.md` Claude Code reads in a box is composed on the host at every
launch: your own `~/.claude/CLAUDE.md` first, byte for byte, then a section
Cleat adds under `# ── Cleat session context ──`, then the box notes and the
provisioning notes, then a kit's section when a kit is on. Your own file is
only read.

The section tells Claude where it is. It names the box and says that Claude
Code runs there with permissions off, in a Linux container on your Mac, your
Linux machine or your Windows machine under WSL2. It says that `/workspace` is
your live project folder (or the copy of a fork box) and that what your
machine installed there (`node_modules`, `.venv`, compiled binaries) is never
reinstalled, rebuilt or deleted unless you asked for exactly that. It says
where scratch files go, that a server Claude starts is reached with
`cleat open <port>` (`cleat open --box <box> <port>` for a named box) and that
`cleat` commands run on your machine, not in the box. It lists what of your
machine the box holds: your git identity, SSH keys, SSH agent, GitHub CLI
login, Docker engine and project variables, each only when the box has it. A box under an egress policy is told so. The section is about 2 KB,
roughly 400 to 700 tokens a session. `cleat kit` and an egress change reuse
the text of the last launch.

To turn it off, put this in `~/.config/cleat/config`:

```
[claude]
cleat-section = off
```

The next launch composes without it. A value other than `off`, `on` or
nothing keeps the section and says so. A `[claude]` section in a project `.cleat` is
ignored, since the box can write that file.

### The work folder `.cleat.work/`

The section asks Claude to put scratch files, helper scripts and logs in
`.cleat.work/<box>/` of the project (`.cleat.work/main/` for the default box)
and to give the folder a `.gitignore` holding `*`. Claude makes the folder
when it needs it. At the start of every Claude session the box adds that
`.gitignore` to a `.cleat.work` that has none. It writes from inside the box,
never through a link and never over a `.gitignore` that is there. `cleat shell`
writes no `.gitignore`.

Cleat on your machine never writes, runs or deletes anything in that folder.
`cleat fork` copies it with the rest of the project.
`cleat rm`, `clean`, `nuke`, `prune` and `stop-all` leave it as they leave the
rest of the project. Clear it yourself with `rm -rf .cleat.work`. A fork box
keeps its own in its copy, which `cleat fork rm` removes with the copy. Tools
that do not read git's ignore rules (some linters and test runners, a
`docker build` with `COPY . .`) can still see what is in it.

### Host environment

What Cleat cleans from the environment it starts in, so a folder the box writes does not pick a tool Cleat runs on your host. The limits follow the list.

Before its first command Cleat rebuilds its own `PATH` and the loader's lists: `LD_LIBRARY_PATH`, `LD_PRELOAD`, `LD_AUDIT`, `GCONV_PATH`, `DYLD_LIBRARY_PATH`, `DYLD_FALLBACK_LIBRARY_PATH`, `DYLD_FRAMEWORK_PATH`, `DYLD_FALLBACK_FRAMEWORK_PATH`, `DYLD_VERSIONED_LIBRARY_PATH`, `DYLD_VERSIONED_FRAMEWORK_PATH`, `DYLD_ROOT_PATH` and `DYLD_INSERT_LIBRARIES`. A list that is not set is left unset. An entry stays when it is absolute, can be entered at the start and is not inside the project or the fork copy of the box, `~/.claude`, `~/.config/gh`, Cleat's config directory, `/proc`, `/dev` or (on a Mac) `/.vol`. A project that holds your home folder (Cleat started in your home folder or in `/`) is no such root. Cleat then refuses to start a box of it (see **Getting started**). Cleat decides that by identity: it asks the kernel whether two paths are one folder, so neither a spelling nor a link hides the project. An entry that stays is written exactly as you wrote it. An empty entry goes too: the loader reads it as the working directory. So does an entry written with a tilde (only bash reads it as your home), an element of a loader list that holds a dollar sign (glibc reads it as a token) and an element of `LD_LIBRARY_PATH` that holds a semicolon (glibc parts the list there too). A bare library name stays in `LD_PRELOAD` and `LD_AUDIT` only, where the loader looks it up through the cleaned folders. It goes from `DYLD_INSERT_LIBRARIES`, which macOS opens from the working directory. A `PATH` with nothing left gets the system's four folders. Every other list with nothing left is unset. `TMPDIR`, where Cleat writes its scratch files, is judged as one folder by the same rule. It is kept exactly as you wrote it when it passes and unset when it does not, a `TMPDIR` under `/dev` (a `/dev/shm`) too. With `TMPDIR` unset Cleat names `/tmp` for the scratch files it names itself. The others go where `mktemp` puts them by default. A project that is `/tmp` or holds it is written by its box anyway. The python3 that finishes a browser sign-in (the forward of [Browser bridge](#browser-bridge)) is cleaned as said there. What stays yours: a `PATH` entry, a list element or a `TMPDIR` that is a link outside the project and leads through a link inside it. Cleat sees the folder it reaches at the start and the box can turn the inner link while Cleat runs. A command you type yourself in a shell whose `PATH` holds a folder of the project runs what the box wrote there. So do the bash and the cleat that shell picks before Cleat runs. A host tool or library that is itself a link into the project runs what the box left there: Cleat judges the folders of a list, not each file in them. Cleat and every tool it starts stand in `/`, so a host tool that reads files of its working directory reads none of the project's. Two things still run in the project: the command of a hook you configured (the `hooks` capability runs it where Claude Code would) and `ls`, which checks the folder of the project's settings before they are read. A tool your own shell set up from the files of the project before you typed `cleat` was chosen before Cleat ran. `BASH_ENV`, `ENV`, `PERL5LIB` and `PERLLIB` are judged like `TMPDIR`: each is kept as written when it is absolute and outside every root. Otherwise it is unset. `PERL5OPT` is unset when a folder it names (by `-I` or `-Mlib=`) is not. Any other variable that points a tool into the project (`DOCKER_CONFIG`, `GIT_CONFIG_GLOBAL` and the like) is left as it is. On Linux and WSL2 a file under `~/.claude` that your host settings name as a command (a status line script, a key helper) can be rewritten by the box. Your own Claude Code then runs it. If the folder of `docker` is one Cleat leaves out (you started it in `/usr/local/bin`), Cleat says so on stderr and names the folder instead of offering to install Docker. If you wrote that folder with a tilde, Cleat says that only bash reads a tilde in `PATH` and asks for the folder as a full path. Cleat reads names and numbers by ASCII in every locale: before anything else it sets `LC_COLLATE=C` and moves a `LC_ALL` that names a locale into `LANG` and the other categories. Its host tools start with that collation and with no character type of their own. Your host hooks, your browser and your clipboard command get the locale you had. A box still gets the locale variables you named for it.

---

## Capabilities

Capabilities are opt-in features that extend what the container can access from the host. They are **disabled by default**: the baseline container is locked down and each capability explicitly widens the boundary.

### Enable capabilities

```bash
# Interactive wizard
cleat config

# Direct mode
cleat config --enable git
cleat config --enable ssh
cleat config --enable env

# One-off (session only, no config change)
cleat --cap ssh start
```

### Available capabilities

| Capability | Category | What it does |
|---|---|---|
| `git` | mount | Mounts `~/.gitconfig` (read-only). Commits inside the container use your host identity. |
| `ssh` | mount | Mounts `~/.ssh` (read-only). SSH agent forwarding if `SSH_AUTH_SOCK` is set. |
| `env` | mount | Auto-loads env vars from `~/.config/cleat/env` (global) and `.cleat.env` (project). |
| `hooks` | mount | Runs the hooks in `~/.claude/settings.json` on the host, each in the folder of its event as Claude Code does. Cleat's own tools for it start from `/`. Hooks from the project's own `.claude/settings*.json` never run there. |
| `gh` | mount | Mounts `~/.config/gh` (read-write). `gh auth login` inside container writes tokens to host. |
| `docker` | sandbox | Mounts the host's Docker socket at `/var/run/docker.sock` (or passes `DOCKER_HOST` for a daemon reached over TCP). `docker`, `docker compose` and anything that talks to the daemon run against your host: sibling containers, zero overhead. **Sandbox-escaping. See security note below.** |
| `even-more-dangerous` | guard | Turns off the prompt a night run meets under `--dangerously-skip-permissions`: Claude Code asks before an `rm` it judges dangerous, such as `cd build && rm -rf *`. Left unanswered, current Claude Code refuses that removal after two minutes by default and the run goes on without it. With the capability on, Cleat starts Claude Code in the box with Claude Code's own switch, `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS=1`, so such an `rm` runs without a prompt whatever its shape (`bash -c`, `timeout`, `command`, `env` or an `if` included). The switch is wider than `rm`: Claude in Chrome actions in any Chrome connected to your account can run without a prompt too. Claude Code prints both warnings at every start. With the capability on, a value you give that variable yourself (your env file, `--env-file` or `--env`, never a project env file) or the box's own environment holds is left as given. With it off, every session and `cleat shell` exec carries the variable at `0` unless your env file, `--env-file` or `--env` sets it, which turns off a value a box was created with. Where your own value is `1` with the capability off, the session runs without the prompt and the launch summary shows the red guard row of the capability. When your value is not `1` with the capability on, Claude Code keeps its prompt and the launch and `cleat status` show the capability in amber with your own value kept. Any `PermissionRequest` hook in the box turns the switch off, even one that matches nothing, so Cleat writes none. When one reaches the box the launch says in one line that the prompt is still on and where the hook is: your Claude settings (with the `hooks` capability) or the project's `.claude/settings.json` or `settings.local.json`. Without the `hooks` capability a project file the box was made with reaches it with its hooks stripped, so only one added later counts. Cleat never reads a settings file that is a link, which Claude Code in the box follows, so a hook behind one is not named. A Claude Code older than 2.1.311 does not know the switch: when Cleat offers a newer Claude Code for a box with the capability on, one line names `cleat upgrade-claude`. **This disarms a guard against a mistake of the model**: `/workspace` is a read-write host mount, on Linux and WSL2 `~/.claude` too. It is no guard against a box that works to remove it: without the capability a hook the box adds to the project's own settings or a program named `claude` it puts first on its own `PATH` answers the prompt. Turning the capability on or off never asks to recreate a box. A project's `[caps]` turns it on only after a person said yes at a terminal (see the project config below). Its earlier name, `unsafe-rm`, still works and means this capability. Default off, red warning every launch. |

> Cloud CLI caps (`az`, `aws`, `gcloud`) and the lazy-install framework that backed them shipped in v0.11.0 / v0.12.0 and were removed after v0.12.3. They bloated first-run time without earning their weight. Install the CLI in the box with a `[setup]` section and pass credentials with `--env` or the `env` cap.

### Per-box capabilities

Every box reads the same project `.cleat`. A box that needs something different
declares its own section, which **replaces** the project default instead of
merging with it. That is what lets a box hold *fewer* capabilities than the
project:

```ini
[caps]
git
ssh

# review declares its own, so it gets git and nothing else
[box.review.caps]
git

# declared and empty: zero capabilities
[box.locked.caps]

# only memory is declared, so cpus stays inherited
[box.heavy.resources]
memory = 8g
```

Comments go on their own line. A `#` after a section header is read as part of
the header name, not as a comment.

`<kind>` is `caps`, `resources`, `setup`, `fork` or `ports`. A section you don't declare
is inherited from the bare one. `ports` is the exception: `[ports]` is the default
box's alone (see [Ports, the browser and the rm switch](#ports-the-browser-and-the-rm-switch)). Declared-but-empty is a real value, not absence,
which is what keeps a locked-down box locked down when the project later gains a
cap. `caps`, `setup` and `fork` replace wholesale. `resources` falls back key by
key, so declaring `memory` for a box leaves its `cpus` inherited.

`cleat config <box>` edits those sections for you. Enabling a cap on a box that
inherits materializes the inherited set first, so `--enable gh` against a project
`[caps]` of `git ssh` writes `git ssh gh`. Edit a box back to exactly what it
would inherit and the section is dropped, restoring inheritance. Empty a declared
section and it keeps its bare header. `cleat config <box> --list` names the box
and marks every value declared or inherited, so you can see at a glance which
project edits will still reach it.

Per-box sections are project-only. The global config ignores them with a warning,
because a box name belongs to one project. Resources from a project `.cleat` apply
once you approve them and are still clamped (8 GB memory, your daemon's core count for cpus). Per-box sections
are clamped the same way. Environment variables are the one thing that stays in
sidecar files: `.cleat.<box>.env`, falling back to `.cleat.env`.

> **Mixed-version teams.** `.cleat` is committed. A Cleat older than this
> release cannot see `[box.*]` sections. It falls back to `[caps]`, so a per-box
> *reduction* reads as the permissive project set on an older CLI. That fails
> open. If a lockdown box has to hold across a team, either make `[caps]` itself
> the restrictive set or make sure everyone is on a current Cleat. The first time
> a per-box section appears, `cleat config` stamps a two-line comment at the top
> of the file naming the minimum version that reads them.

> Leftover `.cleat.<box>` files from before this release are **no longer read**.
> A box with one starts on the project defaults and says so at launch, naming the
> sections to move its config into.

### Display categories

The post-launch summary and `cleat status` group active caps by behavior:

- **mount** (green): `git`, `ssh`, `env`, `hooks`, `gh`. Bind-mount auth/identity, no install.
- **sandbox** (amber): `docker`. Mounts the host socket, breaks isolation.
- **guard** (red): `even-more-dangerous`. Risky `rm` and Claude in Chrome actions run without a prompt. The line reads `guard:    even-more-dangerous (No prompt on risky rm or Chrome actions)`.

When only one mount or sandbox category is active the line collapses to a single coloured row. A guard cap always renders in the labeled block, as do caps that span categories. The landing page mockups use the same UI so the CLI and the marketing copy stay in lockstep.

### Workspace trust: project `.cleat` approval

A project's `.cleat` lives in the repo. The box can write every file of the project at any moment. So Cleat never reads a value from that file. It reads the **approved copy**: the meaning of the `.cleat` you said yes to, kept in `~/.config/cleat/approved/`, a folder no box mounts. Every reader on the host reads that copy: the start, the recreate question, `cleat setup`, `cleat config`, the memory and CPU of a box, fork excludes and the host variables of the env file. The file in the project is a proposal.

Cleat never applies a change to `.cleat` that you did not approve.

On the first start of a project with a `.cleat` you see what it asks for, in one question:

```

  ▸ This project's .cleat asks for more than a plain box
    Host access     docker (breaks isolation), git
    Host variables  AWS_PROFILE
    Memory          8g
    Setup           runs once in the box as coder, full network access
                    curl -sL https://example.com/install.sh | sudo bash
                    npm ci
    Nothing of it applies until you say yes.
    Apply it? [y/N] no
  ▸ Not applied. The box starts without it.

```

There is one row for each kind a yes approves (host access, host variables, memory and CPU, fork excludes, setup, ports, the browser and the rm switch). Each box's own section stands under its name, so a yes approves nothing you did not see. The `[setup]` commands are shown in full, folded and never cut. When a box section grants a capability the bare `[caps]` does not hold, the headline names it too (`asks for more than a plain box, its boxes also get docker`). Enter is a no. A yes makes that meaning the approved copy (`▸ Applied. Undo with: cleat untrust`). Next launch, nothing to see.

A change is judged by meaning, not bytes. A comment, blank lines, CRLF or a reorder inside a list asks nothing. A reorder of `[setup]` lines does, because order is what they mean. When the file changed since you approved it, the start shows only what changed (`Added` and `Removed` for host access, `Variables added` and `Variables gone` for host variables, `Excludes added` and `Excludes gone` for fork excludes, `Memory  4g → 8g`, the whole new `[setup]`) and asks again. Enter keeps the approved copy and the change stays in the file, unapplied (`▸ Kept the approved .cleat. The changes stay in the file.`). A no is remembered for the box it was given at: the same change is not asked about again at a start of that box. One dim line says it waits and names `cleat trust`, which shows it and asks. A further change of the file asks again. A start asks only about what changes for the box it starts: a change of another box's own section waits for that box or for `cleat trust`. When what a yes would approve does not fit the window (more than 15 `[setup]` lines, or a window too small) the start does not ask at all and names `cleat trust`, which shows all of it first.

The file is never rewritten to match the copy by itself, since Cleat cannot tell whether the box, your own editor or a teammate's commit changed it. `cleat trust --revert` writes the approved version back when you ask for it.

Cleat reads `.cleat` once per launch, through a reader that refuses a link and a FIFO. Every file of a project that a box can write and Cleat reads as config is measured before a line of it is read: a `.cleat`, a `.cleat.env` or a box's own `.cleat.<box>.env` holds at most 64 KB, 1000 lines, 2048 bytes a line, 32 box sections and 32 lines that name a setup script. It holds no NUL byte. A setup script holds at most 64 KB, 2000 lines and 4096 bytes a line. The scripts one `.cleat` names hold at most 64 KB together. A file over a limit is refused whole: nothing of it applies, the start goes on with the copy you approved and one line names the file with a row of the limits. `cleat trust` says the same and approves nothing. A yes whose approved copy would pass these limits (the copy writes `exclude = x` where the file wrote `exclude=x`) is refused and the copy you approved before stays. `cleat config` reads a project's `.cleat` once the same way. It refuses to edit one over a limit. No real project config comes near these limits. They keep a file the box wrote from holding your start. What it shows you is what it records: a file rewritten while you read the question changes nothing. Only capabilities Cleat knows count. An approval belongs to the project folder itself, known by its inode and its birth time: a new folder at the same path (a fresh clone) is asked about as a project first seen. Where the system gives no birth time (GNU coreutils before 8.31, some network and FUSE mounts) the inode alone is kept, so a folder made again at the same path may keep the approval of the folder that was there. When Cleat's config folder lies inside a folder a box can write (a dotfiles repo that holds `XDG_CONFIG_HOME`), nothing of the project's `.cleat` is read and one line says why.

A bare `KEY` line in the project env file (`.cleat.env`, or `.cleat.<box>.env`) copies a variable from your shell into the box, so its names are part of the same approval. A name passes only when it is one you approved.

#### Ports, the browser and the rm switch

Three kinds of a project's `.cleat` are approved only by a person at a terminal (stdin and stdout). No switch, no flag and no pipe approves them: not `--trust-project`, not `CLEAT_TRUST_PROJECT=1`, not `cleat trust --yes`. Nor do they approve a change of another kind that would change what these give a box, such as a box's own caps section dropped so that the box reads the rm switch of the bare one. Off a terminal they wait and the amber line names them.

```ini
# The rm switch, from the approved copy only
[caps]
even-more-dangerous

# Box ports of the default box, one a line
[ports]
3000
5173

# A named box's own ports
[box.api.ports]
8080

# What a box of this project may open in your browser
[browser]
origin = docs.example.com
```

The question shows each on a row of its own:

```
    Ports           3000, 5173, on localhost while a session runs
    Browser         the box may open only docs.example.com in your browser
    Deletes         No prompt on risky rm or Chrome actions
```

- **Ports.** One box port a line, 1 to 65535, at most 8 a box (the lowest are kept and one line says so). A line that is anything else (a leading zero, a sign, a host port, a range, a protocol) is dropped and named. The file names no host port: the host picks it, as `cleat open` does. `[ports]` is the default box's alone and never reaches a named box. `[box.main.ports]` replaces it. At a session of a person (`cleat`, `cleat resume`, `cleat claude`, `cleat shell`) the approved ports open on `localhost` after the session has begun and before Claude Code takes the screen, each with one line: `▸ Forwarded port 3000 to http://localhost:3000 for this session`. For a caged box one more line follows, the one `cleat open` prints: the page runs in your browser, outside the cage. The ports have ten seconds to come up. Ending one that has not takes a little longer, so a start waits for them at most about fourteen seconds (about thirteen was measured). A port that does not come up costs one amber line naming it (`! Port 5173 of .cleat was not forwarded. cleat open 5173 says why.`) and never the session. A Ctrl-C meanwhile does not stop the start. Under bash 5 it can end the port then coming up, which that line then names. Under bash 3.2 that port comes up. No browser opens. They end with the last session of the box, as a forward of `cleat open` does. A session off a terminal opens none.
- **The browser.** `[browser]` says what a box of this project may open in your browser through the [browser bridge](#browser-bridge). It has no box form: it holds for every box of the project. One `allow` line takes `yes`, `no` or `safe`, in any case. `origin = <host>` lines make a list.

  | `[browser]` | A box of this project may open |
  |---|---|
  | none, or `allow = safe` | a sign-in at the common hosts Cleat ships and those you added. The default |
  | `allow = yes` | any page at a public address. Its row is amber |
  | `allow = no` | nothing, as `CLEAT_BROWSER_BRIDGE=off` |
  | `origin = <host>` lines | a sign-in at those hosts and at Anthropic's own, no other |

  `allow = only` with no `origin` line holds a box to Anthropic's own sign-in hosts.

  With `allow = yes` the box can make your browser open any public page it picks, without a click, at most 6 a minute and 30 a session. A list replaces the hosts Cleat ships and the ones you added with `cleat browser allow` for this project's boxes. Anthropic's own sign-in hosts stay in it without being written, so Claude Code can always sign in. Where one section holds both:

  | The section holds | It reads as |
  |---|---|
  | `allow = yes` and `origin` lines | the list |
  | `allow = safe` and `origin` lines | the list |
  | `allow = no` and `origin` lines | nothing |
  | another word, or two words | `safe` |

  A loopback or private address, `localhost`, a name under it and a name that ends in `.local` or `.internal` (such as `host.docker.internal`) are refused in a list and never opened under `allow = yes` either. These IPv4 ranges count as private here: besides loopback, link-local and the private ranges that is `0.0.0.0/8`, the shared space `100.64.0.0/10` a mesh network gives its peers, `192.0.0.0/24`, `198.18.0.0/15`, `224.0.0.0/3` (multicast, the reserved space and the broadcast address) and the documentation networks `192.0.2.0/24`, `198.51.100.0/24` and `203.0.113.0/24`. These ranges judge an address written as one. A name is judged by its text alone: one that only resolves to such an address is not judged, since Cleat never looks the name up. A list whose every host is refused is still a list, of Anthropic's sign-in hosts alone. A value that is dropped is named once. Until a person said yes to a section, the state approved before holds (the default where none was), for a section that only narrows too. Every change of it is asked about again. Your own `CLEAT_BROWSER_BRIDGE=always` or `off` wins: the section is then not in force and two dim lines at the launch say so. While it is in force the launch summary says so on a `Browser:` row, amber for `allow = yes`. `cleat browser origins` run in the project says which state holds. The approved copy writes a list as `allow = only` with its hosts.
- **The rm switch.** `even-more-dangerous` (or its earlier name `unsafe-rm`) in the caps section a box reads applies to that box from the approved copy, only where a person at a terminal said yes to it. Cleat records that yes in its store. A copy that holds the name without the record does not apply it. `cleat trust --show` and `cleat config --list` show it as waiting (`cleat trust --show` a port or a `[browser]` without the record too). `cleat config --project --enable even-more-dangerous` at a terminal is that yes. Off one it writes the file and the switch waits for the question. The confirm of `cleat config` that writes a project `.cleat` from your global settings leaves the switch out. The launch summary shows it in red as for the global config.

A project approved before this release whose `.cleat` already names one of the three is asked once about them at its next start, with only their rows. No release before this one read a project's `[browser]`, so a project approved then whose `.cleat` holds one other than `safe` is asked once about it.

What the approval does not cover:

- The `docker` capability. It hands the box your Docker engine and so the host, the approved copies included.
- The other files of a repository that the host runs by other tools: `.git/hooks`, `.envrc`, package scripts. No approval covers those.

#### Scripting & CI

Off a terminal nothing is asked: the approved copy runs and one amber line names what this start would have asked about (`Not applied from .cleat, no terminal to ask: docker, setup`), with a dim line under it (`Review it at a terminal: cleat trust`). A person means stdin and stdout both at a terminal, so `yes | cleat` approves nothing. To approve explicitly:

```bash
cleat --trust-project                 # capabilities, resources, fork excludes, host variables
CLEAT_TRUST_PROJECT=1 cleat           # env var (same effect)
cleat --trust-setup                   # [setup] commands only
CLEAT_TRUST_SETUP=1 cleat             # env var (same effect)
cleat trust --yes                     # all of it, once
```

Each switch approves its own class and nothing of the other. While `CLEAT_TRUST_PROJECT=1` or `--trust-project` is set and the project has a `.cleat`, the launch summary says so in an amber row at every launch: `Config:     .cleat approved by CLEAT_TRUST_PROJECT=1`.

#### Subcommands

```bash
cleat trust                  # review the current dir's .cleat and approve it
cleat trust ~/proj           # the same for a specific project
cleat trust --show           # what cleat trust asks about in full, the approved .cleat and setup (box text made safe)
cleat trust --revert         # write the approved version back over .cleat
cleat trust --list           # show all projects with an approved .cleat
cleat untrust ~/proj         # remove a project's approval (and its rows in trust.migrated)
```

An approval covers the whole project with all its box sections. `cleat trust web` and `cleat untrust web` still work and act on the project.

#### Upgrading from v1.6

The first start after the upgrade turns the old trust file into approved copies, once. A project whose approval still matches its `.cleat` carries over with no question. `[resources]` and fork excludes carry as they were, since they applied without a question before. One dim line names them once. A row that does not match today's file asks as a changed file. A box whose own section was never approved for it gets nothing of the project until you are asked, never the default box's capabilities. With more than five projects one dim line says the move first (`Moving the approvals of 24 projects to the new store, once.`). A second `cleat` started while it runs asks nothing and writes no approval until it ends. A trust file that is a link is not moved: its projects are asked about once more.

#### What trust covers

| Source | Trusted? |
|---|---|
| `~/.config/cleat/config` (global) | ✔ always: user's own file |
| `--cap <name>` CLI flag | ✔ always: affirmative typed action |
| `<project>/.cleat` capabilities, resources, fork excludes | only through the approved copy |
| `even-more-dangerous` and `[ports]` in `<project>/.cleat` | only through the approved copy, with a person's yes at a terminal |
| bare `KEY` lines in `<project>/.cleat.env` | only the names you approved |
| `[setup]` in `<project>/.cleat` | only through the approved copy, a separate consent class |

`cleat status` never prompts: it's read-only and silently omits untrusted project caps when displaying.

### Provision the box: the `[setup]` section

Some stacks need a tool the base image doesn't ship: a runtime, an SDK, a
database client. A `[setup]` section in `.cleat` lists the shell commands that
install it, run once per container as the `coder` user right after it's
created. You approve the exact commands once, the same way you approve
capabilities.

```ini
[setup]
curl -fsSL https://packages.microsoft.com/config/debian/12/packages-microsoft-prod.deb -o /tmp/msprod.deb
sudo dpkg -i /tmp/msprod.deb
sudo apt-get update
sudo apt-get install -y dotnet-sdk-8.0
```

That snippet shows the syntax on amd64. Microsoft's Debian feed ships .NET 8
for amd64 only, so the runnable [`examples/setup/dotnet`](examples/setup/dotnet)
example uses the official `dotnet-install.sh` on arm64 (Apple Silicon).

A `script <path>` line inlines a project-relative script file at that position
instead of writing commands inline. List as many `script` directives as you
like, mixed with inline commands, in any order. Copy-paste examples live in
[`examples/setup/`](examples/setup): `dotnet` (inline commands), `python` (one
script file) and `rust` (two script files). A script must live inside the
project, must not be a symlink and must hold at most 64 KB, 2000 lines and 4096
bytes a line. The scripts one `.cleat` names, in every setup section and each
time it names them, hold at most 64 KB together. One that breaks any of these
is refused and setup is skipped for that run.

Setup is part of the one question a start asks about `.cleat`, but its
switch is its own: `CLEAT_TRUST_SETUP=1` (or `--trust-setup`) approves it
non-interactively, `cleat trust` approves caps and setup together and editing
`[setup]` asks again without ever recreating the container. A box runs the
`[box.<name>.setup]` section when it declares one, otherwise the bare
`[setup]`.

A failed command prints its exit code and the box still opens. Fix `.cleat`
or the box, then retry with `cleat setup`.

### Docker capability: testing dockerized apps

When `docker` is enabled, the container mounts the host Docker socket and can build, run and manage containers against the **host** daemon. Containers you launch from inside Cleat run as **siblings** on the host (not nested), so there's zero virtualization overhead:

```bash
cleat config --enable docker        # persistent
cleat --cap docker                  # one-off session

# Then, inside the box:
docker compose up -d
docker compose exec app npm run test:ci
docker build -t myapp .
docker run -v $(pwd):/app node:24 npm install
```

Cleat also bind-mounts your project at its **host path** inside the container (in addition to `/workspace`) and sets `workdir` there, so `$(pwd)` returns a host-valid path. This makes `docker run -v $(pwd):/app …` and relative paths like `-v ./data:/data` in `docker-compose.yml` resolve correctly on the host daemon.

The `CLEAT_HOST_PROJECT` environment variable is exported with your project's host path for scripts that want it explicitly.

> **Security note.** The Docker socket grants root-equivalent access to your host. Any process inside the container that can reach `/var/run/docker.sock` can create a container that mounts `/` from the host and escape the box (this is a property of Docker, not Cleat). When the capability is active, Cleat prints an amber warning on startup:
>
> ```
>   ! Docker socket mounted. Container can create host-level processes
> ```
>
> Enable this capability only in projects you trust and disable it when you don't need it. It's off by default and every activation is explicit (`cleat config --enable docker` or `--cap docker`).

Known limitations:
- Literal `/workspace/…` paths in `-v` aren't translated. Docker errors cleanly that the source doesn't exist. Use `$(pwd)` or the host path instead.
- Paths created inside Cleat at locations that don't exist on the host (e.g. `/tmp/scratch` after `mkdir -p /tmp/scratch` inside Cleat) will be created on the host as empty directories. Keep bind-mount sources under your project path.

### Docker autopilot

When the daemon is down after a reboot, run `cleat` and it starts Docker for you, waits
with a spinner, then continues your command. On macOS that means Docker
Desktop, OrbStack or Colima (named Colima profiles included), on Linux Docker
Desktop or a rootless engine via `systemctl --user`, from WSL2 the
Windows-side Docker Desktop when interop is enabled. Where it can't start Docker safely it prints the
exact fix instead: a root-owned Linux engine (or an in-distro engine inside
WSL2, which wins over the Windows Desktop) gets `sudo systemctl start docker`,
a socket you can't write means Docker is up and you're not in the `docker`
group (the message hands you `sudo usermod -aG docker <user>`) and a remote
endpoint (`tcp://`, `ssh://`, `npipe://`, `fd://`) is refused with `Start it
where it runs, then retry.` Fires only on session verbs and only in an interactive
terminal, so scripts and CI are untouched. The wait is bounded
(`CLEAT_AUTOSTART_TIMEOUT_SECS`, default 90s) and `CLEAT_NO_AUTOSTART=1`
turns it off.

With no Docker installed at all, Cleat offers to install it, consent-first: on
macOS a menu of Docker Desktop / OrbStack / Colima via Homebrew's official
packages (casks for Desktop/OrbStack, formulae for Colima, with the licensing
difference stated), on Linux Docker's official install script downloaded to a
private temp dir and run under sudo only after you say yes, on WSL2 the
Windows-side Desktop via winget. The exact command is always shown, the
default is No and scripts are never prompted.

### Environment variables

The `env` capability controls automatic loading of env files. The `--env` and `--env-file` flags always work, regardless of whether the capability is enabled:

```bash
# These always work (bypass capability gate)
cleat --env GH_TOKEN=abc123 start
cleat --env GH_TOKEN start              # inherit from host
cleat --env-file .env.local start

# These require the env capability
# ~/.config/cleat/env     ← global
# .cleat.env              ← project-specific
```

In an env file, `KEY=VALUE` sets a value and a bare `KEY` copies that variable
from your shell. Your own sources (`~/.config/cleat/env`, `--env-file` and
`--env KEY`) do that as they always have. A project env file (`.cleat.env` or
`.cleat.<box>.env`) sits in the repo, where a clone or the box itself can edit
it, so its bare names go through workspace trust: the trust prompt lists them as
the host variables the project asks for and a new name asks again. Until you
approve, they are skipped with a warning while the file's `KEY=VALUE` lines
still apply. A project env file that is a symlink is not read at all. A project
env file never sets `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS`: the
line is dropped with a warning. A project turns that switch on with
`even-more-dangerous` in its `[caps]`, which only a person approves.

### Configuration drift detection

When you change **capabilities, env keys or resource limits** after a container was created, Cleat detects the mismatch the next time you run `cleat`, `cleat resume` or `cleat claude`. On a TTY it prompts you to recreate (a plain-text line, no box):

```
  ▸ Config changed since cleat-backend-a1b2c3d4 was created: its capabilities, environment, or resource limits differ from your current setup
    Recreate cleat-backend-a1b2c3d4 now? [Y/n]
```

A box made before you turned egress control on is told instead that it has no egress cage and your policy needs one. When its image is older than the egress relay, the question is `Refresh the image and recreate <container> now?`.

Accepting removes the container and rebuilds it with the new caps/env. Sessions persist on the host (`~/.claude/projects/<key>/`) and are never touched. Declining keeps the existing container.

A Cleat version bump on its own does **not** trigger this: the drift check looks only at caps, env keys, resources and (for a box under an egress policy) its egress cage. Image freshness is handled separately and is also content-aware: the on-start image-refresh prompt fires only when the image's actual contents change (the entrypoint, the clipboard or browser bridge, the egress relay, the Dockerfile or the pinned base), not on every version bump. The base image is pinned by digest, so a routine release leaves your container and everything you installed in it untouched. A base or security update ships through the same refresh prompt.

Non-TTY runs (CI, scripts) print the notice and continue with the existing container. They never auto-destroy.

**A box made from an older image.** Refreshing the image changes the image on the machine, not the boxes already made from the old one. So when the image is current and a box was made from an older one (the box of every other project after an upgrade), its next start on a terminal asks once:

```

  ▸ Box cleat-backend-a1b2c3d4 was made from an older Cleat image
    Recreating it puts this release's image under it.
    The project, the login and the conversations stay.
    What was installed or updated in the box goes and its [setup] runs again.
    Recreate cleat-backend-a1b2c3d4 now? [Y/n]
```

A yes recreates the box with nothing to download. A no is remembered for that box: the next three starts say `cleat-backend-a1b2c3d4 runs on an older Cleat image. Recreate when ready: cleat rm && cleat` and after that only `cleat status` does (`Box image: ● older than this release`). It is never asked beside another question of the same start, nor while a Claude session, a `cleat shell` or a `cleat open` forward runs in the box. `cleat claude` only names it. Off a terminal it is one line and nothing is asked. A fork box is never asked. A box with its own egress file is asked once a release, since `cleat rm` would forget that file.

### Config files

```
~/.config/cleat/config    ← global capabilities, [resources], [kits], [fork] dir,
                            [browser] origins added with cleat browser allow,
                            [egress] policy, [claude] cleat-section
~/.config/cleat/env       ← global env vars
~/.config/cleat/forks/    ← fork workspace copies (default root, moved by [fork] dir)
~/.config/cleat/egress-boxes/ ← a box's own egress additions (cleat egress <box>)
~/.config/cleat/accounts/ ← named logins (cleat account)
<project>/.cleat          ← project capabilities (extends global), [resources], [setup],
                            [fork] exclude, [ports], [browser],
                            plus any [box.<name>.<kind>] overrides
<project>/.cleat.env      ← project-level env vars (bare KEY lines need trust)
<project>/.cleat.<box>.env ← per-box env vars (falls back to .cleat.env)
~/.config/cleat/state/hook-drops.log ← hook events the bridge refused and spool discards (hooks cap)
~/.config/cleat/state/hook-runs.log  ← hook events handed to your hooks (hooks cap)
~/.config/cleat/state/stage/         ← a login on its way into a box or an account,
                                       built outside every mount (empty between writes)
~/.config/cleat/state/star_count     ← clean session ends counted so far, up to the fourth
~/.config/cleat/state/star_shown     ← the line that asks for a star was shown (empty, shown once)
```

One project, one `.cleat`. Boxes scope their caps, resources, setup and fork
excludes into `[box.<name>.<kind>]` sections of that file. Env vars are the
exception and keep their own sidecar.

A project's `.cleat` and env files count only when they are regular files. A
FIFO, a socket or a link to a device at either name reads as absent, so a box
cannot hang a launch by planting one there.

`cleat config` never edits a project file through a link. The project folder is
the box's workspace, so the new `.cleat` is built under `~/.config/cleat` and
renamed into the project, where nothing at the final name is followed. A
`.cleat` that is a symlink, a directory or over the limits of a project config is
refused with `Refusing to edit`. To edit a shared `.cleat`, edit the file the link points to.
`.cleat.env` is never created over a link either. Project edits need
`~/.config/cleat` to be writable.

---

## Terminal output

What Cleat prints at start and at exit.

### Startup

```
  ✔ Image ready (cached)
  ✔ Container started
  ✔ Auth shared
  ✔ Claude launched

  Container:  cleat-backend-a1b2c3d4
  Project:    ~/backend → /workspace
  Caps:       git, ssh
  Egress:     off  ·  full network egress
```

Slow operations (image build, container start) show animated braille spinners that resolve to checkmarks. When stdout is not a TTY (piped, CI), spinners degrade to static lines.

Colours are written only to a terminal. Piped into a file, a log or another program (or with `TERM=dumb`), Cleat writes plain text with no escape codes. So do the logs of its watchers and bridges. `NO_COLOR=1` drops the colours on a terminal too. Bold and dim stay. Every state of a screen but two is still told by its mark (`▸`, `●`, `✔`, `!`) or by bold and dim. The two are told by their words alone: `docker` in the headline of the question of a project config (amber beside the bold of the other capabilities, the row under it says `breaks isolation`) and the line of a saved egress policy on an engine not validated (`Boxes on this machine will refuse to start until you switch engine or run cleat egress off.`). `CLICOLOR_FORCE=1` keeps the colours where the output is no terminal, for `less -R`. `NO_COLOR` wins over it.

Claude Code opens on its prompt. Cleat starts it with `--dangerously-skip-permissions` in the box and keeps Claude Code's acceptance of that mode in the box's own copy of `~/.claude/settings.json` (`skipDangerousModePermissionPrompt`). So the Bypass Permissions warning of Claude Code is not shown at a launch. Your host file is never changed. Cleat never reads the box's copy back to add the key: it sets the key while it reads your host file. On a host without jq the box's copy gets the key only when the box is created. A box made by an older Cleat shows the warning there until you accept it once in that box. Claude Code then keeps the acceptance itself and nothing rewrites the file on such a host.

### Exit

```
  ✔ Session ended. Resume with: cleat resume --id 3f2a9c1e
```

The command names the conversation this terminal ran, so four terminals quit in one folder print four commands and each pasted command reopens its own. The id is the first 8 characters of the conversation's id, longer only when another conversation of the box shares them. A box other than `main` is named before the flag (`cleat resume dev --id 3f2a9c1e`). After a `/clear` the command names the conversation after the clear, the one Claude Code itself names. Ctrl-C and a crash print `▸ Resume with: cleat resume --id 3f2a9c1e` under their own lines. A session quit before its first message says `✔ Session ended with no conversation to resume.` A command that would pass 78 columns stands on a row of its own, whole, so it pastes as one.

`cleat resume --id` refuses a conversation that is still open in another terminal and names that terminal (`Session 3f2a9c1e is open in another terminal: /dev/ttys004`), since two terminals writing one conversation would split it. Claude Code itself does not refuse it.

With egress control on, the end of a session also reports what the policy denied. The calls the tools in the box make by themselves are named apart and are no warning:

```
  ▸ 2 destinations the tools in the box call by themselves were denied
      downloads.claude.ai                          Claude Code at start
      raw.githubusercontent.com                    Claude Code at start
      Expected in every session. If you needed one: cleat egress log
```

Claude Code calls those two hosts at every start of its screen. The GitHub CLI of the image sends its usage report to `cafe.github.com` now and then. Only these three whole names are named this way. Every other host the policy denied is counted on an amber line above that block. Nothing is allowed by it: the denial log and `cleat egress log` keep every row. A refused handshake to one of these hosts is still reported in red as a security event.

Docker's "What's next?" promo text and clipboard watcher cleanup messages are suppressed.

---

## Hooks

When the `hooks` capability is enabled, the hooks in your `~/.claude/settings.json` run on the host, as if you weren't using a container. They run with the `PATH` Cleat rebuilt, which holds no folder inside the project or the fork copy of the box, none under `~/.claude`, `~/.config/gh` or Cleat's config directory, no relative entry, no entry written with a tilde and no folder that did not exist when Cleat started. So a hook that needs a tool there (one in the project's `.venv` or its `node_modules/.bin`) names it by its path. The loader's lists a hook inherits are cleaned the same way. A hook gets no `TMPDIR` where Cleat unset it. **That file is the only place a host hook comes from.** A project's own `.claude/settings.json` and `.claude/settings.local.json` live inside the read-write `/workspace` mount, so a command read from one would be a command the box can write. Their hooks do not run on the host. With the capability on, a project that defines some gets a note at session start saying so. Copy the ones you want into `~/.claude/settings.json`.

**This capability is the one place where the box's activity deliberately runs a command outside the cage.** That is the feature and it is your call, but enable it knowing the shape. The command runs on your host, as you, uncontained. The agent is what generates the events that trigger it, so it chooses when your hooks run and what is on their stdin. Every session that will run a host hook says so:

```
  ! Host hooks enabled. The box chooses when they run and what is on their stdin.
```

A hook command that names a path in the repo (`$CLAUDE_PROJECT_DIR/.claude/hooks/format.sh`, `npm run hook`, `make lint`) resolves inside `/workspace`, which the agent edits as ordinary work. Point a hook you care about at a script outside the project. Treat the set of hooks you have enabled as the set of things the box can ask your host to do, at a time of its choosing.

```bash
cleat config --enable hooks    # enable persistently
cleat --cap hooks start        # enable for one session
```

### How it works

1. Cleat creates a settings overlay that replaces hook commands with an event forwarder inside the container
2. Project settings files that exist when the box is created get an overlay too, so their hooks do not run in the container either. Cleat reads each one once and only from a regular file of at most 1 MB inside the project. A link, a file inside a linked `.claude` or a larger file gets no overlay and a warning at start. A fork box's overlays are refreshed from its own copy
3. When the session starts Cleat copies `~/.claude/settings.json` into a folder no box can see. A host-side bridge reads forwarded events, looks the event up in that copy and runs the matching commands on the host
4. Before anything runs, the event is validated and its path fields are rewritten from `/workspace/...` to your real project path (the fork's copy for a fork box). A path has to land inside the project on disk, symlinks included. An event that fails a check is dropped and logged to `~/.config/cleat/state/hook-drops.log`. When the session ends it tells you how many were dropped. Every event handed to your hooks gets a row in `hook-runs.log` beside it
5. Event JSON is piped to stdin and matchers are respected. The hook runs in the event's working directory, translated the same way. Each command is bounded per event (15s for PreToolUse and PostToolUse, 120s for Stop and SubagentStop, 30s for UserPromptSubmit and anything else), through `timeout`, `gtimeout` or `perl`. A host with none of the three runs it unbounded
6. A hook you add, change or remove counts from the next session. A second terminal of the same box shares the copy of the first one
7. Commands like `osascript`, local scripts and anything host-specific work transparently

**On a Mac no hook runs while a box of an older Cleat runs**, whichever project it belongs to. Such a box still has your whole Claude folder. The same holds when Docker does not say whether one runs. The session starts and says so:

```
  ! Hooks stay off in this session: a box of an older Cleat still runs.
    Stop every box that needs a recreate, then start again. Find them with:
    cleat ps
```

Validation narrows what the box controls from any host path and any argv to any in-project path plus free text. It does not make `hooks` a boundary. A hook that pastes a field such as `message` or `prompt` into a shell or `osascript` still runs text the box chose. A hook that reads nothing from stdin is not affected by validation at all.

---

## Browser bridge

When Claude Code or any tool inside the container calls `open` or `xdg-open` with a URL, Cleat can open it in your host browser. OAuth callbacks are proxied back to the container, so a login started inside a box completes without copy-paste. No capability needed.

**What your browser gets back.** The sign-in page sends your browser to `localhost:PORT/callback`. Cleat listens on that port on the host for one connection and hands the request into the box, where the login tool takes the code. With python3 only the request line goes in, with a Host line of Cleat's own: no cookie or other header of your browser reaches the box. python3 is started as `python3 -I -S` from `/` with `PYTHONEXECUTABLE` and `__PYVENV_LAUNCHER__` unset (the two variables python reads in spite of `-I`), so it loads no module from the working directory, from a `PYTHON` variable, from a user or site directory or from a `.pth` file. No file the box writes into the project is loaded by it on your host. Cleat also leaves out of its own `PATH` every entry inside the project or inside the copy a fork box works in (an activated `.venv`, a `bin` folder of the project), so a folder the box writes cannot pick a tool that Cleat or its watchers run on your host. For a fork copy at a moved `[fork] dir` that holds from the check a session makes before it starts its watchers: what the verb does before that runs with the `PATH` of the start. The watchers and the tools Cleat starts for them run from `/`, never from the project (the two exceptions are under [Host environment](#host-environment)), so no file the box writes there is read by them as a file of their working directory. An entry inside the project of another box is kept, so deactivate a project's venv before you run Cleat for another project. With python3 on the host (the first choice) your browser then gets a fixed page of Cleat, "Go back to your terminal". Nothing the box writes reaches your browser: not a page of its own, not a redirect to a place it picks, not a header. The terminal says whether the sign-in worked. The page never does: it is the same page whether the sign-in worked or not. The forward also refuses a request head over 16 KB or one that takes more than 15 seconds and never holds more than 64 KB of what the box answers.

Cleat also leaves the project's folders out of its own `PATH` and the loader's lists when it starts. What that covers and what stays yours is under [Host environment](#host-environment).

**The fallback is socat. It relays.** On a host with no python3 Cleat uses socat, a raw pipe in both directions. There the box's answer goes to your browser as it is, so a box that was taken over could send your browser to a page or a URL of its own choosing during a sign-in. The whole request of your browser goes into the box too, with the cookies your browser holds for `localhost`. That is kept on purpose. Cleat is a development tool first, not a maximal sandbox. A working sign-in on a bare host matters more here. Install python3 to close it. A python3 that is found and does not start, such as the stub of a Mac without the Command Line Tools, counts as none: Cleat tries socat. So does a python3 that is reachable only through the project, such as one in an environment inside it: the forward then takes socat or cannot start. With neither tool nothing binds and the browser is not opened. When the session ends Cleat says it could not start its sign-in forward. Finish the sign-in by pasting the code Claude Code shows.

**Cleat checks the origin first.** A box that can aim your host browser anywhere is a box that can aim it at your own logged-in accounts, so the URL is opened only when its origin is on a list Cleat ships. Every login Cleat knows about is on that list by default and there is nothing to configure. A login at any other origin is refused and printed in full for you to open by hand when the session, `cleat shell` or `cleat login` ends, with the one command that allows it next time. By default a device-flow page or a plain link is never auto-opened, whatever its origin. You click the link the tool prints, so it is never reported as refused:

```bash
cleat browser origins                  # what a box is allowed to open
cleat browser allow auth.example.com   # add one, for every box
```

The full list, with the login each origin serves, is in the [browser origins table](https://cleat.sh/docs#browser-origins) on cleat.sh.

A project's `.cleat` can widen or narrow this for its own boxes, once a person said yes to it: `allow = yes`, `allow = no` or a list of its own (see [Ports, the browser and the rm switch](#ports-the-browser-and-the-rm-switch)). Under a project's list a refused login names the `origin` line to add there instead of `cleat browser allow`.

The list can never be complete. That is arithmetic rather than a gap: an Atlassian site is your own site, a self-hosted GitLab or GitHub Enterprise is your own hostname, an MCP server names its own authorization host, one per server. You add those once. AWS is not shipped either: `aws sso login` opens `oidc.<region>.amazonaws.com`, one host per AWS region, so allow the region you use. The same goes for a login Cleat has not catalogued yet. Not every tool documents which page it opens. A few ask their own server for the address at login time, so it can move without the tool changing.

An origin on the list can still redirect your browser somewhere else, because following a redirect is what browsers do. The list bounds the first hop, not the last one.

**One click, one tab.** Your terminal already opens a clicked link itself, so the bridge defers plain links to it and opens only what the terminal will not: an OAuth authorize URL at an allowlisted origin. Off a terminal (a pipe, cron, `nohup`, `cleat login`) a plain link is deferred too, because nobody is watching the browser during an unattended run. Override with `CLEAT_BROWSER_BRIDGE=always`, which opens every URL the box picks at any origin, or `off`, which never auto-opens while the login callback proxy still runs for a listed origin. `always` does not finish every login. The callback that brings a hands-free login back into the box still needs the origin on the list, so that kind of login at an unlisted origin opens its tab and then waits. `cleat browser allow` fixes that one. When the mode is `always` or `off`, the launch summary says so on a `Browser:` row, so a bypass set in a shell profile months ago is never invisible.

**At most 6 opens a minute and 30 a session.** Every open is a real request from your host, so the bridge caps how often a box can cause one, in every mode including `always`. The minute is counted across every session, shell and login on the box. A URL past either cap is not opened. When the session, shell or login ends, Cleat says how many were held back and prints up to three of them to open by hand. No real login comes near the cap.

**`CLEAT_BROWSER_ORIGINS`** appends to the shipped list for one shell, never replaces it:

```bash
CLEAT_BROWSER_ORIGINS="auth.acme.example,oidc.eu-west-1.amazonaws.com" cleat
```

For a login worth shipping, Cleat prints the exact origin when it refuses one, so paste that into [an issue](https://github.com/cleatdev/cleat/issues/new) and it can ship as a default.

---

## Host connectivity

Containers can reach services on the host via `host.docker.internal`. No capability needed. User-defined hooks, MCP servers and HTTP endpoints on the host work out of the box. The one exception is a box under an [egress policy](#egress-pick-the-hosts-a-box-may-reach): it has no network of its own, so `host.docker.internal` is not reachable from it.

A box publishes no ports: Cleat passes no `-p`. A dev server Claude starts in a box answers at `localhost` on your machine only when you ask, with [`cleat open <port>`](#see-the-app-cleat-open). It forwards that one port on 127.0.0.1 and ::1 of your machine and nothing wider. From inside the box it answers as always: `cleat shell`, then `curl localhost:3000`.

```bash
# In .cleat.env (with env capability enabled)
CLAUDE_VISUAL_URL=http://host.docker.internal:3200
```

On any engine other than Docker Desktop, Cleat adds `--add-host host.docker.internal:host-gateway` automatically. That covers Colima, Rancher Desktop, Lima and rootless Linux, on a Mac as well as on Linux. Docker Desktop provides it natively, so Cleat leaves it alone there.

---

## Which uid the box runs as

Cleat maps the box user to your host UID, so files the agent writes come back owned by you. That holds because your uid usually means the same number inside a container as outside it.

A **user-namespaced engine** breaks that assumption. Rootless Docker maps you to container uid 0 and your subordinate uids to container 1, 2, 3, so your own number lands on a subuid that owns nothing. Docker Desktop for Linux remaps the same way without calling itself rootless. Since v1.5.1, on a Linux host, Cleat measures the mapping once per engine. It mounts a directory you own into a throwaway container, reads back the uid that container sees and caches the answer in `~/.config/cleat/state/uidmap`. On a Linux engine that does not remap, the measurement is your own uid and nothing changes. macOS never measures: every macOS engine runs the daemon in a VM whose file-sharing layer already presents your files as yours, so your own uid is passed exactly as before.

A box created on a namespaced engine before v1.5.1 keeps the old number frozen in its container config. It now says so at session start and names the fix: `cleat rm`, then start it again.

---

<a name="auto-upgrade-notifications"></a>

## Update offers

Cleat checks for new release tags at most once every 10 minutes via `git ls-remote --tags` (a lightweight network call that fetches no objects). When a newer version is out, an interactive start asks before Claude Code launches:

```
  ▸ Cleat update available: v1.5.4 → v1.6.0
    Upgrade now? (re-runs as the new version) [Y/n]
```

- Yes updates and re-runs your command on the new version. A Homebrew install runs `brew upgrade` instead. No keeps the version you have. Cleat does not ask again for that release.
- When Homebrew refuses the upgrade, Cleat points at what brew printed above it, names `brew upgrade cleatdev/tap/cleat` to run by hand and does not offer that release again, as after a no.
- Scripts and pipes are never asked. Neither is a git checkout with local changes: run `cleat update` there.
- Turn the check off with `CLEAT_NO_UPDATE_CHECK=1`.
- The result is cached in `update_check` under `~/.config/cleat/state/` (older installs are migrated automatically from `~/.cleat/.update_check`).
- A newer Claude Code is offered too, when a box is created (see [Update](#update)).

---

## Clipboard support

Clipboard works out of the box. When Claude Code (or any tool) calls `pbcopy`, `xclip` or `xsel` inside the container, the text is copied to your **host machine's clipboard**. No X11, display server or special terminal feature is required.

### How it works

A host-side clipboard watcher starts automatically alongside every Claude Code session. The container writes clipboard data to a shared file via a bind mount. The watcher claims the file and copies the content to your real clipboard using `pbcopy` (macOS), `xclip`, `xsel` or `wl-copy` (Linux). Each copy is picked up once and never replayed: the watcher consumes the payload as it delivers it and discards anything left over from an earlier session instead of replaying it onto your clipboard.

```
┌─────────────────────────────┐      ┌─────────────────────────────────┐
│  Docker container           │      │  Host                           │
│                             │      │                                 │
│  Claude Code                │      │                                 │
│    └─ echo "text" | pbcopy  │      │                                 │
│         └─ writes to ──────────────>  ~/.config/cleat/run/           │
│           /tmp/cleat-clip/  │      │  <container>/clip/              │
│                             │      │    └─ watcher claims the file   │
│                             │      │         └─ pbcopy / xclip       │
│                             │      │              └─ ✔ clipboard!    │
└─────────────────────────────┘      └─────────────────────────────────┘
```

An [OSC 52](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html#h3-Operating-System-Commands) fallback is available for terminals that support it, used automatically when the file bridge is not active.

```bash
# These all work inside the container, including from Claude Code:
echo "hello" | clip              # dedicated helper
echo "hello" | pbcopy            # macOS-style
echo "hello" | xclip -selection clipboard  # Linux-style
echo "hello" | xsel --clipboard  # Linux-style (alternative)
git log -1 --format=%B | clip    # copy last commit message
```

**Limits:** Payloads are capped at 100KB. Reading text back (`xclip -o`, `xsel --output`, `pbpaste`) is not supported. Images reach Claude Code through ctrl+v, below.

---

## Image paste (ctrl+v)

Paste a screenshot into Claude Code inside a box the way you would anywhere
else. Copy the image on your host, click into the box's Claude prompt and press
**ctrl+v**. About a second later the prompt shows `[Image #1]`.

It is `ctrl+v`, not `cmd+v`. The box's Claude Code runs as Linux, which binds
image paste to ctrl+v. On a Mac, cmd+v is captured by your terminal as a text
paste and never reaches Claude Code.

Nothing to install or enable. At session start Cleat drops a small `xclip` shim
into the box ahead of the real one. A host watcher answers the box's image
probes from your clipboard. An existing box picks it up on its next
`cleat start` or `cleat resume`, no recreate needed.

The channel only ever carries an **image**. The box cannot ask the host for
clipboard text, so passwords and tokens can never travel it. The served image is
validated on the host by magic bytes (a real PNG, JPEG, GIF or WebP, nothing
over 10 MB) then handed to a program inside the box, never a shared-folder write
by the host. Turn it off entirely with `CLEAT_NO_CLIPBOARD_IMAGE=1`.

---

## Companion tools

If you run Cleat on macOS, [Clyde](https://github.com/kl0sin/clyde) is a menu-bar
monitor for Claude Code sessions. It tags sessions running inside a Cleat box with
a **cleat** badge so you can tell sessions in a box apart from native ones. It also
shows attention alerts when a session needs you. Enable the host hook bridge once
with `cleat config --enable hooks` and Clyde picks up your boxes automatically.
Turning on `hooks` lets the box choose when your host hooks run (see [Hooks](#hooks)).
Separate MIT project, no affiliation.

---

## Troubleshooting

### Clipboard not working

If `pbcopy`/`xclip`/`xsel` inside the container doesn't copy to your host clipboard:

1. **Check the bridge is active.** Inside the container, run `ls /tmp/cleat-clip/.host-ready`. If the file exists, the host watcher is running.
2. **Check clipboard commands on the host.** The watcher needs `pbcopy` (macOS), `xclip`, `xsel` or `wl-copy` (Linux) available on your PATH.
3. **Rebuild the container.** If you upgraded from an older version, run `cleat rm && cleat start` so the new clipboard mount is created.
4. **Large payloads.** The clipboard is capped at 100KB. For larger content, write it to a file in `/workspace` and copy from the host.

### Docker not running

An interactive `cleat` starts Docker for you (see **Docker autopilot** above), so
you rarely see a raw daemon error now. If Cleat prints `Docker isn't running`, run
the exact start command it shows. This happens by design when the auto-launch can't
help: a script or CI run (no TTY), `CLEAT_NO_AUTOSTART=1`, a root-owned Linux engine
or an in-distro WSL2 engine (the message hands you `sudo systemctl start docker`), a
WSL2 distro with interop disabled (start Docker Desktop on Windows and enable WSL
integration for the distro) or a remote `tcp://`/`ssh://`/`npipe://`/`fd://`
endpoint (start it where it runs). `Docker is running, but you can't reach its
socket` is permission, not a down daemon: add yourself to the docker group with the
printed `sudo usermod -aG docker <user>`, then log out and back in. When it says `Docker isn't
installed` instead, take the install offer or run the printed install command.

### Permission denied on install

```bash
# If /usr/local/bin is not writable, the installer uses sudo automatically.
# You can also install to a custom location:
ln -sf "$(pwd)/bin/cleat" ~/.local/bin/cleat
```

### Container naming

Each container is named `cleat-<dirname>-<hash>` where the hash is derived from the full absolute path of the project directory. This means two projects with the same directory name (e.g. `~/code/client-a/api` and `~/code/client-b/api`) get separate containers automatically. The container name is printed before every session so you always know which box you're in.

### Rebuilding after Claude Code updates

Claude Code is baked into the image. When Cleat creates a box and a newer Claude Code has shipped, it offers to update the image first. For a box you already have, run `cleat upgrade-claude` (`latest` by default, or `stable` or a version): it updates the image in place and offers to recreate the box. `cleat rebuild` builds the whole image again on your machine and recreates no box.

```bash
cleat upgrade-claude
```

### Files created as root

This shouldn't happen. The entrypoint maps your host UID/GID. If it does, check that Docker is passing through `HOST_UID` and `HOST_GID` correctly:

```bash
cleat shell
id    # should show your UID/GID
```

---

## Uninstall

```bash
cleat nuke        # remove every box, the image and the shared build cache (asks you to type nuke)
cleat uninstall   # remove CLI symlinks
rm -rf ~/.cleat   # remove the repo clone
```

Fork copies are kept. `cleat fork prune` removes them once their boxes are gone. Your project files and `~/.claude` credentials are never touched.

`~/.config/cleat` (config, trust, fork copies and the logins of `cleat account`) stays. Remove it with `rm -rf ~/.config/cleat` once you no longer need them.

If `cleat` came from a Homebrew keg rather than this installer, the commands defer
to brew. `cleat update` runs `brew upgrade cleatdev/tap/cleat`. `cleat uninstall`
asks first, because `brew uninstall` removes the whole keg where this command
only drops a symlink, then runs it on a yes. Deleting the prefix symlink
by hand would leave brew believing cleat is installed while the command is gone
from your `PATH`. `cleat install` refuses outright: brew already linked it.

When `brew` isn't on your `PATH` (a shell that never ran `brew shellenv`, or cron)
nothing is run and the command to run is printed instead. Same for
`cleat uninstall` outside a terminal: it never removes an install unattended.

**Updates work the same either way.** The on-start "update available" offer,
its throttle and its memory of a version you declined are identical on both
install methods. Accepting it runs `brew upgrade` on a Homebrew install and
moves the checkout on a script install, then continues your session on the new
version. A Homebrew upgrade that fails is remembered as a declined version is.

**Switching install method loses nothing.** Config, trust, boxes, fork
workspaces and Claude history live outside the install (`~/.config/cleat`,
`~/.claude`, your project's own `.cleat`). Boxes are identified by project path
rather than by where Cleat lives. Remove the install you have, then add the
other. Every box is exactly where you left it.

**One cleat per machine, from cleat's own installers.** The installer and `cleat install` refuse to add a second
install at a different path, because from then on `PATH` order decides which one
runs. Re-installing over the path you already have is fine, that is an upgrade.
A different path is refused and `--force` replaces it
(`curl -fsSL https://cleat.sh/install | bash -s -- --force`). A Homebrew keg is
never replaced, even with `--force`. `cleat status` lists them all when it finds
more than one.

---

## Contributing

Open an issue, or work on a branch and open a pull request.

```bash
git clone https://github.com/cleatdev/cleat.git
cd cleat
./test.sh                                         # the suite stays green
(cd ~/some-test-project && "$OLDPWD/bin/cleat")   # try the change on a project
```

### Releasing

Releases are cut by tagging a commit on `main`:

```bash
git tag vX.Y.Z
git push --tags
```

The installer and updater both resolve the latest semver tag automatically. No release branch is needed.

---

## License

[MIT](LICENSE)

---

<sub>Cleat. Claude Code with permissions off. Your machine stays clean. | <a href="https://cleat.sh">cleat.sh</a></sub>
