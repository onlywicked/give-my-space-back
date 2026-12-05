# Writing rules

A rule tells GiveMySpaceBack where to look for space that can come back, and when to keep something. Rules are data, not code: the engine does the work, the rule describes it.

## Where rules live

- **Packs (this repo):** `rules/<category>/<slug>/rule.yaml`, with tests in `rules/<category>/<slug>/fixtures/*.yaml`. Reviewed and tested in CI.
- **Custom (your Mac):** `~/Library/Application Support/GiveMySpaceBack/Rules/<slug>/rule.yaml`. Same format, loaded at launch, shown as "Custom". Fixtures are optional.

`<slug>` is the rule id without its first segment, with dots turned into dashes: `dev.nextjs.build-output` lives in `rules/developer/nextjs-build-output/`.

## Format (version 1)

```yaml
id: dev.nextjs.build-output        # required, lowercase, dot-separated, unique
name: Next.js build output         # required, shown in the app
version: 3                         # required, integer, bump on any change
category: developer                # required, the Clean section: developer | app-caches | browsers | communication | design | logs | installers | leftovers | system | trash | ai-tools
description: >-                    # required, shown under "Why it is safe"
  Next.js build output. Running next build or next dev creates it again.
safety: safe                       # required: safe (pre-selected) | check-first (not pre-selected) | manual (size only, never removed)
rebuild: next build                # optional, shown as "Rebuilt by"
manage: docker system prune        # optional, for manual rules: the tool's own command, offered as Copy Command
empty-in-place: true               # optional; each item is a file an app may still write, like a live log: emptied where it is, never moved
mark-installed: true               # optional; each item is an installer, marked in the inspector when its app is installed
enabled: true                      # optional, default true; false means scans skip it until the person turns it on in Rules
admin: false                       # optional; true lets paths name system logs and caches (see below), removed with a password

find:                              # required, exactly one of the four forms
  directory: .next                 # a folder with this exact name...
  next-to-any:                     # ...that sits next to one of these files
    - next.config.js
    - next.config.mjs
    - next.config.ts

keep-if:                           # optional, any match keeps the item
  - git-tracked                    # the folder contains files tracked by git
  - in-use                         # a process has its working directory in the project
  - opened-within: 7d              # something in the project changed in the last 7 days
```

The category is the section the rule's items appear under in Clean. Older custom rules may still say `caches`, `apps`,
`downloads` or `maintenance`; they load as `app-caches`, `leftovers`, `installers` and `system`.

The second form names fixed places under the home folder:

```yaml
find:
  paths:
    - ~/.gradle/caches
    - ~/Library/Caches/com.example.App
```

The third form names places inside every git project under the project roots:

```yaml
find:
  project-paths: [.claude/worktrees/*]
```

The fourth form finds folders a tool marked as its own, inside the project roots. A folder counts only when its tag file starts with the Cache Directory Tagging signature (`Signature: 8a477f597d28d172789f06886806bc55`), and nothing inside a found folder is searched again:

```yaml
find:
  tagged: CACHEDIR.TAG
```

A folder that a more specific rule also finds, or one inside or around it, is left to that rule, so nothing is counted twice.

Any form can narrow what it found:

```yaml
find:
  paths: [~/.local/share/claude/versions/*]
  keep-newest: 2                   # leave the 2 most recently changed matches alone
  older-than: 90d                  # only items not changed for 90 days
  larger-than: 100MB               # only items taking more than this on disk (KB, MB or GB)
  dated-by:                        # date JSON-lines files by the last date written inside them, for older-than and keep-newest
  if-installed:                    # only while the tool is here: an app installed or a command found (the opposite of unless-installed)
    commands: [gemini]
    json-keys: [timestamp]         # tried from the last line back; falls back to when the file changed
```

To find leftovers of deleted apps, add `owner-not-installed: true`. Only items named by an app's bundle id (like
`com.example.App`, `com.example.App.plist` or `group.com.example.App`) whose app no installed app owns are kept. An app
owns ids equal to its own, its helpers' (`com.example.App.Helper`) and its vendor's (`com.example.*`). macOS's own data
never counts. When the installed apps cannot be read, the rule finds nothing. In fixtures, list the fake Mac's apps with
`installed: [com.example.Other]`.

To find git worktrees left idle with work in them, add `only-uncommitted: true`. Only worktrees that still hold uncommitted changes are found; rules for finished worktrees keep those with the `uncommitted-changes` guard, so the two never find the same worktree.

To find what was kept for a folder or file that is gone, add `recorded-path-gone`. It reads a JSON file and finds the item only when the path recorded there no longer exists:

