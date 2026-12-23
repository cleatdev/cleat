# test/e2e: the egress cage on a real engine

`egress-real.sh` is one command that proves the egress cage against a real Docker engine and
cleans up after itself. It replaces the long manual script for everything that needs no person:
it creates a caged box and its gateway through a copy of `bin/cleat`, attacks the cage from
inside as box root, changes the policy under a running box, tampers with the gateway from the
host, stops, starts and removes the box, then checks that the daemon holds nothing of the run.

The unit suite runs against a recording stub. `test/integration/egress.bats` runs fourteen cases
on a real engine. This is the wider one: 81 cases, each a property a user or an attacker would
meet, checked on the real gateway image with real sockets and real hosts.

Round two put five case scripts and four tools beside it, for what those 80 cases may not do on
a daemon that holds somebody's boxes and for what they cannot do with nobody signed in. `COVERAGE.md` beside
this file maps every step of the manual release test to the test that proves it now and lists
the eight things a person still does.

**Where all of this has run.** In bottles on Linux on arm64, in CI and on a Mac. In round two
every case script passed once or twice on the merged tree on the Linux engine of a bottle,
started by hand. CI has run the two advisory jobs of this directory in every CI run of the
release branch from the second on: the case scripts on a Linux runner and the harness on a macOS Intel
runner with Docker Desktop (see CI). The macOS job was red there until 2026-12-08, for faults of
the test tree that only that runner showed. On a
Mac with Docker Desktop, on 2026-12-01: the quick check passed with every layer it runs, the 80
cases read 76 ok, 0 failed and the 4 known gaps E35, E47, E48 and E80, a sign-in went through
the cage, real sessions ran in it and the Docker VM was killed under an open session. On
2026-12-03 the same 80 cases gave the same verdict on a later commit of the branch, with E62,
E64, E71 and E79 ok, before the steps of `docs/egress-validation.md` were taken by hand. The
numbers below are from those runs. A number with no run behind it is marked as a sum or as
never measured.

## The scripts

| Script | Ids | Cases | What it proves | Its bite script |
|---|---|---|---|---|
| `egress-real.sh` | E | 81 | The cage itself: its shape, the wall, every way round it, policy changes, lifecycle, tampering from the host, what a box with no cage is told | `prove-bites.sh`, 9 broken copies |
| `egress-engine.sh` | G | 12 | The Docker engine goes away under a caged session and comes back: a quit, a dead machine, a halt in place of a sleep | `prove-engine-bites.sh`, 18 breaks |
| `egress-owned.sh` | O | 20 | What reaches across a whole daemon: the idle sweep, the hooks escape, a box made by the last release | `prove-owned-bites.sh`, 34 breaks |
| `egress-claude.sh` | C | 27 | The real Claude Code inside the cage with nobody signed in. Five of the 27 need a real API key and have never run | `prove-claude-bites.sh`, 37 breaks |
| `egress-login.sh` | L | 16 | A sign-in through the cage with no account, with stand-ins for the browser and for Claude Code. Also a project's `[browser]` in its states | `prove-login-bites.sh`, 32 breaks |
| `bsd-leg.sh` | B | 10 | The tree run by bash 3.2.57 and FreeBSD's tools in a container, as a stand-in for a Mac's shell and tools | its own case B02 and `--check` |
| `open-owned.sh` | OP | 8 | `cleat open` on a real engine: a caged box serves a page, a box stopped from outside, the engine stopped and frozen under a forward, no process left after 1000 connections, the last of two sessions, the ports of a `.cleat` at a session | `prove-open-bites.sh`, 11 breaks |

Every case script answers `--list` (the ids and what each proves), `--only <ids>` and `--help`.
Each prints one line per case, a line `  logs: <dir>` and a last line that starts `PASS:` or
`FAIL:`. The exit status is 0 only when every case passed and nothing of the run was left.

The tools around them:

| File | What it is |
|---|---|
| `bottle.sh` | Makes a bottle: a disposable Linux host with a Docker engine of its own, as one container on your daemon. See The bottle |
| `engine/` | The image of a bottle (`Dockerfile`) and the program that starts its engine (`engine-init`) |
| `check.sh` | The one command. Runs the layers of proof and prints one table, the list for a person and one verdict. See One command |
| `ci-legs.sh` | The Linux legs of CI, run on the engine host of a bottle before anything is pushed |
| `gateway-image.sh` | The gateway corpus on the interpreter of the gateway image itself: builds `docker/gateway` (or takes `--image`), reads the interpreter from the image's Entrypoint, lays bash, openssl and curl under the image (`test/gateway/image/`), checks that every file of the image reads the same there, then runs `test/gateway/run.sh` with no network but the loopback. A step of the Linux egress job of CI. Its tools are Debian 13, so it stops at once on a gateway image of another Debian release |
| `host-facts.sh` | The engine facts for the validation record: counts and words of its own, no folder, path or name. It ran on a Mac once, in the quick check of 2026-11-22 with the daemon not asked. On Docker Desktop 4.97.0 the settings file was there and the script found none of the keys it looks for in it (a key counts with a value of true or false), so it read the version of the app and neither the VM manager nor the file sharing kind. A fresh Docker Desktop 4.96.3 on a CI runner wrote none of those keys either. Since then, with no key for the VM manager it reads the programs that run under Docker.app (`com.docker.virtualization`, `com.docker.krun`, `com.docker.hyperkit`, `qemu-system`) and says it read them from the processes. With no key for the file sharing and `--measure` it takes the kind the VM measured and says so. What neither gave stays `unknown` |
| `lib/` | Helpers. See The helpers in lib |

## Which scripts need an engine of their own

Three scripts do things no script may do on a daemon that holds somebody's work. Each refuses
to start unless the file `/etc/cleat-e2e-owned-engine` exists. That file says: this engine was
made for a test and holds nothing of value. The image of a bottle has it. A CI job on a
throwaway runner creates it in a step. **Never create it on your Mac.** Nothing in `bin/cleat`
reads it.

| Script | Why it needs its own engine | How it refuses |
|---|---|---|
| `egress-engine.sh`, `prove-engine-bites.sh` | It stops and kills the Docker daemon, which ends every container on it | `refused: /etc/cleat-e2e-owned-engine is missing`, exit 2, with the bottle command to use. With the file in place it still stops before each engine event when the engine holds a container that is not the box or the gateway this run made. It names the container and touches nothing of it |
| `egress-owned.sh`, `prove-owned-bites.sh` | It turns the idle sweep on, which stops boxes and gateways across the daemon. It takes the image name `cleat` itself, because the released CLI knows no other. It creates a box with the hooks capability, which runs host commands | The same refusal, exit 2. With the file in place it stops before it creates anything on a daemon that holds one container it did not make |
| `bsd-leg.sh` | It pulls an image under a real name (`chimeralinux/chimera`) and its last two cases start cages | The same refusal, exit 2 |
| `open-owned.sh`, `prove-open-bites.sh` | It stops a box from outside cleat, stops the engine and freezes it, which ends or halts every container of the daemon | The same refusal, exit 2. With the file in place it stops before it creates anything on a daemon that holds one container it did not make |

`ci-legs.sh` asks for the file in its integration, engine and owned legs. `lib/engine-bottle.sh`
and `lib/engine-desktop-mac.sh`, the two drivers that take an engine away, refuse without it
too. Each of them also refuses to end the containers of an engine that holds one its caller
did not name as its own.

`egress-real.sh`, `egress-claude.sh` and `egress-login.sh` need no engine of their own. They
stop no daemon, act on no container but the ones they made and refuse to start beside a caged
box of yours that is running. `check.sh` still runs the Claude and sign-in cases only in a
bottle or on a throwaway runner: its table of layers treats them like the owned cases.

Do not run two of these scripts on one engine at the same time. `egress-engine.sh`,
`egress-claude.sh` and `egress-login.sh` each make their cage through `egress-real.sh`, which
refuses to start beside a caged box that is not its own. One after the other is fine.

## The bottle

`bottle.sh` makes a disposable Linux host with its own Docker engine, as one container on the
daemon you already have. Everything a test does to Docker then happens inside it.

```bash
./test/e2e/bottle.sh run e2e test/e2e/egress-real.sh --assume-validated
./test/e2e/bottle.sh run e2e test/e2e/egress-engine.sh --assume-validated
./test/e2e/bottle.sh run e2e test/e2e/egress-owned.sh --assume-validated
./test/e2e/bottle.sh run e2e test/e2e/egress-claude.sh --assume-validated
./test/e2e/bottle.sh run e2e test/e2e/egress-login.sh --assume-validated --need-socat
./test/e2e/bottle.sh run e2e test/e2e/bsd-leg.sh
./test/e2e/bottle.sh run e2e test/e2e/open-owned.sh --assume-validated
```

`run <name> <script> [args]` makes the bottle, copies this tree in, runs a script of the tree
there, copies its logs out, prints its verdict and stops the bottle. `--assume-validated` is
needed because the engine inside a bottle reads as `engine-linux`, which the shipped CLI does
not cage on. The other verbs: `build`, `up`, `push`, `seed` (copy an image your daemon holds
into the bottle), `exec`, `root`, `pull`, `engine` (what `lib/engine-bottle.sh` does to the
engine inside), `pause`, `down` and `ls`. `bottle.sh --help` lists them.

**The image.** `engine/Dockerfile` is Debian bookworm with docker-ce and the tools the Linux CI
legs install: socat, jq, inotify-tools, python3, tmux and shellcheck. Its user `dev` has uid
1001, which is neither 1000 nor root, so a box there remaps its user as it does on a Mac and
the socket's owner check has a real subject. It holds `/etc/cleat-e2e-owned-engine`. The image
is named `cleat-e2e-engine:<hash>` for what it was built from, so an edit of `engine/` is a new
image and never a stale one. `BOTTLE_IMAGE=<image>` uses an image you name and builds none.

**What privileged means.** A bottle runs with `--privileged`, because a Docker engine cannot
run inside a container otherwise. A privileged container is not a wall: treat what runs inside
it as able to reach the VM your daemon runs in, which on a Mac is the VM your boxes share. So
run only this repository's tests there. What is done to keep that small:

