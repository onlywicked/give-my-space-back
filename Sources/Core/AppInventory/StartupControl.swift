import Foundation
public import Platform

extension StartupItems {
    /// Turns a background service off, so launchd stops it and does not start it again, or back on. The file stays.
    /// Your agents and agents for everyone are switched for you; a system service asks for an administrator's password.
    public func setEnabled(_ item: StartupItem, _ on: Bool, shell: any AdminShell = AdminHelper()) throws {
        guard !item.label.hasPrefix("com.apple.") else { throw StartupRemovalError(message: "\(item.label) is part of macOS") }
        guard item.label.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw StartupRemovalError(message: "\(item.label) is not a label this can switch")
        }
        let plist = item.plist.standardizedFileURL
        let mine = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true).standardizedFileURL
        guard plist.deletingLastPathComponent() == mine || item.forEveryone && systemFolders.contains(plist.deletingLastPathComponent())
        else { throw StartupRemovalError(message: "\(plist.lastPathComponent) is not in a startup folder") }
        switch try lock.run("Apps", { try switchHoldingLock(item, plist: plist, on: on, shell: shell) }) {
        case .done:
            OperationsLog(home: home).append([.init(area: "Startup Items", action: on ? "enabled" : "disabled", bytes: 0, path: plist.path)]
            )
        case .busy(let holder): throw StartupRemovalError(message: "another cleanup is running (\(holder))")
        }
    }

    private func switchHoldingLock(_ item: StartupItem, plist: URL, on: Bool, shell: any AdminShell) throws {
        if item.isDaemon {
            guard let output = shell.run([["startup", on ? "enable" : "disable", item.label, plist.path]]) else {
                throw StartupRemovalError(message: "The password was not given")
            }
            guard output.contains("OK startup") else {
                throw StartupRemovalError(message: "\(item.label) could not be turned \(on ? "on" : "off")")
            }
            return
        }
        let domain = "gui/\(getuid())"
        guard launchctl([on ? "enable" : "disable", "\(domain)/\(item.label)"]) != nil else {
            throw StartupRemovalError(message: "\(item.label) could not be turned \(on ? "on" : "off")")
        }
        // Starting or stopping it now can fail when it already is; the setting above is what lasts.
        _ = launchctl([on ? "bootstrap" : "bootout", domain, plist.path])
    }
}
