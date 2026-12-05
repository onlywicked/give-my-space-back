---
name: add-rule
description: Add or improve a GiveMySpaceBack cleanup rule (rules/<category>/<slug>/rule.yaml with fixtures) for an app, tool or folder that takes disk space. Use when someone asks to add a rule, support a new app or tool, clean a cache or leftover folder, or fix a rule that finds too much or too little.
---

# Add a cleanup rule

A rule is a YAML file that says where reclaimable space lives and when to keep it. The engine does the work; the rule
only describes it. The full format is in `docs/rules.md`: read the parts you need before writing anything.

The person asking may know only the app's name. Work it out with them, one step at a time, and end with a rule whose
fixtures pass. Write every description and message in plain words, without the em dash.

## Never

- Never remove, move or edit anything on this Mac to try a rule. Look with `ls`, `du -sh` and `swift run gmsb scan`,
  which changes nothing. Fixtures are the only place a rule removes things.
- Never write a rule for a person's own work: documents, photos, mail, messages, keychains, SSH or GPG keys, iCloud
  Drive, password stores, wallets, notes, a tool's plans, skills, memories or live chats. If you are not sure the data
  comes back on its own, it is `check-first` at the least, or not a rule at all.
- Never guess where an app keeps data. Find it on this Mac, in the tool's own documentation (reading it on the web is
  fine), or ask the person.

## 1. Learn what the data is

Answer these before choosing anything:

1. **Where is it?** The exact paths, under `~/` (or `%user-folders/` for `/var/folders`). Look on this Mac:
   `ls -la ~/Library/Caches | grep -i <app>`, `du -sh <path>`. When the tool is not on this Mac, take the paths from
   its documentation; the fixtures are then the only check, so say so at the end. When a setting or environment
   variable can move the folder (like `SCCACHE_DIR`), the rule covers the default place: rules cannot read settings.
2. **What makes it, and how does it come back?** "bun install downloads it again", "the app rebuilds it at launch".
   This becomes the description and `rebuild`.
3. **When must it stay?** While the app runs, while a project is in use, the newest copies, files changed recently,
   only after the tool is gone. These become narrowing options and guards (step 3). When no guard fits, ask what
   happens if it goes while the tool runs: a cache the tool simply fills again (a cache miss) needs no guard; anything
   a running tool could break on needs `running-from` (a running program lives inside the item), `check-first`, or no
   rule.
4. **Is a person's choice inside?** Settings, downloads they picked, models, chats: then it is `check-first`.

## 2. Check no rule covers it already

```bash
grep -rn "<distinctive path part>" rules/
grep -rln "<app or tool name>" rules/
```

Open each match's `rule.yaml` and compare its `find` with your paths. If a rule already finds it, improve that rule
instead: change it, add a fixture for the new case, and raise its `version` by one.

grep cannot see broad rules that match by pattern. Before going on, read the `find` of the rules that cover whole
parent folders, like `rules/leftovers/deleted-app-leftovers` (any `~/Library/Caches/*` named like the bundle id of an
app that is not installed). A broad rule and a specific one may find the same folder; that is fine, because the more
specific rule takes it and it is counted once. Each fixture runs only its own rule, so this cannot be tested there.

## 3. Decide the rule's shape

**id**: lowercase words joined by dots, `<area>.<tool>.<what>`, unique. The area is the kind of data:

| area | For | Example |
|---|---|---|
| `caches` | caches in fixed places, in any category | `caches.bun.install-cache` |
| `dev` | build output inside projects | `dev.nextjs.build-output` |
| `ai` | anything in `ai-tools` | `ai.ollama.models` |
| `logs` | logs | `logs.large-live-logs` |
| `system` | macOS's own data | `system.thumbnail-icon-cache` |
| `installers` | installers and update downloads | `installers.macos-installers` |
| `apps` | leftovers of removed apps | `apps.deleted-app-leftovers` |

**Folder**: `rules/<category>/<slug>/`, where `<slug>` is the id without its first part, dots turned into dashes:
`caches.bun.install-cache` lives in `rules/<category>/bun-install-cache/`. Lint fails when the folder does not match.

**category**, the Clean section its items appear under:

| category | For |
|---|---|
| `developer` | build output, package and toolchain caches, simulators, editor caches |
| `ai-tools` | AI tools' caches, models, old chats, leftovers of removed AI tools |
| `app-caches` | caches of ordinary apps |
| `browsers` | browser caches and their old copies |
| `communication` | chat and meeting apps |
| `design` | design and media apps |
| `logs` | logs and crash reports |
| `installers` | installers and update downloads |
| `leftovers` | what removed apps left behind |
| `system` | macOS caches and data |
| `trash` | the Trash and similar |

**safety**:

