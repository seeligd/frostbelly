#!/bin/sh
# Usage: scripts/build.sh mac|sim   Builds without signing into build/dd-<target>.
cd "$(dirname "$0")/.." || exit 1
case "$1" in
  mac) dest='platform=macOS,arch=arm64' ;;
  sim) dest='generic/platform=iOS Simulator' ;;
  *) echo "usage: $0 mac|sim"; exit 2 ;;
esac
xcodebuild -project Snowbelly.xcodeproj -scheme Snowbelly -destination "$dest" -derivedDataPath "build/dd-$1" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "^/.*(error|warning):|BUILD" | sort -u
