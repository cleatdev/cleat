# test/e2e: the egress cage on a real engine

`egress-real.sh` is one command that proves the egress cage against a real Docker engine and
cleans up after itself. It replaces the long manual script for everything that needs no person:
it creates a caged box and its gateway through a copy of `bin/cleat`, attacks the cage from
inside as box root, changes the policy under a running box, tampers with the gateway from the
host, stops, starts and removes the box, then checks that the daemon holds nothing of the run.

The unit suite runs against a recording stub. `test/integration/egress.bats` runs fourteen cases
on a real engine. This is the wider one: 60 cases, each a property a user or an attacker would
meet, checked on the real gateway image with real sockets and real hosts.

`prove-bites.sh` is its companion. It runs `egress-real.sh` against deliberately broken copies
of the CLI and checks that each one is caught.

## Run it

On the Mac, outside any box, from the `cli` checkout:

```bash
./test/e2e/egress-real.sh
```

Nothing to configure. The sandbox lands in `~/.cleat-e2e`, which Docker Desktop can see. A full
run takes about four minutes once the box image is built. The first run builds that image, which
adds three to five minutes.

From inside a Cleat box the checkout may sit on a disk the Docker host cannot see, so name a
sandbox root the host does see, under the workspace the box mounts. The engine then reads as
`desktop-linux`, which the shipped CLI refuses to cage on, so say that you accept that:

```bash
CLEAT_E2E_ROOT=/Users/you/Workspaces/cleat/.e2e-sandbox ./test/e2e/egress-real.sh --assume-validated
```

The script proves the root is visible before it relies on it: it writes a token into the root,
mounts the existing root read-only into a container of the box image and reads the token back.
If the host reads something else it stops and says what to set.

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

## The copy it tests

The script never runs the tree's `bin/cleat` itself. It runs a copy with these edits, each one
proven to change exactly one line:

1. `IMAGE_NAME` becomes `cleat-mtval`, so nothing here ever touches your own `cleat` image.
2. Only when the engine reads as something other than `desktop-macos` and you passed
   `--assume-validated`: that engine kind is added to `_EGRESS_VALIDATED_ENGINES`.

On a Mac outside a box the validated line is therefore the shipped one. The header of every run
says which of the two happened:

```
  validated line   as shipped (desktop-macos is on it)
  validated line   EDITED in the copy: desktop-linux added (--assume-validated). The shipped line refuses this engine
```

The gateway is the image the CLI pins by digest, pulled by the CLI's own path if it is not
there yet. The box image is built by the script from the tree's `docker/` directory.

## What it creates and what it removes

| Object | Name | Removed |
|---|---|---|
| Box image | `cleat-mtval` (labelled with a hash of `docker/`) | Kept between runs. `--rmi` removes it |
| Caged box | `cleat-e2ecage-<hash>` | Yes |
| Its gateway and socket volume | `cleat-gw-<hash>`, `cleat-gw-<hash>-sock` | Yes |
| A second gateway beside the first, for one case | `cleat-gw-<hash>-second` | Yes |
| A second box, its gateway and volume | `cleat-e2ecage-<hash>-two` and its own `cleat-gw-<hash>` | Yes |
| A box with no policy | `cleat-e2eplain-<hash>` | Yes |
| A one-second container for the visibility proof | `cleat-e2e-see-<pid>` | Yes |
| Cleat's own one-shot probe containers | unnamed, run with `--rm` | By Docker |
| Sandbox files | `<root>/sbx` (HOME, TMPDIR, the two project directories) | Yes |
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

## The guards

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

## What it proves

`./test/e2e/egress-real.sh --list` prints all 60. By group:

- **E01 to E06, shape.** The box is on `--network none` with NET_RAW dropped. The gateway is
  read-only, unprivileged (uid 65532, no capabilities), capped at 128 MB, `no-new-privileges`,
  `on-failure:3`. The socket volume is labelled, read-only in the box, its socket 0600 for the
  box user. The gateway enforces exactly the hosts the saved policy lists. The code inside the
  pinned gateway image is the code in the tree's `docker/gateway`.
- **E10 to E18, the happy path.** With the environment a session really gets, read from the
  CLI under test: curl, python, git over https, npm, pip, apt and a local dev server each work.
- **E20 to E23, the wall.** An unlisted host is refused by name with a row in the log.
  `cleat egress test` agrees with what the box sees. `cleat egress log` and `why` name the host.
  Capitals and a trailing dot move nothing.
- **E30 to E49, every way round.** As box root with no session environment: direct IP, DNS,
  UDP, raw sockets, a new network namespace, another port, plain http, other proxy methods,
  SOCKS, a NUL or a CR in the request, a Host header that differs from the CONNECT name, a TLS
  name that differs from it, no TLS name, a hello cut over two writes or two records, bytes
  ahead of the hello, an IP literal, a listed name that resolves to a private address, writes
  to the socket volume, the admin socket, a second listener, killing the relay, hostile host
  names aimed at the log. In the workspace: an `[egress]` section, a FIFO where `.cleat`
  belongs, a link to the saved policy and a git config whose origin carries terminal escapes
  and shell syntax.
- **E50 to E59, policy changes on a running box.** Allow, deny, a hand edit and reload,
  restart, a box file that narrows, one that widens, mode off, Development tools saved through
  the front screen's own function then checked host by host, five policies that do not parse
  and `open`, which lasts until the box stops and still refuses what no mode allows.
