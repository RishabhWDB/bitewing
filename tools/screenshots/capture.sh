#!/bin/bash
# Runs inside the screenshot container: walks through the UI at the
# RG34XXSP's 720x480 and saves the README screenshots to /out.
source /setup.sh
start_koreader 720 480  # the RG34XXSP's screen
shot()  { import -window root "/out/$1.png"; echo "  $1.png"; }
key()   { for k in "$@"; do xdotool key --window "$WIN" "$k"; sleep 0.7; done; }  # F8-F11 = L1 R1 L2 R2
tap()   { xdotool mousemove "$1" "$2" click 1; sleep 0.9; }

shot welcome
key Return
key F11; sleep 0.8;                         shot reading        # R2: play
key F10; sleep 0.8;                         shot music-panel    # L2: music panel
key F10 F1; tap 390 21;                     shot music-tab      # Start, then the Music tab
tap 90 ${ALBUMS_Y:-266}; sleep 0.5;         shot albums         # Albums
tap 150 ${ALBUM_Y:-111};                    shot album          # an album
tap 70 111; sleep 1.5; key F10; tap 219 386; shot up-next       # Play album, then Up next
key Escape F1; tap 390 21; tap 420 429; tap 90 ${SETTINGS_Y:-225}; shot settings   # Music settings
tap 100 143;                                shot shoulder-buttons
# Overview image for the top of the README.
montage /out/reading.png /out/music-panel.png /out/music-tab.png /out/albums.png \
    -tile 2x2 -geometry 720x480+6+6 -background "#d0d0d0" /out/overview.png && echo "  overview.png"
if grep -i "bitewing" /tmp/koreader.log | grep -v "Applying patch"; then echo "Bitewing logged warnings (see above)"; fi
