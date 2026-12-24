#!/bin/bash
# Draws the iPhone app's screens to dist/ios-screens with made-up content. Uses a Mac build of the same code, so it needs no phone or simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/dist/ios-screens"; rm -rf "$OUT"; mkdir -p "$OUT"
xcodebuild -project ios-app/Promptaway.xcodeproj -scheme Promptaway -configuration Debug -destination "generic/platform=macOS,variant=Mac Catalyst" -derivedDataPath dist/ios-mac \
  ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PRODUCT_BUNDLE_IDENTIFIER=com.promptaway.ios.screens -quiet build
PROMPTAWAY_DEMO=home PROMPTAWAY_SCREENS="$OUT" dist/ios-mac/Build/Products/Debug-maccatalyst/Promptaway.app/Contents/MacOS/Promptaway 2>/dev/null
ls "$OUT"
