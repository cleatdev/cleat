# test/e2e/engine: the image of a bottle, a disposable Linux host with its own
# Docker engine. test/e2e/bottle.sh builds and runs it. A test that kills a
# daemon, walks every container or pulls an image under a real name runs in
# one of these, never on a developer's own daemon.
#
# The container runs privileged with no host mounts and no published ports.
# It is a test fixture for this repository and nothing a user is given.
#
# The tools are the ones the Linux CI legs install, so test/e2e/ci-legs.sh
# can run the suite here with no test skipped for a missing tool: socat, jq
# and inotify-tools, python3 and tmux for the terminal and screen tests.
FROM debian:bookworm-slim
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg bash git python3 jq iptables procps sudo \
      coreutils util-linux tar gzip xz-utils openssl iproute2 socat less file \
      inotify-tools shellcheck netcat-openbsd dnsutils psmisc tmux \
 && install -m 0755 -d /etc/apt/keyrings \
 && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
 && chmod a+r /etc/apt/keyrings/docker.asc \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian bookworm stable" > /etc/apt/sources.list.d/docker.list \
 && apt-get update && apt-get install -y --no-install-recommends \
      docker-ce docker-ce-cli containerd.io docker-buildx-plugin \
 && rm -rf /var/lib/apt/lists/*
# The test user is not uid 1000, so a box here remaps its user the way it does
# on a Mac. It is not root either, so the socket's owner check has a real
# subject.
RUN useradd -m -u 1001 -s /bin/bash dev && usermod -aG docker dev \
 && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev
# The one switch a destructive case script looks for. Its presence says: this
# engine belongs to the test and holds nobody's work. Nothing in bin/cleat
# reads it.
RUN printf '%s\n' 'This Docker engine was made for a test run and holds nothing of value.' \
      'test/e2e scripts that stop the daemon or walk every container run only where this file exists.' \
      > /etc/cleat-e2e-owned-engine
COPY engine-init /usr/local/bin/engine-init
RUN chmod 0755 /usr/local/bin/engine-init
VOLUME /var/lib/docker
ENTRYPOINT ["/usr/local/bin/engine-init"]
