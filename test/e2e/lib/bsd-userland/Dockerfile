# The image test/e2e/bsd-leg.sh runs the tree in: as close to a Mac's userland
# as a Linux container gets, so a GNU-ism shows before anything is pushed.
#
# Chimera Linux carries FreeBSD's tools (sed, stat, date, mktemp, readlink, wc,
# grep, find, tr, xargs, cp, du, touch, head), the one true awk and bsdtar, on
# musl. macOS took its tools from the same FreeBSD sources. On top of that this
# image makes five things read as they do on a Mac:
#
#   1. bash is 3.2.57, built from source, at /bin/bash and first on PATH.
#   2. The tools a Mac does not have are gone: timeout, flock, setsid, nproc,
#      truncate, stdbuf, md5sum and the sha*sum family (an older Mac has only
#      md5 and shasum). No inotifywait and no GNU sed or stat either.
#   3. /tmp is a link to /private/tmp, as on a Mac.
#   4. /var/folders is a link to /private/var/folders. bsd-leg.sh points TMPDIR
#      there with a trailing slash, the shape a Mac hands every process.
#   5. A locale command that lists C.UTF-8 (musl has the locale and no command).
#
# What it cannot be: see the header of bsd-leg.sh. The short form is that the
# kernel is Linux, the C library is musl and FreeBSD's tools are newer than
# the ones Apple ships.
#
# The base is pinned by the digest of its multi-arch index (arm64 and amd64).
# Chimera is a rolling distribution, so the packages apk adds are whatever is
# current on the day of the build. bsd-leg.sh prints the versions it ran on.
ARG BASE=chimeralinux/chimera@sha256:b58ec2b8c80561ba8f41d8852463585d22299b38737ce36d7d926cabf9c94174

FROM ${BASE} AS bash32
RUN apk add --no-cache clang gmake bison curl libarchive-progs
COPY build-bash32.sh /tmp/build-bash32.sh
RUN sh /tmp/build-bash32.sh

FROM ${BASE}
# What a Mac with the developer tools has and the suite uses: git, python3,
# perl, curl, jq, socat, ps and pgrep, tar (bsdtar here as there) and file.
# tmux is what the macOS CI leg installs for the screen tests, which draw
# every stopped screen in it as a second terminal.
# The docker client is for the one case that talks to a real engine.
RUN apk add --no-cache git python perl curl jq socat procps libarchive-progs file tmux \
      docker-cli docker-cli-buildx
COPY --from=bash32 /opt/bash-3.2/bin/bash /usr/bin/bash
COPY locale /usr/bin/locale
RUN set -eu; \
    chmod 755 /usr/bin/bash /usr/bin/locale; \
    for t in timeout flock setsid nproc truncate stdbuf \
             md5sum sha1sum sha224sum sha256sum sha384sum sha512sum sha512t256sum; do \
      rm -f "/usr/bin/$t"; \
    done; \
    rm -rf /tmp; \
    mkdir -p /private/tmp /private/var/folders/bsd/leg/T; \
    chmod 1777 /private/tmp /private/var/folders/bsd/leg/T; \
    ln -s private/tmp /tmp; \
    ln -s ../private/var/folders /var/folders; \
    printf 'chimera %s\n' "$(cat /etc/chimera-release 2>/dev/null || echo rolling)" > /etc/cleat-e2e-bsd-userland
