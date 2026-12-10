#!/bin/bash
# Runs inside the test container (started by tests/run.sh).
# Mounted: /src = repo, /stubs = KOReader stand-ins, /test.lua = plugin test,
#          /ko = KOReader source, /pm = PortMaster's koreader.gptk
set -e
FAILS=0
check() { # check "<description>" <command...>
    local desc="$1"; shift
    if "$@"; then echo "  ok   $desc"; else echo "  FAIL $desc"; FAILS=$((FAILS + 1)); fi
}

# Test music, laid out like a real library: Music/Albums/<album>/<songs>.
# Tags deliberately disagree with the file/folder names (names must win),
# except "Track 01", whose name says nothing (its tag must be used).
mkdir -p "/music/Albums/Album A" "/music/Albums/Album B" "/music/Albums/Artist X/Album C" /music/Singles
gen() { ffmpeg -loglevel error -f lavfi -i "sine=frequency=$1:duration=40" -metadata title="$2" -metadata artist="$3" -metadata album="$4" "$5"; }
gen 440 "Tag One" "Test Artist" "Tag Album" "/music/Albums/Album A/01 First Light.mp3"
gen 550 "Tag Two" "Test Artist" "Tag Album" "/music/Albums/Album A/02 - Second Wind.flac"
ffmpeg -loglevel error -f lavfi -i "sine=frequency=660:duration=40" "/music/Albums/Album B/untagged song 2.ogg"
ffmpeg -loglevel error -f lavfi -i "sine=frequency=770:duration=40" "/music/Albums/Album B/untagged song 10.ogg"
gen 990 "Gamma" "Test Artist" "Tag C" "/music/Albums/Artist X/Album C/Track 01.mp3"
gen 880 "Beta" "Other" "Single" "/music/Singles/beta.mp3"
printf '#EXTM3U\nSingles/beta.mp3\nAlbums/Album A/01 First Light.mp3\n' > /music/mix.m3u

echo "### plugin"
mkdir -p /ko-root/resources/icons/mdlight && cd /ko-root
cp -r /src/bitewing.koplugin /plugin
luajit /test.lua || FAILS=$((FAILS + 1))

echo; echo "### watchdog: mpv must stop when KOReader's process dies"
sleep 300 & FAKE=$!
sh /plugin/mpv-launch.sh $FAKE /tmp/wd.sock 50 /tmp/wd.log >/dev/null 2>&1 &
sleep 1.5
# "[/]usr" keeps pgrep from matching its own command line.
mpv_up() { pgrep -f "[/]usr/bin/mpv.*input-ipc-server=/tmp/wd.sock" >/dev/null; }
check "mpv running" mpv_up
kill $FAKE
sleep 4
check "mpv stopped after KOReader died" bash -c "! pgrep -f '[/]usr/bin/mpv.*input-ipc-server=/tmp/wd.sock' >/dev/null"

echo; echo "### watchdog: Knulli's lid setting is put back if KOReader crashes"
mkdir -p /tmp/fakebin
printf '#!/bin/sh\necho "$@" >> /tmp/settings.log\n' > /tmp/fakebin/batocera-settings-set
printf '#!/bin/sh\necho "$@" >> /tmp/brightness.log\n' > /tmp/fakebin/batocera-brightness
chmod +x /tmp/fakebin/*
sleep 300 & FAKE=$!
echo "dispoff $FAKE" > /tmp/lidsave
touch /tmp/bitewing.pause
PATH=/tmp/fakebin:$PATH BITEWING_LID_SAVE=/tmp/lidsave BITEWING_PAUSE_FILE=/tmp/bitewing.pause \
    sh /plugin/mpv-launch.sh $FAKE /tmp/wd2.sock 50 /tmp/wd2.log >/dev/null 2>&1 &
sleep 1.5
kill $FAKE
sleep 4
check "lid action restored to the user's choice" grep -qx "system.lid dispoff" /tmp/settings.log
check "lid backup removed" test ! -e /tmp/lidsave
check "battery-saver pause removed" test ! -e /tmp/bitewing.pause
check "screen turned back on" grep -qx "dispon" /tmp/brightness.log

echo; echo "### installer, run from the Ports folder"
PORTS=/userdata/roms/ports
KO=$PORTS/koreader/koreader
G=$PORTS/koreader/koreader.gptk
mkdir -p $KO/plugins $KO/resources/icons/mdlight
touch $KO/reader.lua
cp /pm/koreader.gptk $G
cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" $PORTS/
bash "$PORTS/Install Bitewing.sh" | sed 's/^/     /'
check "plugin installed" test -f $KO/plugins/bitewing.koplugin/main.lua
check "tab icon installed" test -f $KO/resources/icons/mdlight/appbar.music.svg
check "/userdata/music/Albums created" test -d /userdata/music/Albums
check "shoulder buttons remapped (L1=F8 R1=F9 L2=F10 R2=F11)" \
    bash -c "grep -qx 'l1 = f8' $G && grep -qx 'r1 = f9' $G && grep -qx 'l2 = f10' $G && grep -qx 'r2 = f11' $G"
check "d-pad and other buttons untouched" \
    bash -c "grep -qx 'left = f6' $G && grep -qx 'right = f7' $G && grep -qx 'select = esc' $G && grep -qx 'start = f1' $G"
check "original kept as koreader.gptk.before-bitewing" cmp -s $G.before-bitewing /pm/koreader.gptk
check "installer removed itself from Ports" \
    bash -c "test ! -e '$PORTS/Install Bitewing.sh' && test ! -e $PORTS/bitewing.koplugin"

echo; echo "### installer, run again (e.g. after a KOReader update)"
cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" $PORTS/
bash "$PORTS/Install Bitewing.sh" > /tmp/second.log
check "backup is still the original" cmp -s $G.before-bitewing /pm/koreader.gptk
check "no duplicate button lines" test "$(grep -c '^l1' $G)" = 1
check "installed once" test "$(grep -c 'Installed into' /tmp/second.log)" = 1

echo; echo "### uninstaller"
cp "/src/extras/Uninstall Bitewing.sh" $PORTS/
mkdir -p /userdata/system && echo "shutdown 1" > /userdata/system/.bitewing-lid
: > /tmp/settings.log
PATH=/tmp/fakebin:$PATH bash "$PORTS/Uninstall Bitewing.sh" | sed 's/^/     /'
check "lid setting left by Bitewing is restored" grep -qx "system.lid shutdown" /tmp/settings.log
check "plugin removed" test ! -e $KO/plugins/bitewing.koplugin
check "original buttons restored" cmp -s $G /pm/koreader.gptk

echo; echo "### installer without KOReader"
rm -rf $PORTS/koreader
cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" /tmp/
check "fails with a clear message" bash -c "! bash '/tmp/Install Bitewing.sh' > /tmp/none.log; grep -q 'KOReader was not found' /tmp/none.log"

echo
if [ "$FAILS" -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "$FAILS FAILED"; exit 1; fi
