#!/bin/bash
# Packages build/GiveMySpaceBack.app (from build-app.sh) as build/GiveMySpaceBack-<version>.dmg, with a link to
# /Applications to drag it onto. With SIGN_IDENTITY set, the disk image is signed too, ready to notarize.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/GiveMySpaceBack.app"
[ -d "$APP" ] || { echo "Build the app first: ./scripts/build-app.sh" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/GiveMySpaceBack-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/GiveMySpaceBack.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname GiveMySpaceBack -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"; fi
echo "$DMG"
