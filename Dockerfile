FROM debian:bookworm-slim

ARG TARGETARCH=amd64
ENV TS_CONF_PATH=/opt/ts/config
ENV TS_TORR_DIR=/opt/ts/torrents
ENV TS_LOG_PATH=/opt/ts/log
ENV TS_PORT=8090
ENV LIBVA_DRIVER_NAME=iHD

# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    intel-media-driver \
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
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL "https://github.com/YouROK/TorrServer/releases/latest/download/TorrServer-gst-linux-${TARGETARCH}" \
    -o /usr/local/bin/torrserver \
    && chmod +x /usr/local/bin/torrserver

RUN mkdir -p /opt/ts/config /opt/ts/torrents /opt/ts/log

EXPOSE 8090

CMD ["/usr/local/bin/torrserver", "--port", "8090", "--path", "/opt/ts/config", "--torrentsdir", "/opt/ts/torrents"]
