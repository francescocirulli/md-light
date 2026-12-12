#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD_DIR="$ROOT_DIR/build/tests"
TEST_BINARY="$TEST_BUILD_DIR/JSONRendererTests"

mkdir -p "$TEST_BUILD_DIR/ModuleCache"

swiftc \
  -parse-as-library \
  -module-cache-path "$TEST_BUILD_DIR/ModuleCache" \
  -framework AppKit \
  -framework WebKit \
  "$ROOT_DIR/Sources/MDLight/DocumentFormat.swift" \
  "$ROOT_DIR/Sources/MDLight/ReviewComment.swift" \
  "$ROOT_DIR/Sources/MDLight/RecentDocumentsStore.swift" \
  "$ROOT_DIR/Sources/MDLight/DocumentRendering.swift" \
  "$ROOT_DIR/Sources/MDLight/ReadingSettings.swift" \
  "$ROOT_DIR/Sources/MDLight/CodeHighlighter.swift" \
  "$ROOT_DIR/Sources/MDLight/MermaidRenderer.swift" \
  "$ROOT_DIR/Sources/MDLight/MarkdownRenderer.swift" \
  "$ROOT_DIR/Sources/MDLight/JSONRenderer.swift" \
  "$ROOT_DIR/Sources/MDLight/DocumentRenderer.swift" \
  "$ROOT_DIR/Tests/ReviewTests.swift" \
  "$ROOT_DIR/Tests/MarkdownRendererTests.swift" \
  "$ROOT_DIR/Tests/JSONRendererTests.swift" \
  -o "$TEST_BINARY"

cd "$ROOT_DIR"
"$TEST_BINARY"
