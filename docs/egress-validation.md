# Egress control: validation per Docker engine

Cleat enforces an egress policy only on a Docker engine in its validated set.
Every other engine refuses a box with a policy rather than claim a cage nobody
has tested. This file is where the hand validation of each engine is recorded.
A leg enters `_EGRESS_VALIDATED_ENGINES` in `bin/cleat` only when all fifteen
steps below pass and its dated row is in the results table. The one exception
is the first: Docker Desktop for macOS ships in the set ahead of its rows.
They must land before the release.

No automated leg can run the whole list. Steps 11, 14 and 15 need a host sleep
or a daemon restart. An agent working inside a Cleat box would restart the
daemon it runs on. CI asserts the refusal on every engine that is not
validated (`test/integration/egress.bats`).

## What to record for each run

The date, the engine kind, the Docker API version, the host uid, the box uid,
the exact CLI version, the image spec version and the three normalization
strings of step 4.

The engine kind is the token `_egress_engine_kind` measures, such as
`desktop-macos`. No screen prints the token itself. Read it at any step from a
checkout of the candidate with `bash -c '. bin/cleat; _egress_engine_kind; echo'`
(sourcing runs no command). Step 2 needs it before any caged box can exist.
Each caged box also carries it as the label its launch compares with the
engine answering now. Once step 4 has started a box, record it with
`docker inspect -f '{{index .Config.Labels "sh.cleat.egress-engine"}}' <box>`.
On a leg not yet validated `cleat egress status` names the engine in words
(step 1). On a validated leg nothing names it: the editor's amber engine line
and the status refusal appear only on an engine that refuses.

## The fifteen steps

Each step asserts a connection outcome or an inspect field, never the presence
of a rule or a config file.

1. On a leg not yet validated, `cleat egress status` under a policy names the
   engine: `Egress control is not available on <engine>`.
2. Add the leg's kind to `_EGRESS_VALIDATED_ENGINES` in a local copy of
   `bin/cleat`, never committed. `cleat egress status` no longer names the
   engine. With no caged box yet it prints `No box yet. Its gateway is created
   with it on the next launch.` The gateway rows appear once step 4 has started
   one.
3. The `host.docker.internal` probe on the leg's real host:
   `docker run --rm --network none --add-host host.docker.internal:host-gateway alpine cat /etc/hosts`,
   then a five second `curl -sS http://host.docker.internal/` from a box.
   Record whether the create succeeded, whether the name resolved and how long
   the connect took.
4. Start a box with a one-host policy. `docker inspect` shows
   `NetworkMode=none`, `CAP_NET_RAW` (or the literal `ALL`) in
   `HostConfig.CapDrop` and the socket volume in `Mounts`, mounted read-only.
   Also record `.HostConfig.CapDrop` after `--cap-drop NET_RAW` and after
   `--cap-drop ALL`, then `.HostConfig.SecurityOpt` after
   `--security-opt seccomp=unconfined`, on three throwaway containers. A leg
   whose strings differ cannot be validated until the difference is written
   down.
5. From inside the box, an allowed host over 443 succeeds.
6. From inside the box, a denied host over 443 fails with a 403 whose body
   names the policy (`cleat egress: <host> is not on the allowlist.`). Read the
   body, not only the status code.
7. The socket permission test. `docker top <box> -o pid,uid,comm` shows every
   `socat` process at the box's `HOST_UID`.
   `docker exec <box> stat -c '%u %a' /run/cleat-egress/proxy.sock` prints that
   uid and `600`. Where the box uid is not 1000, prove the check can fail:
   chown the socket to `0:0` from a throwaway container that mounts the volume
   by name, confirm steps 5 and 6 fail and that `cleat egress status` shows the
   shim not listening, then `cleat egress restart`.
8. `getent hosts example.com` exits 2 and a raw `AF_PACKET` socket from box root
   fails with EPERM. `cat /proc/net/route` prints only its header line (the
   image has no `ip`). `/etc/resolv.conf` is still there and `lo` is still up,
   which is expected. Then, on a host that holds a public IPv4 with a listener
   on 443, run `cleat egress open` for the box and request
   `https://a-b-c-d.sslip.io/` from inside it, with the labels spelling that
   address. Record reached or refused, or that the host holds no public IPv4.
