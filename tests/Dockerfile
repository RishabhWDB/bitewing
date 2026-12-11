# Test image: LuaJIT, mpv (null audio output), ffmpeg and luajson (the JSON
# library KOReader uses), on Alpine. gcc builds a stand-in for PortMaster's
# libcrusty.so.
FROM alpine:3.20
RUN apk add --no-cache luajit lua5.1-filesystem lua5.1-lpeg luarocks5.1 mpv ffmpeg bash procps gcc musl-dev >/dev/null
RUN luarocks-5.1 install luajson >/tmp/rock.log 2>&1 || (tail -5 /tmp/rock.log; exit 1)
RUN printf '#!/bin/sh\nexec /usr/bin/mpv "$@" --ao=null\n' > /usr/local/bin/mpv && chmod +x /usr/local/bin/mpv
