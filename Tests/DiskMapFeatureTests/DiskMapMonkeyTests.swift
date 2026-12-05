import DiskUsage
import Foundation
import Platform
import TestSupport
import Testing

@testable import DiskMapFeature

/// Random sequences of everything a person can do in Disk Map, in a fake home: measure, open, go back, stop, scan
/// again, select and move to the Trash, delete, find the largest files, show the last measurement, sort and switch
/// sections. Nothing crashes, the sizes it shows are never negative, and nothing outside the fake home is touched.
@MainActor @Suite struct DiskMapMonkeyTests {
    @Test func randomUseNeverCrashesOrReachesOutsideTheHome() async throws {
        var fuzz = Fuzz(seed: 13)
        for _ in 0..<max(3, Fuzz.rounds / 100) {
            let home = try TempDir()
            let outside = try TempDir()
            try outside.write("keep/precious.txt", String(repeating: "p", count: 5_000))
            for index in 0..<30 {
                try home.write("code/p\(index % 4)/d\(index % 7)/f\(index).bin", String(repeating: "x", count: fuzz.int(1..<60_000)))
            }
            try FileManager.default.createSymbolicLink(at: home.path("code/out"), withDestinationURL: outside.path("keep"))
            try FileManager.default.createSymbolicLink(at: home.path("code/p1/loop"), withDestinationURL: home.path("code"))
            let store = try TempDir()
            let model = DiskMapModel(
                root: home.url, home: home.url, fullDiskAccess: true, trash: .folder(store.path("trash")),
                savedScans: SavedScans(file: store.path("scans.json")), usedInLastYear: { _ in false }, sizingBudget: fuzz.bool() ? 0 : 20,
                owners: { _ in [:] })
            model.adminShell = RefusingShell()
            var running: [Task<Void, Never>] = []
            for _ in 0..<60 {
                switch fuzz.int(0..<14) {
                case 0: running.append(Task { await model.load() })
                case 1: model.stop()
                case 2: running.append(Task { await model.refresh() })
                case 3: if let item = model.items.randomElement(using: &fuzz) { await model.open(item) }
                case 4: await model.goTo(index: fuzz.int(0..<max(1, model.path.count)))
                case 5: model.isSelecting.toggle()
                case 6:
                    if let item = model.items.randomElement(using: &fuzz), model.canSelect(item) {
                        model.selection.formSymmetricDifference([item.id])
                    }
                case 7: _ = await model.removeSelected()
                case 8:
                    if let item = model.items.randomElement(using: &fuzz) {
                        _ = await model.remove(item, mode: fuzz.bool() ? .trash : .delete)
                    }
                case 9: running.append(Task { await model.findLargestFiles() })
                case 10: model.showLastMeasurement()
                case 11: model.sort = fuzz.pick(DiskMapModel.Sort.allCases)
                case 12: model.section = fuzz.pick([DiskMapModel.Section.map, .files, .insights])
                default: if let item = model.items.randomElement(using: &fuzz) { _ = await model.measureAsAdmin(item) }
                }
                #expect(model.items.allSatisfy { $0.bytes >= 0 })
                if fuzz.int(0..<4) == 0 { await Task.yield() }
            }
            model.stop()
            for task in running { await task.value }
            // A measurement begun after Stop finishes on its own; then nothing is left working.
            model.stop()
            #expect(!model.isWorking && model.pending.isEmpty, "work left after Stop")
            let settled = (model.items.map(\.id), model.unchangedForAYear.map(\.id), model.path)
            try await Task.sleep(for: .milliseconds(30))
            #expect(settled == (model.items.map(\.id), model.unchangedForAYear.map(\.id), model.path), "changed after Stop")
            #expect(FileManager.default.fileExists(atPath: outside.path("keep/precious.txt").path), "a link out of the home was followed")
        }
    }
}

/// An administrator prompt that is always cancelled.
private struct RefusingShell: AdminShell {
    func run(_ commands: [[String]]) -> String? { nil }
}
