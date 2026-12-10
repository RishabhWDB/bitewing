#!/bin/bash
# Removes the Bitewing plugin and restores the original button mapping.
# Copy into /userdata/roms/ports and run it from Ports (or over SSH).
for root in /userdata/roms/ports /userdata/system /roms/ports /storage/roms/ports /mnt/SDCARD; do
    [ -d "$root" ] || continue
    find "$root" -maxdepth 7 -type d -name bitewing.koplugin -path '*plugins*' 2>/dev/null | while IFS= read -r d; do
        rm -rf "$d" && echo "Removed $d"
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
case "$(cd "$(dirname "$0")" && pwd)" in */roms/ports*) rm -f "$0" ;; esac
sleep 3
