# Contributing

Most contributions are rules: small YAML files that say where reclaimable space lives and when to keep it.

## Add a rule

The repository comes with skill to add rules.

Ask your coding agent to add a rule and say which app or tool takes the space.

The steps it follows are in `.agents/skills/add-rule/SKILL.md` (`/add-rule` in agents that support skills): where the data lives, the rule, its fixtures and the checks.

They are the same steps as below.

By hand:

1. Pick the category folder in `rules/`: `ai-tools`, `app-caches`, `browsers`, `communication`, `design`, `developer`, `installers`, `leftovers`, `logs`, `system` or `trash`.
2. Create `rules/<category>/<slug>/rule.yaml`. The slug is the rule id without its first segment, dots turned into dashes: `dev.nextjs.build-output` lives in `rules/developer/nextjs-build-output/`.
3. Write the rule. The full format is in [`docs/rules.md`](docs/rules.md).
4. Add fixtures in `rules/<category>/<slug>/fixtures/`: at least one that finds something and one that keeps something (or finds nothing, for rules without guards).
5. Check it:

   ```bash
   swift run gmsb rules lint rules
   swift run gmsb rules test rules --rule <your rule id>
   ```

6. Open a pull request. CI runs every rule's fixtures.

Use `safety: check-first` when the data cannot be rebuilt automatically. Write the description in plain words: what the folder is and how it comes back.

## Custom rules

You do not need a pull request to use a rule yourself.
Put it in `~/Library/Application Support/GiveMySpaceBack/Rules/<slug>/rule.yaml` and it loads at the next scan, shown as Custom.

## Code changes

- Swift 6.2 or later. Every target builds with warnings as errors, and `swift test` must pass. New behavior comes with a test that failed before the change.
- Format with `make format`. `make check` (swift-format and SwiftLint, both strict, unused imports and declarations, the tests, rules and notes) must pass before a pull request. CI runs all of it except the unused imports and declarations check, which needs a slow full build. Install SwiftLint with `brew install swiftlint`.
- Code lives in the module that owns it. Core modules never import SwiftUI; a feature module never imports another feature.

  | Layer                 | Modules                                                                                                                     |
  | --------------------- | --------------------------------------------------------------------------------------------------------------------------- |
  | App                   | `GiveMySpaceBack` (the app), `AppShell` (window, tabs, settings, state), `gmsb` (command-line tool), `Snapshots` (dev tool) |
  | Features, one per tab | `CleanFeature` (Clean and AI Tools), `AppsFeature`, `DiskMapFeature`, `OptimizeFeature`, `RulesFeature`                     |
  | UI                    | `DesignSystem`                                                                                                              |
  | Core, no UI           | `RuleFormat`, `CleanEngine`, `RuleTesting`, `AppInventory`, `Maintenance`, `DiskUsage`, `FolderNotes`, `Platform`           |

  Sources live in `Sources/<layer>/<module>`, tests in `Tests/<module>Tests`.

- The engine invariants in `docs/rules.md` are not optional: removal goes through the person's chosen mode, symlinks are never followed, paths stay inside the home folder, and every item is checked again before it moves.

## Reporting a rule problem

Open a "Rule problem" issue with the rule id, what was found or removed, and what you expected.
