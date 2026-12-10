#!/bin/bash
# Runs Bitewing's tests in Docker.
#
# What it checks:
#   - the plugin against a real mpv: play, pause, next/previous, volume,
#     shuffle, repeat, queue, browser, resume where you left off
#   - the Music tab, using KOReader's real menu code
#   - the shoulder buttons (F8-F11) and the d-pad sideways behaviour
#   - mpv is stopped when KOReader dies
#   - the installer and uninstaller, against PortMaster's real koreader.gptk
set -e
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
CACHE="$PWD/.cache"
mkdir -p "$CACHE/pm"
if [ ! -d "$CACHE/koreader" ]; then
    echo "Fetching KOReader source (menu code used by the tests)..."
    git clone --depth 1 -q https://github.com/koreader/koreader.git "$CACHE/koreader"
fi
if [ ! -f "$CACHE/pm/koreader.gptk" ]; then
    curl -fsSL https://raw.githubusercontent.com/PortsMaster/PortMaster-New/main/ports/koreader/koreader/koreader.gptk \
        -o "$CACHE/pm/koreader.gptk"
fi
docker build -q -t bitewing-tests . >/dev/null
docker run --rm \
    -v "$ROOT":/src:ro \
    -v "$PWD/stubs":/stubs:ro \
    -v "$PWD/plugin_test.lua":/test.lua:ro \
    -v "$PWD/container.sh":/run.sh:ro \
    -v "$CACHE/koreader":/ko:ro \
    -v "$CACHE/pm":/pm:ro \
    bitewing-tests timeout 300 bash /run.sh
