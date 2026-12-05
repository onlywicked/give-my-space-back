import Foundation
import Platform
import RuleFormat

/// Whether a tool is still on this Mac: one of its apps installed, one of its places there, or one of its commands in
/// the folders package managers install commands into.
struct ToolCommands {
    let home: URL
    let outsideHome: Bool

    func isPresent(_ tool: ToolPresence, installedApps: Set<String>) -> Bool {
        if tool.apps.contains(where: { installedApps.contains($0.lowercased()) }) { return true }
        let search = CommandSearch(home: home, outsideHome: outsideHome)
        if tool.paths.contains(where: { !search.expand($0).isEmpty }) { return true }
        let folders = search.folders
        return tool.commands.contains { command in
            folders.contains { FileManager.default.fileExists(atPath: "\($0)/\(command)") }
        }
    }
}
