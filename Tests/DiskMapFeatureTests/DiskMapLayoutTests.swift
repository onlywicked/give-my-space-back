import AppKit
import DesignSystem
import DiskUsage
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import DiskMapFeature

@MainActor @Suite(.serialized) struct DiskMapLayoutTests {
    @Test func fitsInsideTheWindowWithManyItems() async throws {
        let world = try AppWorld()
        for index in 0..<120 { try AppWorld.write(world.root, "item-\(index).bin", String(repeating: "x", count: 4_000 + index * 100)) }
        try AppWorld.write(world.root, "Documents/report.pdf", "r")
        let model = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: false)
        await model.load()
        #expect(model.items.contains { $0.needsAccess }, "the Disk Access note shows")

        // Composed the way the window composes it: tab content beside the assistant inspector.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740), styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: DiskMapView(model: model).tabContent().inspector(isPresented: .constant(true)) { Text("Assistant") })
        window.contentView = host
        host.layoutSubtreeIfNeeded()

        #expect(host.fittingSize.height <= 740, "Disk Map needs \(host.fittingSize.height) points in a 740-point window")
    }

    @Test func openingDiskMapMeasuresNothingUntilAsked() async throws {
        let world = try AppWorld()
        let model = DiskMapModel(root: world.root, home: world.root, fullDiskAccess: false)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DiskMapView(model: model).tabContent())
        window.orderBack(nil)

        try await Task.sleep(for: .milliseconds(500))

        #expect(!model.isLoading && model.items.isEmpty, "nothing is read before the person asks")
        #expect(!model.hasMeasured)
        window.close()
    }
}
