#!/bin/zsh
set -euo pipefail

# Regenerates the app icon master and every size required by the asset catalog.
# Run from the repository root: ./Scripts/generate_app_icons.sh

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

swift Scripts/generate_app_icon.swift

BASE="PrettyNotch/Resources/Assets.xcassets/AppIcon.appiconset"
sips -z 16 16 "$BASE/icon_1024.png" --out "$BASE/icon_16.png" >/dev/null
sips -z 32 32 "$BASE/icon_1024.png" --out "$BASE/icon_32.png" >/dev/null
sips -z 64 64 "$BASE/icon_1024.png" --out "$BASE/icon_64.png" >/dev/null
sips -z 128 128 "$BASE/icon_1024.png" --out "$BASE/icon_128.png" >/dev/null
sips -z 256 256 "$BASE/icon_1024.png" --out "$BASE/icon_256.png" >/dev/null
sips -z 512 512 "$BASE/icon_1024.png" --out "$BASE/icon_512.png" >/dev/null

echo "App icon set regenerated."