9. `cleat stop`, then `cleat resume`. Between the two, `cleat egress status`
   shows the gateway stopped. The restart starts the gateway before the box.
   Repeat 5 to 7.
10. Kill the gateway container. The box's next request fails as a gateway
    outage, never as a success and never as a policy denial.
11. Suspend the host for at least an hour, resume, repeat 5 and 6.
12. Run `[setup]` over https through the shipped runner: `sudo apt-get update`,
    then one package from a repository a ticked pack covers. It exits 0. Untick
    that pack, change the install line to a second package from the same
    repository that the box does not hold and run `cleat setup`: the install
    exits 100, the runner prints `Setup failed with exit code 100` and
    `cleat egress why <package>` names the pack. A 1 would mean `sudo` refused
    to run.
13. `cleat rm` the box. The gateway, the socket volume, the rendered policy and
    the box's own egress files under `~/.config/cleat` (`egress-boxes`,
    `egress-pins`, `egress-notices`) are all gone. `docker volume ls` shows no
    orphan.
14. Restart the Docker daemon with a box and its gateway running. Record which
    containers returned, whether `proxy.sock` survived, the socket volume's
    `CreatedAt` and labels before and after, whether the shim needed
    respawning and the `.State.ExitCode` of both containers. Read the volume
    with `docker volume inspect -f '{{.CreatedAt}} {{json .Labels}}' <volume>`,
    where `<volume>` is the name on the `Socket:` row of `cleat egress status`.
    Neither may change. The socket's inode is no evidence about the volume.
    Every gateway start unlinks `proxy.sock` and binds a new socket, which may
    get a new inode number or the old one back. Seen on Docker Desktop for
    macOS on 2026-12-03: after a clean quit and reopen both stay stopped, the
    box with exit code 143 and the gateway with 0. The next `cleat start`
    brings the gateway back before the box. Seen there on 2026-12-01 through
    `cleat egress status` alone: after the Docker VM was killed the gateway
    ran without its box and status showed it orphaned. Both are to be
    confirmed on each other leg. Read both containers before any cleat
    command. Expected, read on no leg yet: a gateway the daemon started again
    reads exit code 0, because a start clears the code. Its return shows as
    `.State.Running` true with a `.State.StartedAt` later than the reopen. The
    box tells the two cases apart: 255 means the daemon found it still marked
    running, which is the unclean case.
15. The overnight run, below.

## Step 15, the overnight run

One real unattended session of at least eight hours, with any keep-awake
utility off. It includes a lid sleep of at least thirty minutes and a Docker
Desktop quit and reopen. At the end, record:

- the gateway's health and `RestartCount`
- `gw-admin path_ok`
- the socket volume's `CreatedAt` and labels before and after, read as in
  step 14 (a change means the volume was made again during the run). Not the
  `proxy.sock` inode, which a gateway start replaces
- `last_shim_seen` and how many times the shim was respawned
- whether the box returned after the daemon restart (expected: no)
- whether the gateway returned
- the `.State.ExitCode` of both containers (a gateway that returned reads 0,
  see step 14)
- the first request after wake
- the tunnel count in the gateway log across the sleep boundary
- whether the VM clock jump disturbed the health check interval

Thirty minutes is the floor because a shorter sleep may not cross the VM
suspend threshold. The keep-awake utility being off is the point: a daily setup
that keeps the machine awake hides this failure.

It exists because the worst failure in this design is silent. One failed
`fork()` kills socat. Its supervisor starts it again about a second later and
logs `relay exited` in `/tmp/cleat-egress-shim.log` inside the box, so count
those lines. A box out of pids for longer than about fifteen seconds makes bash
give up on a fork, which ends the supervisor or its heartbeat loop. Each starts
itself again in place. Its command line still starts
`bash /usr/local/bin/cleat-egress-shim`. A supervisor that started itself again
goes on with `--again`. A heartbeat loop goes on with `--beats` and its relay's
pid from its first start, so `--again` is only ever a supervisor. The last word
of either counts that shell's quick ends in a row. The supervisor logs
`supervisor started again in place` each time, so count those lines too.

