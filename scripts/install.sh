#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MDLight"
DEST_DIR="$HOME/Applications"
DEST_APP="$DEST_DIR/$APP_NAME.app"

APP_DIR="$("$ROOT_DIR/scripts/build.sh")"
mkdir -p "$DEST_DIR"
rm -rf "$DEST_APP"
cp -R "$APP_DIR" "$DEST_APP"

echo "$DEST_APP"