```yaml
find:
  paths: ["~/Library/Application Support/Code/User/workspaceStorage/*"]
  recorded-path-gone:
    file: workspace.json          # a file inside the found folder; left out, the found file itself is read
    json-keys: [folder, workspace] # tried in order, at the top of the JSON or in the first JSON line that has one
```

The value must be an absolute path or a `file://` URL. Nothing recorded, a remote place (like `vscode-remote://`), an unreadable file, or a path on a disk that is not plugged in is never found. Only the first 256 KB are read. To find older copies of a chat that was continued in a newer file, add `contained-in-newer: true`: a file is found only when a newer, longer file next to it starts with every byte of it.

To find what nothing uses any more, add `unless-referenced`. Its sources are files that name what is in use, like a tool's settings or a project's pinned version; the item is found only when none of those names matches it:

```yaml
find:
  paths: ["~/.rustup/toolchains/*"]
  unless-referenced:
    sources:
      - files: ["~/.rustup/settings.toml"]          # ~/ paths, * for any one name
        pattern: '^default_toolchain\s*=\s*"([^"]+)"' # read line by line; the first group is the name
        required: true                              # no name from this source: nothing is found
      - project-files: [rust-toolchain.toml]        # at the top of each git project under the project roots
        pattern: '^channel\s*=\s*"([^"]+)"'
    matches: ["{ref}", "{ref}-*-darwin"]            # shell patterns; {ref} is a name, matched as written
    against: name                                   # or path, to match the item's whole path
```

The first megabyte of each file is read. A name is never treated as a pattern, so `1.90` matches only `1.90`. Use `required` on the source that must answer, like the default toolchain: when it gives no name, what is in use is unknown and nothing is found.

To find what Codex keeps for chats that were deleted, add `codex-chat-gone: true` to a rule that finds items named after a chat id, like the folders in `~/.codex/generated_images`. An item is found only when no saved chat (a `rollout-…-<id>` file in `~/.codex/sessions` or `~/.codex/archived_sessions`) has its id. When Codex keeps no `sessions` folder at all, nothing is found.

To find the folders Codex makes for chats started without a project, add `codex-project: true`. A folder is found only when a chat in Codex's newest `~/.codex/state_<n>.sqlite` worked in it, none of its chats is pinned or changed in the last 30 days, and it holds no `.git`. When the chat list cannot be read, nothing is found.

To find what a removed tool left behind, add `unless-installed`. The rule finds nothing while any of the tool's apps is installed, any of its commands is found, or any of its paths exists:

```yaml
find:
  paths: [~/.aider]
  unless-installed:
    apps: [com.example.Aider]            # bundle ids
    commands: [aider]                    # looked for in Homebrew, /usr/local/bin, ~/.local/bin, npm, bun, cargo, nvm and similar folders
    paths: ["~/.vscode/extensions/example.aider-*"]   # places only the tool creates, ~/ or absolute
```

When the installed apps cannot be read, the rule finds nothing. Fixtures look for commands and paths only inside the fake home: create `.local/bin/aider` to say the tool is there.

Rules with `admin: true` clean places outside the home folder that only an administrator can change. Their paths start with `/` and may name only what is inside `/private/var/log`, `/private/var/db/diagnostics`, `/Library/Logs` and `/Library/Caches`, `/Applications/Install macOS *.app`, or Apple's shared sound library as three whole folders (`/Library/Application Support/GarageBand`, `/Library/Application Support/Logic`, `/Library/Audio/Apple Loops`); anything else is refused when the rule is read. Their items start unselected, and everything selected goes through the app's admin helper, which checks each item again first. macOS asks for the password once, the first time the helper is needed. In fixtures, a path starting with `/` is a file in the fake system root.

When two rules find the same item, or one finds an item inside another that will be removed, it is counted once.

Rules:

- Unknown keys are errors (a typo like `keep_if` fails lint instead of being ignored).
- `paths` must start with `~/`. Globs `*` and `**` are allowed.
- A `safety: manual` rule, shown for size only, may also name one of the system places listed in `SystemPaths.sizeOnly` (the Simulator runtimes macOS stores and its runtime downloads), exactly. The app reads its size and never removes it.
- `project-paths` are relative to a project and must not start with `/`, `~` or contain `..`.
- `directory` rules search only inside project roots (default `~/code`, `~/Developer`, `~/Projects`, `~/src`; people can change them).
- Durations are a number and a unit: `12h`, `7d`, `4w`.

## Guards (`keep-if`)

