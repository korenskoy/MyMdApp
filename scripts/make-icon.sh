#!/usr/bin/env bash
# Regenerates MyMdApp/Resources/AppIcon.icns from AppIcon-Sunset.png.
# Requires only tools bundled with macOS (sips + iconutil).

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/AppIcon-Sunset.png"
ICONSET="$ROOT/build/AppIcon.iconset"
OUTPUT="$ROOT/MyMdApp/Resources/AppIcon.icns"

if [[ ! -f "$SOURCE" ]]; then
    echo "error: source icon not found: $SOURCE" >&2
    exit 1
fi

echo "==> Rendering iconset from $SOURCE"
rm -rf "$ICONSET"
mkdir -p "$ICONSET" "$(dirname "$OUTPUT")"

sips -z 16 16 "$SOURCE" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32 "$SOURCE" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "$SOURCE" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64 "$SOURCE" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "$SOURCE" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256 "$SOURCE" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "$SOURCE" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512 "$SOURCE" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "$SOURCE" --out "$ICONSET/icon_512x512.png" >/dev/null
sips -Z 1024 "$SOURCE" --out "$ICONSET/icon_512x512@2x.png" >/dev/null

echo "==> Building $OUTPUT"
iconutil -c icns "$ICONSET" -o "$OUTPUT"
rm -rf "$ICONSET"
ls -lh "$OUTPUT"
