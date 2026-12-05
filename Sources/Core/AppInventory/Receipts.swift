import Foundation
import Platform

/// The installer's records in `/var/db/receipts`: a plist naming the package and a bill of materials listing its files.
/// They stay after the app is gone, so `pkgutil` still lists it as installed. Read once and again only when the folder
/// changes, since every app's leftovers are matched against all of them.
final class ReceiptIndex: @unchecked Sendable {
    struct Receipt: Equatable {
        let id: String
        let plist: URL
        let bom: URL
        /// Every file and folder it installed, from the disk's top, like `/Applications/Foo.app/Contents`.
        let paths: [String]
    }

    let folder: URL
    private let lock = NSLock()
    private var cached: (stamp: Date?, receipts: [Receipt])?

    init(folder: URL) { self.folder = folder }

    var all: [Receipt] {
        let stamp = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return lock.withLock {
            if let cached, cached.stamp == stamp { return cached.receipts }
            let receipts = Self.read(folder)
            cached = (stamp, receipts)
            return receipts
        }
    }

    /// macOS's own receipts are never read.
    static func read(_ folder: URL) -> [Receipt] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".plist") && !$0.lowercased().hasPrefix("com.apple.") }.sorted().compactMap { name in
            let plist = folder.appendingPathComponent(name)
            let bom = plist.deletingPathExtension().appendingPathExtension("bom")
            guard let info = NSDictionary(contentsOf: plist) as? [String: Any], let id = info["PackageIdentifier"] as? String,
                let listed = ProcessRunner.run("/usr/bin/lsbom", ["-s", bom.path], timeout: 20), listed.status == 0
            else { return nil }
            let prefix = (info["InstallPrefixPath"] as? String) ?? "/"
            let paths = listed.output.split(whereSeparator: \.isNewline).map { line in
                "/" + (prefix.split(separator: "/") + line.split(separator: "/").filter { $0 != "." }).joined(separator: "/")
            }
            return Receipt(id: id, plist: plist, bom: bom, paths: paths)
        }
    }
}

extension AppInventory {
    /// Receipts that installed this app. One that also installed files outside the app is check-first: those files stay,
    /// and forgetting the receipt loses the list of them.
    func receiptLeftovers(app bundle: URL) -> [Leftover] {
        guard let systemRoot, let receipts else { return [] }
        let rootParts = PathSafety.privateSpelling(systemRoot.standardizedFileURL.pathComponents)
        let parts = PathSafety.privateSpelling(bundle.standardizedFileURL.pathComponents)
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return [] }
        let app = "/" + parts.dropFirst(rootParts.count).joined(separator: "/")
        let safety = PathSafety(home: home, systemRoot: systemRoot)
        return receipts.all.compactMap { receipt in
            guard receipt.paths.contains(app), safety.checkAppLeftover(receipt.plist) == .ok else { return nil }
            let onlyThisApp = receipt.paths.allSatisfy { $0 == app || $0.hasPrefix(app + "/") || app.hasPrefix($0 + "/") || $0 == "/" }
            let bytes = [receipt.plist, receipt.bom].reduce(Int64(0)) { $0 + Sizer.allocatedBytes(of: $1) }
            return Leftover(url: receipt.plist, bytes: bytes, checkFirst: !onlyThisApp, match: .receipt, needsPassword: true)
        }
    }

    /// A receipt is its plist and its bill of materials; both go together.
    static func withReceiptFiles(_ urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard url.deletingLastPathComponent().lastPathComponent == "receipts", url.pathExtension == "plist" else { return [url] }
            let bom = url.deletingPathExtension().appendingPathExtension("bom")
            return FileManager.default.fileExists(atPath: bom.path) ? [url, bom] : [url]
        }
    }
}
