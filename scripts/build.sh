#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MDLight"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ARCH="$(uname -m)"
TARGET="$ARCH-apple-macosx13.0"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
compression_tool -encode -a lzfse -i "$ROOT_DIR/Resources/mermaid.min.js" -o "$RESOURCES_DIR/mermaid.min.js.lzfse"
cp "$ROOT_DIR/Resources/Mermaid-LICENSE.txt" "$RESOURCES_DIR/Mermaid-LICENSE.txt"

swiftc \
  -Osize \
  -whole-module-optimization \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  -module-name "$APP_NAME" \
  -target "$TARGET" \
  -framework AppKit \
  -framework WebKit \
  "$ROOT_DIR"/Sources/MDLight/*.swift \
  -o "$MACOS_DIR/$APP_NAME"

strip -x "$MACOS_DIR/$APP_NAME"
codesign --force --deep --sign - "$APP_DIR" >/dev/null

echo "$APP_DIR"
