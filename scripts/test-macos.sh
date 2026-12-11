#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/.build/module-cache"
xcrun swiftc -swift-version 5 -module-cache-path "$ROOT/.build/module-cache" \
  "$ROOT/macos/Sources/WatermarkEngine.swift" "$ROOT/macos/Tests/EngineTests.swift" \
  -o "$ROOT/.build/engine-tests"
"$ROOT/.build/engine-tests"
