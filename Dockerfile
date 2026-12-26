# trixie, not bookworm: ships a much newer iHD driver (25.x vs 23.1.1),
# which matters for newer Intel GPUs such as Alder Lake-N (N100/N150).
FROM debian:trixie-slim

# Pinned TorrServer release tag; override with --build-arg TORRSERVER_VERSION=...
ARG TORRSERVER_VERSION=MatriX.153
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

# Binary and entrypoint from the same pinned tag. The entrypoint translates
# TS_* env vars into TorrServer CLI args and execs it, keeping torrserver
# as PID 1; TorrServer itself does not read these vars.
RUN set -eux \
    && ARCH="$(dpkg --print-architecture)" \
    && curl -fsSL "https://github.com/YouROK/TorrServer/releases/download/${TORRSERVER_VERSION}/TorrServer-gst-linux-${ARCH}" \
    -o /usr/local/bin/torrserver \
    && chmod +x /usr/local/bin/torrserver \
    && curl -fsSL "https://raw.githubusercontent.com/YouROK/TorrServer/${TORRSERVER_VERSION}/docker-entrypoint.sh" \
    -o /docker-entrypoint.sh \
    && chmod +x /docker-entrypoint.sh

RUN mkdir -p /opt/ts/config /opt/ts/torrents /opt/ts/log

# EXPOSE does not expand variables; keep in sync with TS_PORT
EXPOSE 8090

ENTRYPOINT ["/docker-entrypoint.sh"]