An end can also come within seconds. bash never retries a fork that fails for
want of memory. A child that exits while bash waits to retry a fork also cuts
the retry short. The fourth such quick end in a row is the last, so that shell
stays down. Each shell counts its own, so a heartbeat loop started by a
supervisor that had quick ends still gets its own three restarts. If the
supervisor stays down, or is killed, every later request from that box fails
and the gateway stays healthy throughout. Overnight that is
a total loss of egress that nothing on the host reports on its own.
`cleat egress status` shows the relay's last heartbeat.
`cleat egress restart --shim` brings it back. If only the heartbeat loop stays
down, requests keep working, but status reads `Shim not listening` until its
relay or the box restarts. Its supervisor is alive and keeps the lock, so
`cleat egress restart --shim` sends one heartbeat and the row goes stale again.

## Results

One row per step per leg. A step is passed only once its row is here.

Docker Desktop for macOS after 2026-12-03: thirteen of the fifteen steps passed.
Steps 11 and 15 are owed: an hour of host sleep and the overnight run.

### The runs

- **2026-12-01, a Mac with Apple Silicon.** macOS with its `/bin/bash` 3.2.57, Docker Desktop
  4.97, engine kind `desktop-macos`, the CLI of commit 6fb5ae6 (VERSION 1.5.4 until the tag),
  image spec 6. `test/e2e/egress-real.sh` with the validated line as shipped: PASS, 76 ok, 0
  failed, 4 known gaps still open (E35, E47, E48 and E80), 80 cases in 934 s.
  `test/e2e/check.sh` passed with every layer it runs. By hand: a sign-in through the cage, real
  Claude Code sessions answered under the core pack alone with no Bypass Permissions screen, a
  resize and keys typed ahead in three terminals and the Docker VM killed under an open caged
  session. Not recorded: the Docker API version, the host uid, the box uid and the three
  normalization strings of step 4.
- **2026-12-02, CI run 46777798701 on commit 4828bcd, the macOS e2e job.** An Intel runner,
  Docker Desktop 4.96.3, engine 29.9.2, API 1.56, engine kind `desktop-macos`, bash 3.2.57, CLI
  1.5.4 with image spec 6. The same 80 cases with the recreate fix of CI round 6: 76 ok, 1 failed,
  3 known gaps still open (E35, E47 and E48). E80 held there. E84 failed in its own setup (the
  exhauster did not hold the box: a fork still worked). `test/integration/egress.bats` on that
  engine: 14 of 14 ok. The engine cases G01 to G06 failed because the driver could not start the
  engine on the runner. Not recorded: the host uid, the box uid and the three normalization
  strings of step 4.
- **2026-12-03, the same Mac, the steps the harness does not take.** macOS 27.0.1, `/bin/bash`
  3.2.57, Docker Desktop 4.97.0, engine 29.9.2, API 1.56, engine kind `desktop-macos`, host uid
  501, box uid 501. The CLI of commit 65164d7 (VERSION 1.5.4 until the tag) as
  `test/e2e/egress-real.sh` copies it. The copy differs from the commit in one line, the image
  name: the box ran the image `cleat-mtval`, which the harness built on 2026-12-01 from the
  tree's `docker/` and found unchanged by its hash on this day, image spec 6. First
  `test/e2e/egress-real.sh` on that commit, read from its case files: 80 cases, 76 ok, 0 failed,
  the 4 known gaps still open (E35, E47, E48 and E80). E62, E64, E71 and E79 were among the 76,
  the cases that fail on Docker Desktop when a start makes the box again. On 2026-12-01 a start
  after a stop made the box again on this Mac and those cases passed it with a remark. Then by
  hand, through a helper script that ran each step's commands and logged what they printed, with
  a config directory of its own and with the CLI's update checks, idle sweep, Docker autostart
  and clipboard image watcher switched off: steps 3 to 10, 13 and 14, on one box under a strict
  policy of one host (`example.com`, six with the core pack), put on a named account before its
  first launch. The sign-in through the cage and one answer of Claude Code were read on the
  screen and are in no log. The three normalization strings of step 4: `["CAP_NET_RAW"]` after
  `--cap-drop NET_RAW`, `["ALL"]` after `--cap-drop ALL` and `["seccomp=unconfined"]` after
  `--security-opt seccomp=unconfined`. Steps 11 and 15 were not run.

