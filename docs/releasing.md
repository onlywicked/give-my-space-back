# Releasing

GiveMySpaceBack updates itself with Sparkle. A build checks for updates only when its Info.plist carries the public key
that releases are signed with, so development builds never check. The update feed is
`https://github.com/onlywicked/give-my-space-back/releases/latest/download/appcast.xml` (`SUFeedURL` in
`Resources/Info.plist`).

The app is distributed outside the Mac App Store: it needs Full Disk Access, an administrator password for system
cleanup, and to remove other apps' files, none of which the App Store sandbox allows. App Store apps also cannot update
themselves, so Sparkle would not apply there.

## Once: the signing key

Sparkle's tools are in `.build/artifacts/sparkle/Sparkle/bin` after `swift build`.

```sh
.build/artifacts/sparkle/Sparkle/bin/generate_keys
```

This stores the private key in your login keychain and prints the public key. Save the public key in
`Resources/sparkle-public-key` (one line) and commit it. Never commit the private key; back it up with
`generate_keys -x <file>` somewhere safe. Losing it means existing installs can no longer update.

## Each release

1. Set `CFBundleShortVersionString` and raise `CFBundleVersion` in `Resources/Info.plist`.
2. Build and sign with your Developer ID:

   ```sh
   SIGN_IDENTITY="Developer ID Application: <name> (<team>)" ./scripts/build-app.sh
   ```

3. Notarize and staple:

   ```sh
   ditto -c -k --keepParent build/GiveMySpaceBack.app build/GiveMySpaceBack.zip
   xcrun notarytool submit build/GiveMySpaceBack.zip --keychain-profile <profile> --wait
   xcrun stapler staple build/GiveMySpaceBack.app
   ditto -c -k --keepParent build/GiveMySpaceBack.app releases/GiveMySpaceBack-<version>.zip
   ```

4. Package the stapled app as a disk image for people to download, then notarize and staple that too:

   ```sh
   SIGN_IDENTITY="Developer ID Application: <name> (<team>)" ./scripts/make-dmg.sh
   xcrun notarytool submit build/GiveMySpaceBack-<version>.dmg --keychain-profile <profile> --wait
   xcrun stapler staple build/GiveMySpaceBack-<version>.dmg
   ```

5. Make the appcast from every release archive in `releases/` (it signs each with the key in your keychain):

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_appcast releases/ \
     --download-url-prefix https://github.com/onlywicked/give-my-space-back/releases/download/v<version>/
   ```

6. Create the GitHub release `v<version>` and attach `GiveMySpaceBack-<version>.dmg` (for people),
   `GiveMySpaceBack-<version>.zip` (for Sparkle) and `releases/appcast.xml`. The feed URL always points at the latest
   release's `appcast.xml`.
