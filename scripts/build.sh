#!/bin/bash

# Dictator Release Build Script (Apple Silicon Native Metal + mlx-swift)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR/.." || exit 1

DEFAULT_VERSION=$(cat VERSION | tr -d '[:space:]')
VERSION="${DICTATOR_VERSION:-$DEFAULT_VERSION}"
BUILD_NUMBER="${VERSION//./}"

echo "🔴 Building Dictator version $VERSION..."

rm -rf Dictator.app
BUILD_DERIVED_DATA="${BUILD_DERIVED_DATA:-.build/xcode-release}"
XCODEBUILD_BIN="xcodebuild"
if [ -x "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  XCODEBUILD_BIN="/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
elif [ -x "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild" ]; then
  XCODEBUILD_BIN="/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild"
fi

EXTRA_PKG_ARGS=()
if [ -n "$CLONED_PACKAGES_DIR" ]; then
  EXTRA_PKG_ARGS=(-clonedSourcePackagesDirPath "$CLONED_PACKAGES_DIR")
fi

"$XCODEBUILD_BIN" \
  -scheme Dictator \
  -configuration Release \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "$BUILD_DERIVED_DATA" \
  "${EXTRA_PKG_ARGS[@]}" \
  build || exit 1

RELEASE_DIR="$BUILD_DERIVED_DATA/Build/Products/Release"
if [ ! -f "$RELEASE_DIR/Dictator" ]; then
  echo "❌ Build failed - Dictator binary not found!"
  exit 1
fi

mkdir -p Dictator.app/Contents/MacOS
mkdir -p Dictator.app/Contents/Resources

cp "$RELEASE_DIR/Dictator" Dictator.app/Contents/MacOS/Dictator
chmod +x Dictator.app/Contents/MacOS/Dictator

cp -R "$RELEASE_DIR/Dictator_Dictator.bundle" Dictator.app/Contents/Resources/ || exit 1
if [ -d "$RELEASE_DIR/mlx-swift_Cmlx.bundle" ]; then
  cp -R "$RELEASE_DIR/mlx-swift_Cmlx.bundle" Dictator.app/Contents/Resources/ || exit 1
fi

cat >Dictator.app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Dictator</string>
    <key>CFBundleIdentifier</key>
    <string>com.jordiposthumus.dictator</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Dictator</string>
    <key>CFBundleDisplayName</key>
    <string>Dictator</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Dictator uses your microphone for local on-device speech recognition.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>When VISION is switched on, Dictator captures a temporary in-memory snapshot of your active window for Stargate visual context.</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
</dict>
</plist>
EOF

if [ -f "DictatorIcon.png" ]; then
  "$SCRIPT_DIR/generate-icons.sh"
  if command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns Dictator.iconset -o Dictator.app/Contents/Resources/AppIcon.icns 2>/dev/null || echo "Note: iconutil skipped"
  fi
  rm -rf Dictator.iconset
fi

cp LICENSE Dictator.app/Contents/Resources/LICENSE.txt
cp CREDITS.md Dictator.app/Contents/Resources/CREDITS.md

cat >Dictator.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.device.audio-input</key>
    <true/>
    <key>com.apple.security.network.client</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - --options runtime \
  --entitlements Dictator.entitlements \
  --requirements '=designated => identifier "com.jordiposthumus.dictator"' \
  Dictator.app
rm -f Dictator.entitlements

codesign --verify --deep --strict Dictator.app
echo "✅ Dictator $VERSION built successfully!"