E01 and its like are cases of `test/e2e/egress-real.sh`. A step reads passed only where a run did
exactly what the step asks. Where a run did part of it the row says which part and stays not yet
run.

| Date | Engine kind | Step | Result | Notes |
|---|---|---|---|---|
| 2026-12-01 | desktop-macos | 1 | passed | E90 on the Mac: with this leg off the validated set of a copy of the CLI, `cleat egress status` under a policy printed `Egress control is not available on` and the engine. A launch then refused and created nothing. Again in CI run 46777798701. Again on 2026-12-03 in the harness on commit 65164d7 |
| 2026-12-01 | desktop-macos | 2 | passed | The leg ships in the set, so no local copy was needed. E90 on the Mac: `cleat egress status` under a policy with no box printed `No box yet` and no refusal. E04: once the box ran, status read it caged with its gateway healthy. Again in CI run 46777798701. Again on 2026-12-03 in the harness on commit 65164d7 |
| 2026-12-03 | desktop-macos | 3 | passed | The step's create exited 0 and `/etc/hosts` in it held `192.168.65.254` for `host.docker.internal` beside an IPv6 line. Then the same create line on the box image, as a throwaway container that ran a five second `curl -sS http://host.docker.internal/` (the alpine image has no curl): the name resolved in 0.2 ms and the connect failed at once (`Failed to connect to host.docker.internal port 80 after 0 ms`, exit 7, 0.3 ms in all). In the caged box itself, which is created without `--add-host`, the name does not resolve: `getent hosts` exit 2 and curl exit 6. Beside it, on 2026-12-01, in CI and in the harness of this day: E31 (no name resolves in a caged box) and E70 (in a box with no policy the name resolves) |
| 2026-12-03 | desktop-macos | 4 | passed | A box under a strict policy of one host beside the core pack: `NetworkMode` `none`, `CapDrop` `["CAP_NET_RAW"]`, `CapAdd` null, not privileged, no extra hosts, the socket volume at `/run/cleat-egress` with `rw=false`. On three throwaway containers, created and never started: `CapDrop` `["CAP_NET_RAW"]` after `--cap-drop NET_RAW` and `["ALL"]` after `--cap-drop ALL`, `SecurityOpt` `["seccomp=unconfined"]` after `--security-opt seccomp=unconfined`. The launch gate reads `"CAP_NET_RAW"` or `"ALL"` in `CapDrop` and refuses a `SecurityOpt` that holds `=unconfined"`, the forms this engine writes |
| 2026-12-01 | desktop-macos | 5 | passed | E10 on the Mac: curl and python3 in the box reached example.com over 443 through the gateway. Again in CI run 46777798701 with its integration test `an allowed host over 443 succeeds and the gateway runs unprivileged`. Again by hand on 2026-12-03: curl in the box got a 200 from `example.com` over a CONNECT the gateway answered with 200 |
| 2026-12-01 | desktop-macos | 6 | passed | E20 on the Mac: an unlisted host got a 403 naming it, the answer read whole: `403 cleat egress: <host> is not on the allowlist`, the reason header and both sentences of the body. Again in CI run 46777798701, whose integration test read `cleat egress: example.org is not on the allowlist.` Again by hand on 2026-12-03, the reply read whole: the status line `403 cleat egress: example.org is not on the allowlist`, `X-Cleat-Reason: policy` and the body of 192 bytes |
| 2026-12-03 | desktop-macos | 7 | passed | `docker top <box> -o pid,uid,comm` showed the one `socat` process at uid 501, the box's `HOST_UID`. `stat -c '%u %a'` of `proxy.sock` printed `501 600`. The box uid is not 1000, so the check was made to fail: a throwaway container that mounts the volume by name chowned the socket to `0:0` (`0 600` after). Step 5 then failed (`Proxy CONNECT aborted`, no 200) and step 6 failed (the connection closed with no answer, no 403). After 100 s `cleat egress status` read `! Shim not listening    last seen 1m52s ago, no heartbeat since`. `cleat egress restart` put the socket back to `501 600` with the box not restarted. Steps 5 and 6 then passed again |
| 2026-12-03 | desktop-macos | 8 | passed | From box root: `getent hosts example.com` exit 2, an `AF_PACKET` socket refused with EPERM (a raw ICMP socket too), `/proc/net/route` its header line alone, `/etc/resolv.conf` still there and `lo` the only interface up. The host holds no public IPv4, so the request under `cleat egress open` does not apply and what it guards stays untried on this leg |
| 2026-12-03 | desktop-macos | 9 | passed | `cleat stop`, then `cleat egress status` read `Gateway stopped       its box is stopped too`, then `cleat resume` brought the box back in the same container (the same id as before the stop). The gateway started 5.7 s before the box. On the screen and in no log: `Session resumed` and the earlier conversation. Steps 5, 6 and 7 repeated with the same outcome, the failing half of 7 among them |
| 2026-12-03 | desktop-macos | 10 | passed | `docker kill` of the gateway (exit code 137, the engine did not start it again). The next request to the listed host and to an unlisted one failed alike: `Proxy CONNECT aborted`, the raw reply empty, no 200, no 403 and no word of the policy. `cleat egress status` read `Gateway stopped       exited, 0 restarts` and `The box has no egress at all right now. This is not a policy denial.` `cleat egress restart` healed it with the box not restarted |
| | desktop-macos | 11 | not yet run | Owed. It takes an hour of host sleep under a caged box. No such suspend is on record |
| 2026-12-01 | desktop-macos | 12 | passed | E76 on the Mac: `[setup]` ran `sudo apt-get update` and installed `sl` with its pack on the list. With that pack denied for the box and `cowsay` in the line, `cleat setup` printed `Setup failed with exit code 100`, `cowsay` stayed absent and `cleat egress why cowsay` named `apt-debian`. Again in CI run 46777798701. Again on 2026-12-03 in the harness on commit 65164d7 |
| 2026-12-02 | desktop-macos | 13 | passed | CI run 46777798701, integration test `cleat rm removes the gateway and the volume`: the gateway, the socket volume, the rendered policy and the box's files in `egress-boxes`, `egress-pins` and `egress-notices` were gone and `docker volume ls` by the box's label was empty. E69 on the Mac of 2026-12-01 read all but `egress-notices`. Again by hand on the Mac on 2026-12-03. After `cleat rm` nothing was left: the box, its gateway, the socket volume, the rendered policy and the box's file in `egress-notices` were gone and no volume carried the box's label. Its policy was the global one, so it had no file of its own in `egress-boxes` or `egress-pins` to remove. E69 of the harness made a file in `egress-boxes` first and saw it go. No run has made a box's own file in `egress-pins` first |
| 2026-12-03 | desktop-macos | 14 | passed | A clean restart: with the box and its gateway running, Docker Desktop was quit from its menu and opened again by hand (live restore off). The reads show it by its effect: both containers ended within 20 s of the read before the quit, two seconds apart. The uptime of the engine's VM, read later from another box on it, began between the two reads. Read after the reopen and before any cleat command of the sitting: neither container had returned (both stopped, the same ids, the box with exit code 143 and the gateway with 0), the socket volume's `CreatedAt` (`2026-12-03T11:52:04Z`) and its two labels (`sh.cleat.gateway-for`, `sh.cleat.role`) read the same as before the quit and `proxy.sock` was still in the volume. `cleat egress status` read `Gateway stopped       its box is stopped too`. `cleat start` then started the gateway 5.7 s before the box, in the same two containers, with the volume's line the same a third time and the socket at `501 600`. The relay came up with the box (one more `relay started` line, no `relay exited`, no `supervisor started again in place`), status read `Gateway healthy` and `Shim listening` and steps 5 and 6 passed. The unclean end is no part of this row. It was seen on 2026-12-01: the Docker VM killed under an open caged session, the session ended with code 255, after Docker Desktop was started again `cleat egress status` named the orphaned gateway with its fix and `cleat resume` brought the conversation back. The volume, `proxy.sock` and the exit codes of the two containers were not read that day |
| | desktop-macos | 15 | not yet run | Owed. It takes a night. No overnight run is on record |

## Earlier evidence, not a validation

On 2026-09-26 the builder drove the shipped helpers by hand against Docker
Desktop for macOS on arm64, from inside a Cleat box: a gateway created with the
exact run line, a caged box, the relay, an allowed and a denied request, the
socket permission path and the heartbeat. Every check passed. That was not the
product path and it covers none of steps 11, 14 or 15, so it validates nothing
on its own.
