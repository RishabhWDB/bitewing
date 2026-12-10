#!/bin/sh
# Starts mpv as a headless, audio-only player controlled over a Unix socket.
# Called by the Bitewing KOReader plugin:
#   sh mpv-launch.sh <koreader_pid> <socket_path> <volume> <log_path>
# mpv is stopped as soon as KOReader exits (or crashes).

KPID="$1"
SOCK="$2"
VOL="${3:-70}"
LOG="${4:-/dev/null}"

# PortMaster points these at its own libraries, which can break system mpv.
unset LD_LIBRARY_PATH LD_PRELOAD

# Make sure mpv can find the PipeWire/PulseAudio socket on Knulli/Batocera.
if [ -z "$XDG_RUNTIME_DIR" ] || [ ! -d "$XDG_RUNTIME_DIR" ]; then
    for d in /var/run /run /run/user/0 /tmp; do
        if [ -S "$d/pipewire-0" ] || [ -S "$d/pulse/native" ]; then
            XDG_RUNTIME_DIR="$d"
            export XDG_RUNTIME_DIR
            break
        fi
    done
fi

MPV="$(command -v mpv 2>/dev/null)"
for p in /usr/bin/mpv /usr/local/bin/mpv /bin/mpv; do
    [ -n "$MPV" ] && break
    [ -x "$p" ] && MPV="$p"
done
if [ -z "$MPV" ]; then
    echo "MPV_NOT_FOUND" > "$LOG"
    exit 1
fi

rm -f "$SOCK"
"$MPV" \
    --idle=yes \
    --no-video --vo=null --audio-display=no \
    --force-window=no --no-terminal \
    --input-default-bindings=no --input-vo-keyboard=no \
    --ytdl=no --gapless-audio=weak \
    --volume="$VOL" \
    --input-ipc-server="$SOCK" \
    > "$LOG" 2>&1 < /dev/null &
MPID=$!

# Watchdog: stop mpv when KOReader is gone.
while kill -0 "$KPID" 2>/dev/null && kill -0 "$MPID" 2>/dev/null; do
    sleep 2
done
# Only touch our own mpv. (Don't remove the socket: a newer mpv may own it now.)
if kill -0 "$MPID" 2>/dev/null; then
    kill "$MPID" 2>/dev/null
    sleep 1
    kill -0 "$MPID" 2>/dev/null && kill -9 "$MPID" 2>/dev/null
fi
