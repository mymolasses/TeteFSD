#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ICLOUD_FOLDER="$HOME/Library/Mobile Documents/com~apple~CloudDocs/TeteFSD"
SKIP_ICLOUD="${SKIP_ICLOUD:-0}"
if [[ "${CI:-}" == "true" || "${1:-}" == "--ci" ]]; then
  SKIP_ICLOUD=1
fi

cd "$IOS_DIR"

VERSION="${VERSION_OVERRIDE:-$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" App/Info.plist)}"
BUILD="${BUILD_OVERRIDE:-$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" App/Info.plist)}"
IPA_NAME="TeteFSD-v${VERSION}-b${BUILD}.ipa"

echo "==> Compiling TeteFSD v${VERSION} (Build ${BUILD}) for iOS 16.0+..."
xcodebuild -project TeteFSD.xcodeproj \
  -target TeteFSD \
  -sdk iphoneos \
  -configuration Release \
  SYMROOT="$IOS_DIR/build" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGN_REQUIRED=NO \
  -quiet build

rm -rf build/Payload "build/$IPA_NAME" build/TeteFSD-unsigned.ipa
mkdir -p build/Payload
cp -R build/Release-iphoneos/TeteFSD.app build/Payload/
if [[ -f App/Resources/LocalDefaults.plist ]]; then
  cp -f App/Resources/LocalDefaults.plist build/Payload/TeteFSD.app/LocalDefaults.plist
fi
if [[ "${STRIP_PRIVATE_ASSETS:-0}" != "1" && -d App/Resources/DemoClips ]]; then
  rm -rf build/Payload/TeteFSD.app/DemoClips
  cp -R App/Resources/DemoClips build/Payload/TeteFSD.app/DemoClips
fi
(cd build && zip -qr "$IPA_NAME" Payload)
cp -f "build/$IPA_NAME" build/TeteFSD-unsigned.ipa
rm -rf build/Payload

echo "==> Built IPA: $IOS_DIR/build/$IPA_NAME"

if [[ "$SKIP_ICLOUD" != "1" && -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ]]; then
  mkdir -p "$ICLOUD_FOLDER"
  cp -f "build/$IPA_NAME" "$ICLOUD_FOLDER/$IPA_NAME"
  echo "==> Synced to iCloud Drive: $ICLOUD_FOLDER/$IPA_NAME"
  ls -lh "$ICLOUD_FOLDER"
fi
