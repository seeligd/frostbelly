#!/bin/sh
# Usage: scripts/shots.sh <outdir> <times> [extra args]   Renders autopilot screenshots from the Mac debug build.
cd "$(dirname "$0")/.." || exit 1
out=$1; times=$2; shift 2
build/dd-mac/Build/Products/Debug/Snowbelly.app/Contents/MacOS/Snowbelly --capture "$times" "$@" | tee "$out/log.txt"
grep -o '^/.*\.png' "$out/log.txt" | while read -r f; do cp "$f" "$out/"; done
