import Foundation
import Testing

@testable import Platform

@Suite struct MachOTests {
    @Test func readsUniversalAndThinExecutables() throws {
        #expect(
            MachO.architectures(of: URL(fileURLWithPath: "/bin/ls")) == [.arm64, .intel]
                || MachO.architectures(of: URL(fileURLWithPath: "/bin/ls")) == [.arm64])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let intel = dir.appendingPathComponent("intel")
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01] + [UInt8](repeating: 0, count: 24)).write(to: intel)
        #expect(MachO.architectures(of: intel) == [.intel])
        let text = dir.appendingPathComponent("script")
        try Data("#!/bin/sh\necho hi\n".utf8).write(to: text)
        #expect(MachO.architectures(of: text) == nil)
    }

    @Test func anAppIsIntelOnlyWhenItsExecutableHasNoArmCode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = dir.appendingPathComponent("Old.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "old"], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01] + [UInt8](repeating: 0, count: 24))
            .write(to: app.appendingPathComponent("Contents/MacOS/old"))
        #expect(MachO.isIntelOnly(app: app))
        #expect(!MachO.isIntelOnly(app: URL(fileURLWithPath: "/System/Applications/Calculator.app")))
    }
}
