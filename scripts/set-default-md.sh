#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="${1:-$HOME/Applications/MDLight.app}"

if [[ ! -d "$APP_PATH" ]]; then
  APP_PATH="$("$ROOT_DIR/scripts/install.sh")"
fi

BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PATH/Contents/Info.plist")"
/usr/bin/swift "$ROOT_DIR/scripts/set-default-md.swift" "$APP_PATH" "$BUNDLE_ID"
