#!/bin/bash
# Installs the "Music" tab plugin into KOReader (PortMaster) on Knulli.
#
# How to use:
#   1. Copy this file AND the "bitewing.koplugin" folder into the
#      "ports" folder on your SD card (/userdata/roms/ports).
#   2. On the handheld: Ports -> "Install Bitewing".
#   3. Open KOReader. There is a new music-note tab in the top menu.
#
# The installer cleans up after itself, so it disappears from Ports once done.
# A log is saved to /userdata/system/logs/bitewing-install.log

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/bitewing.koplugin"
LOG_DIR=/userdata/system/logs
[ -d /userdata ] || LOG_DIR=/tmp
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/bitewing-install.log"
MUSIC_DIR=/userdata/music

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
# Stock: L1/L2 send "left" and R1/R2 send "right" (the same page turns as the
# d-pad). Give each shoulder button its own key so the plugin can use them for
# music: L1=F8, R1=F9, L2=F10, R2=F11. The original is kept as *.before-bitewing.
patch_gptk() {
    local g="$1"
    [ -f "$g" ] || return 1
    [ -f "$g.before-bitewing" ] || cp "$g" "$g.before-bitewing"
    [ -n "$(tail -c1 "$g")" ] && echo >> "$g"
    for pair in l1:f8 r1:f9 l2:f10 r2:f11; do
        b="${pair%%:*}"
        k="${pair##*:}"
        if grep -qE "^[[:space:]]*$b[[:space:]]*=" "$g"; then
            sed -i -E "s/^[[:space:]]*$b[[:space:]]*=.*/$b = $k/" "$g"
        else
            echo "$b = $k" >> "$g"
        fi
    done
    return 0
}

# Find every KOReader install: a folder holding reader.lua and plugins/.
FOUND=0
SEEN=" "
SEARCH_ROOTS="/userdata/roms/ports /userdata/system /userdata/roms /roms/ports /storage/roms/ports /mnt/SDCARD"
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
            GPTK_DONE=0
            for g in "$(dirname "$KO_DIR")/koreader.gptk" "$KO_DIR/koreader.gptk"; do
                if patch_gptk "$g"; then
                    say "Shoulder buttons set up: $g"
                    GPTK_DONE=1
                fi
            done
            [ "$GPTK_DONE" -eq 1 ] || say "Note: no koreader.gptk found next to $KO_DIR (shoulder buttons unchanged)."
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

# A place for music (Bitewing opens this folder by default). Only made when
# there is no music folder yet, so an existing library is left as it is.
if [ -d /userdata ] && [ ! -d "$MUSIC_DIR" ]; then
    mkdir -p "$MUSIC_DIR/Albums" && say "Created $MUSIC_DIR/Albums - put one folder per album there."
fi

if command -v mpv >/dev/null 2>&1 || [ -x /usr/bin/mpv ]; then
    say "mpv found: OK"
else
    say "WARNING: mpv was not found, so music cannot play."
    say "Knulli normally includes it; please update Knulli."
fi

say "Done! Open KOReader: L1/R1 = previous/next song, R2 = play/pause, L2 = music panel."
say "More options: the music-note tab in the top menu (Start button)."

# Clean up so the installer no longer shows in Ports.
if [ "$FOUND" -gt 0 ] && [ -z "$KEEP_INSTALLER" ]; then
    case "$HERE" in
        */roms/ports|*/roms/ports/*)
            rm -rf "$SRC"
            rm -f "$0"
            # Ask EmulationStation to refresh its lists (ignored if unavailable).
            (command -v curl >/dev/null && curl -s -m 3 http://127.0.0.1:1234/reloadgames >/dev/null) 2>/dev/null
            ;;
    esac
fi
sleep 3
exit 0
