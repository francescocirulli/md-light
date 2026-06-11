#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
ICONSET="$TMP_DIR/AppIcon.iconset"
MASTER="$TMP_DIR/icon-1024.png"

mkdir -p "$ICONSET"
swift "$ROOT_DIR/scripts/make-icon.swift" "$MASTER" >/dev/null

for size in 16 32 128 256 512; do
  sips -z $size $size "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$ICONSET" -o "$ROOT_DIR/Resources/AppIcon.icns"
rm -rf "$TMP_DIR"

echo "$ROOT_DIR/Resources/AppIcon.icns"
