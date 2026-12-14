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
printf '#!/bin/sh\necho "$@" >> /tmp/audio.log\n' > /tmp/fakebin/batocera-audio
chmod +x /tmp/fakebin/*
sleep 300 & FAKE=$!
echo "dispoff $FAKE" > /tmp/lidsave
touch /tmp/bitewing.pause /tmp/muted-flag
PATH=/tmp/fakebin:$PATH BITEWING_LID_SAVE=/tmp/lidsave BITEWING_PAUSE_FILE=/tmp/bitewing.pause BITEWING_MUTE_FLAG=/tmp/muted-flag \
    sh /plugin/mpv-launch.sh $FAKE /tmp/wd2.sock 50 /tmp/wd2.log >/dev/null 2>&1 &
sleep 1.5
kill $FAKE
sleep 4
check "lid action restored to the user's choice" grep -qx "system.lid dispoff" /tmp/settings.log
check "lid backup removed" test ! -e /tmp/lidsave
check "battery-saver pause removed" test ! -e /tmp/bitewing.pause
check "screen turned back on" grep -qx "dispon" /tmp/brightness.log
check "sound unmuted (the lid had muted it)" bash -c "grep -qx 'setSystemVolume unmute' /tmp/audio.log && test ! -e /tmp/muted-flag"

echo; echo "### audio: mpv finds PipeWire where each system keeps it"
cat > /tmp/listen.lua <<'LUA'
local ffi = require("ffi")
ffi.cdef[[
int socket(int, int, int);
int bind(int, const void *, unsigned int);
int listen(int, int);
struct bw_un { unsigned short family; char path[108]; };
]]
local fd = ffi.C.socket(1, 1, 0)
local a = ffi.new("struct bw_un"); a.family = 1; ffi.copy(a.path, arg[1])
assert(ffi.C.bind(fd, a, ffi.sizeof(a)) == 0 and ffi.C.listen(fd, 1) == 0)
os.execute("sleep 30")
LUA
mkdir -p /tmp/fakempv
printf '#!/bin/sh\necho "XDG=$XDG_RUNTIME_DIR PULSE=$PULSE_SERVER"\n' > /tmp/fakempv/mpv
chmod +x /tmp/fakempv/mpv
audio_dir() { # audio_dir <dir the system keeps its sockets in>
    mkdir -p "$1"
    luajit /tmp/listen.lua "$1/pipewire-0" & local L=$!
    sleep 0.5
    sleep 30 & local K=$!
    env -u XDG_RUNTIME_DIR -u PULSE_SERVER PATH=/tmp/fakempv:$PATH sh /plugin/mpv-launch.sh $K /tmp/a.sock 50 /tmp/audio.out
    kill $K $L 2>/dev/null; rm -f "$1/pipewire-0"
    grep -q "XDG=$1 " /tmp/audio.out
}
check "Knulli (/var/run)" audio_dir /var/run
check "ROCKNIX (/var/run/0-runtime-dir)" audio_dir /var/run/0-runtime-dir

echo; echo "### mpv built without Lua scripting (Knulli's mpv 0.39)"
# Options that only exist with Lua (--ytdl, --osc, ...) are unknown to such
# an mpv: it quits at once, and with --no-terminal it doesn't say why. This
# stand-in behaves the same way, and is the real mpv otherwise.
mkdir -p /tmp/noluampv /tmp/badmpv
cat > /tmp/noluampv/mpv <<'SH'
#!/bin/sh
quiet=; for a in "$@"; do [ "$a" = "--no-terminal" ] && quiet=1; done
for a in "$@"; do
    case "$a" in
        --ytdl|--ytdl=*|--no-ytdl|--ytdl-format=*|--ytdl-raw-options=*|--osc|--osc=*|--no-osc|--load-*=*)
            n=${a#--}; n=${n%%=*}
            [ -n "$quiet" ] || printf 'Error parsing option %s (option not found)\nSetting commandline option %s failed.\n' "$n" "$a" >&2
            exit 1 ;;
    esac
done
exec /usr/bin/mpv "$@"
SH
cat > /tmp/badmpv/mpv <<'SH'
#!/bin/sh
for a in "$@"; do [ "$a" = "--no-terminal" ] && exit 1; done
echo "Error: something this mpv didn't like" >&2
exit 1
SH
chmod +x /tmp/noluampv/mpv /tmp/badmpv/mpv
nolua_start() {
    sleep 30 & local K=$!
    rm -f /tmp/nolua.sock
    PATH=/tmp/noluampv:$PATH sh /plugin/mpv-launch.sh $K /tmp/nolua.sock 50 /tmp/nolua.log &
    local i; for i in $(seq 1 40); do [ -S /tmp/nolua.sock ] && break; sleep 0.1; done
    local up=1; [ -S /tmp/nolua.sock ] && up=0
    kill $K
    [ $up = 0 ] || sed 's/^/     mpv: /' /tmp/nolua.log
    return $up
}
check "starts, and listens for Bitewing" nolua_start
bad_start() {
    sleep 30 & local K=$!
    PATH=/tmp/badmpv:$PATH sh /plugin/mpv-launch.sh $K /tmp/bad.sock 50 /tmp/bad.log
    kill $K
    grep -q "something this mpv didn't like" /tmp/bad.log && grep -q "exit code 1" /tmp/bad.log
}
check "when mpv won't start, its own error and exit code are in the log" bad_start

echo; echo "### PortMaster's libcrusty.so: KOReader may not open input devices"
# PortMaster runs KOReader with libcrusty.so preloaded and CRUSTY_BLOCK_INPUT=1:
# its open() refuses /dev/input/*. This stand-in does the same for one folder.
cat > /tmp/blockinput.c <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
int open(const char *path, int flags, ...) {
    va_list ap; va_start(ap, flags); int mode = va_arg(ap, int); va_end(ap);
    const char *dir = getenv("BLOCK_INPUT_DIR");
    if (dir && path && strncmp(path, dir, strlen(dir)) == 0) { errno = ENOTTY; return -1; }
    int (*real_open)(const char *, int, ...) = dlsym(RTLD_NEXT, "open");
    return real_open(path, flags, mode);
}
C
gcc -shared -fPIC -o /tmp/blockinput.so /tmp/blockinput.c
mkdir -p /tmp/blockedinput && : > /tmp/blockedinput/event0
cat > /tmp/blocked_open.lua <<'LUA'
package.path = "/plugin/?.lua;/stubs/?.lua;/ko/frontend/?.lua;" .. package.path
local ffi = require("ffi")
local Device = require("bitewing_device")
Device.input_dir, Device.accept_unknown = "/tmp/blockedinput", true
local plain = ffi.C.open("/tmp/blockedinput/event0", 0)
print(string.format("plain open: %d, Bitewing found: %d", plain, Device:open()))
LUA
blocked_open() {
    LD_PRELOAD=/tmp/blockinput.so BLOCK_INPUT_DIR=/tmp/blockedinput luajit /tmp/blocked_open.lua | tee /tmp/blocked.out | sed 's/^/     /'
    grep -qx "plain open: -1, Bitewing found: 1" /tmp/blocked.out
}
check "Bitewing still finds the lid and headphone devices" blocked_open

echo; echo "### other systems: install, music folder, buttons, uninstall"
# Simulated SD cards laid out like PortMaster on each system (ports folder
# locations from PortMaster's control.txt files).
cat > /tmp/default_music.lua <<'LUA'
package.path = "/stubs/?.lua;/ko/frontend/?.lua;" .. package.path
local plugin_dir = arg[1]
package.path = plugin_dir .. "/?.lua;" .. package.path
local Bitewing = dofile(plugin_dir .. "/main.lua")
print(Bitewing.Player.defaultMusicDir())
LUA
system_test() { # system_test <name> <ports dir inside the SD card> <expected music dir>
    local name="$1" ports="$2" music="$3"
    local sd="/sd-$name"
    rm -rf "$sd"
    local ko="$sd$ports/koreader/koreader"
    mkdir -p "$ko/plugins" "$ko/resources/icons/mdlight"
    touch "$ko/reader.lua"
    cp /pm/koreader.gptk "$sd$ports/koreader/koreader.gptk"
    cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" "$sd$ports/"
    BITEWING_ROOT="$sd" bash "$sd$ports/Install Bitewing.sh" > "/tmp/install-$name.log" 2>&1
    check "$name: installed into $ports/koreader/koreader" test -f "$ko/plugins/bitewing.koplugin/main.lua"
    check "$name: shoulder buttons set up" grep -qx 'r2 = f11' "$sd$ports/koreader/koreader.gptk"
    check "$name: music folder $music/Albums created" test -d "$sd$music/Albums"
    check "$name: installer removed itself" test ! -e "$sd$ports/Install Bitewing.sh"
    local got
    got="$(cd "$ko" && luajit /tmp/default_music.lua "$ko/plugins/bitewing.koplugin" 2>/dev/null | tail -1)"
    check "$name: Bitewing opens $music by default (got $got)" test "$got" = "$sd$music"
    cp "/src/extras/Uninstall Bitewing.sh" "$sd$ports/"
    BITEWING_ROOT="$sd" bash "$sd$ports/Uninstall Bitewing.sh" > /dev/null 2>&1
    check "$name: uninstall removes the plugin and restores the buttons" \
        bash -c "test ! -e '$ko/plugins/bitewing.koplugin' && cmp -s '$sd$ports/koreader/koreader.gptk' /pm/koreader.gptk"
    check "$name: uninstall removes the tab icon" test ! -e "$ko/resources/icons/mdlight/appbar.music.svg"
}
system_test rocknix    /storage/roms/ports     /storage/roms/music
system_test arkos      /roms/ports             /roms/music
system_test arkos2card /roms2/ports            /roms2/music
system_test muos       /mnt/mmc/ports          /mnt/mmc/music
system_test muos-sd2   /mnt/sdcard/ports       /mnt/sdcard/music
system_test trimui     /mnt/SDCARD/Data/ports  /mnt/SDCARD/Data/music
system_test spruce     /mnt/SDCARD/Roms/ports  /mnt/SDCARD/Roms/music

echo; echo "### an existing music folder is used, not replaced"
rm -rf /sd-keep && mkdir -p /sd-keep/roms/ports/koreader/koreader/plugins "/sd-keep/roms/Music/My Album"
touch /sd-keep/roms/ports/koreader/koreader/reader.lua
cp /pm/koreader.gptk /sd-keep/roms/ports/koreader/koreader.gptk
cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" /sd-keep/roms/ports/
BITEWING_ROOT=/sd-keep bash "/sd-keep/roms/ports/Install Bitewing.sh" > /tmp/install-keep.log 2>&1
check "uses /roms/Music, creates nothing new" bash -c "grep -q 'Music folder: /sd-keep/roms/Music' /tmp/install-keep.log && test ! -e /sd-keep/roms/music && test ! -e /sd-keep/roms/Music/Albums"
rm -rf /sd-*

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
check "d-pad left/right send Left/Right (moves like the joystick)" \
    bash -c "grep -qx 'left = left' $G && grep -qx 'right = right' $G"
check "B (bottom) selects, A (right) goes back" bash -c "grep -qx 'a = enter' $G && grep -qx 'b = esc' $G"
check "Y (left) and Select do nothing" bash -c "! grep -qE '^[[:space:]]*(x|select)[[:space:]]*=' $G"
check "start, d-pad up/down and the joystick unchanged" \
    bash -c "grep -qx 'start = f1' $G && grep -qx 'up = up' $G && grep -qx 'down = down' $G && grep -qx 'left_analog_left = left' $G && grep -qx 'left_analog_right = right' $G"
check "original kept as koreader.gptk.before-bitewing" cmp -s $G.before-bitewing /pm/koreader.gptk
check "installer removed itself from Ports" \
    bash -c "test ! -e '$PORTS/Install Bitewing.sh' && test ! -e $PORTS/bitewing.koplugin"

echo; echo "### installer, run again (e.g. after a KOReader update)"
cp -r /src/bitewing.koplugin "/src/Install Bitewing.sh" $PORTS/
bash "$PORTS/Install Bitewing.sh" > /tmp/second.log
check "backup is still the original" cmp -s $G.before-bitewing /pm/koreader.gptk
check "no duplicate button lines" bash -c "test \"\$(grep -c '^l1' $G)\" = 1 && test \"\$(grep -c '^b = ' $G)\" = 1 && test \"\$(grep -c '^left = ' $G)\" = 1"
check "Y and Select still do nothing" bash -c "! grep -qE '^[[:space:]]*(x|select)[[:space:]]*=' $G"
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
