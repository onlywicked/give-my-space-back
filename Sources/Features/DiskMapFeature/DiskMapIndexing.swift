import DiskUsage
import Foundation

extension DiskMapModel {
    /// The entries whose sizes the index has, as items, and the ones still to walk.
    func fromIndex(_ entries: [URL], labels: [URL: String]) -> (known: [DiskItem], rest: [URL]) {
        var known: [DiskItem] = []
        var rest: [URL] = []
        for url in entries {
            if let entry = directoryIndex.entry(for: url.path) {
                known.append(
                    DiskItem(
                        url: url, name: url.lastPathComponent, bytes: entry.bytes, isFolder: true, label: labels[url],
                        complete: entry.complete, profile: entry.profile))
            } else {
                rest.append(url)
            }
        }
        return (known, rest)
    }

    /// Adds a measured item in size order. One with nothing in it is left out, unless it is locked or still sizing.
    func insert(_ item: DiskItem) {
        guard item.bytes > 0 || item.needsAccess || item.protectedByMacOS || item.stillSizing else { return }
        let index = items.firstIndex { $0.bytes < item.bytes } ?? items.endIndex
        arrival[item.id] = arrival.count
        items.insert(item, at: index)
    }
}

extension DiskMapModel {
    /// Shows the last saved measurement of the folder Disk Map starts at, as it was then.
    public func showLastMeasurement() {
        guard let root = path.first, let saved = savedScans?.scan(of: root) else { return }
        path = [root]
        hasMeasured = true
        show(saved.items, savedAt: saved.date, growth: nil)
    }
}
