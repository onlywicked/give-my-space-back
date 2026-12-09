#!/bin/bash
# Builds GiveMySpaceBack.app (release) into build/, with the built-in rules and the gmsb CLI inside.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product GiveMySpaceBack
swift build -c "$CONFIG" --product gmsb
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
APP="build/GiveMySpaceBack.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GiveMySpaceBack" "$APP/Contents/MacOS/GiveMySpaceBack"
# Sparkle, for the app's own updates, loads from Contents/Frameworks.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/GiveMySpaceBack"
cp "$BIN/gmsb" "$APP/Contents/MacOS/gmsb"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Updates are checked only by builds that carry the key their releases are signed with (see docs/releasing.md).
KEY="${SPARKLE_PUBLIC_KEY:-$(cat Resources/sparkle-public-key 2>/dev/null || true)}"
if [ -n "$KEY" ]; then /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $KEY" "$APP/Contents/Info.plist"; fi
# The layered icon goes into Assets.car for macOS 26; the flat icns stays for macOS 14 and 15
# (actool writes a smaller one, so ours replaces it).
if ! out="$(xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon \
  --output-partial-info-plist "$(mktemp -d)/icon.plist" 2>&1)" || [ ! -f "$APP/Contents/Resources/Assets.car" ]; then
  echo "$out" >&2
  exit 1
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R rules "$APP/Contents/Resources/rules"
# Built-in rules open to read; an editor must not save into the signed app. Edit Rule makes your own copy instead.
find "$APP/Contents/Resources/rules" -type f -exec chmod a-w {} +
cp -R notes "$APP/Contents/Resources/notes"
cp -R data "$APP/Contents/Resources/data"
# Signed from the inside out. SIGN_IDENTITY is a Developer ID for a release; the default signs for this Mac only.
IDENTITY="${SIGN_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then FLAGS=(--timestamp=none); else FLAGS=(--options runtime --timestamp); fi
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for part in "$SPARKLE"/XPCServices/*.xpc "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework" \
  "$APP/Contents/MacOS/gmsb"; do
  codesign --force --sign "$IDENTITY" "${FLAGS[@]}" "$part"
done
codesign --force --sign "$IDENTITY" "${FLAGS[@]}" --entitlements Resources/GiveMySpaceBack.entitlements "$APP"
echo "$APP"
