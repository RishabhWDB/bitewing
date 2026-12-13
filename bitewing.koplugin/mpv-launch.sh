#!/bin/sh
# Starts mpv as a headless, audio-only player controlled over a Unix socket.
# Called by the Bitewing KOReader plugin:
#   sh mpv-launch.sh <koreader_pid> <socket_path> <volume> <log_path>
# mpv is stopped as soon as KOReader exits (or crashes).
# Or, to play a short sound once next to the music (the lock beep):
#   sh mpv-launch.sh --sound <file> <volume>

if [ "$1" = "--sound" ]; then
    SOUND="$2"
    VOL="${3:-70}"
    LOG=/dev/null
else
    KPID="$1"
    SOCK="$2"
    VOL="${3:-70}"
    LOG="${4:-/dev/null}"
fi

# PortMaster points these at its own libraries, which can break system mpv.
unset LD_LIBRARY_PATH LD_PRELOAD

# Play through the system's PipeWire (or PulseAudio), like everything else
# on the system. That way the headphone jack, HDMI and Bluetooth switch over
# automatically and the volume buttons work. PortMaster may point
# XDG_RUNTIME_DIR somewhere else, so look for the sockets (Knulli:
# /var/run/pipewire-0 and /var/run/pulse/native; ROCKNIX:
# /var/run/0-runtime-dir).
if [ -z "$XDG_RUNTIME_DIR" ] || { [ ! -S "$XDG_RUNTIME_DIR/pipewire-0" ] && [ ! -S "$XDG_RUNTIME_DIR/pulse/native" ]; }; then
    for d in /var/run /run /var/run/0-runtime-dir /run/0-runtime-dir "/run/user/$(id -u 2>/dev/null || echo 0)" /run/user/0 /tmp; do
        if [ -S "$d/pipewire-0" ] || [ -S "$d/pulse/native" ]; then
            XDG_RUNTIME_DIR="$d"
            export XDG_RUNTIME_DIR
            break
        fi
    done
fi
if [ -z "$PULSE_SERVER" ] && [ -n "$XDG_RUNTIME_DIR" ] && [ -S "$XDG_RUNTIME_DIR/pulse/native" ]; then
    PULSE_SERVER="unix:$XDG_RUNTIME_DIR/pulse/native"
    export PULSE_SERVER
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

if [ -n "$SOUND" ]; then
    exec "$MPV" \
        --idle=no --no-video --vo=null --audio-display=no \
        --force-window=no --msg-level=all=error --input-terminal=no \
        --input-default-bindings=no --input-vo-keyboard=no \
        --ao=pipewire,pulse,alsa, --audio-client-name=Bitewing \
        --volume="$VOL" \
        "$SOUND" < /dev/null
fi

rm -f "$SOCK"
# Only options every mpv build has: Knulli's mpv has no Lua scripting, and
# quits at once on options that need it (such as --ytdl). Errors (and only
# errors) go to the log, so the reason shows up if mpv won't start.
"$MPV" \
    --idle=yes \
    --no-video --vo=null --audio-display=no \
    --force-window=no --msg-level=all=error --input-terminal=no \
    --input-default-bindings=no --input-vo-keyboard=no \
    --gapless-audio=weak \
    --ao=pipewire,pulse,alsa, --audio-client-name=Bitewing \
    --volume="$VOL" --volume-max=150 \
    --input-ipc-server="$SOCK" \
    > "$LOG" 2>&1 < /dev/null &
MPID=$!

# Watchdog: stop mpv when KOReader is gone.
while kill -0 "$KPID" 2>/dev/null && kill -0 "$MPID" 2>/dev/null; do
    sleep 2
done
# mpv ended by itself: note how, if it failed.
if ! kill -0 "$MPID" 2>/dev/null; then
    wait "$MPID"
    RC=$?
    [ "$RC" -ne 0 ] && echo "mpv stopped (exit code $RC)" >> "$LOG"
fi
# Only touch our own mpv. (Don't remove the socket: a newer mpv may own it now.)
if kill -0 "$MPID" 2>/dev/null; then
    kill "$MPID" 2>/dev/null
    sleep 1
    kill -0 "$MPID" 2>/dev/null && kill -9 "$MPID" 2>/dev/null
fi

# If KOReader crashed, undo what Bitewing changed (normally the plugin does
# this itself): Knulli's lid action, the battery-saver pause, sound muted
# and a screen turned off with the lid closed.
if ! kill -0 "$KPID" 2>/dev/null; then
    LIDSAVE="${BITEWING_LID_SAVE:-/userdata/system/.bitewing-lid}"
    if [ -f "$LIDSAVE" ]; then
        read -r MODE OWNER < "$LIDSAVE"
        if [ "$OWNER" = "$KPID" ]; then
            case "$MODE" in
                suspend|shutdown|dispoff|none) batocera-settings-set system.lid "$MODE" >/dev/null 2>&1 ;;
            esac
            rm -f "$LIDSAVE"
        fi
    fi
    rm -f "${BITEWING_PAUSE_FILE:-/var/run/battery-saver/bitewing.pause}"
    MUTED="${BITEWING_MUTE_FLAG:-/tmp/bitewing-muted}"
    if [ -f "$MUTED" ]; then
        batocera-audio setSystemVolume unmute >/dev/null 2>&1
        rm -f "$MUTED"
    fi
    if command -v batocera-brightness >/dev/null 2>&1; then
        batocera-brightness dispon >/dev/null 2>&1
    elif [ -f /tmp/bitewing-backlight ]; then
        # Other systems: put back the backlight Bitewing turned off.
        for b in /sys/class/backlight/*; do
            cat /tmp/bitewing-backlight > "$b/brightness" 2>/dev/null
            break
        done
        rm -f /tmp/bitewing-backlight
    fi
    # (systemd inhibitor locks end by themselves when KOReader is gone.)
fi
