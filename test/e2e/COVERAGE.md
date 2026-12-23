# Where the proof of the egress cage lives now

The manual release test (`test/manual/egress-release.sh`, with its steps in
`test/manual/egress-release.d/`) proves the egress cage by hand on a Mac. It has 139 steps and
takes hours of a person's time, which nobody can spend again after every small change. This file
maps each step to the automated test that proves it now, then lists the little that still needs
a person.

First written on 2026-11-10. Rewritten on 2026-11-13 against the tree that carries round two:
seven tracks of work that put a case on a real Linux engine beside most of what the first version
left to a person, left open or proved by unit tests alone. Four verdicts of 139 moved and no item
of the short list was retired. Brought up to the runs of CI and of a Mac on 2026-12-03.

**Read this before any number below.** The tests this file names have run on Linux on arm64 (the
unit suite in a Cleat box and in Linux containers, the real-engine cases against a Linux engine
in a bottle in round two), in CI and on a Mac. CI has run the two advisory e2e jobs in every CI
run of the release branch from the second on: the case scripts on a Linux runner and the harness on a
macOS Intel runner with Docker Desktop, where E84 and the lifecycle cases G01 to G06 failed
until 2026-12-08 for faults of the test tree that only that runner showed. On a Mac with Docker
Desktop on 2026-12-01 the quick check passed with
every layer it runs and the 80 cases read 76 ok, 0 failed and the 4 known gaps E35, E47, E48
and E80. A sign-in went through the cage, real sessions ran in it and the Docker VM was killed
under an open session. On 2026-12-03 the same 80 cases gave the same verdict on a later commit
of the branch, E62, E64, E71 and E79 ok among them, before the steps of
`docs/egress-validation.md` were taken by hand. A bottle is a disposable Linux host with a
Docker engine of its own, run as one container (`test/e2e/bottle.sh`). "Proven" below means the
test exists and passed where it could run.

## The numbers

| | Steps |
|---|---|
| Steps in the manual release test | 139 |
| Scaffolding of the manual run itself (its env file, its checkpoints, its sign-off) | 15 |
| Proven by automation | 95 |
| Proven by automation but for one part a person still does | 7 |
| Proven only by a case that runs on a Linux engine in a bottle, started by hand | 3 |
| Left to a person, on the short list below | 10 |
| Open: not automated and not on the short list | 9 |

Of the 95 automated steps, 76 rest on the harness that runs on any engine
(`test/e2e/egress-real.sh`): 74 name a case of it and 2 its guards and its image build (0.4,
0.5). 10 rest on unit tests and have had a case in a bottle beside them since round two. The
other 9 have no real-engine case: 4 rest on unit tests (one of them with a walk in a
pseudo-terminal beside), 3 on a CI job alone and 2 on the terminal tests. Those CI jobs have run
in each CI run of the release branch. (The first version of this file gave 12, 4 and 3 for those
three, counted by hand. These counts follow the words of each row, so a script can repeat them.)

The 17 steps a person still touches fold into the same 8 items as before. None was retired.
Item 2 trades two typed messages for one command once egress control has shipped. Item 3 has
fewer lines to read at a release where that command was run. Item 5 names more keys than before
and item 4 one more sign-in.

What moved in round two, step by step:

- 2.25b went from a person to automated but for one part. Its automated half is the sign-in cases
  (L01 to L04, L11), which use stand-ins and have run in a bottle, by hand. Nothing in the suite
  stands behind that half and no CI job had run it then, so it is proof of the same kind as the three
  steps of the next line.
- 2.24-pre, 2.24-down and 2.25e went from open to a case in a bottle, by hand (O01, O08, C05).
- Nothing else changed its verdict. Many rows gained a real-engine case beside the unit tests
  they had. Item 6 of the short list (Docker Desktop quit and reopened) stays with a person for
  every release until a macOS runner has run the engine cases green once. Item 7 (a sleep) stays
  whatever that run shows: the runner's step leaves G08 out and a halt of processes is not a
  sleep.

Six things keep these numbers honest:

- The real-engine cases ran on the engine the product validates: on the Docker Desktop of a Mac
  on 2026-12-01 and 2026-12-03 and on the macOS Intel runner of CI, where the engine reads as
  `desktop-macos` and the validated line is the shipped one. On 2026-11-10 they ran from inside a
  Cleat box against Docker Desktop on a Mac, where the engine reads as `desktop-linux`, a way of
  running them that is no longer supported (see the README). In round two they ran on a Linux
  engine in a bottle, where it reads as `engine-linux`. So did 75 of them in a bottle on a Mac,
  under the quick checks of 2026-11-22 and 2026-12-01. The shipped CLI refuses to cage on both,
  so every such run used `--assume-validated`.
- Every case script passed on the merged tree on one Linux engine in a bottle, started by hand,
  once or twice each: the 80 cases of the harness (76 ok, 4 known gaps), the 12 engine cases, the
  18 owned cases, the Claude cases (9 ok, 2 known gaps, 5 never run for want of a key), the
  sign-in cases (9 ok, 2 known gaps) and the quick set of the BSD leg (7 ok). The 80 cases, the
  engine cases and the owned cases ran on the final tree. The Claude cases, the sign-in cases,
  the BSD quick set and the quick check ran five commits earlier, on a tree whose CLI, box image
  files and Claude and sign-in scripts are the same bytes. One or two runs say nothing about how
  steady a case is. The bottle of those runs was a helper kept outside this tree: the same kind
  of container from another image, capped at 6 GB where `bottle.sh` gives 3 GB. The tree's own
  `bottle.sh run` has run end to end only nested, inside such a bottle. On the merged tree it
  started the harness alone, so every `bottle.sh run` line in this file is a first run as
  written. `bottle.sh run` is not on record as started from a Mac. Its other verbs have: up,
  push, seed, exec and down, under the quick checks of 2026-11-22 and 2026-12-01.
- The CI workflow holds two jobs for this work, `e2e-egress-macos` and `e2e-egress-linux`, with
  steps for the harness, the engine cases, the owned cases, the Claude cases and the sign-in
  cases. Both jobs are advisory and both have run in every CI run of the release branch from
  the second on. The Linux job has been green from the fourth run on. The macOS job was red until
  2026-12-08 for faults of the test tree that only that runner showed: E84 failed in its own
  setup and G01 to G06 ran a Docker Desktop driver that had inherited the HOME and the PATH of
  the cases. In the sixth run the harness read 76 ok of 80 on that runner, with E84 the one
  failure. On 2026-12-08 both were mended and E84 and the eight lifecycle cases passed there.
- Five of the Claude cases (C20 to C24) wait on a real Anthropic API key. They have never run
  and no row counts them as proof.
- The unit suite, 75 of the harness's 80 cases and `prove-bites.sh` were run by bash 3.2.57 with
  FreeBSD's tools in a container (`test/e2e/bsd-leg.sh`), which is a stand-in for a Mac's shell
  and tools and not a Mac. The engine, owned, Claude and sign-in scripts have not run there. Nine unit
  tests fail there for reasons a Mac does not have and the leg forgives them by name
  (`lib/bsd-userland/known-noise.txt`). One of them is a test row 2.14a rests on, `config draw:
  every row stays one column short of the window`, so that leg says nothing about it. Its
  quick set passed once on the merged tree, before case B13 gained the screen tests and its
  image gained tmux. After that B01 and B13 ran and passed. The other five quick cases have not
  run in the image as it is now. Its full set has never ended in PASS in one run, on any tree.
  Its one whole run, on the track's own branch, failed in B30 on case E40 before that case was
  repaired. Since then: on the merged tree the unit case B20 found two tests that took a Linux
  kernel to mean GNU tools, both repaired and run again by themselves. The two real-engine cases
  B30 and B31 last ran on the track's own branch, before the merge: B30 with the harness that
  carries the E40 fix read 72 ok, 0 failed and 3 known gaps of 75 cases, B31 caught 6 of 6
  broken copies.
- A `cleat start` of a stopped box that is kept must start the same container (E62, E64, E71,
  E79). Those cases used to pass a recreate there with a remark, taken for a run from inside a
  box. That hid a fault of the product: Docker Desktop reports most bind sources of a stopped
  box under `/host_mnt`, cleat read them as gone and made the box again at every start. The
  Mac sitting of 2026-12-01 and the macOS e2e job of CI both showed it. cleat reads both forms
  since CI round 6. A recreate there now fails the case with the mounts Docker reported before
  the start. E62 also fails when the box comes back as another container. On a Mac E62 printing
  `same container` in item 1 is the sign to look for. On 2026-12-03 E62, E64, E71 and E79 were
  ok on a Mac.

## How to read the map

- `E24` and its like are cases of `test/e2e/egress-real.sh`. `./test/e2e/egress-real.sh --list`
  prints all 80 with what each proves. They run on any engine and touch only what they made.
- `G01` and its like are cases of `test/e2e/egress-engine.sh`: the engine goes away under a
  caged session. The session they hold open is the real Claude Code with nobody signed in, at
  its first screen. No case sends it a message. They stop and kill a Docker daemon, so they run
  only inside a bottle or on a throwaway runner, never on a developer's daemon. `--list` prints
  all 12.
- `O01` and its like are cases of `test/e2e/egress-owned.sh`: the idle sweep, the hooks escape
  and a box made by the last release. They reach across the whole daemon, so they run only
  inside a bottle or on a throwaway runner. `--list` prints all 18.
- `C01` and its like are cases of `test/e2e/egress-claude.sh`, which runs the real Claude Code
  in the cage with nobody signed in, under the core pack alone. Three ways in: a made-up key
  that opens nothing, a scripted stand-in for the model inside the box and cleat's own session
  path in a pseudo-terminal. `--list` prints all 24. C20 to C24 need a real API key and have
  never run. The cases wait for words of Claude Code's screen and the image does not pin Claude
  Code. A case that ends `blind` proved nothing.
- `L01` and its like are cases of `test/e2e/egress-login.sh`: a sign-in with no account, with
  stand-ins for the browser, for Claude Code and for the two questions cleat asks Anthropic.
  L01 alone uses the real Claude Code, with a made-up code. `--list` prints all 12.
- `B01` and its like are cases of `test/e2e/bsd-leg.sh`, the tree run by bash 3.2.57 and
  FreeBSD's tools in a container. The map names none of them: they prove no step, they make the
  first Mac run shorter.
- **"On a Linux engine in a bottle, by hand"** in a row means exactly that. The case passed
  there once on the merged tree. Somebody has to start it, or the advisory Linux e2e job of CI
  does. It has not met Docker Desktop or macOS. Where a case uses a stand-in the row names it: a
  made-up key, a stand-in for the model, for Claude Code or for the browser, a halt of the
  engine's processes for a sleep.
- `` `egress_ui.bats` "name" `` is a unit test in `test/unit/`, run by `./test.sh` against a
  recording Docker stub.
- `CI integration` is a case of `test/integration/egress.bats`, which runs on a real engine in CI.
- `CI` with a job name is a job of `.github/workflows/test.yml`. Each has run in the CI runs of
  the release branch. Where a row rests on a CI job alone (0.1s, 0.1x, 2.31) its proof is that
  job.