| Guard | Keeps the item when |
|---|---|
| `git-tracked` | git tracks any file inside the found folder |
| `in-use` | a running process has its working directory inside the project |
| `owner-running` | the app whose bundle id names a folder in the item's path is running, like `~/Library/Caches/<bundle id>/...` |
| `running-from` | a running program's executable, or a path in its arguments like a script, is inside the item |
| `opened-within: <duration>` | any file directly inside the project folder changed within the duration |
| `app-running: <bundle id>` | that app is running |
| `uncommitted-changes` | the item is a git worktree with uncommitted or untracked files, or is not a worktree at all |
| `unique-commits` | the worktree's branch has commits that no other branch, remote or tag has |
| `worktree-locked` | the worktree is locked with `git worktree lock` |
| `linked-from: <~/path>` | the symlink at that path points to the item or into it, like the build a command runs |

Worktree rules should use all three worktree guards. Only a linked worktree (its `.git` is a file pointing into the main repository) can be found; a full clone is always kept. Ignored files other than build output, like `.env`, keep a worktree too. Moving a worktree to the Trash leaves git's record so Put Back works; deleting it removes only that worktree's record, and its branch stays. Guards are built into the engine; rules pick them, they cannot define new ones.

## What the engine always does

These apply to every rule from every source and cannot be turned off:

- Safe items are deleted right away unless the person chose the Trash for them; check-first items always go to the Trash, so they can be put back.
- Symlinks are never followed, and every found path must stay inside the home folder.
- Every item is checked again right before it moves.
- Every finding records which rule found it.

## Fixtures

A fixture builds a fake home folder, runs your rule against it, and compares the result.

```yaml
description: finds .next next to next.config.mjs, keeps a project opened today
roots: [code]                      # project roots, relative to the fake home
files:
  - path: code/site/next.config.mjs
    modified: 30d
  - path: code/site/.next/cache/a.bin
    size: 1MB
  - path: code/site/package.json
    modified: 30d                  # how long ago it last changed
  - path: code/site/cache/CACHEDIR.TAG
    text: "Signature: 8a477f597d28d172789f06886806bc55"   # what the file says, for files a rule reads
    modified: 30d
  - path: code/fresh/next.config.mjs
    modified: 1d
  - code/fresh/.next/cache/b.bin
git:                               # optional, makes real git repos
  - repo: code/site
    track: [next.config.mjs, package.json]
    # worktrees:                     # optional, real worktrees on new branches
    #   - path: code/site/.claude/worktrees/wip
    #     dirty: true                # adds an uncommitted file
symlinks:                          # optional, links inside the fake home
  - path: .local/bin/tool
    target: .local/share/tool/2.0
processes:                         # optional, fake running state
  cwds: []
  apps: []
  programs: []                     # files running programs run from
expect:
  found:
    - code/site/.next
  kept:
    - path: code/fresh/.next
      reason: opened-within
```

A file can also be a SQLite database, for rules that read a tool's database: give `sql:` with the statements that make it. `{home}` in them is the fixture's home folder, so a database can name paths inside it.

Run them:

```bash
swift run gmsb rules lint rules
swift run gmsb rules test rules --rule dev.nextjs.build-output
```

## Pull request checklist

- One rule per folder, with at least one fixture that finds something and one that keeps something.
- `gmsb rules lint` and `gmsb rules test` pass.
- The description says in plain words what the folder is and how it comes back.
- Use `check-first` when the data cannot be rebuilt automatically.
- Use `manual` for space a tool manages itself, like Docker's disk or simulators: the app shows its size and the tool's command, and never removes it, whatever is selected.

## Your own folder outside the home

macOS gives each user a folder of caches and temporary files outside the home, under `/var/folders`. A rule names it `%user-folders/`, like `%user-folders/T/xrtmp__*`: `C` holds caches, `T` temporary files and `X` copies macOS checks while updating apps. Only items two levels down or deeper are allowed, never `C`, `T` or `X` themselves, never through a symlink, and only in a folder this user owns. In fixtures it is a folder named `%user-folders` in the fake home.

## Where apps leave files

Uninstall does not use rules: it reads `data/app-leftovers.yaml`, the list of places apps leave files (in `~/Library` and, with a password, `/Library`), the plug-in folders matched by signing team, each browser's profiles folder, and the crypto wallet extensions to warn about. The format is described at the top of that file. Every entry carries examples (`finds`, `leaves`) for an app with the id `com.example.App` named `Example`, and the tests check each one in a fake home, like rule fixtures. A `/Library` folder must also be one the app allows in code (`PathSafety.appLeftoverFolders`), or the file is refused. The file ships inside the app and cannot be replaced by your own copy; Help > Doctor says when it could not be read.

