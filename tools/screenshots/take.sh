#!/bin/bash
# Takes the README screenshots by running the real KOReader (official Linux
# build) with Bitewing on a virtual 720x480 screen, the RG34XXSP's resolution.
# Output: docs/screenshots/*.png
set -e
cd "$(dirname "$0")"
ROOT="$(cd ../.. && pwd)"
CACHE="$PWD/.cache"
mkdir -p "$CACHE"
case "$(uname -m)" in arm64|aarch64) ARCH=arm64 ;; *) ARCH=x86_64 ;; esac
VERSION="${KOREADER_VERSION:-v2026.07.1}"
TARBALL="koreader-linux-$ARCH-$VERSION.tar.xz"
if [ ! -f "$CACHE/$TARBALL" ]; then
    echo "Downloading KOReader $VERSION ($ARCH)..."
    curl -fL -o "$CACHE/$TARBALL" "https://github.com/koreader/koreader/releases/download/$VERSION/$TARBALL"
fi
docker build -q -t bitewing-screenshots . >/dev/null
mkdir -p "$ROOT/docs/screenshots"
docker run --rm \
    -e TARBALL="$TARBALL" \
    -v "$ROOT":/src:ro \
    -v "$CACHE":/dl:ro \
    -v "$PWD/capture.sh":/capture.sh:ro \
    -v "$ROOT/docs/screenshots":/out \
    bitewing-screenshots bash /capture.sh
echo "Screenshots saved to docs/screenshots/"
