#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)
HOST_ARCH=$(uname -m)
ARCH="$HOST_ARCH"
case "${1:-}" in
  --universal) ARCH=universal ;;
  "") ;;
  *) echo "Usage: bash scripts/release.sh [--universal]" >&2; exit 2 ;;
esac
NAME="Snapline-${VERSION}-macOS-${ARCH}"
ROOT="$PWD"
STAGING="$ROOT/.build/release-bundle"
APP="$STAGING/Snapline.app"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/swift"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE" "$ROOT/dist"
BUILD=(swift build -c release --disable-sandbox --jobs "${SWIFT_JOBS:-2}")
"${BUILD[@]}"
BIN=$("${BUILD[@]}" --show-bin-path)
if [[ "$ARCH" == universal ]]; then
  OTHER_ARCH=x86_64
  if [[ "$HOST_ARCH" == x86_64 ]]; then OTHER_ARCH=arm64; fi
  "${BUILD[@]}" --triple "$OTHER_ARCH-apple-macosx"
  OTHER_BIN=$("${BUILD[@]}" --triple "$OTHER_ARCH-apple-macosx" --show-bin-path)
fi
rm -rf "$STAGING"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
EXECUTABLE="$APP/Contents/MacOS/Snapline"
if [[ "$ARCH" == universal ]]; then
  lipo -create "$BIN/Snapline" "$OTHER_BIN/Snapline" -output "$EXECUTABLE"
  lipo "$EXECUTABLE" -verify_arch arm64 x86_64
else
  cp "$BIN/Snapline" "$EXECUTABLE"
fi
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
cp Sources/Snapline/Resources/snapline-upload.ts "$APP/Contents/Resources/snapline-upload.ts"
cp packaging/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
swift scripts/make-icon.swift "$STAGING/Snapline.iconset"
iconutil -c icns "$STAGING/Snapline.iconset" -o "$APP/Contents/Resources/Snapline.icns"
codesign --force --sign - --identifier com.bramvgent.snapline "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
"$APP/Contents/MacOS/Snapline" --self-test
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ROOT/dist/$NAME.zip"
DMG_ROOT="$STAGING/dmg"
mkdir -p "$DMG_ROOT"
ditto --norsrc --noextattr "$APP" "$DMG_ROOT/Snapline.app"
ln -s /Applications "$DMG_ROOT/Applications"
cp RELEASE_NOTES.md "$DMG_ROOT/Read Me.txt"
hdiutil create -volname "Snapline $VERSION" -srcfolder "$DMG_ROOT" -ov -format UDZO "$ROOT/dist/$NAME.dmg"
(cd dist && shasum -a 256 "$NAME.zip" "$NAME.dmg" > "$NAME.sha256")
hdiutil verify "$ROOT/dist/$NAME.dmg"
(cd dist && shasum -a 256 -c "$NAME.sha256")
echo "Release ready: $ROOT/dist/$NAME.dmg"
