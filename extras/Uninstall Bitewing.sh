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
case "$(cd "$(dirname "$0")" && pwd)" in */roms/ports*) rm -f "$0" ;; esac
sleep 3
