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

# Install the CLI where possible without sudo.
CLI_SRC="$ROOT_DIR/scripts/mdlight"
if [ -w /usr/local/bin ] || { [ ! -e /usr/local/bin ] && mkdir -p /usr/local/bin 2>/dev/null; }; then
  cp "$CLI_SRC" /usr/local/bin/mdlight && chmod +x /usr/local/bin/mdlight
  echo "CLI installed: /usr/local/bin/mdlight" >&2
else
  mkdir -p "$HOME/.local/bin"
  cp "$CLI_SRC" "$HOME/.local/bin/mdlight" && chmod +x "$HOME/.local/bin/mdlight"
  echo "CLI installed: $HOME/.local/bin/mdlight (ensure it is on your PATH)" >&2
fi

echo "$DEST_APP"
