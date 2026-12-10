#!/bin/bash
# Runs inside the screenshot container: opens Bitewing at the screen sizes of
# other handhelds, using only buttons (no taps, so it works at every size),
# and saves one overview image per size to /out/sizes.
source /setup.sh
mkdir -p /out/sizes
shot() { import -window root "/tmp/s-$1.png"; }
key()  { for k in "$@"; do xdotool key --window "$WIN" "$k"; sleep 0.8; done; }
for size in ${SIZES:-640x480 752x560 720x720 1280x720 480x320}; do
    w=${size%x*}; h=${size#*x}
    rm -f $KO/settings/bitewing.lua /tmp/s-*.png
    start_koreader "$w" "$h"
    shot 1-welcome
    key Return
    key F11; sleep 0.6;                shot 2-reading    # R2: play
    key F10; sleep 0.6;                shot 3-panel      # L2: music panel
    key Down Down Down Return; sleep 1; shot 4-albums    # panel -> Albums
    key Return; sleep 0.6;             shot 5-album      # first album
    key Escape Escape F10; sleep 0.6;   shot 6-panel-playing
    stop_koreader
    montage /tmp/s-1-welcome.png /tmp/s-2-reading.png /tmp/s-3-panel.png \
            /tmp/s-4-albums.png /tmp/s-5-album.png /tmp/s-6-panel-playing.png \
        -tile 3x2 -geometry "${w}x${h}+6+6" -background "#d0d0d0" "/out/sizes/$size.png"
    echo "  sizes/$size.png"
    if grep -i "bitewing" /tmp/koreader.log | grep -v "Applying patch"; then echo "Bitewing logged warnings at $size (see above)"; fi
done
