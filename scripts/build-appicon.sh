#!/usr/bin/env bash
# Regenerate the bundled macOS app icon from the source PNGs.
# Xcode's asset catalog compiler only emitted four icon sizes, so the app uses
# a complete .icns built with iconutil instead.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCES="$ROOT/IconSource"
OUTPUT="$ROOT/CopyCatOffloader/AppIcon.icns"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/AppIcon.iconset"
cp "$SOURCES"/icon_*.png "$TMP/AppIcon.iconset/"
iconutil --convert icns --output "$OUTPUT" "$TMP/AppIcon.iconset"

echo "Rebuilt $OUTPUT"
