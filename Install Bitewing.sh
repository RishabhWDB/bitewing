#!/bin/bash
# Installs the "Music" tab plugin into KOReader from PortMaster, on any
# system PortMaster supports (Knulli, Batocera, ROCKNIX, ArkOS, AmberELEC,
# muOS, TrimUI, spruce, ...).
#
# How to use:
#   1. Copy this file AND the "bitewing.koplugin" folder into the
#      "ports" folder on your SD card (e.g. /userdata/roms/ports on Knulli,
#      /roms/ports on ROCKNIX and ArkOS, /mnt/mmc/ports on muOS).
#   2. On the handheld: Ports -> "Install Bitewing".
#   3. Open KOReader. There is a new music-note tab in the top menu.
#
# The installer cleans up after itself, so it disappears from Ports once done.
# A log is saved to /userdata/system/logs/bitewing-install.log

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/bitewing.koplugin"
# Tests point this at a fake SD card.
ROOT="${BITEWING_ROOT:-}"
LOG_DIR="$ROOT/userdata/system/logs"
[ -d "$ROOT/userdata" ] || LOG_DIR="$HERE"
mkdir -p "$LOG_DIR" 2>/dev/null || LOG_DIR=/tmp
LOG="$LOG_DIR/bitewing-install.log"

say() {
    echo "$*"
    echo "$*" >> "$LOG"
    # Show progress on screen when launched from the Ports menu.
    [ -w /dev/tty1 ] && echo "$*" > /dev/tty1 2>/dev/null
}

: > "$LOG"
say "== Bitewing installer =="

if [ ! -f "$SRC/main.lua" ]; then
    say "ERROR: the bitewing.koplugin folder must be next to this script."
    sleep 5
    exit 1
fi

# PortMaster's KOReader uses gptokeyb to turn buttons into keys (koreader.gptk).
# gptokeyb names the face buttons by position: a = bottom, b = right,
# x = left, y = top (B, A, Y and X on Nintendo-style handhelds such as
# Anbernic's). Stock: a and x select, select is Back, the d-pad's left/right
# send page keys (F6/F7: they don't move sideways in the library), and L1/L2
# and R1/R2 send left/right. Bitewing makes it:
#   L1=F8, R1=F9, L2=F10, R2=F11   the shoulder buttons, for music
#   d-pad left/right = left/right  moves everywhere, like the joystick (and
#                                  still turns pages in books)
#   a (bottom, B) = enter          select
#   b (right, A)  = esc            back
#   x (left, Y), select            nothing
# Start (KOReader's menu) and the menu/hotkey button stay as they are.
# The original is kept as *.before-bitewing.
patch_gptk() {
    local g="$1"
    [ -f "$g" ] || return 1
    [ -f "$g.before-bitewing" ] || cp "$g" "$g.before-bitewing"
    [ -n "$(tail -c1 "$g")" ] && echo >> "$g"
    for pair in l1:f8 r1:f9 l2:f10 r2:f11 left:left right:right a:enter b:esc x: select:; do
        b="${pair%%:*}"
        k="${pair##*:}"
        if [ -z "$k" ]; then
            sed -i -E "/^[[:space:]]*$b[[:space:]]*=/d" "$g"
        elif grep -qE "^[[:space:]]*$b[[:space:]]*=" "$g"; then
            sed -i -E "s/^[[:space:]]*$b[[:space:]]*=.*/$b = $k/" "$g"
        else
            echo "$b = $k" >> "$g"
        fi
    done
    return 0
}

# Find every KOReader install: a folder holding reader.lua and plugins/.
# PortMaster puts KOReader in <ports folder>/koreader/koreader; where the
# ports folder is depends on the system (see PortMaster's control.txt).
FOUND=0
SEEN=" "
PORTS_DIRS=""
# Next to the installer, and the folder above it (never the whole card).
SEARCH_ROOTS="$HERE"
[ "$(dirname "$HERE")" != "/" ] && SEARCH_ROOTS="$SEARCH_ROOTS $(dirname "$HERE")"
for d in /userdata/roms/ports /userdata/system \
         /roms/ports /roms2/ports /storage/roms/ports \
         /mnt/mmc/ports /mnt/sdcard/ports /mnt/mmc/ROMS /mnt/sdcard/ROMS \
         /mnt/SDCARD/Data/ports /mnt/SDCARD/Roms/ports /mnt/SDCARD/Roms \
         /mnt/sdcard/Roms/PORTS64 /mnt/sdcard/MIYOO_EX /mnt/SDCARD; do
    SEARCH_ROOTS="$SEARCH_ROOTS $ROOT$d"
