#!/bin/bash
# Shows a made-up Mac screen on a real iPhone for a few seconds, over Tailscale, and takes a screenshot of it: dist/ios-live.png.
# Nothing of the real Mac is shown or touched. It installs a debug build, so run scripts/install-ios.sh afterwards. The phone must be unlocked.
# Usage: scripts/ios_live.sh <device id> [busy|apps|1]
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE=$1; KIND=${2:-apps}; PORT=4593; WORK=$(mktemp -d); SERVER=; APP=
trap '[ -n "$APP" ] && kill $APP 2>/dev/null; [ -n "$SERVER" ] && kill $SERVER 2>/dev/null; rm -rf "$WORK"' EXIT
swift build --product PromptawayChecks >/dev/null & ./scripts/install-ios.sh Debug "$DEVICE"; wait
PROMPTAWAY_HOME="$WORK/home" PROMPTAWAY_PORT=$PORT PROMPTAWAY_SCREEN_TEST=$KIND .build/debug/PromptawayChecks serve >"$WORK/out" 2>"$WORK/log" & SERVER=$!
for _ in $(seq 60); do nc -z 127.0.0.1 $PORT 2>/dev/null && [ -s "$WORK/out" ] && break; sleep 0.25; done
TOKEN=$(curl -s -H 'Content-Type: application/json' -d "{\"code\":\"$(awk 'NR==1 {print $2}' "$WORK/out")\",\"name\":\"Live\",\"wantsToken\":true}" http://127.0.0.1:$PORT/api/pair | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
HOST=$(ifconfig | awk '/inet 100\./ {split($2, a, "."); if (a[2] >= 64 && a[2] <= 127) {print $2; exit}}')
[ -n "$HOST" ] || { echo "Tailscale is off on this Mac."; exit 1; }
ID=$(defaults read "$PWD/dist/ios/Build/Products/Debug-iphoneos/Promptaway.app/Info" CFBundleIdentifier)
xcrun devicectl device process launch --console --terminate-existing --device "$DEVICE" --environment-variables "{\"PROMPTAWAY_DEMO\": \"keys\", \"PROMPTAWAY_LIVE\": \"$HOST $PORT $TOKEN\"}" "$ID" >"$WORK/app" 2>&1 & APP=$!
# Pictures are taken only while the app is in front, so nothing else on the phone is ever captured.
front() { grep "live:" "$WORK/app" | tail -1 | grep -q "live: front"; }
shot() {
  front || { echo "No screenshot: another app is in front"; return; }
  xcrun devicectl device capture screenshot --device "$DEVICE" --destination "dist/$1" >/dev/null 2>&1; sleep 1.5
  front || { rm -f "dist/$1"; echo "Screenshot deleted: the app was left"; }
}
rm -f dist/ios-live*.png
for _ in $(seq 40); do grep -q "fps: [1-9]" "$WORK/app" && break; sleep 0.5; done
shot ios-live.png
for _ in $(seq 30); do grep -q "live: front 1[1-9] s" "$WORK/app" && break; sleep 0.5; done
shot ios-live-trackpad.png; sleep 5
echo "On the phone:"; grep -E "live:|sound:" "$WORK/app" | tail -30 || tail -5 "$WORK/app"
echo "Reached the Mac:"; grep "^input" "$WORK/out" | cut -c1-120 | awk '{k=$0; sub(/.*"t":"/, "", k); sub(/".*/, "", k); if (n[k]++ < 2) print}'
