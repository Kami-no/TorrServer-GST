# syntax=docker/dockerfile:1

# Pinned TorrServer tag; override with --build-arg TORRSERVER_VERSION=...
ARG TORRSERVER_VERSION=MatriX.153

### React web frontend assets (mirrors upstream's front stage) ###
FROM --platform=$BUILDPLATFORM node:20-alpine AS web
ARG TORRSERVER_VERSION
# hadolint ignore=DL3018
RUN apk add --no-cache git \
    && git clone --depth 1 --branch "${TORRSERVER_VERSION}" \
      https://github.com/YouROK/TorrServer /src
WORKDIR /src/web
ENV NODE_OPTIONS=--openssl-legacy-provider
RUN --mount=type=cache,target=/usr/local/share/.cache/yarn \
    yarn install --frozen-lockfile --network-timeout 600000 \
    && yarn run build

### Patched TorrServer gst binary (upstream builds it with CGO_ENABLED=0,
### so cross-compilation needs no QEMU) ###
# glibc-based builder (trixie, not alpine): the `gst` build tag forces the
# Go linker into external-linking mode even with CGO_ENABLED=0, so the binary
# is dynamically linked against the builder's libc — not static. An alpine
# builder would therefore produce a musl-linked binary that cannot exec on
# the glibc Debian runtime ("exec: torrserver: not found"); the upstream
# release binary is likewise glibc-dynamic. Trixie matches the runtime base
# (debian:trixie-slim), so the binary links the same glibc generation.
FROM --platform=$BUILDPLATFORM golang:1.27-trixie AS builder
ARG TORRSERVER_VERSION
# No default on TARGETARCH: buildx injects the real per-platform value, and a
# declared default would override that injection (arm64 images would then get
# an amd64 binary). Where no injection happens (plain docker driver), an empty
# GOARCH makes go build default to the host architecture, which matches the
# image platform.
ARG TARGETARCH
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install -y --no-install-recommends patch \
    && rm -rf /var/lib/apt/lists/* \
    && git clone --depth 1 --branch "${TORRSERVER_VERSION}" \
      https://github.com/YouROK/TorrServer /src
# Adds a vah264lpenc hardware candidate for LP-only Intel GPUs (N100/N150);
# upstream's VAAPI candidate hardcodes vah264enc, which GStreamer 1.26 does
# not register on such GPUs.
COPY patches-vaaapi-lpenc.patch /tmp/
WORKDIR /src
RUN patch -p1 -i /tmp/patches-vaaapi-lpenc.patch
COPY --from=web /src/web/build /src/web/build
# hadolint ignore=DL3062
RUN go run gen_web.go
WORKDIR /src/server
RUN --mount=type=cache,target=/go/pkg/mod \
    CGO_ENABLED=0 GOOS=linux GOARCH="${TARGETARCH}" \
    go build \
      -ldflags="-s -w -checklinkname=0 -X server/version.Version=${TORRSERVER_VERSION}" \
      -tags="nosqlite gst" -trimpath \
      -o /out/torrserver ./cmd \
    # Guard: a musl-linked binary cannot exec on the glibc runtime and the
    # failure would only surface at container start. Only reachable if the
    # builder base is ever changed back to alpine/musl.
    && readelf -l /out/torrserver > /tmp/elf.log \
    && if grep -q 'interpreter: /lib/ld-musl' /tmp/elf.log; then \
         echo "ERROR: torrserver is musl-linked; the glibc runtime cannot exec it" >&2; \
         grep 'interpreter' /tmp/elf.log >&2; \
         exit 1; \
       fi

### Runtime ###
# trixie, not bookworm: ships a much newer iHD driver (25.x vs 23.1.1),
# which matters for newer Intel GPUs such as Alder Lake-N (N100/N150).
FROM debian:trixie-slim

ENV TS_CONF_PATH=/opt/ts/config
ENV TS_TORR_DIR=/opt/ts/torrents
ENV TS_LOG_PATH=/opt/ts/log/torrserver.log
ENV TS_PORT=8090
ENV LIBVA_DRIVER_NAME=iHD
ENV GODEBUG=madvdontneed=1

# Architecture is taken from dpkg (the actual base image) instead of the
# TARGETARCH build arg, which is only injected by multi-platform builders.
# intel-media-va-driver (iHD) is amd64-only in Debian; other architectures
# build without it and transcode in software (LIBVA_DRIVER_NAME is inert
# when the driver library is absent).
# DL3008: unpinned apt versions would break reproducibility less than the
# churn of pinning; SC2086: $PACKAGES is intentionally word-split.
# hadolint ignore=DL3008,SC2086
RUN set -eux \
    && ARCH="$(dpkg --print-architecture)" \
    && apt-get update \
    && PACKAGES="ca-certificates \
      curl \
      libva2 \
      libva-drm2 \
      vainfo \
      libgstreamer1.0-0 \
      gstreamer1.0-tools \
      gstreamer1.0-plugins-base \
      gstreamer1.0-plugins-base-apps \
      gstreamer1.0-plugins-good \
      gstreamer1.0-plugins-bad \
      gstreamer1.0-plugins-ugly \
      gstreamer1.0-libav \
      gstreamer1.0-vaapi \
      ffmpeg" \
    && if [ "$ARCH" = "amd64" ]; then PACKAGES="intel-media-va-driver $PACKAGES"; fi \
    && apt-get install -y --no-install-recommends $PACKAGES \
    && rm -rf /var/lib/apt/lists/*

# TORRSERVER_VERSION must be redeclared to be visible in this stage
ARG TORRSERVER_VERSION

# Entrypoint from the same pinned tag; it translates TS_* env vars into
# TorrServer CLI args and execs it, keeping torrserver as PID 1. TorrServer
# itself does not read these vars.
RUN set -eux \
    && curl -fsSL "https://raw.githubusercontent.com/YouROK/TorrServer/${TORRSERVER_VERSION}/docker-entrypoint.sh" \
      -o /docker-entrypoint.sh \
    && chmod +x /docker-entrypoint.sh

COPY --from=builder /out/torrserver /usr/local/bin/torrserver
RUN chmod +x /usr/local/bin/torrserver \
    && mkdir -p /opt/ts/config /opt/ts/torrents /opt/ts/log

# EXPOSE does not expand variables; keep in sync with TS_PORT
EXPOSE 8090

ENTRYPOINT ["/docker-entrypoint.sh"]
