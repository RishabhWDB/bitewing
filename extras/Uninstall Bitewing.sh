#!/bin/bash
# Removes the Bitewing plugin and restores the original button mapping.
# Copy into your ports folder (where you ran the installer) and run it from
# Ports (or over SSH).
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${BITEWING_ROOT:-}"
PARENT="$(dirname "$HERE")"
[ "$PARENT" = "/" ] && PARENT="$HERE" # never search the whole card
for root in "$HERE" "$PARENT" "$ROOT/userdata/roms/ports" "$ROOT/userdata/system" \
            "$ROOT/roms/ports" "$ROOT/roms2/ports" "$ROOT/storage/roms/ports" \
            "$ROOT/mnt/mmc/ports" "$ROOT/mnt/sdcard/ports" "$ROOT/mnt/mmc/ROMS" "$ROOT/mnt/sdcard/ROMS" \
            "$ROOT/mnt/SDCARD/Data/ports" "$ROOT/mnt/SDCARD/Roms" "$ROOT/mnt/sdcard/Roms/PORTS64" \
            "$ROOT/mnt/sdcard/MIYOO_EX" "$ROOT/mnt/SDCARD"; do
    [ -d "$root" ] || continue
    find "$root" -maxdepth 7 -type d -name bitewing.koplugin -path '*plugins*' 2>/dev/null | while IFS= read -r d; do
        rm -rf "$d" && echo "Removed $d"
        # The Music tab's icon (not one of KOReader's own).
        rm -f "$(dirname "$(dirname "$d")")/resources/icons/mdlight/appbar.music.svg"
    done
    find "$root" -maxdepth 6 -type f -name 'koreader.gptk.before-bitewing' 2>/dev/null | while IFS= read -r b; do
        mv -f "$b" "${b%.before-bitewing}" && echo "Restored ${b%.before-bitewing}"
    done
done
# Put Knulli's lid setting back if Bitewing still had it (normally it is
# restored as soon as the music stops).
if [ -f /userdata/system/.bitewing-lid ]; then
    read -r MODE _ < /userdata/system/.bitewing-lid
    case "$MODE" in
        suspend|shutdown|dispoff|none) batocera-settings-set system.lid "$MODE" && echo "Restored lid setting: $MODE" ;;
    esac
    rm -f /userdata/system/.bitewing-lid
fi
rm -f /var/run/battery-saver/bitewing.pause
case "$HERE" in */ports|*/ports/*|*/PORTS|*/Ports|*/PORTS64) rm -f "$0" ;; esac
sleep 3
