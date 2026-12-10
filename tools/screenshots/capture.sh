#!/bin/bash
# Runs inside the screenshot container: sets up KOReader + Bitewing + sample
# content, then walks through the UI and saves screenshots to /out.
set -e
mkdir -p /ko && tar xJf "/dl/$TARBALL" -C /ko
KO=/ko/lib/koreader
cp -r /src/bitewing.koplugin $KO/plugins/
cat > $KO/settings.reader.lua <<'LUA'
return { ["quickstart_shown_version"] = 999999999, ["color_rendering"] = true, ["home_dir"] = "/books", ["lastdir"] = "/books" }
LUA

# Sample music: generated tones with made-up names.
tone() { ffmpeg -loglevel error -f lavfi -i "sine=frequency=$1:duration=$2" -metadata title="$3" -metadata artist="$4" -metadata album="$5" "$6"; }
A="/userdata/music/Neon Harbor - Night Drive"; B="/userdata/music/Amber Fields - Quiet Hours"
mkdir -p "$A" "$B" /userdata/music/Playlists
tone 220 214 "City Lights" "Neon Harbor" "Night Drive" "$A/01 City Lights.mp3"
tone 247 187 "Late Exit" "Neon Harbor" "Night Drive" "$A/02 Late Exit.mp3"
tone 262 242 "Overpass" "Neon Harbor" "Night Drive" "$A/03 Overpass.mp3"
tone 294 199 "Slow Signal" "Neon Harbor" "Night Drive" "$A/04 Slow Signal.mp3"
tone 330 225 "Morning Tea" "Amber Fields" "Quiet Hours" "$B/01 Morning Tea.flac"
tone 349 251 "Rain on Glass" "Amber Fields" "Quiet Hours" "$B/02 Rain on Glass.flac"
tone 392 176 "Paper Boats" "Amber Fields" "Quiet Hours" "$B/03 Paper Boats.flac"
printf 'Neon Harbor - Night Drive/01 City Lights.mp3\nAmber Fields - Quiet Hours/02 Rain on Glass.flac\n' > "/userdata/music/Playlists/Reading Mix.m3u"

# A short original story to read.
mkdir -p /books
cat > "/books/The Lighthouse Keeper.html" <<'HTML'
<html><head><meta charset="utf-8"><title>The Lighthouse Keeper</title></head><body>
<h2>Chapter One</h2>
<p>The lamp had to be lit an hour before dusk, and Mara had never once been late. She climbed the hundred and twelve steps with a tin of oil in one hand and a paperback in the other, counting the windows as she passed them, the way her grandfather had taught her.</p>
<p>From the gallery she could see the whole of the bay: the fishing boats nosing home, the gulls arguing over the harbour wall, the long grey line where the sea gave up and became sky. The wind smelled of salt and diesel and, faintly, of the bakery on Quay Street.</p>
<p>She trimmed the wick, wiped the great lens with a soft cloth, and sat down on the iron bench to wait. There was always a little time between the work and the dark, and she spent it reading. Tonight it was a story about a girl who sailed alone around the world, which felt both very far away and not far at all.</p>
<p>When the sun touched the water she stood, struck the match, and watched the flame catch and steady. The beam swung out over the waves, once, twice, three times, and somewhere out there a sailor she would never meet looked up and knew exactly where he was.</p>
<p>Mara smiled, sat back down, and turned the page.</p>
</body></html>
HTML

export DISPLAY=:99
Xvfb :99 -screen 0 720x480x24 -nolisten tcp >/dev/null 2>&1 &
sleep 1
cd $KO
EMULATE_READER_W=720 EMULATE_READER_H=480 ./reader.lua "/books/The Lighthouse Keeper.html" > /tmp/koreader.log 2>&1 &
sleep 8

WIN=$(xdotool search --name KOReader | head -1)
shot()  { import -window root "/out/$1.png"; echo "  $1.png"; }
key()   { for k in "$@"; do xdotool key --window "$WIN" "$k"; sleep 0.7; done; }  # F8-F11 = L1 R1 L2 R2
tap()   { xdotool mousemove "$1" "$2" click 1; sleep 0.9; }

shot welcome
key Return
key F11; sleep 0.8;                         shot reading        # R2: play
key F10; sleep 0.8;                         shot music-panel    # L2: music panel
key F10 F1; tap 390 21;                     shot music-tab      # Start, then the Music tab
tap 90 266; sleep 0.5;                      shot browse         # Browse music
tap 150 111;                                shot album          # an album
tap 70 111; sleep 1.5; key F10; tap 219 386; shot up-next       # Play all, then Up next
key Escape F1; tap 390 21; tap 420 429; tap 90 184; shot settings          # Music settings
tap 100 143;                                shot shoulder-buttons
# Overview image for the top of the README.
montage /out/reading.png /out/music-panel.png /out/music-tab.png /out/browse.png \
    -tile 2x2 -geometry 720x480+6+6 -background "#d0d0d0" /out/overview.png && echo "  overview.png"
if grep -i "bitewing" /tmp/koreader.log; then echo "Bitewing logged warnings (see above)"; fi
