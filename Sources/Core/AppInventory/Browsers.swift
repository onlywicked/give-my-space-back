import Foundation
import Platform

/// Browsers keep every profile (bookmarks, passwords, history, extensions) in one folder of their own, named after the
/// browser rather than its bundle id. A crypto wallet extension in a profile holds keys that may exist nowhere else.
extension AppInventory {
    func profilesFolder(bundleID: String) -> URL? {
        guard let relative = locations.browserProfiles[bundleID] else { return nil }
        let url = home.appendingPathComponent("Library/Application Support", isDirectory: true).appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The browser's profiles, always to check first.
    func browserProfileLeftovers(bundleID: String) -> [Leftover] {
        guard let url = profilesFolder(bundleID: bundleID), PathSafety(home: home).check(url) == .ok else { return [] }
        return [Leftover(url: url, bytes: Sizer.allocatedBytes(of: url, skipping: access), checkFirst: true, match: .browserProfile)]
    }

    /// Names of the wallet extensions in any of the browser's profiles.
    func wallets(bundleID: String) -> [String] {
        guard let folder = profilesFolder(bundleID: bundleID) else { return [] }
        let fm = FileManager.default
        var found: [String] = []
        if bundleID == "org.mozilla.firefox" {
            let profiles = folder.appendingPathComponent("Profiles", isDirectory: true)
            for profile in (try? fm.contentsOfDirectory(atPath: profiles.path)) ?? [] {
                let extensions = profiles.appendingPathComponent(profile).appendingPathComponent("extensions")
                for file in (try? fm.contentsOfDirectory(atPath: extensions.path)) ?? [] {
                    if let name = locations.firefoxWallets[(file as NSString).deletingPathExtension] { found.append(name) }
                }
            }
        } else {
            for profile in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let extensions = folder.appendingPathComponent(profile).appendingPathComponent("Extensions")
                for id in (try? fm.contentsOfDirectory(atPath: extensions.path)) ?? [] {
                    if let name = locations.chromiumWallets[id] { found.append(name) }
                }
            }
        }
        return Array(Set(found)).sorted()
    }

    /// What to know before uninstalling, in plain sentences.
    func advisories(bundle: URL, bundleID: String, info: [String: Any] = [:]) -> [String] {
        var notes: [String] = []
        if locations.needsVendorUninstaller(bundleID: bundleID, name: bundle.deletingPathExtension().lastPathComponent) {
            notes.append(
                "Remove it with its maker’s own uninstaller. Security and device management software removed directly can stay half installed."
            )
        }
        // Apps whose data is likely work of yours: VPN profiles and databases.
        if bundleID == "io.github.clash-verge-rev" || bundleID.hasPrefix("com.postgresapp.") {
            notes.append("Its data may hold work of yours, like databases or VPN profiles. Look through it before you remove it.")
        }
        if info["NSLocalNetworkUsageDescription"] != nil || info["NSBonjourServices"] != nil {
            notes.append(
                "It asks to use your local network. Its entry can stay in System Settings, Privacy & Security, Local Network; remove it there."
            )
        }
        let names = wallets(bundleID: bundleID)
        if names.count == 1 {
            notes.append("A crypto wallet, \(names[0]), is in this browser. Keep its recovery phrase before you remove the profiles.")
        } else if names.count > 1 {
            let list = names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
            notes.append("Crypto wallets, \(list), are in this browser. Keep their recovery phrases before you remove the profiles.")
        }
        let extensions = bundle.appendingPathComponent("Contents/Library/SystemExtensions", isDirectory: true)
        if !((try? FileManager.default.contentsOfDirectory(atPath: extensions.path)) ?? []).isEmpty {
            notes.append(
                "It has a system extension, which can stay on after the app is gone. Check Login Items and Extensions in System Settings.")
        }
        if isInputSource(bundleID: bundleID) {
            notes.append("It is one of your keyboard input sources. Switch to another one before you uninstall it.")
        }
        return notes
    }

    /// Whether a keyboard input source the person turned on comes from this app.
    func isInputSource(bundleID: String) -> Bool {
        let plist = home.appendingPathComponent("Library/Preferences/com.apple.HIToolbox.plist")
        guard let prefs = NSDictionary(contentsOf: plist) as? [String: Any],
            let sources = prefs["AppleEnabledInputSources"] as? [[String: Any]]
        else { return false }
        return sources.contains { source in
            guard let id = source["Bundle ID"] as? String else { return false }
            return id == bundleID || id.hasPrefix(bundleID + ".")
        }
    }
}
