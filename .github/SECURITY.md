# Security policy

Cleat runs Claude Code in a container sandbox, so a hole in the
boundary is the bug that matters most here. Please report it privately.

## How to report

Use GitHub's private vulnerability reporting on this repo: the Security
tab, then "Report a vulnerability". That opens a thread only you and the
maintainer can read. Please do not open a public issue for anything that
weakens the boundary.

## What to expect

Cleat is maintained by one person. You should get a first reply within a
few days. If a week passes with no answer, ping again on the same thread.
There is no bounty programme. Fixes ship in a normal tagged release.

Every confirmed vulnerability is published as a GitHub security advisory
on this repository once its fix is released, with a CVE requested through
GitHub. The advisory names the affected versions, the fixed version and
any workaround. Credit goes in the advisory and the release notes unless
you ask to stay anonymous. Published advisories are listed at
https://github.com/cleatdev/cleat/security/advisories.

## Supported versions

Only the latest tag. `curl -fsSL https://cleat.sh/install | bash` resolves
the newest release at install time and `cleat update` moves an existing
install forward, so upgrading is the fix path for every report.

## Scope

In scope, anything that breaks the boundary Cleat claims:

- Escaping the container from a default box with no extra capabilities on
- Reading a host path a box never mounts, such as `~/.aws` or `~/.ssh`
  with the `ssh` capability off
- The installer or the update path fetching or running code from
  somewhere it should not
- Gaining write access to the host through a host bridge (the
  clipboard, image paste, the browser opener or the hook runner) or a
  mounted path outside the project
- A box under an egress policy reaching a host or a port the policy
  does not allow, on an engine where Cleat enforces egress control

Out of scope, because it is documented behaviour rather than a defect:

- Escapes that need a capability you turned on yourself. The `docker`
  capability mounts the host Docker socket, which is root-equivalent by
  design. The README says so and the CLI warns at startup.
- Data leaving through a host you allowed in an egress policy, or
  through a channel `cleat egress status` lists under
  `Not covered by egress policy`. The policy bounds where a box may
  connect, not what it sends.
- The agent modifying files in the project directory you mounted. That is
  the point of the tool. Reviewing the diff stays your job.
- Kernel or hypervisor bugs in Docker itself. Report those upstream.

The threat model this project actually defends is at
https://cleat.sh/compare#threat-model. Reading it first saves a round trip.