- A bottle gets no host mount and no published port. Its only storage is a named volume of
  its own for the inner `/var/lib/docker`.
- It is capped: memory (`BOTTLE_MEM`, default 3g), CPUs (`BOTTLE_CPUS`, default 4) and 8192
  processes.
- Only the files git tracks are copied in. A work tree also holds what git ignores (an env
  file, an editor's settings, a scratch folder) and none of that belongs in a privileged
  container. A directory that is no git checkout is refused. A file you have not added yet
  stays behind, which `push` says. So does a submodule that is not initialized, so run
  `git submodule update --init` first when the script needs bats.
- Every verb that touches a container first checks the label `mt.bottle=1` on it and refuses
  anything else. Nothing here prunes.
- A Ctrl-C at `run` is handed to the script inside, which removes what it made first. A script
  whose output is lost while it still runs is told to end too.

**What it leaves on your machine.**

| What | After `run` | Removed by |
|---|---|---|
| The image `cleat-e2e-engine:<hash>`, about 900 MB | stays | `docker rmi` by hand |
| The container `mtbottle-<name>` | stopped, so its memory cap does not sit on your daemon. `--keep` leaves it running | `bottle.sh down <name>` |
| The volume `mtbottle-<name>-data`, which holds the images built and pulled inside | stays, so the next run is faster | `bottle.sh down <name>` |
| The logs the script named, under `$TMPDIR/cleat-bottle/<name>/<time>` (or `BOTTLE_LOGS`) | stay | by hand |

`check.sh` removes its bottle and the volume when it ends, also after a failure and after one
Ctrl-C, unless `--keep-bottle` says otherwise. Where that is known to go wrong is told under
check.sh below.

**What has run and what has not.** The header of `bottle.sh` says the 80 cases want
`BOTTLE_MEM=6g`. In round two they passed under a 3 GB cap: all 80 once on the engine track's
own branch and 75 of them in each nested run of `check.sh`. The runs of the merged tree were in
a helper bottle capped at 6 GB. What needs more is shellcheck on `bin/cleat` (see ci-legs.sh).
The case runs of round two used a helper bottle kept outside this tree, of another image. On
the merged tree only the harness has been started through this tree's `bottle.sh run`, by
`check.sh`, nested. The other five command lines above have not run as written. The image as
it stands, with tmux in it, was built once: on the Mac, by the quick check of 2026-11-22. The
size in the table was measured before tmux went in and is of that older image. `bottle.sh` is
written for bash
3.2 and BSD tar and its unit tests run under both (`test/unit/e2e_bottle.bats`, 22 tests). It
was started from a Mac shell against Docker Desktop by the quick checks of 2026-11-22 and
2026-12-01: the bottle started, took the tree and the box image, ran the harness and was
removed. Its verbs `run` and `pull` are not on record as run there.

## One command: check.sh

```bash
./test/e2e/check.sh            # the quick check, after a small change
./test/e2e/check.sh --full     # every layer, before a release
```

It runs the layers of proof one after another, then prints one table, the list of what still
needs a person and one last line that starts `PASS:` or `FAIL:`. While a layer runs it says where
the layer is (see What a run looks like below). `--list` prints the layers:

| Layer | Quick | Where | What |
|---|---|---|---|
| lint | yes | here | The test scripts are portable and parse (`lib/portlint.py`, shellcheck when it is installed) |
| unit | yes | here | Unit tests against the docker stub. Quick: the egress files and `ui_kit.bats`, the screen kit the editor is drawn by. Full: all of `./test.sh` |
| pty | yes | here | The screens in a pseudo-terminal: `egress_pty.bats` and `pty_screens.bats`. Wants python3 and tmux |
| bites | no | engine | `prove-bites.sh` |
| real | yes | engine | `egress-real.sh`. Quick: all but the five cases that wait minutes (E76 E78 E79 E80 E84) |
| engine | no | bottle | `egress-engine.sh` |
| owned | no | owned | `egress-owned.sh` |
| claude | no | owned | `egress-claude.sh` |
| login | no | owned | `egress-login.sh`, always with `--need-socat` |
| facts | yes | here | `host-facts.sh`. Counted as ok only when it read a fact, so on Linux its row reads as not run. So did its row in the one run on a Mac, on Docker Desktop 4.97.0 |

"here" is this machine with no Docker at all. "engine" is the bottle, or this machine's own
daemon with `--native`. "owned" is the bottle, or this machine's daemon only where
`/etc/cleat-e2e-owned-engine` exists, which is a CI runner. "bottle" is the bottle, always.

**What a run looks like.** A layer runs for minutes, the unit layer for half an hour on a Mac.
While it runs the check says which layer it is, how long it has run and how far it got:

```
  running unit: unit tests against the docker stub (quick: the egress files and the file of the screen kit, full: all of ./test.sh)
    unit 12m05s: 412 of 1018 tests done, 0 failed, in egress_ui.bats (last run: FAIL after 35m12s)
  ended   unit: ok after 34m50s. 1018 passed in 15 egress files
  running real: the cage on a real engine (egress-real.sh, quick: all but the five cases that wait minutes)
  starting the bottle check (a disposable Linux host with its own Docker engine, memory cap: the bottle tool's default)
    real 40s: starting the bottle. The bottle tool says: building cleat-e2e-engine:ac0b13654697 from <this tree>/test/e2e/engine (about a minute)
    real 1m30s: copying the box image of this machine into the bottle
    real 4m10s: 41 of 75 cases done, 0 failed, now E50: allow adds a host to a running box with no restart
  ended   real: ok after 7m02s. 72 ok, 0 failed, 3 known gaps still open. Cases run: 75, in 349s, on engine-linux
```

The numbers above are made up. The indented line is the progress:

- **unit and pty.** The tests done of the plan, how many failed and the file bats is in. The file
  is told from the number of the test and the tests counted in each file. Where those do not add
  up to the plan no file is named. In the full check the whole suite runs: there it is the files
  done of how many, those with a failed test and the file the suite is in.
- **The harness and the other case scripts.** The cases done of how many, how many failed and the
  case that runs. The list of cases is the script's own `--list`. Before the first case has ended
  it shows the last line the script wrote. The list is asked on this machine before the layer
  starts, so only of a script whose own text names `--list`: one that took the word for nothing
  would run its cases there. Of such a script the progress shows the last line it wrote and no
  count.
- **The bottle.** Whether it starts, takes this tree or takes the box image, with what the bottle
  tool said last, which is how you see that it builds its engine image first.
- **An earlier run.** What the layer took the last time it ran to its end in the same kind of
  check and how that run ended. Nothing is worked out from it. It is kept in a file `last-times`
  beside the logs: in `~/.cleat-e2e-check/` where the logs go by default, in the directory named
  with `--logs` where one is given.

What a progress line quotes from a log, the last line of a script or the last word of the bottle
tool, is cut to 120 characters and ends in three dots where it was longer. A build step inside a
harness writes lines of thousands.

On a terminal the progress is one line, rewritten in place once a second and cut to the window,
however narrow that is. A window that says no width is taken for 80 columns. Off a terminal (a
pipe, a log file, CI) it is a plain line every 30 seconds, with no carriage return and no escape
sequence. `CLEAT_E2E_PROGRESS_EVERY` is that number of seconds, read as the decimal number it
looks like: 08 is eight seconds. A line for every file or case
that ends would be hundreds of lines in a log. One every half minute says as much to whoever
looks at a CI job now and then. The line that starts `ended` says how a layer
went as soon as it has ended, on a terminal and off. The table repeats it at the end in its own
form, which is the one to read by a script.

`--no-progress`, or `CLEAT_E2E_PROGRESS=0`, takes all of it away: no line while a layer runs, no
`ended` line and no file of earlier times. The table, the list for a person and the verdict are
the same either way. No second process reads the logs. The check's own shell looks at a layer's
log between two sleeps of a second at the most while it waits for the layer, so nothing of the
progress can be left running and a signal stops the layer as before, within that second.

A reader that goes away does not end the check and brings no line of bash's own, wherever it
leaves. (One corner is left: a check that a job runner started with the signal of a broken pipe
ignored, whose reader leaves between the head of the table and its rows, gets a line of bash
for each row.) `./test/e2e/check.sh | head` leaves when it has its lines and a `| tee` is ended by the Ctrl-C that was meant for the check. A line written into
such a pipe used to end the check on the spot, with the layer still running and the bottle still
on the daemon. A check that says where a layer is writes such lines all the time. Now the
check says once on stderr that nothing reads its output, writes no more of it and goes on as it
would have: the layer runs to its end or is stopped by the Ctrl-C, the bottle is removed and the
exit status is the verdict. The programs of a layer are not touched by this: a pipe that breaks
still ends its writer there.

**Where the logs go.** Without `--logs` each run gets a directory `~/.cleat-e2e-check/<time>`
and the times of the layers stand beside them. That place is the check's own. The check makes
nothing in `~/.cleat-e2e`, the directory the harness keeps for itself (`CLEAT_E2E_ROOT` moves
the harness's and nothing of the check). The harness refuses its directory when it finds it not
empty and without its own mark `.cleat-e2e-root`. Until 2026-11-23 the logs went to
`~/.cleat-e2e/check`. So on a machine where the harness had never run, `check.sh --native`
could not pass as typed: the check itself had made that directory not empty and
`--full --native` found it out after the whole suite. The logs of those earlier checks are left
where they are and the times kept with them are not read, so the first run from here shows no
earlier time. Where they still stand and the harness never left its mark, a check with
`--native` that would start the harness stops before any layer, with status 2 and the command
that moves them out:

```bash
mkdir -p ~/.cleat-e2e-check && mv ~/.cleat-e2e/check ~/.cleat-e2e-check/earlier
```

A layer that a signal killed (a `kill -9`, a kill for want of memory, a crash) brings no line of
bash's own. The row of the layer says how it ended: `egress-real.sh ended with 137 and printed
no verdict`. With the progress on bash used to write its notice of the killed job to stderr,
on a terminal behind the status line that stood there.

Once the check was told to stop it starts no layer and no command of one. A Ctrl-C under a
command of a layer ends that command, as it always did. One that came between two commands found none to tell and the
next was started all the same, with nobody left to stop it: the harness after a Ctrl-C that
ended the copy of the box image into a new bottle, the unit layer after one that came while the
check counted the tests of its files, the bottle after one that came while the daemon was asked
for its bottles. Now the row of that layer reads `stop`, the bottle is removed where one was
made and the last line is `FAIL: stopped by a signal`. A signal in the instant between the
start of a command and the check's note of it is passed on to that command too. Three things
still happen after a stop and none of them is a layer. In a bottle the check may still ask the
daemon for its bottles (`bottle.sh ls`, one `docker ps`) and then starts none. On this
machine's own daemon with the progress on it may ask the script for its list a second time, which takes as long as that list takes. When a harness in the bottle was stopped, what it
had done is copied out of the bottle before the bottle goes: one `bottle.sh pull`, which is
told nothing and takes as long as a `docker cp` of a log directory takes.

A check that was started with stderr closed (`2>&-`) says where a layer is all the same. Under
bash 3.2 it said nothing while a layer ran.

The progress has run with stand-in layers on Linux only (`test/unit/e2e_check.bats`). It has not
run on a Mac and never around a real layer.

**What each mode costs.** All but the two rows of a Mac measured on Linux on arm64, with the
check itself nested inside a bottle.

| Mode | Time | What the time is |
|---|---|---|
| Quick | 23 minutes 44 seconds | Measured once on the merged tree, five commits before its final one: lint 6 s, unit 886 s (926 tests in 14 egress files), pty 96 s (53 tests), real 435 s (75 cases, 72 ok and 3 known gaps) |
| Quick, earlier runs | 28 minutes 16 seconds, 27 minutes 23 seconds | The first under load from another job in the same VM. The second with a bottle that built the box image itself, which costs about four and a half minutes |
| Quick, on a Mac | 44 minutes | The first run on a Mac, 2026-11-22: macOS 27 on Apple silicon, bash 3.2.57, Docker Desktop. The unit layer took about 35 of them (1011 tests in 15 files, 3 failed), the harness in its bottle about 6 (75 cases in 349 s, 72 ok and 3 known gaps), the terminal layer 88 of 89. The four failures were mended before the next run |
| Quick, on a Mac, green | 53 minutes | 2026-12-01, the same kind of Mac: PASS with every layer ok. The unit layer 1084 tests in 15 egress files, the terminal layer 96, the harness in its bottle 72 ok of 75 with 3 known gaps |
| Full | never measured | `--full` has never run whole anywhere. Its parts, each measured alone in a bottle, add up to about 70 minutes: the whole suite 38 minutes, the 80 cases 14, the engine cases 8, the owned cases 3, the Claude cases 2, the sign-in cases 3 and prove-bites 1 to 2. That is a sum and not a measurement |

The quick check leaves out prove-bites, the scripts that need an engine of their own and the
five harness cases that wait minutes on the relay healing itself. A change to the relay, its
supervisor or the launch gate wants `--full`.

What it takes from your machine is what a bottle takes (see above), capped at 3 GB and 4 CPUs.
In one Linux run the bottle's memory peaked at 2.3 GB of the cap, counting the file cache,
while the box image was copied in. The cases themselves used about 350 MB. When your daemon
holds the harness's box image `cleat-mtval`, it is read once and copied into the bottle to
save a build. That saves the build only while the image was built from this tree's `docker/`.
After a change there the harness builds a new one inside the bottle, at every check, until a
run of the harness on your own daemon (`--native`) has built the image anew. The status line
then reads `getting ready: Building cleat-mtval ...` for the time of the build: about four and
a half minutes on Linux, never measured on a Mac. A bottle that is already there is refused unless `--keep-bottle` says it is yours
to use again.

`--native` runs prove-bites and the harness on this machine's own daemon and not in a bottle.
On a Mac that is the run on the validated engine, which a release needs once. The harness
refuses to start beside a caged box of yours that is running. `check.sh --full --native` is
written to be item 1 of the short list in one command. It has never run on a Mac. Until it
has, type the two commands `COVERAGE.md` gives. On a Mac where a check ran before 2026-11-23
and the harness never did, it stops at once and names the command that moves the logs of that
check out of the harness's directory (see where the logs go above).

What fails a layer: a script that is not in the tree, a terminal test that was skipped and a
unit test skipped for a missing tool (one such skip is allowed on macOS, as on the CI legs). A
Mac has no tmux until you install it: `brew install tmux`. Not run by `check.sh`:
`test/mutation_regressions.sh` (hours) and `test/integration` (CI runs it on engines of its
own).

Two small things it does not handle well yet, both seen with a stand-in for the bottle tool.
While the bottle is being removed no signal ends the check, so a removal that hangs needs
`kill -9`. That gives no wrong verdict. A removal that failed is said in a line above the table
and the last line still reads `PASS`, with the bottle possibly left on your daemon.
`bottle.sh down <name>` removes it.

`lib/checkbites.py` proves the tests of `check.sh`, `portlint.py`, `host-facts.sh` and the
Docker Desktop driver bite: it breaks one place at a time (237 breaks) and expects the test
that guards it to fail. One break undoes the mend of something only a bash before 4 does. It
is run under such a bash, which the bash of macOS is. Under a newer one it is printed as
`LEFT OUT`. Five of the breaks are made in the tests themselves: two in their
setup, which takes the variables of the progress out of what a caller of bats exported, one in
the test that starts its check with the signal of a broken pipe at its default and two in the
small terminal programs, which give the interrupt its default back. It takes
minutes and needs no Docker. `--check` only says whether every break still finds its text and
runs in the suite.

## How a unit test reads the CLI and how the harness runs an entry

These two belong to `test/unit` and `test/mutation_regressions.sh` rather than to this folder.
They are written here because this is where the layers are described.

`source_cli` (in `test/setup.bash`) copies `bin/cleat` without its strict mode to
`$TEST_TEMP/repo/bin/cleat-source.sh` and sources it, once a test. bats runs a test under a
DEBUG trap that copies a stack trace at every command, which more than doubled the cost of
reading the 2.2 MB file. So `source_cli` lifts the trap while it reads the copy and puts back the one it found
(bats' own or one the test set). Then it hands the folder of the copy to
`bats_add_debug_exclude_path` (bats 1.5.0 and later, the tree's bats is 1.13.0), so the CLI
functions a test calls are not traced either. On a bats without that call it reads the CLI as
before. `test/unit/test_tree.bats` fails when the folder `source_cli` read from is not on the
list bats leaves out, so moving the copy without moving the exclusion is seen. What a failure
report looks like now: it names the line of the test and the command that failed, as before,
without the frames inside the CLI. Two shapes lose more. A CLI function that calls `exit`, or
reads an unset variable under `set -u`, leaves bats no trace of its call: the report names the
line of the test before the call and that line's command (`test_tree.bats` pins both). The test
still fails. A test that calls `_egress_is_pack zzz` reported

```
# (from function `_egress_in_list' in file .../repo/bin/cleat-source.sh, line 18428,
#  from function `_egress_is_pack' in file .../repo/bin/cleat-source.sh, line 18433,
#  in test file .../probe.bats, line 9)
#   `_egress_is_pack zzz' failed
```

and reports now

```
# (in test file .../probe.bats, line 9)
#   `_egress_is_pack zzz' failed
```

`bats --trace` no longer prints the commands of the CLI either. For the frames in one debugging
run, comment out the call to `bats_add_debug_exclude_path` in `source_cli`.

`run_mutation` in the harness runs bats once an entry. Its TAP output begins with the plan
(`1..N`) before any test runs, so the count of the tests the filter selects comes from that
line. A plan of `1..0` is NO MATCH. An output that begins with no plan (bats could not read the
test file and said so on stderr) asks `bats --count` alone, as every entry once did before its
run. That gives NO MATCH too. The verdicts, the totals, the shards, `MUTATION_MAX_SKIPPED`
and the exit status are what they were. The output goes to one temp file a run
(`cleat-mutation-tap.*` under `$TMPDIR`), which the cleanup removes on every way out but a
`kill -9`. The tests of both are in `test/unit/test_tree.bats`.

## The Linux legs of CI before a push: ci-legs.sh

`ci-legs.sh` runs on the engine host of a bottle. A bottle is a Linux host with a real engine,
bash 5, GNU coreutils and a user whose uid is not 1000, which is the kind of host the ubuntu
jobs of `.github/workflows/test.yml` run on. So it is a local stand-in for those jobs. It is no
stand-in for the macOS legs, the WSL2 leg, the ubuntu 22.04 leg, an amd64 runner or the
mutation shards.

```bash
./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh                 # suite, harness
./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --all           # every leg but lint
BOTTLE_MEM=12g ./test/e2e/bottle.sh run ci test/e2e/ci-legs.sh --only lint
```

| Leg | When | The CI job it stands in for | What it runs |
|---|---|---|---|
| suite | default | `test-linux` | `TEST_MAX_SKIPPED=0 CLEAT_GATEWAY_TESTS=1 ./test.sh`, the owned-engine file moved aside for the leg |
| harness | default | `e2e-egress-linux`, first step | `./test/e2e/egress-real.sh --assume-validated` |
| integration | `--all` | `test-integration` | `./test/integration/run.sh`. It needs the owned-engine file because it builds an image under the name `cleat`, which it gives back afterwards |
| bites | `--all` | `e2e-egress-linux` | `./test/e2e/prove-bites.sh --assume-validated` |
| engine | `--all` | a step of `e2e-egress-linux` | `./test/e2e/egress-engine.sh --assume-validated` |
| owned | `--all` | a step of `e2e-egress-linux` | `./test/e2e/egress-owned.sh --assume-validated` |
| lint | by name only | `lint` | Every shellcheck line of the workflow file, read from it |

One line per leg (`ok`, `FAIL`, `skip`), then `PASS:` or `FAIL:`. A leg that was asked for and
did not run fails the run: a skip is never a pass. `--which` prints the legs a set of options
selects and runs none.

`--all` ran once on the merged tree, on the engine host of a helper bottle: `PASS: 6 ok, 0
failed, 0 skipped. Legs run: 6, in 3800s`, which is 63 minutes. The suite took 2309 s (4738 of
4738), the harness 771 s, integration 39 s, bites 69 s, engine 466 s and owned 146 s.

**The lint leg runs only when it is named.** The lint job's line for `bin/cleat` makes
shellcheck 0.9.0 hold 9.8 GB for 42 seconds (measured on arm64). A bottle is a container of the
Docker VM your boxes share and a memory cap on the bottle does not protect them. So the leg
reads the machine's free memory first and does not start below 13 GB available or under a cap
of its own below 11 GB. At a 6 GB cap the kernel once killed shellcheck and the bottle's
dockerd with it. That guard was run with a stand-in for the linter and not with the real one
after it was written. The lint line for `bin/cleat` has not run on the merged tree. It last ran
on a branch that held neither of the two fixes.

**Since 2026-12-23 the file turns that analysis off itself.** With the data flow analysis on,
shellcheck 0.11.0 took all the memory of a hosted runner of 16 GB for `bin/cleat` and the lint
job of CI died. The second line of `bin/cleat` is now the directive
`# shellcheck extended-analysis=false`. A shellcheck from 0.10 on reads it: 0.11.0 took about
20 seconds and about 1 GB for the file on such a runner. The 0.9.0 of a bottle does not know
the directive and ignores it at the level of the lint job, so there the analysis stays on. On
a hosted runner of 16 GB the 0.9.0 took all the memory for a file of this size and the runner
was shut down. So with 0.9.0 the leg cannot pass on a machine of that size. The guard above
still reckons with the older file: it lets the leg start from 13 GB available, where 0.9.0 can
no longer finish. `BOTTLE_MEM=12g` is too little for it too. The leg gives shellcheck the
highest score for the kernel's choice of what to end, so there the leg should fail and nothing
else should. That end was not tried with the file as it is now. With a shellcheck from 0.10 on
the leg needs far less than the guard asks for.

Two things a CI runner gives for free and this script arranges: each leg starts with SIGINT at
its default (a command a script starts in the background begins with it ignored, which breaks
four tests of the suite and the Ctrl-C teardown of every case script) and the suite runs with
the owned-engine file out of sight.

## egress-real.sh, the 81 cases (E)

### Run it

On the Mac, outside any box, from the `cli` checkout:

```bash
./test/e2e/egress-real.sh
```

Nothing to configure. The sandbox lands in `~/.cleat-e2e`, which Docker Desktop can see. A full
run took 934 seconds on a Mac on 2026-12-01, once the box image was built. The first run builds
that image, which adds three to five minutes. Four cases wait on purpose and make up half of
that time: a relay's heartbeat going stale (E78, E79), a gateway restart timed against the
heartbeat (E80) and two holds at the pid limit (E84).

Run it on the host and never from inside a Cleat box. Since CI round 6 a run from inside a box
is not supported on Docker Desktop: the four cases that hold a stopped box to the same container
(E62, E64, E71 and E79) fail there on a box made again at its start, which they once let pass
with a remark and so hid a fault of the product.

`CLEAT_E2E_ROOT` names another sandbox root. The script proves the root is visible before it
relies on it: it writes a token into the root, mounts the existing root read-only into a
container of the box image and reads the token back. If the host reads something else it stops
and says what to set.

| Option | What it does |
|---|---|
| `--list` | Print the case ids and what each proves |
| `--only E20,E47` | Run a subset. Setup and teardown always run |
| `--keep` | Leave the box up afterwards and print the teardown command |
| `--reuse` | Carry on with the box a `--keep` run left. For working on one case |
| `--teardown` | Remove whatever an earlier run of this harness left, then stop |
| `--cleat <path>` | Test another `bin/cleat` (also `CLEAT_E2E_CLEAT`) |
| `--assume-validated` | Add this engine to the copy's validated set (also `CLEAT_E2E_ASSUME_VALIDATED=1`) |
| `--rmi` | Also remove the `cleat-mtval` image at the end |

`CLEAT_E2E_CREATED_LOG=<file>` appends every object the run creates to that file as it is created.

### The copy it tests

The script never runs the tree's `bin/cleat` itself. It runs a copy with these edits, each one
proven to change exactly one line:

1. `IMAGE_NAME` becomes `cleat-mtval`, so nothing here ever touches your own `cleat` image.
2. Only when the engine reads as something other than `desktop-macos` and you passed
   `--assume-validated`: that engine kind is added to `_EGRESS_VALIDATED_ENGINES`.

On a Mac the validated line is therefore the shipped one. The header of every run says which of
the two happened:

```
  validated line   as shipped (desktop-macos is on it)
  validated line   EDITED in the copy: engine-linux added (--assume-validated). The shipped line refuses this engine
```

The gateway is the image the CLI pins by digest, pulled by the CLI's own path if it is not
there yet. The box image is built by the script from the tree's `docker/` directory.

### What it creates and what it removes

| Object | Name | Removed |
|---|---|---|
| Box image | `cleat-mtval` (labelled with a hash of `docker/`) | Kept between runs. `--rmi` removes it |
| Caged box | `cleat-e2ecage-<hash>` | Yes |
| Its gateway and socket volume | `cleat-gw-<hash>`, `cleat-gw-<hash>-sock` | Yes |
| A second gateway beside the first, for one case | `cleat-gw-<hash>-second` | Yes |
| A second box, its gateway and volume | `cleat-e2ecage-<hash>-two` and its own `cleat-gw-<hash>` | Yes |
| A box with no policy | `cleat-e2eplain-<hash>` | Yes |
| A box with a `[setup]` section, its gateway and volume | `cleat-e2esetup-<hash>` and its own `cleat-gw-<hash>` | Yes |
| A one-second container for the visibility proof | `cleat-e2e-see-<pid>` | Yes |
| A one-second helper that changes the owner of the run's own socket or kills the run's own gateway process | `cleat-e2e-helper-<pid>` | Yes |
| Cleat's own one-shot probe containers | unnamed, run with `--rm` | By Docker |
| Sandbox files | `<root>/sbx` (HOME, TMPDIR, the four project directories) | Yes |
| Copies of the CLI under test | `<root>/cli/bin` (the copy and two more with one further line changed, for E74 and E90) | Kept, overwritten by the next run |
| Evidence | `<root>/logs/<run>` | Kept |

No network is created. One case attaches the run's own box to Docker's default `bridge` for a few
seconds and then removes that box.

The names come from the sandbox path, so they are the same on every run and never collide with
a box of yours. Teardown removes by those exact names only and checks each object first: a box
must mount this run's project directory and a gateway must carry this run's hash label. It runs
on success, on failure and on Ctrl-C.

The image is rebuilt when `docker/` changed, when the CLI's `VERSION` or image spec moved, or
when it is missing. The image the name pointed at before is removed when this harness built it
and nothing else uses it.

At the end the script compares the daemon's containers, images, volumes and networks with what
it recorded before it started. An object of the run that is still there fails the run. Anything
else that moved is printed as a warning that names it, because you may be working on the same
machine.

### The guards

They all run before anything is created. Several run again before every cleat command.

- **Docker answers.** Otherwise it stops.
- **No caged box of yours is running.** A policy write is pushed into every running container
  that carries the `sh.cleat.egress-hash` label. If one is running that this run did not make,
  the script refuses to start and stops nothing. It checks again before every cleat command.
- **The image is there.** With no `cleat-mtval` image cleat would pull the released image or
  build one. Both paths end in `cleat prune`, which removes dangling cleat images across the
  whole daemon. So the script builds the image by hand and no cleat command runs without it.
- **HOME is the sandbox.** HOME, TMPDIR and `XDG_CONFIG_HOME` must sit under the sandbox root
  when cleat is called. `CLEAT_NO_IDLE_SWEEP=1` must be set too. Without that switch a session
  verb sweeps gateways across the daemon. Your `~/.config/cleat` is never read or written.
  Every sandbox counts the release news of the CLI under test as seen three times, so no
  launch at a terminal waits for a key at the first showing of the news.
- **The sandbox root is the script's own.** It must be new, empty or carry the mark an earlier
  run left, because it is wiped between runs.
- **Nothing of an earlier run is left.** If it is, the script names it and stops.
  `--teardown` removes it.
- **No real identity.** On macOS a launch seeds a box's Claude login from the login Keychain.
  The sandbox puts refusing stand-ins for `security`, `open`, `osascript`, `pbpaste` and
  `pbcopy` first on PATH, so a test box never holds a real token and never touches your
  clipboard or browser. No case logs in. The hosts reached are public ones: example.com,
  example.org, example.net, github.com, the package registries and the hosts of the
  Development tools set.
- **One run per root.** A lock in the root refuses a second run.

### What it proves

`./test/e2e/egress-real.sh --list` prints all 80. By group:

- **E01 to E08, shape.** The box is on `--network none` with NET_RAW dropped. The gateway is
  read-only, unprivileged (uid 65532, no capabilities), capped at 128 MB, `no-new-privileges`,
  `on-failure:3`. The socket volume is labelled, read-only in the box, its socket 0600 for the
  box user. The gateway enforces exactly the hosts the saved policy lists. The pin of
  the gateway image is a digest that lists an amd64 and an arm64 build. The code inside it is the code in the
  tree's `docker/gateway`. The policy inside the
  gateway is the host's rendered file byte for byte and nothing in the gateway can write it.
- **E10 to E19, the happy path.** With the environment a session really gets, read from the
  CLI under test: curl, python, git over https, npm, pip, apt and a local dev server each work, while gitlab and
  the yarn registry are refused.
  The session carries the four caged settings, the agent note names the policy, sudo resolves
  the box's own name and the npm cache belongs to the box user.
- **E20 to E24, the wall.** An unlisted host is refused by name with a row in the log and the
  two sentences that tell the agent what to ask for. `cleat egress test` agrees with what the
  box sees. `cleat egress log` and `why` name the host. Capitals and a trailing dot move
  nothing. The session-end report, called with the mark a session takes, counts that session
  alone, shows three hosts, keeps a refused handshake apart and says how to allow a host no
  pack carries.
- **E30 to E49, every way round.** As box root with no session environment: direct IP, DNS,
  UDP, raw sockets, a new network namespace, another port, plain http, other proxy methods,
  SOCKS, a NUL or a CR in the request, a Host header that differs from the CONNECT name, a TLS
  name that differs from it, no TLS name, a hello cut over two writes or two records, bytes
  ahead of the hello, an IP literal, a listed name that resolves to a private address, writes
  to the socket volume, the admin socket, a second listener, killing the relay, hostile host
  names aimed at the log. In the workspace: an `[egress]` section, a FIFO where `.cleat`
  belongs, a link to the saved policy and a git config whose origin carries terminal escapes
  and shell syntax. E45 times every verb once before those files are planted and once after:
  a verb fails when the planted run takes more than twice the plain one plus 20 seconds, or
  reaches the bound of every command of the harness. Its remark names both times of each.
- **E50 to E59, policy changes on a running box.** Allow, deny, a hand edit and reload,
  restart, a box file that narrows, one that widens, mode off, Development tools saved through
  the front screen's own function then checked host by host, five policies that do not parse
  and `open`, which lasts until the box stops and still refuses what no mode allows.
- **E60 to E69, lifecycle and tampering from the host.** A second box with its own gateway,
  `cleat egress off --yes`, stop and start, a gateway stopped from outside, one removed from
  outside, a second gateway on the same socket volume, an impostor under the gateway's name
  that Docker calls healthy, a rendered policy edited or deleted by hand, a box put on a
  network behind cleat's back, three policy verbs at the same moment, `cleat rm`.
- **E71 to E76, refusals that keep the box and what a launch says.** A box made before the
  policy, a caged box whose policy was removed, the docker, ssh and hooks capabilities and a
  gateway image that cannot be pulled: each is refused and the box stays as it was. A launch
  names a host added since the last one, once. `[setup]` commands run through the cage and
  fail as policy without their pack.
- **E77 to E84, the relay and the gateway under stress.** Only the box user is served on the
  socket. One relay death heals itself and a dead supervisor is named by status, by
  `cleat status` and by the next launch. A launch beside an orphaned gateway waits for the new
  relay. A gateway crash the engine restarts leaves the wall standing. A listed name that
  does not resolve is logged as allowed but unreachable. `cleat run` on a stopped box leaves
  one gateway and one volume. A host a pack gained after the pin is held until a review. A box
  out of pids gets its relay back by itself.
- **E85 and E86, a storm and open for every box.** Four hundred refusals at once through the
  relay are each counted and the relay stays up. One write opens a running box for every host
  and logs each. The saved file brings strict back.
- **E70 and E90, no policy and no cage.** A launch with no `[egress]` section creates no
  gateway and the box has its normal network. An engine off the validated list and a config
  directory a box could write both refuse and create nothing.

### Known gaps

Four cases test a property that the audit of 2026-11-10 or the harness itself found does not
hold yet. Each is marked in the case table with its finding. A marked case that fails is reported as `known` and does not
fail the run. The day the property holds the line prints `ok` and tells you to drop the mark.
Only the property itself is excused: if such a case cannot even set its test up, it fails.

| Case | Property | Finding |
|---|---|---|
| E35 | A refused plain-http request leaves a denial row | R15 |
| E47 | A tunnel opened before a deny is cut by the reload | R01, R09, R16 |
| E48 | A flood of cheap denials cannot push a real row out of the log | R03 |
| E80 | A launch right after Docker restarted a crashed gateway raises no relay alarm | H2 |

A known gap that flips to `ok` while other cases fail is a symptom of the failure and not a fix.

Three more cases carried a mark until the fixes of 2026-11-10 landed: Node `fetch` with what the
session sets (E15), curl under sudo (E16) and `cleat egress allow <pack>` naming the hosts it
leaves off (E18). They are plain cases now and fail the run if the property is lost again.

A marked case that could not reach the condition its gap needs prints `ok` with a remark and no
`HOLDS now`. E80 does that when the relay's next heartbeat arrives before its read.

E40 (a listed name that resolves to a private address is refused) failed in a bottle until
round two. It now asks the gateway's own resolver which of six candidate names resolves to a
private address there and says which in its remark. With no such name at all it fails and says
that its premise was not met. An unproven premise never reads ok.

### Reading the output

One line per case: the verdict, the id, what it proves, the seconds it took.

```
ok    E20   an unlisted host is refused by name and the denial is logged                   1s
known E47   a tunnel opened before a deny is cut by the reload                             6s  (known gap R01 R09 R16, expected to fail)
      - a tunnel opened before 'cleat egress deny example.com' carried another request after the reload (HTTP/1.1 200 OK)
```

A failure prints what did not hold, then the output of the command that showed it, then the
path of the case's full log:

```
FAIL  E05   the gateway enforces exactly the hosts the saved policy lists, no more         1s
      - the rendered policy does not list exactly the hosts the saved policy names
          | > telemetry.example.net
      full evidence: ~/.cleat-e2e/logs/20261110-091500-4242/E05.log
```

The last lines are the teardown report and the verdict:

```
Teardown: by exact name. Daemon inventory against the start of the run:
  nothing of this run is left

PASS: 76 ok, 0 failed, 4 known gaps still open. Cases run: 80, in 934s, on desktop-macos
```

The exit status is 0 only when every case passed and nothing of the run was left behind. It is
1 on a failed case or a leftover and 2 when a guard stopped the run.

To work on one failing case, keep the box and go back to it:

```bash
./test/e2e/egress-real.sh --keep --only E47
./test/e2e/egress-real.sh --reuse --only E47
./test/e2e/egress-real.sh --teardown
```

Before a cage case runs, the script puts the cage back as that case expects it: the box up, the
gateway healthy, the base policy live. It heals through cleat's own verbs. A case therefore does
not fail because an earlier one broke something. If the cage cannot be healed, the case that
needed it fails and says so.

### Proving it bites

A harness that passes on a good tree says little until it has been seen to fail on a bad one.

```bash
./test/e2e/prove-bites.sh                      # on the Mac
./test/e2e/prove-bites.sh --assume-validated   # on a Linux engine, which the shipped CLI does not cage on
```

It makes six broken copies of the CLI, runs `egress-real.sh --cleat <copy>` on the cases that
should notice and checks that the run exits 1 with each of those cases failed and a clean
teardown. It takes about two minutes. `--full` runs all 81 cases against each copy instead, which
takes about an hour and a half.

| Break | What is broken | Must fail | Failed under `--full` on 2026-11-10, when there were 60 cases |
|---|---|---|---|
| `resolver-adds-host` | The resolver adds a host nobody listed | E05 | E05, E57, E68 |
| `box-on-a-network` | The box is created with a network and the CLI's own shape check is blinded | E01, E30, E31 | Those and E43, E44, E56, E59 to E65, E67 |
| `box-on-a-network-gate-intact` | The same box, shape check as shipped | Setup: the CLI's gate refuses the create | Setup |
| `denial-writes-no-row` | The gateway refuses as before and writes no denial row | E06, E20, E33 | Those and E22, E38, E40, E46, E48, E49 |
| `held-host-let-through` | A host the pin holds is named as held and let through all the same | E83 | Not run under `--full` |
| `report-counts-old-rows` | The session-end report counts what was denied before the session began | E24 | Not run under `--full` |

Each break replaces one exact line of the source. When a refactor moves that line the script
stops and says which break no longer applies. It never passes on a break it could not make.

The fourth break needs a gateway, since the gateway writes the log. The script builds
`cleat-mtval-gw-nolog` from the pinned gateway image with one line of `gateway.py` changed,
points a copy of the CLI at it and removes the image when the run ends. It is the only object
this script creates itself.

When it ends it removes the copy of the CLI that `egress-real.sh` keeps under the sandbox root,
because the last one it tested was a broken one.

Run it after any change to `egress-real.sh`.

### What a run of the 80 cases does not cover

`COVERAGE.md` has the full account, step by step. In short, with the neighbour that now takes
each on where there is one:

- A real Claude Code session. No case of this script starts one. `egress-claude.sh` does, with
  nobody signed in. A signed-in session stays with a person.
- The terminal screens. The editor is the job of `test/unit/egress_pty.bats` and
  `test/unit/pty_screens.bats`. The session-end report is called as a function over the real
  log (E24). `egress-claude.sh` reads it off a terminal at the end of a session of cleat's own.
- `cleat start` runs up to the point where it would open a session, then stops because the run
  has no terminal. Everything before that point is the product's own start path.
- An older CLI driving a caged box. `egress-owned.sh` (O01 to O08) runs the released CLI and
  its image, in a bottle.
- The idle sweep. The harness keeps it switched off: it walks every gateway on the daemon.
  `egress-owned.sh` (O09 to O13, O16 to O18) turns it on, in a bottle.
- A box created with the hooks capability and its escape variable. `egress-owned.sh` (O14), in
  a bottle.
- The engine going away. `egress-engine.sh`, in a bottle.
- An impostor gateway that also carries a lying `gw-admin`. The red team showed the gate still
  refuses it and that `cleat egress status` is fooled (stage 3, F1).
- A box started with plain `docker start` behind cleat's back (stage 3, F2).
- A forged heartbeat. The stale advisory after 90 seconds is E78 and E79.
- Slow attacks: the 900 second relay idle timeout, the 1024 connection accept cap, 256 stalled
  tunnels against the gateway's memory ceiling.
- A listed name that resolves to a public address its owner controls. That is the documented
  residual of an allowlist by name.

## egress-engine.sh, the engine going away (G)

Twelve cases. The session in the box is the real Claude Code, not signed in, held at its first
screen in a pseudo-terminal by `lib/ptyhold.py`. A resumed session counts as open only when it
still runs five seconds after its Claude Code was counted in the box. The setup seeds one
conversation (a user turn and its answer) in the directory cleat derives for the box, so every
`cleat resume` (G04, G07, G09) opens it by its id with `claude --resume`. Without it the resume
passed `--continue`, Claude Code said "No conversation found to continue" and ended at once. In
a bottle Claude Code with nobody signed in opens the seeded conversation and shows its first
turn. The cage is made and removed by
`egress-real.sh` under a sandbox root of this script's own (`~/.cleat-e2e-engine`). About eight
minutes.

- **G01 to G05, a quit.** The session ends by itself with an exit line and no `Out of memory`.
  While Docker is down every cleat command says so and none says refused. After the reopen
  status says `Gateway stopped` and names its fix. The resume brings the gateway up first with
  no relay alarm and a deny saved while Docker was down is in force. An engine whose quit ends
  its machine before its containers leaves another shape: the daemon starts the gateway again
  alone. G03 names it and G04 then asks that the resume keeps that gateway. A launch while
  Docker is down, on an engine that is not cleat's to start, names the command that starts it.
  On an engine that is (Docker Desktop) cleat says it starts it, says `Docker ready` and resumes.
- **G06 and G07, the machine dies.** The daemon, every shim and every container process are
  killed and what a reboot empties is emptied. The session ends by itself, except on an engine
  whose driver says a crash leaves a session open: Docker Desktop stays up behind an error
  dialog of its own and holds the connection. Status says `Gateway orphaned` on every read,
  never healthy. The resume keeps the gateway the daemon started again.
- **G08 and G09, a halt in place of a sleep.** Every process of the engine is halted for two
  minutes (G08) and three times for 25 seconds with a quit and a reopen after them (G09). A
  halt is not a sleep: the clocks run on, open connections stay answered and no network goes
  away. G09 is a smoke test of a night's events and not a night.
- **G10 to G12.** A docker read that fails as a session starts no longer ends cleat with a
  shell error. A box stopped or killed from outside ends its session with code 137 and no
  `Out of memory`. A launch while a restarted gateway has not heard the relay yet waits for its
  beat and warns of nothing.

How the engine is taken away is a driver's business: a program that takes the verbs `state`,
`stop`, `crash`, `start`, `freeze <secs>` and `describe`. The default is `lib/engine-bottle.sh`,
for the Linux engine of a bottle. `lib/engine-desktop-mac.sh` is a second one for Docker
Desktop on a throwaway macOS runner. It was written on Linux and its header names what in it
was a guess and what the hosted macOS runner of CI then showed. It has run there only, never on
a person's Mac. Until 2026-12-08 it never stopped or started the engine there: it inherited the
HOME and the PATH of the cases, under which the docker CLI has no `desktop` command and `open`
and `osascript` are stand-ins that do nothing. Since that day G01 to G07 and G10 pass there.
It prints every command it runs for stop, crash and start (osascript, `docker
desktop stop`, `docker desktop restart`, `open`, the kill) with its status and the first twenty
lines it said. A failed verb names them in its last line. When the driver
cannot start the engine the script stops there: the cases left are marked as not run, the
driver's words are printed once and the run fails. `--check` says whether this engine may be
used and stops.

What it has not met in a passing run: Docker Desktop. Not the code its quit gives a session,
not the order it ends containers in, not its VM, not cleat starting it, not a real sleep. A
person met two of those on a Mac: the VM killed under an open session on 2026-12-01 and a clean
quit and reopen on 2026-12-03 (step 14 of `docs/egress-validation.md`). Item 6 of the short
list stays with a person until a macOS runner has run these cases green once. Item 7 stays
after that too: the runner's step leaves G08 out and a halt is not a sleep. The script is
written for bash 3.2 and BSD tools so that the Mac driver can run it.

`prove-engine-bites.sh` makes 18 breaks and checks each fails the case it was made for on the
line it was made for. About twenty minutes.

## egress-owned.sh, a daemon of its own (O)

Twenty cases, about four minutes once the images are there.

- **O01 to O08, a box of the last release.** The released CLI (v1.5.4, fetched by its pinned
  bytes and run unedited) makes a box from the image it pulls itself. This tree's CLI then
  launches it off a terminal with one line that names the box made from an older image and no
  question while no policy is saved, says it keeps its network when a policy is
  saved, refuses it off a terminal, asks its one question over the released image and over
  this tree's image, keeps the box on a no and recreates it caged on a yes. The released CLI
  on a caged box lists the gateway as a box and recreates the box uncaged.
- **O09 to O13 and O16 to O18, the idle sweep, really switched on.** The gateway of a stopped
  box is stopped. A gateway whose box is gone is removed with its volume and its rendered
  policy. A detached caged box is left alone inside the grace and stopped after it. A create in
  flight is left alone at both ends of its window. A box with Claude Code working in it is
  never stopped. A launch never sweeps its own box.
- **O14, the hooks escape.** Over an existing caged box: one recreate question, the claim void
  on every surface, a host hook that really runs on an event the caged box wrote.
- **O15** records what the engine reports as the source of a bind made through a symlink. It
  judges nothing.
- **O19 and O20, the check of a box's own image.** A box of the released image under this
  tree's image, on a terminal that answers yes: asked once, replaced by a box of this tree's
  image, its `[setup]` run again and the Claude home of the host still seen. A caged box made
  from an image one spec older (this tree's image with its label alone changed) comes back
  caged with one healthy gateway.

The terminal cases answer cleat's questions through `lib/ptyask.py`. The host side of these
cases is proven on GNU tools only. They also ran once under bash 3.2.57, which proves the shell
and not the tools. The cases move file times with Python where the manual step waits a minute.

What a run takes from the network: the first run on a new engine fetches the tag archive of
the last release from github.com (not when this tree is a checkout that has the tag, not with
`--released <dir>`), the released image and the gateway image from ghcr.io and the packages the
build of this tree's image wants. A later run asks github.com and ghcr.io nothing. Every run
asks example.com and example.org from inside its boxes.

`prove-owned-bites.sh` makes 34 breaks for nineteen of the cases (O15 has none). About twelve
minutes. `--check` says whether every break still applies and needs no engine.

## egress-claude.sh, Claude Code with nobody signed in (C)

Twenty-seven cases, twenty-two of which run without a key, about two minutes. It needs python3 and no
login. It makes its cage through `egress-real.sh` under `~/.cleat-e2e-claude`, under the core
pack alone: Claude Code's own five hosts, the `5 hosts, 1 pack` of the release gate. A case
that needs one host more says which.

Three ways in:

- **A made-up key.** Claude Code is given an API key that opens nothing. Its API answers 401.
  A 401 is an answer: the request went through the relay, the gateway and TLS to the real host
  (C01, C02, C06).
- **A stand-in for the model.** `lib/fakemodel.py` runs inside the box on 127.0.0.1 and answers
  turn N with step N of a script, so the real Claude Code runs its real Bash and WebFetch tools
  in the real cage (C03, C04, C05, C08, C09, C11 to C15, C18, C19). It shows what happens between "the model
  asked for a tool" and "the tool ran in the box". It cannot show what a model would ask for.
- **A terminal.** `lib/ttydrive.py` runs cleat itself in a pseudo-terminal and types, so the
  session is opened and ended by cleat's own code and the report after it is cleat's own (C06
  to C14, C16 to C19).

A case ends `ok`, `FAIL`, `known`, `skip` (no API key) or `blind`: Claude Code was running and
the first words of its prompt never came. A blind case proved nothing, so the run is no PASS.
The cases wait for words of Claude Code's screen and the image does not pin Claude Code. The
last line names the Claude Code in the box and the one the cases were written against
(2.1.322). Read a blind or failed case against that before reading cleat. The merged tree met
2.1.323 and no case went blind.

No known gap since the rulings of 2026-11-27. C07 and C10 were known gaps until then, both
findings about the product: a session that asked for nothing ended with a denial report
(T2-1) and the Bypass Permissions warning came at every launch on a host whose settings lack
one key (T2-2). C07 now holds that such a session has no amber line and that the calls the
tools in the box make by themselves are named in a block of their own, each still a row of the
denial log. C10 holds that the second launch of a box goes straight to the prompt. Both held in
a bottle on 2026-11-28, on Claude Code 2.1.332: `PASS: 11 ok, 0 failed, 0 blind`, 0 known gaps,
5 skipped for want of a key.

C12 to C14 hold round S of v1.7.0 (2026-12-14): the claude of a session cleat opens carries
the id the host made and its transcript is named by it, the end prints `cleat resume two --id`
with it, after `/clear` it names the conversation the terminal moved to and each pasted command
opens its own conversation (read off the turn the stand-in is asked). A second resume of an
open conversation is refused with the other terminal's name. A session with no message prints
no command. C12 holds a session open in the background while it tries the second resume.

C18 holds round L of v1.7.0 (2026-12-15): after a `/clear` the agent starts `claude -p` in a Bash
turn. It inherits the variable that names the file of Cleat's hook and fires a start of its own.
The hook takes the first start only, so the end still names the conversation the terminal is in.
C19 holds the other side of it: a `/branch` moves the terminal into a new conversation and fires a
start with the source fork, which the hook takes, so the end names the branch.

C15 to C17 hold round K of v1.7.0 (2026-12-14): the CLAUDE.md box two reads carries the section
for Claude (its name, `cleat open --box two <port>`, the cage) before the box notes and before
`# Network access`. A request of `claude -p` to a second stand-in that keeps every body
carries its words. A session of cleat with `[claude] cleat-section = off` reads no section and
keeps the box notes. The box writes `.cleat.work/.gitignore` holding `*` in a work folder
Claude made. With the switch on again the section is back and a `.cleat.work` planted as a link
to a folder of the box is never written through.

**C20 to C24 have never run.** `CLEAT_E2E_ANTHROPIC_API_KEY=<key> ./test/e2e/egress-claude.sh
--only C20,C21,C22,C23,C24` would run the five cases that talk to the real model. What they
assert is a guess until a key is given once. That the key reaches no file and no log is proven
for a key the API refuses and not for one it takes. Run them once in a bottle and search the
sandbox for the key before trusting that.

Two directories stay under the home directory after a run and no teardown removes them:
`~/.cleat-e2e-claude` (a copy of the CLI and the logs of every run) and
`~/.cleat-e2e-claude-bites` (the outputs of the last bite run). In a bottle they go with the
bottle.

C25 to C27 hold the rm switch of v1.7.0. C25: `even-more-dangerous` from a `.cleat` a person
approved runs the five shapes of a dangerous rm unasked, under `claude -p` and in a session cleat
opens. C26: with the switch off neither the env block of the project settings nor a CLAUDE.md nor
a `.env` turns it on. C27 is a known gap (F12 of round F): with the switch off a
PermissionRequest hook of the project settings or a program named claude on the box's PATH still
answers the prompt.

`prove-claude-bites.sh` makes 37 breaks. About twenty minutes. `--check` needs no engine.

## egress-login.sh, a sign-in with no account (L)

Sixteen cases, about five minutes. Nobody signs in. No real credential is read, made
or sent. Three stand-ins under `lib/` make that possible:

| Stand-in | In place of | What it does |
|---|---|---|
| `fake-browser.sh` | `open` on the host | Never loads the page. It calls the loopback `redirect_uri` of the URL it was handed, with a made-up code, as a browser does last. One request, where a real browser opens more than one connection |
| `fake-claude.py` | Claude Code in the box, for `claude auth login` alone | Listens, hands the URL to `$BROWSER`, takes the callback and writes a placeholder credential with made-up values |
| `fake-curl.sh` | curl on the host | Answers the two questions cleat asks Anthropic about a login (whose it is, how much it has used) from a directory and sends nothing |

L01 alone uses the real Claude Code: its own sign-in, started in the caged box and taken as far
as it goes with a made-up code. That is one request to the real token endpoint for each
forward the host has, which the endpoint refuses. It fails on any host allowed for the sign-in
outside the core five.

The callback forward has two backends: python3 where the host has it, socat where it has not
(the maintainer's ruling of 2026-11-27). The python cases run on the host's own PATH, socat
included where the host has it, so they show that cleat takes python3 first. The socat cases
run cleat on a PATH that holds every program of the host's but python3 (the terminal helper is
started by its path). A case that asked for one forward FAILS when the proxy log names the
other, never passes and never skips. **A host with no socat, which is a stock Mac, cannot run
the socat forward.** A case that needs it prints `skip` and never `ok` and the last line counts
those apart. `--need-socat` turns such a run into `FAIL`, which is how `check.sh`, CI and a
release run start it. The same flag fails a run whose real sign-in (L01) was skipped for want
of a route to Anthropic.

Finding R02 (the forward handed the host's browser whatever the box answered the callback with)
is fixed on the python forward: L09 holds and carries no mark. The browser gets cleat's fixed
page. L10 keeps the mark R02 as a known gap by ruling: socat is the fallback of a host with no
python3 and a raw pipe in both directions, so there the box's answer still goes to the browser.
It prints `known` and FAILS if a forward other than socat ran.

L12 holds the mend of the blocker of the final review (2026-11-28). The box writes a `socket.py`,
a `subprocess.py`, a `selectors.py`, a `signal.py`, a `msvcrt.py` and a `_winapi.py` into its
`/workspace`, each of which would write a file beside itself if it ran. `cleat login` runs from
the project with the project on `PYTHONPATH` too, the way a tool that sets it for a directory
leaves it. Where the python3 of the host has its venv module the forward runs the python3 of a
venv outside the project whose site directory holds the `.pth` line an editable install writes,
which names the project (the case says which legs it ran). No such file may appear on the host
and the sign-in must end as L02 does. Its two bite rows take `-I` and `-S` out of the python
forward and must each end FAIL. What the case cannot show is a host tool that reads files of its working
directory, which is why the forward also runs from `/`: the unit tests hold that.

L13 to L16 hold a project's `[browser]` (round B of v1.7.1). The project's `.cleat` gets a
section and a person's yes: `cleat trust` in a pseudo-terminal with `y` typed at its question.
Then `cleat login`, whose stand-in Claude Code hands an authorize URL at the host the case names
(the plan key `host=`). Under a list a sign-in at the listed host and at `claude.com` opens on
the host, one at `github.com` does not and the end of the login names the `origin` line to add.
L13 also puts a host of the user's own in the global `[browser]` first (`cleat browser allow`):
under the list it does not open either, so the list is shown to replace the user's own hosts
too. The case puts the global config back as it was.
Under `allow = yes` one at a public host opens, one at `localhost` does not. Under `allow = no`
nothing opens. With the record of the yes taken out of the store the list is not in force:
the next `cleat trust` asks about it again, a person says no, then `claude.com` opens and the
listed host does not. A box of another project at the same time is not
a case here: it needs a second caged box, which this script's guard (its own two containers)
does not allow. It is held at unit level alone, by the test of two real watchers of two
projects in `browser_bridge.bats`. Each case removes its `.cleat` and its approval.

What a run leaves under the home directory: `~/.cleat-e2e-login` (the logs of every run and
the copy of the CLI) and, after the bite script, `~/.cleat-e2e-login-bites`. No teardown
removes them. In a bottle they go with the bottle.

`prove-login-bites.sh` makes 32 rows, two of them in the stand-in Claude Code and not in the
CLI. Two put the relay of the box's answer back into the python forward (whole or for a
redirect alone), one puts socat first again, one starts python3 without `-I` and one without
`-S`: each must end FAIL. Seven break a project's `[browser]`: a list that adds the built-in
hosts, adds the user's own or drops Anthropic's own, `allow = yes` that opens a local host or
reads as the default, `allow = no` that opens and a copy whose record of a yes is not read.
About fifteen minutes.
`--check` needs no engine.

## open-owned.sh, cleat open on a daemon of its own (OP)

Eight cases of `cleat open` on a real engine. A session of a box is `cleat shell` held open in a
pseudo-terminal of the script (`lib/ptyhold.py`): Claude Code has no login in a bottle. Where a
case is about what the next command says of a forward that ended unseen, the session is the marker
of a live process of the script, as `test/integration/open.bats` does. The box image is
`cleat-mtval`, the harness's name, built from this tree's `docker/` unless one with this tree's
labels is there (`bottle.sh seed` copies one in). The copy of the CLI is pointed at it, so cleat
never pulls or builds an image. OP01 is a caged box, so it wants `--assume-validated` in a bottle
and fetches the gateway image from ghcr.io the first time. OP03 and OP04 take the engine away with
`lib/engine-bottle.sh`. In a bottle it stops dockerd and freezes the cgroup of the containers. On a
host whose dockerd is a unit of systemd (a hosted runner) it stops and starts `docker.socket` and
`docker.service` together, so that no question starts the daemon again. It cannot freeze there: the
cgroup of the cgroupfs driver is missing and the freeze ends with status 3. A case this host
cannot make prints `-` and `not run:` with the reason. It is counted apart in the last line, never
as ok and never as failed: OP03 when the engine answers again before or at the next command, OP04
when the freeze says it cannot. `prove-open-bites.sh` counts a break whose case was not run as not
run on this host, never as a bite. Every case ends its stand-in session when it returns, whatever
path it leaves by. Before each case `run_case` ends a session an earlier case left behind.

- **OP01** a caged box serves a page through `cleat open`: the body is the one written in the box
  and the amber line says the page runs outside the cage (I-1).
- **OP02** `docker stop` of the box from outside: the forward ends within its bound, `docker start`
  brings none back, the next `cleat status` says `ended: the box stopped.` once (L-4, L-8).
- **OP03** the engine stops under a live forward: the forward ends and the next command says
  `ended: Docker went away.` (L-4).
- **OP04** the engine frozen (`engine-bottle.sh freeze`) under a new connection: the client is
  reset within the handshake bound, the forward is still there when the engine goes on and serves
  again (A1-52).
- **OP05** 1000 connections with 50 streams let go in the middle and 50 half-closing clients: no
  docker client of the forward on the host and no in-box half in the box, counted two seconds after
  the half-close grace ran out (R-7, A1-53). The counts at the end of the kill grace are printed too.
- **OP06** a session ends while another runs: the forward stays. The last one ends: it closes and
  its terminal says `Closed ... with the session.` (L-3, L-9).
- **OP07** two ports a person approved in `.cleat` come up as a session starts, at the printed
  addresses, a page answers on each and both go with the last session (B-41).
- **OP08** in a caged box a port of `.cleat` comes up and serves its page. One that cannot costs
  one amber line and no session (B-41).

`prove-open-bites.sh` makes 11 breaks, one or more for each case. `--check` says whether every break
still applies and needs no engine.

Where it has run: in one bottle on Linux arm64 (Docker 29.10.0), on 2026-12-09, through
`bottle.sh run` after `bottle.sh seed` of `cleat-mtval`. Six of six ok in 107 s on the second
run (the first failed OP06 for a fault of the script, mended since). The bite script caught all 7
breaks. Two of its numbers say why the bounds are there. With the handshake bound taken out the
client of a frozen engine waited 25.8 s and got its answer only after the thaw. With the
half-close grace at an hour 50 in-box halves were left in the box after 50 streams were let go.
It has not run on a Mac or in CI.

## bsd-leg.sh, bash 3.2 and BSD tools without a Mac (B)

It answers one question before anything is pushed: is there a GNU-only form in what a Mac will
run? It builds an image under `lib/bsd-userland/` (Chimera Linux: FreeBSD's sed, stat, date,
mktemp, wc, grep, find, tr and xargs, the one true awk, bsdtar and tmux, with bash 3.2.57 built
from source and the tools a Mac lacks removed), copies the tree in and runs the tests there.

| Set | Cases | Time | What |
|---|---|---|---|
| Quick (default) | B01 B02 B03 B10 B11 B12 B13 | about six minutes, two more when the image is built first | The userland's own facts, three planted GNU-only lines that must fail, the egress unit files, the smoke tests and the terminal tests |
| `--full` adds | B20 B30 B31 | about half an hour in all | The rest of the unit suite, `egress-real.sh` and `prove-bites.sh` |

What a green run says: nothing the tests ran needed a flag a BSD tool refuses, an unpadded
count from `wc`, a tool a Mac lacks or a bash newer than 3.2. What it cannot say, because the
leg is not a Mac: the kernel is Linux, so every `_is_macos` branch stays dark. The file system
tells `File` from `file`. The regex library takes `\+` and `\|`, which Apple's sed does not.
FreeBSD's tools are newer than Apple's and take more (`date +%N`, `find -printf`). The first
Mac run stays necessary. This leg makes it shorter.

What fails there for a reason a Mac does not have is listed, one line each with its reason, in
`lib/bsd-userland/known-noise.txt`: nine tests in two classes. Such a test is reported as known
and never fails the run. A skip that file does not list fails the run. `--check` compares that
list and the planted lines with the tree and needs no engine. The unit suite runs it.

Where it stands on the merged tree. The quick set passed once: `PASS: 7 ok, 0 failed, 3 tests
known as noise`, 391 s. After that B13 was changed to run both terminal files and passed by
itself (53 tests). B02, B03 and B10 to B12 have not run in the image as it is now. B20 ran once
and found two tests that took a Linux kernel to mean GNU tools. Both were repaired and passed
by themselves in the leg's image. On 2026-12-23 B20 ran whole and 304 tests were red, five of
them on the noise list. 288 had one cause, now mended: no approval of a project config could be
written where `stat` gives no birth time in a form Cleat knew. The mended tree has not run there
yet and B20 stays red until the other causes are worked off. B30 and B31 last ran on the track's
own branch, before the merge: 72 ok, 0 failed and 3 known gaps of 75 cases, then 6 of 6 broken
copies caught. So the full set has never ended in PASS in one run: its one whole run, on the
track's branch, failed in B30 on E40 before that case's repair. It has only been built on arm64.

## The helpers in lib

Three small programs give a case a pseudo-terminal. (A fourth, of the sign-in track, was
dropped for `ptyhold.py`.) None of them rebuilds a screen. `test/pty/ptydrive.py` is the tool
for a screen that is read cell by cell and it stops on bytes it does not model, which a live
Claude Code session writes by the thousand.

| Helper | What it is for | Used by |
|---|---|---|
| `ptyhold.py` | Holds one command in a pseudo-terminal and keeps every byte it printed, while something else ends it, such as the engine going away. It presses a key only when the case writes one to a named pipe | `egress-engine.sh`, `egress-login.sh` |
| `ptyask.py` | Runs one command in a pseudo-terminal and answers what it asks: `--answer TEXT=REPLY` types a reply when a text shows. It can also run a command or hang the terminal up at a text | `egress-owned.sh` |
| `ttydrive.py` | Drives a full-screen program that is not Cleat's own, which means Claude Code, step by step: wait for words, type, press keys. It keeps the words with the escape sequences taken out and can hide a secret from every file it writes | `egress-claude.sh` |

The rest:

| File | What it is |
|---|---|
| `probe.py` | The adversary's tool of `egress-real.sh`. It runs inside the caged box as box root and never on the host |
| `engine-bottle.sh` | The driver that takes the engine of a bottle away: `stop`, `crash`, `start`, `freeze <secs>`, `state`, `describe`. Linux only |
| `engine-desktop-mac.sh` | The same six verbs for Docker Desktop on a throwaway macOS runner. Run once on a runner, where stop and the start after a crash failed. Every command it runs is printed with its status and words. It refuses without the owned-engine file and while the engine holds a container its caller did not name |
| `fakemodel.py` | The scripted stand-in for the model, inside the box |
| `fake-browser.sh`, `fake-claude.py`, `fake-curl.sh` | The three stand-ins of the sign-in cases |
| `portlint.py` | Fails the suite on a form a Mac lacks in the scripts a Mac run executes. A script that runs on Linux only says so with the header line `# portlint: linux-only, <why>` |
| `checkbites.py` | Proves the tests of `check.sh` and its neighbours bite |
| `bsd-userland/` | The image of the BSD leg: its `Dockerfile`, the build of bash 3.2.57, a `locale` command and `known-noise.txt` |

The unit suite tests the parts of all this that need no engine: `test/unit/e2e_bottle.bats`
(23 tests), `e2e_check.bats` (140), `e2e_claude.bats` (45), `e2e_login.bats` (35),
`e2e_owned.bats` (8) and `e2e_bsd_leg.bats` (12).

## macOS

Every script here but the three marked Linux only (`ci-legs.sh`, `lib/engine-bottle.sh`,
`lib/probe.py`) is written for bash 3.2 and BSD coreutils. `lib/portlint.py` holds them to that
by rules and the BSD leg runs most of them under bash 3.2.57 with FreeBSD's tools.

**What ran on macOS itself.** The quick check twice: on 2026-11-22 (four tests failed, mended
since) and on 2026-12-01 (PASS, every layer ok). `egress-real.sh` on the Docker Desktop of a Mac
on 2026-12-01 and on 2026-12-03, each time 76 ok, 0 failed and the 4 known gaps, with the engine
read as `desktop-macos` and nothing of the copy edited but the image name. The same harness,
`prove-bites.sh`, `host-facts.sh`, the integration file's allowing branch and the engine cases
on the macOS Intel runner of CI (see CI). So the Docker endpoint pin, the engine reading as
`desktop-macos`, `cleat start` on a Mac with no terminal and with the Keychain stand-in in place
and the socket's owner of a Mac (E03 and E77 with the Mac's own uid, 501) have all met a Mac. A
stop and start keeps the same container there too: E62, E64, E71 and E79 were ok on the Mac on
2026-12-03. These cases once passed a recreate as a run from inside a box and so hid a fault of
the product: Docker Desktop reports most bind sources of a stopped caged box under `/host_mnt`
and cleat read them as gone. cleat reads both forms now. A recreate at such a start fails the
case and prints the mounts Docker reported before it.

What that leaves unproven:

- The BSD forms of `sed`, `awk`, `diff`, `date`, `find`, `cut` and `mktemp` as Apple ships
  them, in the scripts that have not run on a Mac: `egress-owned.sh`, `egress-claude.sh`,
  `egress-login.sh` and `bsd-leg.sh`, with `egress-engine.sh` past the point where the driver
  fails on the runner.
- `check.sh --full`, `check.sh --native` and `host-facts.sh` with the daemon asked, started from a
  Mac shell against Docker Desktop. None of them is on record as run there.
- Python: the terminal helpers use the standard library of Python 3.9 and later. They have run
  on Linux and, in the quick checks, under Python 3.14 on the Mac. No older Python has run them
  on macOS.

Item 1 of the short list in `COVERAGE.md` is the harness on the Mac at a release.

## CI

The job `integration (colima, macos intel)` has two steps of the same kind after its integration
step. `Claude folder of a box on Colima` runs that case alone. `What a folder mask does on this
engine's share (measured, gates nothing)` prints what a box reads where a folder is bound over a folder
of the share. It holds for Colima on that runner and for the mount type it prints.

`.github/workflows/test.yml` has two jobs for this directory. Both are advisory and both have
run in every CI run of the release branch from the second on.

- `e2e-egress-macos` installs Docker Desktop on a macOS Intel runner, checks that the engine
  reads as `desktop-macos`, then runs the harness with nothing patched, `prove-bites.sh`,
  `host-facts.sh` and the integration file's allowing branch. Its last step writes the
  owned-engine file on that throwaway runner and runs G01 to G07 and G10 of `egress-engine.sh`
  with the Docker Desktop driver. Until 2026-12-08 the job was red there for faults of the test
  tree that only this runner showed. E84 failed in its own setup ("a fork still worked, so the
  hold proves nothing"): it timed its hold from the start of the program that fills the box,
  which takes half a minute on that engine. G01 to G06 ran a driver that had inherited the HOME
  and the PATH of the cases. In the sixth run the harness read 76 ok of 80 there, with E84 the
  one failure and 3 known gaps. On that day both were mended and E84 and the eight lifecycle
  cases passed on the runner. E84 had passed on the Docker Desktop of a Mac and on Linux before.
  No leg of CI holds a box of the release before. The steps for one are done by hand at the Mac sitting
  (`COVERAGE.md`, "The box's own Claude folder on a Mac").
  The step `Claude folder of a box on Docker Desktop` runs `test/integration/claude_home.bats`
  there: one box on the real share, which must find none of the host's files, before and after a
  stop and a start. **The tag waits for that step.** The job carries `continue-on-error`,
  so the run is green when the step is red. Read the step by its name in the run of the commit to
  be tagged. It must print `success` once: nothing printed or `skipped` is no pass. The answer
  comes 20 jobs at a time, since 100 at a time gave an error of the API:

  ```bash
  gh api --paginate 'repos/cleatdev/cleat/actions/runs/<run id>/jobs?per_page=20' \
    --jq '.jobs[] | select(.name | startswith("egress e2e (macos intel")) | .steps[]
      | select(.name == "Claude folder of a box on Docker Desktop") | .conclusion'
  ```
- `e2e-egress-linux` runs the harness and `prove-bites.sh` on the Linux runner's own daemon
  with `--assume-validated`. Then it writes the owned-engine file and runs the owned, Claude
  and sign-in cases through `check.sh --full --native`, three layers of the quick check in a
  bottle (lint, real, facts) and the engine cases in that bottle. It installs socat before the
  sign-in step. It has been green from the fourth run on. The Claude step should stay advisory
  for as long as the image does not pin Claude Code: a new Claude Code can turn it red or blind
  with no change in the repository. Its last step prints the case log of every failed case of
  the engine, owned, Claude and sign-in layers whole, each line cut at 260 columns, found by its
  `.fail` file: the engine's in `engine-evidence/` that `check.sh` copies out of the bottle, the
  others under the runner's home. It prints "no failed case left a log" when there is none and
  never fails the job (added 2026-12-08, after G09 failed once with its evidence in the bottle).

The suite legs install tmux, which the screen tests need. The maintainer ruled on 2026-11-29
that this project may run Docker Desktop in CI under its free terms.
