FROM debian:bookworm-slim

ARG TARGETARCH=amd64
# Pinned TorrServer release tag; override with --build-arg TORRSERVER_VERSION=...
ARG TORRSERVER_VERSION=MatriX.153
ENV TS_CONF_PATH=/opt/ts/config
ENV TS_TORR_DIR=/opt/ts/torrents
ENV TS_LOG_PATH=/opt/ts/log/torrserver.log
ENV TS_PORT=8090
ENV LIBVA_DRIVER_NAME=iHD
ENV GODEBUG=madvdontneed=1

# hadolint ignore=DL3008
RUN set -eux \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      intel-media-va-driver \
      libva2 \
      libva-drm2 \
      vainfo \
      libgstreamer1.0-0 \
      gstreamer1.0-plugins-base \
      gstreamer1.0-plugins-good \
      gstreamer1.0-plugins-bad \
      gstreamer1.0-plugins-ugly \
      gstreamer1.0-libav \
      gstreamer1.0-vaapi \
      ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# Binary and entrypoint from the same pinned tag. The entrypoint translates
# TS_* env vars into TorrServer CLI args and execs it, keeping torrserver
# as PID 1; TorrServer itself does not read these vars.
RUN curl -fsSL "https://github.com/YouROK/TorrServer/releases/download/${TORRSERVER_VERSION}/TorrServer-gst-linux-${TARGETARCH}" \
    -o /usr/local/bin/torrserver \
    && chmod +x /usr/local/bin/torrserver \
    && curl -fsSL "https://raw.githubusercontent.com/YouROK/TorrServer/${TORRSERVER_VERSION}/docker-entrypoint.sh" \
    -o /docker-entrypoint.sh \
    && chmod +x /docker-entrypoint.sh

RUN mkdir -p /opt/ts/config /opt/ts/torrents /opt/ts/log

# EXPOSE does not expand variables; keep in sync with TS_PORT
EXPOSE 8090

ENTRYPOINT ["/docker-entrypoint.sh"]