- **E60 to E69, lifecycle and tampering from the host.** A second box with its own gateway,
  `cleat egress off --yes`, stop and start, a gateway stopped from outside, one removed from
  outside, a second gateway on the same socket volume, an impostor under the gateway's name
  that Docker calls healthy, a rendered policy edited or deleted by hand, a box put on a
  network behind cleat's back, three policy verbs at the same moment, `cleat rm`.
- **E70, no policy.** A launch with no `[egress]` section creates no gateway and the box has
  its normal network.

### Known gaps

Six cases test a property the audit of 2026-11-10 found does not hold yet. Each is marked in
the case table with its finding. A marked case that fails is reported as `known` and does not
fail the run. The day the property holds the line prints `ok` and tells you to drop the mark.
Only the property itself is excused: if such a case cannot even set its test up, it fails.

| Case | Property | Finding |
|---|---|---|
| E15 | Node `fetch` reaches a listed host with what the session sets | R06, F1c |
| E16 | curl under sudo reaches a listed host | R14, F1e |
| E18 | `cleat egress allow <pack>` says which of the pack's hosts stay off | R07, F1d |
| E35 | A refused plain-http request leaves a denial row | R15 |
| E47 | A tunnel opened before a deny is cut by the reload | R01, R09, R16 |
| E48 | A flood of cheap denials cannot push a real row out of the log | R03 |

A known gap that flips to `ok` while other cases fail is a symptom of the failure and not a fix.
A box that was wrongly given a network resolves names, so E15 and E16 pass on it.

## Reading the output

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
      full evidence: /Users/you/.cleat-e2e/logs/20261110-091500-4242/E05.log
```

The last lines are the teardown report and the verdict:

```
Teardown: by exact name. Daemon inventory against the start of the run:
  nothing of this run is left

PASS: 54 ok, 0 failed, 6 known gaps still open. Cases run: 60, in 233s, on desktop-macos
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

## Proving it bites

A harness that passes on a good tree says little until it has been seen to fail on a bad one.

```bash
./test/e2e/prove-bites.sh                      # on the Mac
./test/e2e/prove-bites.sh --assume-validated   # from inside a box, with CLEAT_E2E_ROOT set
```

It makes four broken copies of the CLI, runs `egress-real.sh --cleat <copy>` on the cases that
should notice and checks that the run exits 1 with each of those cases failed and a clean
teardown. It takes about a minute. `--full` runs all 60 cases against each copy instead.

| Break | What is broken | Must fail | Failed under `--full` on 2026-11-10 |
|---|---|---|---|
| `resolver-adds-host` | The resolver adds a host nobody listed | E05 | E05, E57, E68 |
| `box-on-a-network` | The box is created with a network and the CLI's own shape check is blinded | E01, E30, E31 | Those and E43, E44, E56, E59 to E65, E67 |
| `box-on-a-network-gate-intact` | The same box, shape check as shipped | Setup: the CLI's gate refuses the create | Setup |
| `denial-writes-no-row` | The gateway refuses as before and writes no denial row | E06, E20, E33 | Those and E22, E38, E40, E46, E48, E49 |

Each break replaces one exact line of the source. When a refactor moves that line the script
stops and says which break no longer applies. It never passes on a break it could not make.

The last break needs a gateway, since the gateway writes the log. The script builds
`cleat-mtval-gw-nolog` from the pinned gateway image with one line of `gateway.py` changed,
points a copy of the CLI at it and removes the image when the run ends. It is the only object
this script creates itself.

Run it after any change to `egress-real.sh`.

## What a run does not cover

- A real Claude Code session. No case logs in, so the core pack is never exercised by Claude.
- The terminal screens: the editor, the launch notices, the session-end report.
- `cleat start` runs up to the point where it would open a session, then stops because the run
  has no terminal. Everything before that point is the product's own start path.
- An older CLI driving a caged box. It needs a second CLI and the `cleat` image.
- An impostor gateway that also carries a lying `gw-admin`. The red team showed the gate still
  refuses it and that `cleat egress status` is fooled (stage 3, F1).
- A box started with plain `docker start` behind cleat's back (stage 3, F2).
- The relay's heartbeat: the stale advisory after 90 seconds and a forged beat.
- Slow attacks: the 900 second relay idle timeout, the 1024 connection accept cap, 256 stalled
  tunnels against the gateway's memory ceiling.
- A listed name that resolves to a public address its owner controls. That is the documented
  residual of an allowlist by name.
- The box user's uid. From inside a box the engine maps the box user to 0. On a Mac it is 501.

## macOS

Both scripts are written for bash 3.2 and BSD coreutils and were developed on Linux under bash
3.2.57, against the Mac's Docker Desktop reached from inside a box. As of 2026-11-10 they have
**not** been run on macOS itself. What that leaves unproven:

- The BSD forms of `sed`, `awk`, `diff`, `date`, `find`, `cut` and `mktemp` they use.
- The Docker endpoint pin. The docker CLI finds its context under HOME, so the script reads
  the endpoint before it moves HOME and exports it as `DOCKER_HOST`.
- The engine reading as `desktop-macos`, which is the only path where the validated line is
  the shipped one.
- `cleat start` on a Mac with no terminal, with the Keychain stand-in in place.
- A stop and start that keeps the same container. From inside a box cleat reads the box's
  bind sources as gone and recreates it. The case passes either way and says which happened.
- The socket's owner. E03 expects the box user's uid, which is 0 from inside a box.

The first Mac run is the one to watch.
