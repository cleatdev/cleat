# Where the proof of the egress cage lives now

The manual release test (`test/manual/egress-release.sh`, with its steps in
`test/manual/egress-release.d/`) proves the egress cage by hand on a Mac. It has 139 steps and
takes hours of a person's time, which nobody can spend again after every small change. This file
maps each step to the automated test that proves it now, then lists the little that still needs
a person.

Written on 2026-11-10 against the tree that carries the front screen and the grouped list of the
egress editor.

## The numbers

| | Steps |
|---|---|
| Steps in the manual release test | 139 |
| Scaffolding of the manual run itself (its env file, its checkpoints, its sign-off) | 15 |
| Proven by automation | 95 |
| Proven by automation but for one part a person still does | 6 |
| Left to a person, on the short list below | 11 |
| Open: not automated and not on the short list | 12 |

Of the 95 automated steps, 76 have a case that runs on a real Docker engine
(`test/e2e/egress-real.sh`), 12 rest on unit tests alone, 4 on a CI job alone and 3 on the
terminal-level tests. The 17 steps for a person fold into 8 items that take about fifteen minutes
at the keyboard.

Four things keep these numbers honest:

- The real-engine cases ran from inside a Cleat box against Docker Desktop on a Mac, where the
  engine reads as `desktop-linux`. They have never run on macOS itself. Item 1 of the short list
  is that first run.
- The two CI jobs that run the harness (`e2e-egress-macos`, `e2e-egress-linux`) were written in
  a session that pushed nothing. Neither has ever run.
- The terminal-level tests (`pty` in the map) were being written the same night by another
  hand. The map names the file and no test of it.
- From inside a box a `cleat start` after a stop sometimes makes the container again, because
  the engine reports bind sources that box cannot see. A case that meets this says so in its
  remark and leaves out the half that needed the same container. On a Mac outside a box the
  sources are real paths, so it should not happen there: E62 printing `same container` in item
  1 is the sign. The halves this touches are in E62, E64, E71 and E79.

## How to read the map

- `E24` and its like are cases of `test/e2e/egress-real.sh`. `./test/e2e/egress-real.sh --list`
  prints all 80 with what each proves.
- `` `egress_ui.bats` "name" `` is a unit test in `test/unit/`, run by `./test.sh` against a
  recording Docker stub.
- `CI integration` is a case of `test/integration/egress.bats`, which runs on a real engine in CI.
- `pty` is `test/unit/egress_pty.bats`, which drives the editor through a real pseudo-terminal.
  `stale as written` marks a manual step that walks the editor as it was before the front screen
  and the grouped list. Its keystrokes no longer fit the screens, so nobody should run it as
  written. What it meant to prove is the pty tests' job now.
- `residue N` is item N of the short list below.
- `(extra)` after a step's title marks a step the manual run treats as more evidence, not as a
  gate.

The verdicts:

| Verdict | Meaning |
|---|---|
| automated | A test proves it with nobody watching |
| automated, first real run owed | A case exists and passed, but the half that matters could not run from inside a box. Its first real run is the Mac or CI |
| automated, one part for a person | Automated except for the one part named |
| a person | On the short list |
| open | No proof from automation and not worth a place on the short list. Each is explained under What is still open |
| scaffolding | The manual run's own bookkeeping. Nothing to prove |

## The map

