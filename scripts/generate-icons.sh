#!/bin/bash

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

SOURCE_IMAGE="DictatorIcon.png"
ICONSET_DIR="Dictator.iconset"

if [ ! -f "$SOURCE_IMAGE" ]; then
  echo "Error: $SOURCE_IMAGE not found!"
  exit 1
fi

mkdir -p "$ICONSET_DIR"
echo "Generating Dictator app icons..."

sips -z 16 16 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_16x16.png" --setProperty format png >/dev/null 2>&1
sips -z 32 32 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_16x16@2x.png" --setProperty format png >/dev/null 2>&1
sips -z 32 32 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_32x32.png" --setProperty format png >/dev/null 2>&1
sips -z 64 64 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_32x32@2x.png" --setProperty format png >/dev/null 2>&1
sips -z 128 128 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_128x128.png" --setProperty format png >/dev/null 2>&1
sips -z 256 256 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_128x128@2x.png" --setProperty format png >/dev/null 2>&1
sips -z 256 256 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_256x256.png" --setProperty format png >/dev/null 2>&1
sips -z 512 512 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_256x256@2x.png" --setProperty format png >/dev/null 2>&1
sips -z 512 512 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_512x512.png" --setProperty format png >/dev/null 2>&1
sips -z 1024 1024 "$SOURCE_IMAGE" --out "$ICONSET_DIR/icon_512x512@2x.png" --setProperty format png >/dev/null 2>&1

if [ -d "Sources/Assets.xcassets/AppIcon.appiconset" ]; then
  cp "$ICONSET_DIR"/*.png Sources/Assets.xcassets/AppIcon.appiconset/
fi

if [ -d "Sources/Assets.xcassets/DictatorLogo.imageset" ]; then
  cp "$ICONSET_DIR/icon_128x128@2x.png" Sources/Assets.xcassets/DictatorLogo.imageset/logo.png
fi

cp "$ICONSET_DIR/icon_256x256@2x.png" Sources/Resources/AppIcon.png 2>/dev/null || true
echo "Done!"
