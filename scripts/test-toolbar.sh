#!/bin/zsh
set -euo pipefail
setopt extendedglob
cd "$(dirname "$0")/.."
mkdir -p build/tests/ModuleCache
swiftc -parse-as-library -module-cache-path build/tests/ModuleCache \
    Sources/MDLight/*.swift~*/main.swift Tests/ToolbarTests.swift \
    -o build/tests/ToolbarTests
build/tests/ToolbarTests
