# syntax=docker/dockerfile:1.7
#
# cfg-server-dungeonclub — Dungeon Club, a browser tabletop for maps and tokens, as one
# compiled server binary that serves its web client and its WebSocket on one port.
#
# The image carries upstream's prebuilt release bundle, pinned by checksum per
# architecture, so nothing is compiled here. The bundle's `web/` and `ambience/` are
# written to on a first boot (asset previews and a track list); the build boots the
# server once to write them, so at run time the install is read-only and every write
# lands in /data or /tmp (see entrypoint.sh).
#
# One port, 7070: the page at `/`, the WebSocket at `/ws`, the player count at `/online`.
#
# Build:
#   docker build -t cfg-server-dungeonclub:local .
#
# Run (local test; DUNGEONCLUB_ACCOUNTS is required, there is no default):
#   docker run --rm -p 7070:7070 -v /tmp/dungeonclub-data:/data \
#     -e DUNGEONCLUB_ACCOUNTS='host a-long-password' cfg-server-dungeonclub:local
#   then open http://localhost:7070/ and sign in as host.

ARG DUNGEONCLUB_RELEASE=2025-06-14
# The commit the release tag names. A tag can move; a commit cannot.
ARG DUNGEONCLUB_COMMIT=14cf7831dd83456675e0b75b3819e24361be93ca
ARG UBUNTU=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

# ── The release bundle for the architecture being built ───────────────────────
FROM scratch AS bundle-amd64
ARG DUNGEONCLUB_RELEASE
ADD --checksum=sha256:b6b20553102c44e56276a376bde12cac9bf9267e02be6425fdad860623bbf0da \
  https://github.com/doodlezucc/dungeonclub/releases/download/${DUNGEONCLUB_RELEASE}/dungeonclub-linux.tgz /bundle.archive

FROM scratch AS bundle-arm64
ARG DUNGEONCLUB_RELEASE
ADD --checksum=sha256:3232abf56671bc5d1c553e66be96a0594a449d456b7ec86576bfbde24fb8cf79 \
  https://github.com/doodlezucc/dungeonclub/releases/download/${DUNGEONCLUB_RELEASE}/dungeonclub-linux-arm.zip /bundle.archive

FROM bundle-${TARGETARCH} AS bundle

# ── Unpacked, with its first-boot files written ──────────────────────────────
FROM ${UBUNTU} AS unpacked
ARG DUNGEONCLUB_COMMIT
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends unzip \
    && rm -rf /var/lib/apt/lists/*
COPY --from=bundle /bundle.archive /tmp/bundle.archive
ADD --checksum=sha256:9bb7fe1847c95c3e588c714020abf67c165040c075645b588696d1df50795971 \
  https://raw.githubusercontent.com/doodlezucc/dungeonclub/${DUNGEONCLUB_COMMIT}/LICENSE.md /opt/dungeonclub/LICENSE.md
WORKDIR /opt/dungeonclub
# The amd64 bundle is a tarball and the arm64 one a zip; both unpack to server, web/, mail/, ambience/.
RUN (tar -xzf /tmp/bundle.archive 2>/dev/null || unzip -q /tmp/bundle.archive) \
    && rm /tmp/bundle.archive login.yaml web/main.dart.js.map web/main.dart.js.deps \
    && test -x server && test -f web/index.html
# Boot once, with no account, so web/images/assets/ and ambience/meta.json exist, then
# keep only those: the database it made is thrown away.
RUN set -eu; \
    env unlock-boot=1 ./server --no-music --no-mock-account --bootstrap none >/tmp/first-boot.log 2>&1 & pid=$!; \
    for i in $(seq 1 60); do \
      if (exec 3<>/dev/tcp/127.0.0.1/7070) 2>/dev/null; then break; fi; sleep 1; \
    done; \
    kill -TERM "$pid"; wait "$pid" || true; \
    test -f web/images/assets/pc-preview.png || { cat /tmp/first-boot.log; exit 1; }; \
    test -f ambience/meta.json; \
    rm -rf database database_backup logs /tmp/first-boot.log

# ── The server ───────────────────────────────────────────────────────────────
FROM ${UBUNTU}

ARG DUNGEONCLUB_RELEASE
ARG DUNGEONCLUB_COMMIT
LABEL org.opencontainers.image.title="cfg-server-dungeonclub"
LABEL org.opencontainers.image.description="Crit-Fumble Dungeon Club server container"
LABEL org.opencontainers.image.source="https://github.com/Crit-Fumble/cfg-server-dungeonclub"
LABEL org.opencontainers.image.licenses="AGPL-3.0-only AND MIT"
# The release workflow's metadata action overwrites org.opencontainers.image.version
# with our git tag; the cfg.* labels survive publishing.
LABEL cfg.upstream.release="${DUNGEONCLUB_RELEASE}"
LABEL cfg.upstream.commit="${DUNGEONCLUB_COMMIT}"

# tini as PID 1 forwards SIGTERM, on which the server saves its data and exits 0.
# procps is in the base image: the server's bootstrapper looks its parent up with `ps`.
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tini \
    && rm -rf /var/lib/apt/lists/* \
    && command -v ps >/dev/null \
    && mkdir -p /data && chown 1000:1000 /data

COPY --from=unpacked /opt/dungeonclub/ /opt/dungeonclub/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

# Nothing here runs as root, and the uid may be one the image has never heard of
# (the platform runs each member's server as that member's own uid). Everything the
# server writes goes in one of two places:
#   /data               the per-server mount: accounts, campaigns, their uploads and backups.
#   /tmp/dungeonclub    its working directory, made at start: config.yaml, login.yaml and
#                       links to the read-only install.
USER 1000:1000
ENV HOME=/tmp \
    LANG=C.UTF-8
WORKDIR /tmp
EXPOSE 7070/tcp

# Ready once the server answers its player count.
HEALTHCHECK --interval=10s --timeout=5s --start-period=30s --retries=3 \
  CMD bash -c 'exec 3<>/dev/tcp/127.0.0.1/7070 && printf "GET /online HTTP/1.0\r\n\r\n" >&3 && grep -q "^Connections:" <&3' || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
