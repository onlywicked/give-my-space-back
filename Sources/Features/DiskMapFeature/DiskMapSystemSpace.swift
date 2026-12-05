public import DiskUsage
import FolderNotes
import Foundation
import Platform

extension DiskMapModel {
    /// Another account's home folder, which only an administrator can read.
    public func isOtherAccount(_ item: DiskItem) -> Bool {
        let url = item.url.standardizedFileURL
        return url.deletingLastPathComponent() == volume.appendingPathComponent("Users").standardizedFileURL && url != home
            && !["Shared", "Deleted Users", "Guest"].contains(url.lastPathComponent)
    }

    /// Sizes another account's folder as an administrator, with one password prompt, and shows its size. Returns why it
    /// could not, or nil.
    public func measureAsAdmin(_ item: DiskItem) async -> String? {
        guard isOtherAccount(item) else { return "Only another account’s folder is measured this way" }
        let (shell, path) = (adminShell, item.url.path)
        let output = await Task.detached { shell.run([["size", path]]) }.value
        guard let output, let kilobytes = output.split(whereSeparator: \.isWhitespace).first.flatMap({ Int64($0) }) else {
            return "It was not measured"
        }
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        items[index] = DiskItem(
            url: item.url, name: item.name, bytes: kilobytes * 1_024, isFolder: true, label: item.label, complete: true,
            protectedByMacOS: true)
        items.sort { $0.bytes > $1.bytes }
        return nil
    }

    /// The apps behind local snapshots other than macOS's own, by name where it is known, read at the top of the disk.
    func findOtherSnapshots() async {
        guard isAtTopOfDisk else { return }
        let list = snapshotList
        let makers = await Task.detached { list().map(OtherSnapshots.makers(inList:)) ?? [] }.value
        otherSnapshots = makers.map { maker in catalog?.appName(bundleID: maker) ?? LiveOwners.appName(maker) ?? maker }
    }
}
