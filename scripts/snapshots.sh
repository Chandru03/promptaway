#!/bin/bash
# Draws every Mac screen with sample content. Usage: scripts/snapshots.sh [output folder]
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-dist/snapshots}"
swift build --product Promptaway
PROMPTAWAY_SNAPSHOTS="$OUT" .build/debug/Promptaway
ls "$OUT"
