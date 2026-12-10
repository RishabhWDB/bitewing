#!/bin/bash
# Sourced by capture.sh and sizes.sh inside the screenshot container: unpacks
# KOReader, adds Bitewing, sample music and a short story to read.
set -e
mkdir -p /ko && tar xJf "/dl/$TARBALL" -C /ko
KO=/ko/lib/koreader
cp -r /src/bitewing.koplugin $KO/plugins/
# Show Bitewing as on the RG34XXSP with Knulli: a lid it can handle. (The
# container has no lid sensor and no Knulli, so it would hide the lid
# option and leave the lid out of the welcome message.) A KOReader user
# patch runs before plugins load, so the plugin gets this module as is.
mkdir -p $KO/patches
cat > $KO/patches/2-bitewing-screenshots.lua <<'LUA'
package.path = "plugins/bitewing.koplugin/?.lua;" .. package.path
local Device = require("bitewing_device")
function Device:lidSupported() return true end
LUA
cat > $KO/settings.reader.lua <<'LUA'
return { ["quickstart_shown_version"] = 999999999, ["color_rendering"] = true, ["home_dir"] = "/books", ["lastdir"] = "/books" }
LUA

# Sample music, laid out like a real library: Music/Albums/<album>/<songs>.
# Generated tones with made-up names.
tone() { ffmpeg -loglevel error -f lavfi -i "sine=frequency=$1:duration=$2" -metadata title="$3" -metadata artist="$4" -metadata album="$5" "$6"; }
A="/userdata/music/Albums/Night Drive"; B="/userdata/music/Albums/Quiet Hours"; C="/userdata/music/Albums/Paper Moons"
mkdir -p "$A" "$B" "$C"
tone 220 214 "City Lights" "Neon Harbor" "Night Drive" "$A/01 City Lights.mp3"
tone 247 187 "Late Exit" "Neon Harbor" "Night Drive" "$A/02 Late Exit.mp3"
tone 262 242 "Overpass" "Neon Harbor" "Night Drive" "$A/03 Overpass.mp3"
tone 294 199 "Slow Signal" "Neon Harbor" "Night Drive" "$A/04 Slow Signal.mp3"
tone 330 225 "Morning Tea" "Amber Fields" "Quiet Hours" "$B/01 Morning Tea.flac"
tone 349 251 "Rain on Glass" "Amber Fields" "Quiet Hours" "$B/02 Rain on Glass.flac"
tone 392 176 "Paper Boats" "Amber Fields" "Quiet Hours" "$B/03 Paper Boats.flac"
tone 440 201 "Lanterns" "Juniper Row" "Paper Moons" "$C/01 Lanterns.mp3"
tone 494 233 "Tin Roof" "Juniper Row" "Paper Moons" "$C/02 Tin Roof.mp3"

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
start_koreader() { # start_koreader <width> <height>
    Xvfb :99 -screen 0 "$1x$2x24" -nolisten tcp >/dev/null 2>&1 &
    XVFB_PID=$!
    sleep 1
    (cd $KO && EMULATE_READER_W="$1" EMULATE_READER_H="$2" ./reader.lua "/books/The Lighthouse Keeper.html" > /tmp/koreader.log 2>&1) &
    sleep 8
    WIN=$(xdotool search --name KOReader | head -1)
}
stop_koreader() {
    pkill -f reader.lua 2>/dev/null || true
    pkill -f "[/]usr/bin/mpv" 2>/dev/null || true
    sleep 2
    kill "$XVFB_PID" 2>/dev/null || true
    sleep 1
}
