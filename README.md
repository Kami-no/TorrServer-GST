# torrserver-gst

Docker image for [TorrServer](https://github.com/YouROK/TorrServer) (gst build) with
GStreamer and VA-API hardware-accelerated transcoding for Intel iGPU.

Built for Intel Alder Lake-N (N100/N150) using the `iHD` driver (`intel-media-va-driver`),
but works with any Intel GPU supported by the iHD driver (Broadwell and newer).

## Image

Prebuilt images are published to GitHub Container Registry:

```
ghcr.io/kami-no/torrserver-gst:latest   # master branch
ghcr.io/kami-no/torrserver-gst:dev      # any other branch
```

Platforms: `linux/amd64`, `linux/arm64`.

Note: Intel VA-API hardware acceleration is only available on the `amd64`
image — Debian ships the iHD driver (`intel-media-va-driver`) for x86 only.
The `arm64` image builds and runs fine but transcodes in software.

## Quick start

```bash
docker run -d \
  --name torrserver \
  -p 8090:8090 \
  --device /dev/dri:/dev/dri \
  --group-add "$(getent group render | cut -d: -f3)" \
  -v torrserver-config:/opt/ts/config \
  -v torrserver-torrents:/opt/ts/torrents \
  ghcr.io/kami-no/torrserver-gst:latest
```

Web UI: `http://localhost:8090`

### Compose

```yaml
services:
  torrserver:
    image: ghcr.io/kami-no/torrserver-gst:latest
    container_name: torrserver
    restart: unless-stopped
    ports:
      - "8090:8090"
    devices:
      - /dev/dri:/dev/dri
    group_add:
      # render group GID on the host
      - "${RENDER_GID:-105}"
    volumes:
      - config:/opt/ts/config
      - torrents:/opt/ts/torrents

volumes:
  config:
  torrents:
```

If the `RENDER_GID` default doesn't match your host, find it with
`getent group render | cut -d: -f3` and set it in your `.env` or compose file.

> Without `/dev/dri` passthrough the container has no access to the GPU and
> transcoding will fall back to CPU or fail.

## Verifying hardware acceleration

Inside the running container:

```bash
docker exec torrserver vainfo --display drm
```

You should see `va_openDriver() returns 0`, the iHD driver version, and
profiles such as `VAProfileH264High`, `VAProfileHEVCMain`,
`VAProfileHEVCMain10`, `VAProfileVP9Profile0` — each with
`VAEntrypointVLD` (decode) and `VAEntrypointEncSliceLP` (encode; the N-series
iGPU only offers the low-power encode entrypoint).

Verified iGPU capabilities on Alder Lake-N (N150) with iHD 25.2.3:

| Codec | Decode | Encode |
|-------|--------|--------|
| H.264 / AVC | 8-bit (Main/High/CBP) | 8-bit |
| HEVC / H.265 | 8/10/12-bit, 422/444 | 8/10-bit |
| VP9 | 8/10-bit (profiles 0–3) | 8/10-bit |
| VP8 | 8-bit | — |
| MPEG-2 | 8-bit | — |
| JPEG | baseline | baseline |
| AV1 | — (Gen12 has no AV1 decoder) | — |

### Verifying it is actually used during a transcode

`vainfo` only proves the driver is reachable. To confirm a transcode really
runs on the GPU:

1. **Smoke-test the hardware encoder** (should finish without errors and
   produce the file):

   ```bash
   docker exec torrserver gst-launch-1.0 -e \
     videotestsrc num-buffers=300 \
     ! video/x-raw,format=NV12,width=1280,height=720 \
     ! vah264enc \
     ! h264parse ! matroskamux ! filesink location=/tmp/hwTest.mkv
   ```

2. **Watch GPU engine utilization while transcoding** (on the NAS host,
   requires `intel-gpu-tools`):

   ```bash
   intel_gpu_top
   ```

   The **Video/Video+** (VCS/VEBOX) engine should show significant
   `%Business` during a transcode while CPU stays low. Without extra
   packages, newer kernels expose per-engine counters via sysfs:

   ```bash
   cat /sys/class/drm/card0/engine/*/busy_percent
   ```

3. **Check the pipeline in TorrServer's log:**

   ```bash
   docker exec torrserver tail -f /opt/ts/log/torrserver.log
   ```

   A hardware transcode logs a pipeline containing `vah264enc` (and
   `vaapidecodebin`/`vaapivideodec` for decode). Seeing `x264enc`,
   `openh264enc`, or plain `decodebin` means it fell back to software.

Rule of thumb: hardware acceleration = GPU video engine busy + CPU near idle
+ `vah264enc` in the log. Software = the opposite.

> If `LIBVA_DRIVER_NAME=iHD` is set but the driver library is missing (e.g.
> the arm64 image), GStreamer silently falls back to software — that is why
> step 1 (`vainfo`) matters first.

## Transcoding in TorrServer

Transcoding is configured in the TorrServer web UI (Settings → Transcoding).
The gst build uses GStreamer pipelines under the hood, so set the encoder to
the VA-API H.264 encoder (`vah264enc`) for hardware transcoding.

## Environment variables

The image uses the upstream
[docker-entrypoint.sh](https://github.com/YouROK/TorrServer/blob/master/docker-entrypoint.sh)
(fetched from the same pinned tag as the binary at build time), which translates
`TS_*` env vars into TorrServer CLI args at startup. TorrServer itself does not
read these vars — set them via `-e` / compose `environment:`.

| Variable | Default | Description |
|----------|---------|-------------|
| `TS_CONF_PATH` | `/opt/ts/config` | Config directory |
| `TS_TORR_DIR` | `/opt/ts/torrents` | Downloaded torrents directory |
| `TS_LOG_PATH` | `/opt/ts/log/torrserver.log` | Log **file** path |
| `TS_PORT` | `8090` | Listen port (update the port mapping to match) |
| `LIBVA_DRIVER_NAME` | `iHD` | VA-API driver (Intel) |

Additional flags follow the same convention (`TS_RDB=1`, `TS_DONTKILL=1`,
`TS_HTTPAUTH=1`, `TS_PROXYURL=...`, `TS_SSL_ENABLE=1`, ...). The full list is
documented in the
[upstream README](https://github.com/YouROK/TorrServer#running-in-docker--docker-compose).

## Build

```bash
docker build -t torrserver-gst .
```

On non-amd64 hosts (e.g. Apple Silicon) build for amd64 explicitly — the
Intel VA-API driver only exists for amd64:

```bash
docker build --platform linux/amd64 -t torrserver-gst .
```

The TorrServer version is pinned via the `TORRSERVER_VERSION` build arg
(default `MatriX.153`); the binary and entrypoint are downloaded from that
tag. Override to try another release:

```bash
docker build --build-arg TORRSERVER_VERSION=MatriX.152 -t torrserver-gst .
```

## CI

GitHub Actions (`.github/workflows/docker.yml`) lints the Dockerfile with
hadolint and builds/pushes multi-arch images to GHCR on every push.
