# The gateway corpus on the gateway image's own interpreter
# (test/e2e/gateway-image.sh builds this, never the CLI).
#
# The gateway image holds no shell, no openssl and no curl. Some rows of the
# corpus need all three. So this image is the gateway image with those
# tools laid UNDER it: a file of the tools stage goes in only where the gateway
# image holds no file, link or directory of that name. The interpreter and
# every library it loads stay the gateway image's own bytes, which
# gateway-image.sh checks file by file before the corpus runs.
#
# The tools stage is pinned by its multi-arch OCI index digest. It has to be
# the Debian release of the gateway's base, so a tool finds the libraries it
# was built against in the gateway image. gateway-image.sh compares the number
# in its tag with the VERSION_ID of the gateway image.
ARG GW_IMAGE
FROM ${GW_IMAGE} AS gw

FROM debian:13-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747 AS tools
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates curl openssl \
  && rm -rf /var/lib/apt/lists/*
COPY --from=gw / /gw/
RUN set -eu; mkdir /under; \
  find / -xdev \( -path /gw -o -path /under -o -path /proc -o -path /sys -o -path /dev \
    -o -path /tmp -o -path /run -o -path /var/lib/apt -o -path /var/cache -o -path /var/log \
    -o -path /usr/share/doc -o -path /usr/share/man -o -path /usr/share/locale \) -prune \
    -o \( -type f -o -type l \) -print \
  | while IFS= read -r f; do \
      if [ ! -e "/gw$f" ] && [ ! -L "/gw$f" ]; then cp -a --parents "$f" /under/; fi; \
    done

FROM gw
COPY --from=tools /under/ /
USER 65532:65532
ENTRYPOINT []