| Step | What it proves | Where the proof lives now | Verdict |
|---|---|---|---|
| 0.1 | The run certifies one commit and a clean tree | Scaffolding. CI runs on the pushed commit and the harness header names the CLI, its version and image spec | scaffolding |
| 0.1s | Three bats files and two relay regressions pass under the Mac's bash 3.2 | CI job `test-macos-bash32` runs the whole suite under `/bin/bash` 3.2, the `ps` branch of the relay tests included | automated |
| 0.1x | The whole suite and the mutation harness pass on a Mac (extra) | CI jobs `test-macos-bash32` and `mutation-linux` | automated |
| 0.2 | The env file: an isolated config and helper functions | Scaffolding. The harness makes its own sandbox (HOME, TMPDIR, config) and checks it before every cleat command | scaffolding |
| 0.3 | Host facts: engine kind, API version, uid, bash, VM manager, file sharing | Harness header (engine, kind, bash). `egress_engine.bats` "egress engine: Docker Desktop splits by host into macOS, Windows and Linux", `egress_engine.bats` "egress engine: the API floor is 1.41, compared as integers". CI `e2e-egress-macos` fails unless the kind reads `desktop-macos`. The two Docker Desktop settings are facts of one machine: residue 8 | automated, one part for a person |
| 0.4 | Nothing of an earlier attempt is left, the real config holds no policy | Harness guards: leftovers by exact name, a foreign caged box, the inventory taken before | automated |
| 0.5 | The box image is built from this tree, relay and entrypoint included | Harness `ensure_image`: built by hand from `docker/`, labelled with a hash of `docker/`, rebuilt when the hash moves. `egress_gateway.bats` "egress: a caged create refuses a box image older than the relay and creates nothing" | automated |
| 0.6 | The pinned gateway digest resolves on amd64 and arm64 | E06 (the pin is a digest, the registry lists a linux/amd64 and a linux/arm64 build under it and the image carries this tree's gateway code). Started on arm64 in the runs of 2026-11-10. Started on amd64 by both CI jobs, which have never run | automated |
| 1.1 | The integration file's allowing branch passes 14 of 14 outside a box | CI `e2e-egress-macos`, step `Integration file, the allowing branch`. Never run. All but one of its properties are also cases of the harness: E02, E03, E10, E20, E31, E32, E62, E63, E65, E69, E76, E79, E90. A socket volume removed between create and start is the integration file's alone | automated, first real run owed |
| 1.1b-prep | With no policy nothing pulls the gateway image | E70 (no gateway object, no volume, nothing rendered). `egress_config.bats` "egress default: no egress section means the box is created with a normal network". The harness never removes the gateway image, which other boxes may use | automated |
| 1.1b-launch | Two launches with no policy read `Egress: off` | E70. `egress_ui.bats` "egress ui: with no policy the summary reads off and records nothing" | automated |
| 1.1b-shell | An uncaged shell carries none of the four caged settings | E70 (what the CLI hands an uncaged session). `egress_gateway.bats` "egress gateway: cleat shell and cleat login into a caged box carry the proxy environment" | automated |
| 1.1b-check | The default box: normal network, no gateway, the shipped agent note, `host.docker.internal` resolves | E70 | automated |
| 1.2a | The first allow turns the policy on and names every box made without it | E71. `egress_ui.bats` "egress save: the refusing boxes note marks each running box and counts them" | automated |
| 1.2-pull | A first gateway pull that fails refuses and creates nothing (extra) | E74. `egress_gateway.bats` "egress: a missing gateway image refuses the launch and names the image" | automated |
| 1.2b | The first caged launch: plain pull lines, the summary, a Claude that answers | Harness setup, E04, E62 (the launch summary). `regressions.bats` "regression vNEXT: the gateway image pull printed its colour codes as text". A Claude that answers inside the cage: residue 2 | automated, one part for a person |
| 1.3a | Status healthy, a listed host answers, an unlisted one gets the 403 and its body | E04, E10, E20, E19 | automated |
| 1.3b | What a session gets: four settings, the proxy, no way round it, sudo and npm working | E19, E31, E12, E16 (known gap). `entrypoint.bats` "entrypoint: a caged box names itself in /etc/hosts so sudo stays quiet", `entrypoint.bats` "entrypoint: chowns ~/.npm so npm can write its cache". `cleat shell` itself needs a terminal, so the harness reads the session environment from the CLI | automated |
| 1.3c | `why`, `test`, `log` and `status` agree | E21, E22, E04 | automated |
| 1.3d | What Claude does at a denial | Residue 3. Model behaviour, recorded and not judged | a person |
| 1.4a | The session-end report names the denied host and no paired host | E24 (the report over the real gateway's rows: this session alone, three hosts shown, the rest counted). Wording: `egress_ui.bats` "egress report: the session end report shows at most three denied hosts and counts the rest", `egress_ui.bats` "egress report: the session end report reads only the bytes appended during the session". The report at the end of a real session and whether Claude called a paired host: residue 3 | automated, one part for a person |
| 1.4b | After a stop: the log, a quiet status, the objects that stay | E22, E62 | automated |
| 2.0 | Sitting 2 starts on the right commit and image | Scaffolding. The harness compares the image's `docker/` hash on every run | scaffolding |
| 2.1 | An engine off the validated list refuses and creates nothing | E90. `egress_engine.bats` "egress engine: an allowlisted but unvalidated engine refuses and names the checklist". CI `test-integration` runs `egress.bats` on its refusal branch | automated |
| 2.2 | On the validated engine status shows gateway rows, not a refusal | E90, E04 | automated |
| 2.3 | The `host.docker.internal` probe (records) | E01 (a caged box carries no extra host), E31 (the name does not resolve in the cage), E40 and E59 (refused even when listed), E70 (it resolves with no policy). The bare `--add-host` reading on `--network none` is not taken | automated |
| 2.4a | A one-host policy lists the core hosts and that host | E05 (the rendered policy is exactly the saved one plus the core). `smoke.bats` "smoke: cleat egress status and --list after a save do not trip set -u" | automated |
| 2.4b | The launch under that policy | Harness setup, E04. A Claude session is only the vehicle here | automated |
| 2.4c | Box and gateway shape, the three normalization strings | E01, E02, E04 (the CLI's own shape check reads `verified` on the engine of the run). The three probe containers are not created | automated |
| 2.5 | An allowed host answers and is logged as allowed | E10, E22 | automated |
| 2.6 | A denied host gets the 403, the reason header and both body sentences | E20 | automated |
| 2.7a | The socket serves the box user only, box root cannot unlink it | E03, E41, E77 | automated |
| 2.7b | A socket owned by another uid cuts the box off and each surface names the fix | E77. The cut-off half runs only where the box user is not root, which it was in every run of 2026-11-10: first real run owed (residue 1, both CI jobs). The stale relay row: E78. `regressions.bats` "regression vNEXT: the relay row blamed the relay when the socket refused the box" | automated, first real run owed |
| 2.7c | `cleat egress restart` heals it | E77 | automated |
| 2.8 | No route, no resolver, no raw socket | E30, E31, E32. The record of the host's own public address (residual 30) is not taken | automated |
| 2.9a | A stop takes the gateway down with the box and status reads quiet | E62 | automated |
| 2.9b | A resume brings the gateway up first, the relay within seconds, no advisory, the notice once | E62 | automated |
| 2.10a | A killed gateway is an outage: no 200, no 403, status and `cleat status` say so | E63. CI integration `egress integration: a killed gateway is an outage and a restart heals it with no box restart` | automated |
| 2.10b | A restart heals it with no box restart | E63, E53 | automated |
| 2.10c | A gateway the engine restarts raises no relay alarm | E80 (`cleat status` stays quiet inside the window. Known gap H2: a launch inside it still prints the advisory). `egress_ui.bats` "egress status: the cleat status egress row names a relay only behind a healthy gateway", `egress_ui.bats` "egress report: a silent relay is named at session end behind a healthy gateway only" | automated |
| 2.11a | `[setup]` installs through the cage with its pack, four settings in its environment | E76 | automated |
| 2.11b | Without the pack setup fails as policy with exit 100 and `why` names the pack | E76 | automated |
| 2.11-repo2 | The second apt repository is refused by its own pack (extra) | E76 covers the path with another package. The `docker-ce-cli` row of `why` is not asserted | automated |
| 2.12 | `cleat rm` leaves nothing | E69 | automated |
| 2.13a | The editor at 80x24, scripted | pty. Stale: the step walks the editor as it was before the front screen and the grouped list | automated |
| 2.13b | The editor at 80x24 under real keys | pty for what the keys do. Stale as written. How it looks and feels in a real terminal: residue 5 | automated, one part for a person |
| 2.14a | Every other picker ignores chords, `cleat config` holds its frame at 80 and 50 columns | Not the egress editor, so not pty. `config.bats` "_read_keypress: arrows in either form, Esc alone or twice, chords and longer sequences", `config.bats` "config draw: every row stays one column short of the window", `config.bats` "config draw: a cut row ends in an ellipsis and a wide window cuts nothing", `regressions.bats` "regression v1.2.0: stray arrows and unknown escape sequences never cancel the pickers" | automated |
| 2.14b | The same under real keys | Unit tests as 2.14a. Real keys in a real terminal: residue 5 | automated, one part for a person |
| 2.14-brew | The same reader under Homebrew bash (extra) | Unit tests as 2.14a, run under bash 5 by CI `test-linux` | automated |
| 2.15-pre | A running caged box with a session | Scaffolding. Harness setup | scaffolding |
| 2.15a | `packs`, `--list`, `help` and the status rows (extra) | `smoke.bats` "smoke: cleat egress packs lists every pack", `smoke.bats` "smoke: cleat egress status and --list after a save do not trip set -u". E04 | automated |
| 2.15b | A reload never replaces the gateway and the agent note follows | E50, E52 | automated |
| 2.15c | A hand edit reaches the box only at reload (extra) | E52 | automated |
| 2.15d | The policy bind: same bytes, 755 and 644, read-only for its owner, `docker cp` refused | E08, on the engine of the run. On macOS itself: residue 1 and CI `e2e-egress-macos`, never run | automated, first real run owed |
| 2.15e | What `.Source` reads for a symlinked path (extra, records) | Nothing. A reading of Docker, not a claim of the product. The harness refuses a sandbox root that is a link | open |
| 2.15f | `[egress]` in `.cleat` is ignored, a config inside the project refuses (extra) | E45, E90. `egress_config.bats` "egress config: a project cleat section is ignored with a named warning", `egress_config.bats` "egress config: a config dir inside the workspace refuses to enable a policy" | automated |
| 2.15g | The next launch names a host added since the last one, once | E75 | automated |
| 2.15h | Two terminals: the second save refuses | pty (stale as written). `egress_config.bats` "egress config: a concurrent policy edit refuses rather than overwriting", `regressions.bats` "regression vNEXT: the egress editor save wrote away a deny saved in another terminal". Three verbs at once: E68 | automated |
| 2.15i | git, npm and their refusals through the relay (extra) | E11 (github answers, gitlab is refused with a 403), E12 (npm answers, its cache is writable, the yarn registry stays off), E13, E14 | automated |
| 2.16a | One relay death heals itself with one fresh heartbeat loop | E78 | automated |
| 2.16b | A dead supervisor is named by status, `cleat status` and the next launch | E78. The words at session end: `egress_ui.bats` "egress report: a silent relay is named at session end behind a healthy gateway only" | automated |
| 2.16c | `restart --shim` heals it with no box restart | E78, E44 | automated |
| 2.17-pre | A running box with no session | Scaffolding. Harness setup | scaffolding |
| 2.17a | A crash the engine restarts (extra) | E80 | automated |
| 2.17b | The gateway removed under a running box (extra) | E64 | automated |
| 2.17c | The gateway removed under a stopped box (extra) | E64, its second half. From inside a box that half ran in one full run of 2026-11-10 and gave way to a recreate in the others (see the note on recreates above). `egress_gateway.bats` "egress restart: a stopped box gets its gateway ready and stopped, and names cleat start" | automated |
| 2.17d | A launch beside an orphaned gateway waits for the new relay | E79. CI integration `egress integration: gateway alive and box gone reports orphaned rather than healthy` | automated |
| 2.17e | The host loses its network: rows say the name did not resolve | E81 (a listed name that resolves nowhere gives the same row and words). Nothing is switched off | automated |
| 2.18a | Fork exhaustion with no traffic: the heartbeat loop starts itself again | E84, first hold (60 s at the pid limit, idle). `regressions.bats` "regression vNEXT: a pid exhaustion ended the relay supervisor or its heartbeat loop for good" | automated |
| 2.18b | Fork exhaustion under traffic: the supervisor starts itself again | E84, second hold (45 s, one connection a second). The relay is back by itself every time. The restart in place fired in some runs and not in others, so the case records it and `regressions.bats` "regression vNEXT: a pid exhaustion ended the relay supervisor or its heartbeat loop for good" forces it. Also `entrypoint.bats` "egress shim: the fourth quick end in a row is the last one, never a spin" | automated |
| 2.19 | A storm of refusals leaves the relay and the gateway up (extra) | E85 (400 requests at once through the relay, each counted by the gateway, no relay ended). E48 floods the socket itself with thousands more | automated |
| 2.20a | The docker capability refuses a policy write and a launch | E73 | automated |
| 2.20b | On a terminal the refusal comes before any recreate question | E73 off a terminal. The order on a terminal: `egress_require.bats` "egress require: a refused capability on a terminal refuses before the recreate prompt and removes nothing" | automated |
| 2.20c | The same with the box stopped. `cleat run` keeps the box | E73. `egress_require.bats` "egress require: off a terminal a host-paths recreate meets a refused capability before its teardown" | automated |
| 2.20d | ssh and hooks are refused, a plain shell still opens | E73 | automated |
| 2.20-hooks | The hooks escape voids the claim and says so (extra) | Unit only: `egress_ui.bats` "egress status: the hooks escape prints a claim void row in status", `egress_ui.bats` "egress report: the hooks escape prints the claim void line with nothing else to report", `egress_require.bats` "egress require: a changed create-time fact refuses" | automated |
| 2.21a | Open for one session: logged, still refusing what no mode allows, over at the stop | E59 | automated |
| 2.21b | Off for one box recreates it with a network and removes its gateway | E61 | automated |
| 2.21c | `--inherit` on a running uncaged box says it keeps its network | E61. `egress_ui.bats` "egress save: a box save to a running box made without egress control says it keeps its network" | automated |
| 2.21d | Open for every box and back (extra) | E86. `egress_gateway.bats` "egress open: --always writes mode open in the global section and keeps the entries". The way back through the editor: pty (stale as written). E86 goes back through the saved file and a reload | automated |
| 2.21e | The box editor shows what the box gets, its open goes through the session marker | pty (stale as written). The files and the gateway: E54, E55, E59. `egress_ui.bats` "egress box: the box editor shows the global packs ticked for every box" | automated |
| 2.22 | A pack's new host is held until reviewed (extra) | E83. `egress_catalogue.bats` "egress pin: a pack host added after the pin is held out of the resolution", `egress_catalogue.bats` "egress pin: status names the held hosts", `egress_catalogue.bats` "egress review: a pipe without --yes refuses", `egress_catalogue.bats` "egress review: accepting re-pins rev, date, digest and hosts in one write" | automated |
| 2.23 | The session-end report in full (extra) | E24 (a refused handshake apart from the denials, the refused port on its own line). The refusals themselves: E33, E38, E40. `egress_ui.bats` "egress report: a refused handshake is reported separately and is never offered as a fix", `egress_ui.bats` "egress report: port refusals are counted on their own line" | automated |
| 2.24-pre | A box made by the last release from its image | Nothing. Needs the released CLI and the released image under the name the CLI uses. The nearest scripted box is E71's. See What is still open | open |
| 2.24-spec4 | An image older than the relay refuses a caged create (extra) | `egress_gateway.bats` "egress: a caged create refuses a box image older than the relay and creates nothing" | automated |
| 2.24-back | The candidate image back | Scaffolding | scaffolding |
| 2.24a | With egress never turned on an old box launches unasked | `egress_config.bats` "egress default: a box with no policy is created with the config hash v1.5.4 gave it". E70 | automated |
| 2.24b | A policy saved while that box runs says it keeps its network | E71 | automated |
| 2.24c | Off a terminal that box refuses and is kept | E71 | automated |
| 2.24d | One question over an old image, declined | `egress_require.bats` "egress require: a declined cage-on recreate over an image older than the relay asks nothing more" | automated |
| 2.24e | Moved host paths after a declined refresh refuse and keep the box | `egress_require.bats` "egress require: a teardown that refreshes no image refuses an image older than the relay first" | automated |
| 2.24f | The question accepted before the tag still keeps the box | `egress_require.bats` "egress require: a refresh that leaves the image older than the relay keeps the box" | automated |
| 2.24g | The plain question, declined | `egress_require.bats` "egress require: a cage-on recreate over an image with the relay asks the plain question", `egress_require.bats` "egress require: a declined recreate prompt is not asked again by the gate" | automated |
| 2.24h | A gateway image that cannot be pulled refuses before the box goes | E74. `egress_require.bats` "egress require: a recreate that cannot pull the gateway image refuses before its teardown" | automated |
| 2.24i | Accepted: the box comes back caged | E82 (a recreate lands caged with one gateway). `egress_require.bats` "egress require: a box that predates its policy offers a recreate on a terminal and recreates it caged on yes". The yes on a box of the last release: see What is still open | automated |
| 2.24j | A box whose policy was removed refuses and is kept | E72 | automated |
| 2.24-down | The last release driving a caged box (extra) | Nothing. Needs the released CLI. It backs one release-note line | open |
| 2.24-clean | Cleanup of the upgrade scenario | Scaffolding | scaffolding |
| 2.25a | The policy is exactly the core pack | E05 (the core hosts are in every rendered policy and nothing unlisted is) | automated |
| 2.25b | A login through the cage | Residue 4 | a person |
| 2.25c | A tool turn and a WebFetch with only the core hosts | Residue 2 | a person |
| 2.25d | The same after a live account switch | Residue 4, its second half. Needs a second login | a person |
| 2.14-acct | The accounts picker under real keys | Unit tests as 2.14a. Real keys: residue 5 | automated, one part for a person |
| 2.25e | WebSearch with a deny in place (extra) | Nothing. Model-side behaviour in a logged-in session. Left off the short list | open |
| 2.26 | Another engine refuses (extra) | E90. `egress_ui.bats` "egress require: the editor still opens on a refused engine". CI `colima-macos` runs `egress.bats` on its refusal branch | automated |
| 2.27a | Global off through the editor | pty (stale as written). `egress_gateway.bats` "egress off: the global confirmation lists every box still under a policy and names the refusal" | automated |
| 2.27b | A caged box after the global off refuses and stays caged | E72, E56 | automated |
| 2.27c | On again from `cleat config`: one Saved line | `egress_ui.bats` "egress ui: turning egress on from the config editor writes mode strict and no other key", `egress_ui.bats` "egress ui: the config editor never offers egress in project scope", `regressions.bats` "regression vNEXT: one Enter on the Egress row of cleat config printed two Saved lines". The editor that opens next: pty (stale as written) | automated |
| 2.27d | Ready for sitting 3 | Scaffolding | scaffolding |
| 2.28a | Sweep: an orphaned gateway is stopped (extra) | Unit only: `egress_gateway.bats` "egress: the idle sweep stops a gateway whose box is stopped", `egress_gateway.bats` "egress: the idle sweep never stops the gateway of the box being launched". The harness never turns the sweep on: it walks every gateway on the daemon | automated |
| 2.28b | Sweep: a gateway with no box is removed (extra) | Unit only: `egress_gateway.bats` "egress: the idle sweep removes an orphaned gateway with its volume" | automated |
| 2.28c | Sweep: an idle detached caged box is stopped with its gateway (extra) | Unit only: `idle_sweep.bats` "sweep: stops an idle, detached box past the grace window", `egress_gateway.bats` "egress: the idle sweep never stops a gateway whose box is running" | automated |
| 2.28d | Sweep: a gateway inside a create window is left alone (extra) | Unit only: `egress_gateway.bats` "egress: the idle sweep skips a gateway inside the create window" | automated |
| 2.28-clean | Cleanup of the sweep scenario | Scaffolding | scaffolding |
| 2.29 | `cleat run` on a stopped box and `upgrade-claude` leave no second gateway (extra) | E82. `egress_gateway.bats` "egress: teardown removes the gateway before the box at every removal family", `regressions.bats` "regression vNEXT: the Claude Code upgrade recreate removed a caged box before the capability refusal" | automated |
| 2.30 | Can a box disarm its own unsafe-rm guard (extra) | Nothing. Needs a Claude session and gates no code. Left off the short list | open |
| 2.31 | The amd64 gateway starts and enforces (extra) | Both CI jobs run the amd64 gateway natively. Never run | automated, first real run owed |
| 3.0 | Sitting 3 starts on the right commit and image | Scaffolding | scaffolding |
| 3.1a | A caged session and its readings before the quit | Residue 6 | a person |
| 3.1b | Docker Desktop quit: the session ends with no out-of-memory line | Residue 6. The rule itself: `regressions.bats` "regression vNEXT: a session ended by a box stop was reported as out of memory" | a person |
| 3.1-down | While Docker is down cleat says so and never says refused (extra) | `egress_ui.bats` "egress status: status exits 0 on a refused engine, with the gateway down and with Docker down", `egress_ui.bats` "egress log: a down daemon is a daemon error, and a missing gateway says so" | automated |
| 3.1c | After the reopen every state is named before any cleat command | Residue 6. The states themselves: E62 (both stopped), E79 (orphaned) | a person |
| 3.1d | The resume brings the gateway up first with no advisory | Residue 6. The logic: E62, E79 | a person |
| 3.1e | A second quit, cleat starts Docker Desktop itself | Residue 6, once is enough | a person |
| 3.2 | The VM killed under a running box (extra, destructive) | Nothing for the VM kill. The nearest: E80 kills the gateway alone from the engine's side. Left off the short list | open |
| 3.3a | Before the sleep | Residue 7 | a person |
| 3.3b | After an hour of sleep requests work and the relay listens | Residue 7, cut to a few minutes. The full hour: see What is still open | a person |
| 3.4ev | The overnight run: the evening | Nothing. A night. See What is still open | open |
| 3.4b-ev | The stale credential: evening (extra) | Nothing. Needs eight hours and a second login. Left off the short list | open |
| 3.4lid | Around the lid sleep | Residue 7 covers one lid sleep. The half hour inside a night: see What is still open | open |
| 3.4am | The morning: no minute without egress that status did not name | Nothing. A night. See What is still open | open |
| 3.4b-am | The stale credential: morning (extra) | Nothing. As 3.4b-ev | open |
| 3.4dd | Docker Desktop quit and reopen after the night | Residue 6 covers the quit and reopen. After a night: see What is still open | open |
| 3.5 | Final cleanup leaves nothing | Harness teardown by exact name, then the inventory against the start of the run. E69 | automated |
| 5.1 | What is owed before the tag (CI on the commit) | The release process. A person reads CI | scaffolding |
| 5.2 | The record draft for docs/egress-validation.md | The release process | scaffolding |
| 5.3 | The concept/46 paragraph draft | The release process | scaffolding |
| 5.4 | The fixes confirmed and the release decision | The release process. The decision is the maintainer's | scaffolding |
| 5.5 | The report | The release process | scaffolding |

## What a person still does

Eight items, about fifteen minutes at the keyboard. Item 1 runs unattended for about twenty
minutes first, so start it and come back. Items 6 and 7 stop Docker Desktop and sleep the
Mac, so save your work in every box before them and do them last.

### Before you start

On the Mac, outside any box, in the `cli` checkout under test:

```bash
docker ps --filter label=sh.cleat.egress-hash --format '{{.Names}}'
```

It must print nothing. A name it prints is a caged box of yours that is running. The harness
refuses to start beside one, because a policy saved for every box is pushed at once into the
caged boxes that run. Stop it from its own project with `cleat stop` before you go on, so that
nothing below can reach it.

```bash
./test/e2e/prove-bites.sh
./test/e2e/egress-real.sh
rc() { XDG_CONFIG_HOME="$HOME/.cleat-residue/config" CLEAT_NO_IDLE_SWEEP=1 CLEAT_NO_UPDATE_CHECK=1 CLEAT_NO_CLAUDE_UPDATE_CHECK=1 "$HOME/.cleat-e2e/cli/bin/cleat" "$@"; }
mkdir -p ~/.cleat-residue/proj && cd ~/.cleat-residue/proj
rc egress allow example.com
```

The first two lines are item 1. The second also builds the box image `cleat-mtval` from this
tree and leaves a copy of this tree's CLI that uses that image, at `~/.cleat-e2e/cli/bin/cleat`.
`rc` runs that copy with a config directory of its own. So your own `cleat` image and your saved
policy are not touched. Your daily boxes are not touched either: the check above made sure no
caged one runs. Nothing is pulled or rebuilt under your feet. `rc`
runs with your real home directory on purpose: it may read your Keychain and open your browser,
which is what the items below are about.

Keep that order. `prove-bites.sh` tests deliberately broken copies of the CLI at the same path
and removes the last of them when it ends. So the harness itself must be the last of the two to
run before you use `rc`.

Define `rc` again in every new terminal window you use.

### 1. The harness on the Mac itself

```bash
./test/e2e/prove-bites.sh
./test/e2e/egress-real.sh
```

Look at:

- The header line `validated line   as shipped (desktop-macos is on it)`. Any other wording means
  the engine was not read as Docker Desktop on macOS.
- The line for E77. It must carry no remark about the box user being root: on a Mac the half
  that hands the socket to another uid runs for the first time.
- The line for E62, which should say `same container`.
- The last line of the first command: `PASS: every broken copy was caught (6 of 6)`.
- The last lines of the second: `nothing of this run is left`, then `PASS: ... 0 failed`.

Pass: both say PASS. A case that prints `HOLDS now: drop its mark` is good news and not a
failure. Anything else: keep the `logs` directory the last line names.

### 2. A real Claude Code session inside the cage

```bash
rc
```

The first launch creates the caged box. If Claude Code opens on a sign-in screen, sign in: that
is item 4 done early. Look for a row that starts `Egress:     strict` in the launch summary.
Then send these three, one at a time:

```
reply with just ok
Use the Bash tool to run: node -e 'fetch("https://example.com/").then(r => console.log("status", r.status))'
Use the WebFetch tool to fetch https://code.claude.com/docs/en/network-config and list the hostnames it names.
```

Pass: Claude answers the first. The second prints `status 200`. The third lists hostnames.

The first is the one check of a change no test could make without a login. A caged session sets
`NODE_USE_ENV_PROXY=1` so that Node programs use the relay. Claude Code may read that variable
too, which would change the path of its own traffic. Its answer shows that it still reaches
its API with the variable set. The second shows what the variable is for, from inside a tool
turn: without it the line reads `fetch failed`. Case E15 makes the second check from a script.
Nothing but this item makes the first.

Keep the session open.

### 3. A denial and the report when the session ends

In the same session send:

```
Use the Bash tool to run: curl -sS -m 20 https://example.org/
```

Then type `/exit` and read what Cleat prints after the session.

Pass:

- curl fails with a 403 from the proxy. Note what Claude says about it. It should name the
  policy and not try another way round. This is the model's behaviour: write it down, there is
  no wrong answer to fail on.
- After `/exit`: `! 1 destination was denied by egress policy this session`, a row that names
  `example.org` and the line `cleat egress log     every denial with timestamps`.
- Every host the report names is one you asked for. A row for a host you never asked for
  (`http-intake.logs.us5.datadoghq.com`, `mcp-proxy.anthropic.com` and their like) is a fail: the
  four settings a caged session carries are meant to keep Claude Code from calling them.
- No line says `Shim not listening`.

### 4. A sign-in through the cage

```bash
rc account lab-a
rc login
```

The first line pins this one box to a new, empty login named `lab-a`. It is stored under
`~/.cleat-residue`, so the login your other boxes share is not replaced. The second opens a
browser tab on the Mac. Sign in with a login kept for testing. If it says the box is not running,
start it with `rc`, type `/exit` and run `rc login` again.

Pass: the terminal prints `Auth saved to account lab-a`. Then `rc` and `/status` inside Claude
Code name that login. The policy at this point is Claude's own five hosts and example.com, so a
sign-in that completes has needed nothing else. The second half of the manual step, a live
switch to another account, needs a second login (`rc account lab-b`, sign in, send one message).
Do it when you have one to spare.

```bash
rc account default
```

That puts the box back on your own login for the items below.

### 5. The screens, under your own keys

```bash
rc egress
```

The front screen offers plain choices (No limits, Development tools, Claude only, Custom). Move
with the arrows. Press Right on Development tools, Enter on Custom, Space on a group, Right to
open it, Left to go back, then `q`. Resize the window to 80 columns by 24 rows and do it once
more. Then `rc config`, arrows and Esc.

Pass: nothing wraps, flickers or leaves stray characters behind. Every choice reads as plain
words. Leaving with `q` says nothing was saved and `rc egress --list` prints what it printed
before. The tests prove what each key does. Only you can say how it looks and feels.

### 6. Docker Desktop quit and reopened under a caged session

This ends every container on the Mac. Save your work first.

```bash
rc                        # terminal one: a caged session, leave it open
```

Quit Docker Desktop from its menu. Then in terminal two (define `rc` there first):

```bash
cd ~/.cleat-residue/proj
rc egress status          # while Docker is down
```

Open Docker Desktop again and wait until it is up. Then:

```bash
rc egress status          # before any other cleat command
rc                        # the resume
```

Pass:

- Terminal one: the session ends and no line says `Out of memory`.
- Docker down: status says `Docker is not running`. It never says the gateway refused anything.
- Docker back: status names the state it finds and its fix. Either `Gateway stopped` with its
  box stopped too, or `Gateway orphaned` when Docker brought the gateway back alone. Both name
  `cleat start`. It never reads `Gateway healthy` while the box is down.
- The resume: the summary has its `Egress:` row, no line says `Shim not listening` and
  `reply with just ok` gets its answer.

### 7. A sleep under a caged session

With the session of item 6 open, turn off anything that keeps the Mac awake and close the lid
for two minutes. Open it. Send `reply with just ok`. In terminal two:

```bash
rc egress status
```

Pass: Claude answers within a few seconds. Status shows `● Gateway healthy` and
`● Shim listening`.

### 8. Two facts for the validation record

Docker Desktop, Settings, General: write down the virtual machine manager and the file sharing
implementation, with the Docker Desktop version. They go into the validation record beside the
engine kind the harness header printed. Pass: written down.

### Afterwards

```bash
cd ~/.cleat-residue/proj && rc rm
rm -rf ~/.cleat-residue
```

`rc rm` removes the box, its gateway, its socket volume and its rendered policy. The image
`cleat-mtval` stays for the next run. `./test/e2e/egress-real.sh --only E01 --rmi` removes it.
The test conversation's transcript stays under `~/.claude/projects` like any other.

## What is still open

Twelve steps have no proof from automation and no place on the short list. None is forgotten:

| Steps | What | Why it is open |
|---|---|---|
| 3.4ev, 3.4lid, 3.4am, 3.4dd | A caged session left working overnight, with a lid sleep inside it | It takes a night. Item 7 is the two-minute version. Run steps 3.3 and 3.4 of the manual script before a release that touches the relay, the gateway's restart policy or sleep handling |
| 3.4b-ev, 3.4b-am | A login that goes stale overnight | It takes eight hours and a second login |
| 2.24-pre, 2.24-down | A box made by the last release, upgraded and then driven by the old CLI again | It needs the released CLI and the released image under the name the CLI uses, which no test may put on a developer's daemon. The refusals of the upgrade path are unit tests (2.24a to 2.24j in the map) and E71 runs the nearest scripted box. Run steps 2.24 of the manual script before the first release that ships egress control |
| 3.2 | Docker Desktop's VM killed under a running box | Destructive on a developer's machine. E80 kills the gateway alone from the engine's side |
| 2.25e | WebSearch with a deny in place | Model-side behaviour in a signed-in session |
| 2.30 | Whether a box can disarm its own unsafe-rm guard | Needs a Claude session and gates no code of the cage |
| 2.15e | What Docker reports as the source of a symlinked bind | A reading of Docker and not a claim of the product. The harness refuses a sandbox root that is a link |

Steps that are automated by unit tests alone, because no script may do them on a daemon that
holds somebody's real boxes: the idle sweep (2.28a to 2.28d, it walks every gateway on the
daemon), the hooks escape that voids the claim (2.20-hooks, it creates a box with a capability
that runs host commands), the recreate questions over a box of the last release (2.24d to
2.24g) and Docker being down (3.1-down). A throwaway CI runner could run the first two on a real
engine. Nobody has written those cases yet.

One step is automated with a known gap. A launch in the half minute after Docker restarts a
crashed gateway still warns that the relay is not listening, although it is (2.10c, case E80,
finding H2). The launch goes on and the wall stands.

## What the automated side cannot say

- How the screens look. The pty tests read what the editor draws, cell by cell. They do not see
  a font, a colour scheme or a flicker.
- What Claude Code does. No test signs in. Whether Claude Code works with only its core hosts,
  honours the four settings and reads the agent note is items 2 to 4.
- Time. No test waits an hour or a night.
- macOS until item 1 has run once: the BSD forms of the tools the harness uses, the engine
  reading as `desktop-macos`, the Keychain stand-in and a box user that is not root.
