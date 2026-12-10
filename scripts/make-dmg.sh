#!/bin/bash
# Packages build/GiveMySpaceBack.app (from build-app.sh) as build/GiveMySpaceBack-<version>.dmg, with a link to
# /Applications to drag it onto, on a background that says so. With SIGN_IDENTITY set, the disk image is signed too,
# ready to notarize.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/GiveMySpaceBack.app"
[ -d "$APP" ] || { echo "Build the app first: ./scripts/build-app.sh" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/GiveMySpaceBack-$VERSION.dmg"
# dmgbuild lays out the window (background, icon positions, volume icon) without scripting Finder.
# It lives in its own virtualenv under .build, pinned, so nothing is installed system-wide.
TOOL=".build/dmgbuild"
if [ ! -x "$TOOL/bin/dmgbuild" ]; then
  python3 -m venv "$TOOL"
  "$TOOL/bin/pip" install --quiet --disable-pip-version-check dmgbuild==1.6.7 ds_store==1.3.4 mac_alias==2.2.4
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
swift scripts/dmg/background.swift "$WORK/background.png" "$WORK/background@2x.png"
rm -f "$DMG"
"$TOOL/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$APP" -D background="$WORK/background.png" \
  -D icon="$APP/Contents/Resources/AppIcon.icns" GiveMySpaceBack "$DMG" >/dev/null
if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"; fi
echo "$DMG"
