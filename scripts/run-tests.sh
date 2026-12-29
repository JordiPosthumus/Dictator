#!/bin/bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
XCODEBUILD_BIN="xcodebuild"
if [ -x "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  XCODEBUILD_BIN="/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
elif [ -x "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  XCODEBUILD_BIN="/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild"
fi
exec "$XCODEBUILD_BIN" -scheme Dictator -destination "platform=macOS,arch=arm64" test "$@"