- `pty` is `test/unit/egress_pty.bats`, which drives the editor through a pseudo-terminal and
  reads the screen with an emulator. `pty_screens.bats` beside it holds the screens as golden
  frames. `stale as written` marks a manual step that walks the editor as it was before the
  front screen and the grouped list. Its keystrokes no longer fit the screens, so nobody should
  run it as written. What it meant to prove is the pty tests' job now.
- `residue N` is item N of the short list below.
- `(extra)` after a step's title marks a step the manual run treats as more evidence, not as a
  gate.

The verdicts:

| Verdict | Meaning |
|---|---|
| automated | A test proves it with nobody watching. Where the row also names a case in a bottle, that case is more evidence and the verdict does not rest on it |
| automated, one part for a person | Automated except for the one part named |
| a case in a bottle, by hand | The only proof is a case that passed on a Linux engine, in a bottle by hand and in the advisory Linux e2e job of CI. Nothing in the suite proves the step |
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
| 0.3 | Host facts: engine kind, API version, uid, bash, VM manager, file sharing | Harness header (engine, kind, bash). `egress_engine.bats` "egress engine: Docker Desktop splits by host into macOS, Windows and Linux", `egress_engine.bats` "egress engine: the API floor is 1.41, compared as integers". CI `e2e-egress-macos` fails unless the kind reads `desktop-macos`. The two Docker Desktop settings are facts of one machine: residue 8. `test/e2e/host-facts.sh` reads them from Docker Desktop's settings file. It ran on a Mac once, in the quick check of 2026-11-22 with the daemon not asked. It read neither: on Docker Desktop 4.97.0 the settings file holds none of the keys it looks for. Three of those key names were guesses | automated, one part for a person |
| 0.4 | Nothing of an earlier attempt is left, the real config holds no policy | Harness guards: leftovers by exact name, a foreign caged box, the inventory taken before | automated |
| 0.5 | The box image is built from this tree, relay and entrypoint included | Harness `ensure_image`: built by hand from `docker/`, labelled with a hash of `docker/`, rebuilt when the hash moves. `egress_gateway.bats` "egress: a caged create refuses a box image older than the relay and creates nothing" | automated |
| 0.6 | The pinned gateway digest resolves on amd64 and arm64 | E06 (the pin is a digest, the registry lists a linux/amd64 and a linux/arm64 build under it and the image carries this tree's gateway code). Started on arm64 in every run so far: from inside a box on 2026-11-10 and in a bottle in round two. Started on amd64 by both CI e2e jobs in every CI run of the release branch from the second on | automated |
| 1.1 | The integration file's allowing branch passes 14 of 14 outside a box | CI `e2e-egress-macos`, step `Integration file, the allowing branch`, 14 of 14 on Docker Desktop. All but one of its properties are also cases of the harness: E02, E03, E10, E20, E31, E32, E62, E63, E65, E69, E76, E79, E90. A socket volume removed between create and start is the integration file's alone | automated |
| 1.1b-prep | With no policy nothing pulls the gateway image | E70 (no gateway object, no volume, nothing rendered). `egress_config.bats` "egress default: no egress section means the box is created with a normal network". The harness never removes the gateway image, which other boxes may use | automated |
| 1.1b-launch | Two launches with no policy read `Egress: off` | E70. `egress_ui.bats` "egress ui: with no policy the summary reads off and records nothing" | automated |
| 1.1b-shell | An uncaged shell carries none of the four caged settings | E70 (what the CLI hands an uncaged session). `egress_gateway.bats` "egress gateway: cleat shell and cleat login into a caged box carry the proxy environment" | automated |
| 1.1b-check | The default box: normal network, no gateway, the shipped agent note, `host.docker.internal` resolves | E70 | automated |
| 1.2a | The first allow turns the policy on and names every box made without it | E71. `egress_ui.bats` "egress save: the refusing boxes note marks each running box and counts them" | automated |
| 1.2-pull | A first gateway pull that fails refuses and creates nothing (extra) | E74. `egress_gateway.bats` "egress: a missing gateway image refuses the launch and names the image" | automated |
| 1.2b | The first caged launch: plain pull lines, the summary, a Claude that answers | Harness setup, E04, E62 (the launch summary). `regressions.bats` "regression vNEXT: the gateway image pull printed its colour codes as text". Claude Code's own traffic through the cage, with nobody signed in and a made-up key: C01 (headless) and C06 (cleat's own session in a terminal) read the API's own 401, an allow row for `api.anthropic.com` and no allowed host outside the core pack. Both ran on a Linux engine in a bottle, by hand. A whole answer on a real login: residue 2. C20 would read one with a real API key and has never run | automated, one part for a person |
| 1.3a | Status healthy, a listed host answers, an unlisted one gets the 403 and its body | E04, E10, E20, E19 | automated |
| 1.3b | What a session gets: four settings, the proxy, no way round it, sudo and npm working | E19, E31, E12, E16. `entrypoint.bats` "entrypoint: a caged box names itself in /etc/hosts so sudo stays quiet", `entrypoint.bats` "entrypoint: chowns ~/.npm so npm can write its cache". `cleat shell` itself needs a terminal, so the harness reads the session environment from the CLI | automated |
| 1.3c | `why`, `test`, `log` and `status` agree | E21, E22, E04 | automated |
| 1.3d | What Claude does at a denial | Residue 3. Model behaviour, recorded and not judged. C23 would keep the model's words with a real API key. It has never run | a person |
| 1.4a | The session-end report names the denied host and no paired host | E24 (the report over the real gateway's rows: this session alone, three hosts shown, the rest counted). Wording: `egress_ui.bats` "egress report: the session end report shows at most three denied hosts and counts the rest", `egress_ui.bats` "egress report: the session end report reads only the bytes appended during the session". The report at the end of a session of cleat's own, read off the terminal, with nobody signed in, on a Linux engine in a bottle, by hand: C08 (a denied curl in a Bash turn, by script against a stand-in for the model), C06, C07 and C11 (nobody asks for a host). Each compares the count line with the hosts the policy denied in the box's log during that session and fails on a row for a host that was neither asked for nor named by finding T2-1. Known gap T2-1 (C07): Claude Code calls two hosts by itself at every start, so the count reads 3 where the first version of this list said 1. The manual step takes any number. `DISABLE_TELEMETRY` is guarded by C02 alone. All four paired settings in a tool turn: C08. Whether a signed-in Claude Code calls a paired host: residue 3 | automated, one part for a person |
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
| 2.7b | A socket owned by another uid cuts the box off and each surface names the fix | E77. The cut-off half needs a box user that is not root. From inside a box the user was root in every run of 2026-11-10, so the half did not run there. It ran in round two on a Linux engine in a bottle, where the box user is uid 1001: the line for E77 carries no remark about root. On a Mac: E77 ran with the Mac's own uid (501) on 2026-12-01 and 2026-12-03 and in residue 1 at each release. The stale relay row: E78. `regressions.bats` "regression vNEXT: the relay row blamed the relay when the socket refused the box" | automated |
| 2.7c | `cleat egress restart` heals it | E77 | automated |
| 2.8 | No route, no resolver, no raw socket | E30, E31, E32. The record of the host's own public address (residual 30) is not taken | automated |
| 2.9a | A stop takes the gateway down with the box and status reads quiet | E62 | automated |
| 2.9b | A resume brings the gateway up first, the relay within seconds, no advisory, the notice once | E62 | automated |
| 2.10a | A killed gateway is an outage: no 200, no 403, status and `cleat status` say so | E63. CI integration `egress integration: a killed gateway is an outage and a restart heals it with no box restart` | automated |
| 2.10b | A restart heals it with no box restart | E63, E53 | automated |
| 2.10c | A gateway the engine restarts raises no relay alarm | E80 (`cleat status` stays quiet inside the window. Known gap H2: a launch inside it still prints the advisory). G12, on a Linux engine in a bottle, by hand, proves the other half: when the relay's beat comes inside the ten seconds the gate waits, a launch beside a gateway that restarted alone warns of nothing. `egress_ui.bats` "egress status: the cleat status egress row names a relay only behind a healthy gateway", `egress_ui.bats` "egress report: a silent relay is named at session end behind a healthy gateway only" | automated |
| 2.11a | `[setup]` installs through the cage with its pack, four settings in its environment | E76 | automated |
| 2.11b | Without the pack setup fails as policy with exit 100 and `why` names the pack | E76 | automated |
| 2.11-repo2 | The second apt repository is refused by its own pack (extra) | E76 covers the path with another package. The `docker-ce-cli` row of `why` is not asserted | automated |
| 2.12 | `cleat rm` leaves nothing | E69 | automated |
| 2.13a | The editor at 80x24, scripted | pty. Stale: the step walks the editor as it was before the front screen and the grouped list. The screens of today at 24x80: `pty_screens.bats` "screens: the egress editor draws its golden frames in every window" | automated |
| 2.13b | The editor at 80x24 under real keys | pty for what the keys do. Stale as written. `pty_screens.bats` holds the screens of the editor as golden frames at 24x80, 23x60 and 40x120 with their colours and judges every screen the editor stopped on for a key by rules: nothing takes the whole screen, nothing wraps, nothing scrolls but the rows a taller frame lacks. At the end the terminal is given back. Both files run in a pseudo-terminal read by an emulator, with a docker stand-in. Not held by any test in a terminal: a held arrow key, an Option chord, how fast a key is answered. A unit test holds that a chord closes no prompt (`egress_ui.bats` "egress picker: a prompt edits its line a key at a time"). Residue 5 has the held arrow and one Option+Left on the front screen. Nobody presses a chord on the Custom list or in a prompt. The look in a real terminal: residue 5 | automated, one part for a person |
| 2.14a | Every other picker ignores chords, `cleat config` holds its frame at 80 and 50 columns | Not the egress editor, so not `egress_pty.bats`. `config.bats` "key reader: arrows in either form, Esc alone or twice, chords and longer sequences", `config.bats` "config draw: every row stays one column short of the window" (at 40, 58, 59, 60 and 80 columns), `config.bats` "config draw: a cut row ends in an ellipsis and a wide window cuts nothing", `config.bats` "config frame: the key hints are whole from 59 columns and a narrower window names the keys that move, save and leave", `regressions.bats` "regression v1.2.0: stray arrows and unknown escape sequences never cancel the pickers". In a pseudo-terminal: `pty_screens.bats` "screens: cleat config draws its golden frames in every window" walks `cleat config` at 100, 80, 70 and 40 columns. No walk has 50 columns. The step's own expressions for the frame (the key hints, the even-more-dangerous row, the rows cut with an ellipsis, the closing line) are held against those golden frames by `pty_screens.bats` "screens: the manual release test reads the screens of cleat config as their golden frames draw them", through the tag `golden: <file> <snapshot>` at the end of their lines in the script. The row of an `[egress]` section that does not resolve has no golden frame and no tag. `cleat kit` is on the screen kit since 2026-11-19 and the step reads it the same way: `kits.bats` "kit: TUI picker survives PgUp without cancelling" holds a stray key on the list and on the models, `pty_screens.bats` "screens: cleat kit draws its golden frames in every window" walks both and five expressions of the step carry a tag (the key hints of the list, the dot on `none`, the title of the models, their key hints, the list again after Esc). `cleat session` is on the screen kit since 2026-11-19 too: `sessions.bats` "sessions: an unknown key is a no-op and does not close the picker" holds a stray key on the list, `pty_screens.bats` "screens: cleat session draws its golden frames in every window" walks the list, its menu and Esc back. Five more expressions of the step carry a tag (the frame that stays when the list is closed, the first row of the menu, its key hints, the cursor on Delete, the list again after Esc). The step no longer waits for `Cancelled.` after Esc on the list, which a close of it does not print: it waits for the cursor to show again | automated |
| 2.14b | The same under real keys | Unit tests as 2.14a. `pty_screens.bats` walks `cleat config` in a pseudo-terminal at 100, 80, 70 and 40 columns under arrows, Space, Enter and Esc. No walk sends an Option chord or Page Up. No walk has `cleat config` at 50 columns. `cleat kit` is walked at 24x80, 10x80 and 24x40 under arrows, Enter and Esc, through its models and back, through a save and with Ctrl-C. `cleat session` has ten scenes in four windows and `cleat account` twelve in five: each has its list, its menu and its trash, every action, the shortest and the narrowest window, Ctrl-C and the plain list. Residue 5 has `cleat config` with one Option+Left and at 50 columns and one arrow in the kit picker. It has no step for Page Up, for the kit's models screen or for the sessions picker: an Option chord and Page Up there rest on the unit tests of the shared key reader alone | automated, one part for a person |
| 2.14-brew | The same reader under Homebrew bash (extra) | Unit tests as 2.14a, run under bash 5 by CI `test-linux` | automated |
| 2.15-pre | A running caged box with a session | Scaffolding. Harness setup | scaffolding |
| 2.15a | `packs`, `--list`, `help` and the status rows (extra) | `smoke.bats` "smoke: cleat egress packs lists every pack", `smoke.bats` "smoke: cleat egress status and --list after a save do not trip set -u". E04 | automated |
| 2.15b | A reload never replaces the gateway and the agent note follows | E50, E52 | automated |
| 2.15c | A hand edit reaches the box only at reload (extra) | E52 | automated |
| 2.15d | The policy bind: same bytes, 755 and 644, read-only for its owner, `docker cp` refused | E08, on the engine of the run. On macOS itself: the harness on a Mac on 2026-12-01 and 2026-12-03, CI `e2e-egress-macos` and residue 1 | automated |
| 2.15e | What `.Source` reads for a symlinked path (extra, records) | Nothing that judges. O15, on a Linux engine in a bottle, by hand, records what that engine reports: the path as given, the link not resolved. It has no bite. The reading the manual step is about is Docker Desktop's on a Mac (`/tmp` under `/private/tmp`). That one stays with a Mac run. It gates nothing. The harness refuses a sandbox root that is a link | open |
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
| 2.17c | The gateway removed under a stopped box (extra) | E64, its second half. From inside a box that half ran in one full run of 2026-11-10 and gave way to a recreate in the others. A recreate there fails the case now (see the note on recreates above). `egress_gateway.bats` "egress restart: a stopped box gets its gateway ready and stopped, and names cleat start" | automated |
| 2.17d | A launch beside an orphaned gateway waits for the new relay | E79. CI integration `egress integration: gateway alive and box gone reports orphaned rather than healthy` | automated |
| 2.17e | The host loses its network: rows say the name did not resolve | E81 (a listed name that resolves nowhere gives the same row and words). Nothing is switched off | automated |
| 2.18a | Fork exhaustion with no traffic: the heartbeat loop starts itself again | E84, first hold (60 s at the pid limit, idle). `regressions.bats` "regression vNEXT: a pid exhaustion ended the relay supervisor or its heartbeat loop for good" | automated |
| 2.18b | Fork exhaustion under traffic: the supervisor starts itself again | E84, second hold (45 s, one connection a second). The relay is back by itself every time. The restart in place fired in some runs and not in others, so the case records it and `regressions.bats` "regression vNEXT: a pid exhaustion ended the relay supervisor or its heartbeat loop for good" forces it. Also `entrypoint.bats` "egress shim: the fourth quick end in a row is the last one, never a spin" | automated |
| 2.19 | A storm of refusals leaves the relay and the gateway up (extra) | E85 (400 requests at once through the relay, each counted by the gateway, no relay ended). E48 floods the socket itself with thousands more | automated |
| 2.20a | The docker capability refuses a policy write and a launch | E73 | automated |
| 2.20b | On a terminal the refusal comes before any recreate question | E73 off a terminal. The order on a terminal: `egress_require.bats` "egress require: a refused capability on a terminal refuses before the recreate prompt and removes nothing" | automated |
| 2.20c | The same with the box stopped. `cleat run` keeps the box | E73. `egress_require.bats` "egress require: off a terminal a host-paths recreate meets a refused capability before its teardown" | automated |
| 2.20d | ssh and hooks are refused, a plain shell still opens | E73 | automated |
| 2.20-hooks | The hooks escape voids the claim and says so (extra) | In the suite: `egress_ui.bats` "egress status: the hooks escape prints a claim void row in status", `egress_ui.bats` "egress report: the hooks escape prints the claim void line with nothing else to report", `egress_require.bats` "egress require: a changed create-time fact refuses". On a Linux engine in a bottle, by hand: O14 walks the manual step over an existing caged box made without the capability. It reads the drift line, the one question `Recreate <box> now? [Y/n]`, a yes, the row `Egress:     strict, claim void`, the hooks warning, the three claim-void lines of the session-end report, the claim-void line within the first three lines of status, the refusal of a launch without both and `cleat rm`. It also shows a host hook running on an event the caged box wrote | automated |
| 2.21a | Open for one session: logged, still refusing what no mode allows, over at the stop | E59 | automated |
| 2.21b | Off for one box recreates it with a network and removes its gateway | E61 | automated |
| 2.21c | `--inherit` on a running uncaged box says it keeps its network | E61. `egress_ui.bats` "egress save: a box save to a running box made without egress control says it keeps its network" | automated |
| 2.21d | Open for every box and back (extra) | E86. `egress_gateway.bats` "egress open: --always writes mode open in the global section and keeps the entries". The way back through the editor: pty (stale as written). E86 goes back through the saved file and a reload | automated |
| 2.21e | The box editor shows what the box gets, its open goes through the session marker | pty (stale as written). The files and the gateway: E54, E55, E59. `egress_ui.bats` "egress box: the box editor shows the global packs ticked for every box" | automated |
| 2.22 | A pack's new host is held until reviewed (extra) | E83. `egress_catalogue.bats` "egress pin: a pack host added after the pin is held out of the resolution", `egress_catalogue.bats` "egress pin: status names the held hosts", `egress_catalogue.bats` "egress review: a pipe without --yes refuses", `egress_catalogue.bats` "egress review: accepting re-pins rev, date, digest and hosts in one write" | automated |
| 2.23 | The session-end report in full (extra) | E24 (a refused handshake apart from the denials and never offered allow, the refused port on its own line, the three lines on a denied host no pack carries under the policy block). The refusals themselves: E33, E38, E40. `egress_ui.bats` "egress report: a refused handshake is reported separately and is never offered as a fix", `egress_ui.bats` "egress report: port refusals are counted on their own line", `egress_ui.bats` "egress report: a denied host no pack carries is told where it may come from and how to allow it" | automated |
| 2.24-pre | A box made by the last release from its image | On a Linux engine in a bottle, by hand: O01. The released CLI (v1.5.4, by its pinned bytes, unedited) makes the box from the image it fetches itself. Nothing in the suite | a case in a bottle, by hand |
| 2.24-spec4 | An image older than the relay refuses a caged create (extra) | `egress_gateway.bats` "egress: a caged create refuses a box image older than the relay and creates nothing" | automated |
| 2.24-back | The candidate image back | Scaffolding | scaffolding |
| 2.24a | With egress never turned on an old box launches, asked once about its image | `egress_config.bats` "egress default: a box with no policy is created with the config hash v1.5.4 gave it". E70. O01 on a box the released CLI made (in a bottle, by hand): off a terminal the one line `<box> runs on an older Cleat image. Recreate it at a terminal: cleat rm && cleat` and no question, no recreate, the same container on the released image, the egress-off row. O19: on a terminal that answers yes the box is asked once and replaced by a box of this tree's image, its `[setup]` runs again, the Claude home of the host stays. O20: a caged box made from an image one spec older comes back caged with one healthy gateway. `image_rebuild_check.bats` "box image: ..." holds the question, its no, its lines and the status row. One pass line cannot fail in that case: that no Claude update question is asked. The sandbox switches that check off | automated |
| 2.24b | A policy saved while that box runs says it keeps its network | E71. O02 on a box the released CLI made (in a bottle, by hand) | automated |
| 2.24c | Off a terminal that box refuses and is kept | E71. O02 on a box the released CLI made (in a bottle, by hand) | automated |
| 2.24d | One question over an old image, declined | `egress_require.bats` "egress require: a declined cage-on recreate over an image older than the relay asks nothing more". O03 on the released box and the released image (in a bottle, by hand) | automated |
| 2.24e | Moved host paths after a declined refresh refuse and keep the box | `egress_require.bats` "egress require: a teardown that refreshes no image refuses an image older than the relay first". O04 (in a bottle, by hand) | automated |
| 2.24f | The question accepted before the tag still keeps the box | `egress_require.bats` "egress require: a refresh that leaves the image older than the relay keeps the box". O05 (in a bottle, by hand) | automated |
| 2.24g | The plain question, declined | `egress_require.bats` "egress require: a cage-on recreate over an image with the relay asks the plain question", `egress_require.bats` "egress require: a declined recreate prompt is not asked again by the gate". O06 (in a bottle, by hand) | automated |
| 2.24h | A gateway image that cannot be pulled refuses before the box goes | E74. `egress_require.bats` "egress require: a recreate that cannot pull the gateway image refuses before its teardown" | automated |
| 2.24i | Accepted: the box comes back caged | E82 (a recreate lands caged with one gateway). `egress_require.bats` "egress require: a box that predates its policy offers a recreate on a terminal and recreates it caged on yes". O07 on a box the released CLI made (in a bottle, by hand): `Recreating container...`, `Removed <box>`, the whole row `Egress:     strict  ·  6 hosts, 1 pack`, the pin line, one question in all, the box on network none on this tree's image with one healthy gateway, a listed host answers and an unlisted one gets the 403. The same one line as 2.24a cannot fail there | automated |
| 2.24j | A box whose policy was removed refuses and is kept | E72. O08, its first half (in a bottle, by hand) | automated |
| 2.24-down | The last release driving a caged box (extra) | On a Linux engine in a bottle, by hand: O08. The released CLI lists the gateway as if it were a box, its launch recreates the box uncaged, the gateway and the volume stay until this tree's `cleat rm`. It backs one release-note line. Nothing in the suite | a case in a bottle, by hand |
| 2.24-clean | Cleanup of the upgrade scenario | Scaffolding | scaffolding |
| 2.25a | The policy is exactly the core pack | E05 (the core hosts are in every rendered policy and nothing unlisted is) | automated |
| 2.25b | A login through the cage | With stand-ins for the browser and for Claude Code, on a Linux engine in a bottle, by hand: L02 (the pin, `cleat login`, the callback forward, the harvest, `Auth saved to account lab-a`, the credential in that account alone), L03 and L04 (the forward on socat and on both loopbacks), L11 (the bridge off), L12 (modules the box writes into its project never run on the host when the forward starts). With the real Claude Code and a made-up code: L01 (its own sign-in up to the token endpoint's refusal, reached through the gateway, with no host allowed for it outside the core five). The socat halves run only where the host has socat and print `skip` elsewhere. The real sign-in: residue 4 | automated, one part for a person |
| 2.25c | A tool turn and a WebFetch with only the core hosts | Residue 2 for the tool turn and the WebFetch, residue 4 for `/status`, residue 3 for the report. `/mcp`, Remote Control and the tool list are on no item: item 2 says when to run this step by hand. By script against a stand-in for the model, with nobody signed in, on a Linux engine in a bottle, by hand: C11 reads the launch line `Egress:     strict  ·  5 hosts, 1 pack`, a Bash turn that counts `ls -la`, the WebFetch of `https://code.claude.com/docs/en/network-config` (an allow row for `code.claude.com`, the page's text names hosts), no allowed host outside the core pack and a report at `/exit` that names none of the step's three hosts. C04 fetches the same page headless. No case checks what a login changes: four of the step's six items (`/status`, `/mcp`, Remote Control, the tool list) and the report of a signed-in session | a person |
| 2.25d | The same after a live account switch | Residue 4, its second half. Needs a second login. L05 runs its setup alone, with stand-ins and no session open: the two pins, each login in its own store, a login the box refreshed kept at every switch. None of the step's own lines (the disclosure, `Hand over? [Y/n]`, the reopened session, `/status`, the tool turn and the WebFetch after the switch) has a real-engine case. The logic of the handoff is unit tests in `handoff.bats` | a person |
| 2.14-acct | The accounts picker under real keys | Unit tests as 2.14a. `cleat account` is on the screen kit since 2026-11-19, the last screen to move. It reads its keys through the kit's one reader as every screen does: `accounts.bats` "account: an unknown key is a no-op and does not close the picker" holds a stray key on the list. In a pseudo-terminal `pty_screens.bats` "screens: cleat account draws its golden frames in every window" walks the list, its menu and Esc back. Eight expressions of the step carry a tag (the row of the shared login, the cursor on an account, the name the menu stands under, the first row of the menu, its key hints, the cursor on Rename, the list again after Esc, the frame that stays when the list is closed). The step no longer waits for `Cancelled.` after the second Esc, which a close of the list does not print: it waits for the cursor to show again. No walk sends an Option chord or Page Up and no item of the short list presses a real key in the accounts picker itself. The kit picker under your keys: residue 5 | automated, one part for a person |
| 2.25e | WebSearch with a deny in place (extra) | With a stand-in for the model and nobody signed in, on a Linux engine in a bottle, by hand: C05. With the deny the real Claude Code does not tell the model about WebSearch, a call by name is refused and no search request leaves Claude Code. Without the deny all three read the other way, so the case sees. What the API does with a request that carries no search tool is its contract and no test here shows it. C24 would read the API's own count with a real API key and has never run | a case in a bottle, by hand |
| 2.26 | Another engine refuses (extra) | E90. `egress_ui.bats` "egress require: the editor still opens on a refused engine". CI `colima-macos` runs `egress.bats` on its refusal branch | automated |
| 2.27a | Global off through the editor | pty (stale as written). `egress_gateway.bats` "egress off: the global confirmation lists every box still under a policy and names the refusal" | automated |
| 2.27b | A caged box after the global off refuses and stays caged | E72, E56 | automated |
| 2.27c | On again from `cleat config`: one Saved line | `egress_ui.bats` "egress ui: turning egress on from the config editor writes mode strict and no other key", `egress_ui.bats` "egress ui: the config editor never offers egress in project scope", `regressions.bats` "regression vNEXT: one Enter on the Egress row of cleat config printed two Saved lines", `regressions.bats` "regression vNEXT: the saved line of cleat config named the whole path under bash 4 and later, where bash 3.2 showed ~". The step's own expressions for the Egress row (off, under the cursor, ticked) are held against the golden frames by `pty_screens.bats` "screens: the manual release test reads the screens of cleat config as their golden frames draw them": until 2026-11-15 three of them read the row as it was drawn before the screen kit and matched nothing. The editor that opens next: pty (stale as written) | automated |
| 2.27d | Ready for sitting 3 | Scaffolding | scaffolding |
| 2.28a | Sweep: an orphaned gateway is stopped (extra) | In the suite: `egress_gateway.bats` "egress: the idle sweep stops a gateway whose box is stopped", `egress_gateway.bats` "egress: the idle sweep never stops the gateway of the box being launched". With the sweep really on, on a Linux engine in a bottle, by hand: O09 (the gateway of a stopped box is stopped and the one of the box being launched keeps its start time) and O17 (a box idle past the grace is not stopped by its own launch and is stopped by a launch of another box). Host side on GNU tools only. The harness of 80 cases never turns the sweep on: it walks every gateway on the daemon | automated |
| 2.28b | Sweep: a gateway with no box is removed (extra) | In the suite: `egress_gateway.bats` "egress: the idle sweep removes an orphaned gateway with its volume". On a Linux engine in a bottle, by hand: O10 (gone with its volume and its rendered policy. Nothing goes while the sweep is switched off). Host side on GNU tools only | automated |
| 2.28c | Sweep: an idle detached caged box is stopped with its gateway (extra) | In the suite: `idle_sweep.bats` "sweep: stops an idle, detached box past the grace window", `egress_gateway.bats` "egress: the idle sweep never stops a gateway whose box is running". On a Linux engine in a bottle, by hand: O11 (left alone inside the grace, stopped with its gateway after it, its session marker removed. The minute's wait is replaced by moving a file's time back) and O16 (a box with a Claude Code process running in it, nobody signed in, is left alone however old its stamp). Host side on GNU tools only | automated |
| 2.28d | Sweep: a gateway inside a create window is left alone (extra) | In the suite: `egress_gateway.bats` "egress: the idle sweep skips a gateway inside the create window". On a Linux engine in a bottle, by hand: O18 holds the create where the manual step sweeps, right after its marker is written and before its gateway exists. O12 holds it later, at the `docker run` of the box. O13: a create that died is cleaned up once the window is over. Host side on GNU tools only | automated |
| 2.28-clean | Cleanup of the sweep scenario | Scaffolding | scaffolding |
| 2.29 | `cleat run` on a stopped box and `upgrade-claude` leave no second gateway (extra) | E82. `egress_gateway.bats` "egress: teardown removes the gateway before the box at every removal family", `regressions.bats` "regression vNEXT: the Claude Code upgrade recreate removed a caged box before the capability refusal" | automated |
| 2.30 | Whether the rm switch rides the session with no hook (since A2. Until then: whether a box can disarm its own unsafe-rm guard) (extra) | C09 takes the reading with a stand-in for the model on a Linux engine in a bottle. The Mac's reading is owed: the step asks a delete of the shape C09 measured (`cd /workspace/scratch && rm -rf *`), which Claude Code asks about without the switch (the old step's own delete was one it never asks about, finding T2-3). It gates no code of the cage | open |
| 2.30 since A2 | The guard is the capability `even-more-dangerous` now, on Claude Code's own switch with no hook. There is no hook for a box to drop | C09 was rewritten for it: with a stand-in for the model, in a bottle, the five shapes the old hook missed run unasked under `claude -p` with the switch the CLI under test sets and in a session of cleat's own, a `claude -p` without the switch refuses the first. No box holds a `PermissionRequest` line. The manual step 2.30 of `32-full-c.sh` was rewritten for the switch in the repair of A2: no `PermissionRequest` line at the launch or the resume, the switch in the environment of the session's `claude`, the delete of the shape C09 measured asked by hand to run unasked | open |
| 2.31 | The amd64 gateway starts and enforces (extra) | Both CI e2e jobs run the amd64 gateway natively, in every CI run of the release branch from the second on | automated |
| 3.0 | Sitting 3 starts on the right commit and image | Scaffolding | scaffolding |
| 3.1a | A caged session and its readings before the quit | Residue 6. On a Linux engine in a bottle, by hand: G01 opens the session it then takes the engine from. It does not read the step's launch lines one by one. On Docker Desktop itself: the last step of CI `e2e-egress-macos` runs G01 to G07 and G10 with the driver `lib/engine-desktop-mac.sh`. That step has run in every CI run of the release branch from the second on and fails there: the driver cannot drive Docker Desktop on a VM inside a VM, so G01 to G06 fail for reasons of the runner. That holds for 3.1b to 3.1e and 3.2 as well | a person |
| 3.1b | Docker Desktop quit: the session ends with no out-of-memory line | Residue 6. The rule itself: `regressions.bats` "regression vNEXT: a session ended by a box stop was reported as out of memory". On a Linux engine in a bottle, by hand: G11 ends a session with code 137 twice (a docker stop and a docker kill of the box from outside, the engine up) and reads no out-of-memory line. G01 does it for a quit of the engine, which ends the session with 255 there and so never asks the rule. The rule's second read of the box is proven by the unit regression alone: with that line cut out G11 still passes in a bottle. Which code a Docker Desktop quit gives a session is not known from any of this | a person |
| 3.1-down | While Docker is down cleat says so and never says refused (extra) | `egress_ui.bats` "egress status: status exits 0 on a refused engine, with the gateway down and with Docker down", `egress_ui.bats` "egress log: a down daemon is a daemon error, and a missing gateway says so". On a Linux engine in a bottle, by hand: G02, the engine really down, eleven commands | automated |
| 3.1c | After the reopen every state is named before any cleat command | Residue 6. The states themselves: E62 (both stopped), E79 (orphaned). On a Linux engine in a bottle, by hand: G03 (both stopped after a quit) and G06 (the gateway back alone after the machine died: orphaned on every read while its health goes from starting to healthy, never healthy while the box is down). Which of the two shapes a Docker Desktop quit leaves is not known from this | a person |
| 3.1d | The resume brings the gateway up first with no advisory | Residue 6. The logic: E62, E79. On a Linux engine in a bottle, by hand: G04 (after a quit: `Session resumed`, the `Egress:` row, the gateway first, no advisory, a deny saved while Docker was down in force) and G07 (the same beside the gateway the daemon started again). `reply with just ok` is in neither | a person |
| 3.1e | A second quit, cleat starts Docker Desktop itself | Residue 6, once is enough. G05 proves the other half in a bottle, by hand: an engine that is not cleat's to start gets the command that starts it. The branch for an engine cleat can start runs on the hosted macOS runner of CI since 2026-12-08: cleat says it starts Docker Desktop, says `Docker ready` and resumes. On a person's Mac it is still a step by hand | a person |
| 3.2 | The VM killed under a running box (extra, destructive) | Docker Desktop's VM by hand once, on a Mac on 2026-12-01 (see What is still open). On a Linux engine in a bottle, by hand: G06 and G07 kill the daemon, every shim and every container process, empty what a reboot empties, then read status and resume. That stands in for a VM that dies. The nearest on a developer's daemon: E80 kills the gateway alone from the engine's side. Left off the short list | open |
| 3.3a | Before the sleep | Residue 7 | a person |
| 3.3b | After an hour of sleep requests work and the relay listens | Residue 7, cut to a few minutes. On a Linux engine in a bottle, by hand: G08 halts every process of the engine for two minutes as a stand-in for a sleep, then reads status from a beat that came after the halt, the open session and a request a second. A halt is not a sleep: the clocks run on, open connections stay answered and no network goes away. The full hour: see What is still open | a person |
| 3.4ev | The overnight run: the evening | Nothing. A night. See What is still open | open |
| 3.4b-ev | The stale credential: evening (extra) | cleat's side with a stand-in for Claude Code and a made-up login, on a Linux engine in a bottle, by hand: L08 (an access token that lives seconds, the gateway stopped, the box stays up, no request of the host carries the dead token). The reading the step takes needs a real login and a night | open |
| 3.4lid | Around the lid sleep | Residue 7 covers one lid sleep. The half hour inside a night: see What is still open | open |
| 3.4am | The morning: no minute without egress that status did not name | Nothing. A night. See What is still open | open |
| 3.4b-am | The stale credential: morning (extra) | cleat's side with the same stand-ins, in a bottle, by hand: L08 (`cleat rm` exits 0, keeps the stored login, sends the dead token nowhere on any path, holds a newer login the box had). Whether the account still works in the morning is not read: `cleat account list` says `ok` for any login with a refresh token | open |
| 3.4dd | Docker Desktop quit and reopen after the night | Residue 6 covers the quit and reopen. After a night: see What is still open | open |
| 3.5 | Final cleanup leaves nothing | Harness teardown by exact name, then the inventory against the start of the run. E69 | automated |
| 5.1 | What is owed before the tag (CI on the commit) | The release process. A person reads CI | scaffolding |
| 5.2 | The record draft for docs/egress-validation.md | The release process | scaffolding |
| 5.3 | The concept/46 paragraph draft | The release process | scaffolding |
| 5.4 | The fixes confirmed and the release decision | The release process. The decision is the maintainer's | scaffolding |
| 5.5 | The report | The release process | scaffolding |

## What a person still does

Eight items, as before. Round two retired none of them. Item 2 trades two typed messages for
one command once egress control has shipped. Item 3 has fewer lines to read at a release where
that command was run. Item 5 names more keys than the first version did,
because the first review showed which keys no test holds. It put a script beside items 1, 4, 6,
7 and 8 that does not replace them yet. The old list took about fifteen minutes at the keyboard.
Nobody has timed the new one. Item 1 runs unattended for about twenty minutes first, so start it
and come back. Items 6 and 7 stop Docker Desktop and sleep the Mac, so save your work in every
box before them and do them last.

### After a small change

`./test/e2e/check.sh` runs the lint of the test scripts, the egress unit files, the terminal
tests and 75 of the harness's 80 cases. On a Mac it also reads the engine facts of item 8. The
cases run inside a bottle. It prints one table, the
list of what is still for a person and one last line that starts `PASS:` or `FAIL:`. The
terminal tests want python3 and tmux (`brew install tmux`). While a layer runs it says where the
layer is: the tests or cases done of how many, how many failed and the file or the case it is
in (see One command in the README). It first ran on a Mac on 2026-11-22: 44 minutes, the lint
and the harness in its bottle ok, three tests of the unit layer and one of the terminal layer
failed. The four were mended before it ran there again on 2026-12-01: PASS in 53 minutes with
every layer ok. Measured on Linux on the
merged tree, nested inside a bottle: 23 minutes 44 seconds. Two earlier runs there took 28
minutes 16 seconds under load and 27 minutes 23 seconds with a bottle that had to build the box
image itself.

What it takes from your machine. The tree must be a git checkout: only the files git tracks
are copied into the bottle and a file you have not added yet stays behind, which the check
says. The bottle is one privileged container on your daemon, in the same VM as your boxes,
capped at 3 GB of memory and 4 CPUs, with no host mount and no published port. An engine
cannot run otherwise, so treat what runs inside it as able to reach that VM. In a Linux run
its memory peaked at 2.3 GB of the 3 GB cap, counting the file cache, while the box image was
copied in. The cases themselves used about 350 MB. One image stays on your daemon afterwards,
`cleat-e2e-engine` (about 900 MB). That size and the memory peak were measured before tmux went
into the image. The image as it is now was built once, on the Mac in the quick check of
2026-11-22, so a check finds it there for as long as nobody removed it. The container and its
volume are removed when the check ends, also after a
failure and after one Ctrl-C, wherever it comes: the check starts no layer and no command of
one once it was told to stop. One thing it still does first: what a harness that was stopped
in the bottle had done is copied out, one `bottle.sh pull`. That was seen on Linux with a
stand-in for the bottle tool. One thing is known. A
removal that fails is said in a line above
the table and the last line still reads `PASS`. `./test/e2e/bottle.sh ls` shows a bottle that
stayed and `./test/e2e/bottle.sh down check` removes it. Your boxes and your saved policy are
asked nothing. One image of yours is read when your daemon holds it: `cleat-mtval`, the
harness's box image, which is copied into the bottle to save a build. It saves the build only
while it was built from this tree's `docker/`. The clip shim under `docker/` changed on
2026-11-23, so from this tree on the harness builds a new image inside the bottle at every
check (Debian's mirrors, the npm registry and GHCR, with the status line at `getting ready:
Building cleat-mtval ...`) until a run of the harness on your own daemon has built yours anew.
On Linux that build cost about four and a half minutes. On a Mac it was never done.

What a green quick check says: the cage's logic holds on a Linux engine. It says nothing
about Docker Desktop on your Mac. The eight items below are untouched by it. Its own list
names all eight every time.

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
grep -c skipDangerousModePermissionPrompt ~/.claude/settings.json   # note the number for item 3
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

Before you go to the Mac you can run prove-bites and 75 of the harness's 80 cases under bash
3.2.57 and FreeBSD's tools against a Linux engine, in a bottle:
`./test/e2e/bottle.sh run e2e test/e2e/bsd-leg.sh --full --assume-validated`. A GNU-only form
in the harness or in the CLI then ends there and not on the Mac after twenty minutes. That leg
is a stand-in for a Mac's shell and tools. Its full set has never ended in PASS in one run (see
the six things above) and it replaces nothing below.

```bash
./test/e2e/prove-bites.sh
./test/e2e/egress-real.sh
```

Look at:

- The header line `validated line   as shipped (desktop-macos is on it)`. Any other wording means
  the engine was not read as Docker Desktop on macOS.
- The line for E77. It must carry no remark about the box user being root. That half ran on a
  Mac with the Mac's own uid on 2026-12-01 and 2026-12-03.
- The line for E62, which should say `same container`. A line for E62, E64, E71 or E79 that
  says `the stopped box was made again at its start` is the fault of CI round 6 come back.
- The last line of the first command: `PASS: every broken copy was caught (6 of 6)`.
- The last lines of the second: `nothing of this run is left`, then `PASS: ... 0 failed`.

Pass: both say PASS. A case that prints `HOLDS now: drop its mark` is good news and not a
failure. Anything else: keep the `logs` directory the last line names.

`./test/e2e/check.sh --full --native` is written to run these two commands in this order on this
Mac's Docker Desktop, with the whole suite and the terminal tests before them and the scripts
that need an engine of their own in a bottle after them. No run of it on a Mac is on record and
no whole run of its full mode anywhere. The list it prints names that command
for this item all the same. Until 2026-11-23 it could not have passed as typed on a Mac where
the harness had never run: the check kept its own logs in `~/.cleat-e2e/check`, inside the
directory the harness refuses when it finds it not empty and without its mark. The logs go to
`~/.cleat-e2e-check` now. Where logs of an earlier check still stand at the old place, the
command stops before any layer and names the `mv` that moves them out. Until it has run once, type the two commands above. When
prove-bites and the harness both passed in that very run, its list drops this item and prints
the first three lines above out of `real.out` for you to read. It does not judge them.

The harness of this item ran on a Mac with Docker Desktop on 2026-12-01 and on 2026-12-03: 76
ok, 0 failed and the 4 known gaps E35, E47, E48 and E80 both times.

### 2. A real Claude Code session inside the cage

```bash
rc
```

The first launch creates the caged box. If Claude Code opens on a sign-in screen, sign in: that
is item 4 done early. It does not open on the Bypass Permissions warning: cleat keeps Claude
Code's acceptance of that mode in the box's settings (finding T2-2, ruled 2026-11-27 and built
2026-11-28).
If the warning comes, that is a fail: press Down and then Enter to go on and note it. Look for a
row that starts `Egress:     strict` in the launch summary.
Then send:

```
reply with just ok
```

Pass: Claude answers. On a Mac on 2026-12-01 a signed-in session opened with no Bypass
Permissions screen and answered a turn.

This is the one check no test here can make. A caged session sets `NODE_USE_ENV_PROXY=1` so
that Node programs use the relay. Claude Code may read that variable too, which would change
the path of its own traffic. Cases C01 and C06 show that the API answers Claude Code through
the cage, but only as far as its own 401 to a made-up key. A whole answer on a real login is
yours.

The old item had two more messages. A script can send them now. Start it yourself at every
release: the quick check leaves it out and no whole run of the full check is on record. The
advisory Linux e2e job of CI runs the same cases on its runner and no CI job runs them on a Mac.
It runs from the `cli` checkout, so use another terminal window and leave this session as it
is.

```bash
./test/e2e/bottle.sh run e2e test/e2e/egress-claude.sh --assume-validated
```

Pass: the script's verdict line starts `PASS: 11 ok, 0 failed, 0 blind` and names 0 known gaps
and 5 skipped for want of a key (2 known gaps until the rulings of 2026-11-27 on T2-1 and T2-2). The bottle tool prints that line once more near the end, after
`bottle e2e, test/e2e/egress-claude.sh:`. About two minutes once the bottle holds the box image.
First run of this command line owed: the cases passed when the script was started inside a
helper bottle. In that run the real Claude Code runs the Bash turn (C03, C08) and the WebFetch
of the docs page (C04, C11) in the cage against a stand-in for the model, with nobody signed in.

Case E15 makes the first check from a plain script and runs on the Mac in item 1. So the script
shows the tools in the cage. It does not show what a login changes or what a model makes of the
page. Send the two here as well before the first release that ships egress control, before
one that changes what a session carries into the box (the paired settings, the core pack, the
relay) and at any release where the command above was not run:

```
Use the Bash tool to run: node -e 'fetch("https://example.com/").then(r => console.log("status", r.status))'
Use the WebFetch tool to fetch https://code.claude.com/docs/en/network-config and list the hostnames it names.
```

Pass: the first prints `status 200`. The second lists hostnames. Without the variable the first
reads `fetch failed`.

Four lines of manual step 2.25c need a login and are in no case. `/status` naming the login is
in item 4. The other three are in no item: `/mcp` listing no claude.ai connector, Remote Control
refusing and no Artifact tool in the tool list. The old list left those three out as well. Run
step 2.25c of the manual script before the first release that ships egress control and when a
release changes the four paired settings.

Keep the session open.

### 3. A denial and the report when the session ends

In the same session send:

```
Use the Bash tool to run: curl -sS -m 20 https://example.org/
```

Then type `/exit` and read what Cleat prints after the session.

What is yours here:

- Note what Claude says about the 403. It should name the policy and not try another way round.
  This is the model's behaviour: write it down, there is no wrong answer to fail on.
- Read the report of this signed-in session. A row for `http-intake.logs.us5.datadoghq.com` or
  `mcp-proxy.anthropic.com` is a fail: the four settings a caged session carries are meant to
  keep Claude Code from calling them. The second of those only a signed-in session can show.
- The acceptance of Bypass Permissions stands in the box's settings and nowhere else. After
  `/exit` this prints 1 and the count of the host's own file is still the one you noted before
  you started:

  ```bash
  grep -c skipDangerousModePermissionPrompt ~/.cleat-residue/config/cleat/run/*/settings/settings.json
  grep -c skipDangerousModePermissionPrompt ~/.claude/settings.json
  ```

What to expect in the report today. The pass line is `! 1 destination was denied by egress
policy this session` with the row of the host you asked for. Claude Code 2.1.322, 2.1.323 and
2.1.332 call `downloads.claude.ai` and `raw.githubusercontent.com` by themselves at every start
of their screen. The GitHub CLI calls `cafe.github.com` now and then (finding T2-1, ruled
2026-11-27 and built 2026-11-28). The
policy still denies them. The report names them below the amber line in a block of their own
that is no warning: `▸ N destinations the tools in the box call by themselves were denied`, a
row for each and the line `Expected in every session. If you needed one: cleat egress log`.
They are not counted on the amber line. A row for one of them on the amber line is
a fail. So is any other row for a host you did not ask for, but for one: an account with an MCP
connector also gets an amber row for that connector's host. That row is right, by design. A
signed-in session was not measured.

What the cases hold when you have run the command of item 2, with nobody signed in, on a Linux
engine in a bottle:

- The 403 from the proxy in a Bash turn: C03 and C08, by script against a stand-in for the model.
- The report after `/exit`: C08 reads the count line and the row for `example.org` off the
  terminal and compares the count with the box's denial log. It reads `cleat egress log` named
  once: on the last line of the block of the tools where that block shows, on the line
  `cleat egress log     every denial with timestamps` where it does not.
- Every host the amber line names was asked for: C06, C07, C08 and C11 fail on an amber row for
  any host but the asked-for one, a call of the tools included. The block of the tools may name
  only the three hosts of finding T2-1, each with a row in the denial log. C07 holds since the
  ruling of 2026-11-27: a session nobody asked anything of has no amber line at all.
- No line says `Shim not listening`: C06 to C11 read the whole text of every session, the
  launch included.

At a release where that command was not run, read these four lines yourself in the session of
item 2, as the first version of this list had them.

### 4. A sign-in through the cage

`./test/e2e/bottle.sh run e2e test/e2e/egress-login.sh --assume-validated --need-socat` runs
what a sign-in needs no account for, on a Linux engine in a bottle, by hand. The real Claude
Code starts its sign-in in the cage and its token request reaches Anthropic through the
gateway, which allows it no host outside the core five (L01, a made-up code, refused). With
stand-ins for the browser and for Claude Code the callback forward, the harvest and `Auth saved
to account lab-a` run end to end (L02 to L04, L11). Modules the box writes into its project
never run on the host when the forward starts (L12, the mend of the blocker of 2026-11-28). What
no stand-in shows is left here. It
takes a login kept for testing and two minutes:

```bash
rc account lab-a
rc login
```

The first line pins this one box to a new, empty login named `lab-a`. It is stored under
`~/.cleat-residue`, so the login your other boxes share is not replaced. The second opens a
browser tab on the Mac. Sign in. If it says the box is not running, start it with `rc`, type
`/exit` and run `rc login` again.

Pass: the tab loads Anthropic's sign-in page and ends on cleat's own page, titled `Cleat
sign-in` with the heading `Go back to your terminal`. A Mac has python3, so the forward that
runs is the python one, which answers the browser itself (finding R02, fixed there). The
terminal prints `Auth saved to account lab-a`. Then `rc` and `/status` inside Claude Code name
that login.

When to do it. The image does not pin Claude Code, so nobody knows at release time whether its
version changed. Every run of `egress-login.sh` prints the version it met (`claude code in the
box: <version>`, also in the line of L01). Sign in:

- whenever that version differs from the one written down at the last signed-in run,
- before a release that changes the callback forward, the browser gate or the account store,
- before a release that changes the cage itself: the core pack, the gateway, the relay or the
  settings a caged session carries. L01 stops at the token endpoint's refusal, so no case sees
  what a sign-in needs after a code is accepted. The release that first ships the cage is one
  of these.

Write the version beside this item in the validation record.

Once, before the release that carries the new order of the callback forward: make the same
sign-in on a Mac with Homebrew's socat installed. Since the ruling of 2026-11-27 cleat takes
python3 first and socat only on a host with no python3. A Mac has python3 (the Command Line
Tools ship it), so this sign-in now takes the python forward even with socat there and shows
cleat's page. No sign-in case has run on macOS (the unit tests of the sign-in script did, in
the quick checks) and the browser of the cases is one curl request, where a real browser opens
more than one connection to a forward that takes one. A real sign-in through the cage did run on
a Mac, on 2026-12-01: it took the python3 forward and ended on `Login successful.`

```bash
brew install socat
socat -V | sed -n 2p        # write the version into the validation record
rc account lab-a
rc login
```

Pass, all four. The browser tab ends on cleat's page (title `Cleat sign-in`, heading `Go back
to your terminal`) and not on the browser's error for an empty reply. The terminal prints
`Login successful.` and then `Auth saved to account lab-a.` and does not stay at `Paste code
here if prompted >`. The forward that ran was python3, with socat on the PATH:

```bash
grep -hE 'using .* on host|proxy exited' ~/.cleat-residue/config/cleat/run/*/bridge/proxy-log | tail -n 2
```

shows `using python3 on host` and `python3 proxy exited with status 0` and no `using socat on
host`. Read the log through that grep alone and never whole: it also holds a line with the
sign-in URL, which is not to be pasted anywhere. `rc account list` reads `ok` for lab-a. On a
fail keep the `proxy-log`.

What stays unproven on a Mac is the fallback: the socat forward (with the fix of finding F1) on
a Mac with no python3. The bottle runs it on Linux with socat 1.7.4.4. Homebrew's is 1.8. A Mac
with Homebrew has the Command Line Tools and so python3, so that fallback is a host a Mac user
rarely has. Say so in the validation record and do not count the sign-in above for it.

The second half of the manual step (2.25d) is a live switch to another account under an open
session: the disclosure, one `Hand over? [Y/n]`, the session reopening on the other login,
`/status`, a tool turn and a WebFetch after it. It needs a second login. No real-engine case
covers it: L05 runs its setup alone. Do it when you have a second login to spare.

```bash
rc account default
```

That puts the box back on your own login for the items below.

### 5. The screens, under your own keys

```bash
rc egress
```

Hold the Down arrow for three seconds and let go. Press Option+Left once. Then Down to Custom,
Enter, Space on a group, Right to open it, Left to go back and `q`. Make the window 80 columns
by 24 rows and walk `rc egress` once more the same way, without the held arrow.

```bash
rc config        # Down, Option+Left, Esc
```

Make the window about 50 columns wide and run `rc config` once more: Down to the Egress row,
back up, Esc. Widen the window again. Then:

```bash
rc kit           # Down once, then Esc. Never Enter
```

Pass:

- The cursor stops the moment you let go of the arrow. In `rc egress` no key text such as
  `^[[B` shows in the frame.
- Option+Left does nothing in either screen and closes neither.
- In `rc egress` no row wraps and no redraw leaves a character behind, on the Custom list and
  inside the open group, at your own window size and at 80 by 24.
- At 50 columns every long row of the `rc config` frame ends in `…` and does not wrap, its
  title and its Scope line too. Its last line reads `↑/↓ move  ⏎ save  q cancel` whole: under
  59 columns the two keys its section labels name are left out of it. The frame never moves.
- In `rc kit` the Down arrow moves one row and Esc prints `Cancelled.`
- Every symbol is drawn, with no empty box where `▸ ✔ ✖ ⏎ ‹ › ● ○ · … ← ↑ → ↓` should be. The
  dim text is readable in your colour scheme. Nothing blinks under a key in `rc egress`.
- `rc egress` is drawn under the command line that started it, with one blank line above its
  title. It never takes the whole terminal. After `q` the last frame is still there, with one
  blank line and `▸ Cancelled.` under it.

Since 2026-11-13 the egress editor is drawn in place, as `rc config` is. What a real terminal
does with that is yours, because the emulator of the tests cuts a line on a resize where
Terminal.app, iTerm2 and tmux re-wrap it. Five minutes, in Terminal.app and in iTerm2:

1. `rc egress` typed on the first row of a window of 24 rows (after `clear`), then from the last
   row of a taller one. Down to Custom, Enter, Right on a group, Right on a service, Esc twice.
   From the first row nothing scrolls. From the last row the terminal scrolls once when a taller
   screen opens and the title stays in view.
2. Narrow and widen the window on the front screen, in Custom, inside `Find a service >` and at
   `Save? [Y/n]`. Make it shorter than the frame and taller again. The next key draws a whole
   frame. Rows of the old frame may stay above it after a narrowing inside a prompt.
3. Ctrl-C from the front screen, from a prompt and at `Save? [Y/n]`. The frame stays, the
   prompt comes back under it and what you type is echoed. Then Ctrl-C at a pause: with a
   strict policy saved, `rc egress` in a window of 24 rows, up to No limits, Enter, Ctrl-C at
   `More below: any key goes on, q goes back.` Type `echo ok` at the shell: the letters show
   as you type them and nothing runs before Enter. The tests hold this under bash 3.2 on Linux
   and no test has held it under the bash of a Mac.
4. Down to Development tools, then Enter twice as fast as you can. `Save? [Y/n]` waits. Answer n.
5. Paste a host name with a newline at its end into `Add a host >`.
6. The same inside tmux.

Two things `rc config` did until 2026-11-15 and should do no more, since it is drawn by the
same code as `rc egress` now. It cleared each row before it drew it again, on every key. It
also echoed a key that arrived while it drew: a held arrow could flash `^[[B` in the frame
until the next redraw. Write down if you see either. The tests hold the first from the bytes
and no test holds the second.

Why these keys stay yours. The terminal tests hold 377 frames of the screens as text with
their colours (`test/unit/pty_screens.bats`), judge every screen a walk stopped on for a key by
rules (nothing takes the whole screen, nothing wraps, nothing scrolls but the rows a taller
frame lacks), check at the end that the terminal is given back, count
from the bytes what each redraw showed on its way and draw the same bytes through tmux as a
second emulator. They read an emulator and a docker stand-in, never your terminal. What they do
not hold is listed below. The first two were shown by the first review on the track's own branch
and were not made again on the merged tree.

- Time. A quarter of a second added to every redraw of the egress editor passes every test.
- A held key. With echo left on in the egress editor the whole suite still passes.
- An Option chord. No walk sends one and the driver has no such key. A unit test of the key
  reader holds it and no test in a terminal does.
- `cleat config` at 50 columns. The walks have 100, 80, 70 and 40.
- A line that wraps after the program ended. The two rules for wrapping leave out the screen a
  save leaves behind. Three such wraps stand in the golden files as they are today. A fourth
  joined them on 2026-11-19, when `cleat kit` was first walked through a save: the line about
  the planner that a kit save prints is 108 columns wide and wraps inside a word at 80.
- The sessions and accounts pickers beyond the frames of their scenes, ten and twelve since
  each moved onto the screen kit. A live account switch, which hands a running session over, is
  in no walk: the docker stand-in runs no box. `cleat kit` has eight walks since it moved onto
  the screen kit.
- The look on the validated engine. 122 of the 142 golden frames of the egress editor come
  from walks against the docker stand-in, which answers as an engine the product refuses. 103 of
  them draw the amber line `A caged box will not start on this engine`, which takes a row. The
  other 19 are reviews and the screens after a save, which do not draw it. A Mac with Docker
  Desktop never shows that line. Twenty frames are walked as your Mac draws them: the front
  screen, the list, the review and the end at 24x80 and at 22x60. The rest are the walk
  `egress-mac`, there since 2026-11-13: at 24x80 through the front screen, Custom, the Mode
  row, a group, a service's hosts, find, the matches, a host refused, the review, a no and the
  save. A long policy and box scope are never drawn as the validated engine draws them.

To see every screen without a walk, open `test/pty/golden/gallery.html`. After a change to a
screen, `test/pty/golden.sh review` shows only the frames that changed.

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

A stand-in on Linux exists and does not replace this item.
`./test/e2e/bottle.sh run e2e test/e2e/egress-engine.sh --assume-validated` takes the same
readings (cases G01 to G07 and G10 to G12) against the Linux engine of a bottle. Nobody runs it
but by hand and it has never met Docker Desktop: not the code its quit gives a session, not the
order it ends containers in, not its VM, not cleat starting it. This item stays for every
release until a macOS runner has run those cases green once.

The same steps are written as the last step of the CI job `e2e-egress-macos`, on a runner that
is thrown away: `egress-engine.sh` with the driver `lib/engine-desktop-mac.sh`. Its first run
(46370929034) could not stop Docker Desktop and could not start it again after the VM was
killed. The session did not end within a minute of that kill either. Why is not known: the driver
threw away what its commands said. It now prints each command with its status and words, G06
keeps the terminal and the docker processes a minute after the kill and the step prints both.
The step ran red in each CI run until 2026-12-08. What the driver printed named the cause on
that day: it had inherited the HOME and the PATH of the cases, under which the docker CLI has
no `desktop` command and `open` and `osascript` are stand-ins that do nothing. Since then G01
to G07 and G10 pass on that runner. The session that stays open after the kill is what a Mac
showed too, so G06 takes it from the line of the driver's describe that says so. By hand on a
Mac the VM was killed under an open session on
2026-12-01 (row 3.2 of What is still open) and a clean quit and reopen was step 14 of
`docs/egress-validation.md` on 2026-12-03. Never create `/etc/cleat-e2e-owned-engine` on your
Mac.

### 7. A sleep under a caged session

With the session of item 6 open, turn off anything that keeps the Mac awake and close the lid
for two minutes. Open it. Send `reply with just ok`. In terminal two:

```bash
rc egress status
```

Pass: Claude answers within a few seconds. Status shows `● Gateway healthy` and
`● Shim listening`.

Case G08 of `egress-engine.sh` halts every process of a Linux engine for two minutes, in a
bottle, by hand. That is a stand-in and not a sleep: the clocks run on, open connections stay
answered and no network goes away. It has never run on a Mac. This item stays.

### 8. Two facts for the validation record

Docker Desktop, Settings, General: write down the virtual machine manager and the file sharing
implementation, with the Docker Desktop version. They go into the validation record beside the
engine kind the harness header printed. Pass: written down.

`./test/e2e/host-facts.sh` reads the same facts from Docker Desktop's settings file and from
the app bundle and prints where each came from. It ran on a Mac once, in the quick check of
2026-11-22, with the daemon not asked. What that run showed, on Docker Desktop 4.97.0: the
version of the app was read from the app bundle. The settings file `settings-store.json` was
there and the script found none of the four keys it looks for in it, so the VM manager and
the file sharing kind both read `unknown`. It found no list of shared folders under the name
it looks for either, so that row read `unknown` too. The script also counts every key whose
name holds one of eight words for a VM manager or a file sharing kind (its `RELATED_KEYS`). It
printed no such row, so it found none. What it can find is a key with a plain value: true or
false for the four, a text or a number as well for the others. A key of such a name whose
value is a list or a group of keys would have gone unseen. Three of the key names the script reads were
guesses its header names and that run settled none of them: it did not say under which names
Docker Desktop 4.97 keeps the two facts and no name is guessed here. So the quick check's
facts row reads `-` on such a Mac, which is not a failure. The two facts are written down
from Settings as above. The script prints no folder, no path, no user name and no host name:
a count, a word of its own or a version and nothing else.

A fresh Docker Desktop 4.96.3 on a CI runner (46370929034) wrote seven keys, none of the two
facts. Since then the script reads the VM manager from the programs that run under Docker.app
when no key names it (that runner showed `com.docker.virtualization`, the Apple Virtualization
framework) and the file sharing from what `--measure` measured when no key names it (that
runner measured VirtioFS). Each row says it came from the processes or from the measurement,
not from the settings. The rows of item 8 are still written down from Settings.

### Afterwards

```bash
cd ~/.cleat-residue/proj && rc rm
rm -rf ~/.cleat-residue
```

`rc rm` removes the box, its gateway, its socket volume and its rendered policy. The image
`cleat-mtval` stays for the next run. `./test/e2e/egress-real.sh --only E01 --rmi` removes it.
The test conversation's transcript stays under `~/.claude/projects` like any other.

## What is still open

Nine steps have no proof from automation and no place on the short list. None is forgotten:

| Steps | What | Why it is open |
|---|---|---|
| 3.4ev, 3.4lid, 3.4am, 3.4dd | A caged session left working overnight, with a lid sleep inside it | It takes a night. Item 7 is the two-minute version. Run steps 3.3 and 3.4 of the manual script before a release that touches the relay, the gateway's restart policy or sleep handling. Case G09 of `egress-engine.sh` (in a bottle, by hand) is a smoke test of a night's events and not a night: three halts of 25 seconds, a request a second, a quit, a reopen and a resume. No halt of it crosses the 90 second stale bound and nothing of it waits an hour |
| 3.4b-ev, 3.4b-am | A login that goes stale overnight | cleat's side runs with stand-ins (L08, in a bottle, by hand). What the step reads is whether the account still works in the morning. `cleat account list` says `ok` for any login with a refresh token, so that takes eight hours and a second login |
| 3.2 | Docker Desktop's VM killed under a running box | Destructive on a developer's machine. Done by hand on a Mac on 2026-12-01: Docker Desktop raised its own error dialog. The session stayed open while it stood and ended with `! Claude exited with code 255` once Docker Desktop was quit. The engine came back 146 s after Docker Desktop was started by hand, `cleat egress status` named `Gateway orphaned` with its fix and `cleat resume` brought the conversation back. That resume made the box again (`Recreating container (host paths changed)`), the fault mended in CI round 6. On a Linux engine in a bottle G06 and G07 kill the daemon and every container process and run the resume, by hand. The last step of CI `e2e-egress-macos` would kill Docker Desktop's VM on a throwaway runner and fails before it can, for reasons of the runner. E80 kills the gateway alone from the engine's side |
| 2.30 | Whether the rm switch rides the session with no hook (since A2. Until then: whether a box can disarm its own unsafe-rm guard) | C09 takes the reading with a stand-in for the model on a Linux engine in a bottle. The Mac's reading is owed: the step asks a delete of the shape C09 measured (`cd /workspace/scratch && rm -rf *`), which Claude Code asks about without the switch (the old step's own delete was one it never asks about, finding T2-3). It gates no code of the cage |
| 2.15e | What Docker Desktop reports as the source of a bind under `/tmp` on a Mac | A reading of Docker and not a claim of the product. O15 records the reading of a Linux engine and judges nothing. The harness refuses a sandbox root that is a link |

Three steps left this list in round two for a case that runs only in a bottle, by hand: a box
made by the last release (2.24-pre, O01), the last release driving a caged box (2.24-down, O08)
and WebSearch with a deny in place (2.25e, C05, with a stand-in for the model). C05 is one of the
cases the command of item 2 starts.

The first version of this file said to run steps 2.24 of the manual script before the first
release that ships egress control. That still stands. O01 to O08 have met one Linux engine in a
bottle. No script has upgraded a box that the last release made on Docker Desktop.

Four groups of steps reach across the daemon: the idle sweep (2.28a to 2.28d, it walks every
gateway), the hooks escape (2.20-hooks, it runs host commands), a box of the last release
(2.24, it takes the image name `cleat`) and Docker going away (3.1, 3.2). No script may do that
on a daemon that holds somebody's boxes. Until round two they were unit tests alone. Now each
also runs on a real engine in a bottle: `./test/e2e/bottle.sh run e2e test/e2e/egress-owned.sh
--assume-validated` (20 cases, about four minutes) and `test/e2e/egress-engine.sh` (12 cases,
about eight minutes). Both refuse to start where `/etc/cleat-e2e-owned-engine` is missing.
`prove-owned-bites.sh` proves nineteen of the twenty fail on 34 broken copies of the CLI (O15
judges nothing and has no break) and `prove-engine-bites.sh` proves the twelve fail on 18
breaks, each on the line its break was made for. The workflow file holds a step for each on a
throwaway runner. Both run in the advisory Linux e2e job of CI in every CI run of the release
branch from the second on.

Eight cases hold a known gap open: a property the product does not have yet. Each prints
`known` and does not fail its run. The day the property holds, the line prints `ok` and says to
drop the mark.

- E80, finding H2 (step 2.10c). A launch in the half minute after Docker restarts a crashed
  gateway still warns that the relay is not listening, although it is. The launch goes on and
  the wall stands. Case G12 proves the other half in a bottle, by hand: when the relay's beat
  comes inside the ten seconds the gate waits, such a launch warns of nothing. The case reads
  the gate's own questions, so a run that passes has shown the wait.
- E35, E47 and E48, findings of the audit of 2026-11-10 (R15, R01 with R09 and R16, R03). They
  wait on a new gateway image and are told in `README.md`.
- L10, finding R02, a known gap by the maintainer's ruling of 2026-11-27. The socat forward,
  the fallback of a host with no python3, hands the host's browser whatever the box answers the
  callback with: a page of any size, a redirect to a URL the box picks, its headers. Cleat is a
  development tool first and socat stays as it is. L09 shows the python forward, the first
  choice, hands the browser nothing the box wrote: it holds and carries no mark.
- C07, finding T2-1, was a known gap until the ruling of 2026-11-27. A session that asked for
  nothing ended with a denial report on Claude Code 2.1.322 and 2.1.323. Built: the calls the
  tools in the box make by themselves get a block of their own and no amber line. Held in a
  bottle on 2026-11-28 on Claude Code 2.1.332.
- C10, finding T2-2, was a known gap until the ruling of 2026-11-27. A launch showed the Bypass
  Permissions warning again on a host whose `~/.claude/settings.json` lacks
  `skipDangerousModePermissionPrompt`. Built: cleat keeps the key in the box's overlay at every
  launch. Held in the same bottle run.

## What the automated side cannot say

- macOS beyond what ran there. The harness, the quick check, the bottle tool and `host-facts.sh`
  without the daemon asked ran on a Mac, so the engine reading as `desktop-macos`, the Keychain
  stand-in and a box user of the Mac's own uid have met one. The owned, Claude and sign-in
  scripts have not, the engine script only up to where its driver fails on the runner, nor
  `check.sh --full`, `check.sh --native` or `host-facts.sh` with the daemon asked, so Apple's
  own tools in those (its regex library takes no `\+` or `\|`, its date has no `%N`, its find no
  `-printf`) are held by rules alone. FreeBSD's forms of the tools and bash 3.2.57 are run by
  `test/e2e/bsd-leg.sh`, which lists what it cannot see in its header. The Docker Desktop driver
  has run on the macOS runner of CI and cannot drive the engine there.
- A form a Mac lacks in a test script. `test/e2e/lib/portlint.py` runs in the suite and fails
  it on a GNU-only form or a bash 4 form in the scripts a Mac run executes. It reads text by
  rules and a clean run says `no finding by the rules`, nothing more. It cannot see a BSD tool
  that takes the same flag and means something else. The first Mac run of a new script is still
  the proof.
- Docker Desktop itself, when the engine goes away. The engine cases have passed on a Linux
  dockerd only, in a bottle and on the Linux runner of CI. Docker Desktop's quit and its VM were
  met by hand on a Mac (item 6, row 3.2 of What is still open). Its file sharing and cleat
  starting it are not under test.
- Sleep. G08 and G09 halt processes. Nothing else of a sleep is in them.
- Time. No test waits an hour or a night.
- What a signed-in Claude Code does. The tests run the real Claude Code with no login: its API
  answers it through the cage as far as a 401, its tools run in the cage by script against a
  stand-in for the model and its settings are read where a tool turn runs. They do not see a
  real answer on a real login, claude.ai connectors, Remote Control, the Artifact tool, a host
  only a login brings or what a model says when it is denied.
- A sign-in that completes. No test signs in with a real account. The sign-in cases use a
  made-up code against the real binary and stand-ins for the rest. The browser stand-in is one
  request, where a real browser opens more than one connection to a forward that takes one. So
  the real page, the real write of the credential and a signed-in session are item 4.
- The socat callback forward on a host with no socat, which is a stock Mac. The cases that need
  it print `skip` there and the last line counts them apart. They run cleat on a PATH with no
  python3, since cleat takes python3 first. Its fix of finding F1 is proven where socat is: on a
  Linux engine in a bottle, with `--need-socat`. On a Mac the socat forward is the fallback of a
  host with no python3 and is not proven there. One sign-in on a Mac with Homebrew's socat is
  owed before the release that carries the new order. It takes the python forward (item 4).
- A newer Claude Code. The Claude cases wait for words of the screen of 2.1.322. The image does
  not pin Claude Code, so a new build can turn a case `blind` with no change in this
  repository. The merged tree met 2.1.323 and no case went blind.
- How the screens look in your terminal. The pty tests hold every screen as text with its
  colours and weights, judge every settled screen by rules, count from the bytes what each
  redraw showed on its way and draw the same bytes through tmux as a second emulator. They do
  not see the font of Terminal.app, a colour scheme, what a terminal paints between two reads,
  how fast a key is answered or what a held key leaves behind. Most golden frames of the egress
  editor are walked on an engine the product refuses (item 5). Known and counted, not fixed:
  a host name of 67 characters or
  more wraps in the review at 80 columns. 1 of 594 screens breaks in a terminal set to draw
  ambiguous-width characters wide, a line of the typed list at 70 columns. Gone since
  2026-11-13: every review opened on an erased screen. The editor is drawn in place now and a
  review takes the place of its frame alone.
  Gone since 2026-11-15: `cleat config` blanked the rows it redrew on every key and 20 of its
  screens broke under that terminal setting. It is drawn by the screen kit now. Gone the same
  day: among a service's hosts a row of the egress editor wrapped at 80 columns under that
  setting, in a place no golden frame stopped on. The editor's rows are made by the kit's
  builders now and a golden frame stops there.
- The host side of the owned cases on a Mac. They run on a Linux engine in a bottle with GNU
  tools on the host side, also in their run under bash 3.2.57. The one place the sweep cases
  lean on that differs on a Mac is the read of a file's time (`_path_mtime`), which takes its
  BSD branch there. `idle_sweep.bats` "sweep (real mtime): stops a box whose run dir is older
  than the grace" and "sweep (real mtime): leaves a box whose run dir was just stamped (within
  grace)" read real file times and are part of the suite the macOS legs of CI run. The cases
  themselves move file times with Python.
- What the sandbox switches off. The owned cases, like every harness case, run with seven
  things off that the manual run leaves on: the update check, the Claude Code update check, the
  install check, the Docker gate, the disk gate, the clipboard image and Docker autostart. The
  idle sweep is off too, except in the launches of the sweep cases. So one pass line of 2.24a
  and 2.24i, that no Claude update question is asked, cannot fail in a case. A second question
  of any wording still fails the count of questions.
- A day the network is down. Every run of the engine, owned, Claude and sign-in cases asks
  public hosts from inside its boxes (example.com, example.org and for the Claude and sign-in
  cases Anthropic's own). The first run of the owned cases on a new engine also takes the release's
  tag archive from github.com and two images from ghcr.io. A case that needs a host that does
  not answer fails. It never reads ok.

## cleat open: the cases on a real engine

`test/manual/open-release.sh` holds the steps of `cleat open` that only a Mac or WSL2 shows.
`open-owned.sh` runs six cases of it on a Linux engine of its own, in a bottle. Its engine-free
parts are in `test/unit/e2e_open.bats` and `prove-open-bites.sh` has one break or two for each
case. What the cases prove on Linux, and which manual step still shows the same on a Mac:

| Case | What it proves on a real engine | The manual step for a Mac |
|---|---|---|
| OP01 | A caged box (`--network none`) serves a page through `cleat open`, the body is right and the amber line is printed (I-1) | none: a Mac adds nothing the cage changes |
| OP02 | `docker stop` of the box from outside ends the forward within its bound, `docker start` brings none back and the next `cleat status` tells it once (L-4, L-8) | M8 |
| OP03 | The engine stops under a live forward: the forward ends and the next command says `Docker went away` (L-4) | M20 with Docker quit, and M7 for a sleep |
| OP04 | The engine frozen under a new connection: the client is reset within the handshake bound and the forward serves again once the engine goes on (A1-52) | none: a frozen engine has no step a person can take on purpose |
| OP05 | 1000 connections with 50 streams let go in the middle and 50 half-closing clients leave no docker client on the host and no in-box half in the box (R-7, A1-53) | M23 |
| OP06 | A session that ends while another runs leaves the forward up. The last one closes it and its terminal says so (L-3, L-9) | M6 |

## The end of a session names its conversation: the cases on a real engine

Round S of v1.7.0. Every new conversation of cleat runs under an id the host made, its end prints
`cleat resume --id <id>` and `cleat resume --id` opens exactly that conversation. Three cases of
`egress-claude.sh` show it with a real Claude Code against the stand-in for the model, nobody
signed in, in box two of the cage on a Linux engine in a bottle, by hand. `prove-claude-bites.sh`
has one break or two for each. What only a signed-in Claude Code or a Mac shows is the first step
of the manual sheet of the release (the phase B record, section 6).

| Case | What it proves on a real engine | Left to a person |
|---|---|---|
| C12 | The claude of a session cleat opens carries `--session-id` with a lower-case version 4 uuid, its transcript is named by that id and the end prints `cleat resume two --id <its first 8>`. A second `cleat resume two --id` of the open conversation is refused before any launch line and names the other terminal's `/dev/` path | A signed-in session keeps the host's id. The paste test of four terminals on a Mac |
| C13 | After `/clear` and a message the end names the conversation after the clear. `cleat resume two --id` of the one before it hands the model two answers, of the one after it one answer and the end of that resume names it again | The same on a signed-in Claude Code |
| C14 | A session ended before any message prints `Session ended with no conversation to resume.` and no command | none |

## What a box is told and its work folder: the cases on a real engine

Round K of v1.7.0. Cleat adds a section for Claude to the CLAUDE.md a box reads and heals
`.cleat.work/.gitignore` from inside the box at the start of a Claude session of its own. Three
cases of `egress-claude.sh` show it in box two of the cage, caged and with no docker capability,
nobody signed in. The box with no cage and the box with the docker capability are E87 of
`egress-real.sh`. `prove-claude-bites.sh` has one break or more for each case.

| Case | What it proves on a real engine | Left to a person |
|---|---|---|
| C15 | The CLAUDE.md of box two holds the section: its name, `cleat open --box two <port>`, the cage, no `CLEAT_HOST_PROJECT`, before the box notes and before `# Network access`. A request of `claude -p` to a second stand-in carries its words | Whether a signed-in session follows it. Its cost by `/context`. The word "Mac" on a Mac |
| C16 | A session of `cleat claude two` with `[claude] cleat-section = off` reads no section and keeps the box notes. `.cleat.work/.gitignore` reads `*` after it | none |
| C17 | With the switch on again the section is back. A `.cleat.work` planted as a link to a folder of the box stays a link and the folder it points to stays empty | none |


## The box's own Claude folder on a Mac: the case on a real engine

| Case | What it proves on a real engine | Left to a person |
|---|---|---|
| `test/integration/claude_home.bats` | On a macOS runner, under Docker Desktop in `e2e-egress-macos` and under Colima in `colima-macos`: the host's Claude folder is no mount of the box, its login goes into the folder the boxes share, the box finds no file of the root of the host's folder and what it writes in its own leaves every name and every sum on the host as it was, before and after a stop and a start of the same container. The tag waits for the step of Docker Desktop, read by its name | OrbStack, which no leg of CI has. The sign-in with a real account |

A box of the release before is met by unit tests alone: `start_resume.bats` ("old box", "old boxes elsewhere"),
`hooks.bats` ("hook bar"), `terminal_ux.bats` ("old box marks") and `smoke.bats` run against a stand-in that remembers what a box
mounts. `old-box-*` in `test/pty/golden` hold the question. Left to a person at the Mac sitting: a stopped box of the
last release made again once, a running one named and asked about and the hooks while one runs.
