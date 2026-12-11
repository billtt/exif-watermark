#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/EXIF Watermark.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/.build/module-cache"
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$ROOT/.build/module-cache" \
  "$ROOT/macos/Sources/WatermarkEngine.swift" "$ROOT/macos/Sources/PhotoThumbnail.swift" \
  "$ROOT/macos/Sources/WatermarkApp.swift" \
  -o "$APP/Contents/MacOS/EXIFWatermark"
cp -X "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
cp -X "$ROOT/sig.png" "$ROOT/RobotoMono.ttf" "$ROOT/watermark-sony.png" \
  "$ROOT/watermark-hasselblad.png" "$APP/Contents/Resources/"
bash "$ROOT/scripts/build-icon.sh"
cp -X "$ROOT/.build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
codesign --force --sign - "$APP"
printf 'Built: %s\n' "$APP"
