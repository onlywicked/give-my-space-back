public import DiskUsage
import FolderNotes
import Foundation

extension DiskMapModel {
    /// The line beside an item: a note written for that very folder first, then the catalog's line for a folder it
    /// knows, then the note for the place the folder is in. A catalog folder of an app that is not installed says so.
    public func title(for item: DiskItem) -> String? {
        let note = note(for: item)
        if let note, !note.path.contains("*") { return note.title(owner: owner(of: item)) }
        if let entry = catalog?.entry(for: item.url.path) {
            if case .notInstalled(let name) = owner(of: item), let app = name ?? entry.app {
                return "Left by \(app), which is not installed"
            }
            return entry.title
        }
        return note?.title(owner: owner(of: item))
    }
}