| safety | When | What the app does |
|---|---|---|
| `safe` | it always comes back on its own, with nothing of the person's in it | selected by default, deleted |
| `check-first` | it can come back, but the person may want it: settings, downloads, old chats, data of an app that is gone | not selected, moved to the Trash |
| `manual` | removing the files directly would break the tool's own record of them: Docker's disk, simulators, models | size only, never removed; give `manage:` the tool's own command |

A cache the tool trims to a size limit by itself is still `safe` when it fills again on its own.

**find**, exactly one form (details in `docs/rules.md`):

| form | Use for |
|---|---|
| `paths: [~/...]` | fixed places in the home folder; `*` and `**` allowed |
| `directory:` with `next-to-any:` | a build folder inside projects, next to its project file (`.next` next to `next.config.mjs`) |
| `project-paths:` | a place inside every git project (`.claude/worktrees/*`) |
| `tagged: CACHEDIR.TAG` | folders a tool marked as a cache |

Name the whole folder (`~/Library/Caches/Mozilla.sccache`) when the tool makes it again. Name what is inside
(`.../Cache/*`) only when the folder itself must stay, for example because it also holds settings.

Then narrow what it finds, only as far as the answers in step 1 need:

- `older-than: 30d`, `keep-newest: 2`, `larger-than: 100MB`
- `unless-installed:` for leftovers of a tool that is gone; `if-installed:` for data only while it is there
- `owner-not-installed: true` for folders named by the bundle id of an app that is not installed
- `keep-if:` guards: `in-use`, `opened-within: 7d` and `git-tracked` for project folders; `app-running: <bundle id>`
  or `owner-running` for an app's cache while it runs

**description**: one or two plain sentences. What the folder is, then how it comes back: "Packages Bun keeps to install
faster. bun install downloads them again when needed." No marketing, no jargon. Don't use the em dash.

## 4. Write the rule

`rules/<category>/<slug>/rule.yaml`:

```yaml
id: caches.example.downloads
name: Example downloads cache
version: 1
category: app-caches
description: >-
  Files Example downloads to open projects faster. Example downloads them
  again when a project needs them.
safety: safe
rebuild: Example
find:
  paths: [~/Library/Caches/com.example.Example/downloads]
keep-if:
  - app-running: com.example.Example
```

Start a new rule at `version: 1`. Raise the version on any change to an existing rule.

## 5. Write the fixtures

A fixture builds a fake home folder, runs the rule on it, and compares what it found and kept. Add them in
`rules/<category>/<slug>/fixtures/`, one file per case, named for the case (`finds.yaml`, `keeps-while-running.yaml`,
`absent.yaml`). The rule needs:

- one fixture where it **finds** something;
- one where it **keeps** something, or finds nothing when it has no guards (`absent.yaml`). Make that case useful:
  put lookalikes next to it that must never be found, like the tool's settings folder or a folder with a similar name;
- one more for **each** narrowing option and guard, showing it keeps what it should.

`found` lists paths; `kept` lists a path and the guard that kept it. Leave either out when nothing is expected there.

```yaml
description: finds the cache
files:
  - path: Library/Caches/com.example.Example/downloads/a.bin
    size: 1MB
expect:
  found:
    - Library/Caches/com.example.Example/downloads
```

```yaml
description: keeps the cache while Example is running
files:
  - path: Library/Caches/com.example.Example/downloads/a.bin
    size: 1MB
processes:
  apps: [com.example.Example]
expect:
  found: []
  kept:
    - path: Library/Caches/com.example.Example/downloads
      reason: app-running
```

Paths in fixtures are relative to the fake home. `modified: 30d` sets how long ago a file changed, `size:` its size,
`text:` its contents. Fake git repos, links, running apps and installed apps are in the Fixtures section of
`docs/rules.md`.

## 6. Check it

```bash
swift run gmsb rules lint rules
swift run gmsb rules test rules --rule <id>
```

When a fixture fails, read the diff it prints: it lists what was found or kept that the fixture did not expect. Fix the
rule when it is wrong, the fixture when the fixture is wrong. Never weaken a fixture just to make it pass.

Then, when the tool is on this Mac, see what the rule finds there. The scan changes nothing:

```bash
swift run gmsb scan --category <category> | grep -i "<rule name>"
```

If it finds something it should not, narrow the rule and add a fixture for that case. When the tool is not on this
Mac, skip this and say the rule is checked by its fixtures only. Last, run the whole suite once:

```bash
swift test
```

## 7. Hand it over

Tell the person what the rule finds, its safety and why, and what the scan found on their Mac, or that only the
fixtures check it. If they want a pull
request, the template asks for exactly the checks above: one rule per folder, fixtures that find and keep, lint and
tests passing, a plain description, and `check-first` for anything that is not rebuilt on its own.
