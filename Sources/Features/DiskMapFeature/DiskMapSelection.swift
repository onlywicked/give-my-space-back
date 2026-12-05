public import DiskUsage
import Foundation
import Platform

extension DiskMapModel {
    /// Whether the person may tick it: something inside the home folder the app may move, never the home folder
    /// itself, a top folder of the disk, or a place macOS guards.
    public func canSelect(_ item: DiskItem) -> Bool {
        !item.needsAccess && !item.protectedByMacOS && PathSafety(home: home).check(item.url) == .ok
    }

    /// Whether anything here can be chosen, so Select is worth offering.
    public var canSelectAny: Bool { items.contains(where: canSelect) }

    public var selectedItems: [DiskItem] { (items + largestFiles).filter { selection.contains($0.id) } }
    public var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }

    /// Moves every ticked item to the Trash. Returns why the first that could not be moved stayed, or nil.
    public func removeSelected() async -> String? {
        var problem: String?
        for item in selectedItems {
            if let failure = await remove(item, mode: .trash), problem == nil { problem = "\(item.name): \(failure)" }
        }
        selection = []
        return problem
    }

    /// Finds the largest files in the current folder, in the background, within two minutes.
    public func findLargestFiles() async {
        let folder = current
        guard largestFilesFolder != folder || largestFiles.isEmpty else { return }
        largestFilesSearch += 1
        let search = largestFilesSearch
        isFindingFiles = true
        largestFilesFolder = folder
        let (access, stop) = (access, stopSignal)
        let found = await Task.detached {
            LargestFiles.find(in: folder, access: access, until: Date().addingTimeInterval(120), stop: stop)
        }.value
        // A search begun since owns the screen; this one's answer is dropped.
        guard search == largestFilesSearch else { return }
        // Stopped, the folder left, or a new measurement began: the search starts again when the list is opened next.
        guard current == folder, !stop.isStopped else {
            isFindingFiles = false
            largestFilesFolder = nil
            return
        }
        largestFiles = found.files
        largestFilesPartial = !found.complete
        isFindingFiles = false
    }
}