done
for root in $SEARCH_ROOTS; do
    [ -d "$root" ] || continue
    while IFS= read -r reader; do
        KO_DIR="$(cd "$(dirname "$reader")" && pwd)"
        [ -d "$KO_DIR/plugins" ] || continue
        case "$SEEN" in *" $KO_DIR "*) continue ;; esac
        SEEN="$SEEN$KO_DIR "
        # Skip our own source folder if someone nested it oddly.
        case "$KO_DIR" in "$HERE"*bitewing*) continue ;; esac
        DEST="$KO_DIR/plugins/bitewing.koplugin"
        [ "$(cd "$SRC" && pwd)" = "$(cd "$DEST" 2>/dev/null && pwd)" ] && continue
        rm -rf "$DEST"
        if cp -r "$SRC" "$DEST"; then
            mkdir -p "$KO_DIR/resources/icons/mdlight"
            cp "$SRC/icons/appbar.music.svg" "$KO_DIR/resources/icons/mdlight/" 2>/dev/null
            say "Installed into: $KO_DIR"
            FOUND=$((FOUND + 1))
            PORTS_DIRS="$PORTS_DIRS $(dirname "$(dirname "$KO_DIR")")"
            GPTK_DONE=0
            for g in "$(dirname "$KO_DIR")/koreader.gptk" "$KO_DIR/koreader.gptk"; do
                if patch_gptk "$g"; then
                    say "Buttons set up: $g"
                    GPTK_DONE=1
                fi
            done
            [ "$GPTK_DONE" -eq 1 ] || say "Note: no koreader.gptk found next to $KO_DIR (buttons unchanged)."
        else
            say "ERROR: could not copy into $KO_DIR"
        fi
    done < <(find "$root" -maxdepth 6 -type f -name reader.lua -path '*oreader*' 2>/dev/null | sort -u)
done

if [ "$FOUND" -eq 0 ]; then
    say "ERROR: KOReader was not found."
    say "Install KOReader from PortMaster first, then run this again."
    sleep 8
    exit 1
fi

# A place for music (Bitewing opens this folder by default; the same rule
# is in main.lua): /userdata/music on Knulli/Batocera, otherwise a "music"
# folder next to the ports folder (e.g. /roms/music, /mnt/mmc/music). Only
# made when there is no music folder yet, so an existing library is kept.
MUSIC_DIR=""
for m in "$ROOT/userdata/music" "$ROOT/userdata/Music"; do
    [ -d "$m" ] && MUSIC_DIR="$m" && break
done
if [ -z "$MUSIC_DIR" ] && [ -d "$ROOT/userdata" ]; then
    MUSIC_DIR="$ROOT/userdata/music"
fi
if [ -z "$MUSIC_DIR" ]; then
    set -- $PORTS_DIRS
    BASE="$(dirname "$1")"
    for m in "$BASE/music" "$BASE/Music" "$BASE/MUSIC"; do
        [ -d "$m" ] && MUSIC_DIR="$m" && break
    done
    [ -n "$MUSIC_DIR" ] || MUSIC_DIR="$BASE/music"
fi
if [ ! -d "$MUSIC_DIR" ]; then
    mkdir -p "$MUSIC_DIR/Albums" && say "Created $MUSIC_DIR/Albums - put one folder per album there."
else
    say "Music folder: $MUSIC_DIR"
fi

if command -v mpv >/dev/null 2>&1 || [ -x /usr/bin/mpv ] || [ -x /usr/local/bin/mpv ]; then
    say "mpv found: OK"
else
    say "WARNING: mpv was not found, so music cannot play."
    say "Bitewing plays music with the mpv player, which this system doesn't seem to have."
fi

say "Done! Open KOReader: L1/R1 = previous/next song, R2 = play/pause, L2 = music panel."
say "B selects, A goes back, and the d-pad moves in every direction."
say "More options: the music-note tab in the top menu (Start button)."

# Clean up so the installer no longer shows in Ports.
if [ "$FOUND" -gt 0 ] && [ -z "$KEEP_INSTALLER" ]; then
    case "$HERE" in
        */ports|*/ports/*|*/PORTS|*/Ports|*/PORTS64)
            rm -rf "$SRC"
            rm -f "$0"
            # Ask EmulationStation to refresh its lists (ignored if unavailable).
            (command -v curl >/dev/null && curl -s -m 3 http://127.0.0.1:1234/reloadgames >/dev/null) 2>/dev/null
            ;;
    esac
fi
sleep 3
exit 0
