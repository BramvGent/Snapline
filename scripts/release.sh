#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)
ARCH=$(uname -m)
NAME="Snapline-${VERSION}-macOS-${ARCH}"
ROOT="$PWD"
STAGING="$ROOT/.build/release-bundle"
APP="$STAGING/Snapline.app"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/swift"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE" "$ROOT/dist"
swift build -c release --disable-sandbox
BIN=$(swift build -c release --disable-sandbox --show-bin-path)
rm -rf "$STAGING"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Snapline" "$APP/Contents/MacOS/Snapline"
cp packaging/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
swift scripts/make-icon.swift "$STAGING/Snapline.iconset"
iconutil -c icns "$STAGING/Snapline.iconset" -o "$APP/Contents/Resources/Snapline.icns"
codesign --force --sign - --identifier com.bramvgent.snapline "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
"$APP/Contents/MacOS/Snapline" --self-test
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ROOT/dist/$NAME.zip"
DMG_ROOT="$STAGING/dmg"
mkdir -p "$DMG_ROOT"
ditto "$APP" "$DMG_ROOT/Snapline.app"
ln -s /Applications "$DMG_ROOT/Applications"
cp RELEASE_NOTES.md "$DMG_ROOT/Read Me.txt"
hdiutil create -volname "Snapline $VERSION" -srcfolder "$DMG_ROOT" -ov -format UDZO "$ROOT/dist/$NAME.dmg"
(cd dist && shasum -a 256 "$NAME.zip" "$NAME.dmg" > "$NAME.sha256")
echo "Release ready: $ROOT/dist/$NAME.dmg"
