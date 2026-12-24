#!/bin/bash
# Builds the iPhone app and installs it on a phone that Xcode knows. Usage: scripts/install-ios.sh [Debug|Release] [device id or name]
# Without a device it uses the first one that's available. Needs Xcode, signed in to an Apple account.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-Release}; DEVICE=${2:-}
TEAM=${PROMPTAWAY_TEAM:-$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject | grep -oE 'OU ?= ?[A-Z0-9]{10}' | grep -oE '[A-Z0-9]{10}$')}
if [ -z "$DEVICE" ]; then
  LIST=$(mktemp); xcrun devicectl list devices -j "$LIST" >/dev/null
  DEVICE=$(python3 - "$LIST" <<'PY'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    h, c = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if h.get("platform") == "iOS" and h.get("reality") == "physical" and c.get("pairingState") == "paired" and c.get("tunnelState") != "unavailable":
        print(h["udid"]); break
PY
); rm -f "$LIST"
fi
[ -n "$DEVICE" ] || { echo "No iPhone found. Connect it with a cable, unlock it and tap Trust."; exit 1; }
OUT=dist/ios
xcodebuild -project ios-app/Promptaway.xcodeproj -scheme Promptaway -configuration "$CONFIG" -destination "generic/platform=iOS" -derivedDataPath "$OUT" \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" -quiet build
APP="$OUT/Build/Products/$CONFIG-iphoneos/Promptaway.app"
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
if ! xcrun devicectl device install app --device "$DEVICE" "$APP" >"$LOG" 2>&1; then
  if grep -q "maximum number of installed apps" "$LOG"; then
    echo "Not installed. A free Apple account can have 3 of its apps on a phone at once. Delete one of these from the phone, then run this again:"
    grep -oE '"[A-Z0-9]{10}\.[^"]+"' "$LOG" | sort -u
  else cat "$LOG"; fi
  exit 1
fi
echo "Installed $(defaults read "$PWD/$APP/Info" CFBundleIdentifier) ($(du -sh "$APP" | cut -f1 | xargs))"
