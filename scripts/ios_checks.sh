#!/bin/bash
# Checks the iPhone app's logic and networking on this Mac, against a real server with throwaway data. Uses no Claude plan.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d); SERVER=
trap '[ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; rm -rf "$WORK"' EXIT
A=ios/Promptaway
swift build --product PromptawayChecks >/dev/null & BUILD=$!       # both compile at once
swiftc -swift-version 5 -o "$WORK/ios-checks" "$A"/{Models,PairLink,Markdown,Conversation,MacApi}.swift ios/Checks/main.swift
wait $BUILD
PORT=4595
PROMPTAWAY_HOME="$WORK/home" PROMPTAWAY_PORT=$PORT .build/debug/PromptawayChecks serve >"$WORK/out" 2>/dev/null & SERVER=$!
for _ in $(seq 60); do nc -z 127.0.0.1 $PORT 2>/dev/null && [ -s "$WORK/out" ] && break; sleep 0.25; done
"$WORK/ios-checks" $PORT "$(awk 'NR==1 {print $2}' "$WORK/out")"
