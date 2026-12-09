#!/bin/bash
# Builds, signs, notarizes and publishes the version in Resources/Info.plist as GitHub release v<version>.
# Every secret stays in your login keychain: the Developer ID key, the notarytool profile and Sparkle's private key.
# The script only names them. See docs/releasing.md for the one-time setup.
set -euo pipefail
cd "$(dirname "$0")/.."

PROFILE="${NOTARY_PROFILE:-gmsb-notary}"
SPARKLE_BIN=".build/artifacts/sparkle/Sparkle/bin"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
TAG="v$VERSION"

fail() { echo "release: $*" >&2; exit 1; }

# The Developer ID in the keychain, unless SIGN_IDENTITY names one.
if [ -z "${SIGN_IDENTITY:-}" ]; then
  IDS="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | sort -u)"
  [ "$(printf '%s' "$IDS" | grep -c .)" = 1 ] || fail "set SIGN_IDENTITY to one Developer ID Application identity"
  SIGN_IDENTITY="$IDS"
fi
export SIGN_IDENTITY

# Publish only what is committed and pushed, and never the same version twice.
[ -z "$(git status --porcelain)" ] || fail "commit or stash your changes first"
git fetch --quiet origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "HEAD must match origin/main"
! gh release view "$TAG" >/dev/null 2>&1 || fail "$TAG is already released; raise the version in Resources/Info.plist"
[ -s Resources/sparkle-public-key ] || fail "Resources/sparkle-public-key is missing"
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 ||
  fail "no notarytool profile '$PROFILE'; run: xcrun notarytool store-credentials $PROFILE"

# Submits a file and waits; anything but Accepted prints Apple's log and stops.
notarize() {
  local out id status
  out="$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json)"
  id="$(plutil -extract id raw - <<<"$out")"
  status="$(plutil -extract status raw - <<<"$out")"
  if [ "$status" != Accepted ]; then
    xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
    fail "notarization of $1 ended as $status"
  fi
  echo "Notarized $1"
}

echo "Releasing $TAG, signed by $SIGN_IDENTITY"
./scripts/build-app.sh
APP="build/GiveMySpaceBack.app"

ditto -c -k --keepParent "$APP" build/GiveMySpaceBack-notarize.zip
notarize build/GiveMySpaceBack-notarize.zip
rm build/GiveMySpaceBack-notarize.zip
xcrun stapler staple "$APP"
spctl --assess --type exec "$APP"

# Sparkle downloads this archive. The appcast lists only this version: updating needs nothing older.
FEED="build/sparkle"
rm -rf "$FEED"
mkdir -p "$FEED"
ZIP="$FEED/GiveMySpaceBack-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

DMG="$(./scripts/make-dmg.sh)"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature "$DMG"

# Signs each archive with the Sparkle key in your keychain.
"$SPARKLE_BIN/generate_appcast" "$FEED" \
  --download-url-prefix "https://github.com/onlywicked/give-my-space-back/releases/download/$TAG/"

gh release create "$TAG" "$DMG" "$ZIP" "$FEED/appcast.xml" \
  --target "$(git rev-parse HEAD)" --title "$TAG" --generate-notes
