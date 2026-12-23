#!/bin/bash
# Builds dist/Promptaway.app. Needs only Apple's Command Line Tools, not Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Promptaway
swift build -c release --product PromptawayBridge
APP=dist/Promptaway.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents"
cp .build/release/Promptaway .build/release/PromptawayBridge "$APP/Contents/MacOS/"
strip -x "$APP/Contents/MacOS/Promptaway" "$APP/Contents/MacOS/PromptawayBridge"
cp packaging/Info.plist "$APP/Contents/"
cp packaging/AppIcon.icns "$APP/Contents/Resources/"
cp packaging/com.promptaway.mac.agent.plist "$APP/Contents/Library/LaunchAgents/"
cp -R web "$APP/Contents/Resources/web"
# Use a developer certificate when there is one. Otherwise sign for this Mac only.
IDENTITY="${PROMPTAWAY_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID/ {print $2; exit}')}"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP/Contents/MacOS/PromptawayBridge"
codesign --force --options runtime --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1 | xargs))"
