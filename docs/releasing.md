# Releasing

GiveMySpaceBack updates itself with Sparkle. A build checks for updates only when its Info.plist carries the public key
that releases are signed with, so development builds never check. The update feed is
`https://github.com/onlywicked/give-my-space-back/releases/latest/download/appcast.xml` (`SUFeedURL` in
`Resources/Info.plist`).

The app is distributed outside the Mac App Store: it needs Full Disk Access, an administrator password for system
cleanup, and to remove other apps' files, none of which the App Store sandbox allows. App Store apps also cannot update
themselves, so Sparkle would not apply there.

## Once: the keys

Every secret stays in your login keychain. Nothing secret goes in the repo, and `make release` only names them.

1. **Developer ID Application certificate** with its private key, from your Apple Developer account. Back it up as a
   `.p12` somewhere safe.
2. **Notarization login.** Make an app-specific password at account.apple.com, then save it under the profile
   `gmsb-notary` (another name works with `NOTARY_PROFILE=<name>`):

   ```sh
   xcrun notarytool store-credentials gmsb-notary --apple-id <apple id> --team-id <team>
   ```

3. **Sparkle signing key.** Sparkle's tools are in `.build/artifacts/sparkle/Sparkle/bin` after `swift build`:

   ```sh
   .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

   This stores the private key in your login keychain and prints the public key. Save the public key in
   `Resources/sparkle-public-key` (one line) and commit it. Never commit the private key; back it up with
   `generate_keys -x <file>` somewhere safe. Losing it means existing installs can no longer update.

## Each release

1. Set `CFBundleShortVersionString` and raise `CFBundleVersion` in `Resources/Info.plist`, then commit and push.
2. Run:

   ```sh
   make release
   ```

It uses the one Developer ID Application identity in your keychain (set `SIGN_IDENTITY` if you have more), then:

- checks the tree is clean, matches `origin/main`, and `v<version>` isn't released yet
- builds and signs the app, notarizes and staples it
- builds the disk image, notarizes and staples it
- makes `appcast.xml` for the new version, signed with your Sparkle key
- creates the GitHub release `v<version>` with `GiveMySpaceBack-<version>.dmg` (for people),
  `GiveMySpaceBack-<version>.zip` (for Sparkle) and `appcast.xml`

The feed URL always points at the latest release's `appcast.xml`.
