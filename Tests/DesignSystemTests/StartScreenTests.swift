import AppKit
import SwiftUI
import Testing

@testable import DesignSystem

/// Every tab's start screen puts the icon, title and button in the same place, whatever sits under the button,
/// so switching tabs never makes them jump.
@MainActor @Suite struct StartScreenTests {
    /// The first row, from the top, with anything drawn in the middle column.
    private func iconTop(_ view: some View) throws -> Int {
        let renderer = ImageRenderer(content: view.frame(width: 1100, height: 680))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let middle = bitmap.pixelsWide / 2
        return try #require((0..<bitmap.pixelsHigh).first { (bitmap.colorAt(x: middle, y: $0)?.alphaComponent ?? 0) > 0.1 })
    }

    @Test func aLineUnderTheButtonNeverMovesTheScreenAboveIt() throws {
        let plain = try iconTop(StartScreen("Find space", line: "What it does.", button: "Scan", action: {}))
        let withLine = try iconTop(
            StartScreen(
                "Find space", line: "What it does.", button: "Scan", action: {},
                below: { Text("Measured 2 hours ago").font(.system(size: 12)) }))
        #expect(plain == withLine, "the icon starts at \(withLine) with a line under the button, \(plain) without")
    }
}
