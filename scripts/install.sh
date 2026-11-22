#!/bin/bash
# Installs the bundle built by release.sh into /Applications for local use and restarts it.
# The installed copy is signed with your Apple Development certificate when one exists, so macOS
# keeps the Screen Recording permission across rebuilds. An ad-hoc signature is tied to the exact
# build, which makes macOS ask again after every reinstall. The dist/ artifacts stay ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")/.."
SOURCE=".build/release-bundle/Snapline.app"
TARGET="/Applications/Snapline.app"
[ -d "$SOURCE" ] || { echo "Run scripts/release.sh first."; exit 1; }
# release.sh can leave a bundle behind even when its self-test fails; never install that one.
"$SOURCE/Contents/MacOS/Snapline" --self-test >/dev/null || { echo "Self-test failed; not installing."; exit 1; }
IDENTITY="${SNAPLINE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}"
osascript -e 'quit app "Snapline"' 2>/dev/null || true
for _ in 1 2 3 4 5 6; do pgrep -f "$TARGET/Contents/MacOS/Snapline" >/dev/null || break; sleep 0.5; done
pkill -f "$TARGET/Contents/MacOS/Snapline" 2>/dev/null || true
rm -rf "$TARGET"
ditto "$SOURCE" "$TARGET"
if [ -n "$IDENTITY" ]; then
 codesign --force --sign "$IDENTITY" --identifier com.bramvgent.snapline "$TARGET"
 echo "Signed with: $IDENTITY"
else
 echo "No Apple Development certificate found; keeping the ad-hoc signature. Screen Recording must be granted again after each install."
fi
codesign --verify --strict "$TARGET"
open "$TARGET"
