// swiftlint:disable:next unused_import - getuid needs it; the analyzer misses that
import Darwin

extension MaintenanceTask {
    /// Every task, in the order each card lists them.
    public static let all: [Self] = [
        Self(
            id: "periodic-maintenance", title: "Run macOS’s scheduled upkeep",
            detail: "Its daily, weekly and monthly scripts",
            group: .maintenance, needsAdmin: true, job: .commands([["/usr/sbin/periodic", "daily", "weekly", "monthly"]]),
            requires: "/usr/sbin/periodic"
        ),
        Self(
            id: "repair-home-permissions", title: "Repair home folder permissions", detail: "When apps cannot save into your own folders",
            group: .maintenance, needsAdmin: true, job: .commands([["/usr/sbin/diskutil", "resetUserPermissions", "/", String(getuid())]])
        ),
        Self(
            id: "purge-memory", title: "Free inactive memory", detail: "When the Mac is short of memory",
            group: .maintenance, needsAdmin: true, job: .commands([["/usr/sbin/purge"]])
        ),
        Self(
            id: "delete-local-snapshots", title: "Remove Time Machine local snapshots",
            detail: "Backups on your backup disk stay",
            group: .maintenance, needsAdmin: true, job: .deleteLocalSnapshots, requires: LocalSnapshots.tmutil
        ),
        Self(
            id: "remove-stuck-wallpaper-downloads", title: "Remove stuck wallpaper downloads",
            detail: "Aerial videos a stalled download left", group: .maintenance, needsAdmin: true,
            job: .commands([
                [
                    "/usr/bin/find", "/private/var/folders", "-mindepth", "5", "-maxdepth", "7", "-path",
                    "/private/var/folders/*/*/T/com.apple.idleassetsd/*", "-type", "f", "-name", "CFNetworkDownload_*.tmp", "-mmin", "+60",
                    "-delete",
                ]
            ])
        ),
        Self(
            id: "compact-mail-messages", title: "Compact Mail and Messages",
            detail: "Space their databases no longer use",
            group: .databases, needsAdmin: false, job: .compactMailAndMessages
        ),
        Self(
            id: "prune-notifications", title: "Clear old notifications", detail: "Older than 30 days",
            group: .databases, needsAdmin: false, job: .pruneNotifications
        ),
        Self(
            id: "clear-download-history", title: "Clear download history", detail: "Where downloaded files came from",
            group: .databases, needsAdmin: false, job: .clearDownloadHistory
        ),
        Self(
            id: "compact-ai-databases", title: "Compact AI tool databases",
            detail: "Codex, OpenCode and Cursor, while closed", group: .aiTools, needsAdmin: false, job: .compactToolDatabases
        ),
        Self(
            id: "remove-orphaned-tool-settings", title: "Clean up AI tools’ settings",
            detail: "MCP servers, hooks and projects that point at nothing", group: .aiTools,
            needsAdmin: false, job: .removeOrphanedToolSettings
        ),
        Self(
            id: "remove-old-opencode-chats", title: "Remove old OpenCode chats",
            detail: "Older than 3 months, with OpenCode’s own command", group: .aiTools, needsAdmin: false,
            job: .removeOldOpenCodeChats
        ),
        Self(
            id: "remove-old-devin-chats", title: "Remove old Devin chats",
            detail: "No activity for 3 months; a copy goes to the Trash first", group: .aiTools, needsAdmin: false,
            job: .removeOldDevinChats
        ),
        Self(
            id: "remove-old-codex-chats", title: "Remove old Codex chats",
            detail: "Not updated in 3 months; pinned chats stay", group: .aiTools, needsAdmin: false, job: .removeCodexChats(.old)
        ),
        Self(
            id: "remove-codex-chats-without-project", title: "Remove Codex chats whose project is gone",
            detail: "Their folder was deleted from this Mac", group: .aiTools, needsAdmin: false, job: .removeCodexChats(.projectGone)
        ),
        Self(
            id: "restart-dock-finder", title: "Restart Dock and Finder", detail: "When Dock or Finder icons are stuck",
            group: .dockFontsNetwork, needsAdmin: false, job: .commands([["/usr/bin/killall", "Dock"], ["/usr/bin/killall", "Finder"]])
        ),
        Self(
            id: "reset-icon-cache", title: "Reset icon cache", detail: "When apps show a wrong or blank icon",
            group: .dockFontsNetwork, needsAdmin: true,
            job: .commands([
                [
                    "/usr/bin/find", "/Library/Caches/com.apple.iconservices.store", "-mindepth", "1", "-maxdepth", "1", "-exec", "/bin/rm",
                    "-rf", "{}", "+",
                ],
                ["/usr/bin/killall", "Dock"],
            ])
        ),
        Self(
            id: "clear-font-caches", title: "Clear font caches", detail: "When text looks garbled or a new font is missing",
            group: .dockFontsNetwork, needsAdmin: false, job: .commands([["/usr/bin/atsutil", "databases", "-removeUser"]])
        ),
        Self(
            id: "flush-dns", title: "Flush DNS cache", detail: "When sites fail after changing networks",
            group: .dockFontsNetwork, needsAdmin: true,
            job: .commands([["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]])
        ),
        Self(
            id: "restart-input-switching", title: "Restart input switching", detail: "When changing keyboard languages stops working",
            group: .dockFontsNetwork, needsAdmin: false,
            job: .commands([["/usr/bin/killall", "TextInputMenuAgent"], ["/usr/bin/killall", "TextInputSwitcher"]])
        ),
        Self(
            id: "restart-notification-center", title: "Restart Notification Center", detail: "When notifications stop showing",
            group: .dockFontsNetwork, needsAdmin: false, job: .commands([["/usr/bin/killall", "NotificationCenter"]])
        ),
        Self(
            id: "restart-universal-clipboard", title: "Restart Universal Clipboard",
            detail: "When copy and paste between your devices stops working", group: .dockFontsNetwork, needsAdmin: false,
            job: .commands([["/usr/bin/killall", "useractivityd"]])
        ),
        Self(
            id: "prune-deleted-apps", title: "Remove deleted apps from Open With", detail: "When Open With lists missing or duplicate apps",
            group: .launchSpeed, needsAdmin: false, job: .pruneDeletedApps
        ),
        Self(
            id: "remove-broken-launch-agents", title: "Remove background tasks of deleted apps",
            detail: "Tasks that still start at every login",
            group: .launchSpeed, needsAdmin: false, job: .removeBrokenLaunchAgents
        ),
        Self(
            id: "remove-broken-login-items", title: "Remove broken login items", detail: "Items on unplugged disks stay",
            group: .launchSpeed, needsAdmin: false, job: .removeBrokenLoginItems
        ),
        Self(
            id: "remove-broken-command-links", title: "Remove broken command links",
            detail: "Commands left by tools you removed", group: .launchSpeed, needsAdmin: false, job: .removeBrokenCommandLinks
        ),
        Self(
            id: "eject-disk-images", title: "Eject disk images", detail: "Installers still mounted; one in use stays",
            group: .launchSpeed, needsAdmin: false, job: .ejectDiskImages
        ),
        Self(
            id: "restore-legacy-overrides", title: "Restore app sleep and disk image checks",
            detail: "Old tweaks that keep apps awake or skip checking downloads", group: .launchSpeed, needsAdmin: false,
            job: .restoreLegacyOverrides
        ),
        Self(
            id: "repair-preferences", title: "Repair corrupt preference files", detail: "Unreadable ones go to the Trash",
            group: .launchSpeed, needsAdmin: false, job: .repairPreferences
        ),
        Self(
            id: "reset-quick-look", title: "Rebuild Quick Look previews", detail: "When Space shows a stale or blank preview",
            group: .searchAndPreviews, needsAdmin: false,
            job: .commands([["/usr/bin/qlmanage", "-r", "cache"], ["/usr/bin/qlmanage", "-r"]])
        ),
        Self(
            id: "rebuild-spotlight", title: "Rebuild Spotlight index", detail: "When search misses files you know are there",
            group: .searchAndPreviews, needsAdmin: true, job: .commands([["/usr/bin/mdutil", "-E", "/"]])
        ),
        Self(
            id: "prune-spotlight-rules", title: "Clean up Spotlight’s app list",
            detail: "Apps you deleted that Spotlight still shows results from", group: .searchAndPreviews, needsAdmin: false,
            job: .pruneSpotlightRules
        ),
        Self(
            id: "restart-spotlight", title: "Restart Spotlight", detail: "When search does not answer",
            group: .searchAndPreviews, needsAdmin: true, job: .commands([["/usr/bin/killall", "mds"]])
        ),
        Self(
            id: "delete-unavailable-simulators", title: "Remove unavailable simulators",
            detail: "Ones no installed Xcode can run", group: .developerTools, needsAdmin: false,
            job: .removeUnavailableSimulators, requires: Simulators.simctl
        ),
        Self(
            id: "remove-unused-simulator-runtimes", title: "Remove unused simulator runtimes",
            detail: "Not used for 3 months; the newest of each stays", group: .developerTools, needsAdmin: false,
            job: .removeUnusedSimulatorRuntimes, requires: Simulators.simctl
        ),
        Self(
            id: "reclaim-parallels-space", title: "Compact Parallels virtual machines",
            detail: "Shut-down machines only", group: .developerTools, needsAdmin: false,
            job: .reclaimVirtualMachineSpace, requires: Parallels.diskTool
        ),
        Self(
            id: "remove-old-homebrew-versions", title: "Remove old Homebrew versions",
            detail: "Installed and pinned versions stay", group: .developerTools, needsAdmin: false,
            job: .removeOldHomebrewVersions, requires: HomebrewCleanup.brew
        ),
        Self(
            id: "prune-package-caches", title: "Remove packages no project uses",
            detail: "From npm’s and pnpm’s caches", group: .developerTools, needsAdmin: false,
            job: .prunePackageCaches
        ),
    ]
}
