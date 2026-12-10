# GiveMySpaceBack

An open-source macOS app that gives your precious and expensive disk space back to you.

![GiveMySpaceBack](docs/images/clean.png)

## What it does

- **Clean**: Removes build output, package caches, app and browser caches, logs, and uninstalled app leftovers.
- **Apps**: Uninstalls an app, and manages startup items.
- **AI Tools**: Removes dead worktrees, chats, caches and models.
- **Optimize**: Runs maintenance tasks for quick clean ups.
- **Disk Map**: A disk mapper, because sometimes we want to know which goddamn folder is eating the space.
- **Rules**: Shows what rules the app runs. You can create your own if you want.

## Install

Grab `GiveMySpaceBack-<version>.dmg` from the [latest release](https://github.com/onlywicked/give-my-space-back/releases/latest), open it and drag GiveMySpaceBack to Applications. You need macOS 14 or later. It updates itself.

Prefer the terminal? The `gmsb` cli comes inside the app:

```bash
/Applications/GiveMySpaceBack.app/Contents/MacOS/gmsb scan                  # find space, changes nothing
/Applications/GiveMySpaceBack.app/Contents/MacOS/gmsb remove <id> --dry-run
```

## Build

You need macOS 14 or later and Xcode 26 or later (Swift 6.2), same as CI. Linting needs SwiftLint
(`brew install swiftlint`). The disk image needs `python3`; `make dmg` sets up dmgbuild in `.build` the first time.

```bash
make app          # build/GiveMySpaceBack.app
make run          # build it and open it
make dmg          # build/GiveMySpaceBack-<version>.dmg
make check        # everything CI checks: lint, tests, rules and notes
make              # every target
```

Your build is signed ad hoc, so it only runs on the Mac that built it.

Set `SIGN_IDENTITY` to a Developer ID to sign it for everyone else, and `SPARKLE_PUBLIC_KEY` (or `Resources/sparkle-public-key`) to turn on update checks.

If you are Xcode person?

Open `Package.swift`.

Test build fake home folders, and anything that needs an administrator only prints what it would run.

## Contribute

Missing an app or we missed few files.
Write a rule for it. [`CONTRIBUTING.md`](CONTRIBUTING.md) walks you through it and [`docs/rules.md`](docs/rules.md) has the format.
Or let a coding agent do it: point it at `.agents/skills/add-rule/`.

Your custom rules lives in `~/Library/Application Support/GiveMySpaceBack/Rules/`.

## Releasing

Signing, notarizing and shipping updates are in [`docs/releasing.md`](docs/releasing.md).

## License

GiveMySpaceBack is free software under the [GNU General Public License v3.0](LICENSE).
