FROM alpine:3.20 AS certs
RUN apk add --no-cache ca-certificates >/dev/null
FROM debian:bookworm-slim
COPY --from=certs /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN sed -i 's#http://deb.debian.org#https://deb.debian.org#g' /etc/apt/sources.list.d/debian.sources \
 && apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
    xvfb xdotool imagemagick mpv ffmpeg procps xz-utils fontconfig \
    libx11-6 libxext6 libxrandr2 libxcursor1 libxi6 libxss1 libxkbcommon0 libxfixes3 libxtst6 libgl1 libegl1 libdbus-1-3 libudev1 >/dev/null \
 && rm -rf /var/lib/apt/lists/*
RUN printf '#!/bin/sh\nexec /usr/bin/mpv --ao=null "$@"\n' > /usr/local/bin/mpv && chmod +x /usr/local/bin/mpv
